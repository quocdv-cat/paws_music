import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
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
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final effectiveRadius = borderRadius ?? BorderRadius.circular(16);

    final baseTint = tintColor ??
        (isDark
            ? theme.colorScheme.surfaceContainerHigh
            : theme.colorScheme.surface);

    final baseBlur = (blurOverride ?? appearance.glassBlur).clamp(0.0, 30.0);
    final rawBlur =
        (baseBlur * appearance.backgroundBlurIntensity).clamp(0.0, 45.0);
    final useGlass = appearance.useGlassEffect && rawBlur > 0.0;

    final borderSide = showBorder
        ? Border.all(
            color: useGlass
                ? Colors.white.withValues(alpha: isDark ? 0.16 : 0.48)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.55)),
            width: 0.9,
          )
        : null;

    final tintOpacity =
        (appearance.glassOpacity + (isDark ? 0.25 : 0.45)).clamp(0.10, 0.88);
    final surfaceColor = useGlass
        ? baseTint.withValues(alpha: tintOpacity)
        : baseTint.withValues(alpha: isDark ? 0.90 : 0.96);

    final topHighlight = useGlass
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: isDark ? 0.09 : 0.28),
            surfaceColor,
          )
        : Color.alphaBlend(
            Colors.white.withValues(alpha: isDark ? 0.03 : 0.10),
            surfaceColor,
          );

    final bottomShade = useGlass
        ? Color.alphaBlend(
            Colors.black.withValues(alpha: isDark ? 0.08 : 0.02),
            surfaceColor,
          )
        : surfaceColor;

    final animDuration = AppMotion.resolveDuration(
      const Duration(milliseconds: 220),
      reduceMotion: reduceMotion,
    );

    Widget surface = AnimatedContainer(
      duration: animDuration,
      curve: Curves.easeOutCubic,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: effectiveRadius,
        border: borderSide,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [topHighlight, surfaceColor, bottomShade],
          stops: const [0.0, 0.35, 1.0],
        ),
      ),
      child: child,
    );

    if (useGlass) {
      surface = ClipRRect(
        borderRadius: effectiveRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: rawBlur,
            sigmaY: rawBlur,
            tileMode: TileMode.clamp,
          ),
          child: surface,
        ),
      );
    }

    if (margin != null) {
      surface = Padding(padding: margin!, child: surface);
    }

    return surface;
  }
}
