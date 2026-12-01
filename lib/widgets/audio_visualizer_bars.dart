import 'dart:math' as math;
import 'package:flutter/material.dart';

class AudioVisualizerBars extends StatefulWidget {
  const AudioVisualizerBars({
    super.key,
    required this.isPlaying,
    this.barCount = 24,
    this.height = 28,
    this.color,
  });

  final bool isPlaying;
  final int barCount;
  final double height;
  final Color? color;

  @override
  State<AudioVisualizerBars> createState() => _AudioVisualizerBarsState();
}

class _AudioVisualizerBarsState extends State<AudioVisualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AudioVisualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = widget.color ?? Theme.of(context).colorScheme.primary;

    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final phase = _controller.value * 2 * math.pi;
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(widget.barCount, (i) {
              final factor = widget.isPlaying
                  ? (0.25 +
                      0.75 *
                          ((math.sin(phase + i * 0.65) +
                                  math.cos(phase * 1.3 - i * 0.4)) /
                              4 +
                              0.5))
                  : 0.18;
              final barHeight = (widget.height * factor).clamp(4.0, widget.height);
              return Container(
                width: 3.5,
                height: barHeight,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: activeColor.withValues(alpha: widget.isPlaying ? 0.85 : 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}
