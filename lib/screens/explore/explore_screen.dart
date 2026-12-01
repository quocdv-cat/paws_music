import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/youtube/youtube_auth_service.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen> {
  final Set<String> _downloadingIds = {};
  bool _signingIn = false;

  Future<void> _signInWithWebView() async {
    if (_signingIn) return;
    setState(() => _signingIn = true);
    try {
      final session =
          await ref.read(ytmAccountProvider.notifier).signInWithWebView();
      if (!mounted) return;
      if (session != null) {
        final name = session.accountName ?? 'YouTube Music';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Signed in as $name')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) {
        setState(() => _signingIn = false);
      }
    }
  }

  Future<void> _showImportCookieDialog() async {
    final controller = TextEditingController();
    final strings = ref.read(appStringsProvider);

    final imported = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.ytmSignInWithCookie),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Paste the Cookie header from music.youtube.com (must contain SAPISID).',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 4,
              minLines: 2,
              decoration: const InputDecoration(
                hintText: 'SAPISID=...; __Secure-3PAPISID=...;',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () async {
              try {
                await ref
                    .read(ytmAccountProvider.notifier)
                    .signInWithCookie(controller.text);
                if (ctx.mounted) Navigator.pop(ctx, true);
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text('$e')),
                  );
                }
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (imported == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('YouTube Music cookie imported')),
      );
    }
  }

  Future<void> _showAccountSheet(YouTubeAccountSession session) async {
    final strings = ref.read(appStringsProvider);

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: _AccountAvatar(session: session, radius: 22),
                title: Text(
                  session.accountName ?? 'YouTube Music',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  session.accountHandle ?? strings.ytmSignedInAs,
                ),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.refresh_rounded),
                title: const Text('Refresh YouTube Music Library'),
                onTap: () {
                  Navigator.pop(ctx);
                  ref.read(ytmAccountProvider.notifier).refreshProfile();
                  ref.invalidate(ytmLikedSongsProvider);
                  ref.invalidate(ytmUserPlaylistsProvider);
                  ref.invalidate(ytmPersonalizedHomeProvider);
                },
              ),
              ListTile(
                leading: const Icon(Icons.cookie_outlined),
                title: Text(strings.ytmSignInWithCookie),
                onTap: () {
                  Navigator.pop(ctx);
                  _showImportCookieDialog();
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.logout_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(
                  strings.ytmSignOut,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                onTap: () async {
                  Navigator.pop(ctx);
                  await ref.read(ytmAccountProvider.notifier).signOut();
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Signed out of YouTube Music')),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _downloadSong(Song song) async {
    if (_downloadingIds.contains(song.id)) return;
    setState(() => _downloadingIds.add(song.id));

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Downloading "${song.title}"...')),
      );
    }

    try {
      final localSong =
          await ref.read(youtubeBackendProvider).downloadToLocal(song);
      await ref.read(songRepositoryProvider).upsertSongs([localSong]);
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(homeScreenDataProvider);
      ref.invalidate(storageStatsProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded "${song.title}" to Library')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingIds.remove(song.id));
      }
    }
  }

  Future<void> _startRadio(Song song) async {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    await playerSvc.setQueue([song], startIndex: 0);
    await playerSvc.play();

    try {
      final related =
          await ref.read(youtubeBackendProvider).getRelatedTracks(videoId);
      for (final track in related) {
        await playerSvc.addToQueue(track);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Radio started with ${related.length + 1} tracks'),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _addToPlaylist(Song song) async {
    await ref.read(songRepositoryProvider).upsertSongs([song]);
    if (!mounted) return;

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final playlistsAsync = ref.watch(playlistsProvider);
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Add to Playlist',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: playlistsAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                    error: (e, _) => Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Error: $e'),
                    ),
                    data: (playlists) {
                      if (playlists.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'No local playlists yet. Create one in Playlists tab.',
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        itemCount: playlists.length,
                        itemBuilder: (_, idx) {
                          final pl = playlists[idx];
                          return ListTile(
                            leading: const Icon(Icons.playlist_play_rounded),
                            title: Text(pl.name),
                            onTap: () async {
                              await ref
                                  .read(playlistRepositoryProvider)
                                  .addSongToPlaylist(pl.id, song.id);
                              ref.invalidate(playlistWithSongsProvider(pl.id));
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Added to "${pl.name}"'),
                                  ),
                                );
                              }
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _playQueue(
    List<Song> songs,
    int index, {
    bool shuffle = false,
  }) async {
    if (songs.isEmpty) return;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final queue = shuffle ? (List<Song>.from(songs)..shuffle()) : songs;
    await playerSvc.setQueue(queue, startIndex: shuffle ? 0 : index);
    await playerSvc.play();
    if (mounted) {
      context.push(AppRoutes.player);
    }
  }

  Future<void> _handleTrackAction(
    String action,
    List<Song> queue,
    int index,
  ) async {
    final song = queue[index];
    final playerSvc = ref.read(audioPlayerServiceProvider);
    switch (action) {
      case 'play':
        await _playQueue(queue, index);
      case 'next':
        await playerSvc.addNext(song);
      case 'queue':
        await playerSvc.addToQueue(song);
      case 'radio':
        await _startRadio(song);
      case 'download':
        await _downloadSong(song);
      case 'playlist':
        await _addToPlaylist(song);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final account = ref.watch(ytmAccountProvider).asData?.value;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(strings.tabYouTubeMusic),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: account != null
                  ? ActionChip(
                      avatar: _AccountAvatar(session: account, radius: 12),
                      label: Text(
                        account.accountName ?? 'Account',
                        overflow: TextOverflow.ellipsis,
                      ),
                      onPressed: () => _showAccountSheet(account),
                    )
                  : TextButton.icon(
                      onPressed: _signingIn ? null : _signInWithWebView,
                      icon: _signingIn
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login_rounded, size: 18),
                      label: Text(strings.ytmSignIn.split(' ').first),
                    ),
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(
                icon: const Icon(Icons.explore_outlined),
                text: strings.tabDiscover,
              ),
              Tab(
                icon: const Icon(Icons.library_music_outlined),
                text: strings.tabYtmLibrary,
              ),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _YtmDiscoverTab(
              downloadingIds: _downloadingIds,
              onPlayTrack: (songs, index) => _playQueue(songs, index),
              onTrackAction: _handleTrackAction,
            ),
            _YtmLibraryTab(
              signingIn: _signingIn,
              downloadingIds: _downloadingIds,
              onSignIn: _signInWithWebView,
              onImportCookie: _showImportCookieDialog,
              onShowAccountSheet: _showAccountSheet,
              onPlayQueue: _playQueue,
              onTrackAction: _handleTrackAction,
            ),
          ],
        ),
      ),
    );
  }
}

class _YtmDiscoverTab extends ConsumerStatefulWidget {
  const _YtmDiscoverTab({
    required this.downloadingIds,
    required this.onPlayTrack,
    required this.onTrackAction,
  });

  final Set<String> downloadingIds;
  final Future<void> Function(List<Song> songs, int index) onPlayTrack;
  final Future<void> Function(String action, List<Song> queue, int index)
      onTrackAction;

  @override
  ConsumerState<_YtmDiscoverTab> createState() => _YtmDiscoverTabState();
}

class _YtmDiscoverTabState extends ConsumerState<_YtmDiscoverTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchSubmitted(String value) {
    _debounce?.cancel();
    ref.read(ytmSearchQueryProvider.notifier).setQuery(value.trim());
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 550), () {
      if (mounted) {
        ref.read(ytmSearchQueryProvider.notifier).setQuery(value.trim());
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final strings = ref.watch(appStringsProvider);
    final selectedCategory = ref.watch(ytmCategoryProvider);
    final query = ref.watch(ytmSearchQueryProvider);
    final tracksAsync = ref.watch(ytmTracksProvider);
    final account = ref.watch(ytmAccountProvider).asData?.value;

    final categories = <String>[
      if (account != null && account.isValid) 'For You',
      ...YouTubeMusicService.quickPickQueries.keys,
    ];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: _onSearchChanged,
            onSubmitted: _onSearchSubmitted,
            decoration: InputDecoration(
              hintText: strings.ytmSearchHint,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchSubmitted('');
                        setState(() {});
                      },
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              isDense: true,
            ),
          ),
        ),
        if (query.isEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: categories.map((cat) {
                final selected = selectedCategory == cat;
                final label = cat == 'For You' ? strings.ytmForYou : cat;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(label),
                    selected: selected,
                    onSelected: (_) {
                      ref.read(ytmCategoryProvider.notifier).setCategory(cat);
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        Expanded(
          child: tracksAsync.when(
            loading: () => const SongListSkeleton(itemCount: 7),
            error: (e, _) => ErrorStateView(
              title: 'YouTube Music Error',
              message: e.toString(),
              onRetry: () => ref.invalidate(ytmTracksProvider),
            ),
            data: (songs) {
              if (songs.isEmpty) {
                return const EmptyStateView(
                  icon: Icons.music_off_rounded,
                  title: 'No Results',
                  message: 'Try another search query on YouTube Music.',
                );
              }
              return RefreshIndicator(
                onRefresh: () async => ref.invalidate(ytmTracksProvider),
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 80),
                  itemCount: songs.length,
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    return _YtmTrackTile(
                      song: song,
                      isDownloading: widget.downloadingIds.contains(song.id),
                      onTap: () => widget.onPlayTrack(songs, index),
                      onAction: (action) =>
                          widget.onTrackAction(action, songs, index),
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _YtmLibraryTab extends ConsumerWidget {
  const _YtmLibraryTab({
    required this.signingIn,
    required this.downloadingIds,
    required this.onSignIn,
    required this.onImportCookie,
    required this.onShowAccountSheet,
    required this.onPlayQueue,
    required this.onTrackAction,
  });

  final bool signingIn;
  final Set<String> downloadingIds;
  final VoidCallback onSignIn;
  final VoidCallback onImportCookie;
  final Future<void> Function(YouTubeAccountSession session) onShowAccountSheet;
  final Future<void> Function(
    List<Song> songs,
    int index, {
    bool shuffle,
  }) onPlayQueue;
  final Future<void> Function(String action, List<Song> queue, int index)
      onTrackAction;

  void _openAllLikedSongs(
    BuildContext context,
    List<Song> songs,
    String title,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.78,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        expand: false,
        builder: (_, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '$title (${songs.length})',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Shuffle',
                    icon: const Icon(Icons.shuffle_rounded),
                    onPressed: () {
                      Navigator.pop(ctx);
                      onPlayQueue(songs, 0, shuffle: true);
                    },
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      onPlayQueue(songs, 0);
                    },
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Play All'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: songs.length,
                itemBuilder: (_, idx) => _YtmTrackTile(
                  song: songs[idx],
                  isDownloading: downloadingIds.contains(songs[idx].id),
                  onTap: () {
                    Navigator.pop(ctx);
                    onPlayQueue(songs, idx);
                  },
                  onAction: (action) => onTrackAction(action, songs, idx),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openPlaylistSheet(BuildContext context, YtmPlaylistInfo playlist) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _YtmPlaylistSheet(
        playlist: playlist,
        downloadingIds: downloadingIds,
        onPlayQueue: (songs, index, {shuffle = false}) {
          Navigator.pop(ctx);
          return onPlayQueue(songs, index, shuffle: shuffle);
        },
        onTrackAction: onTrackAction,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final accountAsync = ref.watch(ytmAccountProvider);
    final session = accountAsync.asData?.value;

    if (accountAsync.isLoading) {
      return const SongListSkeleton(itemCount: 5);
    }

    if (session == null || !session.isValid) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 32,
                    backgroundColor:
                        Theme.of(context).colorScheme.primaryContainer,
                    child: Icon(
                      Icons.play_circle_fill_rounded,
                      size: 36,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    strings.ytmSignIn,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    strings.ytmSignInSubtitle,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: signingIn ? null : onSignIn,
                    icon: signingIn
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.login_rounded),
                    label: Text(strings.ytmSignIn),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: onImportCookie,
                    icon: const Icon(Icons.cookie_outlined, size: 18),
                    label: Text(strings.ytmSignInWithCookie),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final likedAsync = ref.watch(ytmLikedSongsProvider);
    final playlistsAsync = ref.watch(ytmUserPlaylistsProvider);

    return RefreshIndicator(
      onRefresh: () async {
        await ref.read(ytmAccountProvider.notifier).refreshProfile();
        ref.invalidate(ytmLikedSongsProvider);
        ref.invalidate(ytmUserPlaylistsProvider);
      },
      child: ListView(
        padding: const EdgeInsets.fromLTRB(0, 12, 0, 88),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Card(
              child: ListTile(
                leading: _AccountAvatar(session: session, radius: 22),
                title: Text(
                  session.accountName ?? 'YouTube Music',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  session.accountHandle ?? strings.ytmSignedInAs,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  tooltip: strings.ytmSignOut,
                  icon: const Icon(Icons.manage_accounts_outlined),
                  onPressed: () => onShowAccountSheet(session),
                ),
                onTap: () => onShowAccountSheet(session),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Liked Songs Section
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    strings.ytmLikedSongs,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                if (likedAsync.asData?.value.isNotEmpty ?? false) ...[
                  IconButton(
                    tooltip: 'Shuffle',
                    icon: const Icon(Icons.shuffle_rounded, size: 20),
                    onPressed: () => onPlayQueue(
                      likedAsync.asData!.value,
                      0,
                      shuffle: true,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => onPlayQueue(likedAsync.asData!.value, 0),
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('Play'),
                  ),
                ],
              ],
            ),
          ),
          likedAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: LinearProgressIndicator(),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: ErrorStateView(
                title: 'Unable to load Liked Songs',
                message: e.toString(),
                onRetry: () => ref.invalidate(ytmLikedSongsProvider),
              ),
            ),
            data: (songs) {
              if (songs.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text('No liked songs found on this YouTube Music account.'),
                );
              }
              final previewCount = songs.length > 6 ? 6 : songs.length;
              return Column(
                children: [
                  for (var i = 0; i < previewCount; i++)
                    _YtmTrackTile(
                      song: songs[i],
                      isDownloading: downloadingIds.contains(songs[i].id),
                      onTap: () => onPlayQueue(songs, i),
                      onAction: (action) => onTrackAction(action, songs, i),
                    ),
                  if (songs.length > previewCount)
                    TextButton(
                      onPressed: () =>
                          _openAllLikedSongs(context, songs, strings.ytmLikedSongs),
                      child: Text('See all (${songs.length})'),
                    ),
                ],
              );
            },
          ),
          const Divider(height: 28),

          // Personal Playlists Section
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Text(
              strings.ytmYourPlaylists,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
          ),
          playlistsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: LinearProgressIndicator(),
            ),
            error: (e, _) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: ErrorStateView(
                title: 'Unable to load Playlists',
                message: e.toString(),
                onRetry: () => ref.invalidate(ytmUserPlaylistsProvider),
              ),
            ),
            data: (playlists) {
              if (playlists.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text('No personal YouTube Music playlists found.'),
                );
              }
              return Column(
                children: playlists.map((pl) {
                  return ListTile(
                    leading: ArtworkImage(
                      artworkPath: pl.thumbnailUrl,
                      size: 52,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    title: Text(
                      pl.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      pl.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _openPlaylistSheet(context, pl),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _YtmPlaylistSheet extends ConsumerWidget {
  const _YtmPlaylistSheet({
    required this.playlist,
    required this.downloadingIds,
    required this.onPlayQueue,
    required this.onTrackAction,
  });

  final YtmPlaylistInfo playlist;
  final Set<String> downloadingIds;
  final Future<void> Function(
    List<Song> songs,
    int index, {
    bool shuffle,
  }) onPlayQueue;
  final Future<void> Function(String action, List<Song> queue, int index)
      onTrackAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracksAsync = ref.watch(ytmPlaylistTracksProvider(playlist.browseId));

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollController) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
              child: Row(
                children: [
                  ArtworkImage(
                    artworkPath: playlist.thumbnailUrl,
                    size: 48,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          playlist.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                        ),
                        Text(
                          playlist.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (tracksAsync.asData?.value.isNotEmpty ?? false) ...[
                    IconButton(
                      tooltip: 'Shuffle',
                      icon: const Icon(Icons.shuffle_rounded),
                      onPressed: () => onPlayQueue(
                        tracksAsync.asData!.value,
                        0,
                        shuffle: true,
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () =>
                          onPlayQueue(tracksAsync.asData!.value, 0),
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('Play'),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: tracksAsync.when(
                loading: () => const SongListSkeleton(itemCount: 6),
                error: (e, _) => ErrorStateView(
                  title: 'Unable to load tracks',
                  message: e.toString(),
                  onRetry: () => ref.invalidate(
                    ytmPlaylistTracksProvider(playlist.browseId),
                  ),
                ),
                data: (songs) {
                  if (songs.isEmpty) {
                    return const EmptyStateView(
                      icon: Icons.queue_music_rounded,
                      title: 'Empty Playlist',
                      message: 'No playable tracks were returned for this playlist.',
                    );
                  }
                  return ListView.builder(
                    controller: scrollController,
                    itemCount: songs.length,
                    itemBuilder: (_, idx) => _YtmTrackTile(
                      song: songs[idx],
                      isDownloading: downloadingIds.contains(songs[idx].id),
                      onTap: () => onPlayQueue(songs, idx),
                      onAction: (action) => onTrackAction(action, songs, idx),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _YtmTrackTile extends ConsumerWidget {
  const _YtmTrackTile({
    required this.song,
    required this.isDownloading,
    required this.onTap,
    required this.onAction,
  });

  final Song song;
  final bool isDownloading;
  final VoidCallback onTap;
  final Future<void> Function(String action) onAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);
    final durationLabel = song.duration > 0
        ? ' • ${AppUtils.formatDuration(song.duration)}'
        : '';

    return ListTile(
      leading: ArtworkImage(
        artworkPath: song.artworkPath,
        size: 52,
        borderRadius: BorderRadius.circular(8),
      ),
      title: Text(
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${song.artist}$durationLabel',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: isDownloading
          ? const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : PopupMenuButton<String>(
              onSelected: onAction,
              itemBuilder: (ctx) => [
                PopupMenuItem(value: 'play', child: Text(strings.playNow)),
                PopupMenuItem(value: 'next', child: Text(strings.playNext)),
                PopupMenuItem(value: 'queue', child: Text(strings.addToQueue)),
                PopupMenuItem(value: 'radio', child: Text(strings.startRadio)),
                PopupMenuItem(
                  value: 'download',
                  child: Text(strings.downloadLocal),
                ),
                PopupMenuItem(
                  value: 'playlist',
                  child: Text(strings.addToPlaylist),
                ),
              ],
            ),
      onTap: onTap,
    );
  }
}

class _AccountAvatar extends StatelessWidget {
  const _AccountAvatar({
    required this.session,
    required this.radius,
  });

  final YouTubeAccountSession session;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final url = session.avatarUrl;
    if (url != null && url.isNotEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundImage: NetworkImage(url),
        onBackgroundImageError: (_, _) {},
      );
    }
    return CircleAvatar(
      radius: radius,
      child: Icon(Icons.person_rounded, size: radius),
    );
  }
}
