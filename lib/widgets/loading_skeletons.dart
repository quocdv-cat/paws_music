import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

class ShimmerSkeleton extends StatefulWidget {
  const ShimmerSkeleton({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  State<ShimmerSkeleton> createState() => _ShimmerSkeletonState();
}

class _ShimmerSkeletonState extends State<ShimmerSkeleton>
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
      duration: const Duration(milliseconds: 1400),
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
              _syncTicker();
            });
          },
        );
      } else {
        _appearance = null;
      }
    }
    _syncTicker();
  }

  void _syncTicker() {
    final nextReduce = AppMotion.shouldReduceMotion(context, _appearance);
    _reduceMotion = nextReduce;
    if (nextReduce) {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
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

  @override
  Widget build(BuildContext context) {
    if (_reduceMotion) {
      return ExcludeSemantics(child: widget.child);
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark ? const Color(0xFF262A34) : Colors.grey.shade300;
    final highlightColor = isDark ? const Color(0xFF3A404E) : Colors.grey.shade100;

    return ExcludeSemantics(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          return ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (bounds) {
              return LinearGradient(
                begin: const Alignment(-1.0, -0.3),
                end: const Alignment(1.0, 0.3),
                stops: const [0.1, 0.5, 0.9],
                colors: [baseColor, highlightColor, baseColor],
                transform: _SlidingGradientTransform(slidePercent: _controller.value),
              ).createShader(bounds);
            },
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

class _SlidingGradientTransform extends GradientTransform {
  const _SlidingGradientTransform({required this.slidePercent});

  final double slidePercent;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) {
    return Matrix4.translationValues(bounds.width * (slidePercent * 2 - 1), 0.0, 0.0);
  }
}

class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height,
    this.borderRadius = 8.0,
  });

  final double? width;
  final double? height;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF262A34) : Colors.grey.shade300,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
    );
  }
}

class SongListTileSkeleton extends StatelessWidget {
  const SongListTileSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          SkeletonBox(width: 52, height: 52, borderRadius: 10),
          SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonBox(width: double.infinity, height: 14, borderRadius: 4),
                SizedBox(height: 8),
                SkeletonBox(width: 140, height: 12, borderRadius: 4),
              ],
            ),
          ),
          SizedBox(width: 16),
          SkeletonBox(width: 32, height: 12, borderRadius: 4),
        ],
      ),
    );
  }
}

class SongListSkeleton extends StatelessWidget {
  const SongListSkeleton({super.key, int? count, int? itemCount})
      : count = itemCount ?? count ?? 6;

  final int count;

  @override
  Widget build(BuildContext context) {
    return ShimmerSkeleton(
      child: ListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: count,
        itemBuilder: (context, index) => const SongListTileSkeleton(),
      ),
    );
  }
}

class CardGridSkeleton extends StatelessWidget {
  const CardGridSkeleton({super.key, int? count, int? itemCount})
      : count = itemCount ?? count ?? 4;

  final int count;

  @override
  Widget build(BuildContext context) {
    return ShimmerSkeleton(
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 16,
          mainAxisSpacing: 16,
          childAspectRatio: 0.82,
        ),
        itemCount: count,
        itemBuilder: (context, index) {
          return const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SkeletonBox(
                  width: double.infinity,
                  height: double.infinity,
                  borderRadius: 14,
                ),
              ),
              SizedBox(height: 10),
              SkeletonBox(width: 110, height: 14, borderRadius: 4),
              SizedBox(height: 6),
              SkeletonBox(width: 70, height: 12, borderRadius: 4),
            ],
          );
        },
      ),
    );
  }
}
