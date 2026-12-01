import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/song_list_tile.dart';

class FavoritesScreen extends ConsumerWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favoritesAsync = ref.watch(favoriteSongsProvider);

    return Scaffold(
      appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Favorites'),
                favoritesAsync.when(
                  data: (songs) => Text(
                    '${songs.length} song${songs.length == 1 ? '' : 's'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  loading: () => const SizedBox.shrink(),
                  error: (_, _) => const SizedBox.shrink(),
                ),
              ],
            ),
          ),
          body: favoritesAsync.when(
            data: (songs) {
              if (songs.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: EmptyStateView.favorites(
                      onAction: () => context.go('/library'),
                    ),
                  ),
                );
              }

          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                        ),
                        onPressed: () {
                          final playerService = ref.read(audioPlayerServiceProvider);
                          playerService.playQueue(songs, startIndex: 0);
                          context.push('/player');
                        },
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Play All'),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                        ),
                        onPressed: () {
                          final playerService = ref.read(audioPlayerServiceProvider);
                          final shuffled = List.of(songs)..shuffle();
                          playerService.playQueue(shuffled, startIndex: 0);
                          context.push('/player');
                        },
                        icon: const Icon(Icons.shuffle),
                        label: const Text('Shuffle'),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    return SongListTile(
                      song: song,
                      showFavoriteButton: true,
                      onTap: () {
                        final playerService = ref.read(audioPlayerServiceProvider);
                        playerService.playQueue(songs, startIndex: index);
                        context.push('/player');
                      },
                      onFavoriteToggle: () async {
                        await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
                        if (!context.mounted) return;
                        ref.invalidate(favoriteSongsProvider);
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
        loading: () => const SongListSkeleton(itemCount: 8),
        error: (error, stackTrace) => ErrorStateView(
          title: 'Favorites Error',
          message: error.toString(),
          onRetry: () => ref.invalidate(favoriteSongsProvider),
        ),
      ),
    );
  }
}
