import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/animation/app_motion.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/device/device_tier_service.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_utils.dart';
import '../../core/utils/user_friendly_error.dart';
import '../../models/song.dart';
import '../../providers/device_tier_provider.dart';
import '../../providers/download_progress_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../repositories/playlist_repository.dart';
import '../../repositories/settings_repository.dart';
import '../spotify_transfer/spotify_transfer_formatters.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/download_progress_pill.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/glass_container.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/mini_player.dart';
import 'add_song_to_playlist_sheet.dart';

enum _PlaylistSortOrder { defaultOrder, titleAsc, artistAsc, durationAsc }

/// Full-bleed Square-style hero detail screen for local user playlists.
class PlaylistDetailScreen extends ConsumerStatefulWidget {
  final String playlistId;

  const PlaylistDetailScreen({super.key, required this.playlistId});

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  void _showAddSongsSheet(List<Song> currentSongs) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return AddSongToPlaylistSheet(
          playlistId: widget.playlistId,
          addedSongIds: currentSongs.map((s) => s.id).toList(),
        );
      },
    );
  }

  void _showRenameDialog(PlaylistWithSongs playlist) {
    final strings = ref.read(appStringsProvider);
    final nameController = TextEditingController(text: playlist.name);
    final formKey = GlobalKey<FormState>();

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(strings.playlistRenameTitle),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: nameController,
              autofocus: true,
              decoration: InputDecoration(labelText: strings.nameLabel),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return strings.playlistRequired;
                }
                return null;
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final repo = ref.read(playlistRepositoryProvider);
                await repo.renamePlaylist(
                  playlist.id,
                  nameController.text.trim(),
                );
                ref.invalidate(playlistWithSongsProvider(playlist.id));
                ref.invalidate(playlistsProvider);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }
              },
              child: Text(strings.save),
            ),
          ],
        );
      },
    );
  }

  void _showEditDialog(PlaylistWithSongs playlist) {
    final strings = ref.read(appStringsProvider);
    final nameController = TextEditingController(text: playlist.name);
    final descriptionController =
        TextEditingController(text: playlist.description);
    final formKey = GlobalKey<FormState>();

    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(strings.playlistEditTitle),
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
                      return strings.playlistRequired;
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
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () async {
                if (!formKey.currentState!.validate()) return;
                final repo = ref.read(playlistRepositoryProvider);
                await repo.updatePlaylist(
                  playlist.id,
                  nameController.text.trim(),
                  descriptionController.text.trim(),
                );
                ref.invalidate(playlistWithSongsProvider(playlist.id));
                ref.invalidate(playlistsProvider);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }
              },
              child: Text(strings.save),
            ),
          ],
        );
      },
    );
  }

  void _showDeleteDialog(PlaylistWithSongs playlist) {
    final strings = ref.read(appStringsProvider);
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text(strings.playlistDeleteTitle),
          content: Text(
            strings.playlistDeleteConfirm.replaceFirst('{name}', playlist.name),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(strings.cancel),
            ),
            TextButton(
              onPressed: () async {
                final repo = ref.read(playlistRepositoryProvider);
                await repo.deletePlaylist(playlist.id);
                ref.invalidate(playlistsProvider);
                if (dialogContext.mounted) {
                  Navigator.pop(dialogContext);
                }
                if (mounted && Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                }
              },
              style: TextButton.styleFrom(foregroundColor: colorScheme.error),
              child: Text(strings.delete),
            ),
          ],
        );
      },
    );
  }

  Future<void> _removeSong(PlaylistWithSongs playlist, Song song) async {
    final strings = ref.read(appStringsProvider);
    final repo = ref.read(playlistRepositoryProvider);
    final originalIndex = playlist.songs.indexWhere((s) => s.id == song.id);
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);

    await repo.removeSongFromPlaylist(playlist.id, song.id);
    container.invalidate(playlistWithSongsProvider(widget.playlistId));
    container.invalidate(playlistsProvider);

    if (mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text(
              strings.playlistRemovedSong.replaceFirst('{title}', song.title),
            ),
            action: SnackBarAction(
              label: strings.undo,
              onPressed: () async {
                await repo.addSongToPlaylist(playlist.id, song.id);
                if (originalIndex >= 0) {
                  await repo.reorderPlaylistSong(
                    playlist.id,
                    song.id,
                    originalIndex,
                  );
                }
                container.invalidate(
                  playlistWithSongsProvider(widget.playlistId),
                );
                container.invalidate(playlistsProvider);
              },
            ),
          ),
        );
    }
  }

  Future<void> _syncFromSpotify() async {
    final strings = ref.read(appStringsProvider);
    final result = await ref
        .read(spotifyTransferProvider.notifier)
        .syncNow(widget.playlistId);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final String message;
    if (result.errorCode != null) {
      message = formatSpotifyErrorMessage(result.errorCode, strings);
    } else if (result.alreadyUpToDate) {
      message = strings.spotifySyncUpToDate;
    } else if (result.needsReviewCount > 0) {
      message = strings.spotifySyncNeedsReviewTemplate
          .replaceFirst('{added}', '${result.addedCount}')
          .replaceFirst('{review}', '${result.needsReviewCount}');
    } else {
      message = strings.spotifySyncAddedTemplate
          .replaceFirst('{count}', '${result.addedCount}');
    }

    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlistAsync =
        ref.watch(playlistWithSongsProvider(widget.playlistId));
    final strings = ref.watch(appStringsProvider);
    final syncRecord =
        ref.watch(spotifySyncRecordProvider(widget.playlistId)).asData?.value;
    final isSyncingSpotify = ref.watch(
      spotifyTransferProvider
          .select((s) => s.activeSyncPlaylistId == widget.playlistId),
    );

    return playlistAsync.when(
      loading: () => const _HeroScaffoldPlaceholder(
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => _HeroScaffoldPlaceholder(
        child: ErrorStateView(
          title: strings.playlistErrorTitle,
          message: error.toString(),
          error: error,
          strings: strings,
          onRetry: () =>
              ref.invalidate(playlistWithSongsProvider(widget.playlistId)),
        ),
      ),
      data: (playlist) {
        if (playlist == null) {
          return _HeroScaffoldPlaceholder(
            child: Center(child: Text(strings.playlistNotFound)),
          );
        }

        final subtitle = playlist.description.isNotEmpty
            ? playlist.description
            : strings.playlistFallback;

        return _HeroPlaylistDetailView(
          title: playlist.name,
          subtitle: subtitle,
          coverArtworkPath: playlist.cover,
          songsAsync: AsyncData(playlist.songs),
          isYtm: false,
          hasSpotifySync: syncRecord != null,
          isSyncingSpotify: isSyncingSpotify,
          onSyncSpotify: syncRecord != null ? _syncFromSpotify : null,
          downloadedSongIds: playlist.songs
              .where((s) => !YouTubeMusicService.isYouTubeSong(s))
              .map((s) => s.id)
              .toSet(),
          onMoreSelected: (value, songs) {
            switch (value) {
              case 'sync_now':
                _syncFromSpotify();
                break;
              case 'add_songs':
                _showAddSongsSheet(songs);
                break;
              case 'rename':
                _showRenameDialog(playlist);
                break;
              case 'edit':
                _showEditDialog(playlist);
                break;
              case 'delete':
                _showDeleteDialog(playlist);
                break;
            }
          },
          onDownloadAll: (songs) {
            if (songs.isEmpty) {
              _showAddSongsSheet(songs);
              return;
            }
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  strings.playlistTracksSavedOnDevice
                      .replaceFirst('{count}', '${songs.length}'),
                ),
                action: SnackBarAction(
                  label: strings.playlistAddSongs,
                  onPressed: () => _showAddSongsSheet(songs),
                ),
              ),
            );
          },
          onRemoveSong: (song) => _removeSong(playlist, song),
          onAddSongsEmpty: () => _showAddSongsSheet(playlist.songs),
        );
      },
    );
  }
}

/// Full-bleed Square-style hero detail screen for YouTube Music playlists.
class YtmPlaylistDetailScreen extends ConsumerStatefulWidget {
  final YtmPlaylistInfo playlist;

  const YtmPlaylistDetailScreen({super.key, required this.playlist});

  @override
  ConsumerState<YtmPlaylistDetailScreen> createState() =>
      _YtmPlaylistDetailScreenState();
}

class _YtmPlaylistDetailScreenState
    extends ConsumerState<YtmPlaylistDetailScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final Set<String> _sessionDownloadedIds = <String>{};
  final Set<String> _optimisticallyRemovedIds = <String>{};
  List<Song>? _optimisticOrder;
  bool _isReordering = false;
  bool _isDownloadingAll = false;

  bool get _isLikedMusicPlaylist {
    final id = widget.playlist.id.trim().toUpperCase();
    final browseId = widget.playlist.browseId.trim().toUpperCase();
    return id == 'LM' || browseId == 'VLLM' || browseId == 'LM';
  }

  bool get _canRemoveTracks =>
      widget.playlist.isEditable || _isLikedMusicPlaylist;

  bool get _canReorderTracks =>
      widget.playlist.isEditable && !_isLikedMusicPlaylist;

  String? _resolveSetVideoId(Song song) {
    final vid = YtmLikedStateNotifier.videoIdForSong(song);
    if (vid == null || vid.isEmpty) return null;
    final backend = ref.read(youtubeBackendProvider);
    final raw = backend.getSetVideoId(widget.playlist.id, vid) ??
        backend.getSetVideoId(widget.playlist.browseId, vid);
    if (raw == null || raw.trim().isEmpty) return null;
    return raw.trim();
  }

  Future<void> _reorderYtmTrack(
    List<Song> currentTracks,
    int oldIndex,
    int newIndex,
  ) async {
    if (_isReordering) return;
    if (oldIndex < 0 || oldIndex >= currentTracks.length) return;
    final targetIndex = newIndex;
    if (targetIndex < 0 ||
        targetIndex >= currentTracks.length ||
        targetIndex == oldIndex) {
      return;
    }

    final strings = ref.read(appStringsProvider);
    final movedSong = currentTracks[oldIndex];
    final movedSetVideoId = _resolveSetVideoId(movedSong);
    if (movedSetVideoId == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.playlistCannotReorder)),
        );
      }
      return;
    }

    final reordered = List<Song>.from(currentTracks)
      ..removeAt(oldIndex)
      ..insert(targetIndex, movedSong);

    String? successorSetVideoId;
    if (targetIndex < reordered.length - 1) {
      successorSetVideoId = _resolveSetVideoId(reordered[targetIndex + 1]);
      if (successorSetVideoId == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(strings.playlistCannotReorder)),
          );
        }
        return;
      }
    }

    setState(() {
      _optimisticOrder = reordered;
      _isReordering = true;
    });

    try {
      await ref.read(ytmLibraryActionsProvider).moveTrackInYtmPlaylist(
            playlistId: widget.playlist.id,
            setVideoId: movedSetVideoId,
            movedBeforeSetVideoId: successorSetVideoId,
          );
      ref.invalidate(ytmPlaylistTracksProvider(widget.playlist.browseId));
      try {
        await ref.read(
          ytmPlaylistTracksProvider(widget.playlist.browseId).future,
        );
      } catch (_) {}
      if (mounted) {
        setState(() {
          _optimisticOrder = null;
          _isReordering = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _optimisticOrder = null;
          _isReordering = false;
        });
        final friendly = UserFriendlyError.format(e, language: strings.language);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.playlistFailedReorder
                  .replaceFirst('{title}', movedSong.title)
                  .replaceFirst('{error}', friendly),
            ),
          ),
        );
      }
    }
  }

  Future<void> _removeYtmSong(Song song) async {
    final strings = ref.read(appStringsProvider);
    final videoId = YtmLikedStateNotifier.videoIdForSong(song);
    if (videoId == null || videoId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.playlistCannotRemove.replaceFirst('{title}', song.title),
            ),
          ),
        );
      }
      return;
    }

    setState(() {
      _optimisticallyRemovedIds.add(song.id);
      _optimisticOrder = _optimisticOrder
          ?.where((s) => s.id != song.id)
          .toList(growable: false);
    });

    try {
      if (_isLikedMusicPlaylist) {
        await ref
            .read(ytmLikedStatusProvider.notifier)
            .setLikeStatus(videoId, YtmLikeStatus.indifferent);
        ref.invalidate(ytmPlaylistTracksProvider(widget.playlist.browseId));
        ref.invalidate(ytmLikedSongsProvider);
      } else {
        await ref.read(ytmLibraryActionsProvider).removeTrackFromYtmPlaylist(
              playlistId: widget.playlist.id,
              videoId: videoId,
            );
        ref.invalidate(ytmPlaylistTracksProvider(widget.playlist.browseId));
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isLikedMusicPlaylist
                  ? strings.playlistRemovedFromLiked
                      .replaceFirst('{title}', song.title)
                  : strings.playlistRemovedFromPlaylist
                      .replaceFirst('{title}', song.title)
                      .replaceFirst('{playlist}', widget.playlist.title),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _optimisticallyRemovedIds.remove(song.id));
        final friendly = UserFriendlyError.format(e, language: strings.language);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.playlistFailedRemove
                  .replaceFirst('{title}', song.title)
                  .replaceFirst('{error}', friendly),
            ),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _downloadTrack(Song song) async {
    if (!YouTubeMusicService.isYouTubeSong(song)) return;
    final strings = ref.read(appStringsProvider);
    final localSong = await ref
        .read(downloadProgressProvider.notifier)
        .enqueueTrackDownload(song);
    if (!mounted) return;
    if (localSong != null) {
      setState(() {
        _sessionDownloadedIds.add(song.id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            strings.downloadedToLibrary.replaceFirst('{title}', song.title),
          ),
        ),
      );
    }
  }

  Future<void> _downloadAllTracks(List<Song> songs) async {
    final notifier = ref.read(downloadProgressProvider.notifier);
    final playlistKey = widget.playlist.browseId;
    if (_isDownloadingAll || notifier.isPlaylistDownloading(playlistKey)) {
      notifier.cancelPlaylistDownload(playlistKey);
      return;
    }
    final strings = ref.read(appStringsProvider);
    setState(() => _isDownloadingAll = true);
    try {
      final result = await notifier.enqueuePlaylistDownload(
        songs,
        playlistKey: playlistKey,
      );
      if (!mounted) return;
      if (result.total == 0 && !result.cancelled) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.playlistAllDownloaded)),
        );
        return;
      }
      if (result.cancelled) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.done > 0
                ? strings.playlistDownloadedProgress
                    .replaceFirst('{done}', '${result.done}')
                    .replaceFirst('{total}', '${result.total}')
                : strings.playlistDownloadAllFailed,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isDownloadingAll = false);
      }
    }
  }

  Future<void> _playNextAll(List<Song> songs) async {
    if (songs.isEmpty) return;
    final strings = ref.read(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    for (final song in songs.reversed) {
      await playerSvc.addNext(song);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            strings.playlistQueuedNext.replaceFirst('{count}', '${songs.length}'),
          ),
        ),
      );
    }
  }

  Future<void> _addAllToQueue(List<Song> songs) async {
    if (songs.isEmpty) return;
    final strings = ref.read(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    for (final song in songs) {
      await playerSvc.addToQueue(song);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            strings.playlistAddedAllToQueue
                .replaceFirst('{count}', '${songs.length}'),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final rawTracksAsync =
        ref.watch(ytmPlaylistTracksProvider(widget.playlist.browseId));
    final tracksAsync = _optimisticOrder != null
        ? AsyncData(
            _optimisticallyRemovedIds.isEmpty
                ? _optimisticOrder!
                : _optimisticOrder!
                    .where((s) => !_optimisticallyRemovedIds.contains(s.id))
                    .toList(growable: false),
          )
        : (_optimisticallyRemovedIds.isEmpty
            ? rawTracksAsync
            : rawTracksAsync.whenData(
                (songs) => songs
                    .where((s) => !_optimisticallyRemovedIds.contains(s.id))
                    .toList(growable: false),
              ));
    final strings = ref.watch(appStringsProvider);
    final dbDownloadedIds = _isTestEnv
        ? const <String>{}
        : (ref.watch(downloadedSongIdsProvider).asData?.value ??
            const <String>{});
    final downloadedIds = <String>{
      ..._sessionDownloadedIds,
      ...dbDownloadedIds,
    };

    final subtitle = widget.playlist.subtitle.isNotEmpty
        ? widget.playlist.subtitle
        : strings.playlistFallback;

    return _HeroPlaylistDetailView(
      title: widget.playlist.title,
      subtitle: subtitle,
      coverArtworkPath: widget.playlist.thumbnailUrl,
      songsAsync: tracksAsync,
      isYtm: true,
      downloadedSongIds: downloadedIds,
      isDownloadingAll: _isDownloadingAll,
      onRetry: () {
        if (_optimisticallyRemovedIds.isNotEmpty || _optimisticOrder != null) {
          setState(() {
            _optimisticallyRemovedIds.clear();
            _optimisticOrder = null;
          });
        }
        ref.invalidate(ytmPlaylistTracksProvider(widget.playlist.browseId));
      },
      onMoreSelected: (value, songs) {
        switch (value) {
          case 'play_next':
            _playNextAll(songs);
            break;
          case 'add_all_queue':
            _addAllToQueue(songs);
            break;
          case 'refresh':
            if (_optimisticallyRemovedIds.isNotEmpty ||
                _optimisticOrder != null) {
              setState(() {
                _optimisticallyRemovedIds.clear();
                _optimisticOrder = null;
              });
            }
            ref.read(youtubeBackendProvider).invalidateUserCache();
            ref.invalidate(
              ytmPlaylistTracksProvider(widget.playlist.browseId),
            );
            break;
        }
      },
      onDownloadAll: _downloadAllTracks,
      onDownloadSong: _downloadTrack,
      onRemoveSong: _canRemoveTracks ? _removeYtmSong : null,
      onReorderSong: _canReorderTracks ? _reorderYtmTrack : null,
    );
  }
}

class _HeroScaffoldPlaceholder extends ConsumerWidget {
  const _HeroScaffoldPlaceholder({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final semantic = AppSemanticColors.of(context);
    final strings = ref.watch(appStringsProvider);
    final bgColor = Color.alphaBlend(
      Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.14),
      semantic.surfaceBase,
    );

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          child,
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: _FrostedCircleButton(
                  icon: Icons.chevron_left_rounded,
                  size: kMinInteractiveDimension,
                  iconSize: 26,
                  tooltip: strings.back,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroPlaylistDetailView extends ConsumerStatefulWidget {
  const _HeroPlaylistDetailView({
    required this.title,
    required this.subtitle,
    required this.coverArtworkPath,
    required this.songsAsync,
    required this.isYtm,
    required this.downloadedSongIds,
    required this.onMoreSelected,
    required this.onDownloadAll,
    this.isDownloadingAll = false,
    this.hasSpotifySync = false,
    this.isSyncingSpotify = false,
    this.onSyncSpotify,
    this.onRetry,
    this.onRemoveSong,
    this.onReorderSong,
    this.onDownloadSong,
    this.onAddSongsEmpty,
  });

  final String title;
  final String subtitle;
  final String? coverArtworkPath;
  final AsyncValue<List<Song>> songsAsync;
  final bool isYtm;
  final Set<String> downloadedSongIds;
  final bool isDownloadingAll;
  final bool hasSpotifySync;
  final bool isSyncingSpotify;
  final VoidCallback? onSyncSpotify;
  final VoidCallback? onRetry;
  final void Function(String action, List<Song> songs) onMoreSelected;
  final void Function(List<Song> songs) onDownloadAll;
  final Future<void> Function(Song song)? onRemoveSong;
  final Future<void> Function(List<Song> songs, int oldIndex, int newIndex)?
      onReorderSong;
  final Future<void> Function(Song song)? onDownloadSong;
  final VoidCallback? onAddSongsEmpty;

  @override
  ConsumerState<_HeroPlaylistDetailView> createState() =>
      _HeroPlaylistDetailViewState();
}

class _HeroPlaylistDetailViewState
    extends ConsumerState<_HeroPlaylistDetailView> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final TextEditingController _searchController = TextEditingController();
  bool _isSearching = false;
  String _searchQuery = '';
  _PlaylistSortOrder _sortOrder = _PlaylistSortOrder.defaultOrder;

  String? _lastSeedArtworkPath;
  Brightness? _lastBrightness;
  Color? _derivedSurfaceColor;
  Color? _derivedAccentColor;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _maybeResolvePalette(List<Song> songs, Brightness brightness) {
    if (_isTestEnv) return;

    String? seedPath;
    for (final song in songs) {
      final path = song.artworkPath?.trim();
      if (path != null && path.isNotEmpty) {
        seedPath = path;
        break;
      }
    }
    seedPath ??= widget.coverArtworkPath?.trim();
    if (seedPath == null || seedPath.isEmpty) return;

    if (seedPath == _lastSeedArtworkPath && brightness == _lastBrightness) {
      return;
    }
    _lastSeedArtworkPath = seedPath;
    _lastBrightness = brightness;

    final isNetwork =
        seedPath.startsWith('http://') || seedPath.startsWith('https://');
    if (!isNetwork && !File(seedPath).existsSync()) return;

    _extractColorsFromImage(seedPath, isNetwork, brightness);
  }

  Future<void> _extractColorsFromImage(
    String path,
    bool isNetwork,
    Brightness brightness,
  ) async {
    try {
      final ImageProvider provider =
          isNetwork ? NetworkImage(path) : FileImage(File(path));
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: brightness,
      );
      if (!mounted || _lastSeedArtworkPath != path) return;

      final semantic = brightness == Brightness.dark
          ? AppSemanticColors.dark
          : AppSemanticColors.light;
      final surfaceColor = brightness == Brightness.dark
          ? Color.lerp(semantic.surfaceBase, scheme.primaryContainer, 0.36)
          : Color.lerp(semantic.surfaceBase, scheme.primaryContainer, 0.20);
      final accentColor = brightness == Brightness.dark
          ? Color.lerp(scheme.tertiary, scheme.primary, 0.55)
          : scheme.primary;

      setState(() {
        _derivedSurfaceColor = surfaceColor;
        _derivedAccentColor = accentColor;
      });
    } catch (_) {
      // Fallback palette stays active if artwork decoding fails.
    }
  }

  void _cycleSortOrder() {
    HapticFeedback.selectionClick();
    setState(() {
      const values = _PlaylistSortOrder.values;
      _sortOrder = values[(_sortOrder.index + 1) % values.length];
    });
  }

  void _toggleSearch() {
    HapticFeedback.selectionClick();
    setState(() {
      _isSearching = !_isSearching;
      if (!_isSearching) {
        _searchController.clear();
        _searchQuery = '';
      }
    });
  }

  List<Song> _applyFilterAndSort(List<Song> songs) {
    final query = _searchQuery.trim().toLowerCase();
    var result = query.isEmpty
        ? List<Song>.from(songs)
        : songs
            .where(
              (s) =>
                  s.title.toLowerCase().contains(query) ||
                  s.artist.toLowerCase().contains(query) ||
                  s.album.toLowerCase().contains(query),
            )
            .toList();

    switch (_sortOrder) {
      case _PlaylistSortOrder.defaultOrder:
        break;
      case _PlaylistSortOrder.titleAsc:
        result.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
        break;
      case _PlaylistSortOrder.artistAsc:
        result.sort(
          (a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
        );
        break;
      case _PlaylistSortOrder.durationAsc:
        result.sort((a, b) => a.duration.compareTo(b.duration));
        break;
    }

    return result;
  }

  String _sortLabel(AppStrings strings) {
    return switch (_sortOrder) {
      _PlaylistSortOrder.defaultOrder => '',
      _PlaylistSortOrder.titleAsc => strings.playlistSortTitleAZ,
      _PlaylistSortOrder.artistAsc => strings.playlistSortArtistAZ,
      _PlaylistSortOrder.durationAsc => strings.playlistSortDuration,
    };
  }

  void _playAll(List<Song> songs) {
    if (songs.isEmpty) return;
    HapticFeedback.lightImpact();
    ref.read(audioPlayerServiceProvider).playQueue(songs, startIndex: 0);
  }

  void _shufflePlay(List<Song> songs) {
    if (songs.isEmpty) return;
    HapticFeedback.lightImpact();
    final shuffled = List<Song>.from(songs)..shuffle();
    ref.read(audioPlayerServiceProvider).playQueue(shuffled, startIndex: 0);
  }

  bool _canReorderNow(List<Song> visibleSongs) =>
      widget.onReorderSong != null &&
      _sortOrder == _PlaylistSortOrder.defaultOrder &&
      _searchQuery.trim().isEmpty &&
      visibleSongs.length > 1;

  void _openTrackActions(Song song, List<Song> visibleSongs, int index) {
    final strings = ref.read(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final isRemoteYtm = YouTubeMusicService.isYouTubeSong(song);
    final canReorderNow = _canReorderNow(visibleSongs);

    showModalBottomSheet<void>(
      context: context,
      builder: (sheetCtx) {
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Row(
                  children: [
                    ArtworkImage(
                      artworkPath: song.artworkPath,
                      size: 46,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetCtx)
                                .textTheme
                                .titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            song.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(sheetCtx).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.play_arrow_rounded),
                title: Text(strings.playNow),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  playerSvc.playQueue(visibleSongs, startIndex: index);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_play_rounded),
                title: Text(strings.playNext),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  playerSvc.addNext(song);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        strings.playlistPlayingNext
                            .replaceFirst('{title}', song.title),
                      ),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(strings.addToQueue),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  playerSvc.addToQueue(song);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        strings.playlistAddedToQueue
                            .replaceFirst('{title}', song.title),
                      ),
                    ),
                  );
                },
              ),
              if (widget.isYtm &&
                  isRemoteYtm &&
                  widget.onDownloadSong != null)
                ListTile(
                  leading: const Icon(Icons.download_rounded),
                  title: Text(strings.downloadLocal),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    widget.onDownloadSong!(song);
                  },
                ),
              if (canReorderNow && index > 0)
                ListTile(
                  leading: const Icon(Icons.arrow_upward_rounded),
                  title: Text(strings.playlistMoveUp),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    widget.onReorderSong!(visibleSongs, index, index - 1);
                  },
                ),
              if (canReorderNow && index < visibleSongs.length - 1)
                ListTile(
                  leading: const Icon(Icons.arrow_downward_rounded),
                  title: Text(strings.playlistMoveDown),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    widget.onReorderSong!(visibleSongs, index, index + 1);
                  },
                ),
              if (widget.onRemoveSong != null)
                ListTile(
                  leading: Icon(
                    Icons.remove_circle_outline_rounded,
                    color: Theme.of(sheetCtx).colorScheme.error,
                  ),
                  title: Text(
                    strings.playlistRemoveFromPlaylist,
                    style: TextStyle(
                      color: Theme.of(sheetCtx).colorScheme.error,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(sheetCtx);
                    widget.onRemoveSong!(song);
                  },
                ),
            ],
            ),
          ),
        );
      },
    );
  }

  bool _isSongDownloaded(Song song) {
    if (!YouTubeMusicService.isYouTubeSong(song)) return true;
    if (widget.downloadedSongIds.contains(song.id)) return true;
    final vid = YouTubeMusicService.extractVideoId(song.filePath) ??
        (song.id.startsWith('ytm_') && song.id.length > 4
            ? song.id.substring(4)
            : null);
    return vid != null &&
        vid.isNotEmpty &&
        widget.downloadedSongIds.contains('local_ytm_$vid');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final strings = ref.watch(appStringsProvider);
    final currentSong = ref.watch(currentSongProvider).asData?.value;

    final allSongs = widget.songsAsync.asData?.value ?? const <Song>[];
    _maybeResolvePalette(allSongs, theme.brightness);

    final bgColor = _derivedSurfaceColor ??
        Color.alphaBlend(
          theme.colorScheme.primaryContainer.withValues(alpha: isDark ? 0.18 : 0.10),
          semantic.surfaceBase,
        );

    final onBgColor = semantic.textPrimary;
    final accentColor = _derivedAccentColor ?? theme.colorScheme.primary;

    final mediaSize = MediaQuery.sizeOf(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final heroHeight =
        math.min(mediaSize.width, mediaSize.height * 0.56).clamp(220.0, 480.0);

    final filteredSongs = _applyFilterAndSort(allSongs);
    final sortLabel = _sortLabel(strings);

    return Scaffold(
      backgroundColor: bgColor,
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 350),
        color: bgColor,
        child: Stack(
          children: [
            CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: _buildHeroHeader(
                    context: context,
                    heroHeight: heroHeight,
                    bgColor: bgColor,
                    onBgColor: onBgColor,
                    isDark: isDark,
                    songs: allSongs,
                    filteredSongs: filteredSongs,
                    strings: strings,
                  ),
                ),
                SliverToBoxAdapter(
                  child: _buildSongsHeader(
                    onBgColor: onBgColor,
                    accentColor: accentColor,
                    isDark: isDark,
                    strings: strings,
                    sortLabel: sortLabel,
                    filteredCount: filteredSongs.length,
                    totalCount: allSongs.length,
                  ),
                ),
                ..._buildTrackListSlivers(
                  context: context,
                  songsAsync: widget.songsAsync,
                  filteredSongs: filteredSongs,
                  allSongs: allSongs,
                  currentSong: currentSong,
                  onBgColor: onBgColor,
                  accentColor: accentColor,
                  strings: strings,
                ),
                SliverToBoxAdapter(
                  child: SizedBox(height: bottomPadding + 110),
                ),
              ],
            ),
            _buildFloatingTopBar(
              context: context,
              allSongs: allSongs,
              strings: strings,
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: bottomPadding + 6,
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DownloadProgressPill(),
                  MiniPlayer(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroHeader({
    required BuildContext context,
    required double heroHeight,
    required Color bgColor,
    required Color onBgColor,
    required bool isDark,
    required List<Song> songs,
    required List<Song> filteredSongs,
    required AppStrings strings,
  }) {
    final theme = Theme.of(context);
    final playSource = filteredSongs.isNotEmpty ? filteredSongs : songs;
    final hasSongs = playSource.isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: double.infinity,
          height: heroHeight,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _HeroCoverCollage(
                coverArtworkPath: widget.coverArtworkPath,
                songs: songs,
                height: heroHeight,
              ),
              // Subtle top scrim so status bar & frosted pills remain legible.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 100,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.34),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
              ),
              // Tall bottom linear fade into the artwork-derived surface color.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.38, 0.70, 0.88, 1.0],
                    colors: [
                      Colors.transparent,
                      Colors.transparent,
                      bgColor.withValues(alpha: 0.48),
                      bgColor.withValues(alpha: 0.88),
                      bgColor,
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                bottom: 8,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            color: onBgColor,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.35,
                            height: 1.15,
                          ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      widget.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: onBgColor.withValues(alpha: 0.68),
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _FrostedCircleButton(
                icon: Icons.shuffle_rounded,
                size: 48,
                iconSize: 22,
                tooltip: strings.shuffleAll,
                fillColor: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.08),
                borderColor: isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
                iconColor: hasSongs
                    ? onBgColor
                    : onBgColor.withValues(alpha: 0.38),
                onTap: hasSongs ? () => _shufflePlay(playSource) : null,
              ),
              const SizedBox(width: 16),
              Material(
                color: hasSongs
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurface.withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(24),
                elevation: isDark ? 0 : 2,
                shadowColor: AppSemanticColors.of(context).scrim,
                child: InkWell(
                  onTap: hasSongs ? () => _playAll(playSource) : null,
                  borderRadius: BorderRadius.circular(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 136,
                      minHeight: kMinInteractiveDimension,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 26,
                        vertical: 11,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.play_arrow_rounded,
                            color: theme.colorScheme.surface,
                            size: 24,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            strings.playlistPlay,
                            style: TextStyle(
                              color: theme.colorScheme.surface,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              _FrostedCircleButton(
                icon: Icons.arrow_circle_down_outlined,
                size: 48,
                iconSize: 23,
                tooltip: widget.isDownloadingAll
                    ? (strings.language == AppLanguage.vi
                        ? 'Hủy tải xuống'
                        : 'Cancel download')
                    : strings.playlistDownload,
                fillColor: isDark
                    ? Colors.white.withValues(alpha: 0.12)
                    : Colors.black.withValues(alpha: 0.08),
                borderColor: isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : Colors.black.withValues(alpha: 0.08),
                iconColor: onBgColor,
                onTap: () => widget.onDownloadAll(songs),
                child: widget.isDownloadingAll
                    ? Stack(
                        alignment: Alignment.center,
                        children: [
                          SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: onBgColor,
                            ),
                          ),
                          Icon(
                            Icons.stop_rounded,
                            size: 12,
                            color: onBgColor,
                          ),
                        ],
                      )
                    : null,
              ),
            ],
          ),
        ),
        if (widget.hasSpotifySync && widget.onSyncSpotify != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: ActionChip(
                key: const ValueKey('playlist_detail_sync_now'),
                onPressed: widget.isSyncingSpotify ? null : widget.onSyncSpotify,
                avatar: widget.isSyncingSpotify
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: onBgColor,
                        ),
                      )
                    : Icon(
                        Icons.sync_rounded,
                        size: 16,
                        color: AppTheme.brandSeed,
                      ),
                label: Text(
                  widget.isSyncingSpotify
                      ? strings.spotifySyncing
                      : strings.spotifySyncNow,
                  style: TextStyle(
                    color: onBgColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
                backgroundColor: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.black.withValues(alpha: 0.06),
                side: BorderSide(
                  color: AppTheme.brandSeed.withValues(alpha: 0.42),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSongsHeader({
    required Color onBgColor,
    required Color accentColor,
    required bool isDark,
    required AppStrings strings,
    required String sortLabel,
    required int filteredCount,
    required int totalCount,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    strings.playlistSongs,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          color: onBgColor,
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                ),
                if (sortLabel.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: accentColor.withValues(alpha: 0.28),
                      ),
                    ),
                    child: Text(
                      sortLabel,
                      style: TextStyle(
                        color: accentColor,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ] else if (_searchQuery.isNotEmpty && totalCount > 0) ...[
                  const SizedBox(width: 8),
                  Text(
                    '($filteredCount/$totalCount)',
                    style: TextStyle(
                      color: onBgColor.withValues(alpha: 0.6),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            label: strings.sortTooltip,
            excludeSemantics: true,
            child: Tooltip(
              message: strings.sortTooltip,
              child: InkWell(
                onTap: _cycleSortOrder,
                borderRadius: BorderRadius.circular(24),
                child: SizedBox(
                  width: kMinInteractiveDimension,
                  height: kMinInteractiveDimension,
                  child: Center(
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accentColor.withValues(alpha: isDark ? 0.14 : 0.12),
                        border: Border.all(
                          color: accentColor.withValues(alpha: 0.26),
                        ),
                      ),
                      child: Icon(
                        Icons.swap_vert_rounded,
                        color: accentColor,
                        size: 21,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildTrackListSlivers({
    required BuildContext context,
    required AsyncValue<List<Song>> songsAsync,
    required List<Song> filteredSongs,
    required List<Song> allSongs,
    required Song? currentSong,
    required Color onBgColor,
    required Color accentColor,
    required AppStrings strings,
  }) {
    return songsAsync.when(
      loading: () => const [
        SliverToBoxAdapter(child: SongListSkeleton(itemCount: 6)),
      ],
      error: (err, _) => [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: ErrorStateView(
              title: strings.playlistErrorTitle,
              message: err.toString(),
              error: err,
              strings: strings,
              onRetry: widget.onRetry,
            ),
          ),
        ),
      ],
      data: (_) {
        if (allSongs.isEmpty) {
          return [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.music_note_rounded,
                      size: 40,
                      color: onBgColor.withValues(alpha: 0.42),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      strings.playlistEmptyMessage,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: onBgColor.withValues(alpha: 0.72),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (!widget.isYtm && widget.onAddSongsEmpty != null) ...[
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: widget.onAddSongsEmpty,
                        icon: const Icon(Icons.add_rounded),
                        label: Text(strings.playlistAddSongs),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ];
        }

        if (filteredSongs.isEmpty) {
          return [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.search_off_rounded,
                      size: 38,
                      color: onBgColor.withValues(alpha: 0.45),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      strings.playlistNoMatchingTracks,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: onBgColor.withValues(alpha: 0.72),
                        fontSize: 14.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ];
        }

        if (_canReorderNow(filteredSongs)) {
          return [
            SliverReorderableList(
              itemCount: filteredSongs.length,
              onReorderItem: (oldIndex, newIndex) =>
                  widget.onReorderSong!(filteredSongs, oldIndex, newIndex),
              itemBuilder: (context, index) {
                final song = filteredSongs[index];
                final isPlayingThis = currentSong?.id == song.id;
                return Material(
                  key: ValueKey('ytm_reorder_${song.id}_$index'),
                  type: MaterialType.transparency,
                  child: _TrackListRow(
                    song: song,
                    isDownloaded: _isSongDownloaded(song),
                    isPlaying: isPlayingThis,
                    onBgColor: onBgColor,
                    accentColor: accentColor,
                    moreTooltip: strings.playlistTrackOptions,
                    reorderIndex: index,
                    onTap: () => ref
                        .read(audioPlayerServiceProvider)
                        .playQueue(filteredSongs, startIndex: index),
                    onMoreTap: () =>
                        _openTrackActions(song, filteredSongs, index),
                  ),
                );
              },
            ),
          ];
        }

        return [
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final song = filteredSongs[index];
                final isPlayingThis = currentSong?.id == song.id;
                return _TrackListRow(
                  key: ValueKey('${song.id}_$index'),
                  song: song,
                  isDownloaded: _isSongDownloaded(song),
                  isPlaying: isPlayingThis,
                  onBgColor: onBgColor,
                  accentColor: accentColor,
                  moreTooltip: strings.playlistTrackOptions,
                  onTap: () => ref
                      .read(audioPlayerServiceProvider)
                      .playQueue(filteredSongs, startIndex: index),
                  onMoreTap: () =>
                      _openTrackActions(song, filteredSongs, index),
                );
              },
              childCount: filteredSongs.length,
            ),
          ),
        ];
      },
    );
  }

  Widget _buildFloatingTopBar({
    required BuildContext context,
    required List<Song> allSongs,
    required AppStrings strings,
  }) {
    final theme = Theme.of(context);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _FrostedCircleButton(
                    icon: Icons.chevron_left_rounded,
                    size: 48,
                    iconSize: 26,
                    tooltip: strings.back,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  _FrostedPillContainer(
                    height: 48,
                    borderRadius: BorderRadius.circular(24),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Tooltip(
                          message: strings.searchTitle,
                          child: InkWell(
                            onTap: _toggleSearch,
                            borderRadius: const BorderRadius.horizontal(
                              left: Radius.circular(24),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Icon(
                                Icons.search_rounded,
                                size: 21,
                                color: _isSearching
                                    ? theme.colorScheme.primary
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 1,
                          height: 18,
                          color: Colors.white.withValues(alpha: 0.22),
                        ),
                        PopupMenuButton<String>(
                          tooltip: strings.more,
                          padding: EdgeInsets.zero,
                          position: PopupMenuPosition.under,
                          onSelected: (value) =>
                              widget.onMoreSelected(value, allSongs),
                          itemBuilder: (_) => widget.isYtm
                              ? [
                                  PopupMenuItem(
                                    value: 'play_next',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.playlist_play_rounded,
                                            size: 20),
                                        const SizedBox(width: 10),
                                        Text(strings.playlistPlayNextLower),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'add_all_queue',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.queue_music_rounded,
                                            size: 20),
                                        const SizedBox(width: 10),
                                        Text(strings.playlistAddAllToQueue),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'refresh',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.refresh_rounded,
                                            size: 20),
                                        const SizedBox(width: 10),
                                        Text(strings.refresh),
                                      ],
                                    ),
                                  ),
                                ]
                              : [
                                  if (widget.hasSpotifySync)
                                    PopupMenuItem(
                                      value: 'sync_now',
                                      enabled: !widget.isSyncingSpotify,
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.sync_rounded,
                                            size: 20,
                                          ),
                                          const SizedBox(width: 10),
                                          Text(
                                            widget.isSyncingSpotify
                                                ? strings.spotifySyncing
                                                : strings.spotifySyncNow,
                                          ),
                                        ],
                                      ),
                                    ),
                                  PopupMenuItem(
                                    value: 'add_songs',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.playlist_add_rounded,
                                            size: 20),
                                        const SizedBox(width: 10),
                                        Text(strings.playlistAddSongs),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'rename',
                                    child: Row(
                                      children: [
                                        const Icon(
                                            Icons
                                                .drive_file_rename_outline_rounded,
                                            size: 20),
                                        const SizedBox(width: 10),
                                        Text(strings.rename),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Row(
                                      children: [
                                        const Icon(Icons.edit_outlined,
                                            size: 20),
                                        const SizedBox(width: 10),
                                        Text(strings.edit),
                                      ],
                                    ),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.delete_outline_rounded,
                                          size: 20,
                                          color: theme.colorScheme.error,
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          strings.delete,
                                          style: TextStyle(
                                            color: theme.colorScheme.error,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Icon(
                              Icons.more_horiz_rounded,
                              size: 21,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: _isSearching
                    ? Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: _FrostedPillContainer(
                          height: 48,
                          borderRadius: BorderRadius.circular(24),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                size: 19,
                                color: Colors.white.withValues(alpha: 0.78),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: _searchController,
                                  autofocus: true,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                  ),
                                  cursorColor: Colors.white,
                                  decoration: InputDecoration(
                                    isDense: true,
                                    border: InputBorder.none,
                                    hintText: strings.playlistFilterHint,
                                    hintStyle: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.55),
                                      fontSize: 14,
                                    ),
                                  ),
                                  onChanged: (value) {
                                    setState(() => _searchQuery = value);
                                  },
                                ),
                              ),
                              InkWell(
                                onTap: _toggleSearch,
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: Colors.white.withValues(alpha: 0.8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HeroCoverCollage extends StatelessWidget {
  const _HeroCoverCollage({
    required this.coverArtworkPath,
    required this.songs,
    required this.height,
  });

  final String? coverArtworkPath;
  final List<Song> songs;
  final double height;

  @override
  Widget build(BuildContext context) {
    final trackArts = <String>[];
    final seen = <String>{};
    for (final song in songs) {
      final path = song.artworkPath?.trim();
      if (path != null && path.isNotEmpty && seen.add(path)) {
        trackArts.add(path);
        if (trackArts.length == 4) break;
      }
    }

    // Use crisp 2x2 collage when multiple distinct track artworks exist,
    // matching the reference screenshot, or fall back to single cover art.
    if (trackArts.length >= 4) {
      return _build2x2Grid(trackArts);
    }

    final cover = coverArtworkPath?.trim();
    if (cover != null && cover.isNotEmpty) {
      return ArtworkImage(
        artworkPath: cover,
        width: double.infinity,
        height: height,
        fit: BoxFit.cover,
      );
    }

    if (trackArts.length >= 2) {
      final padded = List<String>.generate(
        4,
        (i) => trackArts[i % trackArts.length],
      );
      return _build2x2Grid(padded);
    }

    if (trackArts.length == 1) {
      return ArtworkImage(
        artworkPath: trackArts.first,
        width: double.infinity,
        height: height,
        fit: BoxFit.cover,
      );
    }

    final semantic = AppSemanticColors.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              scheme.primaryContainer.withValues(alpha: 0.35),
              semantic.surfaceElevated,
            ),
            semantic.surfaceBase,
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.queue_music_rounded,
          size: 84,
          color: semantic.textMuted.withValues(alpha: 0.5),
        ),
      ),
    );
  }

  Widget _build2x2Grid(List<String> arts) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileW = constraints.maxWidth / 2;
        final tileH = constraints.maxHeight / 2;
        return Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: ArtworkImage(
                      artworkPath: arts[0],
                      width: tileW,
                      height: tileH,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Expanded(
                    child: ArtworkImage(
                      artworkPath: arts[1],
                      width: tileW,
                      height: tileH,
                      fit: BoxFit.cover,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: ArtworkImage(
                      artworkPath: arts[2],
                      width: tileW,
                      height: tileH,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Expanded(
                    child: ArtworkImage(
                      artworkPath: arts[3],
                      width: tileW,
                      height: tileH,
                      fit: BoxFit.cover,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _FrostedPillContainer extends ConsumerWidget {
  const _FrostedPillContainer({
    required this.child,
    this.height,
    this.borderRadius,
    this.padding,
  });

  final Widget child;
  final double? height;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final radius = borderRadius ?? BorderRadius.circular(21);
    final appearance =
        ref.watch(appearanceSettingsProvider.select((s) => s.value)) ??
            const AppearanceSettings();
    final deviceTier =
        ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
    final fasterGlass = ref.watch(shouldUseFasterGlassProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final spec = GlassContainer.resolveSpec(
      appearance: appearance,
      deviceTier: deviceTier,
      fasterGlass: fasterGlass,
      reduceMotion: reduceMotion,
      isDark: isDark,
    );

    final fillAlpha = spec.useBackdropFilter
        ? (appearance.glassOpacity * 0.9 + 0.12).clamp(0.16, 0.58)
        : (spec.useTonalGlassFallback ? 0.68 : 0.88);

    final container = Container(
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: fillAlpha),
        borderRadius: radius,
        border: Border.all(
          color: Colors.white.withValues(
            alpha: spec.useBackdropFilter ? 0.18 : 0.12,
          ),
          width: 0.9,
        ),
      ),
      child: child,
    );

    if (!spec.useBackdropFilter) {
      return ClipRRect(borderRadius: radius, child: container);
    }

    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: spec.effectiveBlur,
            sigmaY: spec.effectiveBlur,
            tileMode: TileMode.clamp,
          ),
          child: container,
        ),
      ),
    );
  }
}

class _FrostedCircleButton extends ConsumerWidget {
  const _FrostedCircleButton({
    required this.icon,
    required this.onTap,
    this.size = 42,
    this.iconSize = 22,
    this.tooltip,
    this.fillColor,
    this.borderColor,
    this.iconColor = Colors.white,
    this.child,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final String? tooltip;
  final Color? fillColor;
  final Color? borderColor;
  final Color iconColor;
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance =
        ref.watch(appearanceSettingsProvider.select((s) => s.value)) ??
            const AppearanceSettings();
    final deviceTier =
        ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
    final fasterGlass = ref.watch(shouldUseFasterGlassProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final spec = GlassContainer.resolveSpec(
      appearance: appearance,
      deviceTier: deviceTier,
      fasterGlass: fasterGlass,
      reduceMotion: reduceMotion,
      isDark: isDark,
    );

    final fillAlpha = spec.useBackdropFilter
        ? (appearance.glassOpacity * 0.9 + 0.12).clamp(0.16, 0.58)
        : (spec.useTonalGlassFallback ? 0.68 : 0.88);

    final materialChild = Material(
      color: fillColor ?? Colors.black.withValues(alpha: fillAlpha),
      shape: CircleBorder(
        side: BorderSide(
          color: borderColor ??
              Colors.white.withValues(
                alpha: spec.useBackdropFilter ? 0.18 : 0.12,
              ),
          width: 0.9,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: child ??
                Icon(
                  icon,
                  size: iconSize,
                  color: iconColor,
                ),
          ),
        ),
      ),
    );

    final Widget button = spec.useBackdropFilter
        ? RepaintBoundary(
            child: ClipOval(
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: spec.effectiveBlur,
                  sigmaY: spec.effectiveBlur,
                  tileMode: TileMode.clamp,
                ),
                child: materialChild,
              ),
            ),
          )
        : ClipOval(child: materialChild);

    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: button);
    }
    return button;
  }
}

class _TrackListRow extends StatelessWidget {
  const _TrackListRow({
    super.key,
    required this.song,
    required this.isDownloaded,
    required this.isPlaying,
    required this.onBgColor,
    required this.accentColor,
    required this.moreTooltip,
    required this.onTap,
    required this.onMoreTap,
    this.reorderIndex,
  });

  final Song song;
  final bool isDownloaded;
  final bool isPlaying;
  final Color onBgColor;
  final Color accentColor;
  final String moreTooltip;
  final VoidCallback onTap;
  final VoidCallback onMoreTap;
  final int? reorderIndex;

  @override
  Widget build(BuildContext context) {
    final durationText =
        song.duration > 0 ? ' · ${AppUtils.formatDuration(song.duration)}' : '';

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 7, 10, 7),
        child: Row(
          children: [
            ArtworkImage(
              artworkPath: song.artworkPath,
              size: 48,
              borderRadius: BorderRadius.circular(10),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                          color: isPlaying ? accentColor : onBgColor,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (isDownloaded) ...[
                        Container(
                          width: 15,
                          height: 15,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accentColor,
                          ),
                          child: Icon(
                            Icons.arrow_downward_rounded,
                            size: 10,
                            color: Theme.of(context).colorScheme.onPrimary,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          '${song.artist}$durationText',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.bodySmall?.copyWith(
                                    color: onBgColor.withValues(alpha: 0.62),
                                    fontSize: 13,
                                  ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (reorderIndex != null)
              ReorderableDragStartListener(
                index: reorderIndex!,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 8,
                  ),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: onBgColor.withValues(alpha: 0.55),
                    size: 20,
                  ),
                ),
              ),
            IconButton(
              icon: Icon(
                Icons.more_horiz_rounded,
                color: onBgColor.withValues(alpha: 0.65),
                size: 22,
              ),
              tooltip: moreTooltip,
              onPressed: onMoreTap,
            ),
          ],
        ),
      ),
    );
  }
}
