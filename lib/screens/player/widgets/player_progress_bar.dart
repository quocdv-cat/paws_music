import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/audio/audio_player_models.dart';
import '../../../core/services/youtube/sponsorblock_service.dart';
import '../../../providers/player_provider.dart';

/// Isolated widget for rendering playback scrubber and timestamps.
/// Only this widget listens to 5Hz position ticks, keeping the rest of
/// PlayerScreen static.
class PlayerProgressBar extends ConsumerStatefulWidget {
  const PlayerProgressBar({
    super.key,
    this.accentColor,
    this.immersiveLight = false,
    this.compact = false,
  });

  final Color? accentColor;
  final bool immersiveLight;
  final bool compact;

  @override
  ConsumerState<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PlayerProgressBarState extends ConsumerState<PlayerProgressBar> {
  bool _isDragging = false;
  double _dragValue = 0.0;

  @override
  Widget build(BuildContext context) {
    final progressAsync = ref.watch(playbackProgressProvider);
    final abLoop = ref.watch(abLoopProvider).asData?.value ?? const ABLoopState();
    final sponsorSegments =
        ref.watch(currentSponsorSegmentsProvider).asData?.value ?? const [];
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeTrackColor = widget.immersiveLight
        ? Colors.white
        : (widget.accentColor ??
            (isDark ? Colors.white : theme.colorScheme.primary));
    final inactiveTrackColor = widget.immersiveLight
        ? Colors.white.withValues(alpha: 0.24)
        : theme.colorScheme.onSurface.withValues(alpha: 0.14);
    final timestampColor = widget.immersiveLight
        ? Colors.white.withValues(alpha: 0.74)
        : theme.colorScheme.onSurfaceVariant;

    final position = progressAsync.asData?.value.position ?? Duration.zero;
    final duration = progressAsync.asData?.value.duration ?? Duration.zero;

    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 0;
    final posMs = position.inMilliseconds.clamp(0, maxMs).toDouble();
    final durMs =
        duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;

    final sliderValue =
        (_isDragging ? _dragValue : posMs).clamp(0.0, durMs).toDouble();
    final displayedPosition = _isDragging
        ? Duration(milliseconds: sliderValue.round())
        : position;

    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: widget.immersiveLight ? 3.5 : 4,
        activeTrackColor: activeTrackColor,
        inactiveTrackColor: inactiveTrackColor,
        thumbColor: activeTrackColor,
        overlayColor: activeTrackColor.withValues(alpha: 0.16),
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: widget.immersiveLight
              ? (widget.compact ? 6.0 : 7.0)
              : 6.5,
        ),
        overlayShape: RoundSliderOverlayShape(
          overlayRadius: widget.compact ? 11 : 15,
        ),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        value: sliderValue,
        max: durMs,
        onChangeStart: (v) {
          setState(() {
            _isDragging = true;
            _dragValue = v;
          });
        },
        onChanged: (v) {
          setState(() {
            _isDragging = true;
            _dragValue = v;
          });
        },
        onChangeEnd: (v) {
          final target = Duration(milliseconds: v.round());
          setState(() {
            _isDragging = false;
            _dragValue = v;
          });
          playerSvc.seek(target);
        },
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 16.0 : 20.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              widget.compact ? SizedBox(height: 28, child: slider) : slider,
              if (duration > Duration.zero &&
                  (sponsorSegments.isNotEmpty || abLoop.hasStart))
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ProgressOverlayPainter(
                        durationMs: durMs,
                        trackHeight: widget.immersiveLight ? 3.5 : 4.0,
                        horizontalInset: widget.compact ? 11.0 : 15.0,
                        sponsorSegments: sponsorSegments,
                        abLoop: abLoop,
                        abColor: activeTrackColor,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatDuration(displayedPosition),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    color: timestampColor,
                  ),
                ),
                if (abLoop.hasStart)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => abLoop.isActive
                        ? playerSvc.clearABLoop()
                        : playerSvc.toggleABLoopStep(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: activeTrackColor.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: activeTrackColor.withValues(alpha: 0.55),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        abLoop.isActive
                            ? 'A ${_formatDuration(abLoop.start!)} – B ${_formatDuration(abLoop.end!)}'
                            : 'A ${_formatDuration(abLoop.start!)}…',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: activeTrackColor,
                        ),
                      ),
                    ),
                  ),
                Text(
                  _formatDuration(duration),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    color: timestampColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mm = d.inMinutes.remainder(60).toString();
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${mm.padLeft(2, '0')}:$ss';
    }
    return '$mm:$ss';
  }
}

class _ProgressOverlayPainter extends CustomPainter {
  const _ProgressOverlayPainter({
    required this.durationMs,
    required this.trackHeight,
    required this.horizontalInset,
    required this.sponsorSegments,
    required this.abLoop,
    required this.abColor,
  });

  final double durationMs;
  final double trackHeight;
  final double horizontalInset;
  final List<SponsorSegment> sponsorSegments;
  final ABLoopState abLoop;
  final Color abColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (durationMs <= 0) return;
    final trackWidth = size.width - (horizontalInset * 2);
    if (trackWidth <= 0) return;
    final centerY = size.height / 2;
    final halfH = trackHeight / 2;

    if (sponsorSegments.isNotEmpty) {
      final sponsorPaint = Paint()
        ..color = Colors.amberAccent.withValues(alpha: 0.65)
        ..style = PaintingStyle.fill;
      for (final seg in sponsorSegments) {
        final startFrac = (seg.start.inMilliseconds / durationMs).clamp(0.0, 1.0);
        final endFrac = (seg.end.inMilliseconds / durationMs).clamp(0.0, 1.0);
        if (endFrac <= startFrac) continue;
        final rect = Rect.fromLTRB(
          horizontalInset + (trackWidth * startFrac),
          centerY - halfH,
          horizontalInset + (trackWidth * endFrac),
          centerY + halfH,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(halfH)),
          sponsorPaint,
        );
      }
    }

    if (abLoop.hasStart) {
      final startFrac =
          (abLoop.start!.inMilliseconds / durationMs).clamp(0.0, 1.0);
      final startX = horizontalInset + (trackWidth * startFrac);
      final tickPaint = Paint()
        ..color = abColor
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;

      if (abLoop.isActive) {
        final endFrac =
            (abLoop.end!.inMilliseconds / durationMs).clamp(0.0, 1.0);
        final endX = horizontalInset + (trackWidth * endFrac);
        final spanPaint = Paint()
          ..color = abColor.withValues(alpha: 0.45)
          ..style = PaintingStyle.fill;
        canvas.drawRect(
          Rect.fromLTRB(startX, centerY - (halfH + 1.5), endX, centerY + (halfH + 1.5)),
          spanPaint,
        );
        canvas.drawLine(
          Offset(endX, centerY - (halfH + 5)),
          Offset(endX, centerY + (halfH + 5)),
          tickPaint,
        );
      }

      canvas.drawLine(
        Offset(startX, centerY - (halfH + 5)),
        Offset(startX, centerY + (halfH + 5)),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProgressOverlayPainter oldDelegate) {
    return oldDelegate.durationMs != durationMs ||
        oldDelegate.abLoop != abLoop ||
        oldDelegate.sponsorSegments != sponsorSegments ||
        oldDelegate.abColor != abColor;
  }
}
