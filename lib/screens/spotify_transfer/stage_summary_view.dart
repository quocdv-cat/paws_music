import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/glass_container.dart';
import 'spotify_transfer_formatters.dart';
import 'widgets/spotify_stat_grid.dart';

/// Stage 4: Transfer summary with playlist cover, elapsed time, 2x2 breakdown
/// grid, Open Playlist / Transfer Another CTAs, and copyable Not Added list.
class StageSummaryView extends ConsumerWidget {
  const StageSummaryView({super.key});

  Future<void> _copyNotAddedList(
    BuildContext context,
    List<SpotifyTransferTrackItem> notAddedItems,
    AppStrings strings,
  ) async {
    final formatted = formatNotAddedTracksForClipboard(notAddedItems);
    if (formatted.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: formatted));
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(strings.spotifyCopiedList),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(spotifyTransferProvider);
    final summary = state.summary;

    if (summary == null) {
      return const SizedBox.shrink();
    }

    final totalCount = summary.addedCount +
        summary.duplicatesCount +
        summary.skippedInReviewCount +
        summary.notFoundCount;
    final songsLabel = strings.spotifyTotalSongsTemplate
        .replaceFirst('{count}', '$totalCount');
    final completedInLabel = strings.spotifyCompletedInTemplate
        .replaceFirst('{seconds}', '${summary.elapsedSeconds}');
    final playlistId = summary.createdPlaylistId;
    final canOpenLocal =
        summary.destination == SpotifyTransferDestination.pawsLocal &&
            playlistId.isNotEmpty;
    final canOpenYtm =
        summary.destination == SpotifyTransferDestination.ytmPrivate &&
            playlistId.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
      children: [
        Center(
          child: ArtworkImage(
            artworkPath: summary.coverUrl,
            size: 112,
            borderRadius: BorderRadius.circular(24),
            iconSize: 44,
          ),
        ),
        const SizedBox(height: 16),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.brandSeed.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              strings.spotifyTransferComplete,
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppTheme.brandSeed,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          summary.playlistName,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.headlineSmall?.copyWith(
            color: semantic.textPrimary,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '$songsLabel · $completedInLabel',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: semantic.textSecondary,
          ),
        ),
        if (summary.destination == SpotifyTransferDestination.ytmPrivate) ...[
          const SizedBox(height: 8),
          Text(
            strings.spotifyYtmPlaylistCreatedNote,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: semantic.textMuted,
            ),
          ),
        ],
        const SizedBox(height: 20),
        SpotifyStatGrid(
          items: [
            SpotifyStatTileData(
              tileKey: const ValueKey('spotify_summary_stat_added'),
              label: strings.spotifySummaryAdded,
              value: summary.addedCount,
              accentColor: colorScheme.primary,
              icon: Icons.check_circle_outline_rounded,
            ),
            SpotifyStatTileData(
              tileKey: const ValueKey('spotify_summary_stat_duplicates'),
              label: strings.spotifyStatDuplicates,
              value: summary.duplicatesCount,
              accentColor: colorScheme.secondary,
              icon: Icons.filter_none_rounded,
            ),
            SpotifyStatTileData(
              tileKey: const ValueKey('spotify_summary_stat_skipped'),
              label: strings.spotifySummarySkippedReview,
              value: summary.skippedInReviewCount,
              accentColor: const Color(0xFFF59E0B),
              icon: Icons.skip_next_rounded,
            ),
            SpotifyStatTileData(
              tileKey: const ValueKey('spotify_summary_stat_not_found'),
              label: strings.spotifySummaryNotOnYtm,
              value: summary.notFoundCount,
              accentColor: colorScheme.error,
              icon: Icons.music_off_rounded,
            ),
          ],
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('spotify_summary_open_button'),
            onPressed: () {
              HapticFeedback.mediumImpact();
              if (canOpenLocal) {
                context.push(
                  '${AppRoutes.playlistDetail}?playlistId=$playlistId',
                );
              } else if (canOpenYtm) {
                context.push(
                  AppRoutes.ytmPlaylist,
                  extra: YtmPlaylistInfo(
                    id: playlistId,
                    browseId: playlistId.startsWith('VL')
                        ? playlistId
                        : 'VL$playlistId',
                    title: summary.playlistName,
                    subtitle: strings.spotifyDestinationYtm,
                    thumbnailUrl: summary.coverUrl,
                    isEditable: true,
                  ),
                );
              } else {
                context.go(AppRoutes.library);
              }
            },
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            icon: const Icon(Icons.queue_music_rounded),
            label: Text(
              strings.spotifyOpenPlaylist,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15.5,
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const ValueKey('spotify_summary_again_button'),
            onPressed: () {
              HapticFeedback.selectionClick();
              ref.read(spotifyTransferProvider.notifier).reset();
            },
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(
              strings.spotifyTransferAnother,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
              ),
            ),
          ),
        ),
        if (summary.notAddedItems.isNotEmpty) ...[
          const SizedBox(height: 22),
          GlassContainer(
            borderRadius: BorderRadius.circular(20),
            freezeDuringMotion: true,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Text(
                      '${strings.spotifyNotAddedHeader} (${summary.notAddedItems.length})',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: semantic.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextButton.icon(
                      key: const ValueKey('spotify_summary_copy_not_added'),
                      onPressed: () => _copyNotAddedList(
                        context,
                        summary.notAddedItems,
                        strings,
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        minimumSize: const Size(0, 36),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(
                        strings.spotifyCopyList,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                for (var i = 0; i < summary.notAddedItems.length; i++) ...[
                  _NotAddedTrackRow(item: summary.notAddedItems[i]),
                  if (i < summary.notAddedItems.length - 1)
                    Divider(height: 12, color: semantic.borderSubtle),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _NotAddedTrackRow extends StatelessWidget {
  const _NotAddedTrackRow({required this.item});

  final SpotifyTransferTrackItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final artists = item.spotifyTrack.artists
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          item.spotifyTrack.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: semantic.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (artists.isNotEmpty)
          Text(
            artists,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: semantic.textSecondary,
            ),
          ),
      ],
    );
  }
}
