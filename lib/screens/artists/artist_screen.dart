import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../models/song.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/song_list_tile.dart';

class ArtistScreen extends ConsumerWidget {
  const ArtistScreen({
    super.key,
    required this.artistName,
  });

  final String artistName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artistDetailsAsync = ref.watch(artistDetailsProvider(artistName));
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(artistName.isNotEmpty ? artistName : (isVi ? 'Nghệ sĩ' : 'Artist')),
      ),
      body: artistDetailsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) {
          final message = switch (error) {
            SocketException _ => isVi
                ? 'Không có kết nối mạng. Vui lòng thử lại.'
                : 'No internet connection. Please try again.',
            TimeoutException _ => isVi
                ? 'Yêu cầu quá thời gian chờ. Vui lòng thử lại.'
                : 'Request timed out. Please try again.',
            _ => isVi
                ? 'Không thể tải nghệ sĩ lúc này. Vui lòng thử lại.'
                : 'Unable to load this artist right now. Please try again.',
          };
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Text(message, textAlign: TextAlign.center),
            ),
          );
        },
        data: (details) {
          if (details == null || details.allSongs.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.person_outline_rounded,
                    size: 64,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    isVi ? 'Không tìm thấy nghệ sĩ' : 'Artist not found',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    isVi
                        ? 'Không có bài hát nào cho "$artistName"'
                        : 'No songs found for "$artistName"',
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            );
          }

          final info = details.info;
          final topSongs = details.topSongs;
          final allSongs = details.allSongs;
          final albums = details.albums;

          return CustomScrollView(
            slivers: [
              // Artist Header
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: Column(
                    children: [
                      // Avatar (supports both local files and remote URLs safely)
                      ArtworkImage(
                        artworkPath: info.artworkPath,
                        size: 128,
                        borderRadius: BorderRadius.circular(64),
                        placeholder: Container(
                          width: 128,
                          height: 128,
                          decoration: BoxDecoration(
                            color: theme.colorScheme.primaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.person_rounded,
                            size: 64,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Artist Name
                      Text(
                        info.name,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),

                      // Metadata: Song count, Album count
                      Text(
                        '${info.songCount} ${isVi ? 'bài hát' : 'songs'} • ${info.albumCount} album${isVi ? '' : 's'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 20),

                      // Actions: Play All & Shuffle
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(88, kMinInteractiveDimension),
                            ),
                            onPressed: () => _playSongs(ref, context, allSongs, 0),
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(isVi ? 'Phát tất cả' : 'Play All'),
                          ),
                          const SizedBox(width: 16),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(88, kMinInteractiveDimension),
                            ),
                            onPressed: () => _shuffleSongs(ref, context, allSongs),
                            icon: const Icon(Icons.shuffle_rounded),
                            label: Text(isVi ? 'Trộn bài' : 'Shuffle'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Most Played Section (Top Tracks)
              if (topSongs.isNotEmpty && topSongs.any((s) => s.playCount > 0)) ...[
                SliverToBoxAdapter(
                  child: _buildSectionHeader(context, isVi ? 'Bài hát nổi bật' : 'Top Tracks'),
                ),
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) {
                      final song = topSongs[index];
                      return ListTile(
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 24,
                              child: Text(
                                '${index + 1}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            ArtworkImage(
                              artworkPath: song.artworkPath,
                              size: 44,
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ],
                        ),
                        title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('${song.album} • ${song.playCount} ${isVi ? 'lượt phát' : 'plays'}'),
                        trailing: IconButton(
                          tooltip: song.isFavorite
                              ? (isVi ? 'Bỏ yêu thích' : 'Remove from favorites')
                              : (isVi ? 'Thêm vào yêu thích' : 'Add to favorites'),
                          constraints: const BoxConstraints(
                            minWidth: kMinInteractiveDimension,
                            minHeight: kMinInteractiveDimension,
                          ),
                          icon: Icon(
                            song.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                            color: song.isFavorite ? theme.colorScheme.error : null,
                          ),
                          onPressed: () async {
                            await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
                            if (!context.mounted) return;
                            ref.invalidate(favoriteSongsProvider);
                            ref.invalidate(artistDetailsProvider(artistName));
                          },
                        ),
                        onTap: () => _playSongs(ref, context, topSongs, index),
                      );
                    },
                    childCount: topSongs.length,
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],

              // Albums Section (Horizontal Scroll)
              if (albums.isNotEmpty) ...[
                SliverToBoxAdapter(
                  child: _buildSectionHeader(context, 'Albums (${albums.length})'),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 190,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
                      itemCount: albums.length,
                      itemBuilder: (context, index) {
                        final album = albums[index];
                        return Semantics(
                          button: true,
                          label: isVi
                              ? 'Mở album ${album.name}'
                              : 'Open album ${album.name}',
                          child: Container(
                            width: 130,
                            margin: const EdgeInsets.only(right: 12.0),
                            child: InkWell(
                              onTap: () {
                                context.push('${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}');
                              },
                              borderRadius: BorderRadius.circular(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ArtworkImage(
                                    artworkPath: album.artworkPath,
                                    width: 130,
                                    height: 120,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    album.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    '${album.songCount} ${isVi ? 'bài hát' : 'songs'}${album.year > 0 ? ' • ${album.year}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 16)),
              ],

              // All Songs Section
              SliverToBoxAdapter(
                child: _buildSectionHeader(context, '${isVi ? 'Tất cả bài hát' : 'All Songs'} (${allSongs.length})'),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final song = allSongs[index];
                    return SongListTile(
                      song: song,
                      showFavoriteButton: true,
                      onTap: () => _playSongs(ref, context, allSongs, index),
                      onFavoriteToggle: () async {
                        await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
                        if (!context.mounted) return;
                        ref.invalidate(favoriteSongsProvider);
                        ref.invalidate(artistDetailsProvider(artistName));
                      },
                    );
                  },
                  childCount: allSongs.length,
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

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }

  void _playSongs(WidgetRef ref, BuildContext context, List<Song> songs, int startIndex) {
    final playerService = ref.read(audioPlayerServiceProvider);
    playerService.playQueue(songs, startIndex: startIndex);
    context.push(AppRoutes.player);
  }

  void _shuffleSongs(WidgetRef ref, BuildContext context, List<Song> songs) {
    final playerService = ref.read(audioPlayerServiceProvider);
    final shuffled = List<Song>.from(songs)..shuffle();
    playerService.playQueue(shuffled, startIndex: 0);
    context.push(AppRoutes.player);
  }
}
