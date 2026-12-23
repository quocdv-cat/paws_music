import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Ambient orbiting gradient canvas rendered behind the Player artwork when
/// `animatedArtwork` is enabled and playback is active.
class AnimatedArtworkCanvas extends StatefulWidget {
  const AnimatedArtworkCanvas({
    super.key,
    required this.accentColor,
    required this.backdropColor,
    required this.isPlaying,
    required this.enabled,
    this.reduceMotion = false,
  });

  final Color accentColor;
  final Color backdropColor;
  final bool isPlaying;
  final bool enabled;
  final bool reduceMotion;

  @override
  State<AnimatedArtworkCanvas> createState() => _AnimatedArtworkCanvasState();
}

class _AnimatedArtworkCanvasState extends State<AnimatedArtworkCanvas>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _shouldAnimate =>
      widget.enabled && widget.isPlaying && !widget.reduceMotion;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 14),
    );
    if (_shouldAnimate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedArtworkCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!_shouldAnimate && _controller.isAnimating) {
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
    if (!widget.enabled || widget.reduceMotion) {
      return const SizedBox.shrink();
    }

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _AmbientOrbsPainter(
              progress: _controller.value,
              accentColor: widget.accentColor,
              backdropColor: widget.backdropColor,
            ),
            size: Size.infinite,
          );
        },
      ),
    );
  }
}

class _AmbientOrbsPainter extends CustomPainter {
  const _AmbientOrbsPainter({
    required this.progress,
    required this.accentColor,
    required this.backdropColor,
  });

  final double progress;
  final Color accentColor;
  final Color backdropColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final angle = progress * math.pi * 2;
    final shortest = size.shortestSide;

    final orb1Center = Offset(
      size.width * (0.28 + 0.14 * math.cos(angle)),
      size.height * (0.26 + 0.10 * math.sin(angle)),
    );
    final orb1Radius = shortest * 0.72;
    final orb1Paint = Paint()
      ..shader = RadialGradient(
        colors: [
          accentColor.withValues(alpha: 0.34),
          accentColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: orb1Center, radius: orb1Radius));
    canvas.drawCircle(orb1Center, orb1Radius, orb1Paint);

    final secondaryColor = Color.lerp(accentColor, backdropColor, 0.45) ?? accentColor;
    final orb2Center = Offset(
      size.width * (0.72 - 0.16 * math.sin(angle)),
      size.height * (0.58 + 0.12 * math.cos(angle)),
    );
    final orb2Radius = shortest * 0.80;
    final orb2Paint = Paint()
      ..shader = RadialGradient(
        colors: [
          secondaryColor.withValues(alpha: 0.28),
          secondaryColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: orb2Center, radius: orb2Radius));
    canvas.drawCircle(orb2Center, orb2Radius, orb2Paint);
  }

  @override
  bool shouldRepaint(covariant _AmbientOrbsPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.backdropColor != backdropColor;
  }
}

/// Applies subtle breathing zoom (`1.00 .. 1.045`) and micro-parallax offset
/// (`±4px`) to the Player hero artwork while playing.
class AnimatedArtworkMotionWrapper extends StatefulWidget {
  const AnimatedArtworkMotionWrapper({
    super.key,
    required this.child,
    required this.isPlaying,
    required this.enabled,
    this.reduceMotion = false,
  });

  final Widget child;
  final bool isPlaying;
  final bool enabled;
  final bool reduceMotion;

  @override
  State<AnimatedArtworkMotionWrapper> createState() =>
      _AnimatedArtworkMotionWrapperState();
}

class _AnimatedArtworkMotionWrapperState
    extends State<AnimatedArtworkMotionWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _shouldAnimate =>
      widget.enabled && widget.isPlaying && !widget.reduceMotion;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    if (_shouldAnimate) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedArtworkMotionWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldAnimate && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!_shouldAnimate && _controller.isAnimating) {
      _controller.stop();
      _controller.animateTo(
        0.0,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || widget.reduceMotion) {
      return widget.child;
    }

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final angle = _controller.value * math.pi * 2;
        final wave = (1.0 - math.cos(angle)) * 0.5;
        final scale = 1.0 + 0.045 * wave;
        final dx = 4.0 * math.sin(angle);
        final dy = 3.0 * math.sin(angle * 2);
        return Transform.translate(
          offset: Offset(dx, dy),
          child: Transform.scale(
            scale: scale,
            child: child,
          ),
        );
      },
    );
  }
}
