import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/song_list_tile.dart';

class StatisticsScreen extends ConsumerStatefulWidget {
  const StatisticsScreen({super.key});

  @override
  ConsumerState<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends ConsumerState<StatisticsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(detailedStatisticsProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Statistics & Insights'),
      ),
      body: statsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorStateView(
          title: 'Statistics Error',
          message: e.toString(),
          onRetry: () => ref.invalidate(detailedStatisticsProvider),
        ),
        data: (stats) {
          final totalHours = (stats.totalListeningTimeMs / (1000 * 60 * 60)).toStringAsFixed(1);

          return NestedScrollView(
            headerSliverBuilder: (context, innerBoxIsScrolled) {
              return [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Overview Stats Card
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                children: [
                                  _buildStatItem('Songs', '${stats.totalSongs}'),
                                  _buildStatItem('Albums', '${stats.totalAlbums}'),
                                  _buildStatItem('Artists', '${stats.totalArtists}'),
                                  _buildStatItem('Time', '$totalHours hrs'),
                                ],
                              ),
                              if (stats.mostPlayedSong != null ||
                                  stats.mostPlayedArtist != null ||
                                  stats.mostPlayedAlbum != null) ...[
                                const SizedBox(height: 12),
                                const Divider(),
                                const SizedBox(height: 8),
                                if (stats.mostPlayedSong != null)
                                  _buildHighlightRow(
                                    Icons.music_note_rounded,
                                    'Top Song',
                                    stats.mostPlayedSong!.title,
                                    '${stats.mostPlayedSong!.playCount} plays',
                                  ),
                                if (stats.mostPlayedArtist != null)
                                  _buildHighlightRow(
                                    Icons.person_rounded,
                                    'Top Artist',
                                    stats.mostPlayedArtist!.key,
                                    '${stats.mostPlayedArtist!.value} plays',
                                  ),
                                if (stats.mostPlayedAlbum != null)
                                  _buildHighlightRow(
                                    Icons.album_rounded,
                                    'Top Album',
                                    stats.mostPlayedAlbum!.key,
                                    '${stats.mostPlayedAlbum!.value} plays',
                                  ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _SliverAppBarDelegate(
                    TabBar(
                      controller: _tabController,
                      tabs: const [
                        Tab(text: 'Top Songs'),
                        Tab(text: 'Top Artists'),
                        Tab(text: 'Top Albums'),
                      ],
                    ),
                    theme.scaffoldBackgroundColor,
                  ),
                ),
              ];
            },
            body: TabBarView(
              controller: _tabController,
              children: [
                _buildSongsTab(stats),
                _buildArtistsTab(stats),
                _buildAlbumsTab(stats),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildStatItem(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 2),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  Widget _buildHighlightRow(IconData icon, String label, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13),
            ),
          ),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _buildSongsTab(DetailedStatistics stats) {
    if (stats.rankedSongs.isEmpty) {
      return const Center(child: Text('No song play statistics recorded yet.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: stats.rankedSongs.length,
      itemBuilder: (context, index) {
        final song = stats.rankedSongs[index];
        return Row(
          children: [
            SizedBox(
              width: 44,
              child: Center(
                child: Text(
                  '#${index + 1}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: index < 3 ? Theme.of(context).colorScheme.primary : null,
                  ),
                ),
              ),
            ),
            Expanded(
              child: SongListTile(
                song: song,
                showFavoriteButton: false,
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
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
                onTap: () {
                  final player = ref.read(audioPlayerServiceProvider);
                  player.playQueue(stats.rankedSongs, startIndex: index);
                  context.push(AppRoutes.player);
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildArtistsTab(DetailedStatistics stats) {
    if (stats.rankedArtists.isEmpty) {
      return const Center(child: Text('No artist play statistics recorded yet.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: stats.rankedArtists.length,
      itemBuilder: (context, index) {
        final entry = stats.rankedArtists[index];
        return ListTile(
          leading: SizedBox(
            width: 32,
            child: Center(
              child: Text(
                '#${index + 1}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: index < 3 ? Theme.of(context).colorScheme.primary : null,
                ),
              ),
            ),
          ),
          title: Text(entry.key, style: const TextStyle(fontWeight: FontWeight.w600)),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${entry.value} plays',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          onTap: () {
            context.push('${AppRoutes.artist}?artistName=${Uri.encodeComponent(entry.key)}');
          },
        );
      },
    );
  }

  Widget _buildAlbumsTab(DetailedStatistics stats) {
    if (stats.rankedAlbums.isEmpty) {
      return const Center(child: Text('No album play statistics recorded yet.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: stats.rankedAlbums.length,
      itemBuilder: (context, index) {
        final entry = stats.rankedAlbums[index];
        return ListTile(
          leading: SizedBox(
            width: 32,
            child: Center(
              child: Text(
                '#${index + 1}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: index < 3 ? Theme.of(context).colorScheme.primary : null,
                ),
              ),
            ),
          ),
          title: Text(entry.key, style: const TextStyle(fontWeight: FontWeight.w600)),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${entry.value} plays',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
          onTap: () {
            context.push('${AppRoutes.album}?albumName=${Uri.encodeComponent(entry.key)}');
          },
        );
      },
    );
  }
}

class _SliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  _SliverAppBarDelegate(this._tabBar, this._backgroundColor);

  final TabBar _tabBar;
  final Color _backgroundColor;

  @override
  double get minExtent => _tabBar.preferredSize.height;
  @override
  double get maxExtent => _tabBar.preferredSize.height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      color: _backgroundColor,
      child: _tabBar,
    );
  }

  @override
  bool shouldRebuild(_SliverAppBarDelegate oldDelegate) {
    return oldDelegate._backgroundColor != _backgroundColor ||
        oldDelegate._tabBar != _tabBar;
  }
}
