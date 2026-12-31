import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/animation/app_motion.dart';

class ImmersiveFrostedSurface extends StatelessWidget {
  const ImmersiveFrostedSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    this.padding = EdgeInsets.zero,
    this.accentTint,
    this.transitionDuration = Duration.zero,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final Color? accentTint;
  final Duration transitionDuration;

  @override
  Widget build(BuildContext context) {
    final tint = accentTint ?? Colors.white;
    final topColor = Color.alphaBlend(
      tint.withValues(alpha: 0.10),
      Colors.white.withValues(alpha: 0.13),
    );
    final bottomColor = Color.alphaBlend(
      tint.withValues(alpha: 0.08),
      Colors.black.withValues(alpha: 0.24),
    );
    final borderColor = Color.lerp(
          Colors.white.withValues(alpha: 0.18),
          tint.withValues(alpha: 0.34),
          0.35,
        ) ??
        Colors.white.withValues(alpha: 0.20);

    return ClipRRect(
      borderRadius: borderRadius,
      child: AnimatedContainer(
        duration: transitionDuration,
        curve: AppMotion.standard,
        padding: padding,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [topColor, bottomColor],
          ),
          borderRadius: borderRadius,
          border: Border.all(
            color: borderColor,
            width: 1,
          ),
        ),
        child: child,
      ),
    );
  }
}

class ImmersiveCircleButton extends StatelessWidget {
  const ImmersiveCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
    this.iconSize = 21,
    this.iconColor = Colors.white,
    this.fillColor,
    this.borderColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;
  final double iconSize;
  final Color iconColor;
  final Color? fillColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final hitSize = math.max(48.0, size);
    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: hitSize,
              height: hitSize,
              child: Center(
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fillColor ?? Colors.white.withValues(alpha: 0.14),
                    border: Border.all(
                      color:
                          borderColor ?? Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Icon(icon, size: iconSize, color: iconColor),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class TransportAccessoryButton extends StatelessWidget {
  const TransportAccessoryButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.isActive,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool isActive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          IconButton(
            icon: Icon(icon),
            iconSize: 22,
            color: isActive
                ? Colors.white
                : Colors.white.withValues(alpha: 0.65),
            tooltip: tooltip,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onPressed,
          ),
          if (isActive)
            Positioned(
              bottom: 6,
              child: Container(
                width: 4,
                height: 4,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class BottomModeTab extends StatelessWidget {
  const BottomModeTab({
    super.key,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.isActive = false,
    this.duration = const Duration(milliseconds: 140),
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final bool isActive;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isActive,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: onTap,
            child: AnimatedContainer(
              duration: duration,
              curve: AppMotion.standard,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              decoration: BoxDecoration(
                color: isActive
                    ? Colors.white.withValues(alpha: 0.24)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(24),
                border: isActive
                    ? Border.all(
                        color: Colors.white.withValues(alpha: 0.24),
                        width: 0.9,
                      )
                    : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  child,
                  const SizedBox(height: 3),
                  AnimatedContainer(
                    duration: duration,
                    curve: AppMotion.standard,
                    width: isActive ? 14 : 4,
                    height: 3,
                    decoration: BoxDecoration(
                      color: isActive ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
