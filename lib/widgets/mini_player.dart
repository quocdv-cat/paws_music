// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/constants/app_constants.dart';
import '../providers/player_provider.dart';
import 'animated_play_pause_button.dart';
import 'artwork_image.dart';
import 'glass_container.dart';

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentSong = ref.watch(currentSongProvider).asData?.value;
    if (currentSong == null) return const SizedBox.shrink();

    final isPlaying = ref.watch(isPlayingProvider).asData?.value ?? false;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final colorScheme = Theme.of(context).colorScheme;

    return Semantics(
      label: 'Mini player: ${currentSong.title} by ${currentSong.artist}',
      button: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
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
          child: GlassContainer(
            borderRadius: BorderRadius.circular(18),
            tintColor: colorScheme.surfaceContainerHigh,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => context.push(AppRoutes.player),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                      child: Row(
                        children: [
                          Hero(
                            tag: 'artwork-${currentSong.id}',
                            child: ArtworkImage(
                              artworkPath: currentSong.artworkPath,
                              size: 46,
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  currentSong.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  currentSong.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_previous_rounded),
                            iconSize: 26,
                            tooltip: 'Previous song',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              playerSvc.previous();
                            },
                          ),
                          AnimatedPlayPauseButton(
                            isPlaying: isPlaying,
                            size: 26,
                            iconSize: 24,
                            showBackground: true,
                            backgroundColor: colorScheme.primary,
                            iconColor: colorScheme.onPrimary,
                            tooltip: isPlaying ? 'Pause' : 'Play',
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              isPlaying ? playerSvc.pause() : playerSvc.play();
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.skip_next_rounded),
                            iconSize: 26,
                            tooltip: 'Next song',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              playerSvc.next();
                            },
                          ),
                        ],
                      ),
                    ),
                    const _MiniPlayerProgressLine(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniPlayerProgressLine extends ConsumerWidget {
  const _MiniPlayerProgressLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(playbackProgressProvider).asData?.value;
    final posMs = progress?.position.inMilliseconds ?? 0;
    final durMs = progress?.duration.inMilliseconds ?? 0;
    final ratio = durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0) : 0.0;

    return LinearProgressIndicator(
      value: ratio,
      minHeight: 2.5,
      backgroundColor: Colors.transparent,
      valueColor: AlwaysStoppedAnimation<Color>(
        Theme.of(context).colorScheme.primary,
      ),
    );
  }
}
