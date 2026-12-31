import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/artwork_image.dart';
import '../../../widgets/glass_container.dart';

/// Stage 3 candidate row with radio selection, artwork-tap audio preview,
/// current-pick highlight, and SONG / VIDEO metadata pills.
class SpotifyCandidateTile extends StatelessWidget {
  const SpotifyCandidateTile({
    super.key,
    required this.title,
    required this.artists,
    required this.album,
    required this.durationLabel,
    required this.isMusicVideo,
    required this.isSelected,
    required this.isCurrentPick,
    required this.isPreviewPlaying,
    required this.strings,
    required this.onSelect,
    required this.onTogglePreview,
    this.artworkUrl,
  });

  final String title;
  final List<String> artists;
  final String? album;
  final String durationLabel;
  final bool isMusicVideo;
  final bool isSelected;
  final bool isCurrentPick;
  final bool isPreviewPlaying;
  final AppStrings strings;
  final VoidCallback onSelect;
  final VoidCallback onTogglePreview;
  final String? artworkUrl;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;

    final artistText = artists.where((a) => a.trim().isNotEmpty).join(', ');
    final albumText = album?.trim() ?? '';
    final subtitle = albumText.isNotEmpty && artistText.isNotEmpty
        ? '$artistText • $albumText'
        : (artistText.isNotEmpty ? artistText : albumText);

    final badgeColor = isMusicVideo
        ? colorScheme.tertiary
        : colorScheme.primary;

    return GlassContainer(
      borderRadius: BorderRadius.circular(18),
      freezeDuringMotion: true,
      tintColor: isSelected
          ? Color.alphaBlend(
              colorScheme.primary.withValues(alpha: 0.12),
              semantic.surfaceElevated,
            )
          : null,
      padding: EdgeInsets.zero,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: isSelected
              ? Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.72),
                  width: 1.4,
                )
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onSelect,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _SelectionRadioDot(isSelected: isSelected),
                  const SizedBox(width: 10),
                  Tooltip(
                    message: strings.spotifyPreviewTooltip,
                    child: Semantics(
                      button: true,
                      label: strings.spotifyPreviewTooltip,
                      child: InkWell(
                        onTap: onTogglePreview,
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 52,
                          height: 52,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              ArtworkImage(
                                artworkPath: artworkUrl,
                                size: 52,
                                borderRadius: BorderRadius.circular(12),
                                iconSize: 22,
                              ),
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    color: Colors.black.withValues(
                                      alpha: isPreviewPlaying ? 0.48 : 0.28,
                                    ),
                                  ),
                                ),
                              ),
                              Icon(
                                isPreviewPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                size: 24,
                                color: Colors.white,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isCurrentPick) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.primary.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              strings.spotifyCurrentPick,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 10,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                        ],
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: semantic.textPrimary,
                            fontWeight: FontWeight.w700,
                            height: 1.2,
                          ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: semantic.textSecondary,
                              height: 1.25,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: badgeColor.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Text(
                                isMusicVideo
                                    ? strings.spotifyBadgeVideo
                                    : strings.spotifyBadgeSong,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: badgeColor,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 10,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ),
                            if (durationLabel.isNotEmpty)
                              Text(
                                durationLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: semantic.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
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

class _SelectionRadioDot extends StatelessWidget {
  const _SelectionRadioDot({required this.isSelected});

  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final semantic = AppSemanticColors.of(context);

    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? colorScheme.primary : semantic.textMuted,
          width: isSelected ? 2 : 1.5,
        ),
      ),
      alignment: Alignment.center,
      child: isSelected
          ? Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colorScheme.primary,
              ),
            )
          : null,
    );
  }
}
