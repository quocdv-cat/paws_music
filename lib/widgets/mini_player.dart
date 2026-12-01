// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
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
      child: GlassContainer(
        borderRadius: BorderRadius.zero,
        showBorder: false,
        tintColor: colorScheme.surfaceContainerHighest,
        child: InkWell(
          onTap: () => context.push(AppRoutes.player),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
            children: [
              Hero(
                tag: 'artwork-${currentSong.id}',
                child: ArtworkImage(
                  artworkPath: currentSong.artworkPath,
                  size: 48,
                  borderRadius: BorderRadius.circular(8),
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
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    Text(
                      currentSong.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.skip_previous_rounded),
                iconSize: 28,
                tooltip: 'Previous song',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => playerSvc.previous(),
              ),
              AnimatedPlayPauseButton(
                isPlaying: isPlaying,
                size: 48,
                iconSize: 26,
                color: colorScheme.primary,
                iconColor: colorScheme.onPrimary,
                tooltip: isPlaying ? 'Pause' : 'Play',
                onPressed: () => isPlaying ? playerSvc.pause() : playerSvc.play(),
              ),
              IconButton(
                icon: const Icon(Icons.skip_next_rounded),
                iconSize: 28,
                tooltip: 'Next song',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => playerSvc.next(),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }
}
