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
import '../../screens/search/search_screen.dart';
import '../../screens/settings/settings_screen.dart';
import '../../screens/song_details/song_details_screen.dart';
import '../../screens/splash/splash_screen.dart';
import '../../screens/statistics/statistics_screen.dart';
import '../constants/app_constants.dart';

class AppRouter {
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
            builder: (context, state) => const HomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.explore,
            builder: (context, state) => const ExploreScreen(),
          ),
          GoRoute(
            path: AppRoutes.library,
            builder: (context, state) => const LibraryScreen(),
          ),
          GoRoute(
            path: AppRoutes.playlists,
            builder: (context, state) => const PlaylistsScreen(),
          ),
          GoRoute(
            path: AppRoutes.favorites,
            builder: (context, state) => const FavoritesScreen(),
          ),
          GoRoute(
            path: AppRoutes.settings,
            builder: (context, state) => const SettingsScreen(),
          ),
        ],
      ),
      GoRoute(
        path: AppRoutes.search,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const SearchScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.album,
        builder: (context, state) {
          final albumName = state.uri.queryParameters['albumName'] ?? '';
          return AlbumScreen(albumName: albumName);
        },
      ),
      GoRoute(
        path: AppRoutes.artist,
        builder: (context, state) {
          final artistName = state.uri.queryParameters['artistName'] ?? '';
          return ArtistScreen(artistName: artistName);
        },
      ),
      GoRoute(
        path: AppRoutes.player,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const PlayerScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final tween = Tween<Offset>(
              begin: const Offset(0, 1),
              end: Offset.zero,
            ).chain(CurveTween(curve: Curves.easeOutCubic));
            return SlideTransition(position: animation.drive(tween), child: child);
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.queue,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const QueueScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final tween = Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).chain(CurveTween(curve: Curves.easeOutCubic));
            return SlideTransition(position: animation.drive(tween), child: child);
          },
        ),
      ),
      GoRoute(
        path: AppRoutes.songDetails,
        builder: (context, state) {
          final songId = state.uri.queryParameters['songId'] ?? '';
          return SongDetailsScreen(songId: songId);
        },
      ),
      GoRoute(
        path: AppRoutes.statistics,
        builder: (context, state) => const StatisticsScreen(),
      ),
      GoRoute(
        path: AppRoutes.playlistDetail,
        builder: (context, state) {
          final playlistId = state.uri.queryParameters['playlistId'] ?? '';
          return PlaylistDetailScreen(playlistId: playlistId);
        },
      ),
      GoRoute(
        path: AppRoutes.equalizer,
        builder: (context, state) => const EqualizerScreen(),
      ),
      GoRoute(
        path: AppRoutes.history,
        builder: (context, state) => const HistoryScreen(),
      ),
      GoRoute(
        path: AppRoutes.lyrics,
        pageBuilder: (context, state) => CustomTransitionPage(
          key: state.pageKey,
          child: const LyricsScreen(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final tween = Tween<Offset>(
              begin: const Offset(0, 0.15),
              end: Offset.zero,
            ).chain(CurveTween(curve: Curves.easeOutCubic));
            return SlideTransition(
              position: animation.drive(tween),
              child: FadeTransition(opacity: animation, child: child),
            );
          },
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
      AppRoutes.library => 2,
      AppRoutes.favorites => 2,
      AppRoutes.playlists => 2,
      AppRoutes.settings => 3,
      _ => 0,
    };

    final labels = [
      strings.navHome,
      strings.navExplore,
      strings.navLibrary,
      strings.navSettings,
    ];

    return Scaffold(
      body: widget.child,
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => SizeTransition(
              sizeFactor: animation,
              axisAlignment: -1.0,
              child: child,
            ),
            child: hasCurrentSong
                ? const MiniPlayer(key: ValueKey('mini_player'))
                : const SizedBox.shrink(key: ValueKey('mini_player_empty')),
          ),
          GlassContainer(
            borderRadius: BorderRadius.zero,
            showBorder: false,
            child: NavigationBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              selectedIndex: selectedIndex,
              onDestinationSelected: (index) {
                HapticFeedback.selectionClick();
                final destination = appNavigationItems[index];
                context.go(destination.route);
              },
              destinations: [
                for (var i = 0; i < appNavigationItems.length; i++)
                  NavigationDestination(
                    label: labels[i],
                    icon: Icon(appNavigationItems[i].icon),
                    selectedIcon: Icon(appNavigationItems[i].selectedIcon),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
