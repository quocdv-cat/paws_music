import 'package:flutter/material.dart';

abstract final class AppConstants {
  /// Fallback version metadata displayed only while native PackageInfo
  /// (`getAppInfo`) is resolving or on non-Android hosts; kept aligned with
  /// `pubspec.yaml` (`2.0.9+4030`).
  static const String appVersion = '2.0.9';
  static const int appBuildNumber = 4030;
}

abstract final class AppRoutes {
  static const splash = '/splash';
  static const home = '/';
  static const explore = '/explore';
  static const radio = '/radio';
  static const library = '/library';
  static const search = '/search';
  static const playlists = '/playlists';
  static const favorites = '/favorites';
  static const settings = '/settings';
  static const player = '/player';
  static const album = '/album';
  static const artist = '/artist';
  static const songDetails = '/song-details';
  static const queue = '/queue';
  static const statistics = '/statistics';
  static const recap = '/recap';
  static const playlistDetail = '/playlist-detail';
  static const ytmPlaylist = '/ytm-playlist';
  static const history = '/history';
  static const equalizer = '/equalizer';
  static const lyrics = '/lyrics';
  static const spotifyTransfer = '/settings/spotify-transfer';
}

class AppNavigationItem {
  const AppNavigationItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.route,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String route;
}

const List<AppNavigationItem> appNavigationItems = <AppNavigationItem>[
  AppNavigationItem(
    label: 'Home',
    icon: Icons.home_outlined,
    selectedIcon: Icons.home_rounded,
    route: AppRoutes.home,
  ),
  AppNavigationItem(
    label: 'New',
    icon: Icons.grid_view_outlined,
    selectedIcon: Icons.grid_view_rounded,
    route: AppRoutes.explore,
  ),
  AppNavigationItem(
    label: 'Radio',
    icon: Icons.radio_outlined,
    selectedIcon: Icons.radio_rounded,
    route: AppRoutes.radio,
  ),
  AppNavigationItem(
    label: 'Library',
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
    route: AppRoutes.library,
  ),
  AppNavigationItem(
    label: 'Search',
    icon: Icons.search_outlined,
    selectedIcon: Icons.search_rounded,
    route: AppRoutes.search,
  ),
];
