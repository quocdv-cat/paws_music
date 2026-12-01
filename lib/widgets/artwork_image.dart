import 'dart:io';

import 'package:flutter/material.dart';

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
          cacheWidth: targetCacheWidth,
          cacheHeight: targetCacheHeight,
          errorBuilder: (context, error, stackTrace) => _buildPlaceholder(theme),
          loadingBuilder: (context, child, loadingProgress) {
            if (loadingProgress == null) return child;
            return _buildPlaceholder(theme);
          },
        );
      } else {
        final file = File(path);
        imageWidget = Image.file(
          file,
          width: effectiveWidth,
          height: effectiveHeight,
          fit: fit,
          cacheWidth: targetCacheWidth,
          cacheHeight: targetCacheHeight,
          errorBuilder: (context, error, stackTrace) => _buildPlaceholder(theme),
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) {
              return child;
            }
            return _buildPlaceholder(theme);
          },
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

