import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/youtube/youtube_auth_service.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../playlists/playlist_detail_screen.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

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

  String _initialsFromName(String? name) {
    if (name == null || name.trim().isEmpty) return 'P';
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Future<void> _openYtmAccountQuickSheet(
    YouTubeAccountSession? session,
    AppStrings strings,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.ytmAccountSection,
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 12),
              if (session != null && session.isValid) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _ProfileAvatar(
                    session: session,
                    initials: _initialsFromName(session.accountName),
                    size: 46,
                  ),
                  title: Text(
                    session.accountName ?? 'YouTube Music',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(session.accountHandle ?? strings.ytmSignedInAs),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          context.go(AppRoutes.explore);
                        },
                        icon: const Icon(Icons.library_music_outlined),
                        label: Text(strings.tabYtmLibrary),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await ref.read(ytmAccountProvider.notifier).signOut();
                        },
                        icon: const Icon(Icons.logout_rounded),
                        label: Text(strings.ytmSignOut),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  strings.ytmSignInSubtitle,
                  style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      try {
                        await ref
                            .read(ytmAccountProvider.notifier)
                            .signInWithWebView();
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('$e')),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.login_rounded),
                    label: Text(strings.ytmSignIn),
                  ),
                ),
              ],
            ],
          ),
        ),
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
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final feedAsync = ref.watch(ytmHomeFeedProvider);
    final localDataAsync = ref.watch(homeScreenDataProvider);

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? Colors.black : theme.scaffoldBackgroundColor;
    final topPad = MediaQuery.paddingOf(context).top;

    final feed = feedAsync.asData?.value;
    final shelves = feed?.shelves ?? const <YtmHomeShelf>[];
    final chips = feed?.chips ?? const <YtmHomeChip>[];
    final isInitialLoading = feedAsync.isLoading && feed == null;
    final isRefreshing = feed?.isRefreshing ?? false;

    return Scaffold(
      backgroundColor: bgColor,
      body: RefreshIndicator(
        color: isDark ? Colors.white : theme.colorScheme.primary,
        backgroundColor: isDark ? const Color(0xFF1E1E22) : theme.colorScheme.surface,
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
              delegate: _PinnedBrandHeaderDelegate(
                topPadding: topPad,
                backgroundColor: bgColor,
                isDark: isDark,
                appTitle: strings.appTitle,
                ytmAccount: ytmAccount,
                initials: _initialsFromName(ytmAccount?.accountName),
                notSignedInLabel: strings.notSignedIn,
                signedInAsLabel: strings.ytmSignedInAs,
                settingsLabel: strings.settingsTitle,
                onAccountTap: () => _openYtmAccountQuickSheet(ytmAccount, strings),
                onProfileTap: () {
                  HapticFeedback.lightImpact();
                  context.push(AppRoutes.settings);
                },
              ),
            ),
            if (isInitialLoading || chips.isNotEmpty)
              SliverToBoxAdapter(
                child: _HomeMoodChipsBar(
                  chips: chips,
                  isLoading: isInitialLoading,
                  isDark: isDark,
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
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.72)
                        : theme.colorScheme.primary,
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
                  title: strings.language == AppLanguage.vi
                      ? 'Không thể đồng bộ YouTube Music'
                      : 'Unable to Sync YouTube Music',
                  message: feedAsync.error.toString(),
                  onRetry: () => ref.invalidate(ytmHomeFeedProvider),
                ),
              )
            else if (shelves.isEmpty)
              ..._buildOfflineOrTestFallbackSlivers(
                localDataAsync.asData?.value,
                strings,
                isDark,
              )
            else
              SliverList.builder(
                itemCount: shelves.length,
                itemBuilder: (context, index) => _buildShelf(
                  shelves[index],
                  isDark,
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
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.65)
                            : theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
            const SliverToBoxAdapter(
              child: SizedBox(height: 156),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildOfflineOrTestFallbackSlivers(
    HomeScreenData? localData,
    AppStrings strings,
    bool isDark,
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
          child: _buildShelf(fallbackShelf, isDark),
        ),
      ];
    }

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 28, 16, 0),
          child: Card(
            color: isDark ? const Color(0xFF141418) : null,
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
                          onPressed: () =>
                              ref.read(ytmHomeFeedProvider.notifier).refresh(),
                          icon: const Icon(Icons.refresh_rounded),
                          label: Text(
                            strings.language == AppLanguage.vi
                                ? 'Thử lại'
                                : 'Retry',
                          ),
                        ),
                      OutlinedButton.icon(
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

  Widget _buildShelf(YtmHomeShelf shelf, bool isDark) {
    switch (shelf.layout) {
      case YtmHomeShelfLayout.quickPicksColumns:
        return _YtmQuickPicksSection(
          shelf: shelf,
          isDark: isDark,
          onSongTap: _playSongAndOpenPlayer,
        );
      case YtmHomeShelfLayout.mixedSongsAndCards:
        final songs = shelf.items
            .where((i) => i.type == YtmHomeItemType.song && i.song != null)
            .toList(growable: false);
        final cards = shelf.items
            .where((i) => i.type != YtmHomeItemType.song)
            .toList(growable: false);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (songs.isNotEmpty)
              _YtmQuickPicksSection(
                shelf: YtmHomeShelf(
                  id: '${shelf.id}_songs',
                  title: shelf.title,
                  strapline: shelf.strapline,
                  layout: YtmHomeShelfLayout.quickPicksColumns,
                  numItemsPerColumn: shelf.numItemsPerColumn,
                  items: songs,
                ),
                isDark: isDark,
                onSongTap: _playSongAndOpenPlayer,
              ),
            if (cards.isNotEmpty) ...[
              const SizedBox(height: 16),
              _YtmCardCarouselSection(
                shelf: YtmHomeShelf(
                  id: '${shelf.id}_cards',
                  title: songs.isEmpty ? shelf.title : '',
                  layout: YtmHomeShelfLayout.cardCarousel,
                  items: cards,
                ),
                isDark: isDark,
                cardSize: 166,
                borderRadius: 16,
                showHeader: songs.isEmpty,
                onSongTap: _playSongAndOpenPlayer,
                onPlaylistTap: _openPlaylistDetail,
              ),
            ],
          ],
        );
      case YtmHomeShelfLayout.cardCarousel:
        return _YtmCardCarouselSection(
          shelf: shelf,
          isDark: isDark,
          cardSize: 152,
          borderRadius: 14,
          onSongTap: _playSongAndOpenPlayer,
          onPlaylistTap: _openPlaylistDetail,
        );
    }
  }
}

class _PinnedBrandHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _PinnedBrandHeaderDelegate({
    required this.topPadding,
    required this.backgroundColor,
    required this.isDark,
    required this.appTitle,
    required this.ytmAccount,
    required this.initials,
    required this.notSignedInLabel,
    required this.signedInAsLabel,
    required this.settingsLabel,
    required this.onAccountTap,
    required this.onProfileTap,
  });

  final double topPadding;
  final Color backgroundColor;
  final bool isDark;
  final String appTitle;
  final YouTubeAccountSession? ytmAccount;
  final String initials;
  final String notSignedInLabel;
  final String signedInAsLabel;
  final String settingsLabel;
  final VoidCallback onAccountTap;
  final VoidCallback onProfileTap;

  static const double _sourceRowHeight = 28;
  static const double _brandRowHeight = 56;

  @override
  double get maxExtent => topPadding + _sourceRowHeight + _brandRowHeight;

  @override
  double get minExtent => topPadding + _brandRowHeight;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    final collapseT = (shrinkOffset / _sourceRowHeight).clamp(0.0, 1.0);
    final sourceOpacity = (1.0 - (collapseT * 1.35)).clamp(0.0, 1.0);
    final currentSourceHeight = _sourceRowHeight * (1.0 - collapseT);

    final isSignedIn = ytmAccount != null && ytmAccount!.isValid;
    final sourceLabel = isSignedIn
        ? 'YouTube Music · ${ytmAccount!.accountName ?? signedInAsLabel}'
        : 'YouTube Music · $notSignedInLabel';
    final subtleText = isDark
        ? Colors.white.withValues(alpha: 0.62)
        : theme.colorScheme.onSurfaceVariant;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            backgroundColor,
            backgroundColor.withValues(alpha: 0.94),
            backgroundColor.withValues(alpha: 0.80),
          ],
          stops: const [0.0, 0.72, 1.0],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, topPadding + 4, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (currentSourceHeight > 1)
              SizedBox(
                height: currentSourceHeight,
                child: Opacity(
                  opacity: sourceOpacity,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: InkWell(
                      onTap: onAccountTap,
                      borderRadius: BorderRadius.circular(10),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.play_circle_outline_rounded,
                            size: 14,
                            color: subtleText,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              sourceLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 12.5,
                                color: subtleText,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: 14,
                            color: subtleText,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            SizedBox(
              height: _brandRowHeight - 8,
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isDark
                          ? const Color(0xFF1C1C20)
                          : theme.colorScheme.surfaceContainerHigh,
                      border: Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.14)
                            : theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.4),
                      ),
                    ),
                    padding: const EdgeInsets.all(2),
                    child: ClipOval(
                      child: Image.asset(
                        'assets/images/app_logo.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      appTitle.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontSize: 21,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 3.4,
                        color: isDark ? Colors.white : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                  InkWell(
                    key: const Key('profile_settings_button'),
                    borderRadius: BorderRadius.circular(24),
                    onTap: onProfileTap,
                    child: Semantics(
                      label: settingsLabel,
                      button: true,
                      child: _ProfileAvatar(
                        session: ytmAccount,
                        initials: initials,
                        size: 38,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _PinnedBrandHeaderDelegate oldDelegate) {
    return topPadding != oldDelegate.topPadding ||
        backgroundColor != oldDelegate.backgroundColor ||
        isDark != oldDelegate.isDark ||
        appTitle != oldDelegate.appTitle ||
        ytmAccount != oldDelegate.ytmAccount ||
        initials != oldDelegate.initials;
  }
}

class _HomeMoodChipsBar extends StatelessWidget {
  const _HomeMoodChipsBar({
    required this.chips,
    required this.isLoading,
    required this.isDark,
    required this.onChipTap,
  });

  final List<YtmHomeChip> chips;
  final bool isLoading;
  final bool isDark;
  final ValueChanged<YtmHomeChip> onChipTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = isLoading && chips.isEmpty ? 5 : chips.length;
    if (count == 0) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 4),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: count,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            if (isLoading && chips.isEmpty) {
              return Container(
                width: 82.0 + (index % 3) * 18.0,
                height: 34,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1A1A1E)
                      : theme.colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(18),
                ),
              );
            }

            final chip = chips[index];
            final selected = chip.isSelected;
            final bgColor = selected
                ? (isDark ? Colors.white : theme.colorScheme.onSurface)
                : (isDark
                    ? const Color(0xFF19191D)
                    : theme.colorScheme.surfaceContainerHigh);
            final textColor = selected
                ? (isDark ? Colors.black : theme.colorScheme.surface)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.92)
                    : theme.colorScheme.onSurface);
            final borderColor = selected
                ? Colors.transparent
                : (isDark
                    ? Colors.white.withValues(alpha: 0.14)
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.4));

            return Material(
              color: bgColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: borderColor),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => onChipTap(chip),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(
                      chip.title,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: textColor,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _YtmShelfHeader extends StatelessWidget {
  const _YtmShelfHeader({
    required this.title,
    this.strapline,
    required this.isDark,
  });

  final String title;
  final String? strapline;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final strapColor = isDark
        ? Colors.white.withValues(alpha: 0.60)
        : theme.colorScheme.onSurfaceVariant;
    final titleColor = isDark ? Colors.white : theme.colorScheme.onSurface;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (strapline != null && strapline!.isNotEmpty) ...[
            Text(
              strapline!.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
                color: strapColor,
              ),
            ),
            const SizedBox(height: 2),
          ],
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.5,
              height: 1.15,
              color: titleColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _YtmQuickPicksSection extends StatelessWidget {
  const _YtmQuickPicksSection({
    required this.shelf,
    required this.isDark,
    required this.onSongTap,
  });

  final YtmHomeShelf shelf;
  final bool isDark;
  final void Function(Song song, List<Song> queue) onSongTap;

  @override
  Widget build(BuildContext context) {
    final songs = shelf.items
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);
    if (songs.isEmpty) return const SizedBox.shrink();

    final rowsPerCol = shelf.numItemsPerColumn.clamp(3, 4);
    final columns = <List<Song>>[];
    for (var i = 0; i < songs.length; i += rowsPerCol) {
      final end = (i + rowsPerCol).clamp(0, songs.length);
      columns.add(songs.sublist(i, end));
    }

    final screenWidth = MediaQuery.sizeOf(context).width;
    final colWidth = (screenWidth - 52).clamp(240.0, 340.0);
    final maxRowsInFirstCol = columns.first.length;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.35);
    final rowHeight = 52.0 * (textScale > 1.15 ? 1.1 : 1.0);
    final listHeight =
        (maxRowsInFirstCol * rowHeight) + ((maxRowsInFirstCol - 1) * 12.0);
    final theme = Theme.of(context);
    final titleColor = isDark ? Colors.white : theme.colorScheme.onSurface;
    final artistColor = isDark
        ? Colors.white.withValues(alpha: 0.62)
        : theme.colorScheme.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _YtmShelfHeader(
          title: shelf.title,
          strapline: shelf.strapline,
          isDark: isDark,
        ),
        SizedBox(
          height: listHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: columns.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, colIndex) {
              final colSongs = columns[colIndex];
              return SizedBox(
                width: colWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var r = 0; r < colSongs.length; r++) ...[
                      if (r > 0) const SizedBox(height: 12),
                      InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => onSongTap(colSongs[r], songs),
                        child: SizedBox(
                          height: rowHeight,
                          child: Row(
                            children: [
                              ArtworkImage(
                                artworkPath: colSongs[r].artworkPath,
                                size: 52,
                                maxCacheDimension: 160,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      colSongs[r].title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyLarge?.copyWith(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: titleColor,
                                        height: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      colSongs[r].artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodyMedium?.copyWith(
                                        fontSize: 13,
                                        color: artistColor,
                                        height: 1.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _YtmCardCarouselSection extends StatelessWidget {
  const _YtmCardCarouselSection({
    required this.shelf,
    required this.isDark,
    required this.cardSize,
    required this.borderRadius,
    this.showHeader = true,
    required this.onSongTap,
    required this.onPlaylistTap,
  });

  final YtmHomeShelf shelf;
  final bool isDark;
  final double cardSize;
  final double borderRadius;
  final bool showHeader;
  final void Function(Song song, List<Song> queue) onSongTap;
  final ValueChanged<YtmPlaylistInfo> onPlaylistTap;

  @override
  Widget build(BuildContext context) {
    if (shelf.items.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final titleColor = isDark ? Colors.white : theme.colorScheme.onSurface;
    final subColor = isDark
        ? Colors.white.withValues(alpha: 0.62)
        : theme.colorScheme.onSurfaceVariant;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.4);
    final carouselHeight = cardSize + 14 + (38 * textScale);

    final shelfSongs = shelf.items
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showHeader && shelf.title.isNotEmpty)
          _YtmShelfHeader(
            title: shelf.title,
            strapline: shelf.strapline,
            isDark: isDark,
          ),
        SizedBox(
          height: carouselHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: shelf.items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final item = shelf.items[index];
              return SizedBox(
                width: cardSize,
                child: InkWell(
                  borderRadius: BorderRadius.circular(borderRadius),
                  onTap: () {
                    if (item.type == YtmHomeItemType.song && item.song != null) {
                      onSongTap(
                        item.song!,
                        shelfSongs.isNotEmpty ? shelfSongs : [item.song!],
                      );
                    } else if (item.playlist != null) {
                      onPlaylistTap(item.playlist!);
                    }
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        artworkPath: item.thumbnailUrl,
                        size: cardSize,
                        maxCacheDimension: 384,
                        borderRadius: BorderRadius.circular(borderRadius),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        item.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          color: subColor,
                          height: 1.2,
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
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({
    required this.session,
    required this.initials,
    required this.size,
  });

  final YouTubeAccountSession? session;
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final avatarUrl = session?.avatarUrl;
    final hasUrl = avatarUrl != null &&
        avatarUrl.trim().isNotEmpty &&
        !Platform.environment.containsKey('FLUTTER_TEST');

    if (hasUrl) {
      return ClipOval(
        child: Image.network(
          avatarUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackCircle(theme),
        ),
      );
    }
    return _fallbackCircle(theme);
  }

  Widget _fallbackCircle(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark
            ? const Color(0xFF1F1F24)
            : theme.colorScheme.surfaceContainerHighest,
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.14)
              : theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initials.isNotEmpty ? initials : 'P',
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}
