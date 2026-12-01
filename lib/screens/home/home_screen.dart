import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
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
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(playbackTrackerProvider);
    });
  }

  String _getGreeting(AppStrings strings) {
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
    HapticFeedback.lightImpact();
    final playerService = ref.read(audioPlayerServiceProvider);
    final startIndex = queue.indexWhere((s) => s.id == song.id);
    await playerService.setQueue(
      queue,
      startIndex: startIndex >= 0 ? startIndex : 0,
    );
    await playerService.play();
  }

  Future<void> _resumeSong(SongWithPosition item) async {
    HapticFeedback.lightImpact();
    final playerService = ref.read(audioPlayerServiceProvider);
    final songRepo = ref.read(songRepositoryProvider);
    final song = await songRepo.getSongById(item.songId);

    if (song != null) {
      await playerService.setQueue([song]);
      await playerService.seek(Duration(milliseconds: item.position));
      await playerService.play();
    }
  }

  Widget _buildSectionHeader(
    String title,
    AppStrings strings, {
    VoidCallback? onSeeAll,
  }) {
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
              child: Text(strings.seeAll),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickAccessPills(AppStrings strings) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          ActionChip(
            avatar: Icon(
              Icons.play_circle_outline_rounded,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            ),
            label: Text(strings.tabYouTubeMusic),
            onPressed: () => context.go(AppRoutes.explore),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: const Icon(Icons.playlist_play_rounded, size: 18),
            label: Text(strings.navPlaylists),
            onPressed: () => context.push(AppRoutes.playlists),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: const Icon(Icons.favorite_outline_rounded, size: 18),
            label: Text(strings.navFavorites),
            onPressed: () => context.push(AppRoutes.favorites),
          ),
          const SizedBox(width: 8),
          ActionChip(
            avatar: const Icon(Icons.history_rounded, size: 18),
            label: Text(strings.history),
            onPressed: () => context.push(AppRoutes.history),
          ),
        ],
      ),
    );
  }

  Widget _buildYouTubeQuickPicksSection(AppStrings strings) {
    if (_isTestEnv) return const SizedBox.shrink();

    final account = ref.watch(ytmAccountProvider).asData?.value;
    final songsAsync = (account != null && account.isValid)
        ? ref.watch(ytmPersonalizedHomeProvider)
        : ref.watch(ytmTracksProvider);

    return songsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (songs) {
        if (songs.isEmpty) return const SizedBox.shrink();
        final title = (account != null && account.isValid)
            ? '${strings.tabYouTubeMusic} · ${strings.ytmForYou}'
            : strings.ytmQuickPicks;
        return _buildHorizontalSongList(
          title,
          strings,
          songs.take(12).toList(),
          onSeeAll: () => context.go(AppRoutes.explore),
        );
      },
    );
  }

  Widget _buildContinueListeningSection(
    List<SongWithPosition> items,
    AppStrings strings,
  ) {
    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(strings.continueListening, strings),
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
                  child: InkWell(
                    onTap: () => _resumeSong(item),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: Row(
                        children: [
                          ArtworkImage(
                            artworkPath: item.artworkPath,
                            width: 60,
                            height: 60,
                            borderRadius: BorderRadius.circular(10),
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
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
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
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .surfaceContainerHighest,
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

  Widget _buildHorizontalSongList(
    String title,
    AppStrings strings,
    List<Song> songs, {
    VoidCallback? onSeeAll,
  }) {
    if (songs.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(title, strings, onSeeAll: onSeeAll),
        SizedBox(
          height: 184,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12.0),
            itemCount: songs.length,
            itemBuilder: (context, index) {
              final song = songs[index];
              return Container(
                width: 142,
                margin: const EdgeInsets.symmetric(horizontal: 4.0),
                child: InkWell(
                  onTap: () => _playSong(song, songs),
                  borderRadius: BorderRadius.circular(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        artworkPath: song.artworkPath,
                        width: 142,
                        height: 132,
                        borderRadius: BorderRadius.circular(14),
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

  Widget _buildFavoritesSection(List<Song> songs, AppStrings strings) {
    if (songs.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildSectionHeader(
            strings.favorites,
            strings,
            onSeeAll: () => context.push(AppRoutes.favorites),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            child: Card(
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => context.push(AppRoutes.favorites),
                child: Padding(
                  padding: const EdgeInsets.all(20.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.favorite,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(width: 12),
                      const Text('Heart songs to see them here'),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      );
    }
    return _buildHorizontalSongList(
      strings.favorites,
      strings,
      songs.take(8).toList(),
      onSeeAll: () => context.push(AppRoutes.favorites),
    );
  }

  Widget _buildMostPlayedSection(List<Song> songs, AppStrings strings) {
    if (songs.isEmpty) return const SizedBox.shrink();

    final topSongs = songs.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(strings.mostPlayed, strings),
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
                  SizedBox(
                    width: 22,
                    child: Text(
                      '${index + 1}',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ArtworkImage(
                    artworkPath: song.artworkPath,
                    width: 48,
                    height: 48,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ],
              ),
              title: Text(
                song.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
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

  Widget _buildEmptyState(AppStrings strings) {
    return ListView(
      padding: const EdgeInsets.only(top: 12, bottom: 88),
      children: [
        _buildQuickAccessPills(strings),
        const SizedBox(height: 12),
        _buildYouTubeQuickPicksSection(strings),
        Padding(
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
                label: const Text('Explore YouTube Music'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final homeDataAsync = ref.watch(homeScreenDataProvider);
    final strings = ref.watch(appStringsProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.asset(
                'assets/images/app_logo.png',
                width: 28,
                height: 28,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: 10),
            Text(strings.appTitle),
          ],
        ),
        actions: [
          IconButton(
            icon: ytmAccount?.avatarUrl != null && ytmAccount!.avatarUrl!.isNotEmpty
                ? CircleAvatar(
                    radius: 14,
                    backgroundImage: NetworkImage(ytmAccount.avatarUrl!),
                    onBackgroundImageError: (_, _) {},
                  )
                : const Icon(Icons.explore_outlined),
            tooltip: strings.tabYouTubeMusic,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => context.go(AppRoutes.explore),
          ),
          IconButton(
            icon: const Icon(Icons.search_rounded),
            tooltip: 'Search music',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => context.push(AppRoutes.search),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(homeScreenDataProvider);
          ref.invalidate(ytmTracksProvider);
          ref.invalidate(ytmPersonalizedHomeProvider);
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
              return _buildEmptyState(strings);
            }

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _getGreeting(strings),
                          style: Theme.of(context)
                              .textTheme
                              .headlineMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          strings.homeSubtitle,
                          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _buildQuickAccessPills(strings),
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildContinueListeningSection(
                    data.continueListening,
                    strings,
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildYouTubeQuickPicksSection(strings),
                ),
                SliverToBoxAdapter(
                  child: _buildHorizontalSongList(
                    strings.recentlyPlayed,
                    strings,
                    data.recentlyPlayed,
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildHorizontalSongList(
                    strings.recentlyAdded,
                    strings,
                    data.recentlyAdded,
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildFavoritesSection(data.favorites, strings),
                ),
                SliverToBoxAdapter(
                  child: _buildMostPlayedSection(data.mostPlayed, strings),
                ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: 92),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
