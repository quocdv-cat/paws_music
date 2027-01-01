import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_utils.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../repositories/smart_playlist_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/playlist_glass_dialogs.dart';

String _playlistsFriendlyError(Object error, bool isVi) {
  if (error is SocketException) {
    return isVi
        ? 'Không có kết nối mạng. Vui lòng kiểm tra và thử lại.'
        : 'No internet connection. Please check your network and try again.';
  }
  if (error is TimeoutException) {
    return isVi
        ? 'Yêu cầu quá thời gian chờ. Vui lòng thử lại.'
        : 'Request timed out. Please try again.';
  }
  return isVi
      ? 'Đã xảy ra lỗi. Vui lòng thử lại.'
      : 'Something went wrong. Please try again.';
}

class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  void _showCreatePlaylistDialog() {
    final strings = ref.read(appStringsProvider);
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.newPlaylist),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  decoration: InputDecoration(labelText: strings.nameLabel),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return strings.nameRequiredError;
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: descriptionController,
                  decoration: InputDecoration(
                    labelText: strings.playlistDescriptionOptional,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                if (formKey.currentState!.validate()) {
                  final repo = ref.read(playlistRepositoryProvider);
                  await repo.createPlaylist(
                    name: nameController.text.trim(),
                    description: descriptionController.text.trim(),
                  );
                  ref.invalidate(playlistsProvider);
                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                }
              },
              child: Text(strings.create),
            ),
          ],
        );
      },
    );
  }

  void _showRenameDialog(dynamic playlist) {
    final strings = ref.read(appStringsProvider);
    final nameController = TextEditingController(text: playlist.name);
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.playlistRenameTitle),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: nameController,
              decoration: InputDecoration(labelText: strings.nameLabel),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return strings.nameRequiredError;
                }
                return null;
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                if (formKey.currentState!.validate()) {
                  final repo = ref.read(playlistRepositoryProvider);
                  await repo.renamePlaylist(
                    playlist.id,
                    nameController.text.trim(),
                  );
                  ref.invalidate(playlistsProvider);
                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                }
              },
              child: Text(strings.save),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showDeleteDialog(dynamic playlist) async {
    final strings = ref.read(appStringsProvider);
    final playlistId = playlist.id as String;
    final playlistName = playlist.name as String;
    final trackCount = await ref
        .read(playlistRepositoryProvider)
        .getPlaylistSongCount(playlistId);
    final syncRecord = await ref
        .read(spotifySyncStoreProvider)
        .getByLocalPlaylistId(playlistId);
    if (!mounted) return;

    final deleted = await showDeletePlaylistGlassDialog(
      context: context,
      strings: strings,
      playlistName: playlistName,
      isYtm: false,
      trackCount: trackCount,
      hasSpotifySync: syncRecord != null,
      onConfirmDelete: () async {
        final repo = ref.read(playlistRepositoryProvider);
        await repo.deletePlaylist(playlistId);
        await ref
            .read(spotifySyncStoreProvider)
            .removeByLocalPlaylistId(playlistId);
        await ref
            .read(pinnedPlaylistIdsProvider.notifier)
            .unpin(PinnedPlaylistIdsNotifier.localKey(playlistId));
        ref.invalidate(playlistsProvider);
        ref.invalidate(playlistWithSongsProvider(playlistId));
        ref.invalidate(playlistSongCountProvider(playlistId));
        ref.invalidate(spotifySyncedPlaylistsProvider);
        ref.invalidate(spotifySyncRecordProvider(playlistId));
      },
    );

    if (deleted && mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              strings.playlistDeletedLocalToast
                  .replaceFirst('{name}', playlistName),
            ),
          ),
        );
    }
  }

  Future<void> _showCreateYtmPlaylistDialog() async {
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var privacyStatus = 'PRIVATE';
    var isSubmitting = false;

    try {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (dialogContext, setDialogState) {
              return AlertDialog(
                title: const Text('New YouTube Music Playlist'),
                content: Form(
                  key: formKey,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextFormField(
                          controller: nameController,
                          autofocus: true,
                          enabled: !isSubmitting,
                          decoration: const InputDecoration(labelText: 'Title'),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return 'Please enter a title';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: descriptionController,
                          enabled: !isSubmitting,
                          decoration: const InputDecoration(
                            labelText: 'Description (Optional)',
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Privacy',
                          style: Theme.of(dialogContext).textTheme.labelMedium,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final option in const [
                              ('PRIVATE', 'Private'),
                              ('UNLISTED', 'Unlisted'),
                              ('PUBLIC', 'Public'),
                            ])
                              ChoiceChip(
                                label: Text(option.$2),
                                selected: privacyStatus == option.$1,
                                onSelected: isSubmitting
                                    ? null
                                    : (_) => setDialogState(
                                          () => privacyStatus = option.$1,
                                        ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: isSubmitting
                        ? null
                        : () => Navigator.of(dialogContext).pop(),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: isSubmitting
                        ? null
                        : () async {
                            if (!formKey.currentState!.validate()) return;
                            setDialogState(() => isSubmitting = true);
                            final title = nameController.text.trim();
                            final description =
                                descriptionController.text.trim();
                            try {
                              await ref
                                  .read(ytmLibraryActionsProvider)
                                  .createYtmPlaylist(
                                    title: title,
                                    description: description,
                                    privacyStatus: privacyStatus,
                                  );
                              if (dialogContext.mounted) {
                                Navigator.of(dialogContext).pop();
                              }
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Created YouTube Music playlist "$title"',
                                    ),
                                  ),
                                );
                              }
                            } catch (e) {
                              if (dialogContext.mounted) {
                                setDialogState(() => isSubmitting = false);
                              }
                              if (mounted) {
                                final isVi = ref
                                        .read(appStringsProvider)
                                        .language ==
                                    AppLanguage.vi;
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      isVi
                                          ? 'Không thể tạo playlist YouTube Music. ${_playlistsFriendlyError(e, true)}'
                                          : 'Could not create YouTube Music playlist. ${_playlistsFriendlyError(e, false)}',
                                    ),
                                  ),
                                );
                              }
                            }
                          },
                    child: isSubmitting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Create'),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      nameController.dispose();
      descriptionController.dispose();
    }
  }

  Future<void> _showDeleteYtmPlaylistDialog(YtmPlaylistInfo playlist) async {
    final strings = ref.read(appStringsProvider);
    final session = ref.read(ytmAccountProvider).asData?.value;
    if (!YouTubeInnerTubeService.canDeleteYtmPlaylist(playlist, session)) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(strings.playlistDeleteProtectedError),
            ),
          );
      }
      return;
    }

    final syncStore = ref.read(spotifySyncStoreProvider);
    final rawId = YouTubeInnerTubeService.normalizeRawPlaylistId(playlist.id);
    final syncRecord = await syncStore.getByLocalPlaylistId(playlist.id) ??
        (rawId.isNotEmpty
            ? await syncStore.getByLocalPlaylistId(rawId)
            : null) ??
        (playlist.browseId != playlist.id
            ? await syncStore.getByLocalPlaylistId(playlist.browseId)
            : null);
    if (!mounted) return;

    final deleted = await showDeletePlaylistGlassDialog(
      context: context,
      strings: strings,
      playlistName: playlist.title,
      isYtm: true,
      hasSpotifySync: syncRecord != null,
      onConfirmDelete: () => ref
          .read(ytmLibraryActionsProvider)
          .deleteYtmPlaylist(playlist.id),
    );

    if (deleted && mounted) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              strings.playlistDeletedYtmToast
                  .replaceFirst('{name}', playlist.title),
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final playlistsAsync = ref.watch(playlistsProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final isYtmSignedIn = ytmAccount != null && ytmAccount.isValid;
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 185),
          children: [
            Row(
              children: [
                if (Navigator.of(context).canPop()) ...[
                  Semantics(
                    button: true,
                    label: isVi ? 'Quay lại' : 'Back',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(24),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: semantic.surfaceElevated,
                            ),
                            child: const Icon(Icons.arrow_back_rounded, size: 20),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    strings.navPlaylists,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: strings.spotifyImportFromSpotify,
                  excludeSemantics: true,
                  child: Tooltip(
                    message: strings.spotifyImportFromSpotify,
                    child: InkWell(
                      key: const ValueKey('playlists_import_spotify_button'),
                      onTap: () {
                        HapticFeedback.lightImpact();
                        context.push(AppRoutes.spotifyTransfer);
                      },
                      borderRadius: BorderRadius.circular(24),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: Center(
                          child: Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: semantic.surfaceElevated,
                            ),
                            child: const Icon(
                              Icons.swap_horiz_rounded,
                              size: 21,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Semantics(
                  button: true,
                  label: isVi ? 'Tạo playlist mới' : 'New Playlist',
                  excludeSemantics: true,
                  child: InkWell(
                    onTap: () {
                      HapticFeedback.lightImpact();
                      _showCreatePlaylistDialog();
                    },
                    borderRadius: BorderRadius.circular(24),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: semantic.surfaceElevated,
                          ),
                          child: const Icon(Icons.add_rounded, size: 22),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _SmartPlaylistsSection(),
            playlistsAsync.when(
              loading: () => const SongListSkeleton(itemCount: 4),
              error: (error, _) => ErrorStateView(
                title: isVi ? 'Lỗi tải playlist' : 'Playlists Error',
                message: _playlistsFriendlyError(error, isVi),
                onRetry: () => ref.invalidate(playlistsProvider),
              ),
              data: (playlists) {
                if (playlists.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: EmptyStateView.playlists(
                      onAction: _showCreatePlaylistDialog,
                    ),
                  );
                }
                return Column(
                  children: [
                    for (var i = 0; i < playlists.length; i += 2) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _PlaylistSquareCard(
                              playlist: playlists[i],
                              onTap: () => context.push(
                                '${AppRoutes.playlistDetail}?playlistId=${playlists[i].id}',
                              ),
                              onRename: () => _showRenameDialog(playlists[i]),
                              onDelete: () => _showDeleteDialog(playlists[i]),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: i + 1 < playlists.length
                                ? _PlaylistSquareCard(
                                    playlist: playlists[i + 1],
                                    onTap: () => context.push(
                                      '${AppRoutes.playlistDetail}?playlistId=${playlists[i + 1].id}',
                                    ),
                                    onRename: () =>
                                        _showRenameDialog(playlists[i + 1]),
                                    onDelete: () =>
                                        _showDeleteDialog(playlists[i + 1]),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                      if (i + 2 < playlists.length) const SizedBox(height: 18),
                    ],
                  ],
                );
              },
            ),
            if (isYtmSignedIn) ...[
              const SizedBox(height: 24),
              _YtmPlaylistsSection(
                onCreatePlaylist: _showCreateYtmPlaylistDialog,
                onDeletePlaylist: _showDeleteYtmPlaylistDialog,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _YtmPlaylistsSection extends ConsumerWidget {
  const _YtmPlaylistsSection({
    required this.onCreatePlaylist,
    required this.onDeletePlaylist,
  });

  final VoidCallback onCreatePlaylist;
  final void Function(YtmPlaylistInfo playlist) onDeletePlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ytmPlaylistsAsync = ref.watch(ytmUserPlaylistsProvider);
    final ytmSession = ref.watch(ytmAccountProvider).asData?.value;
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                isVi ? 'Playlist YouTube Music' : 'YouTube Music Playlists',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: onCreatePlaylist,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: Text(isVi ? 'Tạo playlist YTM' : 'New YTM Playlist'),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ytmPlaylistsAsync.when(
          loading: () => const SongListSkeleton(itemCount: 3),
          error: (error, _) => ErrorStateView(
            title: isVi
                ? 'Lỗi tải playlist YouTube Music'
                : 'YouTube Music Playlists Error',
            message: _playlistsFriendlyError(error, isVi),
            onRetry: () => ref.invalidate(ytmUserPlaylistsProvider),
          ),
          data: (ytmPlaylists) {
            if (ytmPlaylists.isEmpty) {
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(
                        Icons.queue_music_rounded,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          strings.emptyPlaylistsTitle,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
            return Column(
              children: [
                for (final playlist in ytmPlaylists) ...[
                  Builder(
                    builder: (_) {
                      final canDelete =
                          YouTubeInnerTubeService.canDeleteYtmPlaylist(
                        playlist,
                        ytmSession,
                      );
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        child: ListTile(
                          leading: ArtworkImage(
                            artworkPath: playlist.thumbnailUrl,
                            size: 48,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          title: Text(
                            playlist.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: (playlist.songCountText ?? playlist.subtitle)
                                  .isNotEmpty
                              ? Text(
                                  playlist.songCountText ?? playlist.subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                )
                              : null,
                          trailing: canDelete
                              ? IconButton(
                                  tooltip: strings.playlistDeleteTitle,
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: theme.colorScheme.error,
                                  ),
                                  onPressed: () => onDeletePlaylist(playlist),
                                )
                              : const Icon(Icons.chevron_right_rounded),
                          onTap: () {
                            context.push(AppRoutes.ytmPlaylist, extra: playlist);
                          },
                          onLongPress: canDelete
                              ? () => onDeletePlaylist(playlist)
                              : null,
                        ),
                      );
                    },
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}

class _PlaylistSquareCard extends ConsumerWidget {
  const _PlaylistSquareCard({
    required this.playlist,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  final dynamic playlist;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final strings = ref.watch(appStringsProvider);
    final isDark = theme.brightness == Brightness.dark;
    final songCountAsync = ref.watch(playlistSongCountProvider(playlist.id));
    final countText = songCountAsync.when(
      data: (c) => strings.songsCountTemplate.replaceFirst('{count}', '$c'),
      loading: () => '...',
      error: (_, _) => '',
    );

    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: onTap,
      onLongPress: () {
        showLiquidGlassBottomSheet<void>(
          context: context,
          glassKey: const ValueKey('playlists_card_actions_glass_sheet'),
          builder: (ctx) {
            final semantic = AppSemanticColors.of(ctx);
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    minTileHeight: kMinInteractiveDimension,
                    leading: Icon(
                      Icons.edit_rounded,
                      color: semantic.textPrimary,
                    ),
                    title: Text(
                      strings.rename,
                      style: TextStyle(color: semantic.textPrimary),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      onRename();
                    },
                  ),
                  ListTile(
                    minTileHeight: kMinInteractiveDimension,
                    leading: Icon(
                      Icons.delete_outline_rounded,
                      color: theme.colorScheme.error,
                    ),
                    title: Text(
                      strings.delete,
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      onDelete();
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1.0,
            child: Container(
              decoration: BoxDecoration(
                color: isDark
                    ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
                    : theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(24),
              ),
              alignment: Alignment.center,
              child: Icon(
                Icons.queue_music_rounded,
                size: 56,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            playlist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          if (countText.isNotEmpty)
            Text(
              countText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class _SmartPlaylistsSection extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final smartAsync = ref.watch(smartPlaylistsProvider);
    final theme = Theme.of(context);

    return smartAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (smartPlaylists) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Smart Playlists',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () => showSmartPlaylistRuleDialog(context, ref),
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                  label: const Text('New Rule'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                ),
              ],
            ),
            if (smartPlaylists.isNotEmpty) ...[
              const SizedBox(height: 6),
              SizedBox(
                height: 118,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: smartPlaylists.length,
                  itemBuilder: (context, index) {
                    final sp = smartPlaylists[index];
                    return Container(
                      width: 176,
                      margin: const EdgeInsets.only(right: 10),
                      child: Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => _showSmartPlaylistSheet(context, ref, sp),
                          onLongPress: sp.isCustom && sp.rule != null
                              ? () => _showCustomRuleActions(
                                    context,
                                    ref,
                                    sp.rule!,
                                  )
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Icon(
                                      sp.icon,
                                      color: theme.colorScheme.primary,
                                    ),
                                    if (sp.isCustom)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme
                                              .colorScheme.primaryContainer,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'Custom',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w600,
                                            color: theme
                                                .colorScheme.onPrimaryContainer,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      sp.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      sp.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 14),
          ],
        );
      },
    );
  }

  void _showCustomRuleActions(
    BuildContext context,
    WidgetRef ref,
    SmartPlaylistRule rule,
  ) {
    final theme = Theme.of(context);
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.tune_rounded),
              title: const Text('Edit Smart Rule'),
              onTap: () {
                Navigator.pop(ctx);
                showSmartPlaylistRuleDialog(context, ref, existingRule: rule);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: theme.colorScheme.error),
              title: Text(
                'Delete Smart Playlist',
                style: TextStyle(color: theme.colorScheme.error),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await ref
                    .read(smartPlaylistRepositoryProvider)
                    .deleteCustomRule(rule.id);
                ref.invalidate(smartPlaylistsProvider);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSmartPlaylistSheet(
    BuildContext context,
    WidgetRef ref,
    SmartPlaylist sp,
  ) {
    final playerSvc = ref.read(audioPlayerServiceProvider);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Icon(sp.icon, size: 28, color: Theme.of(ctx).colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(sp.title, style: Theme.of(ctx).textTheme.titleLarge),
                        Text(
                          sp.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (sp.isCustom && sp.rule != null) ...[
                    IconButton(
                      tooltip: 'Edit rule',
                      icon: const Icon(Icons.edit_rounded),
                      onPressed: () {
                        Navigator.pop(ctx);
                        showSmartPlaylistRuleDialog(
                          context,
                          ref,
                          existingRule: sp.rule,
                        );
                      },
                    ),
                    IconButton(
                      tooltip: 'Delete rule',
                      icon: Icon(
                        Icons.delete_outline,
                        color: Theme.of(ctx).colorScheme.error,
                      ),
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await ref
                            .read(smartPlaylistRepositoryProvider)
                            .deleteCustomRule(sp.rule!.id);
                        ref.invalidate(smartPlaylistsProvider);
                      },
                    ),
                  ],
                  FilledButton.icon(
                    onPressed: sp.songs.isEmpty
                        ? null
                        : () {
                            playerSvc.playQueue(sp.songs, startIndex: 0);
                            Navigator.pop(ctx);
                          },
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Play All'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: sp.songs.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No tracks match these rules yet.',
                          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                color: Theme.of(ctx)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: scrollController,
                      itemCount: sp.songs.length,
                      itemBuilder: (ctx, idx) {
                        final song = sp.songs[idx];
                        return ListTile(
                          leading: ArtworkImage(
                            artworkPath: song.artworkPath,
                            size: 44,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          title: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () {
                            playerSvc.playQueue(sp.songs, startIndex: idx);
                            Navigator.pop(ctx);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the dialog to create or edit a custom [SmartPlaylistRule].
Future<void> showSmartPlaylistRuleDialog(
  BuildContext context,
  WidgetRef ref, {
  SmartPlaylistRule? existingRule,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _SmartPlaylistRuleDialog(
      ref: ref,
      existingRule: existingRule,
    ),
  );
}

class _ConditionDraft {
  _ConditionDraft({
    required this.field,
    String textValue = '',
    int intValue = 0,
    this.boolValue = true,
  })  : textController = TextEditingController(text: textValue),
        intController = TextEditingController(text: '$intValue');

  factory _ConditionDraft.fromCondition(SmartRuleCondition cond) {
    return _ConditionDraft(
      field: cond.field,
      textValue: cond.textValue,
      intValue: cond.intValue,
      boolValue: cond.boolValue,
    );
  }

  SmartRuleField field;
  final TextEditingController textController;
  final TextEditingController intController;
  bool boolValue;

  SmartRuleCondition toCondition() {
    return SmartRuleCondition(
      field: field,
      textValue: textController.text.trim(),
      intValue: int.tryParse(intController.text.trim()) ?? 0,
      boolValue: boolValue,
    );
  }

  void dispose() {
    textController.dispose();
    intController.dispose();
  }
}

class _SmartPlaylistRuleDialog extends StatefulWidget {
  const _SmartPlaylistRuleDialog({
    required this.ref,
    this.existingRule,
  });

  final WidgetRef ref;
  final SmartPlaylistRule? existingRule;

  @override
  State<_SmartPlaylistRuleDialog> createState() =>
      _SmartPlaylistRuleDialogState();
}

class _SmartPlaylistRuleDialogState extends State<_SmartPlaylistRuleDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late SmartRuleMatchMode _matchMode;
  late SmartRuleSortBy _sortBy;
  late int _limit;
  late final List<_ConditionDraft> _drafts;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingRule;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _matchMode = existing?.matchMode ?? SmartRuleMatchMode.all;
    _sortBy = existing?.sortBy ?? SmartRuleSortBy.playCountDesc;
    _limit = existing?.limit ?? 50;
    if (existing != null && existing.conditions.isNotEmpty) {
      _drafts = existing.conditions
          .map(_ConditionDraft.fromCondition)
          .toList();
    } else {
      _drafts = [
        _ConditionDraft(
          field: SmartRuleField.minPlayCount,
          intValue: 1,
        ),
      ];
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  String _fieldLabel(SmartRuleField field) {
    return switch (field) {
      SmartRuleField.artist => 'Artist contains',
      SmartRuleField.genre => 'Genre contains',
      SmartRuleField.minPlayCount => 'Min play count',
      SmartRuleField.maxPlayCount => 'Max play count',
      SmartRuleField.recentlyAdded => 'Added within (days)',
      SmartRuleField.minDuration => 'Min duration (sec)',
      SmartRuleField.favorite => 'Favorite status',
    };
  }

  String _sortLabel(SmartRuleSortBy sort) {
    return switch (sort) {
      SmartRuleSortBy.playCountDesc => 'Most Played',
      SmartRuleSortBy.dateAddedDesc => 'Recently Added',
      SmartRuleSortBy.titleAsc => 'Title (A-Z)',
      SmartRuleSortBy.durationDesc => 'Longest Duration',
      SmartRuleSortBy.lastPlayedDesc => 'Last Played',
    };
  }

  bool _isTextField(SmartRuleField field) =>
      field == SmartRuleField.artist || field == SmartRuleField.genre;

  bool _isBoolField(SmartRuleField field) => field == SmartRuleField.favorite;

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    setState(() => _saving = true);
    try {
      final id = widget.existingRule?.id ??
          'smart_${DateTime.now().microsecondsSinceEpoch}';
      final rule = SmartPlaylistRule(
        id: id,
        name: _nameController.text.trim(),
        matchMode: _matchMode,
        conditions: _drafts.map((d) => d.toCondition()).toList(),
        sortBy: _sortBy,
        limit: _limit,
      );
      await widget.ref
          .read(smartPlaylistRepositoryProvider)
          .saveCustomRule(rule);
      widget.ref.invalidate(smartPlaylistsProvider);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.existingRule != null;

    return AlertDialog(
      title: Text(isEditing ? 'Edit Smart Playlist' : 'New Smart Playlist'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Playlist Name',
                    hintText: 'e.g. Late Night Chill',
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter a playlist name';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                Text(
                  'Match Mode',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 6),
                SegmentedButton<SmartRuleMatchMode>(
                  segments: const [
                    ButtonSegment(
                      value: SmartRuleMatchMode.all,
                      label: Text('All (AND)'),
                    ),
                    ButtonSegment(
                      value: SmartRuleMatchMode.any,
                      label: Text('Any (OR)'),
                    ),
                  ],
                  selected: {_matchMode},
                  onSelectionChanged: (selected) {
                    if (selected.isNotEmpty) {
                      setState(() => _matchMode = selected.first);
                    }
                  },
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Rules',
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    TextButton.icon(
                      onPressed: () {
                        setState(() {
                          _drafts.add(
                            _ConditionDraft(field: SmartRuleField.genre),
                          );
                        });
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add Rule'),
                    ),
                  ],
                ),
                for (var i = 0; i < _drafts.length; i++) ...[
                  _buildConditionRow(i),
                  const SizedBox(height: 8),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: DropdownButtonFormField<SmartRuleSortBy>(
                        initialValue: _sortBy,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Sort By',
                          isDense: true,
                        ),
                        items: SmartRuleSortBy.values
                            .map(
                              (s) => DropdownMenuItem(
                                value: s,
                                child: Text(
                                  _sortLabel(s),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _sortBy = val);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<int>(
                        initialValue: _limit,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Max Tracks',
                          isDense: true,
                        ),
                        items: const [15, 25, 50, 100]
                            .map(
                              (n) => DropdownMenuItem(
                                value: n,
                                child: Text('$n'),
                              ),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _limit = val);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(isEditing ? 'Save' : 'Create'),
        ),
      ],
    );
  }

  Widget _buildConditionRow(int index) {
    final draft = _drafts[index];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<SmartRuleField>(
                    initialValue: draft.field,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Condition',
                      isDense: true,
                    ),
                    items: SmartRuleField.values
                        .map(
                          (f) => DropdownMenuItem(
                            value: f,
                            child: Text(_fieldLabel(f)),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          draft.field = val;
                          if (val == SmartRuleField.recentlyAdded &&
                              (int.tryParse(draft.intController.text) ?? 0) <=
                                  0) {
                            draft.intController.text = '30';
                          } else if (val == SmartRuleField.minDuration &&
                              (int.tryParse(draft.intController.text) ?? 0) <=
                                  0) {
                            draft.intController.text = '180';
                          }
                        });
                      }
                    },
                  ),
                ),
                if (_drafts.length > 1)
                  IconButton(
                    tooltip: 'Remove rule',
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () {
                      setState(() {
                        final removed = _drafts.removeAt(index);
                        removed.dispose();
                      });
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_isTextField(draft.field))
              TextFormField(
                controller: draft.textController,
                decoration: InputDecoration(
                  labelText: draft.field == SmartRuleField.artist
                      ? 'Artist keyword'
                      : 'Genre keyword',
                  isDense: true,
                ),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return 'Enter a value';
                  }
                  return null;
                },
              )
            else if (_isBoolField(draft.field))
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  draft.boolValue ? 'Only Favorites' : 'Exclude Favorites',
                ),
                value: draft.boolValue,
                onChanged: (val) => setState(() => draft.boolValue = val),
              )
            else
              TextFormField(
                controller: draft.intController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: switch (draft.field) {
                    SmartRuleField.minPlayCount => 'Minimum plays',
                    SmartRuleField.maxPlayCount => 'Maximum plays',
                    SmartRuleField.recentlyAdded => 'Days',
                    SmartRuleField.minDuration => 'Seconds',
                    _ => 'Value',
                  },
                  isDense: true,
                ),
                validator: (val) {
                  final parsed = int.tryParse(val?.trim() ?? '');
                  if (parsed == null || parsed < 0) {
                    return 'Enter a valid number';
                  }
                  return null;
                },
              ),
          ],
        ),
      ),
    );
  }
}
