import 'package:flutter/material.dart';

import '../../repositories/settings_repository.dart';

/// Centralized motion design tokens, spring physics presets, and
/// accessibility helpers for Pawse's dark liquid-glass interface.
abstract final class AppMotion {
  // ==================== Durations ====================

  static const Duration instant = Duration.zero;
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration medium = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 380);
  static const Duration expressive = Duration(milliseconds: 520);
  static const Duration pageTransition = Duration(milliseconds: 280);
  static const Duration lyricsWordFade = Duration(milliseconds: 180);
  static const Duration lyricsLineScroll = Duration(milliseconds: 340);

  // ==================== Curves ====================

  static const Curve standard = Curves.easeOutCubic;
  static const Curve decelerate = Curves.easeOutQuart;
  static const Curve accelerate = Curves.easeInCubic;
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;
  static const Curve lyricsCurve = Curves.easeOutCubic;
  static const Curve glowCurve = Curves.easeInOutSine;

  // ==================== Spring Presets ====================

  static const SpringDescription gentle = SpringDescription(
    mass: 1.0,
    stiffness: 180.0,
    damping: 22.0,
  );

  static const SpringDescription snappy = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 28.0,
  );

  static const SpringDescription lyrics = SpringDescription(
    mass: 0.9,
    stiffness: 260.0,
    damping: 24.0,
  );

  static const SpringDescription sheet = SpringDescription(
    mass: 1.0,
    stiffness: 280.0,
    damping: 30.0,
  );

  // ==================== Scale / Glow / Blur Constants ====================

  static const double pressScaleDown = 0.96;
  static const double pressScaleSubtle = 0.98;
  static const double activeLineScale = 1.03;
  static const double activeWordScale = 1.06;
  static const double activeLineLiftY = -2.5;

  static const double defaultGlowIntensity = 0.75;
  static const double maxGlowBlurRadius = 18.0;
  static const double maxGlowSpreadRadius = 2.0;

  static const double defaultLyricsBlur = 1.8;
  static const double defaultGlassBlur = 16.0;
  static const double defaultBackgroundBlur = 44.0;

  static const double distantLineOpacity = 0.34;
  static const double nearbyLineOpacity = 0.62;

  // ==================== Helpers ====================

  /// Returns `true` if motion should be reduced either by the system
  /// accessibility setting (`MediaQuery.disableAnimationsOf`) or by the user's
  /// persisted [AppearanceSettings.reduceMotion] preference.
  static bool shouldReduceMotion(
    BuildContext context, [
    AppearanceSettings? appearance,
  ]) {
    if (appearance?.reduceMotion ?? false) {
      return true;
    }
    return MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  /// Resolves an animation [Duration] scaled by [speed], collapsing to
  /// [Duration.zero] when [reduceMotion] is enabled.
  static Duration resolveDuration(
    Duration base, {
    double speed = 1.0,
    bool reduceMotion = false,
  }) {
    if (reduceMotion || base <= Duration.zero) {
      return Duration.zero;
    }
    final safeSpeed = speed.isFinite ? speed.clamp(0.5, 2.0) : 1.0;
    return Duration(microseconds: (base.inMicroseconds / safeSpeed).round());
  }

  /// Scales [base] spring stiffness and damping proportionally to [speed]
  /// while preserving the spring's damping ratio.
  static SpringDescription scaleSpring(
    SpringDescription base,
    double speed,
  ) {
    final safeSpeed = speed.isFinite ? speed.clamp(0.5, 2.0) : 1.0;
    if ((safeSpeed - 1.0).abs() < 0.001) {
      return base;
    }
    return SpringDescription(
      mass: base.mass,
      stiffness: base.stiffness * safeSpeed * safeSpeed,
      damping: base.damping * safeSpeed,
    );
  }

  /// Computes the effective glow blur radius from [glowIntensity] (0.0..1.0).
  static double resolveGlowBlur(
    double glowIntensity, {
    bool reduceMotion = false,
  }) {
    if (reduceMotion || !glowIntensity.isFinite) {
      return 0.0;
    }
    return maxGlowBlurRadius * glowIntensity.clamp(0.0, 1.0);
  }

  /// Computes effective background blur sigma from [backgroundBlurIntensity]
  /// (0.0..1.5), returning `0.0` when [reduceMotion] is enabled.
  static double resolveBackgroundBlur(
    double backgroundBlurIntensity, {
    double baseBlur = defaultBackgroundBlur,
    bool reduceMotion = false,
  }) {
    if (reduceMotion || !backgroundBlurIntensity.isFinite) {
      return 0.0;
    }
    return (baseBlur * backgroundBlurIntensity.clamp(0.0, 1.5)).clamp(0.0, 72.0);
  }
}
