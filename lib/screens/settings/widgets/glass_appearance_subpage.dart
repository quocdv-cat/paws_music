import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/animation/app_motion.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/device/device_tier_service.dart';
import '../../../providers/device_tier_provider.dart';
import '../../../providers/download_progress_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../repositories/settings_repository.dart';
import '../../../widgets/glass_container.dart';

/// Builds the widget list for the Settings -> Glass & Appearance subpage,
/// preserving live preview, sliders, toggles, and all stable widget keys.
List<Widget> buildGlassAppearanceSubpageChildren({
  required BuildContext context,
  required WidgetRef ref,
  required AppStrings strings,
  required String Function(ThemeMode, AppStrings) getThemeModeName,
  required void Function(BuildContext, WidgetRef, ThemeMode, AppStrings)
      showThemeModeDialog,
}) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final isVi = strings.language == AppLanguage.vi;
  final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
  final appearance =
      ref.watch(appearanceSettingsProvider).value ?? const AppearanceSettings();
  final deviceTier =
      ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
  final fasterGlass = ref.watch(shouldUseFasterGlassProvider);
  final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
  final glassSpec = GlassContainer.resolveSpec(
    appearance: appearance,
    deviceTier: deviceTier,
    fasterGlass: fasterGlass,
    reduceMotion: reduceMotion,
    isDark: isDark,
  );
  final glowBlur = AppMotion.resolveGlowBlur(
    appearance.glowIntensity,
    reduceMotion: reduceMotion,
  );

  final String glassStatusLabel;
  if (!appearance.useGlassEffect) {
    glassStatusLabel = isVi ? 'Đang tắt · Nền đặc' : 'Off · Solid surface';
  } else if (glassSpec.isPausedByReduceMotion) {
    glassStatusLabel = isVi
        ? 'Tạm tắt mờ do Giảm chuyển động'
        : 'Blur paused by Reduce Motion';
  } else if (glassSpec.isSkippedForLowEndFasterGlass) {
    glassStatusLabel = isVi
        ? 'Đang tắt mờ do Kính nhẹ hơn (tắt để bật lại)'
        : 'Blur skipped by Faster Glass (turn off to enable)';
  } else if (glassSpec.isBlurCappedByFasterGlass) {
    glassStatusLabel = isVi
        ? 'Đang giới hạn ${glassSpec.effectiveBlur.round()} px bởi Kính nhẹ hơn · Độ mờ ${(appearance.glassOpacity * 100).round()}%'
        : 'Capped at ${glassSpec.effectiveBlur.round()} px by Faster Glass · Tint ${(appearance.glassOpacity * 100).round()}%';
  } else {
    glassStatusLabel = isVi
        ? 'Độ mờ ${glassSpec.effectiveBlur.round()} px · Phủ ${(appearance.glassOpacity * 100).round()}%'
        : 'Blur ${glassSpec.effectiveBlur.round()} px · Tint ${(appearance.glassOpacity * 100).round()}%';
  }

  final String blurReadout = glassSpec.isBlurCappedByFasterGlass
      ? '${appearance.glassBlur.round()} px → ${glassSpec.effectiveBlur.round()} px'
      : '${appearance.glassBlur.round()} px';

  return [
    ListTile(
      title: Text(strings.themeMode),
      subtitle: Text(getThemeModeName(themeMode, strings)),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => showThemeModeDialog(context, ref, themeMode, strings),
    ),
    SwitchListTile(
      key: const ValueKey('settings_pure_black_switch'),
      title: Text(strings.pureBlackOled),
      subtitle: Text(strings.pureBlackOledDesc),
      value: appearance.usePureBlack,
      onChanged: (_) =>
          ref.read(appearanceSettingsProvider.notifier).togglePureBlack(),
    ),
    SwitchListTile(
      key: const ValueKey('settings_dynamic_color_switch'),
      title: Text(
        isVi ? 'Màu động Material You' : 'Material You Dynamic Color',
      ),
      subtitle: Text(
        isVi
            ? 'Đồng bộ màu nhấn theo hình nền trên Android 12+. Tự động dùng màu xanh Pawse trên phiên bản cũ hơn.'
            : 'Match accent colors to your wallpaper on Android 12+. Falls back to Pawse green on older Android versions.',
      ),
      value: ref.watch(useDynamicColorProvider).value ?? true,
      onChanged: (next) =>
          ref.read(useDynamicColorProvider.notifier).setEnabled(next),
    ),
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: ClipRRect(
        key: const ValueKey('settings_glass_live_preview'),
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          height: 112,
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      theme.colorScheme.primary.withValues(alpha: 0.92),
                      const Color(0xFF4F46E5),
                      const Color(0xFFEC4899),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: -18,
                top: -16,
                child: Container(
                  width: 78,
                  height: 78,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.amberAccent.withValues(alpha: 0.82),
                  ),
                ),
              ),
              Positioned(
                right: 12,
                bottom: -20,
                child: Container(
                  width: 86,
                  height: 86,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.cyanAccent.withValues(alpha: 0.78),
                  ),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: GlassContainer(
                    key: const ValueKey('settings_glass_preview_surface'),
                    borderRadius: BorderRadius.circular(20),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: theme.colorScheme.primary
                                .withValues(alpha: 0.24),
                            boxShadow: glowBlur > 0.1
                                ? [
                                    BoxShadow(
                                      color: theme.colorScheme.primary
                                          .withValues(alpha: 0.55),
                                      blurRadius: glowBlur,
                                      spreadRadius: 1,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Icon(
                            Icons.blur_on_rounded,
                            color: theme.colorScheme.onSurface,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isVi
                                    ? 'Xem trước kính mờ'
                                    : 'Live Glass Preview',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                glassStatusLabel,
                                key: const ValueKey(
                                  'settings_glass_preview_status',
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurface
                                      .withValues(alpha: 0.80),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    SwitchListTile(
      key: const ValueKey('settings_glass_effect_switch'),
      title: Text(strings.liquidGlassUi),
      subtitle: Text(strings.liquidGlassUiDesc),
      value: appearance.useGlassEffect,
      onChanged: (_) =>
          ref.read(appearanceSettingsProvider.notifier).toggleGlassEffect(),
    ),
    SwitchListTile(
      key: const ValueKey('settings_faster_glass_switch'),
      title: Text(
        isVi ? 'Kính nhẹ hơn' : 'Faster Glass',
      ),
      subtitle: Text(
        isVi
            ? 'Giới hạn độ mờ ở 12 px để cuộn mượt hơn (tắt để dùng tối đa 30 px)'
            : 'Caps blur at 12 px for smoother scrolling (turn off for full 30 px blur)',
      ),
      value: fasterGlass,
      onChanged: (next) =>
          ref.read(fasterGlassProvider.notifier).setMode(next),
    ),
    if (appearance.useGlassEffect) ...[
      const SizedBox(height: 8),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: Text(strings.glassBlur)),
            Text(
              blurReadout,
              key: const ValueKey('settings_glass_blur_value'),
            ),
          ],
        ),
      ),
      Slider(
        key: const ValueKey('settings_glass_blur_slider'),
        value: appearance.glassBlur,
        min: 0,
        max: 30,
        divisions: 15,
        onChanged: (v) =>
            ref.read(appearanceSettingsProvider.notifier).setGlassBlur(v),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: Text(strings.glassOpacity)),
            Text(
              '${(appearance.glassOpacity * 100).round()}%',
              key: const ValueKey('settings_glass_opacity_value'),
            ),
          ],
        ),
      ),
      Slider(
        key: const ValueKey('settings_glass_opacity_slider'),
        value: appearance.glassOpacity,
        min: 0.05,
        max: 0.50,
        divisions: 9,
        onChanged: (v) =>
            ref.read(appearanceSettingsProvider.notifier).setGlassOpacity(v),
      ),
    ],
    const Divider(),
    Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Text(
        strings.motionAndLyricsHeader,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    SwitchListTile(
      key: const ValueKey('settings_lyrics_animation_switch'),
      title: Text(strings.lyricsAnimationTitle),
      subtitle: Text(strings.lyricsAnimationSub),
      value: appearance.enableLyricsAnimation,
      onChanged: (_) => ref
          .read(appearanceSettingsProvider.notifier)
          .toggleEnableLyricsAnimation(),
    ),
    SwitchListTile(
      key: const ValueKey('settings_reduce_motion_switch'),
      title: Text(strings.reduceMotionTitle),
      subtitle: Text(strings.reduceMotionSub),
      value: appearance.reduceMotion,
      onChanged: (_) =>
          ref.read(appearanceSettingsProvider.notifier).toggleReduceMotion(),
    ),
    const SizedBox(height: 8),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(strings.glowIntensityTitle)),
          Text('${(appearance.glowIntensity * 100).round()}%'),
        ],
      ),
    ),
    Slider(
      key: const ValueKey('settings_glow_intensity_slider'),
      value: appearance.glowIntensity,
      min: 0.0,
      max: 1.0,
      divisions: 20,
      onChanged: (v) =>
          ref.read(appearanceSettingsProvider.notifier).setGlowIntensity(v),
    ),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(strings.lyricsAnimSpeedTitle)),
          Text('${appearance.lyricsAnimationSpeed.toStringAsFixed(2)}x'),
        ],
      ),
    ),
    Slider(
      key: const ValueKey('settings_lyrics_speed_slider'),
      value: appearance.lyricsAnimationSpeed,
      min: 0.7,
      max: 1.4,
      divisions: 14,
      onChanged: (v) => ref
          .read(appearanceSettingsProvider.notifier)
          .setLyricsAnimationSpeed(v),
    ),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(strings.bgBlurIntensityTitle)),
          Text('${(appearance.backgroundBlurIntensity * 100).round()}%'),
        ],
      ),
    ),
    Slider(
      key: const ValueKey('settings_bg_blur_slider'),
      value: appearance.backgroundBlurIntensity,
      min: 0.0,
      max: 1.5,
      divisions: 15,
      onChanged: (v) => ref
          .read(appearanceSettingsProvider.notifier)
          .setBackgroundBlurIntensity(v),
    ),
    SwitchListTile(
      key: const ValueKey('settings_animated_artwork_switch'),
      title: Text(strings.animatedArtworkTitle),
      subtitle: Text(strings.animatedArtworkSub),
      value: appearance.animatedArtwork,
      onChanged: (_) => ref
          .read(appearanceSettingsProvider.notifier)
          .toggleAnimatedArtwork(),
    ),
  ];
}
