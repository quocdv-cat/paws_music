import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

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
  ProviderContainer? _subscribedContainer;
  ProviderSubscription<AsyncValue<AppearanceSettings>>? _appearanceSub;
  AppearanceSettings? _appearance;
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ProviderContainer? container;
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } catch (_) {
      container = null;
    }

    if (!identical(container, _subscribedContainer)) {
      _appearanceSub?.close();
      _appearanceSub = null;
      _subscribedContainer = container;
      if (container != null) {
        _appearance = container.read(appearanceSettingsProvider).asData?.value;
        _appearanceSub = container.listen<AsyncValue<AppearanceSettings>>(
          appearanceSettingsProvider,
          (_, next) {
            final nextAppearance = next.asData?.value;
            if (!mounted || nextAppearance == _appearance) return;
            setState(() {
              _appearance = nextAppearance;
              _syncAnimation();
            });
          },
        );
      } else {
        _appearance = null;
      }
    }
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant AudioVisualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPlaying != widget.isPlaying) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    _reduceMotion = AppMotion.shouldReduceMotion(context, _appearance);
    final shouldAnimate = widget.isPlaying && !_reduceMotion;
    if (shouldAnimate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldAnimate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _appearanceSub?.close();
    _appearanceSub = null;
    _subscribedContainer = null;
    _controller.dispose();
    super.dispose();
  }

  Widget _buildBars(Color activeColor, double phase) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: List.generate(widget.barCount, (i) {
        final double factor;
        if (!widget.isPlaying) {
          factor = 0.18;
        } else if (_reduceMotion) {
          // Calm static waveform when reduceMotion is active.
          factor = 0.34 + 0.22 * (0.5 + 0.5 * math.sin(i * 0.65));
        } else {
          factor = 0.25 +
              0.75 *
                  ((math.sin(phase + i * 0.65) +
                          math.cos(phase * 1.3 - i * 0.4)) /
                      4 +
                      0.5);
        }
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
  }

  @override
  Widget build(BuildContext context) {
    final activeColor = widget.color ?? Theme.of(context).colorScheme.primary;

    if (_reduceMotion || !widget.isPlaying) {
      return SizedBox(
        height: widget.height,
        child: _buildBars(activeColor, 0.0),
      );
    }

    return SizedBox(
      height: widget.height,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => _buildBars(activeColor, _controller.value * 2 * math.pi),
      ),
    );
  }
}
