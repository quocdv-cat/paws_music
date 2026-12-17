import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'core/constants/app_constants.dart';
import 'core/routes/app_router.dart';
import 'core/services/youtube/youtube_backend.dart';
import 'core/services/youtube/youtube_music_service.dart';
import 'core/theme/app_theme.dart';
import 'models/song.dart';
import 'providers/database_provider.dart';
import 'providers/library_provider.dart';
import 'providers/online_music_provider.dart';
import 'providers/player_provider.dart';
import 'providers/settings_provider.dart';
import 'repositories/settings_repository.dart';
import 'widgets/artwork_image.dart';

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> with WidgetsBindingObserver {
  StreamSubscription<bool>? _notificationClickSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _trimImageCaches();
    }
  }

  @override
  void didHaveMemoryPressure() {
    _trimImageCaches();
  }

  void _trimImageCaches() {
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (_) {}
    ArtworkImage.clearContentArtworkCache();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notificationClickSub?.cancel();
    super.dispose();
  }

  Future<void> _runStartupTasks() async {
    if (!mounted) return;
    try {
      final playerService = ref.read(audioPlayerServiceProvider);
      playerService.smartQueueResolver = _resolveSmartQueueTracks;
      playerService.queueSongHydrator = (ids) async {
        final songs = await ref.read(songRepositoryProvider).getSongsByIds(ids);
        return {for (final s in songs) s.id: s};
      };
      await playerService.ensureInitialized();
      unawaited(YouTubeBackend.instance.cleanupOrphanPartFiles());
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
        markUserInteraction: false,
      );
      if (!mounted) return;

      if (settings.rememberQueue && !playerService.hasUserInteraction) {
        await playerService.restorePersistedQueueIfNeeded();
      }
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
      final localCandidates =
          await ref.read(songRepositoryProvider).getSmartQueueCandidates(
                seedArtist: currentSong.artist,
                seedGenre: currentSong.genre,
                excludeIds: existingIds,
                excludePaths: existingPaths,
                limit: 15,
              );
      if (localCandidates.isNotEmpty) {
        return localCandidates;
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
