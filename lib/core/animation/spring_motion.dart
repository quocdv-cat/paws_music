import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'app_motion.dart';

/// Animates its [child] scale toward [scale] using a physics-based
/// [SpringSimulation]. Automatically snaps without running a ticker when
/// [reduceMotion] or system `disableAnimations` is active.
class SpringAnimatedScale extends StatefulWidget {
  const SpringAnimatedScale({
    super.key,
    required this.scale,
    required this.child,
    this.spring = AppMotion.snappy,
    this.alignment = Alignment.center,
    this.reduceMotion = false,
  });

  final double scale;
  final Widget child;
  final SpringDescription spring;
  final Alignment alignment;
  final bool reduceMotion;

  @override
  State<SpringAnimatedScale> createState() => _SpringAnimatedScaleState();
}

class _SpringAnimatedScaleState extends State<SpringAnimatedScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  bool get _effectiveReduceMotion =>
      widget.reduceMotion ||
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
      vsync: this,
      value: widget.scale,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_effectiveReduceMotion && _controller.isAnimating) {
      _controller.stop();
      _controller.value = widget.scale;
    }
  }

  @override
  void didUpdateWidget(covariant SpringAnimatedScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    final scaleChanged = (oldWidget.scale - widget.scale).abs() > 0.0001;
    if (_effectiveReduceMotion) {
      if (_controller.isAnimating || (_controller.value - widget.scale).abs() > 0.0001) {
        _controller.stop();
        _controller.value = widget.scale;
      }
      return;
    }

    if (scaleChanged) {
      final rawVelocity = _controller.velocity;
      final velocity = rawVelocity.isFinite ? rawVelocity : 0.0;
      final simulation = SpringSimulation(
        widget.spring,
        _controller.value,
        widget.scale,
        velocity,
      );
      _controller.animateWith(simulation);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_effectiveReduceMotion) {
      return Transform.scale(
        scale: widget.scale,
        alignment: widget.alignment,
        child: widget.child,
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        return Transform.scale(
          scale: _controller.value,
          alignment: widget.alignment,
          child: child,
        );
      },
    );
  }
}

/// Animates its [child] translation toward [offset] using a physics-based
/// [SpringSimulation]. Automatically snaps without running a ticker when
/// [reduceMotion] or system `disableAnimations` is active.
class SpringAnimatedOffset extends StatefulWidget {
  const SpringAnimatedOffset({
    super.key,
    required this.offset,
    required this.child,
    this.spring = AppMotion.gentle,
    this.reduceMotion = false,
  });

  final Offset offset;
  final Widget child;
  final SpringDescription spring;
  final bool reduceMotion;

  @override
  State<SpringAnimatedOffset> createState() => _SpringAnimatedOffsetState();
}

class _SpringAnimatedOffsetState extends State<SpringAnimatedOffset>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late Offset _startOffset;
  late Offset _targetOffset;
  late Offset _currentOffset;

  bool get _effectiveReduceMotion =>
      widget.reduceMotion ||
      (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

  @override
  void initState() {
    super.initState();
    _startOffset = widget.offset;
    _targetOffset = widget.offset;
    _currentOffset = widget.offset;
    _controller = AnimationController.unbounded(
      vsync: this,
      value: 1.0,
    )..addListener(_handleTick);
  }

  void _handleTick() {
    _currentOffset =
        Offset.lerp(_startOffset, _targetOffset, _controller.value) ??
            _targetOffset;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_effectiveReduceMotion && _controller.isAnimating) {
      _snapToTarget();
    }
  }

  void _snapToTarget() {
    _controller.stop();
    _startOffset = widget.offset;
    _targetOffset = widget.offset;
    _currentOffset = widget.offset;
    _controller.value = 1.0;
  }

  @override
  void didUpdateWidget(covariant SpringAnimatedOffset oldWidget) {
    super.didUpdateWidget(oldWidget);
    final offsetChanged = oldWidget.offset != widget.offset;
    if (_effectiveReduceMotion) {
      if (_controller.isAnimating || _currentOffset != widget.offset) {
        _snapToTarget();
      }
      return;
    }

    if (offsetChanged) {
      _startOffset = _currentOffset;
      _targetOffset = widget.offset;
      _controller.value = 0.0;
      final simulation = SpringSimulation(widget.spring, 0.0, 1.0, 0.0);
      _controller.animateWith(simulation);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_effectiveReduceMotion) {
      return Transform.translate(
        offset: widget.offset,
        child: widget.child,
      );
    }

    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final offset =
            Offset.lerp(_startOffset, _targetOffset, _controller.value) ??
                _targetOffset;
        return Transform.translate(
          offset: offset,
          child: child,
        );
      },
    );
  }
}

/// Interactive press-scale wrapper backed by [SpringAnimatedScale].
/// Shrinks slightly on press-down and springs back on release/cancel,
/// honoring [reduceMotion] and `MediaQuery.disableAnimationsOf`.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = AppMotion.pressScaleDown,
    this.spring = AppMotion.snappy,
    this.alignment = Alignment.center,
    this.reduceMotion = false,
    this.enableHaptic = false,
    this.behavior = HitTestBehavior.opaque,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final SpringDescription spring;
  final Alignment alignment;
  final bool reduceMotion;
  final bool enableHaptic;
  final HitTestBehavior behavior;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _isPressed = false;

  bool get _isInteractive => widget.onTap != null || widget.onLongPress != null;

  void _setPressed(bool value) {
    if (!_isInteractive || _isPressed == value) return;
    setState(() {
      _isPressed = value;
    });
  }

  void _handleTap() {
    final reduce = widget.reduceMotion ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (widget.enableHaptic && !reduce) {
      HapticFeedback.lightImpact();
    }
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = widget.reduceMotion ||
        (MediaQuery.maybeDisableAnimationsOf(context) ?? false);

    return Listener(
      behavior: widget.behavior,
      onPointerDown: _isInteractive ? (_) => _setPressed(true) : null,
      onPointerUp: _isInteractive ? (_) => _setPressed(false) : null,
      onPointerCancel: _isInteractive ? (_) => _setPressed(false) : null,
      child: GestureDetector(
        behavior: widget.behavior,
        onTapDown: _isInteractive ? (_) => _setPressed(true) : null,
        onTapUp: _isInteractive ? (_) => _setPressed(false) : null,
        onTapCancel: _isInteractive ? () => _setPressed(false) : null,
        onTap: widget.onTap != null ? _handleTap : null,
        onLongPress: widget.onLongPress,
        child: SpringAnimatedScale(
          scale: (_isPressed && !reduce) ? widget.pressedScale : 1.0,
          spring: widget.spring,
          alignment: widget.alignment,
          reduceMotion: reduce,
          child: widget.child,
        ),
      ),
    );
  }
}
