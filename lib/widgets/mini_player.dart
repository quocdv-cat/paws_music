import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';

import '../core/animation/app_motion.dart';
import '../core/constants/app_constants.dart';
import '../core/theme/dynamic_artwork_palette.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import 'animated_play_pause_button.dart';
import 'artwork_image.dart';
import 'glass_container.dart';

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentSong = ref.watch(
      currentSongProvider.select((async) => async.asData?.value),
    );
    final appearance = ref.watch(
      appearanceSettingsProvider.select((async) => async.asData?.value),
    );
    final disableAnimations = AppMotion.shouldReduceMotion(context, appearance);

    return AnimatedSwitcher(
      duration:
          disableAnimations ? Duration.zero : const Duration(milliseconds: 260),
      reverseDuration:
          disableAnimations ? Duration.zero : const Duration(milliseconds: 200),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        if (disableAnimations) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return SizeTransition(
          sizeFactor: curved,
          alignment: const AlignmentDirectional(-1.0, 1.0),
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.24),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          ),
        );
      },
      child: currentSong == null
          ? const SizedBox.shrink(key: ValueKey('mini_player_empty'))
          : _MiniPlayerContent(
              key: compact
                  ? const ValueKey('mini_player_active_compact')
                  : const ValueKey('mini_player_active'),
              song: currentSong,
              compact: compact,
            ),
    );
  }
}

class _MiniPlayerContent extends ConsumerWidget {
  const _MiniPlayerContent({
    super.key,
    required this.song,
    this.compact = false,
  });

  final Song song;
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(
      isPlayingProvider.select((async) => async.asData?.value ?? false),
    );
    final processingState = ref.watch(
      playerStateStreamProvider.select(
        (async) => async.asData?.value.processingState ?? ProcessingState.idle,
      ),
    );
    final isBuffering = processingState == ProcessingState.loading ||
        processingState == ProcessingState.buffering;

    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final brightness = theme.brightness;
    final isDark = brightness == Brightness.dark;
    final appearance = ref.watch(
      appearanceSettingsProvider.select((async) => async.asData?.value),
    );
    final disableAnimations = AppMotion.shouldReduceMotion(context, appearance);

    final artworkKey = song.artworkPath?.trim() ?? '';
    final paletteService = ref.read(dynamicArtworkPaletteServiceProvider);
    final DynamicArtworkPalette? palette = artworkKey.isEmpty
        ? null
        : (ref
                .watch(
                  dynamicArtworkPaletteProvider(
                    (artworkPath: artworkKey, brightness: brightness),
                  ),
                )
                .asData
                ?.value ??
            paletteService.getCached(artworkKey, brightness));

    final syncedAccent = palette?.accentColor ?? colorScheme.primary;
    final baseTint = isDark
        ? const Color(0xFF1A1A20)
        : colorScheme.surfaceContainerHigh;
    final syncedTint = palette == null
        ? baseTint
        : (Color.lerp(
              baseTint,
              palette.backdropColor,
              isDark ? 0.36 : 0.14,
            ) ??
            baseTint);
    final syncedBorderColor =
        palette?.borderTintColor.withValues(alpha: isDark ? 0.42 : 0.38);

    final double radius = compact ? 27 : 28;
    return Semantics(
      label: 'Mini player: ${song.title} by ${song.artist}',
      explicitChildNodes: true,
      child: Padding(
        padding: compact
            ? EdgeInsets.zero
            : const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: GestureDetector(
          onHorizontalDragEnd: (details) {
            final vx = details.primaryVelocity ?? 0;
            if (vx < -280) {
              HapticFeedback.lightImpact();
              playerSvc.next();
            } else if (vx > 280) {
              HapticFeedback.lightImpact();
              playerSvc.previous();
            }
          },
          onVerticalDragEnd: (details) {
            final vy = details.primaryVelocity ?? 0;
            if (vy < -280) {
              HapticFeedback.lightImpact();
              context.push(AppRoutes.player);
            }
          },
          child: _TactilePressScale(
            pressedScale: 0.985,
            reduceMotion: disableAnimations,
            child: GlassContainer(
              borderRadius: BorderRadius.circular(radius),
              tintColor: syncedTint,
              showBorder: syncedBorderColor == null,
              child: AnimatedContainer(
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                decoration: syncedBorderColor == null
                    ? null
                    : BoxDecoration(
                        borderRadius: BorderRadius.circular(radius),
                        border: Border.all(
                          color: syncedBorderColor,
                          width: 1.0,
                        ),
                      ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(radius),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(radius),
                    onTap: () => context.push(AppRoutes.player),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: compact
                              ? const EdgeInsets.fromLTRB(8, 7, 6, 7)
                              : const EdgeInsets.fromLTRB(10, 8, 8, 8),
                          child: Row(
                            children: [
                              Hero(
                                tag: 'artwork-${song.id}',
                                child: AnimatedArtworkSwitcher(
                                  artworkKey: ValueKey(
                                    'mini_art_${song.id}_${song.artworkPath ?? ''}',
                                  ),
                                  artworkPath: song.artworkPath,
                                  size: compact ? 38 : 42,
                                  maxCacheDimension: 144,
                                  borderRadius:
                                      BorderRadius.circular(compact ? 11 : 14),
                                ),
                              ),
                              SizedBox(width: compact ? 10 : 12),
                              Expanded(
                                child: AnimatedSwitcher(
                                  duration: disableAnimations
                                      ? Duration.zero
                                      : const Duration(milliseconds: 240),
                                  reverseDuration: disableAnimations
                                      ? Duration.zero
                                      : const Duration(milliseconds: 180),
                                  switchInCurve: Curves.easeOutCubic,
                                  switchOutCurve: Curves.easeInCubic,
                                  layoutBuilder:
                                      (currentChild, previousChildren) => Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      ...previousChildren,
                                      ?currentChild,
                                    ],
                                  ),
                                  transitionBuilder: (child, animation) {
                                    if (disableAnimations) return child;
                                    final curved = CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeOutCubic,
                                    );
                                    return FadeTransition(
                                      opacity: curved,
                                      child: SlideTransition(
                                        position: Tween<Offset>(
                                          begin: const Offset(0, 0.14),
                                          end: Offset.zero,
                                        ).animate(curved),
                                        child: ScaleTransition(
                                          scale: Tween<double>(
                                            begin: 0.97,
                                            end: 1.0,
                                          ).animate(curved),
                                          child: child,
                                        ),
                                      ),
                                    );
                                  },
                                  child: Column(
                                    key: ValueKey(
                                      'mini_meta_${song.id}_${song.title}_${song.artist}',
                                    ),
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        song.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              fontSize: compact ? 13.5 : null,
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        song.artist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              fontSize: compact ? 11.5 : null,
                                              color: colorScheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              AnimatedSwitcher(
                                duration: disableAnimations
                                    ? Duration.zero
                                    : const Duration(milliseconds: 180),
                                child: isBuffering
                                    ? Padding(
                                        key: const ValueKey(
                                          'mini_player_buffering_indicator',
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        child: Semantics(
                                          label: 'Buffering',
                                          child: SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.0,
                                              color: syncedAccent,
                                            ),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey('mini_player_idle_badge'),
                                      ),
                              ),
                              if (!compact)
                                _TactilePressScale(
                                  pressedScale: 0.88,
                                  reduceMotion: disableAnimations,
                                  child: IconButton(
                                    icon: const Icon(Icons.skip_next_rounded),
                                    iconSize: 26,
                                    tooltip: 'Next song',
                                    constraints: const BoxConstraints(
                                      minWidth: kMinInteractiveDimension,
                                      minHeight: kMinInteractiveDimension,
                                    ),
                                    onPressed: () {
                                      HapticFeedback.lightImpact();
                                      playerSvc.next();
                                    },
                                  ),
                                ),
                              AnimatedPlayPauseButton(
                                isPlaying: isPlaying,
                                size: compact ? 24 : 26,
                                iconSize: compact ? 24 : 26,
                                showBackground: false,
                                iconColor: colorScheme.onSurface,
                                tooltip: isPlaying ? 'Pause' : 'Play',
                                onPressed: () {
                                  HapticFeedback.lightImpact();
                                  isPlaying
                                      ? playerSvc.pause()
                                      : playerSvc.play();
                                },
                              ),
                            ],
                          ),
                        ),
                        if (!compact)
                          RepaintBoundary(
                            child: _MiniPlayerProgressLine(
                              isBuffering: isBuffering,
                              accentColor: syncedAccent,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TactilePressScale extends StatefulWidget {
  const _TactilePressScale({
    required this.child,
    this.pressedScale = 0.92,
    this.reduceMotion = false,
  });

  final Widget child;
  final double pressedScale;
  final bool reduceMotion;

  @override
  State<_TactilePressScale> createState() => _TactilePressScaleState();
}

class _TactilePressScaleState extends State<_TactilePressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: (_pressed && !disableAnimations) ? widget.pressedScale : 1.0,
        duration: disableAnimations
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 70 : 160),
        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

class _MiniPlayerProgressLine extends ConsumerWidget {
  const _MiniPlayerProgressLine({
    required this.isBuffering,
    this.accentColor,
  });

  final bool isBuffering;
  final Color? accentColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final primaryColor = accentColor ?? Theme.of(context).colorScheme.primary;
    final appearance = ref.watch(
      appearanceSettingsProvider.select((async) => async.asData?.value),
    );
    final disableAnimations = AppMotion.shouldReduceMotion(context, appearance);

    if (isBuffering) {
      return LinearProgressIndicator(
        key: const ValueKey('mini_player_buffering_progress'),
        value: null,
        minHeight: 2.5,
        backgroundColor: Colors.transparent,
        valueColor: AlwaysStoppedAnimation<Color>(primaryColor),
      );
    }

    final progress = ref.watch(
      playbackProgressProvider.select((async) => async.asData?.value),
    );
    final posMs = progress?.position.inMilliseconds ?? 0;
    final durMs = progress?.duration.inMilliseconds ?? 0;
    final ratio = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: ratio),
      duration:
          disableAnimations ? Duration.zero : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      builder: (context, animatedRatio, _) {
        return LinearProgressIndicator(
          value: animatedRatio,
          minHeight: 2.5,
          backgroundColor: Colors.transparent,
          valueColor: AlwaysStoppedAnimation<Color>(primaryColor),
        );
      },
    );
  }
}
