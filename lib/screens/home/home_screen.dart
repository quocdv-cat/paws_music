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
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/ytm_feed_widgets.dart';
import '../playlists/playlist_detail_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with WidgetsBindingObserver {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final ScrollController _scrollController = ScrollController();
  double _lastScrollOffset = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(playbackTrackerProvider);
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
      unawaited(ref.read(ytmHomeFeedProvider.notifier).syncIfStale());
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final pixels = pos.pixels;

    if (!_isTestEnv && pixels >= pos.maxScrollExtent - 420) {
      unawaited(ref.read(ytmHomeFeedProvider.notifier).loadMore());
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
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => YtmPlaylistDetailScreen(playlist: playlist),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(homeScrollToTopSignalProvider, (prev, next) {
      if (prev != next && _scrollController.hasClients) {
        unawaited(
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    });

    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final feedAsync = ref.watch(ytmHomeFeedProvider);
    final localDataAsync = ref.watch(homeScreenDataProvider);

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
        onRefresh: () async {
          ref.invalidate(homeScreenDataProvider);
          await ref.read(ytmHomeFeedProvider.notifier).refresh(force: true);
        },
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: PinnedBrandHeaderDelegate(
                topPadding: topPad,
                backgroundColor: bgColor,
                appTitle: strings.appTitle,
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
                      ref.read(ytmHomeFeedProvider.notifier).selectChip(chip),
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
                      ? 'Không thể đồng bộ YouTube Music'
                      : 'Unable to Sync YouTube Music',
                  message: formatYtmFeedError(feedAsync.error, isVi: isVi),
                  retryLabel: strings.retry,
                  onRetry: () => ref.invalidate(ytmHomeFeedProvider),
                ),
              )
            else if (shelves.isEmpty)
              ..._buildOfflineOrTestFallbackSlivers(
                localDataAsync.asData?.value,
                strings,
                semantic,
              )
            else
              SliverList.builder(
                itemCount: shelves.length,
                itemBuilder: (context, index) => buildYtmFeedShelf(
                  shelf: shelves[index],
                  onSongTap: _playSongAndOpenPlayer,
                  onPlaylistTap: _openPlaylistDetail,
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

  List<Widget> _buildOfflineOrTestFallbackSlivers(
    HomeScreenData? localData,
    AppStrings strings,
    AppSemanticColors semantic,
  ) {
    final recentlyAdded = localData?.recentlyAdded ?? const <Song>[];
    if (recentlyAdded.isNotEmpty) {
      final fallbackShelf = YtmHomeShelf(
        id: 'local_fallback',
        title: strings.onThisDevice,
        layout: YtmHomeShelfLayout.cardCarousel,
        items: recentlyAdded
            .take(16)
            .map(
              (s) => YtmHomeItem(
                id: s.id,
                title: s.title,
                subtitle: s.artist,
                thumbnailUrl: s.artworkPath,
                type: YtmHomeItemType.song,
                song: s,
              ),
            )
            .toList(growable: false),
      );
      return [
        SliverToBoxAdapter(
          child: buildYtmFeedShelf(
            shelf: fallbackShelf,
            onSongTap: _playSongAndOpenPlayer,
            onPlaylistTap: _openPlaylistDetail,
          ),
        ),
      ];
    }

    return [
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
                    Icons.music_note_rounded,
                    size: 40,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    strings.homeSubtitle,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: semantic.textPrimary,
                        ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (!_isTestEnv)
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: () =>
                              ref.read(ytmHomeFeedProvider.notifier).refresh(),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(strings.retry),
                        ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        onPressed: () => context.go(AppRoutes.library),
                        icon: const Icon(Icons.library_music_outlined),
                        label: Text(strings.scanLocalMusic),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ];
  }
}
