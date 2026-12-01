import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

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

  late final AnimationController _controller;
  bool _disableAnimations = false;
  bool _suppressNextUpdateSpring = false;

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
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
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
      if (_suppressNextUpdateSpring) {
        _suppressNextUpdateSpring = false;
        return;
      }
      _triggerSpring(
        from: 0.82,
        velocity: widget.isFavorite ? 4.2 : 1.6,
      );
    }
  }

  @override
  void dispose() {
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
    _suppressNextUpdateSpring = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _suppressNextUpdateSpring = false;
    });
    final willBeFavorite = !widget.isFavorite;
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

