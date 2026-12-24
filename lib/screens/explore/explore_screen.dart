import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/download_progress_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/ytm_feed_widgets.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});

  @override
  ConsumerState<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends ConsumerState<ExploreScreen>
    with WidgetsBindingObserver {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final ScrollController _scrollController = ScrollController();
  final Set<String> _downloadingIds = {};
  double _lastScrollOffset = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isTestEnv) {
      unawaited(
        ref
            .read(ytmNewFeedProvider.notifier)
            .syncIfStale(maxAge: const Duration(minutes: 10)),
      );
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final pixels = pos.pixels;

    if (!_isTestEnv && pixels >= pos.maxScrollExtent - 420) {
      unawaited(ref.read(ytmNewFeedProvider.notifier).loadMore());
    }

    final navCollapsed = ref.read(shellNavCollapsedProvider);
    if (pixels <= 40) {
      if (navCollapsed) {
        ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
      }
    } else if (pixels > 120 && pixels - _lastScrollOffset > 12) {
      if (!navCollapsed) {
        ref.read(shellNavCollapsedProvider.notifier).setCollapsed(true);
      }
    } else if (_lastScrollOffset - pixels > 24 && navCollapsed) {
      ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
    }
    _lastScrollOffset = pixels;
  }

  void _playSongAndOpenPlayer(Song song, List<Song> queue) {
    HapticFeedback.lightImpact();
    final playerService = ref.read(audioPlayerServiceProvider);
    final startIndex = queue.indexWhere((s) => s.id == song.id);
    unawaited(
      playerService.playQueue(
        queue,
        startIndex: startIndex >= 0 ? startIndex : 0,
      ),
    );
    context.push(AppRoutes.player);
  }

  void _openPlaylistDetail(YtmPlaylistInfo playlist) {
    HapticFeedback.lightImpact();
    context.push(AppRoutes.ytmPlaylist, extra: playlist);
  }

  Future<void> _downloadSong(Song song) async {
    if (_downloadingIds.contains(song.id)) return;
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final progressNotifier = ref.read(downloadProgressProvider.notifier);
    setState(() => _downloadingIds.add(song.id));
    progressNotifier.startDownload(song.id, song.title);

    try {
      final quality = ref.read(audioPlayerServiceProvider).streamQuality;
      final localSong = await ref.read(youtubeBackendProvider).downloadToLocal(
            song,
            quality: quality,
            onProgress: (progress) {
              progressNotifier.updateProgress(song.id, progress);
            },
          );
      await ref.read(songRepositoryProvider).upsertSongs([localSong]);
      invalidateLibrarySongLists(ref);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(homeScreenDataProvider);
      ref.invalidate(storageStatsProvider);
      progressNotifier.completeDownload(song.id);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isVi
                  ? 'Đã tải "${song.title}" vào Thư viện'
                  : 'Downloaded "${song.title}" to Library',
            ),
          ),
        );
      }
    } catch (e) {
      final errMsg = formatYtmFeedError(e, isVi: isVi);
      progressNotifier.failDownload(song.id, errMsg);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(errMsg)),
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
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    await playerSvc.playQueue([song], startIndex: 0);

    try {
      final related =
          await ref.read(youtubeBackendProvider).getRelatedTracks(videoId);
      for (final track in related) {
        await playerSvc.addToQueue(track);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isVi
                  ? 'Đã tạo Radio với ${related.length + 1} bài hát'
                  : 'Radio started with ${related.length + 1} tracks',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(formatYtmFeedError(e, isVi: isVi))),
        );
      }
    }
  }

  Future<void> _addToPlaylist(Song song) async {
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final strings = ref.read(appStringsProvider);
    await ref.read(songRepositoryProvider).upsertSongs([song]);
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final playlistsAsync = ref.watch(playlistsProvider);
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    strings.addToPlaylist,
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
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
                      child: Text(formatYtmFeedError(e, isVi: isVi)),
                    ),
                    data: (playlists) {
                      if (playlists.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            isVi
                                ? 'Chưa có playlist trên máy. Hãy tạo trong tab Thư viện.'
                                : 'No local playlists yet. Create one in Library tab.',
                          ),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        itemCount: playlists.length,
                        itemBuilder: (_, idx) {
                          final pl = playlists[idx];
                          return ListTile(
                            minTileHeight: 52,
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
                                    content: Text(
                                      isVi
                                          ? 'Đã thêm vào "${pl.name}"'
                                          : 'Added to "${pl.name}"',
                                    ),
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

  Future<void> _showTrackActionSheet(Song song, List<Song> queue) async {
    final strings = ref.read(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final startIndex = queue.indexWhere((s) => s.id == song.id);

    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: ArtworkImage(
                  artworkPath: song.artworkPath,
                  size: 48,
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(height: 1),
              ListTile(
                minTileHeight: 48,
                leading: const Icon(Icons.play_arrow_rounded),
                title: Text(strings.playNow),
                onTap: () {
                  Navigator.pop(ctx);
                  _playSongAndOpenPlayer(
                    startIndex >= 0 ? queue[startIndex] : song,
                    queue,
                  );
                },
              ),
              ListTile(
                minTileHeight: 48,
                leading: const Icon(Icons.playlist_play_rounded),
                title: Text(strings.playNext),
                onTap: () {
                  Navigator.pop(ctx);
                  playerSvc.addNext(song);
                },
              ),
              ListTile(
                minTileHeight: 48,
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(strings.addToQueue),
                onTap: () {
                  Navigator.pop(ctx);
                  playerSvc.addToQueue(song);
                },
              ),
              ListTile(
                minTileHeight: 48,
                leading: const Icon(Icons.radio_rounded),
                title: Text(strings.startRadio),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_startRadio(song));
                },
              ),
              ListTile(
                minTileHeight: 48,
                leading: _downloadingIds.contains(song.id)
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded),
                title: Text(strings.downloadLocal),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_downloadSong(song));
                },
              ),
              ListTile(
                minTileHeight: 48,
                leading: const Icon(Icons.playlist_add_rounded),
                title: Text(strings.addToPlaylist),
                onTap: () {
                  Navigator.pop(ctx);
                  unawaited(_addToPlaylist(song));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final feedAsync = ref.watch(ytmNewFeedProvider);

    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final bgColor = semantic.surfaceBase;
    final topPad = MediaQuery.paddingOf(context).top;

    final feed = feedAsync.asData?.value;
    final shelves = feed?.shelves ?? const <YtmHomeShelf>[];
    final chips = feed?.chips ?? const <YtmHomeChip>[];
    final isInitialLoading = feedAsync.isLoading && feed == null;
    final isRefreshing = feed?.isRefreshing ?? false;

    return Scaffold(
      backgroundColor: bgColor,
      body: RefreshIndicator(
        color: theme.colorScheme.primary,
        backgroundColor: semantic.surfaceElevated,
        onRefresh: () =>
            ref.read(ytmNewFeedProvider.notifier).refresh(force: true),
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: PinnedBrandHeaderDelegate(
                topPadding: topPad,
                backgroundColor: bgColor,
                appTitle: strings.navNew,
                uppercaseTitle: false,
                ytmAccount: ytmAccount,
                initials: ytmInitialsFromName(ytmAccount?.accountName),
                notSignedInLabel: strings.notSignedIn,
                signedInAsLabel: strings.ytmSignedInAs,
                settingsLabel: strings.settingsTitle,
                onAccountTap: () => showYtmAccountQuickSheet(
                  context,
                  session: ytmAccount,
                  strings: strings,
                ),
                onProfileTap: () {
                  HapticFeedback.lightImpact();
                  context.push(AppRoutes.settings);
                },
              ),
            ),
            if (isInitialLoading || chips.isNotEmpty)
              SliverToBoxAdapter(
                child: HomeMoodChipsBar(
                  chips: chips,
                  isLoading: isInitialLoading,
                  onChipTap: (chip) {
                    HapticFeedback.selectionClick();
                    unawaited(
                      ref.read(ytmNewFeedProvider.notifier).selectChip(chip),
                    );
                  },
                ),
              ),
            if (isRefreshing)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            if (isInitialLoading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: SongListSkeleton(itemCount: 6),
                ),
              )
            else if (feedAsync.hasError && shelves.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: ErrorStateView(
                  title: isVi
                      ? 'Không thể tải Bản phát hành mới'
                      : 'Unable to Load New Releases',
                  message: formatYtmFeedError(feedAsync.error, isVi: isVi),
                  retryLabel: strings.retry,
                  onRetry: () => ref.invalidate(ytmNewFeedProvider),
                ),
              )
            else if (shelves.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
                  child: Card(
                    color: semantic.surfaceElevated,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Icon(
                            Icons.new_releases_outlined,
                            size: 40,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            strings.albumsAndSingles,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: semantic.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            isVi
                                ? 'Chưa có kệ phát hành mới. Kéo xuống để đồng bộ với YouTube Music.'
                                : 'No new release shelves loaded yet. Pull down to sync with YouTube Music.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: semantic.textSecondary,
                            ),
                          ),
                          if (!_isTestEnv) ...[
                            const SizedBox(height: 14),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 48),
                              ),
                              onPressed: () => ref
                                  .read(ytmNewFeedProvider.notifier)
                                  .refresh(force: true),
                              icon: const Icon(Icons.refresh_rounded),
                              label: Text(strings.retry),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverList.builder(
                itemCount: shelves.length,
                itemBuilder: (context, index) => buildYtmFeedShelf(
                  shelf: shelves[index],
                  onSongTap: _playSongAndOpenPlayer,
                  onPlaylistTap: _openPlaylistDetail,
                  onSongLongPress: _showTrackActionSheet,
                  onMoreTap: _showTrackActionSheet,
                ),
              ),
            if (feed?.isLoadingMore == true)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(
              child: SizedBox(height: kYtmFeedBottomClearance),
            ),
          ],
        ),
      ),
    );
  }
}
