import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/animation/app_motion.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/audio_player_service.dart';
import '../../core/services/update/update_models.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/user_friendly_error.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/update_provider.dart';
import '../../repositories/settings_repository.dart';
import '../../widgets/download_progress_pill.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/glass_container.dart';
import '../../widgets/mini_player.dart';
import '../../widgets/update_dialog.dart';
import '../../providers/settings_provider.dart';

import '../../screens/albums/album_screen.dart';
import '../../screens/artists/artist_screen.dart';
import '../../screens/equalizer/equalizer_screen.dart';
import '../../screens/explore/explore_screen.dart';
import '../../screens/favorites/favorites_screen.dart';
import '../../screens/history/history_screen.dart';
import '../../screens/home/home_screen.dart';
import '../../screens/library/library_screen.dart';
import '../../screens/lyrics/lyrics_screen.dart';
import '../../screens/player/player_screen.dart';
import '../../screens/playlists/playlists_screen.dart';
import '../../screens/playlists/playlist_detail_screen.dart';
import '../../screens/queue/queue_screen.dart';
import '../../screens/radio/radio_screen.dart';
import '../../screens/search/search_screen.dart';
import '../../screens/settings/settings_screen.dart';
import '../../screens/song_details/song_details_screen.dart';
import '../../screens/splash/splash_screen.dart';
import '../../screens/spotify_transfer/spotify_transfer_screen.dart';
import '../../screens/statistics/listening_recap_screen.dart';
import '../../screens/statistics/statistics_screen.dart';
import '../constants/app_constants.dart';

class AppRouter {
  static bool _shouldReduceMotion(BuildContext context) {
    AppearanceSettings? appearance;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      appearance = container.read(appearanceSettingsProvider).asData?.value;
    } catch (_) {
      // Allow router page helpers to be tested without a ProviderScope ancestor.
    }
    return AppMotion.shouldReduceMotion(context, appearance);
  }

  static CustomTransitionPage<void> buildSlideFadePage({
    required BuildContext context,
    required GoRouterState state,
    required Widget child,
  }) {
    final reduceMotion = _shouldReduceMotion(context);
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
      child: child,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (_shouldReduceMotion(context)) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final slide = Tween<Offset>(
          begin: const Offset(0.12, 0),
          end: Offset.zero,
        ).animate(curved);
        final fade = CurvedAnimation(
          parent: animation,
          curve: const Interval(0.0, 0.85, curve: Curves.easeOut),
          reverseCurve: Curves.easeIn,
        );
        return FadeTransition(
          opacity: fade,
          child: SlideTransition(
            position: slide,
            child: child,
          ),
        );
      },
    );
  }

  static CustomTransitionPage<void> buildPlayerPage({
    required BuildContext context,
    required GoRouterState state,
    required Widget child,
  }) {
    final reduceMotion = _shouldReduceMotion(context);
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 300),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 250),
      child: child,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (_shouldReduceMotion(context)) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: AppMotion.decelerate,
          reverseCurve: AppMotion.accelerate,
        );
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.14),
          end: Offset.zero,
        ).animate(curved);
        final scale = Tween<double>(
          begin: 0.95,
          end: 1.0,
        ).animate(curved);
        final fade = CurvedAnimation(
          parent: animation,
          curve: const Interval(0.0, 0.65, curve: Curves.easeOut),
          reverseCurve: Curves.easeIn,
        );
        return FadeTransition(
          opacity: fade,
          child: SlideTransition(
            position: slide,
            child: ScaleTransition(
              scale: scale,
              child: child,
            ),
          ),
        );
      },
    );
  }

  static CustomTransitionPage<void> buildFadePage({
    required BuildContext context,
    required GoRouterState state,
    required Widget child,
  }) {
    final reduceMotion = _shouldReduceMotion(context);
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
      child: child,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (_shouldReduceMotion(context)) return child;
        final fade = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: fade,
          child: child,
        );
      },
    );
  }

  static final GoRouter router = GoRouter(
    initialLocation: AppRoutes.splash,
    routes: <RouteBase>[
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: <RouteBase>[
          GoRoute(
            path: AppRoutes.home,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const HomeScreen(),
            ),
          ),
          GoRoute(
            path: AppRoutes.explore,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const ExploreScreen(),
            ),
          ),
          GoRoute(
            path: AppRoutes.radio,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const RadioScreen(),
            ),
          ),
          GoRoute(
            path: AppRoutes.library,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const LibraryScreen(),
            ),
          ),
          GoRoute(
            path: AppRoutes.playlists,
            pageBuilder: (context, state) => buildSlideFadePage(
              context: context,
              state: state,
              child: const PlaylistsScreen(),
            ),
          ),
          GoRoute(
            path: AppRoutes.favorites,
            pageBuilder: (context, state) => buildSlideFadePage(
              context: context,
              state: state,
              child: const FavoritesScreen(),
            ),
          ),
          GoRoute(
            path: AppRoutes.search,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: const SearchScreen(),
            ),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.settings,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          state: state,
          child: const SettingsScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.album,
        pageBuilder: (context, state) {
          final albumName = state.uri.queryParameters['albumName'] ?? '';
          return buildSlideFadePage(
            context: context,
            state: state,
            child: AlbumScreen(albumName: albumName),
          );
        },
      ),
      GoRoute(
        path: AppRoutes.artist,
        pageBuilder: (context, state) {
          final artistName = state.uri.queryParameters['artistName'] ?? '';
          return buildSlideFadePage(
            context: context,
            state: state,
            child: ArtistScreen(artistName: artistName),
          );
        },
      ),
      GoRoute(
        path: AppRoutes.player,
        pageBuilder: (context, state) => buildPlayerPage(
          context: context,
          state: state,
          child: const PlayerScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.queue,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          state: state,
          child: const QueueScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.songDetails,
        pageBuilder: (context, state) {
          final songId = state.uri.queryParameters['songId'] ?? '';
          return buildSlideFadePage(
            context: context,
            state: state,
            child: SongDetailsScreen(songId: songId),
          );
        },
      ),
      GoRoute(
        path: AppRoutes.statistics,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          state: state,
          child: const StatisticsScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.recap,
        pageBuilder: (context, state) => buildFadePage(
          context: context,
          state: state,
          child: const ListeningRecapScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.playlistDetail,
        pageBuilder: (context, state) {
          final playlistId = state.uri.queryParameters['playlistId'] ?? '';
          return buildSlideFadePage(
            context: context,
            state: state,
            child: PlaylistDetailScreen(playlistId: playlistId),
          );
        },
      ),
      GoRoute(
        path: AppRoutes.ytmPlaylist,
        pageBuilder: (context, state) {
          final extra = state.extra;
          final child = extra is YtmPlaylistInfo
              ? YtmPlaylistDetailScreen(playlist: extra)
              : Scaffold(
                  appBar: AppBar(),
                  body: const EmptyStateView(
                    icon: Icons.queue_music_rounded,
                    title: 'Playlist Unavailable',
                    message:
                        'Open this playlist from your YouTube Music library to view its tracks.',
                  ),
                );
          return buildSlideFadePage(
            context: context,
            state: state,
            child: child,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.equalizer,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          state: state,
          child: const EqualizerScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.history,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          state: state,
          child: const HistoryScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.lyrics,
        pageBuilder: (context, state) => buildFadePage(
          context: context,
          state: state,
          child: const LyricsScreen(),
        ),
      ),
      GoRoute(
        path: AppRoutes.spotifyTransfer,
        pageBuilder: (context, state) => buildSlideFadePage(
          context: context,
          state: state,
          child: const SpotifyTransferScreen(),
        ),
      ),
    ],
  );
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  bool _updateDialogOpen = false;
  String? _lastShownPlaybackError;

  bool _isOnPlayerRoute(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    final config = router?.routerDelegate.currentConfiguration;
    if (config != null) {
      if (config.uri.path == AppRoutes.player) return true;
      if (config.matches.isNotEmpty &&
          config.matches.last.matchedLocation == AppRoutes.player) {
        return true;
      }
    }
    return GoRouterState.of(context).matchedLocation == AppRoutes.player;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Run non-blocking startup update check outside of Flutter test harness
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkStartupUpdate();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(updateStateProvider.notifier).onAppResumed();
    }
  }

  Future<void> _checkStartupUpdate() async {
    final shouldShow =
        await ref.read(updateStateProvider.notifier).checkForUpdates(isManual: false);
    if (!mounted || !shouldShow || _updateDialogOpen) return;

    _updateDialogOpen = true;
    await showAppUpdateDialog(context);
    _updateDialogOpen = false;
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).matchedLocation;
    final strings = ref.watch(appStringsProvider);
    final ytmAuthExpired = ref.watch(ytmAuthExpiredProvider);
    final appearance = ref.watch(
      appearanceSettingsProvider.select((s) => s.asData?.value),
    );
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);

    ref.listen<AsyncValue<PlayerStateModel>>(playerStateStreamProvider,
        (prev, next) {
      final nextErr = next.asData?.value.lastError?.trim();
      if (nextErr == null || nextErr.isEmpty) {
        _lastShownPlaybackError = null;
        return;
      }
      if (nextErr == _lastShownPlaybackError || !mounted) return;
      _lastShownPlaybackError = nextErr;
      if (_isOnPlayerRoute(context)) return;

      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger == null) return;
      final friendlyErr = UserFriendlyError.format(
        nextErr,
        language: strings.language,
      );
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(friendlyErr),
        ),
      );
    });

    ref.listen<UpdateState>(updateStateProvider, (previous, next) {
      if (next.isMandatory &&
          next.status == UpdateStatus.updateAvailable &&
          previous?.status != UpdateStatus.updateAvailable &&
          !_updateDialogOpen &&
          mounted) {
        _updateDialogOpen = true;
        showAppUpdateDialog(context).whenComplete(() {
          _updateDialogOpen = false;
        });
      }
    });

    final selectedIndex = switch (location) {
      AppRoutes.home => 0,
      AppRoutes.explore => 1,
      AppRoutes.radio => 2,
      AppRoutes.library => 3,
      AppRoutes.favorites => 3,
      AppRoutes.playlists => 3,
      AppRoutes.search => 4,
      _ => 0,
    };

    final isCompactDockRoute = location == AppRoutes.home ||
        location == AppRoutes.explore ||
        location == AppRoutes.radio;
    final rawCollapsed = ref.watch(shellNavCollapsedProvider);
    final isCollapsed = isCompactDockRoute && rawCollapsed;

    final labels = [
      strings.navHome,
      strings.navNew,
      strings.navRadio,
      strings.navLibrary,
      strings.navSearch,
    ];

    void handleDestinationSelected(int index) {
      HapticFeedback.selectionClick();
      ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
      final destination = appNavigationItems[index];
      context.go(destination.route);
    }

    final width = MediaQuery.sizeOf(context).width;
    final useNavigationRail = width >= 600;
    final isExtendedRail = width >= 840;

    final authBanner = ytmAuthExpired
        ? Align(
            alignment: Alignment.topCenter,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: _YtmAuthExpiredBanner(
                  isVi: strings.language == AppLanguage.vi,
                  closeTooltip: strings.close,
                  onSignIn: () => context.push(AppRoutes.settings),
                  onDismiss: () =>
                      ref.read(ytmAuthExpiredProvider.notifier).clear(),
                ),
              ),
            ),
          )
        : null;

    if (useNavigationRail) {
      final colorScheme = Theme.of(context).colorScheme;
      final semantic = AppSemanticColors.of(context);

      return Scaffold(
        body: Row(
          children: [
            Material(
              color: semantic.surfaceElevated,
              child: SafeArea(
                right: false,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: IntrinsicHeight(
                          child: NavigationRail(
                            key: const ValueKey('adaptive_navigation_rail'),
                            extended: isExtendedRail,
                            backgroundColor: semantic.surfaceElevated,
                            selectedIndex: selectedIndex,
                            labelType: isExtendedRail
                                ? NavigationRailLabelType.none
                                : NavigationRailLabelType.all,
                            minWidth: 72,
                            minExtendedWidth: 200,
                            indicatorColor:
                                colorScheme.primary.withValues(alpha: 0.16),
                            selectedIconTheme: IconThemeData(
                              color: colorScheme.primary,
                            ),
                            unselectedIconTheme: IconThemeData(
                              color: semantic.textSecondary,
                            ),
                            selectedLabelTextStyle: TextStyle(
                              color: semantic.textPrimary,
                              fontWeight: FontWeight.w700,
                              fontSize: 12.5,
                            ),
                            unselectedLabelTextStyle: TextStyle(
                              color: semantic.textSecondary,
                              fontWeight: FontWeight.w500,
                              fontSize: 12,
                            ),
                            onDestinationSelected: handleDestinationSelected,
                            destinations: [
                              for (var i = 0;
                                  i < appNavigationItems.length;
                                  i++)
                                NavigationRailDestination(
                                  icon: Tooltip(
                                    message: labels[i],
                                    child: Icon(appNavigationItems[i].icon),
                                  ),
                                  selectedIcon: Tooltip(
                                    message: labels[i],
                                    child: Icon(
                                      appNavigationItems[i].selectedIcon,
                                    ),
                                  ),
                                  label: Text(
                                    labels[i],
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: semantic.borderSubtle,
            ),
            Expanded(
              child: Stack(
                children: [
                  widget.child,
                  ?authBanner,
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: SafeArea(
                      top: false,
                      child: ConstrainedBox(
                        key: const ValueKey('rail_dock_constraints'),
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              DownloadProgressPill(),
                              MiniPlayer(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      body: Stack(
        children: [
          widget.child,
          ?authBanner,
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              top: false,
              child: AnimatedSwitcher(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: isCollapsed
                    ? _CompactFloatingDock(
                        key: const ValueKey('dock_compact'),
                        searchTooltip: strings.navSearch,
                        homeTooltip: strings.navHome,
                        onHomeTap: () {
                          HapticFeedback.selectionClick();
                          ref
                              .read(shellNavCollapsedProvider.notifier)
                              .setCollapsed(false);
                          if (location == AppRoutes.home) {
                            ref
                                .read(homeScrollToTopSignalProvider.notifier)
                                .trigger();
                          } else {
                            context.go(AppRoutes.home);
                          }
                        },
                        onSearchTap: () {
                          HapticFeedback.selectionClick();
                          ref
                              .read(shellNavCollapsedProvider.notifier)
                              .setCollapsed(false);
                          context.go(AppRoutes.search);
                        },
                      )
                    : Column(
                        key: const ValueKey('dock_expanded'),
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const DownloadProgressPill(),
                          const MiniPlayer(),
                          FloatingPillNavBar(
                            selectedIndex: selectedIndex,
                            labels: labels,
                            reduceMotion: reduceMotion,
                            onDestinationSelected: handleDestinationSelected,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _YtmAuthExpiredBanner extends StatelessWidget {
  const _YtmAuthExpiredBanner({
    required this.isVi,
    required this.closeTooltip,
    required this.onSignIn,
    required this.onDismiss,
  });

  final bool isVi;
  final String closeTooltip;
  final VoidCallback onSignIn;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final semantic = AppSemanticColors.of(context);
    final message = isVi
        ? 'Phiên YouTube Music đã hết hạn. Vui lòng đăng nhập lại.'
        : 'YouTube Music session expired. Please sign in again.';
    final signInLabel = isVi ? 'Đăng nhập' : 'Sign in';

    return GlassContainer(
      key: const Key('ytm_auth_expired_banner'),
      borderRadius: BorderRadius.circular(18),
      tintColor: semantic.surfaceElevated,
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: colorScheme.error,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: semantic.textPrimary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: onSignIn,
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.primary,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: const Size(48, 48),
              ),
              child: Text(
                signInLabel,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            IconButton(
              onPressed: onDismiss,
              tooltip: closeTooltip,
              icon: Icon(
                Icons.close_rounded,
                size: 18,
                color: semantic.textSecondary,
              ),
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              padding: EdgeInsets.zero,
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactFloatingDock extends ConsumerWidget {
  const _CompactFloatingDock({
    super.key,
    required this.homeTooltip,
    required this.searchTooltip,
    required this.onHomeTap,
    required this.onSearchTap,
  });

  final String homeTooltip;
  final String searchTooltip;
  final VoidCallback onHomeTap;
  final VoidCallback onSearchTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasSong = ref.watch(
      currentSongProvider.select((async) => async.asData?.value != null),
    );
    final colorScheme = Theme.of(context).colorScheme;
    final semantic = AppSemanticColors.of(context);
    final pillTint = semantic.surfaceElevated;

    Widget circleAction({
      required Key key,
      required IconData icon,
      required String tooltip,
      required VoidCallback onTap,
    }) {
      return GlassContainer(
        key: key,
        borderRadius: BorderRadius.circular(27),
        tintColor: pillTint,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(27),
            onTap: onTap,
            child: Semantics(
              label: tooltip,
              button: true,
              child: SizedBox(
                width: 54,
                height: 54,
                child: Icon(
                  icon,
                  size: 24,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Row(
        children: [
          circleAction(
            key: const Key('compact_dock_home'),
            icon: Icons.home_rounded,
            tooltip: homeTooltip,
            onTap: onHomeTap,
          ),
          Expanded(
            child: hasSong
                ? const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: MiniPlayer(compact: true),
                  )
                : const SizedBox.shrink(),
          ),
          circleAction(
            key: const Key('compact_dock_search'),
            icon: Icons.search_rounded,
            tooltip: searchTooltip,
            onTap: onSearchTap,
          ),
        ],
      ),
    );
  }
}

class FloatingPillNavBar extends StatelessWidget {
  const FloatingPillNavBar({
    super.key,
    required this.selectedIndex,
    required this.labels,
    required this.onDestinationSelected,
    this.reduceMotion = false,
  });

  static const Key activeIndicatorKey = ValueKey(
    'floating_nav_active_indicator',
  );

  final int selectedIndex;
  final List<String> labels;
  final ValueChanged<int> onDestinationSelected;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final disableAnimations =
        reduceMotion || MediaQuery.disableAnimationsOf(context);
    final itemCount = appNavigationItems.length < labels.length
        ? appNavigationItems.length
        : labels.length;
    final activeIndex =
        itemCount > 0 ? selectedIndex.clamp(0, itemCount - 1) : 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
      child: GlassContainer(
        key: const Key('floating_pill_nav_bar'),
        borderRadius: BorderRadius.circular(34),
        tintColor: semantic.surfaceElevated,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Stack(
              children: [
                if (itemCount > 0)
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final slotWidth = constraints.maxWidth / itemCount;
                        return Stack(
                          children: [
                            AnimatedPositionedDirectional(
                              duration: disableAnimations
                                  ? Duration.zero
                                  : const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                              start: activeIndex * slotWidth,
                              top: 0,
                              bottom: 0,
                              width: slotWidth,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  key: activeIndicatorKey,
                                  decoration: BoxDecoration(
                                    color: colorScheme.onSurface.withValues(
                                      alpha: isDark ? 0.13 : 0.10,
                                    ),
                                    borderRadius: BorderRadius.circular(30),
                                    border: Border.all(
                                      color: colorScheme.onSurface.withValues(
                                        alpha: isDark ? 0.10 : 0.08,
                                      ),
                                      width: 0.75,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                Row(
                  children: [
                    for (var i = 0; i < itemCount; i++)
                      Expanded(
                        child: _FloatingNavItem(
                          key: ValueKey(
                            'nav_tab_${appNavigationItems[i].route}',
                          ),
                          label: labels[i],
                          icon: appNavigationItems[i].icon,
                          selectedIcon: appNavigationItems[i].selectedIcon,
                          selected: i == activeIndex,
                          onTap: () => onDestinationSelected(i),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingNavItem extends StatelessWidget {
  const _FloatingNavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final activeColor = colorScheme.onSurface;
    final inactiveColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.78);

    return Semantics(
      label: label,
      selected: selected,
      button: true,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Center(
              heightFactor: 1.0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 21,
                    color: selected ? activeColor : inactiveColor,
                  ),
                  const SizedBox(height: 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.0,
                        height: 1.15,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected ? activeColor : inactiveColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
