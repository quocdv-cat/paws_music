import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

class GlassContainer extends ConsumerWidget {
  const GlassContainer({
    super.key,
    required this.child,
    this.borderRadius,
    this.padding,
    this.margin,
    this.tintColor,
    this.blurOverride,
    this.showBorder = true,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? tintColor;
  final double? blurOverride;
  final bool showBorder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance =
        ref.watch(appearanceSettingsProvider.select((s) => s.value)) ??
            const AppearanceSettings();
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final effectiveRadius = borderRadius ?? BorderRadius.circular(16);

    final baseTint = tintColor ??
        (isDark
            ? theme.colorScheme.surfaceContainerHigh
            : theme.colorScheme.surface);

    final borderSide = showBorder
        ? Border.all(
            color: Colors.white.withValues(alpha: isDark ? 0.14 : 0.35),
            width: 0.8,
          )
        : null;

    if (!appearance.useGlassEffect || (blurOverride ?? appearance.glassBlur) <= 0.0) {
      return Container(
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(
          color: baseTint.withValues(alpha: isDark ? 0.88 : 0.94),
          borderRadius: effectiveRadius,
          border: borderSide,
        ),
        child: child,
      );
    }

    final blur = blurOverride ?? appearance.glassBlur;
    final tintOpacity = (appearance.glassOpacity + (isDark ? 0.25 : 0.45)).clamp(0.10, 0.88);

    Widget content = BackdropFilter(
      filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: baseTint.withValues(alpha: tintOpacity),
          borderRadius: effectiveRadius,
          border: borderSide,
        ),
        child: child,
      ),
    );

    if (margin != null) {
      content = Padding(padding: margin!, child: content);
    }

    return ClipRRect(
      borderRadius: effectiveRadius,
      child: content,
    );
  }
}
