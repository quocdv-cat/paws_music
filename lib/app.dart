import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import 'core/routes/app_router.dart';
import 'core/theme/app_theme.dart';
import 'providers/library_provider.dart';
import 'providers/player_provider.dart';
import 'providers/settings_provider.dart';
import 'repositories/settings_repository.dart';

class App extends ConsumerStatefulWidget {
  const App({super.key});

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runStartupTasks());
    });
  }

  Future<void> _runStartupTasks() async {
    if (!mounted) return;
    try {
      final playerService = ref.read(audioPlayerServiceProvider);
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
