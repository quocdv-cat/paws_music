import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/audio/audio_player_service.dart';
import '../core/services/audio/sleep_timer_service.dart';
import '../repositories/settings_repository.dart';
import 'database_provider.dart';
import 'discovery_provider.dart';
import 'library_provider.dart';

// ==================== Repository Provider ====================

final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final songRepo = ref.watch(songRepositoryProvider);
  final albumRepo = ref.watch(albumRepositoryProvider);
  final artistRepo = ref.watch(artistRepositoryProvider);
  final playlistRepo = ref.watch(playlistRepositoryProvider);

  return SettingsRepository(
    database: db,
    songRepository: songRepo,
    albumRepository: albumRepo,
    artistRepository: artistRepo,
    playlistRepository: playlistRepo,
  );
});

// ==================== ThemeMode Notifier ====================

class ThemeModeNotifier extends AsyncNotifier<ThemeMode> {
  @override
  Future<ThemeMode> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getThemeMode();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final repo = ref.read(settingsRepositoryProvider);
    await repo.setThemeMode(mode);
    state = AsyncValue.data(mode);
  }
}

final themeModeProvider =
    AsyncNotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

// ==================== Language & Appearance Notifiers ====================

class AppLanguageNotifier extends AsyncNotifier<AppLanguage> {
  @override
  Future<AppLanguage> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getLanguage();
  }

  Future<void> setLanguage(AppLanguage language) async {
    final repo = ref.read(settingsRepositoryProvider);
    await repo.setLanguage(language);
    state = AsyncValue.data(language);
  }
}

final appLanguageProvider =
    AsyncNotifierProvider<AppLanguageNotifier, AppLanguage>(
  AppLanguageNotifier.new,
);

final appStringsProvider = Provider<AppStrings>((ref) {
  final lang = ref.watch(appLanguageProvider).value ?? AppLanguage.en;
  return AppStrings.of(lang);
});

class AppearanceSettingsNotifier extends AsyncNotifier<AppearanceSettings> {
  @override
  Future<AppearanceSettings> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getAppearanceSettings();
  }

  Future<void> updateSettings(AppearanceSettings settings) async {
    state = AsyncValue.data(settings);
    final repo = ref.read(settingsRepositoryProvider);
    await repo.saveAppearanceSettings(settings);
  }

  Future<void> togglePureBlack() async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(usePureBlack: !current.usePureBlack));
  }

  Future<void> toggleGlassEffect() async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(useGlassEffect: !current.useGlassEffect));
  }

  Future<void> setGlassBlur(double blur) async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(glassBlur: blur));
  }

  Future<void> setGlassOpacity(double opacity) async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(glassOpacity: opacity));
  }

  Future<void> toggleEnableLyricsAnimation() async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(
      current.copyWith(enableLyricsAnimation: !current.enableLyricsAnimation),
    );
  }

  Future<void> toggleReduceMotion() async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(
      current.copyWith(reduceMotion: !current.reduceMotion),
    );
  }

  Future<void> setGlowIntensity(double intensity) async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(glowIntensity: intensity));
  }

  Future<void> setLyricsAnimationSpeed(double speed) async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(lyricsAnimationSpeed: speed));
  }

  Future<void> setBackgroundBlurIntensity(double intensity) async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(current.copyWith(backgroundBlurIntensity: intensity));
  }
}

final appearanceSettingsProvider =
    AsyncNotifierProvider<AppearanceSettingsNotifier, AppearanceSettings>(
  AppearanceSettingsNotifier.new,
);

// ==================== PlaybackSettings Notifier ====================

class PlaybackSettingsNotifier extends AsyncNotifier<PlaybackSettings> {
  @override
  Future<PlaybackSettings> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getPlaybackSettings();
  }

  Future<void> updateSettings(PlaybackSettings newSettings) async {
    final repo = ref.read(settingsRepositoryProvider);
    await repo.savePlaybackSettings(newSettings);
    await AudioPlayerService.instance.applyPlaybackSettings(
      resumePlayback: newSettings.resumePlayback,
      autoPlay: newSettings.autoPlay,
      rememberQueue: newSettings.rememberQueue,
      defaultShuffle: newSettings.defaultShuffle,
      defaultRepeat: newSettings.defaultRepeat,
      enableNotification: newSettings.enableNotification,
    );
    state = AsyncValue.data(newSettings);
  }

  Future<void> toggleResumePlayback() async {
    final current = state.value ?? const PlaybackSettings();
    await updateSettings(current.copyWith(resumePlayback: !current.resumePlayback));
  }

  Future<void> toggleAutoPlay() async {
    final current = state.value ?? const PlaybackSettings();
    await updateSettings(current.copyWith(autoPlay: !current.autoPlay));
  }

  Future<void> toggleRememberQueue() async {
    final current = state.value ?? const PlaybackSettings();
    await updateSettings(current.copyWith(rememberQueue: !current.rememberQueue));
  }

  Future<void> toggleDefaultShuffle() async {
    final current = state.value ?? const PlaybackSettings();
    await updateSettings(current.copyWith(defaultShuffle: !current.defaultShuffle));
  }

  Future<void> setDefaultRepeat(String repeatMode) async {
    final current = state.value ?? const PlaybackSettings();
    await updateSettings(current.copyWith(defaultRepeat: repeatMode));
  }

  Future<void> toggleEnableNotification() async {
    final current = state.value ?? const PlaybackSettings();
    await updateSettings(current.copyWith(enableNotification: !current.enableNotification));
  }
}

final playbackSettingsProvider =
    AsyncNotifierProvider<PlaybackSettingsNotifier, PlaybackSettings>(
  PlaybackSettingsNotifier.new,
);

// ==================== Sleep Timer Providers ====================

final sleepTimerServiceProvider = Provider<SleepTimerService>((ref) {
  return SleepTimerService.instance;
});

final sleepTimerRemainingProvider = StreamProvider<Duration?>((ref) {
  final service = ref.watch(sleepTimerServiceProvider);
  return service.remainingStream;
});

// ==================== Storage & Library Insights ====================

final storageStatsProvider = FutureProvider<StorageStats>((ref) async {
  final repo = ref.watch(settingsRepositoryProvider);
  return repo.getStorageStats();
});

final scannedFoldersProvider = FutureProvider<List<FolderInfo>>((ref) async {
  final repo = ref.watch(settingsRepositoryProvider);
  return repo.getScannedFolders();
});

// ==================== Permissions Provider ====================

final permissionsStatusProvider = FutureProvider<Map<String, bool>>((ref) async {
  final audioStatus = await Permission.audio.status.isGranted;
  final storageStatus = await Permission.storage.status.isGranted;
  final notificationStatus = await Permission.notification.status.isGranted;

  return {
    'audio': audioStatus || storageStatus,
    'storage': storageStatus,
    'notification': notificationStatus,
  };
});

