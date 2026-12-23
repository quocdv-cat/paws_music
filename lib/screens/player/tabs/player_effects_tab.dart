import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/audio/audio_player_service.dart';
import '../../../core/services/audio/sleep_timer_service.dart';
import '../../../providers/advanced_features_provider.dart';
import '../../../providers/lyrics_provider.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';

class _EffectsPreset {
  const _EffectsPreset({
    required this.id,
    required this.labelEn,
    required this.labelVi,
    required this.speed,
    required this.pitchSemitones,
    required this.reverb,
  });

  final String id;
  final String labelEn;
  final String labelVi;
  final double speed;
  final double pitchSemitones;
  final double reverb;
}

const List<_EffectsPreset> _effectsPresets = [
  _EffectsPreset(
    id: 'original',
    labelEn: 'Original',
    labelVi: 'Nguyên bản',
    speed: 1.0,
    pitchSemitones: 0.0,
    reverb: 0.0,
  ),
  _EffectsPreset(
    id: 'slowed_reverb',
    labelEn: 'Slowed + Reverb',
    labelVi: 'Slowed + Reverb',
    speed: 0.85,
    pitchSemitones: -2.2,
    reverb: 0.45,
  ),
  _EffectsPreset(
    id: 'sped_up',
    labelEn: 'Sped Up',
    labelVi: 'Sped Up',
    speed: 1.20,
    pitchSemitones: 2.0,
    reverb: 0.0,
  ),
  _EffectsPreset(
    id: 'nightcore',
    labelEn: 'Nightcore',
    labelVi: 'Nightcore',
    speed: 1.25,
    pitchSemitones: 3.4,
    reverb: 0.0,
  ),
  _EffectsPreset(
    id: 'deep_slowed',
    labelEn: 'Deep Slowed',
    labelVi: 'Deep Slowed',
    speed: 0.78,
    pitchSemitones: -3.8,
    reverb: 0.55,
  ),
];

/// Audio effects, lyrics delay, and sleep timer tab for the immersive player.
class PlayerEffectsTab extends ConsumerStatefulWidget {
  const PlayerEffectsTab({
    super.key,
    required this.accentColor,
    required this.onOpenEqualizer,
  });

  final Color accentColor;
  final VoidCallback onOpenEqualizer;

  @override
  ConsumerState<PlayerEffectsTab> createState() => _PlayerEffectsTabState();
}

class _PlayerEffectsTabState extends ConsumerState<PlayerEffectsTab> {
  static const List<int?> _sleepMinutesOptions = [null, 5, 15, 30, 45, 60];

  int? _selectedSleepMinutes;

  static double _pitchRatioToSemitones(double pitchRatio) {
    final safe = pitchRatio.clamp(0.5, 2.0);
    return (12.0 * (math.log(safe) / math.ln2)).clamp(-6.0, 6.0);
  }

  static double _semitonesToPitchRatio(double semitones) {
    return math.pow(2.0, semitones.clamp(-6.0, 6.0) / 12.0).toDouble();
  }

  static String _formatDecimal(double value, int decimals, {required bool isVi}) {
    final fixed = value.toStringAsFixed(decimals);
    return isVi ? fixed.replaceAll('.', ',') : fixed;
  }

  static String _formatSpeed(double speed, {required bool isVi}) {
    return '${_formatDecimal(speed, 2, isVi: isVi)}×';
  }

  static String _formatPitch(double semitones, {required bool isVi}) {
    final isZero = semitones.abs() < 0.05;
    final sign = (isZero || semitones > 0) ? '+' : '-';
    final mag = isZero ? 0.0 : semitones.abs();
    return '$sign${_formatDecimal(mag, 1, isVi: isVi)} st';
  }

  static String _formatReverb(double reverb, {required bool isVi}) {
    final pct = (reverb.clamp(0.0, 1.0) * 100).round();
    if (pct <= 0) {
      return isVi ? 'Tắt' : 'Off';
    }
    return '$pct%';
  }

  static String _formatDelay(int delayMs, {required bool isVi}) {
    final sign = delayMs >= 0 ? '+' : '-';
    final sec = (delayMs.abs() / 1000.0);
    return '$sign${_formatDecimal(sec, 2, isVi: isVi)} s';
  }

  int? _resolveActiveSleepMinutes(Duration? remaining) {
    if (remaining == null || remaining <= Duration.zero) {
      return null;
    }
    if (_selectedSleepMinutes != null) {
      return _selectedSleepMinutes;
    }
    final remainingMins = (remaining.inSeconds / 60.0).ceil();
    for (final opt in _sleepMinutesOptions) {
      if (opt != null && (remainingMins - opt).abs() <= 1) {
        return opt;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isVi = (ref.watch(appLanguageProvider).value ??
            ref.watch(appStringsProvider).language) ==
        AppLanguage.vi;
    final advNotifier = ref.read(advancedPlaybackSettingsProvider.notifier);
    final speed =
        (ref.watch(playbackSpeedProvider).asData?.value ?? 1.0).clamp(0.5, 2.0);
    final pitchRatio =
        (ref.watch(playbackPitchProvider).asData?.value ?? 1.0).clamp(0.5, 2.0);
    final pitchSemitones = _pitchRatioToSemitones(pitchRatio);
    final eqState = ref.watch(equalizerStateProvider).asData?.value;
    final reverb = (eqState?.reverb ?? 0.0).clamp(0.0, 1.0);
    final effectsStatus = ref.watch(audioEffectsStatusProvider).asData?.value;
    final reverbSupported = (effectsStatus?.hasProbedHardware == true)
        ? effectsStatus!.reverbSupported
        : (eqState?.reverbSupported ?? true);
    final delayMs = ref.watch(lyricsDelayMsProvider).clamp(-3000, 3000);
    final sleepRemaining = ref.watch(sleepTimerRemainingProvider).asData?.value;
    final skipSilence = ref.watch(
      advancedPlaybackSettingsProvider.select((s) => s.skipSilence),
    );
    final abLoop = ref.watch(abLoopProvider).asData?.value ?? const ABLoopState();

    final activeTint = Color.lerp(
          const Color(0xFFB8703B),
          widget.accentColor,
          0.38,
        ) ??
        const Color(0xFFB8703B);

    final activeSleepMinutes = _resolveActiveSleepMinutes(sleepRemaining);

    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.04, 0.92, 1.0],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isVi ? 'CẤU HÌNH SẴN' : 'PRESETS',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.64),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.9,
              ),
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _effectsPresets.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    _buildPresetPill(
                      preset: _effectsPresets[i],
                      isVi: isVi,
                      isActive: (speed - _effectsPresets[i].speed).abs() < 0.015 &&
                          (pitchSemitones - _effectsPresets[i].pitchSemitones)
                                  .abs() <
                              0.15 &&
                          (reverb - _effectsPresets[i].reverb).abs() < 0.03,
                      activeColor: activeTint,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        final preset = _effectsPresets[i];
                        advNotifier.setPlaybackSpeed(preset.speed);
                        advNotifier.setPitch(
                          _semitonesToPitchRatio(preset.pitchSemitones),
                        );
                        ref
                            .read(equalizerStateProvider.notifier)
                            .setReverb(preset.reverb);
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 18),
            _EffectSliderRow(
              label: isVi ? 'TỐC ĐỘ' : 'SPEED',
              valueText: _formatSpeed(speed, isVi: isVi),
              resetLabel: isVi ? 'Đặt lại' : 'Reset',
              value: speed,
              min: 0.5,
              max: 2.0,
              divisions: 150,
              activeColor: activeTint,
              onChanged: (v) => advNotifier.setPlaybackSpeed(v),
              onReset: () {
                HapticFeedback.selectionClick();
                advNotifier.setPlaybackSpeed(1.0);
              },
            ),
            const SizedBox(height: 10),
            _EffectSliderRow(
              label: isVi ? 'CAO ĐỘ' : 'PITCH',
              valueText: _formatPitch(pitchSemitones, isVi: isVi),
              resetLabel: isVi ? 'Đặt lại' : 'Reset',
              value: pitchSemitones,
              min: -6.0,
              max: 6.0,
              divisions: 120,
              activeColor: activeTint,
              onChanged: (v) =>
                  advNotifier.setPitch(_semitonesToPitchRatio(v)),
              onReset: () {
                HapticFeedback.selectionClick();
                advNotifier.setPitch(1.0);
              },
            ),
            const SizedBox(height: 10),
            _EffectSliderRow(
              label: isVi ? 'ĐỘ VANG' : 'REVERB',
              valueText: reverbSupported
                  ? _formatReverb(reverb, isVi: isVi)
                  : (isVi ? 'Không hỗ trợ' : 'Unsupported'),
              resetLabel: isVi ? 'Đặt lại' : 'Reset',
              value: reverb,
              min: 0.0,
              max: 1.0,
              divisions: 100,
              activeColor: activeTint,
              leadingAccessory: _SubtleEqPillButton(
                label: isVi ? 'EQ 5 băng' : '5-Band EQ',
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onOpenEqualizer();
                },
              ),
              onChanged: reverbSupported
                  ? (v) =>
                      ref.read(equalizerStateProvider.notifier).setReverb(v)
                  : null,
              onReset: () {
                HapticFeedback.selectionClick();
                ref.read(equalizerStateProvider.notifier).setReverb(0.0);
              },
            ),
            const SizedBox(height: 10),
            _EffectSliderRow(
              label: isVi ? 'ĐỘ TRỄ LỜI BÀI HÁT' : 'LYRICS DELAY',
              valueText: _formatDelay(delayMs, isVi: isVi),
              resetLabel: isVi ? 'Đặt lại' : 'Reset',
              value: delayMs / 1000.0,
              min: -3.0,
              max: 3.0,
              divisions: 120,
              activeColor: activeTint,
              onChanged: (v) => ref
                  .read(lyricsDelayMsProvider.notifier)
                  .setDelay((v * 1000).round()),
              onReset: () {
                HapticFeedback.selectionClick();
                ref.read(lyricsDelayMsProvider.notifier).setDelay(0);
              },
            ),
            const SizedBox(height: 16),
            _buildABLoopAndSilenceCard(
              isVi: isVi,
              abLoop: abLoop,
              skipSilence: skipSilence,
              activeColor: activeTint,
              onToggleAbStep: () {
                HapticFeedback.selectionClick();
                ref.read(audioPlayerServiceProvider).toggleABLoopStep();
              },
              onClearAb: () {
                HapticFeedback.selectionClick();
                ref.read(audioPlayerServiceProvider).clearABLoop();
              },
              onToggleSkipSilence: () {
                HapticFeedback.selectionClick();
                advNotifier.toggleSkipSilence();
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  isVi ? 'Hẹn giờ tắt' : 'Sleep Timer',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const Spacer(),
                if (sleepRemaining != null && sleepRemaining > Duration.zero)
                  Text(
                    '${sleepRemaining.inMinutes}:${sleepRemaining.inSeconds.remainder(60).toString().padLeft(2, '0')}',
                    style: TextStyle(
                      color: activeTint,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < _sleepMinutesOptions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    _buildSleepPill(
                      minutes: _sleepMinutesOptions[i],
                      isVi: isVi,
                      isActive: _sleepMinutesOptions[i] == activeSleepMinutes,
                      activeColor: activeTint,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        final mins = _sleepMinutesOptions[i];
                        setState(() => _selectedSleepMinutes = mins);
                        if (mins == null) {
                          SleepTimerService.instance.cancel();
                        } else {
                          SleepTimerService.instance.setTimer(
                            Duration(minutes: mins),
                          );
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _formatShortTime(Duration d) {
    final safe = d.isNegative ? Duration.zero : d;
    final mm = safe.inMinutes;
    final ss = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }

  Widget _buildABLoopAndSilenceCard({
    required bool isVi,
    required ABLoopState abLoop,
    required bool skipSilence,
    required Color activeColor,
    required VoidCallback onToggleAbStep,
    required VoidCallback onClearAb,
    required VoidCallback onToggleSkipSilence,
  }) {
    final String abStatus;
    final String abActionLabel;
    if (!abLoop.hasStart) {
      abStatus = isVi ? 'Chạm để đặt A' : 'Tap to mark A';
      abActionLabel = isVi ? 'Đặt A' : 'Set A';
    } else if (!abLoop.isActive) {
      abStatus = 'A ${_formatShortTime(abLoop.start!)} → …';
      abActionLabel = isVi ? 'Đặt B' : 'Set B';
    } else {
      abStatus =
          'A ${_formatShortTime(abLoop.start!)} – B ${_formatShortTime(abLoop.end!)}';
      abActionLabel = isVi ? 'Đang lặp' : 'Looping';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onToggleAbStep,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.repeat_rounded,
                      size: 18,
                      color: abLoop.hasStart
                          ? activeColor
                          : Colors.white.withValues(alpha: 0.72),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isVi ? 'Lặp A-B ($abActionLabel)' : 'A-B Loop ($abActionLabel)',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: abLoop.hasStart
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.85),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            abStatus,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: abLoop.hasStart
                                  ? activeColor
                                  : Colors.white.withValues(alpha: 0.56),
                              fontSize: 11,
                              fontFeatures: const [FontFeature.tabularFigures()],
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
          if (abLoop.hasStart)
            IconButton(
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: Colors.white.withValues(alpha: 0.72),
              ),
              tooltip: isVi ? 'Xóa lặp A-B' : 'Clear A-B loop',
              onPressed: onClearAb,
              visualDensity: VisualDensity.compact,
            ),
          const SizedBox(width: 6),
          Material(
            color: skipSilence
                ? activeColor
                : Colors.white.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: onToggleSkipSilence,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: skipSilence
                        ? activeColor
                        : Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.fast_forward_rounded,
                      size: 14,
                      color: skipSilence
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.76),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isVi ? 'Bỏ lặng' : 'Skip Silence',
                      style: TextStyle(
                        color: skipSilence
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.78),
                        fontSize: 11.5,
                        fontWeight:
                            skipSilence ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPresetPill({
    required _EffectsPreset preset,
    required bool isVi,
    required bool isActive,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    final label = isVi ? preset.labelVi : preset.labelEn;
    return Material(
      color: isActive ? activeColor : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isActive
                  ? activeColor
                  : Colors.white.withValues(alpha: 0.10),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isActive
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.78),
              fontSize: 13.5,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSleepPill({
    required int? minutes,
    required bool isVi,
    required bool isActive,
    required Color activeColor,
    required VoidCallback onTap,
  }) {
    final label = minutes == null
        ? (isVi ? 'Tắt' : 'Off')
        : (isVi ? '$minutes phút' : '$minutes min');
    return Material(
      color: isActive ? activeColor : Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isActive
                  ? activeColor
                  : Colors.white.withValues(alpha: 0.10),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: isActive
                  ? Colors.white
                  : Colors.white.withValues(alpha: 0.75),
              fontSize: 13.5,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _SubtleEqPillButton extends StatelessWidget {
  const _SubtleEqPillButton({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.14),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.equalizer_rounded,
                size: 13,
                color: Colors.white.withValues(alpha: 0.85),
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EffectSliderRow extends StatelessWidget {
  const _EffectSliderRow({
    required this.label,
    required this.valueText,
    required this.resetLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.activeColor,
    required this.onChanged,
    required this.onReset,
    this.leadingAccessory,
  });

  final String label;
  final String valueText;
  final String resetLabel;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final Color activeColor;
  final ValueChanged<double>? onChanged;
  final VoidCallback onReset;
  final Widget? leadingAccessory;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.64),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                  if (leadingAccessory != null) ...[
                    const SizedBox(width: 6),
                    leadingAccessory!,
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              valueText,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(width: 6),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: onReset,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  resetLabel,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 5.5,
            activeTrackColor: activeColor,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
            thumbColor: Colors.white,
            overlayColor: Colors.white.withValues(alpha: 0.14),
            thumbShape: const _CapsuleSliderThumbShape(
              thumbWidth: 36,
              thumbHeight: 22,
            ),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
            trackShape: const RoundedRectSliderTrackShape(),
            tickMarkShape: SliderTickMarkShape.noTickMark,
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

class _CapsuleSliderThumbShape extends SliderComponentShape {
  const _CapsuleSliderThumbShape({
    this.thumbWidth = 36,
    this.thumbHeight = 22,
  });

  final double thumbWidth;
  final double thumbHeight;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) {
    return Size(thumbWidth, thumbHeight);
  }

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final rect = Rect.fromCenter(
      center: center,
      width: thumbWidth,
      height: thumbHeight,
    );
    final rrect = RRect.fromRectAndRadius(
      rect,
      Radius.circular(thumbHeight / 2),
    );

    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.28)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawRRect(rrect.shift(const Offset(0, 1.5)), shadowPaint);

    final fillPaint = Paint()
      ..color = sliderTheme.thumbColor ?? Colors.white
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, fillPaint);
  }
}
