import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

class AnimatedFavoriteButton extends StatefulWidget {
  const AnimatedFavoriteButton({
    super.key,
    required this.isFavorite,
    required this.onToggle,
    this.size = 24.0,
    this.activeColor,
    this.inactiveColor,
    this.tooltip,
  });

  final bool isFavorite;
  final VoidCallback onToggle;
  final double size;
  final Color? activeColor;
  final Color? inactiveColor;
  final String? tooltip;

  @override
  State<AnimatedFavoriteButton> createState() => _AnimatedFavoriteButtonState();
}

class _AnimatedFavoriteButtonState extends State<AnimatedFavoriteButton>
    with SingleTickerProviderStateMixin {
  static final SpringDescription _spring = SpringDescription.withDampingRatio(
    mass: 1.0,
    stiffness: 460.0,
    ratio: 0.52,
  );

  static const Duration _pendingTapSuppressWindow = Duration(seconds: 2);

  late final AnimationController _controller;
  ProviderContainer? _subscribedContainer;
  ProviderSubscription<AsyncValue<AppearanceSettings>>? _appearanceSub;
  AppearanceSettings? _appearance;
  bool _disableAnimations = false;
  bool? _pendingTapTarget;
  DateTime? _pendingTapAt;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController.unbounded(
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
    if (_disableAnimations && _controller.value != 1.0) {
      _controller.value = 1.0;
    }
  }

  void _triggerSpring({required double from, required double velocity}) {
    if (_disableAnimations) {
      _controller.value = 1.0;
      return;
    }
    _controller.value = from;
    _controller.animateWith(
      SpringSimulation(
        _spring,
        from,
        1.0,
        velocity,
        tolerance: const Tolerance(distance: 0.002, velocity: 0.01),
      ),
    );
  }

  @override
  void didUpdateWidget(covariant AnimatedFavoriteButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isFavorite != widget.isFavorite) {
      final pendingTarget = _pendingTapTarget;
      final pendingAt = _pendingTapAt;
      final withinWindow = pendingAt != null &&
          DateTime.now().difference(pendingAt) <= _pendingTapSuppressWindow;
      if (pendingTarget != null &&
          withinWindow &&
          widget.isFavorite == pendingTarget) {
        // The tap handler already animated this toggle; skip duplicate bounce
        // even when async persistence takes longer than one frame (>16ms).
        _pendingTapTarget = null;
        _pendingTapAt = null;
        return;
      }
      _pendingTapTarget = null;
      _pendingTapAt = null;
      _triggerSpring(
        from: 0.82,
        velocity: widget.isFavorite ? 4.2 : 1.6,
      );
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

  void _handleTapDown(TapDownDetails _) {
    if (_disableAnimations) return;
    _controller.animateTo(
      0.86,
      duration: const Duration(milliseconds: 70),
      curve: Curves.easeOut,
    );
  }

  void _handleTapCancel() {
    if (_disableAnimations) return;
    _triggerSpring(from: _controller.value, velocity: 0.5);
  }

  void _handleTap() {
    final willBeFavorite = !widget.isFavorite;
    _pendingTapTarget = willBeFavorite;
    _pendingTapAt = DateTime.now();
    _triggerSpring(
      from: _controller.value.clamp(0.78, 1.0),
      velocity: willBeFavorite ? 4.2 : 1.8,
    );
    widget.onToggle();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeColor = widget.activeColor ?? theme.colorScheme.error;
    final inactiveColor = widget.inactiveColor ?? theme.colorScheme.onSurfaceVariant;
    final tooltip = widget.tooltip ??
        (widget.isFavorite ? 'Remove from favorites' : 'Add to favorites');

    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: InkResponse(
          onTap: _handleTap,
          onTapDown: _handleTapDown,
          onTapCancel: _handleTapCancel,
          radius: 24,
          highlightShape: BoxShape.circle,
          child: SizedBox(
            width: kMinInteractiveDimension,
            height: kMinInteractiveDimension,
            child: Center(
              child: ScaleTransition(
                scale: _controller,
                child: Icon(
                  widget.isFavorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  size: widget.size,
                  color: widget.isFavorite ? activeColor : inactiveColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

