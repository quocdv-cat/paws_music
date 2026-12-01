import 'package:flutter/material.dart';

abstract final class AppRoutes {
  static const splash = '/splash';
  static const home = '/';
  static const explore = '/explore';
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
  static const playlistDetail = '/playlist-detail';
  static const history = '/history';
  static const equalizer = '/equalizer';
  static const lyrics = '/lyrics';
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
    label: 'Explore',
    icon: Icons.explore_outlined,
    selectedIcon: Icons.explore_rounded,
    route: AppRoutes.explore,
  ),
  AppNavigationItem(
    label: 'Library',
    icon: Icons.library_music_outlined,
    selectedIcon: Icons.library_music_rounded,
    route: AppRoutes.library,
  ),
  AppNavigationItem(
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
    route: AppRoutes.settings,
  ),
];
