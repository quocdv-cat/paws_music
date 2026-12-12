// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

class AnimatedPlayPauseButton extends StatefulWidget {
  const AnimatedPlayPauseButton({
    super.key,
    required this.isPlaying,
    this.onToggle,
    this.onPressed,
    this.size = 32.0,
    this.iconSize,
    this.color,
    this.iconColor,
    this.backgroundColor,
    this.showBackground = false,
    this.tooltip,
  }) : assert(onToggle != null || onPressed != null, 'Either onToggle or onPressed must be provided');

  final bool isPlaying;
  final VoidCallback? onToggle;
  final VoidCallback? onPressed;
  final double size;
  final double? iconSize;
  final Color? color;
  final Color? iconColor;
  final Color? backgroundColor;
  final bool showBackground;
  final String? tooltip;

  VoidCallback get callback => onToggle ?? onPressed!;

  @override
  State<AnimatedPlayPauseButton> createState() => _AnimatedPlayPauseButtonState();
}

class _AnimatedPlayPauseButtonState extends State<AnimatedPlayPauseButton>
    with TickerProviderStateMixin {
  static final SpringDescription _releaseSpring =
      SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 520.0,
    ratio: 0.62,
  );

  late final AnimationController _iconController;
  late final Animation<double> _iconProgress;
  late final AnimationController _scaleController;
  ProviderContainer? _subscribedContainer;
  ProviderSubscription<AsyncValue<AppearanceSettings>>? _appearanceSub;
  AppearanceSettings? _appearance;
  bool _disableAnimations = false;

  @override
  void initState() {
    super.initState();
    _iconController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: widget.isPlaying ? 1.0 : 0.0,
    );
    _iconProgress = CurvedAnimation(
      parent: _iconController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _scaleController = AnimationController.unbounded(
      vsync: this,
      value: 1.0,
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
            _appearance = nextAppearance;
            _syncReduceMotion();
          },
        );
      } else {
        _appearance = null;
      }
    }
    _syncReduceMotion();
  }

  void _syncReduceMotion() {
    _disableAnimations = AppMotion.shouldReduceMotion(context, _appearance);
    _iconController.duration =
        _disableAnimations ? Duration.zero : const Duration(milliseconds: 240);
    if (_disableAnimations) {
      _iconController.value = widget.isPlaying ? 1.0 : 0.0;
      _scaleController.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedPlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (_disableAnimations) {
        _iconController.value = widget.isPlaying ? 1.0 : 0.0;
      } else if (widget.isPlaying) {
        _iconController.forward();
      } else {
        _iconController.reverse();
      }
    }
  }

  @override
  void dispose() {
    _appearanceSub?.close();
    _appearanceSub = null;
    _subscribedContainer = null;
    _iconController.dispose();
    _scaleController.dispose();
    super.dispose();
  }

  void _springBack({double velocity = 1.8}) {
    if (_disableAnimations) {
      _scaleController.value = 1.0;
      return;
    }
    _scaleController.animateWith(
      SpringSimulation(
        _releaseSpring,
        _scaleController.value,
        1.0,
        velocity,
        tolerance: const Tolerance(distance: 0.002, velocity: 0.01),
      ),
    );
  }

  void _handleTapDown(TapDownDetails _) {
    if (_disableAnimations) return;
    _scaleController.animateTo(
      0.90,
      duration: const Duration(milliseconds: 70),
      curve: Curves.easeOut,
    );
  }

  void _handleTapUp(TapUpDetails _) {
    _springBack(velocity: 2.2);
    widget.callback();
  }

  void _handleTapCancel() {
    _springBack(velocity: 0.5);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconColor = widget.iconColor ?? widget.color ??
        (widget.showBackground
            ? theme.colorScheme.onPrimary
            : theme.colorScheme.primary);
    final bgColor = widget.backgroundColor ?? theme.colorScheme.primary;
    final tooltip = widget.tooltip ?? (widget.isPlaying ? 'Pause' : 'Play');
    final actualIconSize = widget.iconSize ?? widget.size;

    Widget buttonContent = Center(
      child: AnimatedIcon(
        icon: AnimatedIcons.play_pause,
        progress: _iconProgress,
        size: actualIconSize,
        color: iconColor,
      ),
    );

    if (widget.showBackground) {
      final buttonDimension = (widget.size * 1.8).clamp(kMinInteractiveDimension, 96.0);
      buttonContent = Container(
        width: buttonDimension,
        height: buttonDimension,
        decoration: BoxDecoration(
          color: bgColor,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: bgColor.withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: buttonContent,
      );
    }

    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          onTapDown: _handleTapDown,
          onTapUp: _handleTapUp,
          onTapCancel: _handleTapCancel,
          behavior: HitTestBehavior.opaque,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: kMinInteractiveDimension,
              minHeight: kMinInteractiveDimension,
            ),
            child: ScaleTransition(
              scale: _scaleController,
              child: Center(child: buttonContent),
            ),
          ),
        ),
      ),
    );
  }
}
