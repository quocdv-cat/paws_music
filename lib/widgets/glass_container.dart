import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../core/services/device/device_tier_service.dart';
import '../providers/device_tier_provider.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

/// Resolved glass rendering parameters shared across [GlassContainer],
/// frosted pills/buttons, and the Settings Live Glass Preview.
@immutable
class GlassRenderSpec {
  const GlassRenderSpec({
    required this.requestedBlur,
    required this.effectiveBlur,
    required this.useBackdropFilter,
    required this.useTonalGlassFallback,
    required this.isBlurCappedByFasterGlass,
    required this.isPausedByReduceMotion,
    required this.isSkippedForLowEndFasterGlass,
    required this.tintOpacity,
    required this.tonalFallbackOpacity,
  });

  final double requestedBlur;
  final double effectiveBlur;
  final bool useBackdropFilter;
  final bool useTonalGlassFallback;
  final bool isBlurCappedByFasterGlass;
  final bool isPausedByReduceMotion;
  final bool isSkippedForLowEndFasterGlass;
  final double tintOpacity;
  final double tonalFallbackOpacity;
}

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

  static const double fasterGlassMaxSigma = 12.0;
  static const double minActiveBlurSigma = 0.01;

  /// Single source of truth for resolving effective glass blur, BackdropFilter
  /// activation, and tint opacity from user appearance settings + device tier.
  static GlassRenderSpec resolveSpec({
    required AppearanceSettings appearance,
    required DeviceTier deviceTier,
    required bool fasterGlass,
    required bool reduceMotion,
    required bool isDark,
    bool freezeDuringMotion = false,
    double? blurOverride,
  }) {
    final requestedBlur = (blurOverride ?? appearance.glassBlur).clamp(0.0, 30.0);
    final skippedForLowEndFasterGlass =
        deviceTier == DeviceTier.lowEnd && fasterGlass;
    final skipBlurForPerformance =
        freezeDuringMotion || skippedForLowEndFasterGlass;
    final isPausedByReduceMotion = appearance.useGlassEffect && reduceMotion;

    final double effectiveBlur;
    if (!appearance.useGlassEffect ||
        reduceMotion ||
        skipBlurForPerformance ||
        requestedBlur <= minActiveBlurSigma) {
      effectiveBlur = 0.0;
    } else if (fasterGlass) {
      effectiveBlur = requestedBlur.clamp(0.0, fasterGlassMaxSigma);
    } else {
      effectiveBlur = requestedBlur;
    }

    final useBackdropFilter = effectiveBlur > minActiveBlurSigma;
    final useTonalGlassFallback = appearance.useGlassEffect &&
        !useBackdropFilter &&
        requestedBlur > minActiveBlurSigma &&
        (skipBlurForPerformance || reduceMotion);
    final isBlurCappedByFasterGlass = useBackdropFilter &&
        fasterGlass &&
        requestedBlur > fasterGlassMaxSigma + minActiveBlurSigma;

    final tintOpacity = isDark
        ? appearance.glassOpacity.clamp(0.05, 0.60)
        : (appearance.glassOpacity * 1.15).clamp(0.08, 0.65);
    final tonalFallbackOpacity =
        (appearance.glassOpacity + (isDark ? 0.54 : 0.64)).clamp(0.68, 0.94);

    return GlassRenderSpec(
      requestedBlur: requestedBlur,
      effectiveBlur: effectiveBlur,
      useBackdropFilter: useBackdropFilter,
      useTonalGlassFallback: useTonalGlassFallback,
      isBlurCappedByFasterGlass: isBlurCappedByFasterGlass,
      isPausedByReduceMotion: isPausedByReduceMotion,
      isSkippedForLowEndFasterGlass:
          appearance.useGlassEffect && !reduceMotion && skippedForLowEndFasterGlass,
      tintOpacity: tintOpacity,
      tonalFallbackOpacity: tonalFallbackOpacity,
    );
  }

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

    final spec = resolveSpec(
      appearance: appearance,
      deviceTier: deviceTier,
      fasterGlass: fasterGlass,
      reduceMotion: reduceMotion,
      isDark: isDark,
      freezeDuringMotion: freezeDuringMotion,
      blurOverride: blurOverride,
    );
    final useGlass = spec.useBackdropFilter;
    final useTonalGlassFallback = spec.useTonalGlassFallback;

    final borderSide = showBorder
        ? Border.all(
            color: useGlass
                ? Colors.white.withValues(alpha: isDark ? 0.18 : 0.48)
                : useTonalGlassFallback
                    ? Colors.white.withValues(alpha: isDark ? 0.14 : 0.44)
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.10)
                        : theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.55)),
            width: useTonalGlassFallback ? 1.0 : 0.9,
          )
        : null;

    final surfaceColor = useGlass
        ? baseTint.withValues(alpha: spec.tintOpacity)
        : useTonalGlassFallback
            ? baseTint.withValues(alpha: spec.tonalFallbackOpacity)
            : baseTint.withValues(alpha: isDark ? 0.96 : 0.98);

    final topHighlight = useGlass
        ? Color.alphaBlend(
            Colors.white.withValues(alpha: isDark ? 0.06 : 0.18),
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
            Colors.black.withValues(alpha: isDark ? 0.04 : 0.02),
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
      surface = RepaintBoundary(
        child: ClipRRect(
          borderRadius: effectiveRadius,
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: spec.effectiveBlur,
              sigmaY: spec.effectiveBlur,
              tileMode: TileMode.clamp,
            ),
            child: surface,
          ),
        ),
      );
    }

    if (margin != null) {
      surface = Padding(padding: margin!, child: surface);
    }

    return surface;
  }
}
