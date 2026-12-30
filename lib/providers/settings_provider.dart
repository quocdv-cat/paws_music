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
  Future<void> _persistQueue = Future<void>.value();

  @override
  Future<AppearanceSettings> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getAppearanceSettings();
  }

  Future<void> updateSettings(AppearanceSettings settings) {
    state = AsyncValue.data(settings);
    final repo = ref.read(settingsRepositoryProvider);
    final next = _persistQueue.then((_) => repo.saveAppearanceSettings(settings));
    _persistQueue = next.catchError((_) {});
    return next;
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

  Future<void> toggleAnimatedArtwork() async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(
      current.copyWith(animatedArtwork: !current.animatedArtwork),
    );
  }

  Future<void> setLiveLyricsInNotification(bool enabled) async {
    final current = state.value ?? const AppearanceSettings();
    await updateSettings(
      current.copyWith(liveLyricsInNotification: enabled),
    );
  }

  Future<void> toggleLiveLyricsInNotification() async {
    final current = state.value ?? const AppearanceSettings();
    await setLiveLyricsInNotification(!current.liveLyricsInNotification);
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

// ==================== YouTube Music Sync Notifiers ====================

class YtmSyncHistoryNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getYtmSyncHistory();
  }

  Future<void> setEnabled(bool enabled) async {
    state = AsyncValue.data(enabled);
    final repo = ref.read(settingsRepositoryProvider);
    await repo.setYtmSyncHistory(enabled);
  }

  Future<void> toggle() async {
    final current = state.value ?? true;
    await setEnabled(!current);
  }
}

final ytmSyncHistoryProvider =
    AsyncNotifierProvider<YtmSyncHistoryNotifier, bool>(
  YtmSyncHistoryNotifier.new,
);

class YtmPreferStudioAudioNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getYtmPreferStudioAudio();
  }

  Future<void> setEnabled(bool enabled) async {
    state = AsyncValue.data(enabled);
    final repo = ref.read(settingsRepositoryProvider);
    await repo.setYtmPreferStudioAudio(enabled);
  }
}

final ytmPreferStudioAudioProvider =
    AsyncNotifierProvider<YtmPreferStudioAudioNotifier, bool>(
  YtmPreferStudioAudioNotifier.new,
);

class LastFmEnabledNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      ref.watch(settingsRepositoryProvider).getLastFmEnabled();

  Future<void> setEnabled(bool enabled) async {
    state = AsyncValue.data(enabled);
    await ref.read(settingsRepositoryProvider).setLastFmEnabled(enabled);
  }
}

final lastFmEnabledProvider =
    AsyncNotifierProvider<LastFmEnabledNotifier, bool>(
  LastFmEnabledNotifier.new,
);

class LastFmUsernameNotifier extends AsyncNotifier<String?> {
  @override
  Future<String?> build() async =>
      ref.watch(settingsRepositoryProvider).getLastFmUsername();

  Future<void> setUsername(String? username) async {
    final v = username?.trim();
    state = AsyncValue.data((v == null || v.isEmpty) ? null : v);
    await ref.read(settingsRepositoryProvider).setLastFmUsername(username);
  }
}

final lastFmUsernameProvider =
    AsyncNotifierProvider<LastFmUsernameNotifier, String?>(
  LastFmUsernameNotifier.new,
);

class ListenBrainzEnabledNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      ref.watch(settingsRepositoryProvider).getListenBrainzEnabled();

  Future<void> setEnabled(bool enabled) async {
    state = AsyncValue.data(enabled);
    await ref.read(settingsRepositoryProvider).setListenBrainzEnabled(enabled);
  }
}

final listenBrainzEnabledProvider =
    AsyncNotifierProvider<ListenBrainzEnabledNotifier, bool>(
  ListenBrainzEnabledNotifier.new,
);

class YtmServerQueueHandoffNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final repo = ref.watch(settingsRepositoryProvider);
    return repo.getYtmServerQueueHandoff();
  }

  Future<void> setEnabled(bool enabled) async {
    state = AsyncValue.data(enabled);
    final repo = ref.read(settingsRepositoryProvider);
    await repo.setYtmServerQueueHandoff(enabled);
  }

  Future<void> toggle() async {
    final current = state.value ?? true;
    await setEnabled(!current);
  }
}

final ytmServerQueueHandoffProvider =
    AsyncNotifierProvider<YtmServerQueueHandoffNotifier, bool>(
  YtmServerQueueHandoffNotifier.new,
);

class JamRelayUrlNotifier extends AsyncNotifier<String> {
  @override
  Future<String> build() async =>
      ref.watch(settingsRepositoryProvider).getJamRelayUrl();

  Future<void> setUrl(String url) async {
    final trimmed = url.trim();
    final next =
        trimmed.isEmpty ? SettingsRepository.defaultJamRelayUrl : trimmed;
    state = AsyncValue.data(next);
    await ref.read(settingsRepositoryProvider).setJamRelayUrl(trimmed);
  }

  Future<void> reset() => setUrl('');
}

final jamRelayUrlProvider =
    AsyncNotifierProvider<JamRelayUrlNotifier, String>(
  JamRelayUrlNotifier.new,
);

// ==================== Sleep Timer Providers ====================

final sleepTimerServiceProvider = Provider<SleepTimerService>((ref) {
  final service = SleepTimerService.instance;
  ref.onDispose(service.cancel);
  return service;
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

