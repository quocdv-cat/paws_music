import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/equalizer_service.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';

class EqualizerScreen extends ConsumerWidget {
  const EqualizerScreen({super.key});

  void _handleBack(BuildContext context) {
    HapticFeedback.lightImpact();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    GoRouter.maybeOf(context)?.go(AppRoutes.home);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eqStateAsync = ref.watch(equalizerStateProvider);
    final effectsStatus = ref.watch(audioEffectsStatusProvider).asData?.value;
    final deviceParams =
        ref.watch(equalizerDeviceParamsProvider).asData?.value ??
            const EqualizerDeviceParams();
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark
        ? theme.colorScheme.surfaceContainer
        : theme.colorScheme.surfaceContainerLow;
    final cardBorder = isDark
        ? semantic.borderSubtle
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.45);

    return Scaffold(
      backgroundColor: semantic.surfaceBase,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  _EqCircleButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: isVi ? 'Quay lại' : 'Back',
                    onPressed: () => _handleBack(context),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      isVi ? 'Bộ cân bằng' : 'Equalizer',
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  _EqCircleButton(
                    icon: Icons.refresh_rounded,
                    tooltip: isVi ? 'Đặt lại mặc định' : 'Reset to default',
                    onPressed: () {
                      HapticFeedback.mediumImpact();
                      ref.read(equalizerStateProvider.notifier).reset();
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isVi
                                ? 'Đã đặt lại bộ cân bằng mặc định'
                                : 'Equalizer reset to default',
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: eqStateAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      isVi
                          ? 'Không thể tải bộ cân bằng. Vui lòng thử lại.'
                          : 'Unable to load equalizer settings. Please try again.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
                data: (eqState) {
                  final activeColor = eqState.enabled
                      ? theme.colorScheme.primary
                      : theme.disabledColor;
                  final eqSupported =
                      effectsStatus?.equalizerSupported ?? eqState.isHardwareSupported;
                  final bassSupported = (effectsStatus?.hasProbedHardware == true)
                      ? effectsStatus!.bassBoostSupported
                      : eqState.bassBoostSupported;
                  final virtSupported = (effectsStatus?.hasProbedHardware == true)
                      ? effectsStatus!.virtualizerSupported
                      : eqState.virtualizerSupported;
                  final anyUnsupported = !eqSupported ||
                      ((effectsStatus?.hasProbedHardware == true) &&
                          (!bassSupported || !virtSupported));

                  final minDb = deviceParams.minDecibels.isFinite
                      ? deviceParams.minDecibels
                      : EqualizerState.minBandGainDb;
                  final maxDb = (deviceParams.maxDecibels.isFinite &&
                          deviceParams.maxDecibels > minDb)
                      ? deviceParams.maxDecibels
                      : (minDb < EqualizerState.maxBandGainDb
                          ? EqualizerState.maxBandGainDb
                          : minDb + 1.0);
                  final displayBands = (deviceParams.hasProbedHardware &&
                          deviceParams.bandCount > 0 &&
                          eqState.bands.length != deviceParams.bandCount)
                      ? interpolatePresetBands(
                          eqState.bands,
                          deviceParams.bandCount,
                        )
                      : eqState.bands;
                  final bandCount = displayBands.length;
                  final bandLabels = deviceParams.bandLabels;

                  String formatRangeBound(double db, {bool showPlus = false}) {
                    final rounded = db.roundToDouble();
                    final text = (db - rounded).abs() < 0.05
                        ? rounded.toStringAsFixed(0)
                        : db.toStringAsFixed(1);
                    return showPlus && db > 0 ? '+$text dB' : '$text dB';
                  }

                  Widget buildBandColumn(int index) {
                    final gain = displayBands[index].clamp(minDb, maxDb);
                    final label = index < bandLabels.length
                        ? bandLabels[index]
                        : (index < EqualizerState.bandLabels.length
                            ? EqualizerState.bandLabels[index]
                            : 'B${index + 1}');
                    final roundedGain = gain.round();
                    final formatted =
                        '${roundedGain >= 0 ? '+' : ''}$roundedGain dB';

                    return Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? theme.colorScheme.surfaceContainerHighest
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              formatted,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                                color: eqState.enabled
                                    ? theme.colorScheme.primary
                                    : theme.disabledColor,
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: RotatedBox(
                            quarterTurns: 3,
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                                trackHeight: 4,
                                activeTrackColor: activeColor,
                                inactiveTrackColor: theme.colorScheme.onSurface
                                    .withValues(alpha: 0.14),
                              ),
                              child: Slider(
                                min: minDb,
                                max: maxDb,
                                value: gain.toDouble(),
                                onChanged: eqState.enabled
                                    ? (val) {
                                        ref
                                            .read(
                                              equalizerStateProvider.notifier,
                                            )
                                            .setBandGain(index, val);
                                      }
                                    : null,
                              ),
                            ),
                          ),
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            maxLines: 1,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    );
                  }

                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                      if (anyUnsupported) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.errorContainer
                                .withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: theme.colorScheme.error
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: theme.colorScheme.error,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Some hardware DSP effects are not supported on this audio output or device.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      // 1. Master Equalizer Switch Card
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(color: cardBorder),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: activeColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: Icon(
                                Icons.graphic_eq_rounded,
                                color: activeColor,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    isVi ? 'Hiệu ứng Equalizer' : 'Equalizer Effect',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    eqState.enabled
                                        ? '${eqState.currentPreset} · $bandCount-${isVi ? 'băng tần đang bật' : 'band active'}'
                                        : (isVi ? 'Đã bỏ qua' : 'Bypassed'),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: eqState.enabled,
                              onChanged: (_) {
                                HapticFeedback.selectionClick();
                                ref
                                    .read(equalizerStateProvider.notifier)
                                    .toggleEnabled();
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // 2. Horizontal Preset Pills
                      Row(
                        children: [
                          Text(
                            'PRESETS',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          if (eqState.currentPreset == 'Custom')
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: activeColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                'Custom',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: activeColor,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: [
                            ...EqualizerState.presets.keys.map((presetName) {
                              final isSelected =
                                  eqState.currentPreset == presetName;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8.0),
                                child: _PresetPill(
                                  label: presetName,
                                  selected: isSelected,
                                  enabled: eqState.enabled,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    ref
                                        .read(equalizerStateProvider.notifier)
                                        .setPreset(presetName);
                                  },
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // 3. EQ Curve Visualization & 5-Band Sliders Card
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: cardBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    'Frequency Curve',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${formatRangeBound(maxDb, showPlus: true)} · 0 · ${formatRangeBound(minDb)}',
                                  maxLines: 1,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 92,
                              width: double.infinity,
                              child: CustomPaint(
                                painter: _EqCurvePainter(
                                  bands: displayBands,
                                  minDecibels: minDb,
                                  maxDecibels: maxDb,
                                  accentColor: activeColor,
                                  gridColor: theme.colorScheme.onSurface
                                      .withValues(alpha: isDark ? 0.10 : 0.12),
                                  enabled: eqState.enabled,
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            SizedBox(
                              height: 196,
                              child: bandCount <= 5
                                  ? Row(
                                      children: List.generate(
                                        bandCount,
                                        (index) => Expanded(
                                          child: buildBandColumn(index),
                                        ),
                                      ),
                                    )
                                  : LayoutBuilder(
                                      builder: (context, constraints) {
                                        const minBandWidth = 58.0;
                                        final totalWidth = constraints.maxWidth;
                                        final bandWidth =
                                            (totalWidth / bandCount) >=
                                                    minBandWidth
                                                ? totalWidth / bandCount
                                                : minBandWidth;
                                        return SingleChildScrollView(
                                          scrollDirection: Axis.horizontal,
                                          child: Row(
                                            children: List.generate(
                                              bandCount,
                                              (index) => SizedBox(
                                                width: bandWidth,
                                                child: buildBandColumn(index),
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // 4. Loudness / Bass Boost & Virtualizer Card
                      Text(
                        'LOUDNESS & BASS BOOST',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.1,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: cardColor,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: cardBorder),
                        ),
                        child: Column(
                          children: [
                            _EnhancementSliderRow(
                              icon: Icons.speaker_rounded,
                              title: 'Bass Boost',
                              value: eqState.bassBoost,
                              enabled: eqState.enabled && bassSupported,
                              unsupportedLabel:
                                  bassSupported ? null : 'Not supported on device',
                              accentColor: activeColor,
                              onChanged: (val) {
                                ref
                                    .read(equalizerStateProvider.notifier)
                                    .setBassBoost(val);
                              },
                            ),
                            const Divider(height: 20),
                            _EnhancementSliderRow(
                              icon: Icons.surround_sound_rounded,
                              title: 'Virtualizer / 3D Audio',
                              value: eqState.virtualizer,
                              enabled: eqState.enabled && virtSupported,
                              unsupportedLabel:
                                  virtSupported ? null : 'Not supported on device',
                              accentColor: activeColor,
                              onChanged: (val) {
                                ref
                                    .read(equalizerStateProvider.notifier)
                                    .setVirtualizer(val);
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EqCircleButton extends StatelessWidget {
  const _EqCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: semantic.surfaceElevated,
          shape: CircleBorder(
            side: BorderSide(
              color: isDark
                  ? semantic.borderSubtle
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                icon,
                size: 20,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PresetPill extends StatelessWidget {
  const _PresetPill({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final bgColor = selected
        ? (isDark ? theme.colorScheme.onSurface : theme.colorScheme.primary)
        : semantic.surfaceElevated;
    final fgColor = selected
        ? (isDark ? theme.colorScheme.surface : theme.colorScheme.onPrimary)
        : (enabled ? theme.colorScheme.onSurface : theme.disabledColor);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Center(
        child: Material(
          color: bgColor,
          shape: StadiumBorder(
            side: BorderSide(
              color: selected
                  ? Colors.transparent
                  : (isDark
                      ? semantic.borderSubtle
                      : theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.45)),
            ),
          ),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: enabled ? onTap : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    label,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: fgColor,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EnhancementSliderRow extends StatelessWidget {
  const _EnhancementSliderRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.enabled,
    required this.accentColor,
    required this.onChanged,
    this.unsupportedLabel,
  });

  final IconData icon;
  final String title;
  final double value;
  final bool enabled;
  final Color accentColor;
  final ValueChanged<double> onChanged;
  final String? unsupportedLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: accentColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (unsupportedLabel != null)
                    Text(
                      unsupportedLabel!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '${(value * 100).round()}%',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: enabled ? accentColor : theme.disabledColor,
                ),
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: accentColor,
            inactiveTrackColor:
                theme.colorScheme.onSurface.withValues(alpha: 0.14),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
            trackHeight: 4,
          ),
          child: Slider(
            value: value.clamp(0.0, 1.0),
            onChanged: enabled ? onChanged : null,
          ),
        ),
      ],
    );
  }
}

class _EqCurvePainter extends CustomPainter {
  const _EqCurvePainter({
    required this.bands,
    required this.minDecibels,
    required this.maxDecibels,
    required this.accentColor,
    required this.gridColor,
    required this.enabled,
  });

  final List<double> bands;
  final double minDecibels;
  final double maxDecibels;
  final Color accentColor;
  final Color gridColor;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    if (bands.isEmpty || size.width <= 0 || size.height <= 0) return;

    const padH = 16.0;
    const padV = 12.0;
    final usableW = (size.width - padH * 2).clamp(1.0, double.infinity);
    final usableH = (size.height - padV * 2).clamp(1.0, double.infinity);
    final span = (maxDecibels - minDecibels).abs() > 0.001
        ? (maxDecibels - minDecibels)
        : 20.0;
    final zeroRatio = ((0.0 - minDecibels) / span).clamp(0.0, 1.0);
    final midY = padV + usableH * (1.0 - zeroRatio);

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    // Horizontal 0 dB center line + upper/lower bounds
    canvas.drawLine(
      Offset(padH, midY),
      Offset(size.width - padH, midY),
      gridPaint,
    );
    canvas.drawLine(
      Offset(padH, padV),
      Offset(size.width - padH, padV),
      gridPaint..color = gridColor.withValues(alpha: gridColor.a * 0.5),
    );
    canvas.drawLine(
      Offset(padH, size.height - padV),
      Offset(size.width - padH, size.height - padV),
      gridPaint,
    );

    final points = <Offset>[];
    final count = bands.length;
    for (var i = 0; i < count; i++) {
      final x = count == 1
          ? padH + usableW / 2
          : padH + (usableW * i / (count - 1));
      final clamped = bands[i].clamp(minDecibels, maxDecibels);
      final normalized = ((clamped - minDecibels) / span).clamp(0.0, 1.0);
      final y = padV + usableH * (1.0 - normalized);
      points.add(Offset(x, y));

      canvas.drawLine(
        Offset(x, padV),
        Offset(x, size.height - padV),
        gridPaint,
      );
    }

    final curvePath = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final midX = (p0.dx + p1.dx) / 2;
      curvePath.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    final fillPath = Path.from(curvePath)
      ..lineTo(points.last.dx, size.height - padV)
      ..lineTo(points.first.dx, size.height - padV)
      ..close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accentColor.withValues(alpha: enabled ? 0.30 : 0.10),
          accentColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, padV, size.width, usableH));
    canvas.drawPath(fillPath, fillPaint);

    final linePaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(curvePath, linePaint);

    final glowPaint = Paint()
      ..color = accentColor.withValues(alpha: enabled ? 0.28 : 0.08);
    final dotPaint = Paint()..color = accentColor;
    final corePaint = Paint()..color = Colors.white;

    for (final pt in points) {
      canvas.drawCircle(pt, 7.5, glowPaint);
      canvas.drawCircle(pt, 4.2, dotPaint);
      canvas.drawCircle(pt, 1.8, corePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) {
    return !listEquals(oldDelegate.bands, bands) ||
        oldDelegate.minDecibels != minDecibels ||
        oldDelegate.maxDecibels != maxDecibels ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.enabled != enabled ||
        oldDelegate.gridColor != gridColor;
  }
}
