import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'core/constants/app_constants.dart';
import 'core/routes/app_router.dart';
import 'core/services/youtube/youtube_music_service.dart';
import 'core/theme/app_theme.dart';
import 'models/song.dart';
import 'providers/database_provider.dart';
import 'providers/library_provider.dart';
import 'providers/online_music_provider.dart';
import 'providers/player_provider.dart';
import 'providers/settings_provider.dart';
import 'repositories/settings_repository.dart';

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  StreamSubscription<bool>? _notificationClickSub;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
      try {
        _notificationClickSub =
            AudioService.notificationClicked.listen((clicked) {
          if (!mounted || !clicked) return;
          final song = ref.read(audioPlayerServiceProvider).currentState.currentSong;
          if (song == null) return;
          final currentPath =
              AppRouter.router.routerDelegate.currentConfiguration.uri.path;
          if (currentPath != AppRoutes.player) {
            AppRouter.router.push(AppRoutes.player);
          }
        });
      } catch (_) {}
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runStartupTasks());
    });
  }

  @override
  void dispose() {
    _notificationClickSub?.cancel();
    super.dispose();
  }

  Future<void> _runStartupTasks() async {
    if (!mounted) return;
    try {
      final playerService = ref.read(audioPlayerServiceProvider);
      playerService.smartQueueResolver = _resolveSmartQueueTracks;
      await playerService.ensureInitialized();
      if (!mounted) return;

      final settings =
          await ref.read(settingsRepositoryProvider).getPlaybackSettings();
      if (!mounted) return;

      await playerService.applyPlaybackSettings(
        resumePlayback: settings.resumePlayback,
        autoPlay: settings.autoPlay,
        rememberQueue: settings.rememberQueue,
        defaultShuffle: settings.defaultShuffle,
        defaultRepeat: settings.defaultRepeat,
        enableNotification: settings.enableNotification,
      );
      if (!mounted) return;

      if (settings.rememberQueue &&
          settings.resumePlayback &&
          !playerService.hasUserInteraction) {
        final song = playerService.currentState.currentSong;
        if (song != null) {
          int? fallbackPositionMs;
          if (playerService.currentState.position == Duration.zero) {
            try {
              fallbackPositionMs = await ref
                  .read(playbackPositionRepositoryProvider)
                  .getPosition(song.id);
            } catch (_) {}
          }
          if (!mounted) return;
          await playerService.resumeOnStartup(
            fallbackPositionMs: fallbackPositionMs,
          );
        }
      }

      if (!kIsWeb &&
          Platform.isAndroid &&
          !Platform.environment.containsKey('FLUTTER_TEST') &&
          settings.enableNotification) {
        await _requestNotificationPermissionGracefully();
      }
    } catch (_) {
      // Ignore startup errors in unit/widget test environments without platform channels.
    }
  }

  Future<List<Song>> _resolveSmartQueueTracks(
    Song currentSong,
    List<Song> currentQueue,
  ) async {
    final existingIds = currentQueue.map((s) => s.id).toSet();
    final existingPaths = currentQueue.map((s) => s.filePath).toSet();
    final isOnlineSeed =
        YouTubeMusicService.extractVideoId(currentSong.filePath) != null;

    if (isOnlineSeed) {
      try {
        final related = await ref
            .read(youtubeBackendProvider)
            .getRelatedTracksForSong(currentSong, limit: 15);
        final filtered = related
            .where((s) =>
                !existingIds.contains(s.id) &&
                !existingPaths.contains(s.filePath))
            .toList(growable: false);
        if (filtered.isNotEmpty) return filtered;
      } catch (_) {}
    }

    try {
      final allSongs = await ref.read(songRepositoryProvider).getAllSongs();
      final seedArtist = currentSong.artist.trim().toLowerCase();
      final seedGenre = currentSong.genre.trim().toLowerCase();
      final localCandidates = <Song>[];
      final fallbackCandidates = <Song>[];

      for (final song in allSongs) {
        if (song.duration <= 0 || song.filePath.trim().isEmpty) continue;
        if (existingIds.contains(song.id) ||
            existingPaths.contains(song.filePath)) {
          continue;
        }
        final sameArtist =
            seedArtist.isNotEmpty && song.artist.trim().toLowerCase() == seedArtist;
        final sameGenre =
            seedGenre.isNotEmpty && song.genre.trim().toLowerCase() == seedGenre;
        if (sameArtist || sameGenre) {
          localCandidates.add(song);
        } else {
          fallbackCandidates.add(song);
        }
      }

      if (localCandidates.isNotEmpty) {
        return localCandidates.take(15).toList(growable: false);
      }
      if (fallbackCandidates.isNotEmpty) {
        return fallbackCandidates.take(10).toList(growable: false);
      }
    } catch (_) {}

    if (!isOnlineSeed) {
      try {
        final related = await ref
            .read(youtubeBackendProvider)
            .getRelatedTracksForSong(currentSong, limit: 10);
        return related
            .where((s) =>
                !existingIds.contains(s.id) &&
                !existingPaths.contains(s.filePath))
            .toList(growable: false);
      } catch (_) {}
    }
    return const [];
  }

  Future<void> _requestNotificationPermissionGracefully() async {
    try {
      final status = await Permission.notification.status;
      if (status.isDenied) {
        await Permission.notification.request();
      }
    } catch (_) {
      // Non-blocking: ignore if permission channel is unavailable.
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final appearance =
        ref.watch(appearanceSettingsProvider).value ?? const AppearanceSettings();

    return MaterialApp.router(
      title: 'Pawse',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme:
          appearance.usePureBlack ? AppTheme.oledDarkTheme : AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: AppRouter.router,
    );
  }
}
