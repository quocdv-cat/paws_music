import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../models/song.dart';
import '../media/artwork_disk_cache.dart';

/// Result of resolving album artwork for an Android Media Notification /
/// MediaSession [MediaItem].
@immutable
class ResolvedNotificationArtwork {
  const ResolvedNotificationArtwork({
    this.artUri,
    this.extras = const <String, dynamic>{},
    this.isFallback = false,
  });

  final Uri? artUri;
  final Map<String, dynamic> extras;
  final bool isFallback;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ResolvedNotificationArtwork &&
          artUri == other.artUri &&
          isFallback == other.isFallback &&
          mapEquals(extras, other.extras);

  @override
  int get hashCode => Object.hash(artUri, isFallback, extras['loadThumbnailUri']);
}

/// Resolves local, `content://`, network (`http`/`https`), and bundled
/// fallback artwork for Media Notifications without blocking the UI thread or
/// re-downloading artwork already stored in [ArtworkDiskCache].
class NotificationArtworkResolver {
  NotificationArtworkResolver({
    ArtworkDiskCache? artworkDiskCache,
    Future<bool> Function(String uri)? contentUriChecker,
    Future<String?> Function(String uri, {int maxSizePx})?
        contentArtworkFileExtractor,
    Future<File> Function()? fallbackFileProvider,
    Future<Uint8List> Function()? assetBytesLoader,
    this.maxContentCacheEntries = 256,
    this.maxNotificationArtworkSizePx = 512,
  })  : _diskCache = artworkDiskCache ?? ArtworkDiskCache.instance,
        _useLegacyContentUriCheckerOnly =
            contentUriChecker != null && contentArtworkFileExtractor == null,
        _contentUriChecker = contentUriChecker ?? _defaultContentUriChecker,
        _contentArtworkFileExtractor =
            contentArtworkFileExtractor ?? _defaultContentArtworkFileExtractor,
        _fallbackFileProvider =
            fallbackFileProvider ?? _defaultFallbackFileProvider,
        _assetBytesLoader = assetBytesLoader ?? _defaultAssetBytesLoader;

  static const MethodChannel _channel =
      MethodChannel('com.example.paws_music/media_artwork');
  static const String fallbackAssetPath = 'assets/images/app_logo.png';
  static const String fallbackFileName = 'notification_fallback_artwork.png';

  static final NotificationArtworkResolver instance =
      NotificationArtworkResolver();

  final ArtworkDiskCache _diskCache;
  final bool _useLegacyContentUriCheckerOnly;
  final Future<bool> Function(String uri) _contentUriChecker;
  final Future<String?> Function(String uri, {int maxSizePx})
      _contentArtworkFileExtractor;
  final Future<File> Function() _fallbackFileProvider;
  final Future<Uint8List> Function() _assetBytesLoader;
  final int maxContentCacheEntries;
  final int maxNotificationArtworkSizePx;

  final Map<String, bool> _contentUriReadableCache = <String, bool>{};
  final Map<String, Uri?> _contentArtworkFileCache = <String, Uri?>{};
  Future<Uri?>? _fallbackFuture;
  Uri? _cachedFallbackUri;

  static Future<bool> _defaultContentUriChecker(String uri) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') || !Platform.isAndroid) {
      return true;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'canOpenContentUri',
        <String, dynamic>{'uri': uri},
      );
      return result == true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _defaultContentArtworkFileExtractor(
    String uri, {
    int maxSizePx = 512,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') || !Platform.isAndroid) {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>(
        'extractNotificationArtworkFile',
        <String, dynamic>{
          'uri': uri,
          'maxSizePx': maxSizePx,
        },
      );
    } catch (_) {
      return null;
    }
  }

  static Future<File> _defaultFallbackFileProvider() async {
    final supportDir = await getApplicationSupportDirectory();
    return File(p.join(supportDir.path, fallbackFileName));
  }

  static Future<Uint8List> _defaultAssetBytesLoader() async {
    final data = await rootBundle.load(fallbackAssetPath);
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// Clears cached readability/URI entries for [artworkPath] (e.g. after user
  /// edits tags or replaces custom artwork).
  void invalidate(String? artworkPath) {
    final trimmed = artworkPath?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _contentUriReadableCache.remove(trimmed);
    _contentArtworkFileCache.remove(trimmed);
  }

  /// Clears all cached `content://` readability decisions and fallback state.
  @visibleForTesting
  void clearCacheForTest() {
    _contentUriReadableCache.clear();
    _contentArtworkFileCache.clear();
    _fallbackFuture = null;
    _cachedFallbackUri = null;
  }

  /// Fast synchronous resolution used immediately upon track switch so UI /
  /// MediaSession updates are never delayed by I/O.
  ResolvedNotificationArtwork? resolveCachedSync(Song song) {
    final raw = song.artworkPath?.trim();
    if (raw == null || raw.isEmpty) {
      if (_cachedFallbackUri != null) {
        return ResolvedNotificationArtwork(
          artUri: _cachedFallbackUri,
          isFallback: true,
        );
      }
      return null;
    }

    if (ArtworkDiskCache.isNetworkUrl(raw)) {
      final cachedFile = _diskCache.getCachedFileIfPresent(raw);
      if (cachedFile != null) {
        return ResolvedNotificationArtwork(
          artUri: Uri.file(cachedFile.path),
          isFallback: false,
        );
      }
      return null;
    }

    if (_isContentUri(raw)) {
      if (_useLegacyContentUriCheckerOnly) {
        final cachedReadable = _contentUriReadableCache[raw];
        if (cachedReadable == true) {
          return ResolvedNotificationArtwork(
            artUri: Uri.parse(raw),
            extras: <String, dynamic>{'loadThumbnailUri': raw},
            isFallback: false,
          );
        }
        if (cachedReadable == false && _cachedFallbackUri != null) {
          return ResolvedNotificationArtwork(
            artUri: _cachedFallbackUri,
            isFallback: true,
          );
        }
        return null;
      }

      if (_contentArtworkFileCache.containsKey(raw)) {
        final cachedUri = _contentArtworkFileCache[raw];
        if (cachedUri != null) {
          return ResolvedNotificationArtwork(
            artUri: cachedUri,
            isFallback: false,
          );
        }
        if (_cachedFallbackUri != null) {
          return ResolvedNotificationArtwork(
            artUri: _cachedFallbackUri,
            isFallback: true,
          );
        }
      }
      return null;
    }

    return null;
  }

  /// Resolves the notification artwork for [song] off the UI thread, falling
  /// back to the bundled Pawse logo PNG whenever the source is missing, empty,
  /// unreadable, or fails to download.
  Future<ResolvedNotificationArtwork> resolve(Song song) async {
    final raw = song.artworkPath?.trim();
    if (raw == null || raw.isEmpty) {
      return resolveFallback();
    }

    if (ArtworkDiskCache.isNetworkUrl(raw)) {
      try {
        final file = await _diskCache.getOrFetch(raw);
        if (file != null && await file.exists() && await file.length() > 0) {
          return ResolvedNotificationArtwork(
            artUri: Uri.file(file.path),
            isFallback: false,
          );
        }
      } catch (_) {}
      return resolveFallback();
    }

    if (_isContentUri(raw)) {
      if (_useLegacyContentUriCheckerOnly) {
        final readable = await _isContentUriReadable(raw);
        if (readable) {
          return ResolvedNotificationArtwork(
            artUri: Uri.parse(raw),
            extras: <String, dynamic>{'loadThumbnailUri': raw},
            isFallback: false,
          );
        }
        return resolveFallback();
      }

      final extractedUri = await _resolveContentArtworkFileUri(raw);
      if (extractedUri != null) {
        return ResolvedNotificationArtwork(
          artUri: extractedUri,
          isFallback: false,
        );
      }
      return resolveFallback();
    }

    final filePath = _extractLocalFilePath(raw);
    if (filePath != null && filePath.isNotEmpty) {
      try {
        final file = File(filePath);
        if (await file.exists() && await file.length() > 0) {
          return ResolvedNotificationArtwork(
            artUri: Uri.file(file.path),
            isFallback: false,
          );
        }
      } catch (_) {}
    }

    return resolveFallback();
  }

  /// Materializes and returns a `file://` URI pointing to the bundled Pawse
  /// artwork PNG so Android Media Notification & Lock Screen always show clean
  /// artwork even when a track has no embedded cover.
  Future<ResolvedNotificationArtwork> resolveFallback() async {
    final cached = _cachedFallbackUri;
    if (cached != null) {
      try {
        final f = File(cached.toFilePath());
        if (await f.exists() && await f.length() > 0) {
          return ResolvedNotificationArtwork(artUri: cached, isFallback: true);
        }
      } catch (_) {}
    }

    final pending = _fallbackFuture ??= _ensureFallbackFileUri();
    Uri? resolved;
    try {
      resolved = await pending;
    } finally {
      if (identical(_fallbackFuture, pending)) {
        _fallbackFuture = null;
      }
    }
    return ResolvedNotificationArtwork(
      artUri: resolved,
      isFallback: true,
    );
  }

  Future<Uri?> _ensureFallbackFileUri() async {
    try {
      final file = await _fallbackFileProvider();
      if (await file.exists() && await file.length() > 0) {
        final uri = Uri.file(file.path);
        _cachedFallbackUri = uri;
        return uri;
      }
      final bytes = await _assetBytesLoader();
      if (bytes.isEmpty) return null;
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsBytes(bytes, flush: true);
      final uri = Uri.file(file.path);
      _cachedFallbackUri = uri;
      return uri;
    } catch (_) {
      return null;
    }
  }

  Future<Uri?> _resolveContentArtworkFileUri(String uri) async {
    if (_contentArtworkFileCache.containsKey(uri)) {
      final cached = _contentArtworkFileCache.remove(uri);
      _contentArtworkFileCache[uri] = cached;
      if (cached != null) {
        try {
          final file = File(cached.toFilePath());
          if (await file.exists() && await file.length() > 0) {
            return cached;
          }
        } catch (_) {}
        _contentArtworkFileCache.remove(uri);
      } else {
        return null;
      }
    }

    Uri? resolvedUri;
    try {
      final filePath = await _contentArtworkFileExtractor(
        uri,
        maxSizePx: maxNotificationArtworkSizePx,
      );
      if (filePath != null && filePath.isNotEmpty) {
        final file = File(filePath);
        if (await file.exists() && await file.length() > 0) {
          resolvedUri = Uri.file(file.path);
        }
      }
    } catch (_) {
      resolvedUri = null;
    }

    _contentArtworkFileCache[uri] = resolvedUri;
    while (_contentArtworkFileCache.length > maxContentCacheEntries) {
      _contentArtworkFileCache.remove(_contentArtworkFileCache.keys.first);
    }
    return resolvedUri;
  }

  Future<bool> _isContentUriReadable(String uri) async {
    final cached = _contentUriReadableCache.remove(uri);
    if (cached != null) {
      _contentUriReadableCache[uri] = cached;
      return cached;
    }
    var readable = false;
    try {
      readable = await _contentUriChecker(uri);
    } catch (_) {
      readable = false;
    }
    _contentUriReadableCache[uri] = readable;
    while (_contentUriReadableCache.length > maxContentCacheEntries) {
      _contentUriReadableCache.remove(_contentUriReadableCache.keys.first);
    }
    return readable;
  }

  static bool _isContentUri(String raw) =>
      raw.toLowerCase().startsWith('content://');

  static String? _extractLocalFilePath(String raw) {
    if (raw.toLowerCase().startsWith('file://')) {
      final parsed = Uri.tryParse(raw);
      if (parsed == null) return null;
      try {
        return parsed.toFilePath();
      } catch (_) {
        return null;
      }
    }
    if (raw.contains('://')) return null;
    return raw;
  }
}
