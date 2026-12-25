import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../core/services/media/artwork_disk_cache.dart';
import '../providers/settings_provider.dart';

Widget _buildWithReduceMotion(
  BuildContext context,
  Widget Function(BuildContext context, bool reduceMotion) builder,
) {
  var hasScope = false;
  try {
    ProviderScope.containerOf(context, listen: false);
    hasScope = true;
  } catch (_) {
    hasScope = false;
  }

  if (hasScope) {
    return Consumer(
      builder: (context, ref, _) {
        final appearance = ref.watch(
          appearanceSettingsProvider.select((s) => s.asData?.value),
        );
        final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
        return builder(context, reduceMotion);
      },
    );
  }

  return builder(context, AppMotion.shouldReduceMotion(context));
}

/// A performance-optimized widget for rendering artwork images.
///
/// Automatically downsamples images using [cacheWidth] and [cacheHeight]
/// to prevent loading multi-megabyte uncompressed bitmaps into memory.
/// Avoids synchronous disk I/O on the UI thread during scrolling.
class ArtworkImage extends StatefulWidget {
  const ArtworkImage({
    super.key,
    required this.artworkPath,
    this.size,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholder,
    this.iconSize,
    this.enableFrameFade = true,
    this.maxCacheDimension,
  });

  final String? artworkPath;
  final double? size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final double? iconSize;
  final bool enableFrameFade;
  final int? maxCacheDimension;

  /// Clears in-memory `content://` artwork bytes cache to trim background PSS.
  static void clearContentArtworkCache() {
    _ArtworkImageState._clearContentArtworkCache();
  }

  double get effectiveWidth => width ?? size ?? 48.0;
  double get effectiveHeight => height ?? size ?? 48.0;

  @override
  State<ArtworkImage> createState() => _ArtworkImageState();
}

class _ArtworkImageState extends State<ArtworkImage> {
  static const MethodChannel _mediaArtworkChannel =
      MethodChannel('com.example.paws_music/media_artwork');
  static const int _maxContentCacheEntries = 20;
  static const int _maxContentCacheBytes = 8 * 1024 * 1024;
  static final Map<String, Uint8List?> _contentArtworkCache =
      <String, Uint8List?>{};
  static int _contentArtworkCacheBytes = 0;

  static void _clearContentArtworkCache() {
    _contentArtworkCache.clear();
    _contentArtworkCacheBytes = 0;
  }

  static void _putContentArtworkCache(String uri, Uint8List? bytes) {
    if (_contentArtworkCache.containsKey(uri)) {
      final prev = _contentArtworkCache.remove(uri);
      _contentArtworkCacheBytes -= prev?.length ?? 0;
    }
    final nextLen = bytes?.length ?? 0;
    if (nextLen > _maxContentCacheBytes) {
      return;
    }
    while (_contentArtworkCache.isNotEmpty &&
        (_contentArtworkCache.length >= _maxContentCacheEntries ||
            _contentArtworkCacheBytes + nextLen > _maxContentCacheBytes)) {
      final oldestKey = _contentArtworkCache.keys.first;
      final removed = _contentArtworkCache.remove(oldestKey);
      _contentArtworkCacheBytes -= removed?.length ?? 0;
    }
    _contentArtworkCache[uri] = bytes;
    _contentArtworkCacheBytes += nextLen;
  }

  File? _cachedFile;
  String? _resolvedUrl;
  Uint8List? _contentArtworkBytes;
  String? _resolvedContentUri;

  @override
  void initState() {
    super.initState();
    _syncArtworkSources();
  }

  @override
  void didUpdateWidget(covariant ArtworkImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artworkPath != widget.artworkPath) {
      _syncArtworkSources();
    }
  }

  void _syncArtworkSources() {
    _syncOrWarmNetworkArtwork();
    _syncOrLoadContentArtwork();
  }

  static bool _isContentUri(String? path) =>
      path != null && path.trim().toLowerCase().startsWith('content://');

  void _syncOrLoadContentArtwork() {
    final rawPath = widget.artworkPath?.trim();
    if (!_isContentUri(rawPath)) {
      _resolvedContentUri = null;
      _contentArtworkBytes = null;
      return;
    }
    final uri = rawPath!;
    _resolvedContentUri = uri;
    if (_contentArtworkCache.containsKey(uri)) {
      final existing = _contentArtworkCache.remove(uri);
      _contentArtworkCache[uri] = existing;
      _contentArtworkBytes = existing;
      return;
    }
    _contentArtworkBytes = null;
    unawaited(_fetchContentArtwork(uri));
  }

  Future<void> _fetchContentArtwork(String uri) async {
    Uint8List? bytes;
    try {
      bytes = await _mediaArtworkChannel.invokeMethod<Uint8List>(
        'extractContentArtwork',
        <String, dynamic>{'uri': uri},
      );
    } catch (_) {
      bytes = null;
    }
    _putContentArtworkCache(uri, bytes);
    if (!mounted || _resolvedContentUri != uri || bytes == null) return;
    setState(() {
      _contentArtworkBytes = bytes;
    });
  }

  void _syncOrWarmNetworkArtwork() {
    final rawPath = widget.artworkPath?.trim();
    if (rawPath == null || !ArtworkDiskCache.isNetworkUrl(rawPath)) {
      _resolvedUrl = null;
      _cachedFile = null;
      return;
    }

    _resolvedUrl = rawPath;
    final syncCached = ArtworkDiskCache.instance.getCachedFileIfPresent(rawPath);
    _cachedFile = syncCached;
    unawaited(_warmOrTouchCache(rawPath, wasSyncHit: syncCached != null));
  }

  Future<void> _warmOrTouchCache(
    String url, {
    required bool wasSyncHit,
  }) async {
    final file = await ArtworkDiskCache.instance.getOrFetch(url);
    if (!mounted || _resolvedUrl != url) return;
    if (!wasSyncHit && file != null) {
      setState(() {
        _cachedFile = file;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _buildWithReduceMotion(
      context,
      (context, disableAnimations) => _buildImage(context, disableAnimations),
    );
  }

  Widget _buildImage(BuildContext context, bool disableAnimations) {
    final theme = Theme.of(context);
    final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final effectiveWidth = widget.effectiveWidth;
    final effectiveHeight = widget.effectiveHeight;

    final maxDim = (widget.maxCacheDimension ?? 768).clamp(64, 1280);
    final fallbackWidth = MediaQuery.maybeSizeOf(context)?.width ?? 360.0;
    final targetCacheWidth = effectiveWidth.isFinite
        ? (effectiveWidth * pixelRatio).round().clamp(64, maxDim)
        : (fallbackWidth * pixelRatio).round().clamp(64, maxDim);
    final targetCacheHeight = effectiveHeight.isFinite
        ? (effectiveHeight * pixelRatio).round().clamp(64, maxDim)
        : (fallbackWidth * pixelRatio).round().clamp(64, maxDim);
    final bool constrainByHeight =
        widget.fit == BoxFit.cover && targetCacheHeight >= targetCacheWidth;
    final int? decodeCacheWidth = constrainByHeight ? null : targetCacheWidth;
    final int? decodeCacheHeight = constrainByHeight ? targetCacheHeight : null;

    Widget imageWidget;

    if (widget.artworkPath != null && widget.artworkPath!.trim().isNotEmpty) {
      final path = widget.artworkPath!.trim();
      if (ArtworkDiskCache.isNetworkUrl(path)) {
        final diskFile =
            _resolvedUrl == path ? _cachedFile : null;
        if (diskFile != null) {
          imageWidget = Image.file(
            diskFile,
            width: effectiveWidth,
            height: effectiveHeight,
            fit: widget.fit,
            gaplessPlayback: true,
            cacheWidth: decodeCacheWidth,
            cacheHeight: decodeCacheHeight,
            errorBuilder: (context, error, stackTrace) =>
                _buildPlaceholder(theme),
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                _buildFrameWithFade(
              theme: theme,
              child: child,
              frame: frame,
              wasSynchronouslyLoaded: wasSynchronouslyLoaded,
              disableAnimations: disableAnimations,
            ),
          );
        } else {
          imageWidget = Image.network(
            path,
            width: effectiveWidth,
            height: effectiveHeight,
            fit: widget.fit,
            gaplessPlayback: true,
            cacheWidth: decodeCacheWidth,
            cacheHeight: decodeCacheHeight,
            errorBuilder: (context, error, stackTrace) =>
                _buildPlaceholder(theme),
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                _buildFrameWithFade(
              theme: theme,
              child: child,
              frame: frame,
              wasSynchronouslyLoaded: wasSynchronouslyLoaded,
              disableAnimations: disableAnimations,
            ),
          );
        }
      } else if (_isContentUri(path)) {
        final contentBytes =
            _resolvedContentUri == path ? _contentArtworkBytes : null;
        if (contentBytes != null && contentBytes.isNotEmpty) {
          imageWidget = Image.memory(
            contentBytes,
            width: effectiveWidth,
            height: effectiveHeight,
            fit: widget.fit,
            gaplessPlayback: true,
            cacheWidth: decodeCacheWidth,
            cacheHeight: decodeCacheHeight,
            errorBuilder: (context, error, stackTrace) =>
                _buildPlaceholder(theme),
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
                _buildFrameWithFade(
              theme: theme,
              child: child,
              frame: frame,
              wasSynchronouslyLoaded: wasSynchronouslyLoaded,
              disableAnimations: disableAnimations,
            ),
          );
        } else {
          imageWidget = _buildPlaceholder(theme);
        }
      } else {
        final file = File(path);
        imageWidget = Image.file(
          file,
          width: effectiveWidth,
          height: effectiveHeight,
          fit: widget.fit,
          gaplessPlayback: true,
          cacheWidth: decodeCacheWidth,
          cacheHeight: decodeCacheHeight,
          errorBuilder: (context, error, stackTrace) => _buildPlaceholder(theme),
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) =>
              _buildFrameWithFade(
            theme: theme,
            child: child,
            frame: frame,
            wasSynchronouslyLoaded: wasSynchronouslyLoaded,
            disableAnimations: disableAnimations,
          ),
        );
      }
    } else {
      imageWidget = _buildPlaceholder(theme);
    }

    if (widget.borderRadius != null) {
      return ClipRRect(
        borderRadius: widget.borderRadius!,
        child: SizedBox(
          width: effectiveWidth,
          height: effectiveHeight,
          child: imageWidget,
        ),
      );
    }

    return SizedBox(
      width: effectiveWidth,
      height: effectiveHeight,
      child: imageWidget,
    );
  }

  Widget _buildFrameWithFade({
    required ThemeData theme,
    required Widget child,
    required int? frame,
    required bool wasSynchronouslyLoaded,
    required bool disableAnimations,
  }) {
    if (wasSynchronouslyLoaded ||
        disableAnimations ||
        !widget.enableFrameFade) {
      return frame != null ? child : _buildPlaceholder(theme);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        _buildPlaceholder(theme),
        AnimatedOpacity(
          opacity: frame == null ? 0.0 : 1.0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: child,
        ),
      ],
    );
  }

  Widget _buildPlaceholder(ThemeData theme) {
    if (widget.placeholder != null) return widget.placeholder!;

    final effectiveWidth = widget.effectiveWidth;
    final effectiveHeight = widget.effectiveHeight;
    final effectiveIconSize = widget.iconSize ??
        (effectiveWidth.isFinite
            ? (effectiveWidth * 0.5).clamp(16.0, 48.0)
            : 44.0);

    return Container(
      width: effectiveWidth,
      height: effectiveHeight,
      color: theme.colorScheme.primaryContainer,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          size: effectiveIconSize,
          color: theme.colorScheme.onPrimaryContainer,
        ),
      ),
    );
  }
}

/// Smoothly transitions between album artworks on track changes (Next / Previous)
/// using a fade + subtle scale transition while honoring Reduce Motion.
class AnimatedArtworkSwitcher extends StatelessWidget {
  const AnimatedArtworkSwitcher({
    super.key,
    required this.artworkPath,
    this.artworkKey,
    this.size,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.placeholder,
    this.iconSize,
    this.duration = const Duration(milliseconds: 280),
    this.transitionScale = 0.94,
    this.maxCacheDimension,
    this.child,
  });

  final String? artworkPath;
  final Key? artworkKey;
  final double? size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final double? iconSize;
  final Duration duration;
  final double transitionScale;
  final int? maxCacheDimension;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return _buildWithReduceMotion(
      context,
      (context, disableAnimations) {
        final effectiveKey = artworkKey ?? ValueKey<String?>(artworkPath);

        final content = child != null
            ? KeyedSubtree(key: effectiveKey, child: child!)
            : ArtworkImage(
                key: effectiveKey,
                artworkPath: artworkPath,
                size: size,
                width: width,
                height: height,
                fit: fit,
                borderRadius: borderRadius,
                placeholder: placeholder,
                iconSize: iconSize,
                enableFrameFade: false,
                maxCacheDimension: maxCacheDimension,
              );

        return AnimatedSwitcher(
          duration: disableAnimations ? Duration.zero : duration,
          reverseDuration: disableAnimations ? Duration.zero : duration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) {
            if (disableAnimations) return child;
            final scaleAnimation = Tween<double>(
              begin: transitionScale,
              end: 1.0,
            ).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            );
            return FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: scaleAnimation,
                child: child,
              ),
            );
          },
          child: content,
        );
      },
    );
  }
}

