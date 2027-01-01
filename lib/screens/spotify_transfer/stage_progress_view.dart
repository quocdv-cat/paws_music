import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../widgets/glass_container.dart';
import 'spotify_transfer_formatters.dart';
import 'widgets/spotify_filter_chips.dart';
import 'widgets/spotify_preview_card.dart';
import 'widgets/spotify_stat_grid.dart';
import 'widgets/spotify_step_indicator.dart';
import 'widgets/spotify_track_compare_row.dart';

/// Stage 2: Live matching progress, 4-step pipeline indicator, 2x2 stats,
/// filter chips, lazy 500-item track comparison list, and Review/Create CTA.
class StageProgressView extends ConsumerWidget {
  const StageProgressView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(spotifyTransferProvider);
    final notifier = ref.read(spotifyTransferProvider.notifier);

    final items = state.items;
    final total = items.isNotEmpty
        ? items.length
        : (state.preview?.totalCount ?? state.totalRawTracks);
    final done = state.completedCount.clamp(0, total > 0 ? total : 0);

    var matchedCount = 0;
    var needsReviewCount = 0;
    var notFoundCount = 0;
    var pendingCount = 0;
    for (final item in items) {
      switch (item.status) {
        case SpotifyMatchStatus.matched:
          matchedCount++;
        case SpotifyMatchStatus.needsReview:
          needsReviewCount++;
        case SpotifyMatchStatus.notFound:
          notFoundCount++;
        case SpotifyMatchStatus.pending:
        case SpotifyMatchStatus.searching:
          pendingCount++;
      }
    }

    final filteredItems = state.filteredItems;
    final isReadingSpotify =
        state.currentStep == SpotifyTransferStep.readSpotify;
    final isSearchComplete = state.isSearchFinished;

    final progressValue =
        isReadingSpotify || total <= 0 ? null : (done / total).clamp(0.0, 1.0);

    final statusLabel = state.isCancelling
        ? strings.spotifyCancellingStatus
        : state.isPaused
            ? strings.spotifyPausedStatus
            : _stepStatusLabel(state.currentStep, strings);

    final progressCountLabel = strings.spotifyProgressCountTemplate
        .replaceFirst('{done}', '$done')
        .replaceFirst('{total}', '$total');

    final remainingSec = state.estimatedRemainingSeconds;
    final showEta = !isReadingSpotify &&
        !isSearchComplete &&
        !state.isPaused &&
        remainingSec > 0;

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    GlassContainer(
                      key: const ValueKey('spotify_progress_card'),
                      borderRadius: BorderRadius.circular(20),
                      freezeDuringMotion: true,
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  '$progressCountLabel · $statusLabel',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: semantic.textPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (showEta) ...[
                                const SizedBox(width: 8),
                                Text(
                                  strings.spotifyRemainingSecondsTemplate
                                      .replaceFirst('{seconds}', '$remainingSec'),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: semantic.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: progressValue,
                              minHeight: 7,
                              backgroundColor:
                                  semantic.borderSubtle.withValues(alpha: 0.7),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                state.isPaused
                                    ? const Color(0xFFF59E0B)
                                    : colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (state.usedEmbedFallback) ...[
                      const SizedBox(height: 10),
                      SpotifyFallbackNoticeBanner(
                        message: strings.spotifyEmbedFallbackNotice,
                      ),
                    ],
                    if (state.rateLimitedNotice) ...[
                      const SizedBox(height: 10),
                      _RateLimitNoticeBanner(
                        message: strings.spotifyTransferRateLimitNotice,
                      ),
                    ],
                    if (state.createErrorCode != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer
                              .withValues(alpha: 0.32),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: colorScheme.error.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          formatSpotifyErrorMessage(
                            state.createErrorCode,
                            strings,
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.error,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    SpotifyStepIndicator(
                      currentStep: state.currentStep,
                      spotifyReadElapsedMs: state.spotifyReadElapsedMs > 0
                          ? state.spotifyReadElapsedMs
                          : null,
                      isPaused: state.isPaused,
                      strings: strings,
                    ),
                    const SizedBox(height: 12),
                    SpotifyStatGrid(
                      items: [
                        SpotifyStatTileData(
                          label: strings.spotifyStatMatched,
                          value: matchedCount,
                          accentColor: colorScheme.primary,
                          onTap: () => notifier
                              .setFilter(SpotifyTransferFilter.matched),
                        ),
                        SpotifyStatTileData(
                          label: strings.spotifyStatNeedsReview,
                          value: needsReviewCount,
                          accentColor: const Color(0xFFF59E0B),
                          onTap: () => notifier.setFilter(
                            SpotifyTransferFilter.needsReview,
                          ),
                        ),
                        SpotifyStatTileData(
                          label: pendingCount > 0
                              ? strings.spotifyStatPending
                              : strings.spotifyStatNotFound,
                          value: pendingCount > 0 ? pendingCount : notFoundCount,
                          accentColor: pendingCount > 0
                              ? semantic.textMuted
                              : colorScheme.error,
                          onTap: pendingCount == 0
                              ? () => notifier.setFilter(
                                    SpotifyTransferFilter.notFound,
                                  )
                              : null,
                        ),
                        SpotifyStatTileData(
                          label: strings.spotifyStatDuplicates,
                          value: state.duplicatesRemoved,
                          accentColor: colorScheme.secondary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    SpotifyFilterChips(
                      activeFilter: state.activeFilter,
                      allCount: items.length,
                      matchedCount: matchedCount,
                      needsReviewCount: needsReviewCount,
                      notFoundCount: notFoundCount,
                      strings: strings,
                      onSelected: notifier.setFilter,
                    ),
                  ]),
                ),
              ),
              if (filteredItems.isEmpty && items.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 28,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Center(
                      child: Text(
                        strings.spotifyNoTracksInFilter,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: semantic.textSecondary,
                        ),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  sliver: SliverList.builder(
                    itemCount: filteredItems.length,
                    itemBuilder: (context, idx) {
                      final item = filteredItems[idx];
                      final canOpenReview = isSearchComplete &&
                          (item.status == SpotifyMatchStatus.needsReview ||
                              item.status == SpotifyMatchStatus.matched);
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: idx == filteredItems.length - 1 ? 0 : 8,
                        ),
                        child: SpotifyTrackCompareRow(
                          key: ValueKey('spotify_compare_row_${item.index}'),
                          displayNumber: item.index + 1,
                          item: item,
                          strings: strings,
                          onTap: canOpenReview
                              ? () {
                                  HapticFeedback.selectionClick();
                                  notifier.openReview(trackIndex: item.index);
                                }
                              : null,
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        if (isSearchComplete)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: SizedBox(
                width: double.infinity,
                child: needsReviewCount > 0
                    ? FilledButton.icon(
                        key: const ValueKey('spotify_transfer_review_button'),
                        onPressed: state.isCreatingPlaylist
                            ? null
                            : () {
                                HapticFeedback.mediumImpact();
                                notifier.openReview();
                              },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        icon: const Icon(Icons.fact_check_outlined),
                        label: Text(
                          strings.spotifyReviewTracksButtonTemplate
                              .replaceFirst('{count}', '$needsReviewCount'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      )
                    : FilledButton.icon(
                        key: const ValueKey('spotify_transfer_create_button'),
                        onPressed: state.isCreatingPlaylist
                            ? null
                            : () {
                                HapticFeedback.mediumImpact();
                                unawaited(notifier.createPlaylist());
                              },
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        icon: state.isCreatingPlaylist
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.playlist_add_check_rounded),
                        label: Text(
                          state.isCreatingPlaylist
                              ? strings.spotifyCreatingPlaylist
                              : strings.spotifyStepCreate,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                      ),
              ),
            ),
          ),
      ],
    );
  }

  static String _stepStatusLabel(
    SpotifyTransferStep step,
    AppStrings strings,
  ) {
    return switch (step) {
      SpotifyTransferStep.readSpotify => strings.spotifyStepRead,
      SpotifyTransferStep.searchYtm => strings.spotifyStepSearch,
      SpotifyTransferStep.reviewSuspicious => strings.spotifyStepReview,
      SpotifyTransferStep.createPlaylist => strings.spotifyStepCreate,
    };
  }
}

class _RateLimitNoticeBanner extends StatelessWidget {
  const _RateLimitNoticeBanner({
    required this.message,
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tint = isDark ? const Color(0xFFFFB74D) : const Color(0xFFB45309);

    return Container(
      key: const ValueKey('spotify_transfer_rate_limit_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: tint.withValues(alpha: isDark ? 0.34 : 0.30),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.hourglass_top_rounded,
              size: 18,
              color: tint,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tint,
                fontWeight: FontWeight.w600,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
