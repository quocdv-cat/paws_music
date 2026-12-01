import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/song_list_tile.dart';

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({
    super.key,
    required this.albumName,
  });

  final String albumName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final albumDetailsAsync = ref.watch(albumDetailsProvider(albumName));
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(albumName.isNotEmpty ? albumName : 'Album'),
      ),
      body: albumDetailsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Text('Failed to load album: $error'),
          ),
        ),
        data: (details) {
          if (details == null || details.songs.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.album_outlined,
                    size: 64,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 16),
                  Text('Album not found', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  Text('No tracks found for "$albumName"', style: theme.textTheme.bodyMedium),
                ],
              ),
            );
          }

          final info = details.info;
          final songs = details.songs;
          final totalDuration = AppUtils.formatDuration(info.totalDurationMs);

          return CustomScrollView(
            slivers: [
              // Album Header Card
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: Column(
                    children: [
                      // Large Artwork
                      ArtworkImage(
                        artworkPath: info.artworkPath,
                        size: 200,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      const SizedBox(height: 16),

                      // Album Title
                      Text(
                        info.name,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 6),

                      // Artist (Tappable to open Artist Screen)
                      Semantics(
                        button: true,
                        label: 'View artist ${info.artist}',
                        child: InkWell(
                          onTap: () {
                            context.push('${AppRoutes.artist}?artistName=${Uri.encodeComponent(info.artist)}');
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: kMinInteractiveDimension,
                              minHeight: kMinInteractiveDimension,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              child: Center(
                                widthFactor: 1.0,
                                child: Text(
                                  info.artist,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: theme.colorScheme.primary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),

                      // Metadata: Year, Song count, Duration
                      Text(
                        '${info.year > 0 ? '${info.year} • ' : ''}${info.songCount} songs • $totalDuration',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Actions: Play & Shuffle
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(88, kMinInteractiveDimension),
                            ),
                            onPressed: () => _playAlbum(ref, context, songs, 0),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: const Text('Play'),
                          ),
                          const SizedBox(width: 16),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(88, kMinInteractiveDimension),
                            ),
                            onPressed: () => _shuffleAlbum(ref, context, songs),
                            icon: const Icon(Icons.shuffle_rounded),
                            label: const Text('Shuffle'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              const SliverToBoxAdapter(
                child: Divider(height: 1),
              ),

              // Tracks List
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final song = songs[index];
                    return SongListTile(
                      song: song,
                      showFavoriteButton: true,
                      onTap: () => _playAlbum(ref, context, songs, index),
                      onFavoriteToggle: () async {
                        await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
                        if (!context.mounted) return;
                        ref.invalidate(favoriteSongsProvider);
                        ref.invalidate(albumDetailsProvider(albumName));
                      },
                    );
                  },
                  childCount: songs.length,
                ),
              ),

              const SliverToBoxAdapter(
                child: SizedBox(height: 80),
              ),
            ],
          );
        },
      ),
    );
  }

  void _playAlbum(WidgetRef ref, BuildContext context, List<Song> songs, int startIndex) {
    final playerService = ref.read(audioPlayerServiceProvider);
    playerService.playQueue(songs, startIndex: startIndex);
    context.push(AppRoutes.player);
  }

  void _shuffleAlbum(WidgetRef ref, BuildContext context, List<Song> songs) {
    final playerService = ref.read(audioPlayerServiceProvider);
    final shuffled = List<Song>.from(songs)..shuffle();
    playerService.playQueue(shuffled, startIndex: 0);
    context.push(AppRoutes.player);
  }
}
