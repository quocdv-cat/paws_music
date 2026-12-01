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
    final currentSong = ref.watch(
      currentSongProvider.select((async) => async.asData?.value),
    );
    if (currentSong == null) return const SizedBox.shrink();

    final isPlaying = ref.watch(
      isPlayingProvider.select((async) => async.asData?.value ?? false),
    );
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Semantics(
      label: 'Mini player: ${currentSong.title} by ${currentSong.artist}',
      explicitChildNodes: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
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
            borderRadius: BorderRadius.circular(28),
            tintColor: isDark
                ? const Color(0xFF1A1A20)
                : colorScheme.surfaceContainerHigh,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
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
                              size: 42,
                              borderRadius: BorderRadius.circular(14),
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
                                const SizedBox(height: 1),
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
                          AnimatedPlayPauseButton(
                            isPlaying: isPlaying,
                            size: 26,
                            iconSize: 26,
                            showBackground: false,
                            iconColor: colorScheme.onSurface,
                            tooltip: isPlaying ? 'Pause' : 'Play',
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              isPlaying ? playerSvc.pause() : playerSvc.play();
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
    final progress = ref.watch(
      playbackProgressProvider.select((async) => async.asData?.value),
    );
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
