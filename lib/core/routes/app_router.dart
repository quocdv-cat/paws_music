// ignore_for_file: deprecated_member_use
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/services/update/update_models.dart';
import '../../providers/update_provider.dart';
import '../../widgets/glass_container.dart';
import '../../widgets/mini_player.dart';
import '../../widgets/update_dialog.dart';
import '../../providers/player_provider.dart';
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
import '../../screens/statistics/statistics_screen.dart';
import '../constants/app_constants.dart';

class AppRouter {
  static CustomTransitionPage<void> buildSlideFadePage({
    required BuildContext context,
    required GoRouterState state,
    required Widget child,
  }) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 240),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 200),
      child: child,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (MediaQuery.disableAnimationsOf(context)) return child;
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 300),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 250),
      child: child,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (MediaQuery.disableAnimationsOf(context)) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final slide = Tween<Offset>(
          begin: const Offset(0, 0.18),
          end: Offset.zero,
        ).animate(curved);
        final scale = Tween<double>(
          begin: 0.94,
          end: 1.0,
        ).animate(curved);
        final fade = CurvedAnimation(
          parent: animation,
          curve: const Interval(0.0, 0.70, curve: Curves.easeOut),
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      reverseTransitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 180),
      child: child,
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (MediaQuery.disableAnimationsOf(context)) return child;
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
    final hasCurrentSong = ref.watch(hasCurrentSongProvider).asData?.value ?? false;
    final strings = ref.watch(appStringsProvider);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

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

    final labels = [
      strings.navHome,
      strings.navNew,
      strings.navRadio,
      strings.navLibrary,
      strings.navSearch,
    ];

    return Scaffold(
      body: Stack(
        children: [
          widget.child,
          Align(
            alignment: Alignment.bottomCenter,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: disableAnimations
                        ? Duration.zero
                        : const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) => disableAnimations
                        ? child
                        : SizeTransition(
                            sizeFactor: animation,
                            axisAlignment: -1.0,
                            child: child,
                          ),
                    child: hasCurrentSong
                        ? const MiniPlayer(key: ValueKey('mini_player'))
                        : const SizedBox.shrink(key: ValueKey('mini_player_empty')),
                  ),
                  _FloatingPillNavBar(
                    selectedIndex: selectedIndex,
                    labels: labels,
                    onDestinationSelected: (index) {
                      HapticFeedback.selectionClick();
                      final destination = appNavigationItems[index];
                      context.go(destination.route);
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingPillNavBar extends StatelessWidget {
  const _FloatingPillNavBar({
    required this.selectedIndex,
    required this.labels,
    required this.onDestinationSelected,
  });

  final int selectedIndex;
  final List<String> labels;
  final ValueChanged<int> onDestinationSelected;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: GlassContainer(
        key: const Key('floating_pill_nav_bar'),
        borderRadius: BorderRadius.circular(34),
        tintColor: isDark
            ? const Color(0xFF1A1A20)
            : colorScheme.surfaceContainerHigh,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                for (var i = 0; i < appNavigationItems.length; i++)
                  Expanded(
                    child: _FloatingNavItem(
                      key: ValueKey('nav_tab_${appNavigationItems[i].route}'),
                      label: labels[i],
                      icon: appNavigationItems[i].icon,
                      selectedIcon: appNavigationItems[i].selectedIcon,
                      selected: i == selectedIndex,
                      onTap: () => onDestinationSelected(i),
                    ),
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
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Semantics(
      label: label,
      selected: selected,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          height: double.infinity,
          child: Center(
            child: AnimatedContainer(
              duration: disableAnimations
                  ? Duration.zero
                  : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              decoration: BoxDecoration(
                color: selected
                    ? colorScheme.onSurface.withValues(alpha: 0.11)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    selected ? selectedIcon : icon,
                    size: 21,
                    color: selected ? activeColor : inactiveColor,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10.0,
                      height: 1.15,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? activeColor : inactiveColor,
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
