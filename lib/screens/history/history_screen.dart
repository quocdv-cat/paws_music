import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../repositories/history_repository.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/song_list_tile.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> {
  bool _showYtmHistory = false;

  @override
  Widget build(BuildContext context) {
    final selectedPeriod = ref.watch(historyPeriodProvider);
    final historyEntriesAsync = ref.watch(filteredHistoryProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final isYtmSignedIn = ytmAccount != null && ytmAccount.isValid;
    final showingYtm = isYtmSignedIn && _showYtmHistory;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Listening History'),
        actions: [
          if (showingYtm)
            IconButton(
              tooltip: 'Refresh YouTube Music history',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: () => ref.invalidate(ytmHistoryProvider),
            )
          else
            IconButton(
              tooltip: 'Clear history',
              icon: const Icon(Icons.delete_sweep_rounded),
              onPressed: () => _confirmClearHistory(context, ref),
            ),
        ],
      ),
      body: Column(
        children: [
          if (isYtmSignedIn) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Local History'),
                      selected: !showingYtm,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: (_) {
                        if (_showYtmHistory) {
                          setState(() => _showYtmHistory = false);
                        }
                      },
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('YouTube Music History'),
                      selected: showingYtm,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      onSelected: (_) {
                        if (!_showYtmHistory) {
                          setState(() => _showYtmHistory = true);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
          ],
          if (!showingYtm) ...[
            // Period Filter Tabs
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildPeriodChip(ref, 'Today', HistoryPeriod.today, selectedPeriod),
                    const SizedBox(width: 8),
                    _buildPeriodChip(ref, 'This Week', HistoryPeriod.thisWeek, selectedPeriod),
                    const SizedBox(width: 8),
                    _buildPeriodChip(ref, 'This Month', HistoryPeriod.thisMonth, selectedPeriod),
                    const SizedBox(width: 8),
                    _buildPeriodChip(ref, 'All Time', HistoryPeriod.allTime, selectedPeriod),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),

            // Local History List
            Expanded(
              child: historyEntriesAsync.when(
                loading: () => const SongListSkeleton(itemCount: 8),
                error: (e, _) => ErrorStateView(
                  title: 'History Error',
                  message: e.toString(),
                  onRetry: () => ref.invalidate(filteredHistoryProvider),
                ),
                data: (entries) {
                  if (entries.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24.0),
                        child: EmptyStateView.history(
                          onAction: () => context.go('/library'),
                        ),
                      ),
                    );
                  }

                  final songs = entries.map((e) => e.song).toList();

                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final timeFormatted = _formatPlayedAt(entry.playedAt);

                      return Dismissible(
                        key: ValueKey('history_${entry.id}'),
                        direction: DismissDirection.endToStart,
                        background: Container(
                          color: theme.colorScheme.error,
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.only(right: 20),
                          child: Icon(Icons.delete_rounded, color: theme.colorScheme.onError),
                        ),
                        onDismissed: (_) async {
                          await ref.read(historyRepositoryProvider).deleteHistoryEntry(entry.id);
                          if (!context.mounted) return;
                          ref.invalidate(filteredHistoryProvider);
                        },
                        child: SongListTile(
                          song: entry.song,
                          showFavoriteButton: true,
                          trailing: Text(
                            timeFormatted,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          onTap: () {
                            final player = ref.read(audioPlayerServiceProvider);
                            player.playQueue(songs, startIndex: index);
                            context.push(AppRoutes.player);
                          },
                          onFavoriteToggle: () async {
                            await ref.read(favoritesRepositoryProvider).toggleFavorite(entry.song.id);
                            if (!context.mounted) return;
                            ref.invalidate(favoriteSongsProvider);
                            ref.invalidate(filteredHistoryProvider);
                          },
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ] else
            Expanded(child: _buildYtmHistoryBody(context, theme)),
        ],
      ),
    );
  }

  Widget _buildYtmHistoryBody(BuildContext context, ThemeData theme) {
    final ytmHistoryAsync = ref.watch(ytmHistoryProvider);
    return ytmHistoryAsync.when(
      loading: () => const SongListSkeleton(itemCount: 8),
      error: (e, _) => ErrorStateView(
        title: 'YouTube Music History Error',
        message: e.toString(),
        onRetry: () => ref.invalidate(ytmHistoryProvider),
      ),
      data: (sections) {
        final nonEmptySections = sections
            .where((section) => section.tracks.isNotEmpty)
            .toList(growable: false);
        if (nonEmptySections.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.history_rounded,
                    size: 48,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No YouTube Music history yet',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                    onPressed: () => ref.invalidate(ytmHistoryProvider),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ),
          );
        }

        final items = <_YtmHistoryListItem>[];
        for (final section in nonEmptySections) {
          items.add(_YtmHistoryListItem.header(section.title));
          for (var i = 0; i < section.tracks.length; i++) {
            items.add(
              _YtmHistoryListItem.track(
                section: section,
                trackIndex: i,
              ),
            );
          }
        }

        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(ytmHistoryProvider);
            await ref.read(ytmHistoryProvider.future);
          },
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              if (item.headerTitle != null) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                  child: Text(
                    item.headerTitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                );
              }
              final section = item.section!;
              final trackIndex = item.trackIndex!;
              final song = section.tracks[trackIndex];
              return SongListTile(
                song: song,
                showFavoriteButton: false,
                onTap: () {
                  final player = ref.read(audioPlayerServiceProvider);
                  player.playQueue(section.tracks, startIndex: trackIndex);
                  context.push(AppRoutes.player);
                },
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildPeriodChip(
    WidgetRef ref,
    String label,
    HistoryPeriod period,
    HistoryPeriod current,
  ) {
    final isSelected = current == period;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      onSelected: (_) {
        ref.read(historyPeriodProvider.notifier).setPeriod(period);
      },
    );
  }

  String _formatPlayedAt(DateTime dt) {
    final now = DateTime.now();
    final difference = now.difference(dt);

    if (difference.inMinutes < 1) {
      return 'Just now';
    } else if (difference.inHours < 1) {
      return '${difference.inMinutes}m ago';
    } else if (now.year == dt.year && now.month == dt.month && now.day == dt.day) {
      final hour = dt.hour.toString().padLeft(2, '0');
      final min = dt.minute.toString().padLeft(2, '0');
      return '$hour:$min';
    } else if (difference.inDays == 1) {
      return 'Yesterday';
    } else {
      return '${dt.day}/${dt.month}';
    }
  }

  Future<void> _confirmClearHistory(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Listening History'),
        content: const Text('Are you sure you want to clear your entire listening history?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(historyRepositoryProvider).clearAllHistory();
      if (!context.mounted) return;
      ref.invalidate(filteredHistoryProvider);
      ref.invalidate(recentlyPlayedProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Listening history cleared')),
      );
    }
  }
}

class _YtmHistoryListItem {
  const _YtmHistoryListItem.header(this.headerTitle)
      : section = null,
        trackIndex = null;

  const _YtmHistoryListItem.track({
    required YtmHistorySection this.section,
    required int this.trackIndex,
  }) : headerTitle = null;

  final String? headerTitle;
  final YtmHistorySection? section;
  final int? trackIndex;
}
