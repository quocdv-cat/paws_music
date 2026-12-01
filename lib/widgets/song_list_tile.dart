import 'package:flutter/material.dart';

import '../core/utils/app_utils.dart';
import '../models/song.dart';
import 'animated_favorite_button.dart';
import 'artwork_image.dart';

class SongListTile extends StatelessWidget {
  const SongListTile({
    super.key,
    required this.song,
    required this.onTap,
    this.onFavoriteToggle,
    this.trailing,
    this.showFavoriteButton = false,
    this.showDuration = true,
    this.dense = false,
  });

  final Song song;
  final VoidCallback onTap;
  final VoidCallback? onFavoriteToggle;
  final Widget? trailing;
  final bool showFavoriteButton;
  final bool showDuration;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final artworkSize = dense ? 48.0 : 56.0;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Hero(
        tag: 'artwork-${song.id}',
        child: ArtworkImage(
          artworkPath: song.artworkPath,
          size: artworkSize,
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.titleSmall,
      ),
      subtitle: Text(
        showDuration
            ? '${song.artist} • ${AppUtils.formatDuration(song.duration)}'
            : song.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: _buildTrailing(theme),
      onTap: onTap,
    );
  }

  Widget? _buildTrailing(ThemeData theme) {
    if (trailing != null) return trailing;

    if (showFavoriteButton) {
      return AnimatedFavoriteButton(
        isFavorite: song.isFavorite,
        onToggle: onFavoriteToggle ?? () {},
        activeColor: theme.colorScheme.error,
        size: 24,
      );
    }

    return null;
  }
}
