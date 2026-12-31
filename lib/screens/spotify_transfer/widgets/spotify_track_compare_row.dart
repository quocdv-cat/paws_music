import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/spotify/spotify_transfer_models.dart';
import '../../../core/theme/app_theme.dart';

/// Compact Stage 2 comparison row built inside a lazy [SliverList.builder]
/// (designed to scale smoothly to 500+ tracks without per-row BackdropFilter).
class SpotifyTrackCompareRow extends StatelessWidget {
  const SpotifyTrackCompareRow({
    super.key,
    required this.displayNumber,
    required this.item,
    required this.strings,
    this.onTap,
  });

  final int displayNumber;
  final SpotifyTransferTrackItem item;
  final AppStrings strings;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;

    final spotifyArtists = item.spotifyTrack.artists
        .map((a) => a.trim())
        .where((a) => a.isNotEmpty)
        .join(', ');

    final selectedCandidate = _selectedCandidate(item);
    final statusColor = _statusColor(item.status, colorScheme, semantic);
    final matchLine = _buildMatchSummary(selectedCandidate, item, strings);

    return Material(
      color: semantic.surfaceElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: item.status == SpotifyMatchStatus.needsReview
              ? statusColor.withValues(alpha: 0.42)
              : semantic.borderSubtle,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '$displayNumber',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: semantic.textMuted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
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
                        height: 1.2,
                      ),
                    ),
                    if (spotifyArtists.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        spotifyArtists,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.textSecondary,
                          height: 1.2,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.subdirectory_arrow_right_rounded,
                          size: 14,
                          color: statusColor,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            matchLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: item.status == SpotifyMatchStatus.matched
                                  ? semantic.textSecondary
                                  : statusColor,
                              fontWeight:
                                  item.status == SpotifyMatchStatus.needsReview
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (item.status == SpotifyMatchStatus.searching)
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colorScheme.primary,
                  ),
                )
              else
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: statusColor,
                  ),
                ),
              if (onTap != null &&
                  item.status == SpotifyMatchStatus.needsReview) ...[
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: semantic.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static SpotifyMatchCandidate? _selectedCandidate(
    SpotifyTransferTrackItem item,
  ) {
    final idx = item.selectedCandidateIndex;
    if (idx != null && idx >= 0 && idx < item.candidates.length) {
      return item.candidates[idx];
    }
    if (item.candidates.isNotEmpty) return item.candidates.first;
    return null;
  }

  static Color _statusColor(
    SpotifyMatchStatus status,
    ColorScheme colorScheme,
    AppSemanticColors semantic,
  ) {
    return switch (status) {
      SpotifyMatchStatus.matched => colorScheme.primary,
      SpotifyMatchStatus.needsReview => const Color(0xFFF59E0B),
      SpotifyMatchStatus.notFound => colorScheme.error,
      SpotifyMatchStatus.searching => colorScheme.secondary,
      SpotifyMatchStatus.pending => semantic.textMuted,
    };
  }

  static String _buildMatchSummary(
    SpotifyMatchCandidate? candidate,
    SpotifyTransferTrackItem item,
    AppStrings strings,
  ) {
    if (item.skipped) return strings.spotifySummarySkippedReview;
    return switch (item.status) {
      SpotifyMatchStatus.pending => strings.spotifyStatPending,
      SpotifyMatchStatus.searching => strings.spotifyStatusSearching,
      SpotifyMatchStatus.notFound => strings.spotifyStatNotFound,
      SpotifyMatchStatus.matched || SpotifyMatchStatus.needsReview => () {
          if (candidate == null) return strings.spotifyStatNeedsReview;
          final cArtists = candidate.artists
              .map((a) => a.trim())
              .where((a) => a.isNotEmpty)
              .join(', ');
          if (cArtists.isEmpty) return candidate.title;
          return '${candidate.title} · $cArtists';
        }(),
    };
  }
}
