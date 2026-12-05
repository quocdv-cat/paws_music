import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/media/artwork_disk_cache.dart';

/// Cache key combining normalized artwork path/URL and target [Brightness].
typedef PaletteCacheKey = ({String artworkPath, Brightness brightness});

/// Extracted palette colors derived from album artwork.
@immutable
class DynamicArtworkPalette {
  const DynamicArtworkPalette({
    required this.accentColor,
    required this.backdropColor,
    required this.containerColor,
    required this.surfaceColor,
    required this.borderTintColor,
  });

  static const Color defaultWarmBackdrop = Color(0xFF2B241E);

  final Color accentColor;
  final Color backdropColor;
  final Color containerColor;
  final Color surfaceColor;
  final Color borderTintColor;

  /// Builds a [DynamicArtworkPalette] from Flutter's quantized [ColorScheme].
  factory DynamicArtworkPalette.fromColorScheme(
    ColorScheme scheme, {
    Color fallbackBackdrop = defaultWarmBackdrop,
  }) {
    final backdrop = Color.lerp(
          scheme.primaryContainer,
          scheme.surface,
          0.35,
        ) ??
        fallbackBackdrop;
    final borderTint = Color.lerp(
          scheme.primary,
          scheme.primaryContainer,
          0.35,
        ) ??
        scheme.primary;
    return DynamicArtworkPalette(
      accentColor: scheme.primary,
      backdropColor: backdrop,
      containerColor: scheme.primaryContainer,
      surfaceColor: scheme.surface,
      borderTintColor: borderTint,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is DynamicArtworkPalette &&
        other.accentColor == accentColor &&
        other.backdropColor == backdropColor &&
        other.containerColor == containerColor &&
        other.surfaceColor == surfaceColor &&
        other.borderTintColor == borderTintColor;
  }

  @override
  int get hashCode => Object.hash(
        accentColor,
        backdropColor,
        containerColor,
        surfaceColor,
        borderTintColor,
      );
}

typedef PaletteExtractor = Future<DynamicArtworkPalette?> Function(
  String artworkPath,
  Brightness brightness,
);

/// Service that extracts and caches dynamic artwork palettes using a bounded
/// 32-entry LRU cache keyed by `(artworkPath, brightness)`.
class DynamicArtworkPaletteService {
  DynamicArtworkPaletteService({
    this.maxEntries = defaultMaxEntries,
    this.extractor,
    this.allowNetworkInTests = false,
  }) : assert(maxEntries > 0);

  static const int defaultMaxEntries = 32;
  static const int extractDimension = 64;

  static final DynamicArtworkPaletteService instance =
      DynamicArtworkPaletteService();

  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final int maxEntries;
  final PaletteExtractor? extractor;
  final bool allowNetworkInTests;

  final LinkedHashMap<PaletteCacheKey, DynamicArtworkPalette> _cache =
      LinkedHashMap<PaletteCacheKey, DynamicArtworkPalette>();
  final Map<PaletteCacheKey, Future<DynamicArtworkPalette?>> _inFlight =
      <PaletteCacheKey, Future<DynamicArtworkPalette?>>{};

  int get cacheLength => _cache.length;

  /// Keys ordered from least-recently-used to most-recently-used.
  @visibleForTesting
  List<PaletteCacheKey> get cachedKeys => List.unmodifiable(_cache.keys);

  @visibleForTesting
  bool containsKey(String? artworkPath, Brightness brightness) {
    final normalized = _normalizePath(artworkPath);
    if (normalized == null) return false;
    return _cache.containsKey((artworkPath: normalized, brightness: brightness));
  }

  void clearCache() {
    _cache.clear();
  }

  String? _normalizePath(String? artworkPath) {
    if (artworkPath == null) return null;
    final trimmed = artworkPath.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Returns a cached palette synchronously and promotes it to most-recently-used.
  DynamicArtworkPalette? getCached(String? artworkPath, Brightness brightness) {
    final normalized = _normalizePath(artworkPath);
    if (normalized == null) return null;
    final key = (artworkPath: normalized, brightness: brightness);
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing;
    }
    return existing;
  }

  /// Resolves the palette for `(artworkPath, brightness)` from the 32-entry LRU
  /// cache or extracts it via a 64x64 [ResizeImage] with singleflight deduplication.
  Future<DynamicArtworkPalette?> resolvePalette(
    String? artworkPath,
    Brightness brightness,
  ) {
    final normalized = _normalizePath(artworkPath);
    if (normalized == null) {
      return Future<DynamicArtworkPalette?>.value(null);
    }

    final cached = getCached(normalized, brightness);
    if (cached != null) {
      return Future<DynamicArtworkPalette?>.value(cached);
    }

    final key = (artworkPath: normalized, brightness: brightness);
    final existingInFlight = _inFlight[key];
    if (existingInFlight != null) {
      return existingInFlight;
    }

    final future = _extractAndCache(key);
    _inFlight[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    });
  }

  /// Builds a 64x64 downsampled [ResizeImage] provider for palette extraction.
  ImageProvider? buildResizedImageProvider(String artworkPath) {
    final normalized = _normalizePath(artworkPath);
    if (normalized == null) return null;

    if (ArtworkDiskCache.isNetworkUrl(normalized)) {
      final cachedFile = ArtworkDiskCache.instance.getCachedFileIfPresent(normalized);
      if (cachedFile != null && cachedFile.existsSync()) {
        return ResizeImage(
          FileImage(cachedFile),
          width: extractDimension,
          height: extractDimension,
        );
      }
      if (_isTestEnv && !allowNetworkInTests) {
        return null;
      }
      return ResizeImage(
        NetworkImage(normalized),
        width: extractDimension,
        height: extractDimension,
      );
    }

    final file = File(normalized);
    if (!file.existsSync()) {
      return null;
    }
    return ResizeImage(
      FileImage(file),
      width: extractDimension,
      height: extractDimension,
    );
  }

  Future<DynamicArtworkPalette?> _extractAndCache(PaletteCacheKey key) async {
    try {
      final DynamicArtworkPalette? palette;
      if (extractor != null) {
        palette = await extractor!(key.artworkPath, key.brightness);
      } else {
        final provider = buildResizedImageProvider(key.artworkPath);
        if (provider == null) {
          return null;
        }
        final scheme = await ColorScheme.fromImageProvider(
          provider: provider,
          brightness: key.brightness,
        );
        palette = DynamicArtworkPalette.fromColorScheme(scheme);
      }

      if (palette != null) {
        _putLru(key, palette);
      }
      return palette;
    } catch (_) {
      return null;
    }
  }

  void _putLru(PaletteCacheKey key, DynamicArtworkPalette palette) {
    if (_cache.containsKey(key)) {
      _cache.remove(key);
    } else if (_cache.length >= maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = palette;
  }
}

final dynamicArtworkPaletteServiceProvider =
    Provider<DynamicArtworkPaletteService>(
  (ref) => DynamicArtworkPaletteService.instance,
);

final dynamicArtworkPaletteProvider = FutureProvider.autoDispose
    .family<DynamicArtworkPalette?, PaletteCacheKey>((ref, key) {
  final service = ref.watch(dynamicArtworkPaletteServiceProvider);
  return service.resolvePalette(key.artworkPath, key.brightness);
});
