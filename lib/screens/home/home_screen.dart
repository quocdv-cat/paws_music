import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/constants/app_constants.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/settings_provider.dart';
import '../../repositories/playback_position_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();
    // Ensure playback tracker is initialized
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(playbackTrackerProvider);
    });
  }

  String _getGreeting() {
    final strings = ref.read(appStringsProvider);
    final hour = DateTime.now().hour;
    if (hour < 12) {
      return strings.greetingMorning;
    } else if (hour < 17) {
      return strings.greetingAfternoon;
    } else {
      return strings.greetingEvening;
    }
  }

  Future<void> _playSong(Song song, List<Song> queue) async {
    final playerService = ref.read(audioPlayerServiceProvider);
    final startIndex = queue.indexWhere((s) => s.id == song.id);
    await playerService.setQueue(queue, startIndex: startIndex >= 0 ? startIndex : 0);
    await playerService.play();
  }

  Future<void> _resumeSong(SongWithPosition item) async {
    final playerService = ref.read(audioPlayerServiceProvider);
    final songRepo = ref.read(songRepositoryProvider);
    final song = await songRepo.getSongById(item.songId);
    
    if (song != null) {
      await playerService.setQueue([song]);
      await playerService.seek(Duration(milliseconds: item.position));
      await playerService.play();
    }
  }

  Widget _buildSectionHeader(String title, {VoidCallback? onSeeAll}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
          ),
          if (onSeeAll != null)
            TextButton(
              onPressed: onSeeAll,
              child: const Text('See All'),
            ),
        ],
      ),
    );
  }

  Widget _buildContinueListeningSection(List<SongWithPosition> items) {
    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader('Continue Listening'),
        SizedBox(
          height: 100,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12.0),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return Container(
                width: 250,
                margin: const EdgeInsets.symmetric(horizontal: 4.0),
                child: Card(
                  elevation: 2,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: InkWell(
                    onTap: () => _resumeSong(item),
                    borderRadius: BorderRadius.circular(12),
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Row(
                        children: [
                          ArtworkImage(
                            artworkPath: item.artworkPath,
                            width: 60,
                            height: 60,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  item.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const Spacer(),
                                LinearProgressIndicator(
                                  value: item.progress,
                                  backgroundColor: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.play_circle_fill,
                            color: Theme.of(context).colorScheme.primary,
                            size: 32,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildHorizontalSongList(String title, List<Song> songs, {VoidCallback? onSeeAll}) {
    if (songs.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(title, onSeeAll: onSeeAll),
        SizedBox(
          height: 180,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12.0),
            itemCount: songs.length,
            itemBuilder: (context, index) {
              final song = songs[index];
              return Container(
                width: 140,
                margin: const EdgeInsets.symmetric(horizontal: 4.0),
                child: InkWell(
                  onTap: () => _playSong(song, songs),
                  borderRadius: BorderRadius.circular(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        artworkPath: song.artworkPath,
                        width: 140,
                        height: 130,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4.0),
                        child: Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4.0),
                        child: Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildFavoritesSection(List<Song> songs) {
    if (songs.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSectionHeader('Favorites', onSeeAll: () => context.push('/favorites')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.favorite, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 12),
                    const Text('Heart songs to see them here'),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      );
    }
    return _buildHorizontalSongList(
      'Favorites',
      songs.take(8).toList(),
      onSeeAll: () => context.push('/favorites'),
    );
  }

  Widget _buildMostPlayedSection(List<Song> songs) {
    if (songs.isEmpty) return const SizedBox.shrink();

    final topSongs = songs.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader('Most Played'),
        ListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: topSongs.length,
          itemBuilder: (context, index) {
            final song = topSongs[index];
            return ListTile(
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${index + 1}',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                  ),
                  const SizedBox(width: 16),
                  ArtworkImage(
                    artworkPath: song.artworkPath,
                    width: 48,
                    height: 48,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ],
              ),
              title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(song.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${song.playCount} plays',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              onTap: () => _playSong(song, topSongs),
            );
          },
        ),
        const SizedBox(height: 32),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyStateView.library(
              onAction: () => context.go(AppRoutes.library),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => context.go(AppRoutes.explore),
              icon: const Icon(Icons.explore_rounded),
              label: const Text('Explore YouTube Music & Radio'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final homeDataAsync = ref.watch(homeScreenDataProvider);
    final strings = ref.watch(appStringsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.appTitle),
        actions: [
          IconButton(
            icon: const Icon(Icons.explore_outlined),
            tooltip: strings.exploreTitle,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => context.go(AppRoutes.explore),
          ),
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: 'Search music',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => context.push(AppRoutes.search),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(homeScreenDataProvider);
        },
        child: homeDataAsync.when(
          loading: () => const SingleChildScrollView(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: SongListSkeleton(itemCount: 8),
          ),
          error: (error, stack) => Center(
            child: ErrorStateView(
              title: 'Unable to Load Home',
              message: error.toString(),
              onRetry: () => ref.invalidate(homeScreenDataProvider),
            ),
          ),
          data: (data) {
            final allEmpty = data.recentlyPlayed.isEmpty &&
                data.recentlyAdded.isEmpty &&
                data.favorites.isEmpty &&
                data.mostPlayed.isEmpty &&
                data.continueListening.isEmpty;

            if (allEmpty) {
              return CustomScrollView(
                slivers: [
                  SliverFillRemaining(
                    child: _buildEmptyState(),
                  ),
                ],
              );
            }

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16.0, 24.0, 16.0, 16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _getGreeting(),
                          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'What do you want to listen to?',
                          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                color: Theme.of(context).textTheme.bodySmall?.color,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildContinueListeningSection(data.continueListening),
                ),
                SliverToBoxAdapter(
                  child: _buildHorizontalSongList('Recently Played', data.recentlyPlayed),
                ),
                SliverToBoxAdapter(
                  child: _buildHorizontalSongList('Recently Added', data.recentlyAdded),
                ),
                SliverToBoxAdapter(
                  child: _buildFavoritesSection(data.favorites),
                ),
                SliverToBoxAdapter(
                  child: _buildMostPlayedSection(data.mostPlayed),
                ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: 80), // Padding for bottom player
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
