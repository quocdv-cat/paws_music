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
  final Map<String, int> _fileSizes = <String, int>{};
  final Map<String, DateTime> _fileModified = <String, DateTime>{};
  final Map<String, Future<File?>> _inFlight = <String, Future<File?>>{};

  int _accessCounter = 0;
  int _totalBytes = 0;
  int _diskScanCount = 0;
  bool _indexInitialized = false;
  Future<void>? _initIndexFuture;
  Future<void> _evictionQueue = Future<void>.value();

  /// Number of times `cacheDir.list()` was called to hydrate the in-memory
  /// byte counter (should be at most 1 per cache lifecycle until `clearCache`).
  @visibleForTesting
  int get diskScanCountForTest => _diskScanCount;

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
          await _ensureIndexInitialized(cacheDir);
          _recordAccess(url, targetFile.path, sizeBytes: len);
          await _touchFile(targetFile);
          return targetFile;
        }
        await targetFile.delete();
        _removeTrackedFile(targetFile.path);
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

      await _ensureIndexInitialized(cacheDir);

      final tick = ++_accessCounter;
      final tempFile = File('${targetFile.path}.tmp.$tick');
      await tempFile.writeAsBytes(bytes, flush: true);
      if (await targetFile.exists()) {
        await targetFile.delete();
      }
      final savedFile = await tempFile.rename(targetFile.path);

      _index[url] = savedFile.path;
      _lastAccessTick[savedFile.path] = tick;
      _trackFileSize(savedFile.path, bytes.length, DateTime.now());
      await _touchFile(savedFile);
      if (maxBytes > 0 && _totalBytes > maxBytes) {
        await _scheduleEviction(cacheDir);
      }
      return savedFile;
    } catch (_) {
      return null;
    } finally {
      if (ownsClient) {
        client.close();
      }
    }
  }

  void _recordAccess(String url, String filePath, {int? sizeBytes}) {
    _index[url] = filePath;
    _lastAccessTick[filePath] = ++_accessCounter;
    if (sizeBytes != null) {
      _trackFileSize(filePath, sizeBytes, DateTime.now());
    } else {
      _fileModified[filePath] = DateTime.now();
    }
  }

  void _trackFileSize(String filePath, int newSize, DateTime modified) {
    final prevSize = _fileSizes[filePath];
    if (prevSize != null) {
      _totalBytes -= prevSize;
    }
    _fileSizes[filePath] = newSize;
    _fileModified[filePath] = modified;
    _totalBytes += newSize;
    if (_totalBytes < 0) _totalBytes = 0;
  }

  void _removeTrackedFile(String filePath) {
    final prevSize = _fileSizes.remove(filePath);
    if (prevSize != null) {
      _totalBytes -= prevSize;
      if (_totalBytes < 0) _totalBytes = 0;
    }
    _fileModified.remove(filePath);
    _lastAccessTick.remove(filePath);
    _index.removeWhere((_, path) => path == filePath);
  }

  Future<void> _ensureIndexInitialized(Directory cacheDir) {
    if (_indexInitialized) return Future<void>.value();
    final inflight = _initIndexFuture;
    if (inflight != null) return inflight;

    final future = () async {
      _fileSizes.clear();
      _fileModified.clear();
      _totalBytes = 0;
      if (await cacheDir.exists()) {
        _diskScanCount++;
        try {
          await for (final entity in cacheDir.list(followLinks: false)) {
            if (entity is! File || !entity.path.endsWith('.img')) continue;
            try {
              final stat = await entity.stat();
              _trackFileSize(entity.path, stat.size, stat.modified);
            } catch (_) {}
          }
        } catch (_) {}
      }
      _indexInitialized = true;
    }();

    _initIndexFuture = future;
    return future.whenComplete(() {
      if (identical(_initIndexFuture, future)) {
        _initIndexFuture = null;
      }
    });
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
    if (maxBytes <= 0) return;
    await _ensureIndexInitialized(cacheDir);
    if (_totalBytes <= maxBytes) return;

    final entries = <({String path, int size, DateTime modified, int tick})>[
      for (final e in _fileSizes.entries)
        (
          path: e.key,
          size: e.value,
          modified: _fileModified[e.key] ?? DateTime.fromMillisecondsSinceEpoch(0),
          tick: _lastAccessTick[e.key] ?? 0,
        ),
    ];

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
      if (_totalBytes <= maxBytes) break;
      try {
        final file = File(entry.path);
        if (await file.exists()) {
          await file.delete();
        }
        _removeTrackedFile(entry.path);
      } catch (_) {}
    }
  }

  /// Returns total size in bytes of all `.img` files in the artwork cache in O(1)
  /// after one-time lazy disk hydration.
  Future<int> getCacheSizeBytes() async {
    final cacheDir = await _resolveArtworkCacheDir(createIfMissing: false);
    if (cacheDir == null || !await cacheDir.exists()) return 0;
    await _ensureIndexInitialized(cacheDir);
    return _totalBytes;
  }

  /// Deletes all cached artwork files and clears the in-memory index.
  Future<void> clearCache() async {
    _index.clear();
    _lastAccessTick.clear();
    _fileSizes.clear();
    _fileModified.clear();
    _totalBytes = 0;
    _indexInitialized = false;
    _initIndexFuture = null;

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
