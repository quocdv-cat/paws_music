import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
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
class ArtworkImage extends StatelessWidget {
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
  });

  final String? artworkPath;
  final double? size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget? placeholder;
  final double? iconSize;

  double get effectiveWidth => width ?? size ?? 48.0;
  double get effectiveHeight => height ?? size ?? 48.0;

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

    final targetCacheWidth = effectiveWidth.isFinite
        ? (effectiveWidth * pixelRatio).round().clamp(64, 1024)
        : (320 * pixelRatio).round().clamp(64, 1024);
    final targetCacheHeight = effectiveHeight.isFinite
        ? (effectiveHeight * pixelRatio).round().clamp(64, 1024)
        : (320 * pixelRatio).round().clamp(64, 1024);

    Widget imageWidget;

    if (artworkPath != null && artworkPath!.trim().isNotEmpty) {
      final path = artworkPath!.trim();
      if (path.startsWith('http://') || path.startsWith('https://')) {
        imageWidget = Image.network(
          path,
          width: effectiveWidth,
          height: effectiveHeight,
          fit: fit,
          gaplessPlayback: true,
          cacheWidth: targetCacheWidth,
          cacheHeight: targetCacheHeight,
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
      } else {
        final file = File(path);
        imageWidget = Image.file(
          file,
          width: effectiveWidth,
          height: effectiveHeight,
          fit: fit,
          gaplessPlayback: true,
          cacheWidth: targetCacheWidth,
          cacheHeight: targetCacheHeight,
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

    if (borderRadius != null) {
      return ClipRRect(
        borderRadius: borderRadius!,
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
    if (wasSynchronouslyLoaded || disableAnimations) {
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
    if (placeholder != null) return placeholder!;

    final effectiveIconSize = iconSize ??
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

