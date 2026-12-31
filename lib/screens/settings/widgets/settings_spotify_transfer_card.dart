import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/spotify/spotify_transfer_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../providers/settings_provider.dart';
import '../../../providers/spotify_transfer_provider.dart';

/// Full-width Settings entry card for Public Spotify Playlist Import.
/// Displays live compact transfer/sync progress when active so the user can
/// jump straight back into an ongoing transfer while listening.
class SettingsSpotifyTransferCard extends ConsumerWidget {
  const SettingsSpotifyTransferCard({
    super.key,
    required this.onTap,
  });

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;
    final strings = ref.watch(appStringsProvider);
    final transfer = ref.watch(spotifyTransferProvider);

    final isDark = theme.brightness == Brightness.dark;
    final isRunning = transfer.stage == SpotifyTransferStage.running;
    final isReview = transfer.stage == SpotifyTransferStage.review;
    final isSyncing = transfer.activeSyncPlaylistId != null;
    final isActive = isRunning || isReview || isSyncing;

    final total = transfer.items.isNotEmpty
        ? transfer.items.length
        : (transfer.preview?.totalCount ?? transfer.totalRawTracks);
    final done = transfer.completedCount.clamp(0, total > 0 ? total : 0);
    final needsReviewCount = transfer.items
        .where((e) => e.status == SpotifyMatchStatus.needsReview)
        .length;

    final String subtitle;
    if (isSyncing) {
      subtitle = strings.spotifySyncing;
    } else if (isRunning) {
      final template = transfer.isPaused
          ? strings.spotifySettingsPausedSubTemplate
          : strings.spotifySettingsRunningSubTemplate;
      subtitle = template
          .replaceFirst('{done}', '$done')
          .replaceFirst('{total}', '$total');
    } else if (isReview) {
      subtitle = strings.spotifySettingsReviewSubTemplate
          .replaceFirst('{count}', '$needsReviewCount');
    } else {
      subtitle = strings.spotifyTransferSubtitle;
    }

    final progressValue = isRunning && total > 0
        ? (done / total).clamp(0.0, 1.0)
        : null;

    final badgeBg = isActive
        ? AppTheme.brandSeed.withValues(alpha: 0.22)
        : (isDark
            ? AppTheme.brandSeed.withValues(alpha: 0.16)
            : AppTheme.brandSeed.withValues(alpha: 0.14));

    return Material(
      key: const ValueKey('settings_spotify_transfer_card'),
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: isActive
              ? AppTheme.brandSeed.withValues(alpha: 0.45)
              : semantic.borderSubtle,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.swap_horiz_rounded,
                        size: 22,
                        color: AppTheme.brandSeed,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            strings.spotifyTransferTitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: isActive
                                  ? colorScheme.primary
                                  : theme.colorScheme.onSurfaceVariant,
                              fontWeight:
                                  isActive ? FontWeight.w600 : FontWeight.w400,
                              height: 1.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (isRunning && total > 0) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$done/$total',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                    ],
                    Icon(
                      Icons.chevron_right_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ],
                ),
                if (isRunning || isSyncing) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progressValue,
                      minHeight: 4,
                      backgroundColor:
                          semantic.borderSubtle.withValues(alpha: 0.7),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        transfer.isPaused
                            ? const Color(0xFFF59E0B)
                            : AppTheme.brandSeed,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
