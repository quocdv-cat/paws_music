import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final Set<String> _downloadingIds = {};

  Future<void> _downloadSong(Song song) async {
    if (_downloadingIds.contains(song.id)) return;
    setState(() => _downloadingIds.add(song.id));

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Downloading "${song.title}"...')),
      );
    }

    try {
      final quality = ref.read(audioPlayerServiceProvider).streamQuality;
      final localSong = await ref.read(youtubeBackendProvider).downloadToLocal(
            song,
            quality: quality,
          );
      await ref.read(songRepositoryProvider).upsertSongs([localSong]);
      invalidateLibrarySongLists(ref);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(homeScreenDataProvider);
      ref.invalidate(storageStatsProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded "${song.title}" to Library')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingIds.remove(song.id));
      }
    }
  }

  Future<void> _startRadio(Song song) async {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    await playerSvc.playQueue([song], startIndex: 0);

    try {
      final related =
          await ref.read(youtubeBackendProvider).getRelatedTracks(videoId);
      for (final track in related) {
        await playerSvc.addToQueue(track);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Radio started with ${related.length + 1} tracks'),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _addToPlaylist(Song song) async {
    await ref.read(songRepositoryProvider).upsertSongs([song]);
    if (!mounted) return;

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final playlistsAsync = ref.watch(playlistsProvider);
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Add to Playlist',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: playlistsAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                    error: (e, _) => Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Error: $e'),
                    ),
                    data: (playlists) {
                      if (playlists.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No local playlists yet. Create one in Library tab.',
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        itemCount: playlists.length,
                        itemBuilder: (_, idx) {
                          final pl = playlists[idx];
                          return ListTile(
                            leading: const Icon(Icons.playlist_play_rounded),
                            title: Text(pl.name),
                            onTap: () async {
                              await ref
                                  .read(playlistRepositoryProvider)
                                  .addSongToPlaylist(pl.id, song.id);
                              ref.invalidate(playlistWithSongsProvider(pl.id));
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Added to "${pl.name}"'),
                                  ),
                                );
                              }
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _playQueue(
    List<Song> songs,
    int index, {
    bool shuffle = false,
  }) async {
    if (songs.isEmpty) return;
    HapticFeedback.lightImpact();
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final queue = shuffle ? (List<Song>.from(songs)..shuffle()) : songs;
    await playerSvc.playQueue(queue, startIndex: shuffle ? 0 : index);
    if (mounted) {
      context.push(AppRoutes.player);
    }
  }

  Future<void> _showTrackActionSheet(List<Song> queue, int index) async {
    final song = queue[index];
    final strings = ref.read(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: ArtworkImage(
                  artworkPath: song.artworkPath,
                  size: 48,
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: Text(strings.playNow),
                onTap: () {
                  Navigator.pop(ctx);
                  _playQueue(queue, index);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: Text(strings.playNext),
                onTap: () {
                  Navigator.pop(ctx);
                  playerSvc.addNext(song);
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(strings.addToQueue),
                onTap: () {
                  Navigator.pop(ctx);
                  playerSvc.addToQueue(song);
                },
              ),
              ListTile(
                leading: const Icon(Icons.radio_rounded),
                title: Text(strings.startRadio),
                onTap: () {
                  Navigator.pop(ctx);
                  _startRadio(song);
                },
              ),
              ListTile(
                leading: _downloadingIds.contains(song.id)
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded),
                title: Text(strings.downloadLocal),
                onTap: () {
                  Navigator.pop(ctx);
                  _downloadSong(song);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: Text(strings.addToPlaylist),
                onTap: () {
                  Navigator.pop(ctx);
                  _addToPlaylist(song);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final selectedCategory = ref.watch(ytmCategoryProvider);

    final newReleasesAsync = _isTestEnv
        ? const AsyncData(<Song>[])
        : ref.watch(ytmNewReleasesProvider);
    final videosAsync = _isTestEnv
        ? const AsyncData(<Song>[])
        : ref.watch(ytmMusicVideosProvider);
    final moodsTracksAsync =
        _isTestEnv ? const AsyncData(<Song>[]) : ref.watch(ytmTracksProvider);

    const moodChips = ['Top Hits', 'V-Pop', 'Lo-Fi Chill', 'Acoustic', 'EDM'];

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          if (_isTestEnv) return;
          ref.invalidate(ytmNewReleasesProvider);
          ref.invalidate(ytmMusicVideosProvider);
          ref.invalidate(ytmTracksProvider);
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Text(
                    strings.navNew,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ),
            ),

            // Section 1: Albums and singles
            SliverToBoxAdapter(
              child: _SectionTitle(title: strings.albumsAndSingles),
            ),
            SliverToBoxAdapter(
              child: newReleasesAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: CardGridSkeleton(itemCount: 2),
                ),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ErrorStateView(
                    title: 'Unable to Load New Releases',
                    message: e.toString(),
                    onRetry: () => ref.invalidate(ytmNewReleasesProvider),
                  ),
                ),
                data: (songs) {
                  if (songs.isEmpty) {
                    return const SizedBox(height: 16);
                  }
                  return SizedBox(
                    height: 224,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: songs.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, index) {
                        final song = songs[index];
                        return SizedBox(
                          width: 164,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(18),
                            onTap: () => _playQueue(songs, index),
                            onLongPress: () =>
                                _showTrackActionSheet(songs, index),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ArtworkImage(
                                  artworkPath: song.artworkPath,
                                  width: 164,
                                  height: 164,
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),

            // Section 2: Music videos (4-row horizontal column layout matching reference)
            SliverToBoxAdapter(
              child: _SectionTitle(title: strings.musicVideos),
            ),
            SliverToBoxAdapter(
              child: videosAsync.when(
                loading: () => const SongListSkeleton(itemCount: 4),
                error: (e, _) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: ErrorStateView(
                    title: 'Unable to Load Music Videos',
                    message: e.toString(),
                    onRetry: () => ref.invalidate(ytmMusicVideosProvider),
                  ),
                ),
                data: (songs) {
                  if (songs.isEmpty) {
                    return const SizedBox(height: 12);
                  }
                  const rowsPerCol = 4;
                  final colCount = (songs.length / rowsPerCol).ceil();
                  final colWidth = MediaQuery.sizeOf(context).width * 0.83;

                  return SizedBox(
                    height: 280,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: colCount,
                      separatorBuilder: (_, _) => const SizedBox(width: 14),
                      itemBuilder: (context, colIdx) {
                        final start = colIdx * rowsPerCol;
                        final end =
                            (start + rowsPerCol).clamp(0, songs.length);
                        final colSongs = songs.sublist(start, end);

                        return SizedBox(
                          width: colWidth,
                          child: Column(
                            children: [
                              for (var r = 0; r < colSongs.length; r++)
                                Expanded(
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(14),
                                    onTap: () => _playQueue(songs, start + r),
                                    onLongPress: () =>
                                        _showTrackActionSheet(songs, start + r),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      child: Row(
                                        children: [
                                          ArtworkImage(
                                            artworkPath: colSongs[r].artworkPath,
                                            size: 54,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  colSongs[r].title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme.bodyMedium
                                                      ?.copyWith(
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  colSongs[r].artist,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: theme
                                                      .textTheme.bodySmall
                                                      ?.copyWith(
                                                    color: theme.colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.more_vert_rounded,
                                              size: 20,
                                            ),
                                            color: theme
                                                .colorScheme.onSurfaceVariant,
                                            onPressed: () =>
                                                _showTrackActionSheet(
                                              songs,
                                              start + r,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),

            // Section 3: Moods & Genres
            SliverToBoxAdapter(
              child: _SectionTitle(title: strings.moodsAndGenres),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: moodChips.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final cat = moodChips[idx];
                    final selected = selectedCategory == cat;
                    return ChoiceChip(
                      label: Text(cat),
                      selected: selected,
                      showCheckmark: false,
                      backgroundColor: isDark
                          ? const Color(0xFF1A1A22)
                          : theme.colorScheme.surfaceContainerHigh,
                      selectedColor: theme.colorScheme.primaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22),
                      ),
                      onSelected: (_) {
                        HapticFeedback.selectionClick();
                        ref.read(ytmCategoryProvider.notifier).setCategory(cat);
                      },
                    );
                  },
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: moodsTracksAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: SongListSkeleton(itemCount: 3),
                ),
                error: (_, _) => const SizedBox.shrink(),
                data: (songs) {
                  if (songs.isEmpty) return const SizedBox.shrink();
                  return SizedBox(
                    height: 214,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      itemCount: songs.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, idx) {
                        final song = songs[idx];
                        return SizedBox(
                          width: 148,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => _playQueue(songs, idx),
                            onLongPress: () => _showTrackActionSheet(songs, idx),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ArtworkImage(
                                  artworkPath: song.artworkPath,
                                  width: 148,
                                  height: 148,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),

            const SliverToBoxAdapter(
              child: SizedBox(height: 185),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
      child: Text(
        title,
        style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
      ),
    );
  }
}
