// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';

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
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  double _scale = 1.0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
      value: widget.isPlaying ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant AnimatedPlayPauseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _handleTapDown(TapDownDetails _) {
    setState(() => _scale = 0.90);
  }

  void _handleTapUp(TapUpDetails _) {
    setState(() => _scale = 1.0);
    widget.callback();
  }

  void _handleTapCancel() {
    setState(() => _scale = 1.0);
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
        progress: _controller,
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
              color: bgColor.withOpacity(0.35),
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
            child: AnimatedScale(
              scale: _scale,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
              child: Center(child: buttonContent),
            ),
          ),
        ),
      ),
    );
  }
}
