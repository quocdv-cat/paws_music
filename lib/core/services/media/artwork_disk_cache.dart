import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Bounded LRU disk cache for network artwork thumbnails (`http://` / `https://`).
///
/// Maps URLs by SHA-256 hash to `<tempDir>/artwork_cache/<sha256>.img` and
/// deduplicates concurrent in-flight fetches per URL.
class ArtworkDiskCache {
  ArtworkDiskCache({
    this.maxBytes = defaultMaxBytes,
    this.cacheDirProvider,
    this.httpClient,
  });

  static const int defaultMaxBytes = 100 * 1024 * 1024; // 100 MB
  static const Duration fetchTimeout = Duration(seconds: 10);
  static const String cacheSubdirName = 'artwork_cache';

  static final ArtworkDiskCache instance = ArtworkDiskCache();

  final int maxBytes;
  final Future<Directory> Function()? cacheDirProvider;
  final http.Client? httpClient;

  final Map<String, String> _index = <String, String>{};
  final Map<String, int> _lastAccessTick = <String, int>{};
  final Map<String, Future<File?>> _inFlight = <String, Future<File?>>{};

  int _accessCounter = 0;
  Future<void> _evictionQueue = Future<void>.value();

  static bool isNetworkUrl(String? url) {
    if (url == null) return false;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static String cacheKeyForUrl(String url) {
    return sha256.convert(utf8.encode(url.trim())).toString();
  }

  /// Fast synchronous lookup against the in-memory index of cached files.
  File? getCachedFileIfPresent(String url) {
    final trimmed = url.trim();
    if (!isNetworkUrl(trimmed)) return null;
    final cachedPath = _index[trimmed];
    if (cachedPath == null) return null;
    return File(cachedPath);
  }

  /// Returns a cached [File] if already on disk, or fetches and caches it
  /// with singleflight deduplication and a 10-second HTTP timeout.
  Future<File?> getOrFetch(String url) {
    final trimmed = url.trim();
    if (!isNetworkUrl(trimmed)) return Future<File?>.value(null);

    final existingInFlight = _inFlight[trimmed];
    if (existingInFlight != null) {
      return existingInFlight;
    }

    final future = _getOrFetchInternal(trimmed);
    _inFlight[trimmed] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[trimmed], future)) {
        _inFlight.remove(trimmed);
      }
    });
  }

  Future<File?> _getOrFetchInternal(String url) async {
    final cacheDir = await _resolveArtworkCacheDir(createIfMissing: false);
    if (cacheDir == null) return null;

    final fileName = '${cacheKeyForUrl(url)}.img';
    final targetFile = File(p.join(cacheDir.path, fileName));

    try {
      if (await targetFile.exists()) {
        final len = await targetFile.length();
        if (len > 0) {
          _recordAccess(url, targetFile.path);
          await _touchFile(targetFile);
          return targetFile;
        }
        await targetFile.delete();
      }
    } catch (_) {
      // Ignore stat/delete errors and fall through to fetch.
    }

    // Never fire real HTTP requests in FLUTTER_TEST unless an httpClient was
    // explicitly injected.
    final isFlutterTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (isFlutterTest && httpClient == null) {
      return null;
    }

    final uri = Uri.parse(url);
    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;

    try {
      final response = await client.get(uri).timeout(fetchTimeout);
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          response.bodyBytes.isEmpty) {
        return null;
      }

      final bytes = response.bodyBytes;
      if (maxBytes > 0 && bytes.length > maxBytes) {
        return null;
      }

      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      final tick = ++_accessCounter;
      final tempFile = File('${targetFile.path}.tmp.$tick');
      await tempFile.writeAsBytes(bytes, flush: true);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      final savedFile = await tempFile.rename(targetFile.path);

      _index[url] = savedFile.path;
      _lastAccessTick[savedFile.path] = tick;
      await _touchFile(savedFile);
      await _scheduleEviction(cacheDir);
      return savedFile;
    } catch (_) {
      return null;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  void _recordAccess(String url, String filePath) {
    _index[url] = filePath;
    _lastAccessTick[filePath] = ++_accessCounter;
  }

  Future<void> _touchFile(File file) async {
    try {
      await file.setLastModified(DateTime.now());
    } catch (_) {}
  }

  Future<Directory?> _resolveArtworkCacheDir({
    required bool createIfMissing,
  }) async {
    try {
      final baseDir = cacheDirProvider != null
          ? await cacheDirProvider!()
          : await getTemporaryDirectory();
      final artworkDir = Directory(p.join(baseDir.path, cacheSubdirName));
      if (createIfMissing && !await artworkDir.exists()) {
        await artworkDir.create(recursive: true);
      }
      return artworkDir;
    } catch (_) {
      return null;
    }
  }

  Future<void> _scheduleEviction(Directory cacheDir) {
    final completer = Completer<void>();
    _evictionQueue = _evictionQueue.then((_) async {
      try {
        await _evictIfNeeded(cacheDir);
      } finally {
        if (!completer.isCompleted) {
          completer.complete();
        }
      }
    });
    return completer.future;
  }

  Future<void> _evictIfNeeded(Directory cacheDir) async {
    if (maxBytes <= 0 || !await cacheDir.exists()) return;

    final entries = <({File file, int size, DateTime modified, int tick})>[];
    var totalBytes = 0;

    await for (final entity in cacheDir.list(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.img')) continue;
      try {
        final stat = await entity.stat();
        final size = stat.size;
        totalBytes += size;
        entries.add((
          file: entity,
          size: size,
          modified: stat.modified,
          tick: _lastAccessTick[entity.path] ?? 0,
        ));
      } catch (_) {}
    }

    if (totalBytes <= maxBytes) return;

    // Evict least-recently-used files first. Session access ticks break
    // same-timestamp ties cleanly across filesystems with coarse mtime.
    entries.sort((a, b) {
      if (a.tick != 0 && b.tick != 0) {
        return a.tick.compareTo(b.tick);
      }
      if (a.tick == 0 && b.tick != 0) return -1;
      if (a.tick != 0 && b.tick == 0) return 1;
      return a.modified.compareTo(b.modified);
    });

    for (final entry in entries) {
      if (totalBytes <= maxBytes) break;
      try {
        await entry.file.delete();
        totalBytes -= entry.size;
        _lastAccessTick.remove(entry.file.path);
        _index.removeWhere((_, path) => path == entry.file.path);
      } catch (_) {}
    }
  }

  /// Returns total size in bytes of all `.img` files in the artwork cache.
  Future<int> getCacheSizeBytes() async {
    final cacheDir = await _resolveArtworkCacheDir(createIfMissing: false);
    if (cacheDir == null || !await cacheDir.exists()) return 0;

    var totalBytes = 0;
    try {
      await for (final entity in cacheDir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.img')) {
          try {
            totalBytes += await entity.length();
          } catch (_) {}
        }
      }
    } catch (_) {}
    return totalBytes;
  }

  /// Deletes all cached artwork files and clears the in-memory index.
  Future<void> clearCache() async {
    _index.clear();
    _lastAccessTick.clear();

    final cacheDir = await _resolveArtworkCacheDir(createIfMissing: false);
    if (cacheDir == null || !await cacheDir.exists()) return;

    try {
      await for (final entity in cacheDir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Waits for all in-flight artwork downloads and pending LRU eviction tasks
  /// to settle (used by tests before cleaning up temporary cache directories).
  @visibleForTesting
  Future<void> waitForPendingIo() async {
    while (_inFlight.isNotEmpty) {
      await Future.wait(_inFlight.values.toList(), eagerError: false);
    }
    await _evictionQueue.catchError((_) {});
  }
}
