import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/artwork_image.dart';
import '../../../widgets/glass_container.dart';

/// Stage 1 preview card displaying metadata for a resolved public Spotify playlist.
class SpotifyPreviewCard extends StatelessWidget {
  const SpotifyPreviewCard({
    super.key,
    required this.playlistName,
    required this.owner,
    required this.trackCount,
    required this.strings,
    this.coverUrl,
    this.usedEmbedFallback = false,
  });

  final String playlistName;
  final String owner;
  final int trackCount;
  final AppStrings strings;
  final String? coverUrl;
  final bool usedEmbedFallback;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final ownerLabel = owner.trim().isNotEmpty ? owner.trim() : 'Spotify';
    final metaLine = strings.spotifyPlaylistMetaTemplate
        .replaceFirst('{owner}', ownerLabel)
        .replaceFirst('{count}', '$trackCount');

    return GlassContainer(
      key: const ValueKey('spotify_preview_card'),
      borderRadius: BorderRadius.circular(22),
      freezeDuringMotion: true,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ArtworkImage(
                artworkPath: coverUrl,
                size: 68,
                borderRadius: BorderRadius.circular(14),
                iconSize: 30,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      playlistName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: semantic.textPrimary,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      metaLine,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: semantic.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (usedEmbedFallback) ...[
            const SizedBox(height: 12),
            SpotifyFallbackNoticeBanner(
              message: strings.spotifyEmbedFallbackNotice,
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact warning banner displayed when the degraded 100-track embed fallback
/// was used instead of full Pathfinder pagination.
class SpotifyFallbackNoticeBanner extends StatelessWidget {
  const SpotifyFallbackNoticeBanner({
    super.key,
    required this.message,
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final tint = isDark ? const Color(0xFFFFB74D) : const Color(0xFFB45309);

    return Container(
      key: const ValueKey('spotify_embed_fallback_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: isDark ? 0.14 : 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: tint.withValues(alpha: isDark ? 0.30 : 0.28),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline_rounded,
              size: 16,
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
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
