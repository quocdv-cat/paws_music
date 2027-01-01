import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/music/music_library_service.dart';
import '../../core/services/youtube/youtube_auth_service.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/user_friendly_error.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../repositories/album_repository.dart';
import '../../repositories/artist_repository.dart';
import '../../repositories/playlist_repository.dart' show PlaylistData;
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/playlist_glass_dialogs.dart';
import '../../widgets/song_list_tile.dart';

enum _LibraryFilter { all, playlists, artists, albums, songs }

enum _LibrarySort { recentlyAdded, titleAZ, mostPlayed }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({
    super.key,
    this.enableYtmInTests = false,
  });

  /// Allows widget tests to opt into watching YTM providers when explicitly
  /// overridden, while keeping default test harnesses free of YTM lookups.
  @visibleForTesting
  final bool enableYtmInTests;

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with WidgetsBindingObserver {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isGridView = true;
  _LibraryFilter _selectedFilter = _LibraryFilter.all;
  _LibrarySort _sortMode = _LibrarySort.recentlyAdded;
  String _searchQuery = '';
  bool _isScanning = false;
  String? _errorMessage;
  bool _isPermissionPermanentlyDenied = false;
  bool _isSelectionMode = false;
  final Set<String> _selectedSongIds = <String>{};
  final Map<String, Song> _selectedSongsById = <String, Song>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(permissionsStatusProvider);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_selectedFilter != _LibraryFilter.songs ||
        _searchQuery.trim().isNotEmpty ||
        !_scrollController.hasClients) {
      return;
    }
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 400) {
      ref.read(paginatedLibrarySongsProvider.notifier).loadMore();
    }
  }

  (String, bool) _sortParamsFor(_LibrarySort mode) {
    return switch (mode) {
      _LibrarySort.recentlyAdded => ('dateAdded', false),
      _LibrarySort.titleAZ => ('title', true),
      _LibrarySort.mostPlayed => ('playCount', false),
    };
  }

  void _applySortMode(_LibrarySort mode) {
    setState(() => _sortMode = mode);
    final (sortBy, ascending) = _sortParamsFor(mode);
    ref.read(paginatedLibrarySongsProvider.notifier).setSort(sortBy, ascending);
  }

  Future<void> _scanDevice() async {
    setState(() {
      _isScanning = true;
      _errorMessage = null;
      _isPermissionPermanentlyDenied = false;
    });

    try {
      final repository = ref.read(songRepositoryProvider);
      final service = MusicLibraryService(repository);
      await service.scanDevice(
        pruneMissing: true,
        isCancelled: () => !mounted,
      );
      ref.invalidate(permissionsStatusProvider);
      _lastSearchKey = null;
      invalidateLibrarySongLists(ref);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(storageStatsProvider);
    } on MusicLibraryException catch (error) {
      ref.invalidate(permissionsStatusProvider);
      var permanentlyDenied = false;
      if (Platform.isAndroid ||
          defaultTargetPlatform == TargetPlatform.android) {
        try {
          permanentlyDenied = await Permission.audio.isPermanentlyDenied ||
              await Permission.storage.isPermanentlyDenied;
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _errorMessage = error.message;
        _isPermissionPermanentlyDenied = permanentlyDenied;
      });
    } catch (error) {
      if (!mounted) return;
      final strings = ref.read(appStringsProvider);
      final friendly = UserFriendlyError.format(
        error,
        language: strings.language,
      );
      setState(
        () => _errorMessage =
            strings.scanDeviceError.replaceFirst('{error}', friendly),
      );
    } finally {
      if (mounted) {
        setState(() => _isScanning = false);
      }
    }
  }

  Future<void> _importMusic() async {
    try {
      final repository = ref.read(songRepositoryProvider);
      final service = MusicLibraryService(repository);
      await service.importSelectedFiles();
      _lastSearchKey = null;
      invalidateLibrarySongLists(ref);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(storageStatsProvider);
      setState(() {
        _errorMessage = null;
        _isPermissionPermanentlyDenied = false;
      });
    } on MusicLibraryException catch (error) {
      setState(() => _errorMessage = error.message);
    } catch (error) {
      final strings = ref.read(appStringsProvider);
      final friendly = UserFriendlyError.format(
        error,
        language: strings.language,
      );
      setState(
        () => _errorMessage =
            strings.importFailedError.replaceFirst('{error}', friendly),
      );
    }
  }

  void _playSong(List<Song> songs, int index) {
    HapticFeedback.lightImpact();
    ref.read(audioPlayerServiceProvider).playQueue(songs, startIndex: index);
    context.push(AppRoutes.player);
  }

  void _clearSelection() {
    if (!_isSelectionMode && _selectedSongIds.isEmpty) return;
    setState(() {
      _isSelectionMode = false;
      _selectedSongIds.clear();
      _selectedSongsById.clear();
    });
  }

  void _toggleSongSelection(Song song) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedSongIds.contains(song.id)) {
        _selectedSongIds.remove(song.id);
        _selectedSongsById.remove(song.id);
        if (_selectedSongIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _isSelectionMode = true;
        _selectedSongIds.add(song.id);
        _selectedSongsById[song.id] = song;
      }
    });
  }

  List<Song> _selectedSongsList() {
    return [
      for (final id in _selectedSongIds)
        if (_selectedSongsById[id] != null) _selectedSongsById[id]!,
    ];
  }

  Future<void> _playNextSelected(AppStrings strings) async {
    final songs = _selectedSongsList();
    if (songs.isEmpty) return;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    for (final song in songs.reversed) {
      await playerSvc.addNext(song);
    }
    _clearSelection();
    if (!mounted) return;
    final isVi = strings.language == AppLanguage.vi;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            isVi
                ? 'Đã thêm ${songs.length} bài để phát tiếp theo'
                : 'Queued ${songs.length} songs to play next',
          ),
        ),
      );
  }

  Future<void> _addSelectedToQueue(AppStrings strings) async {
    final songs = _selectedSongsList();
    if (songs.isEmpty) return;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    for (final song in songs) {
      await playerSvc.addToQueue(song);
    }
    _clearSelection();
    if (!mounted) return;
    final isVi = strings.language == AppLanguage.vi;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            isVi
                ? 'Đã thêm ${songs.length} bài vào danh sách phát'
                : 'Added ${songs.length} songs to queue',
          ),
        ),
      );
  }

  Future<void> _addSelectedToPlaylist(
    AppStrings strings,
    List<PlaylistData> localPlaylists,
  ) async {
    final songs = _selectedSongsList();
    if (songs.isEmpty) return;
    final isVi = strings.language == AppLanguage.vi;
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                strings.addToPlaylist,
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
            const Divider(height: 1),
            if (localPlaylists.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isVi
                          ? 'Chưa có danh sách phát cục bộ nào.'
                          : 'No local playlists yet.',
                      style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, kMinInteractiveDimension),
                      ),
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showCreatePlaylistDialog(strings);
                      },
                      icon: const Icon(Icons.playlist_add_rounded),
                      label: Text(strings.newPlaylist),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: localPlaylists.length,
                  itemBuilder: (_, idx) {
                    final pl = localPlaylists[idx];
                    return ListTile(
                      leading: const Icon(Icons.queue_music_rounded),
                      title: Text(pl.name),
                      onTap: () async {
                        final repo = ref.read(playlistRepositoryProvider);
                        for (final song in songs) {
                          await repo.addSongToPlaylist(pl.id, song.id);
                        }
                        ref.invalidate(playlistWithSongsProvider(pl.id));
                        ref.invalidate(playlistsProvider);
                        if (ctx.mounted) Navigator.pop(ctx);
                        _clearSelection();
                        if (!mounted) return;
                        ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar()
                          ..showSnackBar(
                            SnackBar(
                              behavior: SnackBarBehavior.floating,
                              content: Text(
                                isVi
                                    ? 'Đã thêm ${songs.length} bài vào "${pl.name}"'
                                    : 'Added ${songs.length} songs to "${pl.name}"',
                              ),
                            ),
                          );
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

  Future<void> _confirmDeleteLocalPlaylist(
    PlaylistData playlist,
    AppStrings strings,
  ) async {
    final trackCount = await ref
        .read(playlistRepositoryProvider)
        .getPlaylistSongCount(playlist.id);
    final syncRecord = await ref
        .read(spotifySyncStoreProvider)
        .getByLocalPlaylistId(playlist.id);
    if (!mounted) return;

    final deleted = await showDeletePlaylistGlassDialog(
      context: context,
      strings: strings,
      playlistName: playlist.name,
      isYtm: false,
      trackCount: trackCount,
      hasSpotifySync: syncRecord != null,
      onConfirmDelete: () async {
        await ref.read(playlistRepositoryProvider).deletePlaylist(playlist.id);
        await ref
            .read(spotifySyncStoreProvider)
            .removeByLocalPlaylistId(playlist.id);
        await ref
            .read(pinnedPlaylistIdsProvider.notifier)
            .unpin(PinnedPlaylistIdsNotifier.localKey(playlist.id));
        ref.invalidate(playlistsProvider);
        ref.invalidate(playlistWithSongsProvider(playlist.id));
        ref.invalidate(playlistSongCountProvider(playlist.id));
        ref.invalidate(spotifySyncedPlaylistsProvider);
        ref.invalidate(spotifySyncRecordProvider(playlist.id));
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
                  .replaceFirst('{name}', playlist.name),
            ),
          ),
        );
    }
  }

  Future<void> _confirmDeleteYtmPlaylist(
    YtmPlaylistInfo playlist,
    AppStrings strings,
  ) async {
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

  Future<void> _showPlaylistQuickActionsSheet({
    required AppStrings strings,
    required String pinKey,
    required String title,
    required bool isPinned,
    required List<YtmPlaylistInfo> ytmPlaylists,
    required List<PlaylistData> localPlaylists,
    YtmPlaylistInfo? ytmPlaylist,
    PlaylistData? localPlaylist,
    YouTubeAccountSession? ytmSession,
  }) async {
    final isVi = strings.language == AppLanguage.vi;
    final hasPinned =
        (ref.read(pinnedPlaylistIdsProvider).asData?.value ?? const <String>[])
            .isNotEmpty;
    final canDelete = localPlaylist != null ||
        (ytmPlaylist != null &&
            YouTubeInnerTubeService.canDeleteYtmPlaylist(
              ytmPlaylist,
              ytmSession,
            ));

    HapticFeedback.mediumImpact();
    await showLiquidGlassBottomSheet<void>(
      context: context,
      glassKey: const ValueKey('library_playlist_actions_glass_sheet'),
      useRootNavigator: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final semantic = AppSemanticColors.of(ctx);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: semantic.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Divider(
                height: 1,
                color: semantic.textPrimary.withValues(alpha: 0.12),
              ),
              ListTile(
                key: const ValueKey('library_playlist_pin_action'),
                minTileHeight: kMinInteractiveDimension,
                leading: Icon(
                  isPinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                  color: semantic.textPrimary,
                ),
                title: Text(
                  isPinned
                      ? (isVi ? 'Bỏ ghim' : 'Unpin')
                      : (isVi ? 'Ghim' : 'Pin'),
                  style: TextStyle(color: semantic.textPrimary),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref
                      .read(pinnedPlaylistIdsProvider.notifier)
                      .togglePin(pinKey);
                },
              ),
              if (hasPinned || !isPinned)
                ListTile(
                  key: const ValueKey('library_playlist_reorder_action'),
                  minTileHeight: kMinInteractiveDimension,
                  leading: Icon(
                    Icons.drag_handle_rounded,
                    color: hasPinned ? semantic.textPrimary : semantic.textMuted,
                  ),
                  title: Text(
                    isVi ? 'Sắp xếp mục đã ghim' : 'Reorder pinned',
                    style: TextStyle(
                      color:
                          hasPinned ? semantic.textPrimary : semantic.textMuted,
                    ),
                  ),
                  enabled: hasPinned,
                  onTap: hasPinned
                      ? () {
                          Navigator.pop(ctx);
                          _showReorderPinnedSheet(
                            strings: strings,
                            ytmPlaylists: ytmPlaylists,
                            localPlaylists: localPlaylists,
                          );
                        }
                      : null,
                ),
              if (canDelete) ...[
                Divider(
                  height: 1,
                  color: semantic.textPrimary.withValues(alpha: 0.10),
                ),
                ListTile(
                  key: const ValueKey('library_playlist_delete_action'),
                  minTileHeight: kMinInteractiveDimension,
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: theme.colorScheme.error,
                  ),
                  title: Text(
                    strings.playlistDeleteTitle,
                    style: TextStyle(
                      color: theme.colorScheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (localPlaylist != null) {
                      _confirmDeleteLocalPlaylist(localPlaylist, strings);
                    } else if (ytmPlaylist != null) {
                      _confirmDeleteYtmPlaylist(ytmPlaylist, strings);
                    }
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _showReorderPinnedSheet({
    required AppStrings strings,
    required List<YtmPlaylistInfo> ytmPlaylists,
    required List<PlaylistData> localPlaylists,
  }) async {
    final isVi = strings.language == AppLanguage.vi;
    final ytmByKey = <String, YtmPlaylistInfo>{
      for (final pl in ytmPlaylists)
        PinnedPlaylistIdsNotifier.ytmKey(pl.id): pl,
    };
    final localByKey = <String, PlaylistData>{
      for (final pl in localPlaylists)
        PinnedPlaylistIdsNotifier.localKey(pl.id): pl,
    };

    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (ctx) => Consumer(
        builder: (ctx, sheetRef, _) {
          final pinnedIds =
              sheetRef.watch(pinnedPlaylistIdsProvider).asData?.value ??
                  const <String>[];
          final maxHeight = MediaQuery.sizeOf(ctx).height * 0.65;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            isVi ? 'Sắp xếp mục đã ghim' : 'Reorder pinned',
                            style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                          ),
                        ),
                        TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, kMinInteractiveDimension),
                          ),
                          onPressed: () => Navigator.pop(ctx),
                          child: Text(strings.close),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  if (pinnedIds.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        isVi
                            ? 'Chưa có danh sách phát nào được ghim.'
                            : 'No pinned playlists yet.',
                      ),
                    )
                  else
                    Flexible(
                      child: ReorderableListView.builder(
                        shrinkWrap: true,
                        itemCount: pinnedIds.length,
                        onReorderItem: (oldIndex, newIndex) {
                          sheetRef
                              .read(pinnedPlaylistIdsProvider.notifier)
                              .reorder(oldIndex, newIndex);
                        },
                        itemBuilder: (_, index) {
                          final key = pinnedIds[index];
                          final ytm = ytmByKey[key];
                          final local = localByKey[key];
                          final displayTitle = ytm?.title ??
                              local?.name ??
                              key.replaceFirst(RegExp(r'^(local|ytm):'), '');
                          final displaySub = ytm != null
                              ? strings.tabYouTubeMusic
                              : strings.playlistFallback;
                          return ListTile(
                            key: ValueKey('pinned_reorder_$key'),
                            leading: const Icon(Icons.drag_handle_rounded),
                            title: Text(
                              displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(displaySub),
                            trailing: IconButton(
                              tooltip: isVi ? 'Bỏ ghim' : 'Unpin',
                              icon: const Icon(Icons.push_pin_rounded),
                              constraints: const BoxConstraints(
                                minWidth: kMinInteractiveDimension,
                                minHeight: kMinInteractiveDimension,
                              ),
                              onPressed: () {
                                sheetRef
                                    .read(pinnedPlaylistIdsProvider.notifier)
                                    .togglePin(key);
                              },
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMultiSelectActionBar({
    required AppStrings strings,
    required List<PlaylistData> localPlaylists,
  }) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isVi = strings.language == AppLanguage.vi;
    final count = _selectedSongIds.length;

    return Material(
      key: const ValueKey('library_multiselect_bar'),
      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: semantic.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconButton(
                  key: const ValueKey('library_multiselect_clear_btn'),
                  tooltip: isVi ? 'Bỏ chọn' : 'Clear selection',
                  icon: const Icon(Icons.close_rounded),
                  constraints: const BoxConstraints(
                    minWidth: kMinInteractiveDimension,
                    minHeight: kMinInteractiveDimension,
                  ),
                  onPressed: _clearSelection,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    isVi ? 'Đã chọn $count bài' : '$count selected',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  TextButton.icon(
                    key: const ValueKey('library_multiselect_play_next_btn'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, kMinInteractiveDimension),
                    ),
                    onPressed: () => _playNextSelected(strings),
                    icon: const Icon(Icons.playlist_play_rounded, size: 20),
                    label: Text(strings.playNext),
                  ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    key: const ValueKey('library_multiselect_queue_btn'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, kMinInteractiveDimension),
                    ),
                    onPressed: () => _addSelectedToQueue(strings),
                    icon: const Icon(Icons.queue_music_rounded, size: 20),
                    label: Text(strings.addToQueue),
                  ),
                  const SizedBox(width: 4),
                  TextButton.icon(
                    key: const ValueKey('library_multiselect_playlist_btn'),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, kMinInteractiveDimension),
                    ),
                    onPressed: () =>
                        _addSelectedToPlaylist(strings, localPlaylists),
                    icon: const Icon(Icons.playlist_add_rounded, size: 20),
                    label: Text(strings.addToPlaylist),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showAddActionSheet(AppStrings strings) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: Text(strings.newPlaylist),
                onTap: () {
                  Navigator.pop(ctx);
                  _showCreatePlaylistDialog(strings);
                },
              ),
              ListTile(
                key: const ValueKey('library_import_spotify_tile'),
                leading: const Icon(Icons.swap_horiz_rounded),
                title: Text(strings.spotifyImportFromSpotify),
                subtitle: Text(
                  strings.spotifyTransferSubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  context.push(AppRoutes.spotifyTransfer);
                },
              ),
              ListTile(
                leading: const Icon(Icons.sync_rounded),
                title: Text(strings.scanLocalMusic),
                onTap: () {
                  Navigator.pop(ctx);
                  _scanDevice();
                },
              ),
              ListTile(
                leading: const Icon(Icons.library_add_rounded),
                title: Text(strings.importAudioFiles),
                onTap: () {
                  Navigator.pop(ctx);
                  _importMusic();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showCreatePlaylistDialog(AppStrings strings) {
    final nameCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.newPlaylist),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: nameCtrl,
            decoration: InputDecoration(labelText: strings.nameLabel),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? strings.nameRequiredError : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              await ref
                  .read(playlistRepositoryProvider)
                  .createPlaylist(name: nameCtrl.text.trim(), description: '');
              ref.invalidate(playlistsProvider);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(strings.create),
          ),
        ],
      ),
    );
  }

  void _showSortSheet(AppStrings strings) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                strings.sortLibraryTitle,
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.schedule_rounded),
              title: Text(strings.sortRecentlyAdded),
              trailing: _sortMode == _LibrarySort.recentlyAdded
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                _applySortMode(_LibrarySort.recentlyAdded);
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.sort_by_alpha_rounded),
              title: Text(strings.sortTitleAZ),
              trailing: _sortMode == _LibrarySort.titleAZ
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                _applySortMode(_LibrarySort.titleAZ);
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              leading: const Icon(Icons.trending_up_rounded),
              title: Text(strings.sortMostPlayed),
              trailing: _sortMode == _LibrarySort.mostPlayed
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                _applySortMode(_LibrarySort.mostPlayed);
                Navigator.pop(ctx);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _openYtmPlaylistSheet(YtmPlaylistInfo playlist) {
    context.push(AppRoutes.ytmPlaylist, extra: playlist);
  }

  void _openYtmArtistSheet(String artistName, List<Song> tracks) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.65,
        maxChildSize: 0.9,
        builder: (ctx, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      artistName,
                      style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _playSong(tracks, 0);
                    },
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(ref.read(appStringsProvider).playAll),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollCtrl,
                itemCount: tracks.length,
                itemBuilder: (_, i) {
                  final s = tracks[i];
                  return ListTile(
                    leading: ArtworkImage(
                      artworkPath: s.artworkPath,
                      size: 46,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () {
                      Navigator.pop(ctx);
                      _playSong(tracks, i);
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

  void _openLocalFilesPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SubSongListPage(
          title: ref.read(appStringsProvider).localFiles,
          downloadedOnly: false,
          onScan: _scanDevice,
          onImport: _importMusic,
        ),
      ),
    );
  }

  void _openDownloadedSongsPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SubSongListPage(
          title: ref.read(appStringsProvider).downloadedSongs,
          downloadedOnly: true,
          onScan: _scanDevice,
          onImport: _importMusic,
        ),
      ),
    );
  }

  String? _lastSearchKey;
  Future<List<Song>>? _lastSearchFuture;

  Future<List<Song>> _searchSongsCached(String queryLower) {
    final (sortBy, ascending) = _sortParamsFor(_sortMode);
    final key = '$queryLower|$sortBy|$ascending';
    if (_lastSearchKey == key && _lastSearchFuture != null) {
      return _lastSearchFuture!;
    }
    _lastSearchKey = key;
    _lastSearchFuture = ref.read(songRepositoryProvider).searchSongsPage(
          query: queryLower,
          sortBy: sortBy,
          ascending: ascending,
          limit: 150,
          offset: 0,
        );
    return _lastSearchFuture!;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    final localSongCountAsync = ref.watch(localSongCountProvider);
    final mediaPermissionAsync = ref.watch(permissionsStatusProvider);
    final downloadedSongCountAsync = ref.watch(downloadedSongCountProvider);
    final playlistsAsync = ref.watch(playlistsProvider);
    final albumsAsync = ref.watch(albumsListProvider);
    final artistsAsync = ref.watch(artistsListProvider);
    final favoritesAsync = ref.watch(favoriteSongsProvider);

    final loadYtm = !_isTestEnv || widget.enableYtmInTests;
    final ytmSession = loadYtm
        ? ref.watch(ytmAccountProvider).asData?.value
        : null;
    final ytmPlaylists = loadYtm
        ? (ref.watch(ytmUserPlaylistsProvider).asData?.value ??
            const <YtmPlaylistInfo>[])
        : const <YtmPlaylistInfo>[];
    final ytmLikedSongs = loadYtm
        ? (ref.watch(ytmLikedSongsProvider).asData?.value ?? const <Song>[])
        : const <Song>[];
    final ytmHomeSongs = loadYtm
        ? (ref.watch(ytmPersonalizedHomeProvider).asData?.value ??
            const <Song>[])
        : const <Song>[];

    final localSongCount = localSongCountAsync.asData?.value ?? 0;
    final hasMediaPermission = mediaPermissionAsync.asData?.value['audio'];
    final downloadedCount = downloadedSongCountAsync.asData?.value ?? 0;
    final localPlaylists =
        playlistsAsync.asData?.value ?? const <PlaylistData>[];
    final pinnedIds =
        ref.watch(pinnedPlaylistIdsProvider).asData?.value ?? const <String>[];
    final localArtists = artistsAsync.asData?.value ?? const <ArtistInfo>[];
    final localAlbums = albumsAsync.asData?.value ?? const <AlbumInfo>[];
    final favSongs = favoritesAsync.asData?.value ?? const <Song>[];

    final totalCollectionCount =
        2 + ytmPlaylists.length + localPlaylists.length;

    final queryLower = _searchQuery.trim().toLowerCase();

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isSelectionMode) {
          _clearSelection();
        }
      },
      child: Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Top count eyebrow + LIBRARY title + 3 circular action buttons
                    Text(
                      '$totalCollectionCount ${strings.itemsCountWord}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            strings.libraryHeaderUpper,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ),
                        _CircleIconButton(
                          icon: Icons.bar_chart_rounded,
                          tooltip: strings.listeningStatsTooltip,
                          onTap: () => context.push(AppRoutes.statistics),
                        ),
                        const SizedBox(width: 4),
                        _CircleIconButton(
                          icon: Icons.add_rounded,
                          tooltip: strings.addOrScanMusicTooltip,
                          onTap: () => _showAddActionSheet(strings),
                        ),
                        const SizedBox(width: 4),
                        _CircleIconButton(
                          icon: _isGridView
                              ? Icons.format_list_bulleted_rounded
                              : Icons.grid_view_rounded,
                          tooltip: _isGridView
                              ? strings.listViewTooltip
                              : strings.gridViewTooltip,
                          onTap: () => setState(() => _isGridView = !_isGridView),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Filter pills row + circular Sort button
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                for (final entry in <(_LibraryFilter, String)>[
                                  (_LibraryFilter.all, strings.filterAll),
                                  (_LibraryFilter.playlists, strings.filterPlaylists),
                                  (_LibraryFilter.artists, strings.filterArtists),
                                  (_LibraryFilter.albums, strings.filterAlbums),
                                  (_LibraryFilter.songs, strings.filterSongs),
                                ])
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: Center(
                                      child: ChoiceChip(
                                        label: Text(entry.$2),
                                        selected: _selectedFilter == entry.$1,
                                        showCheckmark: false,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.padded,
                                        backgroundColor: semantic.surfaceElevated,
                                        selectedColor: theme.colorScheme.onSurface,
                                        labelStyle: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: _selectedFilter == entry.$1
                                              ? theme.colorScheme.surface
                                              : theme.colorScheme.onSurface,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        side: BorderSide.none,
                                        onSelected: (_) {
                                          HapticFeedback.selectionClick();
                                          setState(() {
                                            _selectedFilter = entry.$1;
                                            if (entry.$1 !=
                                                _LibraryFilter.songs) {
                                              _isSelectionMode = false;
                                              _selectedSongIds.clear();
                                              _selectedSongsById.clear();
                                            }
                                          });
                                        },
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        _CircleIconButton(
                          icon: Icons.swap_vert_rounded,
                          tooltip: strings.sortTooltip,
                          onTap: () => _showSortSheet(strings),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Inline Pill Search Bar
                    Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      decoration: BoxDecoration(
                        color: semantic.surfaceElevated,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (v) => setState(() => _searchQuery = v),
                        decoration: InputDecoration(
                          hintText: strings.searchInLibrary,
                          hintStyle: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontSize: 14,
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            size: 20,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  tooltip: strings.clear,
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = '');
                                  },
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 13,
                            horizontal: 4,
                          ),
                        ),
                      ),
                    ),

                    if (_isScanning) ...[
                      const SizedBox(height: 10),
                      const LinearProgressIndicator(),
                    ],
                    if (_isSelectionMode &&
                        _selectedFilter == _LibraryFilter.songs) ...[
                      const SizedBox(height: 12),
                      _buildMultiSelectActionBar(
                        strings: strings,
                        localPlaylists: localPlaylists,
                      ),
                    ],
                    if (_errorMessage != null) ...[
                      const SizedBox(height: 10),
                      Card(
                        color: theme.colorScheme.errorContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(
                                Icons.error_outline,
                                color: theme.colorScheme.onErrorContainer,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: TextStyle(
                                    color: theme.colorScheme.onErrorContainer,
                                  ),
                                ),
                              ),
                              if (_isPermissionPermanentlyDenied) ...[
                                const SizedBox(width: 8),
                                TextButton(
                                  onPressed: openAppSettings,
                                  child: Text(
                                    strings.openSettings,
                                    style: TextStyle(
                                      color: theme.colorScheme.onErrorContainer,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Content per filter (lazy slivers)
            if (_selectedFilter == _LibraryFilter.all ||
                _selectedFilter == _LibraryFilter.playlists) ...[
              if (_selectedFilter == _LibraryFilter.all)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverToBoxAdapter(
                    child: _buildFollowedArtistsSection(
                      strings: strings,
                      localArtists: localArtists,
                      ytmSongs: [...ytmLikedSongs, ...ytmHomeSongs],
                      queryLower: queryLower,
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 18)),
              _buildCollectionsSliver(
                strings: strings,
                localSongsCount: localSongCount,
                hasMediaPermission: hasMediaPermission,
                hasPermissionStatusError: mediaPermissionAsync.hasError,
                downloadedCount: downloadedCount,
                ytmPlaylists: ytmPlaylists,
                ytmSession: ytmSession,
                localPlaylists: localPlaylists,
                pinnedIds: pinnedIds,
                favoritesCount: favSongs.length,
                queryLower: queryLower,
                includeDeviceCards: _selectedFilter == _LibraryFilter.all,
              ),
            ] else if (_selectedFilter == _LibraryFilter.artists)
              _buildArtistsFilterSliver(
                strings: strings,
                localArtists: localArtists,
                ytmSongs: [...ytmLikedSongs, ...ytmHomeSongs],
                queryLower: queryLower,
              )
            else if (_selectedFilter == _LibraryFilter.albums)
              _buildAlbumsFilterSliver(strings, localAlbums, queryLower)
            else if (_selectedFilter == _LibraryFilter.songs)
              _buildSongsFilterSliver(strings, queryLower),
          ],
        ),
      ),
    ),
    );
  }


  Widget _buildFollowedArtistsSection({
    required AppStrings strings,
    required List<ArtistInfo> localArtists,
    required List<Song> ytmSongs,
    required String queryLower,
  }) {
    final artistItems = <_ArtistCircleItem>[];
    final seenNames = <String>{};

    for (final a in localArtists) {
      if (queryLower.isNotEmpty && !a.name.toLowerCase().contains(queryLower)) {
        continue;
      }
      if (seenNames.add(a.name.toLowerCase())) {
        artistItems.add(
          _ArtistCircleItem(
            name: a.name,
            artworkPath: a.artworkPath,
            onTap: () => context.push(
              '${AppRoutes.artist}?artistName=${Uri.encodeComponent(a.name)}',
            ),
          ),
        );
      }
    }

    // Group YTM songs by primary artist name for circle row
    final ytmByArtist = <String, List<Song>>{};
    for (final s in ytmSongs) {
      final rawArtist = s.artist.split(',').first.trim();
      if (rawArtist.isEmpty || rawArtist.toLowerCase() == 'unknown artist') {
        continue;
      }
      ytmByArtist.putIfAbsent(rawArtist, () => []).add(s);
    }

    for (final entry in ytmByArtist.entries) {
      if (queryLower.isNotEmpty &&
          !entry.key.toLowerCase().contains(queryLower)) {
        continue;
      }
      if (seenNames.add(entry.key.toLowerCase())) {
        artistItems.add(
          _ArtistCircleItem(
            name: entry.key,
            artworkPath: entry.value.first.artworkPath,
            onTap: () => _openYtmArtistSheet(entry.key, entry.value),
          ),
        );
      }
    }

    if (artistItems.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final labelHeight = MediaQuery.textScalerOf(context).scale(22);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Text(
          strings.artistsYouFollow,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 82 + labelHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: artistItems.length.clamp(0, 15),
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, idx) {
              final item = artistItems[idx];
              return SizedBox(
                width: 78,
                child: InkWell(
                  borderRadius: BorderRadius.circular(42),
                  onTap: item.onTap,
                  child: Column(
                    children: [
                      ClipOval(
                        child: ArtworkImage(
                          artworkPath: item.artworkPath,
                          size: 74,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSquareCardGridSliver(List<_LibrarySquareCardData> cards) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final itemWidth = ((constraints.crossAxisExtent - 14) / 2)
            .clamp(80.0, double.infinity);
        final textScaleHeight = MediaQuery.textScalerOf(context).scale(52);
        final mainAxisExtent = itemWidth + 12 + textScaleHeight;
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 14,
            mainAxisSpacing: 18,
            mainAxisExtent: mainAxisExtent,
          ),
          itemCount: cards.length,
          itemBuilder: (context, index) =>
              _LibraryBigSquareCard(data: cards[index]),
        );
      },
    );
  }

  Widget _buildCollectionsSliver({
    required AppStrings strings,
    required int localSongsCount,
    required bool? hasMediaPermission,
    required bool hasPermissionStatusError,
    required int downloadedCount,
    required List<YtmPlaylistInfo> ytmPlaylists,
    required YouTubeAccountSession? ytmSession,
    required List<PlaylistData> localPlaylists,
    required List<String> pinnedIds,
    required int favoritesCount,
    required String queryLower,
    required bool includeDeviceCards,
  }) {
    final theme = Theme.of(context);
    final pinnedIndexMap = <String, int>{
      for (var i = 0; i < pinnedIds.length; i++) pinnedIds[i]: i,
    };

    final pinnedPlaylistCards = <(int, _LibrarySquareCardData)>[];
    final unpinnedPlaylistCards = <_LibrarySquareCardData>[];
    final deviceCards = <_LibrarySquareCardData>[];

    if (includeDeviceCards) {
      if (queryLower.isEmpty ||
          strings.localFiles.toLowerCase().contains(queryLower)) {
        deviceCards.add(
          _LibrarySquareCardData(
            title: strings.localFiles,
            subtitle: hasMediaPermission == true
                ? (localSongsCount == 1
                    ? strings.localFilesAccessibleCountSingular
                    : strings.localFilesAccessibleCount).replaceFirst(
                    '{count}',
                    '$localSongsCount',
                  )
                : hasMediaPermission == false
                    ? strings.localFilesAccessOffCount.replaceFirst(
                        '{count}',
                        '$localSongsCount',
                      )
                    : hasPermissionStatusError
                        ? strings.localFilesAccessUnknownCount.replaceFirst(
                            '{count}',
                            '$localSongsCount',
                          )
                        : strings.localFilesAccessCheckingCount.replaceFirst(
                            '{count}',
                            '$localSongsCount',
                          ),
            cardColor: theme.colorScheme.primaryContainer,
            icon: Icons.folder_outlined,
            iconColor: theme.colorScheme.onPrimaryContainer,
            onTap: _openLocalFilesPage,
          ),
        );
      }

      if (queryLower.isEmpty ||
          strings.downloadedSongs.toLowerCase().contains(queryLower)) {
        deviceCards.add(
          _LibrarySquareCardData(
            title: strings.downloadedSongs,
            subtitle: downloadedCount == 1
                ? (strings.language == AppLanguage.vi ? '1 bài hát' : '1 song')
                : '$downloadedCount ${strings.songsLowerWord}',
            cardColor: theme.colorScheme.secondaryContainer,
            icon: Icons.arrow_circle_down_outlined,
            iconColor: theme.colorScheme.onSecondaryContainer,
            onTap: _openDownloadedSongsPage,
          ),
        );
      }
    }

    for (final pl in ytmPlaylists) {
      if (queryLower.isNotEmpty &&
          !pl.title.toLowerCase().contains(queryLower)) {
        continue;
      }
      final pinKey = PinnedPlaylistIdsNotifier.ytmKey(pl.id);
      final pinRank = pinnedIndexMap[pinKey];
      final isPinned = pinRank != null;
      final card = _LibrarySquareCardData(
        title: pl.title,
        subtitle: pl.subtitle.isNotEmpty ? pl.subtitle : strings.tabYouTubeMusic,
        artworkPath: pl.thumbnailUrl,
        isPinned: isPinned,
        onTap: () => _openYtmPlaylistSheet(pl),
        onLongPress: () => _showPlaylistQuickActionsSheet(
          strings: strings,
          pinKey: pinKey,
          title: pl.title,
          isPinned: isPinned,
          ytmPlaylists: ytmPlaylists,
          localPlaylists: localPlaylists,
          ytmPlaylist: pl,
          ytmSession: ytmSession,
        ),
      );
      if (isPinned) {
        pinnedPlaylistCards.add((pinRank, card));
      } else {
        unpinnedPlaylistCards.add(card);
      }
    }

    for (final pl in localPlaylists) {
      if (queryLower.isNotEmpty &&
          !pl.name.toLowerCase().contains(queryLower)) {
        continue;
      }
      final pinKey = PinnedPlaylistIdsNotifier.localKey(pl.id);
      final pinRank = pinnedIndexMap[pinKey];
      final isPinned = pinRank != null;
      final card = _LibrarySquareCardData(
        title: pl.name,
        subtitle: pl.description.isNotEmpty
            ? pl.description
            : strings.playlistFallback,
        cardColor: theme.colorScheme.surfaceContainerHigh,
        icon: Icons.queue_music_rounded,
        iconColor: theme.colorScheme.primary,
        isPinned: isPinned,
        onTap: () =>
            context.push('${AppRoutes.playlistDetail}?playlistId=${pl.id}'),
        onLongPress: () => _showPlaylistQuickActionsSheet(
          strings: strings,
          pinKey: pinKey,
          title: pl.name,
          isPinned: isPinned,
          ytmPlaylists: ytmPlaylists,
          localPlaylists: localPlaylists,
          localPlaylist: pl,
          ytmSession: ytmSession,
        ),
      );
      if (isPinned) {
        pinnedPlaylistCards.add((pinRank, card));
      } else {
        unpinnedPlaylistCards.add(card);
      }
    }

    pinnedPlaylistCards.sort((a, b) => a.$1.compareTo(b.$1));

    final cards = <_LibrarySquareCardData>[
      ...pinnedPlaylistCards.map((e) => e.$2),
      ...deviceCards,
      ...unpinnedPlaylistCards,
    ];

    if (favoritesCount > 0 &&
        (queryLower.isEmpty ||
            strings.favorites.toLowerCase().contains(queryLower))) {
      cards.add(
        _LibrarySquareCardData(
          title: strings.favorites,
          subtitle: '$favoritesCount ${strings.songsLowerWord}',
          cardColor: theme.colorScheme.tertiaryContainer,
          icon: Icons.favorite_rounded,
          iconColor: theme.colorScheme.onTertiaryContainer,
          onTap: () => context.push(AppRoutes.favorites),
        ),
      );
    }

    if (cards.isEmpty) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 32, 16, 185),
        sliver: SliverToBoxAdapter(
          child: EmptyStateView.playlists(
            strings: strings,
            onAction: () => _showCreatePlaylistDialog(strings),
          ),
        ),
      );
    }

    if (!_isGridView) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 185),
        sliver: SliverList.builder(
          itemCount: cards.length,
          itemBuilder: (context, index) {
            final c = cards[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 4),
              leading: c.artworkPath != null
                  ? ArtworkImage(
                      artworkPath: c.artworkPath,
                      size: 54,
                      borderRadius: BorderRadius.circular(14),
                    )
                  : Container(
                      width: 54,
                      height: 54,
                      decoration: BoxDecoration(
                        color: c.cardColor,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(c.icon, color: c.iconColor, size: 28),
                    ),
              title: Row(
                children: [
                  if (c.isPinned) ...[
                    Icon(
                      Icons.push_pin_rounded,
                      size: 14,
                      color: theme.colorScheme.primary,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Expanded(
                    child: Text(
                      c.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
              subtitle: c.subtitle != null ? Text(c.subtitle!) : null,
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: c.onTap,
              onLongPress: c.onLongPress,
            );
          },
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 185),
      sliver: _buildSquareCardGridSliver(cards),
    );
  }

  Widget _buildArtistsFilterSliver({
    required AppStrings strings,
    required List<ArtistInfo> localArtists,
    required List<Song> ytmSongs,
    required String queryLower,
  }) {
    final items = <_ArtistCircleItem>[];
    final seen = <String>{};

    for (final a in localArtists) {
      if (queryLower.isNotEmpty && !a.name.toLowerCase().contains(queryLower)) {
        continue;
      }
      if (seen.add(a.name.toLowerCase())) {
        items.add(
          _ArtistCircleItem(
            name: a.name,
            artworkPath: a.artworkPath,
            subtitle:
                strings.songsCountTemplate.replaceFirst('{count}', '${a.songCount}'),
            onTap: () => context.push(
              '${AppRoutes.artist}?artistName=${Uri.encodeComponent(a.name)}',
            ),
          ),
        );
      }
    }

    final ytmByArtist = <String, List<Song>>{};
    for (final s in ytmSongs) {
      final raw = s.artist.split(',').first.trim();
      if (raw.isEmpty || raw.toLowerCase() == 'unknown artist') continue;
      ytmByArtist.putIfAbsent(raw, () => []).add(s);
    }
    for (final e in ytmByArtist.entries) {
      if (queryLower.isNotEmpty &&
          !e.key.toLowerCase().contains(queryLower)) {
        continue;
      }
      if (seen.add(e.key.toLowerCase())) {
        items.add(
          _ArtistCircleItem(
            name: e.key,
            artworkPath: e.value.first.artworkPath,
            subtitle: strings.ytmTracksCountTemplate
                .replaceFirst('{count}', '${e.value.length}'),
            onTap: () => _openYtmArtistSheet(e.key, e.value),
          ),
        );
      }
    }

    if (items.isEmpty) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 185),
        sliver: SliverToBoxAdapter(
          child: EmptyStateView(
            icon: Icons.person_outline_rounded,
            title: strings.emptyArtistsTitle,
            message: strings.emptyArtistsMessage,
            actionLabel: strings.emptyLibraryActionScan,
            onAction: _scanDevice,
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 185),
      sliver: SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, index) {
          final a = items[index];
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(vertical: 4),
            leading: ClipOval(
              child: ArtworkImage(artworkPath: a.artworkPath, size: 52),
            ),
            title: Text(a.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: a.subtitle != null ? Text(a.subtitle!) : null,
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: a.onTap,
          );
        },
      ),
    );
  }

  Widget _buildAlbumsFilterSliver(
    AppStrings strings,
    List<AlbumInfo> albums,
    String queryLower,
  ) {
    final filtered = queryLower.isEmpty
        ? albums
        : albums
            .where((a) =>
                a.name.toLowerCase().contains(queryLower) ||
                a.artist.toLowerCase().contains(queryLower))
            .toList();

    if (filtered.isEmpty) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 185),
        sliver: SliverToBoxAdapter(
          child: EmptyStateView(
            icon: Icons.album_outlined,
            title: strings.emptyAlbumsTitle,
            message: strings.emptyAlbumsMessage,
            actionLabel: strings.emptyLibraryActionScan,
            onAction: _scanDevice,
          ),
        ),
      );
    }

    if (!_isGridView) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 185),
        sliver: SliverList.builder(
          itemCount: filtered.length,
          itemBuilder: (context, index) {
            final album = filtered[index];
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 4),
              leading: ArtworkImage(
                artworkPath: album.artworkPath,
                size: 52,
                borderRadius: BorderRadius.circular(12),
              ),
              title: Text(
                album.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                '${album.artist} • ${strings.songsCountTemplate.replaceFirst('{count}', '${album.songCount}')}',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push(
                '${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}',
              ),
            );
          },
        ),
      );
    }

    final albumCards = filtered
        .map(
          (album) => _LibrarySquareCardData(
            title: album.name,
            subtitle: album.artist,
            artworkPath: album.artworkPath,
            onTap: () => context.push(
              '${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}',
            ),
          ),
        )
        .toList(growable: false);

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 185),
      sliver: _buildSquareCardGridSliver(albumCards),
    );
  }

  Widget _buildSongsFilterSliver(AppStrings strings, String queryLower) {
    if (queryLower.isEmpty) {
      final paginatedState = ref.watch(paginatedLibrarySongsProvider);
      if (paginatedState.isLoadingInitial && paginatedState.songs.isEmpty) {
        return const SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 185),
          sliver: SliverToBoxAdapter(
            child: SongListSkeleton(itemCount: 6),
          ),
        );
      }

      if (paginatedState.error != null && paginatedState.songs.isEmpty) {
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 185),
          sliver: SliverToBoxAdapter(
            child: ErrorStateView(
              title: strings.libraryLoadSongsError,
              message: paginatedState.error.toString(),
              error: paginatedState.error,
              strings: strings,
              onRetry: () =>
                  ref.read(paginatedLibrarySongsProvider.notifier).refresh(),
            ),
          ),
        );
      }

      final pagedSongs = paginatedState.songs;
      if (pagedSongs.isEmpty) {
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 185),
          sliver: SliverToBoxAdapter(
            child: EmptyStateView.library(
              strings: strings,
              onAction: _scanDevice,
            ),
          ),
        );
      }

      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 185),
        sliver: SliverList.builder(
          itemCount: pagedSongs.length + (paginatedState.isLoadingMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= pagedSongs.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final song = pagedSongs[index];
            final isSelected = _selectedSongIds.contains(song.id);
            return _buildSelectableSongTile(
              song: song,
              isSelected: isSelected,
              onTap: () {
                if (_isSelectionMode) {
                  _toggleSongSelection(song);
                } else {
                  _playSong(pagedSongs, index);
                }
              },
              onLongPress: () => _toggleSongSelection(song),
              onFavoriteToggle: () async {
                await ref
                    .read(favoritesRepositoryProvider)
                    .toggleFavorite(song.id);
                _lastSearchKey = null;
                invalidateLibrarySongLists(ref);
                ref.invalidate(favoriteSongsProvider);
              },
            );
          },
        ),
      );
    }

    return FutureBuilder<List<Song>>(
      future: _searchSongsCached(queryLower),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return const SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 185),
            sliver: SliverToBoxAdapter(
              child: SongListSkeleton(itemCount: 6),
            ),
          );
        }

        final list = snapshot.data ?? const <Song>[];
        if (list.isEmpty) {
          return SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 185),
            sliver: SliverToBoxAdapter(
              child: EmptyStateView.library(
                strings: strings,
                onAction: _scanDevice,
              ),
            ),
          );
        }

        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 185),
          sliver: SliverList.builder(
            itemCount: list.length,
            itemBuilder: (context, index) {
              final song = list[index];
              final isSelected = _selectedSongIds.contains(song.id);
              return _buildSelectableSongTile(
                song: song,
                isSelected: isSelected,
                onTap: () {
                  if (_isSelectionMode) {
                    _toggleSongSelection(song);
                  } else {
                    _playSong(list, index);
                  }
                },
                onLongPress: () => _toggleSongSelection(song),
                onFavoriteToggle: () async {
                  await ref
                      .read(favoritesRepositoryProvider)
                      .toggleFavorite(song.id);
                  _lastSearchKey = null;
                  invalidateLibrarySongLists(ref);
                  ref.invalidate(favoriteSongsProvider);
                },
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildSelectableSongTile({
    required Song song,
    required bool isSelected,
    required VoidCallback onTap,
    required VoidCallback onLongPress,
    required VoidCallback onFavoriteToggle,
  }) {
    final theme = Theme.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: onLongPress,
      child: Material(
        color: isSelected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: SongListTile(
          song: song,
          showFavoriteButton: !_isSelectionMode,
          trailing: _isSelectionMode
              ? Icon(
                  isSelected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: isSelected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                )
              : null,
          onTap: onTap,
          onFavoriteToggle: onFavoriteToggle,
        ),
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  const _CircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            width: kMinInteractiveDimension,
            height: kMinInteractiveDimension,
            child: Center(
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: semantic.surfaceElevated,
                ),
                alignment: Alignment.center,
                child: Icon(icon, size: 19, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArtistCircleItem {
  const _ArtistCircleItem({
    required this.name,
    required this.artworkPath,
    required this.onTap,
    this.subtitle,
  });

  final String name;
  final String? artworkPath;
  final String? subtitle;
  final VoidCallback onTap;
}

class _LibrarySquareCardData {
  const _LibrarySquareCardData({
    required this.title,
    required this.onTap,
    this.onLongPress,
    this.isPinned = false,
    this.subtitle,
    this.artworkPath,
    this.cardColor,
    this.icon = Icons.music_note_rounded,
    this.iconColor,
  });

  final String title;
  final String? subtitle;
  final String? artworkPath;
  final Color? cardColor;
  final IconData icon;
  final Color? iconColor;
  final bool isPinned;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
}

class _LibraryBigSquareCard extends StatelessWidget {
  const _LibraryBigSquareCard({required this.data});

  final _LibrarySquareCardData data;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      borderRadius: BorderRadius.circular(24),
      onTap: () {
        HapticFeedback.lightImpact();
        data.onTap();
      },
      onLongPress: data.onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1.0,
            child: Stack(
              fit: StackFit.expand,
              children: [
                data.artworkPath != null
                    ? ArtworkImage(
                        artworkPath: data.artworkPath,
                        width: double.infinity,
                        height: double.infinity,
                        borderRadius: BorderRadius.circular(24),
                      )
                    : Container(
                        decoration: BoxDecoration(
                          color: data.cardColor ??
                              theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        alignment: Alignment.center,
                        child: Icon(
                          data.icon,
                          size: 56,
                          color: data.iconColor ??
                              theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                if (data.isPinned)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.surface.withValues(alpha: 0.9),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.push_pin_rounded,
                        size: 15,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            data.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          if (data.subtitle != null) ...[
            const SizedBox(height: 1),
            Text(
              data.subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SubSongListPage extends ConsumerWidget {
  const _SubSongListPage({
    required this.title,
    required this.downloadedOnly,
    required this.onScan,
    required this.onImport,
  });

  final String title;
  final bool downloadedOnly;
  final Future<void> Function() onScan;
  final Future<void> Function() onImport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final strings = ref.watch(appStringsProvider);

    Widget buildBody() {
      if (downloadedOnly) {
        final downloadedAsync = ref.watch(downloadedSongsProvider);
        return downloadedAsync.when(
          loading: () => const SongListSkeleton(itemCount: 6),
          error: (e, _) => ErrorStateView(
            title: strings.libraryLoadSongsError,
            message: e.toString(),
            error: e,
            strings: strings,
            onRetry: () => invalidateLibrarySongLists(ref),
          ),
          data: (list) {
            if (list.isEmpty) {
              return EmptyStateView.library(strings: strings, onAction: null);
            }
            return ListView.builder(
              padding: const EdgeInsets.only(bottom: 185),
              itemCount: list.length,
              itemBuilder: (_, index) {
                final song = list[index];
                return SongListTile(
                  song: song,
                  showFavoriteButton: true,
                  onTap: () {
                    ref
                        .read(audioPlayerServiceProvider)
                        .playQueue(list, startIndex: index);
                    context.push(AppRoutes.player);
                  },
                  onFavoriteToggle: () async {
                    await ref
                        .read(favoritesRepositoryProvider)
                        .toggleFavorite(song.id);
                    invalidateLibrarySongLists(ref);
                    ref.invalidate(favoriteSongsProvider);
                  },
                );
              },
            );
          },
        );
      }

      final mediaPermissionAsync = ref.watch(permissionsStatusProvider);
      if (mediaPermissionAsync.asData?.value['audio'] != true) {
        final savedCountAsync = ref.watch(localSongCountProvider);
        final savedCount = savedCountAsync.asData?.value;
        final isChecking = mediaPermissionAsync.isLoading;
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isChecking ? Icons.sync_rounded : Icons.folder_off_rounded,
                  size: 48,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 16),
                Text(
                  isChecking
                      ? strings.localFilesCheckingAccessTitle
                      : mediaPermissionAsync.hasError
                          ? strings.localFilesAccessUnavailableTitle
                          : strings.localFilesAccessOffTitle,
                  style: theme.textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  savedCount == null
                      ? strings.localFilesAccessUnknownMessage
                      : (savedCount == 1
                              ? strings.localFilesAccessSavedMessageSingular
                              : strings.localFilesAccessSavedMessage)
                          .replaceFirst('{count}', '$savedCount'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: isChecking ? null : onScan,
                  icon: const Icon(Icons.sync_rounded),
                  label: Text(strings.localFilesGrantAndRescan),
                ),
              ],
            ),
          ),
        );
      }

      final paginatedState = ref.watch(paginatedLibrarySongsProvider);
      if (paginatedState.isLoadingInitial && paginatedState.songs.isEmpty) {
        return const SongListSkeleton(itemCount: 6);
      }

      if (paginatedState.error != null && paginatedState.songs.isEmpty) {
        return ErrorStateView(
          title: strings.libraryLoadSongsError,
          message: paginatedState.error.toString(),
          error: paginatedState.error,
          strings: strings,
          onRetry: () =>
              ref.read(paginatedLibrarySongsProvider.notifier).refresh(),
        );
      }

      final list = paginatedState.songs
          .where((s) =>
              !s.id.startsWith('local_ytm_') &&
              !s.filePath.startsWith('ytm://'))
          .toList();

      if (list.isEmpty && paginatedState.hasMore && !paginatedState.isLoadingMore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(paginatedLibrarySongsProvider.notifier).loadMore();
        });
        return const SongListSkeleton(itemCount: 6);
      }

      if (list.isEmpty) {
        return EmptyStateView.library(strings: strings, onAction: onScan);
      }

      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.extentAfter < 300) {
            ref.read(paginatedLibrarySongsProvider.notifier).loadMore();
          }
          return false;
        },
        child: ListView.builder(
          padding: const EdgeInsets.only(bottom: 185),
          itemCount: list.length + (paginatedState.isLoadingMore ? 1 : 0),
          itemBuilder: (_, index) {
            if (index >= list.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final song = list[index];
            return SongListTile(
              song: song,
              showFavoriteButton: true,
              onTap: () {
                ref
                    .read(audioPlayerServiceProvider)
                    .playQueue(list, startIndex: index);
                context.push(AppRoutes.player);
              },
              onFavoriteToggle: () async {
                await ref
                    .read(favoritesRepositoryProvider)
                    .toggleFavorite(song.id);
                invalidateLibrarySongLists(ref);
                ref.invalidate(favoriteSongsProvider);
              },
            );
          },
        ),
      );
    }

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: Row(
                children: [
                  Semantics(
                    button: true,
                    label: strings.back,
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(24),
                      child: SizedBox(
                        width: kMinInteractiveDimension,
                        height: kMinInteractiveDimension,
                        child: Center(
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: semantic.surfaceElevated,
                            ),
                            child: Icon(
                              Icons.arrow_back_rounded,
                              size: 20,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (!downloadedOnly) ...[
                    _CircleIconButton(
                      icon: Icons.library_add_rounded,
                      tooltip: strings.emptyLibraryImportFiles,
                      onTap: onImport,
                    ),
                    const SizedBox(width: 4),
                    _CircleIconButton(
                      icon: Icons.sync_rounded,
                      tooltip: strings.emptyLibraryActionScan,
                      onTap: onScan,
                    ),
                  ],
                ],
              ),
            ),
            Expanded(child: buildBody()),
          ],
        ),
      ),
    );
  }
}
