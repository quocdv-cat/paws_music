import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../core/l10n/app_strings.dart';
import '../core/theme/app_theme.dart';
import '../core/utils/user_friendly_error.dart';
import '../models/song.dart';
import '../providers/settings_provider.dart';
import 'artwork_image.dart';
import 'glass_container.dart';

@immutable
class _GlassModalPalette {
  const _GlassModalPalette({
    required this.tintColor,
    required this.barrierColor,
    required this.shadowColor,
    required this.tileFill,
    required this.tileBorder,
    required this.dividerColor,
    required this.handleColor,
  });

  final Color tintColor, barrierColor, shadowColor, tileFill, tileBorder, dividerColor, handleColor;

  factory _GlassModalPalette.resolve(BuildContext context, {Color? accentColor}) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final accent = accentColor ?? theme.colorScheme.primary;
    if (theme.brightness != Brightness.dark) {
      return _GlassModalPalette(
        tintColor: Color.alphaBlend(theme.colorScheme.surface.withValues(alpha: 0.78), Colors.white),
        barrierColor: Colors.black.withValues(alpha: 0.34),
        shadowColor: Colors.black.withValues(alpha: 0.16),
        tileFill: Colors.black.withValues(alpha: 0.045),
        tileBorder: Colors.black.withValues(alpha: 0.08),
        dividerColor: semantic.textPrimary.withValues(alpha: 0.14),
        handleColor: semantic.textMuted.withValues(alpha: 0.42),
      );
    }
    return _GlassModalPalette(
      tintColor: Color.alphaBlend(
        accent.withValues(alpha: semantic.isOled ? 0.08 : 0.10),
        semantic.isOled ? AppTheme.oledSurfaceElevated : const Color(0xFF14161E),
      ),
      barrierColor: Colors.black.withValues(alpha: semantic.isOled ? 0.68 : 0.52),
      shadowColor: Colors.black.withValues(alpha: semantic.isOled ? 0.56 : 0.40),
      tileFill: Colors.white.withValues(alpha: semantic.isOled ? 0.06 : 0.07),
      tileBorder: Colors.white.withValues(alpha: 0.12),
      dividerColor: semantic.textPrimary.withValues(alpha: 0.12),
      handleColor: Colors.white.withValues(alpha: 0.28),
    );
  }
}

bool _resolveReduceMotion(BuildContext context) {
  try {
    final container = ProviderScope.containerOf(context, listen: false);
    final appearance = container.read(appearanceSettingsProvider).asData?.value;
    return AppMotion.shouldReduceMotion(context, appearance);
  } catch (_) {
    return MediaQuery.disableAnimationsOf(context);
  }
}

/// Formats total playlist duration cleanly for EN and VI metadata cards.
String formatPlaylistTotalDuration(int totalMs, {required AppLanguage language}) {
  if (totalMs <= 0) return '—';
  final totalSec = totalMs ~/ 1000;
  final hours = totalSec ~/ 3600;
  final minutes = (totalSec % 3600) ~/ 60;
  final seconds = totalSec % 60;
  final h = language == AppLanguage.vi ? 'g' : 'h';
  final m = language == AppLanguage.vi ? 'p' : 'm';
  if (hours > 0) return minutes > 0 ? '$hours$h $minutes$m' : '$hours$h';
  if (minutes > 0) return seconds > 0 ? '$minutes$m ${seconds}s' : '$minutes$m';
  return '${seconds}s';
}

/// Centered floating Liquid Glass dialog backed by a single [GlassContainer].
/// Phase 2.2 `#9` compliant: max 1 `BackdropFilter`, no `blurOverride`,
/// Light / Dark / Pure Black OLED parity, `Duration.zero` on `reduceMotion`.
Future<T?> showLiquidGlassDialog<T>({
  required BuildContext context,
  required Key glassKey,
  required WidgetBuilder builder,
  Color? accentColor,
  bool barrierDismissible = true,
  double maxWidth = 420,
  double maxHeightFactor = 0.78,
  bool useRootNavigator = true,
}) {
  final reduceMotion = _resolveReduceMotion(context);
  final palette = _GlassModalPalette.resolve(context, accentColor: accentColor);

  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: palette.barrierColor,
    transitionDuration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      if (reduceMotion) return child;
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved), child: child),
      );
    },
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      final size = MediaQuery.sizeOf(dialogContext);
      final insets = MediaQuery.viewInsetsOf(dialogContext);
      final avail = (size.height - insets.vertical - 48).clamp(180.0, 900.0);
      final maxHeight = (size.height * maxHeightFactor).clamp(180.0, avail);
      return AnimatedPadding(
        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: insets.bottom),
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [BoxShadow(color: palette.shadowColor, blurRadius: 32, offset: const Offset(0, 14))],
                  ),
                  child: GlassContainer(
                    key: glassKey,
                    borderRadius: BorderRadius.circular(28),
                    tintColor: palette.tintColor,
                    child: Material(type: MaterialType.transparency, child: builder(dialogContext)),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Liquid Glass modal bottom sheet backed by a single [GlassContainer] with
/// `28dp` rounded top corners and bounded scrollable height.
Future<T?> showLiquidGlassBottomSheet<T>({
  required BuildContext context,
  required Key glassKey,
  required WidgetBuilder builder,
  Color? accentColor,
  bool useRootNavigator = true,
  bool isDismissible = true,
  bool enableDrag = true,
  double maxHeightFactor = 0.78,
}) {
  final reduceMotion = _resolveReduceMotion(context);
  final palette = _GlassModalPalette.resolve(context, accentColor: accentColor);

  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: palette.barrierColor,
    sheetAnimationStyle: reduceMotion ? AnimationStyle.noAnimation : null,
    builder: (sheetContext) {
      final size = MediaQuery.sizeOf(sheetContext);
      final insets = MediaQuery.viewInsetsOf(sheetContext);
      final maxHeight = (size.height * maxHeightFactor).clamp(220.0, 900.0);
      return Padding(
        padding: EdgeInsets.only(bottom: insets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: GlassContainer(
            key: glassKey,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            tintColor: palette.tintColor,
            child: Material(
              type: MaterialType.transparency,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 10, bottom: 6),
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(color: palette.handleColor, borderRadius: BorderRadius.circular(999)),
                    ),
                    Flexible(child: SingleChildScrollView(child: builder(sheetContext))),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Option entry displayed inside [showPlaylistOptionsGlassDialog].
@immutable
class PlaylistGlassOptionItem {
  const PlaylistGlassOptionItem({
    this.key,
    required this.icon,
    required this.label,
    required this.value,
    this.isDestructive = false,
    this.enabled = true,
  });

  final Key? key;
  final IconData icon;
  final String label, value;
  final bool isDestructive, enabled;
}

/// Displays the Liquid Glass options menu (`...`) for a playlist detail screen.
Future<String?> showPlaylistOptionsGlassDialog({
  required BuildContext context,
  required String title,
  required List<PlaylistGlassOptionItem> items,
  Color? accentColor,
}) {
  return showLiquidGlassDialog<String>(
    context: context,
    glassKey: const ValueKey('playlist_options_glass_dialog'),
    accentColor: accentColor,
    maxWidth: 360,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final semantic = AppSemanticColors.of(dialogContext);
      final palette = _GlassModalPalette.resolve(dialogContext, accentColor: accentColor);
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(color: semantic.textPrimary, fontWeight: FontWeight.w700),
              ),
            ),
            Divider(height: 1, color: palette.dividerColor),
            const SizedBox(height: 4),
            for (final item in items)
              ListTile(
                key: item.key,
                enabled: item.enabled,
                minTileHeight: kMinInteractiveDimension,
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: Icon(
                  item.icon,
                  size: 21,
                  color: item.isDestructive
                      ? theme.colorScheme.error
                      : (item.enabled ? semantic.textPrimary : semantic.textMuted),
                ),
                title: Text(
                  item.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: item.isDestructive
                        ? theme.colorScheme.error
                        : (item.enabled ? semantic.textPrimary : semantic.textMuted),
                    fontWeight: item.isDestructive ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
                onTap: item.enabled
                    ? () {
                        HapticFeedback.selectionClick();
                        Navigator.of(dialogContext).pop(item.value);
                      }
                    : null,
              ),
          ],
        ),
      );
    },
  );
}

/// Centered floating Liquid Glass Playlist Info dialog showing artwork, full
/// title, source badge, description, 2x2 metrics, and quick actions (including
/// Delete Playlist only when [canDelete] is true).
Future<void> showPlaylistInfoGlassDialog({
  required BuildContext context,
  required AppStrings strings,
  required String title,
  required String subtitle,
  required bool isYtm,
  required List<Song> songs,
  required int downloadedCount,
  String? coverArtworkPath,
  bool isLoadingSongs = false,
  bool isEditable = false,
  bool hasSpotifySync = false,
  bool isSyncingSpotify = false,
  bool canDelete = false,
  Color? accentColor,
  VoidCallback? onPlayAll,
  VoidCallback? onShuffle,
  VoidCallback? onDownloadAll,
  VoidCallback? onAddSongs,
  VoidCallback? onRename,
  VoidCallback? onEdit,
  VoidCallback? onSyncSpotify,
  VoidCallback? onRefresh,
  VoidCallback? onDelete,
}) {
  final totalMs = songs.fold<int>(0, (s, t) => s + (t.duration > 0 ? t.duration : 0));
  final artwork = _resolveCoverArtwork(coverArtworkPath, songs);
  final trimmedSub = subtitle.trim();
  final showDesc = trimmedSub.isNotEmpty && trimmedSub != strings.playlistFallback.trim();

  final metrics = <(IconData, String, String)>[
    (Icons.music_note_rounded, strings.playlistTotalTracks, isLoadingSongs ? strings.loading : '${songs.length}'),
    (Icons.schedule_rounded, strings.playlistTotalDuration, isLoadingSongs ? '—' : formatPlaylistTotalDuration(totalMs, language: strings.language)),
    (
      Icons.download_done_rounded,
      strings.playlistDownloadedStatus,
      isLoadingSongs
          ? '—'
          : strings.playlistDownloadedRatio.replaceFirst('{downloaded}', '$downloadedCount').replaceFirst('{total}', '${songs.length}'),
    ),
    (
      isYtm
          ? (isEditable ? Icons.edit_outlined : Icons.lock_outline_rounded)
          : (hasSpotifySync ? Icons.sync_rounded : Icons.smartphone_rounded),
      strings.language == AppLanguage.vi ? 'Trạng thái' : 'Status',
      isYtm
          ? (isEditable ? strings.playlistEditableStatus : strings.playlistReadOnlyStatus)
          : (hasSpotifySync ? strings.spotifyKeepSyncedTitle : strings.onThisDevice),
    ),
  ];

  return showLiquidGlassDialog<void>(
    context: context,
    glassKey: const ValueKey('playlist_info_glass_dialog'),
    accentColor: accentColor,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      final semantic = AppSemanticColors.of(dialogContext);
      final palette = _GlassModalPalette.resolve(dialogContext, accentColor: accentColor);
      final primary = accentColor ?? theme.colorScheme.primary;

      void trigger(VoidCallback action) {
        Navigator.of(dialogContext).pop();
        action();
      }

      final quickActions = <(IconData, String, VoidCallback?, bool)>[
        if (onPlayAll != null) (Icons.play_arrow_rounded, strings.playAll, () => trigger(onPlayAll), true),
        if (onShuffle != null) (Icons.shuffle_rounded, strings.shuffleAll, () => trigger(onShuffle), false),
        if (onDownloadAll != null) (Icons.arrow_circle_down_outlined, strings.playlistDownload, () => trigger(onDownloadAll), false),
        if (onAddSongs != null) (Icons.playlist_add_rounded, strings.playlistAddSongs, () => trigger(onAddSongs), false),
        if (onRename != null) (Icons.drive_file_rename_outline_rounded, strings.rename, () => trigger(onRename), false),
        if (onEdit != null) (Icons.edit_outlined, strings.edit, () => trigger(onEdit), false),
        if (onSyncSpotify != null && hasSpotifySync)
          (Icons.sync_rounded, isSyncingSpotify ? strings.spotifySyncing : strings.spotifySyncNow, isSyncingSpotify ? null : () => trigger(onSyncSpotify), false),
        if (onRefresh != null) (Icons.refresh_rounded, strings.refresh, () => trigger(onRefresh), false),
      ];

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 16, 14, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ArtworkImage(artworkPath: artwork, size: 64, borderRadius: BorderRadius.circular(14), iconSize: 28),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 4, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium?.copyWith(color: semantic.textPrimary, fontWeight: FontWeight.w800, height: 1.2)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _badgeChip(dialogContext, icon: isYtm ? Icons.play_circle_outline_rounded : Icons.queue_music_rounded, label: isYtm ? strings.playlistSourceYtm : strings.playlistSourceLocal, accent: primary, palette: palette, text: semantic.textPrimary),
                          if (hasSpotifySync)
                            _badgeChip(dialogContext, icon: Icons.sync_rounded, label: strings.spotifyKeepSyncedTitle, accent: AppTheme.brandSeed, palette: palette, borderOverride: AppTheme.brandSeed.withValues(alpha: 0.36), text: semantic.textPrimary),
                        ],
                      ),
                    ],
                  ),
                ),
                IconButton(
                  key: const ValueKey('playlist_info_close_button'),
                  tooltip: strings.close,
                  constraints: const BoxConstraints(minWidth: kMinInteractiveDimension, minHeight: kMinInteractiveDimension),
                  icon: Icon(Icons.close_rounded, color: semantic.textSecondary),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                ),
              ],
            ),
            if (showDesc) ...[
              const SizedBox(height: 12),
              Padding(padding: const EdgeInsets.only(right: 4), child: Text(trimmedSub, style: theme.textTheme.bodyMedium?.copyWith(color: semantic.textSecondary, height: 1.35))),
            ],
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var r = 0; r < 2; r++) ...[
                    if (r > 0) const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var c = 0; c < 2; c++) ...[
                          if (c > 0) const SizedBox(width: 8),
                          Expanded(child: _metricTile(dialogContext, icon: metrics[r * 2 + c].$1, label: metrics[r * 2 + c].$2, value: metrics[r * 2 + c].$3, accent: primary, palette: palette, semantic: semantic)),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: palette.dividerColor),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final a in quickActions)
                    _quickActionPill(dialogContext, icon: a.$1, label: a.$2, onTap: a.$3, emphasized: a.$4, palette: palette, semantic: semantic),
                ],
              ),
            ),
            if (canDelete && onDelete != null) ...[
              const SizedBox(height: 10),
              Divider(height: 1, color: palette.dividerColor),
              const SizedBox(height: 4),
              ListTile(
                key: const ValueKey('playlist_info_delete_action'),
                minTileHeight: kMinInteractiveDimension,
                contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                leading: Icon(Icons.delete_outline_rounded, color: theme.colorScheme.error),
                title: Text(strings.playlistDeleteTitle, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.error, fontWeight: FontWeight.w700)),
                onTap: () => trigger(onDelete),
              ),
            ],
          ],
        ),
      );
    },
  );
}

/// Centered Liquid Glass confirmation dialog before permanently deleting a
/// YouTube Music or Local Pawse playlist. Locks against double-tap while
/// [onConfirmDelete] awaits and formats errors with [UserFriendlyError.format].
Future<bool> showDeletePlaylistGlassDialog({
  required BuildContext context,
  required AppStrings strings,
  required String playlistName,
  required bool isYtm,
  required Future<void> Function() onConfirmDelete,
  int? trackCount,
  bool hasSpotifySync = false,
  Color? accentColor,
}) async {
  final result = await showLiquidGlassDialog<bool>(
    context: context,
    glassKey: const ValueKey('playlist_delete_glass_dialog'),
    accentColor: accentColor,
    maxWidth: 400,
    builder: (dialogContext) {
      var isDeleting = false;
      String? errorMessage;

      return StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final theme = Theme.of(dialogContext);
          final colorScheme = theme.colorScheme;
          final semantic = AppSemanticColors.of(dialogContext);
          final palette = _GlassModalPalette.resolve(dialogContext, accentColor: accentColor);
          final confirmBody = (isYtm ? strings.playlistDeleteYtmConfirm : strings.playlistDeleteLocalConfirmDetail)
              .replaceFirst('{name}', playlistName);
          final sourceLabel = isYtm ? strings.playlistSourceYtm : strings.playlistSourceLocal;
          final metaSummary = trackCount != null
              ? '$sourceLabel · ${strings.songsCountTemplate.replaceFirst('{count}', '$trackCount')}'
              : sourceLabel;

          Future<void> handleConfirm() async {
            HapticFeedback.mediumImpact();
            setDialogState(() {
              isDeleting = true;
              errorMessage = null;
            });
            try {
              await onConfirmDelete();
              if (dialogContext.mounted) Navigator.of(dialogContext).pop(true);
            } catch (e) {
              final friendly = UserFriendlyError.format(e, language: strings.language);
              final formatted = strings.playlistDeleteFailedToast
                  .replaceFirst('{name}', playlistName)
                  .replaceFirst('{error}', friendly);
              if (dialogContext.mounted) {
                setDialogState(() {
                  isDeleting = false;
                  errorMessage = formatted;
                });
              }
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(formatted)));
              }
            }
          }

          return PopScope(
            canPop: !isDeleting,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: colorScheme.error.withValues(alpha: 0.14)),
                        alignment: Alignment.center,
                        child: Icon(Icons.delete_forever_rounded, color: colorScheme.error, size: 24),
                      ),
                      const SizedBox(width: 12),
                      Expanded(child: Text(strings.playlistDeleteTitle, style: theme.textTheme.titleLarge?.copyWith(color: semantic.textPrimary, fontWeight: FontWeight.w800, fontSize: 19))),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _tileBox(
                    palette,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(playlistName, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(color: semantic.textPrimary, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 3),
                        Text(metaSummary, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: semantic.textSecondary)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(confirmBody, style: theme.textTheme.bodyMedium?.copyWith(color: semantic.textSecondary, height: 1.38)),
                  if (hasSpotifySync) ...[
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.sync_disabled_rounded, size: 16, color: semantic.textMuted)),
                        const SizedBox(width: 6),
                        Expanded(child: Text(strings.playlistDeleteSpotifySyncNote, style: theme.textTheme.bodySmall?.copyWith(color: semantic.textMuted, height: 1.32))),
                      ],
                    ),
                  ],
                  if (errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: colorScheme.error.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colorScheme.error.withValues(alpha: 0.36)),
                      ),
                      child: Text(errorMessage!, style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.error, fontWeight: FontWeight.w600)),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          key: const ValueKey('playlist_delete_cancel_button'),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, kMinInteractiveDimension),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          onPressed: isDeleting ? null : () => Navigator.of(dialogContext).pop(false),
                          child: Text(strings.cancel, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          key: const ValueKey('playlist_delete_confirm_button'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, kMinInteractiveDimension),
                            backgroundColor: colorScheme.error,
                            foregroundColor: colorScheme.onError,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          onPressed: isDeleting ? null : handleConfirm,
                          child: isDeleting
                              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: colorScheme.onError))
                              : Text(strings.delete, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
  return result == true;
}

String? _resolveCoverArtwork(String? coverArtworkPath, List<Song> songs) {
  final cover = coverArtworkPath?.trim();
  if (cover != null && cover.isNotEmpty) return cover;
  for (final song in songs) {
    final art = song.artworkPath?.trim();
    if (art != null && art.isNotEmpty) return art;
  }
  return null;
}

Widget _tileBox(_GlassModalPalette palette, {required EdgeInsetsGeometry padding, required Widget child}) {
  return Container(
    padding: padding,
    decoration: BoxDecoration(
      color: palette.tileFill,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: palette.tileBorder),
    ),
    child: child,
  );
}

Widget _badgeChip(
  BuildContext context, {
  required IconData icon,
  required String label,
  required Color accent,
  required _GlassModalPalette palette,
  required Color text,
  Color? borderOverride,
}) =>
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: palette.tileFill,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderOverride ?? palette.tileBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: text, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );

Widget _metricTile(
  BuildContext context, {
  required IconData icon,
  required String label,
  required String value,
  required Color accent,
  required _GlassModalPalette palette,
  required AppSemanticColors semantic,
}) {
  final theme = Theme.of(context);
  return _tileBox(
    palette,
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 14, color: accent),
            const SizedBox(width: 5),
            Expanded(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: semantic.textSecondary, fontWeight: FontWeight.w600))),
          ],
        ),
        const SizedBox(height: 5),
        Text(value, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall?.copyWith(color: semantic.textPrimary, fontWeight: FontWeight.w700, height: 1.2)),
      ],
    ),
  );
}

Widget _quickActionPill(
  BuildContext context, {
  required IconData icon,
  required String label,
  required VoidCallback? onTap,
  required _GlassModalPalette palette,
  required AppSemanticColors semantic,
  bool emphasized = false,
}) {
  final theme = Theme.of(context);
  final fg = emphasized ? theme.colorScheme.surface : (onTap == null ? semantic.textMuted : semantic.textPrimary);
  return Material(
    color: emphasized ? theme.colorScheme.onSurface : palette.tileFill,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: emphasized ? BorderSide.none : BorderSide(color: palette.tileBorder),
    ),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w700))),
            ],
          ),
        ),
      ),
    ),
  );
}
