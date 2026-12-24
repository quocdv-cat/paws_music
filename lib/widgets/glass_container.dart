import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../core/services/device/device_tier_service.dart';
import '../providers/device_tier_provider.dart';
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
    this.freezeDuringMotion = false,
  });

  final Widget child;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final Color? tintColor;
  final double? blurOverride;
  final bool showBorder;

  /// When true, skips [BackdropFilter] and renders a crisp translucent tonal
  /// gradient surface with a 1px specular border to avoid GPU blur cost during
  /// active transitions or scrolling.
  final bool freezeDuringMotion;

  static const double _fasterGlassMaxSigma = 12.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance =
        ref.watch(appearanceSettingsProvider.select((s) => s.value)) ??
            const AppearanceSettings();
    final deviceTier =
        ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
    final fasterGlass = ref.watch(shouldUseFasterGlassProvider);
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
    final skipBlurForPerformance =
        freezeDuringMotion || deviceTier == DeviceTier.lowEnd;
    final effectiveBlur =
        fasterGlass ? rawBlur.clamp(0.0, _fasterGlassMaxSigma) : rawBlur;
    final useGlass = appearance.useGlassEffect &&
        !skipBlurForPerformance &&
        effectiveBlur > 0.0;
    final useTonalGlassFallback = appearance.useGlassEffect &&
        skipBlurForPerformance &&
        rawBlur > 0.0;

    final borderSide = showBorder
        ? Border.all(
            color: useGlass
                ? Colors.white.withValues(alpha: isDark ? 0.16 : 0.48)
                : useTonalGlassFallback
                    ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.44)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.55)),
            width: useTonalGlassFallback ? 1.0 : 0.9,
          )
        : null;

    final tintOpacity =
        (appearance.glassOpacity + (isDark ? 0.25 : 0.45)).clamp(0.10, 0.88);
    final tonalFallbackOpacity =
        (appearance.glassOpacity + (isDark ? 0.54 : 0.64)).clamp(0.72, 0.94);
    final surfaceColor = useGlass
        ? baseTint.withValues(alpha: tintOpacity)
        : useTonalGlassFallback
            ? baseTint.withValues(alpha: tonalFallbackOpacity)
            : baseTint.withValues(alpha: isDark ? 0.90 : 0.96);

    final topHighlight = useGlass
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: isDark ? 0.09 : 0.28),
            surfaceColor,
          )
        : useTonalGlassFallback
            ? Color.alphaBlend(
                Colors.white.withValues(alpha: isDark ? 0.08 : 0.22),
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
        : useTonalGlassFallback
            ? Color.alphaBlend(
                Colors.black.withValues(alpha: isDark ? 0.10 : 0.03),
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
            sigmaX: effectiveBlur,
            sigmaY: effectiveBlur,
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
