import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass_container.dart';

/// Data model for a single tile in [SpotifyStatGrid].
@immutable
class SpotifyStatTileData {
  const SpotifyStatTileData({
    required this.label,
    required this.value,
    required this.accentColor,
    this.icon,
    this.tileKey,
    this.onTap,
  });

  final String label;
  final int value;
  final Color accentColor;
  final IconData? icon;
  final Key? tileKey;
  final VoidCallback? onTap;
}

/// Responsive 2x2 summary / progress statistics grid that safely accommodates
/// 360dp viewports and 1.3x+ text scale without RenderFlex overflow.
class SpotifyStatGrid extends StatelessWidget {
  const SpotifyStatGrid({
    super.key,
    required this.items,
    this.freezeGlass = true,
  });

  final List<SpotifyStatTileData> items;
  final bool freezeGlass;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final rows = <Widget>[];
    for (var i = 0; i < items.length; i += 2) {
      final left = items[i];
      final right = i + 1 < items.length ? items[i + 1] : null;
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _SpotifyStatCard(
                  item: left,
                  freezeGlass: freezeGlass,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: right != null
                    ? _SpotifyStatCard(
                        item: right,
                        freezeGlass: freezeGlass,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
      if (i + 2 < items.length) {
        rows.add(const SizedBox(height: 10));
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: rows,
    );
  }
}

class _SpotifyStatCard extends StatelessWidget {
  const _SpotifyStatCard({
    required this.item,
    required this.freezeGlass,
  });

  final SpotifyStatTileData item;
  final bool freezeGlass;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    final content = GlassContainer(
      key: item.tileKey,
      borderRadius: BorderRadius.circular(18),
      freezeDuringMotion: freezeGlass,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: item.accentColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${item.value}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: semantic.textPrimary,
                    height: 1.1,
                  ),
                ),
              ),
              if (item.icon != null)
                Icon(
                  item.icon,
                  size: 16,
                  color: item.accentColor.withValues(alpha: 0.85),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: semantic.textSecondary,
              fontWeight: FontWeight.w500,
              height: 1.25,
            ),
          ),
        ],
      ),
    );

    if (item.onTap == null) return content;

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: item.onTap,
        child: content,
      ),
    );
  }
}
