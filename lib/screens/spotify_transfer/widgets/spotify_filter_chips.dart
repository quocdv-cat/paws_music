import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/spotify/spotify_transfer_models.dart';
import '../../../core/theme/app_theme.dart';

/// Horizontally scrolling filter chips for Stage 2 track comparison list.
class SpotifyFilterChips extends StatelessWidget {
  const SpotifyFilterChips({
    super.key,
    required this.activeFilter,
    required this.allCount,
    required this.matchedCount,
    required this.needsReviewCount,
    required this.notFoundCount,
    required this.strings,
    required this.onSelected,
  });

  final SpotifyTransferFilter activeFilter;
  final int allCount;
  final int matchedCount;
  final int needsReviewCount;
  final int notFoundCount;
  final AppStrings strings;
  final ValueChanged<SpotifyTransferFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;

    final entries = <({
      SpotifyTransferFilter filter,
      String label,
      int count,
      Key key,
    })>[
      (
        filter: SpotifyTransferFilter.all,
        label: strings.spotifyFilterAll,
        count: allCount,
        key: const ValueKey('spotify_filter_all'),
      ),
      (
        filter: SpotifyTransferFilter.matched,
        label: strings.spotifyStatMatched,
        count: matchedCount,
        key: const ValueKey('spotify_filter_matched'),
      ),
      (
        filter: SpotifyTransferFilter.needsReview,
        label: strings.spotifyStatNeedsReview,
        count: needsReviewCount,
        key: const ValueKey('spotify_filter_needs_review'),
      ),
      (
        filter: SpotifyTransferFilter.notFound,
        label: strings.spotifyStatNotFound,
        count: notFoundCount,
        key: const ValueKey('spotify_filter_not_found'),
      ),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            ChoiceChip(
              key: entries[i].key,
              selected: activeFilter == entries[i].filter,
              onSelected: (_) => onSelected(entries[i].filter),
              showCheckmark: false,
              materialTapTargetSize: MaterialTapTargetSize.padded,
              label: Text(
                '${entries[i].label} (${entries[i].count})',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: activeFilter == entries[i].filter
                      ? FontWeight.w700
                      : FontWeight.w600,
                  color: activeFilter == entries[i].filter
                      ? colorScheme.onPrimary
                      : semantic.textPrimary,
                ),
              ),
              selectedColor: colorScheme.primary,
              backgroundColor: semantic.surfaceElevated,
              side: BorderSide(
                color: activeFilter == entries[i].filter
                    ? colorScheme.primary
                    : semantic.borderSubtle,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            if (i < entries.length - 1) const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }
}
