import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../repositories/history_repository.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/listening_activity_chart.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/song_list_tile.dart';

final listeningInsightsProvider = FutureProvider<ListeningInsights>((ref) async {
  return ref.watch(historyRepositoryProvider).getListeningInsights();
});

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
    _tabController = TabController(length: 4, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final statsAsync = ref.watch(detailedStatisticsProvider);
    final insightsAsync = ref.watch(listeningInsightsProvider);
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(isVi ? 'Thống kê & Phân tích' : 'Statistics & Insights'),
      ),
      body: statsAsync.when(
        loading: () => const _StatisticsLoadingSkeleton(),
        error: (e, _) => ErrorStateView(
          title: isVi ? 'Lỗi thống kê' : 'Statistics Error',
          message: e.toString(),
          language: strings.language,
          onRetry: () {
            ref.invalidate(detailedStatisticsProvider);
            ref.invalidate(listeningInsightsProvider);
          },
        ),
        data: (stats) {
          final totalHours =
              (stats.totalListeningTimeMs / (1000 * 60 * 60)).toStringAsFixed(1);

          return NestedScrollView(
            headerSliverBuilder: (context, innerBoxIsScrolled) {
              return [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: _RecapEntryBanner(
                      onTap: () => context.push(AppRoutes.recap),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                    child: Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Expanded(child: _buildStatItem(isVi ? 'Bài hát' : 'Songs', '${stats.totalSongs}')),
                          Expanded(child: _buildStatItem(isVi ? 'Album' : 'Albums', '${stats.totalAlbums}')),
                          Expanded(child: _buildStatItem(isVi ? 'Nghệ sĩ' : 'Artists', '${stats.totalArtists}')),
                          Expanded(child: _buildStatItem(isVi ? 'Thời gian' : 'Time', isVi ? '$totalHours giờ' : '$totalHours hrs')),
                        ],
                      ),
                    ),
                  ),
                ),
                SliverPersistentHeader(
                  pinned: true,
                  delegate: _SliverAppBarDelegate(
                    TabBar(
                      controller: _tabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [
                        Tab(text: isVi ? 'Tổng quan' : 'Insights'),
                        Tab(text: isVi ? 'Bài hát nhiều' : 'Top Songs'),
                        Tab(text: isVi ? 'Nghệ sĩ nhiều' : 'Top Artists'),
                        Tab(text: isVi ? 'Album nhiều' : 'Top Albums'),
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
                _buildInsightsTab(stats, insightsAsync, isVi),
                _buildSongsTab(stats, isVi),
                _buildArtistsTab(stats, isVi),
                _buildAlbumsTab(stats, isVi),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildInsightsTab(
    DetailedStatistics stats,
    AsyncValue<ListeningInsights> insightsAsync,
    bool isVi,
  ) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        insightsAsync.when(
          loading: () => const ShimmerSkeleton(
            child: Column(
              children: [
                SkeletonBox(width: double.infinity, height: 76, borderRadius: 16),
                SizedBox(height: 12),
                SkeletonBox(width: double.infinity, height: 220, borderRadius: 16),
              ],
            ),
          ),
          error: (_, _) => const SizedBox.shrink(),
          data: (insights) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _InsightsSummaryCard(insights: insights, isVi: isVi),
              const SizedBox(height: 12),
              ListeningActivityChart(
                dailyActivity: insights.dailyActivity,
                isVi: isVi,
              ),
            ],
          ),
        ),
        if (stats.mostPlayedSong != null ||
            stats.mostPlayedArtist != null ||
            stats.mostPlayedAlbum != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isVi ? 'Nổi bật mọi thời đại' : 'All-Time Highlights',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                if (stats.mostPlayedSong != null)
                  _buildHighlightRow(
                    Icons.music_note_rounded,
                    isVi ? 'Bài hát đầu bảng' : 'Top Song',
                    stats.mostPlayedSong!.title,
                    isVi
                        ? '${stats.mostPlayedSong!.playCount} lượt'
                        : '${stats.mostPlayedSong!.playCount} plays',
                  ),
                if (stats.mostPlayedArtist != null)
                  _buildHighlightRow(
                    Icons.person_rounded,
                    isVi ? 'Nghệ sĩ đầu bảng' : 'Top Artist',
                    stats.mostPlayedArtist!.key,
                    isVi
                        ? '${stats.mostPlayedArtist!.value} lượt'
                        : '${stats.mostPlayedArtist!.value} plays',
                  ),
                if (stats.mostPlayedAlbum != null)
                  _buildHighlightRow(
                    Icons.album_rounded,
                    isVi ? 'Album đầu bảng' : 'Top Album',
                    stats.mostPlayedAlbum!.key,
                    isVi
                        ? '${stats.mostPlayedAlbum!.value} lượt'
                        : '${stats.mostPlayedAlbum!.value} plays',
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStatItem(String label, String value) {
    return Column(
      children: [
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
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

  Widget _buildSongsTab(DetailedStatistics stats, bool isVi) {
    if (stats.rankedSongs.isEmpty) {
      return Center(
        child: Text(
          isVi
              ? 'Chưa ghi nhận thống kê lượt phát bài hát nào.'
              : 'No song play statistics recorded yet.',
        ),
      );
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
                    isVi ? '${song.playCount} lượt' : '${song.playCount} plays',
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

  Widget _buildArtistsTab(DetailedStatistics stats, bool isVi) {
    if (stats.rankedArtists.isEmpty) {
      return Center(
        child: Text(
          isVi
              ? 'Chưa ghi nhận thống kê nghệ sĩ nào.'
              : 'No artist play statistics recorded yet.',
        ),
      );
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
              isVi ? '${entry.value} lượt' : '${entry.value} plays',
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

  Widget _buildAlbumsTab(DetailedStatistics stats, bool isVi) {
    if (stats.rankedAlbums.isEmpty) {
      return Center(
        child: Text(
          isVi
              ? 'Chưa ghi nhận thống kê album nào.'
              : 'No album play statistics recorded yet.',
        ),
      );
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
              isVi ? '${entry.value} lượt' : '${entry.value} plays',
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

class _RecapEntryBanner extends ConsumerWidget {
  const _RecapEntryBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final primary = theme.colorScheme.primary;
    final tintBg = Color.lerp(
      semantic.surfaceElevated,
      primary,
      theme.brightness == Brightness.dark ? 0.16 : 0.10,
    )!;

    return Container(
      decoration: BoxDecoration(
        color: tintBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: primary.withValues(alpha: 0.28),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: theme.brightness == Brightness.dark ? 0.24 : 0.06,
            ),
            offset: const Offset(0, 6),
            blurRadius: 18,
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          key: const ValueKey('statistics_recap_banner'),
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: primary.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.auto_stories_rounded,
                      color: primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          strings.recapBannerTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: semantic.textPrimary,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          strings.recapBannerSubtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: semantic.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    Icons.arrow_forward_rounded,
                    color: semantic.textPrimary,
                    size: 20,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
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

class _InsightsSummaryCard extends StatelessWidget {
  const _InsightsSummaryCard({required this.insights, required this.isVi});

  final ListeningInsights insights;
  final bool isVi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final periodMinutes =
        (insights.totalTimeMsInPeriod / 60000).round();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: _InsightMetricTile(
              icon: Icons.local_fire_department_rounded,
              label: isVi ? 'Chuỗi ngày' : 'Streak',
              value: isVi
                  ? '${insights.currentStreakDays}n'
                  : '${insights.currentStreakDays}d',
            ),
          ),
          Expanded(
            child: _InsightMetricTile(
              icon: Icons.emoji_events_rounded,
              label: isVi ? 'Cao nhất' : 'Best',
              value: isVi
                  ? '${insights.longestStreakDays}n'
                  : '${insights.longestStreakDays}d',
            ),
          ),
          Expanded(
            child: _InsightMetricTile(
              icon: Icons.schedule_rounded,
              label: isVi ? 'Giờ cao điểm' : 'Peak Hour',
              value: insights.formattedPeakHour,
            ),
          ),
          Expanded(
            child: _InsightMetricTile(
              icon: Icons.headphones_rounded,
              label: isVi ? 'Phút 14n' : '14d Min',
              value: isVi ? '${periodMinutes}p' : '${periodMinutes}m',
            ),
          ),
        ],
      ),
    );
  }
}

class _InsightMetricTile extends StatelessWidget {
  const _InsightMetricTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.primary),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _StatisticsLoadingSkeleton extends StatelessWidget {
  const _StatisticsLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return ShimmerSkeleton(
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const NeverScrollableScrollPhysics(),
        children: const [
          SkeletonBox(width: double.infinity, height: 132, borderRadius: 16),
          SizedBox(height: 12),
          SkeletonBox(width: double.infinity, height: 76, borderRadius: 16),
          SizedBox(height: 12),
          SkeletonBox(width: double.infinity, height: 220, borderRadius: 16),
          SizedBox(height: 16),
          SongListTileSkeleton(),
          SongListTileSkeleton(),
          SongListTileSkeleton(),
          SongListTileSkeleton(),
        ],
      ),
    );
  }
}
