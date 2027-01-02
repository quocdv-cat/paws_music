import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/database/app_database.dart';
import '../core/services/media/artwork_disk_cache.dart';
import 'album_repository.dart';
import 'artist_repository.dart';
import 'playlist_repository.dart';
import 'song_repository.dart';

double _clampFiniteDouble(
  double? value,
  double fallback,
  double min,
  double max,
) {
  if (value == null || !value.isFinite) return fallback;
  return value.clamp(min, max).toDouble();
}

class AppearanceSettings {
  const AppearanceSettings({
    this.usePureBlack = false,
    this.useGlassEffect = true,
    this.glassBlur = 16.0,
    this.glassOpacity = 0.18,
    this.enableLyricsAnimation = true,
    this.reduceMotion = false,
    this.glowIntensity = 0.75,
    this.lyricsAnimationSpeed = 1.0,
    this.backgroundBlurIntensity = 1.0,
    this.animatedArtwork = false,
    this.liveLyricsInNotification = false,
  });

  final bool usePureBlack;
  final bool useGlassEffect;
  final double glassBlur;
  final double glassOpacity;
  final bool enableLyricsAnimation;
  final bool reduceMotion;
  final double glowIntensity;
  final double lyricsAnimationSpeed;
  final double backgroundBlurIntensity;
  final bool animatedArtwork;
  final bool liveLyricsInNotification;

  AppearanceSettings copyWith({
    bool? usePureBlack,
    bool? useGlassEffect,
    double? glassBlur,
    double? glassOpacity,
    bool? enableLyricsAnimation,
    bool? reduceMotion,
    double? glowIntensity,
    double? lyricsAnimationSpeed,
    double? backgroundBlurIntensity,
    bool? animatedArtwork,
    bool? liveLyricsInNotification,
  }) {
    return AppearanceSettings(
      usePureBlack: usePureBlack ?? this.usePureBlack,
      useGlassEffect: useGlassEffect ?? this.useGlassEffect,
      glassBlur: _clampFiniteDouble(glassBlur, this.glassBlur, 0.0, 30.0),
      glassOpacity:
          _clampFiniteDouble(glassOpacity, this.glassOpacity, 0.05, 0.50),
      enableLyricsAnimation:
          enableLyricsAnimation ?? this.enableLyricsAnimation,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      glowIntensity:
          _clampFiniteDouble(glowIntensity, this.glowIntensity, 0.0, 1.0),
      lyricsAnimationSpeed: _clampFiniteDouble(
          lyricsAnimationSpeed, this.lyricsAnimationSpeed, 0.7, 1.4),
      backgroundBlurIntensity: _clampFiniteDouble(
          backgroundBlurIntensity, this.backgroundBlurIntensity, 0.0, 1.5),
      animatedArtwork: animatedArtwork ?? this.animatedArtwork,
      liveLyricsInNotification:
          liveLyricsInNotification ?? this.liveLyricsInNotification,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AppearanceSettings &&
        other.usePureBlack == usePureBlack &&
        other.useGlassEffect == useGlassEffect &&
        other.glassBlur == glassBlur &&
        other.glassOpacity == glassOpacity &&
        other.enableLyricsAnimation == enableLyricsAnimation &&
        other.reduceMotion == reduceMotion &&
        other.glowIntensity == glowIntensity &&
        other.lyricsAnimationSpeed == lyricsAnimationSpeed &&
        other.backgroundBlurIntensity == backgroundBlurIntensity &&
        other.animatedArtwork == animatedArtwork &&
        other.liveLyricsInNotification == liveLyricsInNotification;
  }

  @override
  int get hashCode => Object.hash(
        usePureBlack,
        useGlassEffect,
        glassBlur,
        glassOpacity,
        enableLyricsAnimation,
        reduceMotion,
        glowIntensity,
        lyricsAnimationSpeed,
        backgroundBlurIntensity,
        animatedArtwork,
        liveLyricsInNotification,
      );
}

class PlaybackSettings {
  const PlaybackSettings({
    this.resumePlayback = true,
    this.autoPlay = true,
    this.rememberQueue = true,
    this.defaultShuffle = false,
    this.defaultRepeat = 'off',
    this.enableNotification = true,
  });

  final bool resumePlayback;
  final bool autoPlay;
  final bool rememberQueue;
  final bool defaultShuffle;
  final String defaultRepeat; // 'off', 'all', 'one'
  final bool enableNotification;

  PlaybackSettings copyWith({
    bool? resumePlayback,
    bool? autoPlay,
    bool? rememberQueue,
    bool? defaultShuffle,
    String? defaultRepeat,
    bool? enableNotification,
  }) {
    return PlaybackSettings(
      resumePlayback: resumePlayback ?? this.resumePlayback,
      autoPlay: autoPlay ?? this.autoPlay,
      rememberQueue: rememberQueue ?? this.rememberQueue,
      defaultShuffle: defaultShuffle ?? this.defaultShuffle,
      defaultRepeat: defaultRepeat ?? this.defaultRepeat,
      enableNotification: enableNotification ?? this.enableNotification,
    );
  }
}

class StorageStats {
  const StorageStats({
    required this.songCount,
    required this.albumCount,
    required this.artistCount,
    required this.playlistCount,
    required this.totalBytes,
  });

  final int songCount;
  final int albumCount;
  final int artistCount;
  final int playlistCount;
  final int totalBytes;

  String get formattedStorageSize {
    if (totalBytes <= 0) return '0 B';
    const suffixes = ['B', 'KB', 'MB', 'GB', 'TB'];
    var bytes = totalBytes.toDouble();
    var i = 0;
    while (bytes >= 1024 && i < suffixes.length - 1) {
      bytes /= 1024;
      i++;
    }
    return '${bytes.toStringAsFixed(1)} ${suffixes[i]}';
  }
}

class FolderInfo {
  const FolderInfo({
    required this.path,
    required this.name,
    required this.songCount,
  });

  final String path;
  final String name;
  final int songCount;
}

class SettingsRepository {
  SettingsRepository({
    required this.database,
    required this.albumRepository,
    required this.artistRepository,
    required this.playlistRepository,
    this.songRepository,
  });

  final AppDatabase database;
  final AlbumRepository albumRepository;
  final ArtistRepository artistRepository;
  final PlaylistRepository playlistRepository;
  final SongRepository? songRepository;

  static const _keyThemeMode = 'settings_theme_mode';
  static const _keyLanguage = 'settings_language';
  static const _keyPureBlack = 'settings_pure_black';
  static const _keyGlassEffect = 'settings_glass_effect';
  static const _keyGlassBlur = 'settings_glass_blur';
  static const _keyGlassOpacity = 'settings_glass_opacity';
  static const _keyEnableLyricsAnimation = 'settings_enable_lyrics_animation';
  static const _keyReduceMotion = 'settings_reduce_motion';
  static const _keyGlowIntensity = 'settings_glow_intensity';
  static const _keyLyricsAnimationSpeed = 'settings_lyrics_animation_speed';
  static const _keyBackgroundBlurIntensity =
      'settings_background_blur_intensity';
  static const _keyAnimatedArtwork = 'appearance_animated_artwork';
  static const keyLiveLyricsInNotification = 'live_lyrics_in_notification';
  static const keyLyricsDelayPerOutput = 'lyrics_delay_per_output';
  static const keyAutoBluetoothLyricsOffset = 'auto_bluetooth_lyrics_offset';
  static const _keyResumePlayback = 'settings_resume_playback';
  static const _keyAutoPlay = 'settings_auto_play';
  static const _keyRememberQueue = 'settings_remember_queue';
  static const _keyDefaultShuffle = 'settings_default_shuffle';
  static const _keyDefaultRepeat = 'settings_default_repeat';
  static const _keyEnableNotification = 'settings_enable_notification';
  static const _keyYtmSyncHistory = 'settings_ytm_sync_history';
  static const _keyYtmServerQueueHandoff = 'settings_ytm_server_queue_handoff';
  static const _keyYtmPreferStudioAudio = 'settings_ytm_prefer_studio_audio';
  // Non-secret scrobbling prefs only. Tokens/secrets live in SecureSessionStore.
  static const _keyLastFmEnabled = 'settings_scrobble_lastfm_enabled';
  static const _keyLastFmUsername = 'settings_scrobble_lastfm_username';
  static const _keyListenBrainzEnabled =
      'settings_scrobble_listenbrainz_enabled';
  static const defaultJamRelayUrl =
      'wss://paws-jam-relay.dongquochn1-206.workers.dev';
  static const _keyJamRelayUrl = 'settings_jam_relay_url';
  static const keyYtmLastLocalPlaybackAtMs =
      'settings_ytm_last_local_playback_at_ms';

  // ==================== Theme & Appearance Preferences ====================

  Future<AppLanguage> getLanguage() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_keyLanguage) ?? 'en';
    return value == 'vi' ? AppLanguage.vi : AppLanguage.en;
  }

  Future<void> setLanguage(AppLanguage language) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLanguage, language == AppLanguage.vi ? 'vi' : 'en');
  }

  Future<AppearanceSettings> getAppearanceSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return AppearanceSettings(
      usePureBlack: prefs.getBool(_keyPureBlack) ?? false,
      useGlassEffect: prefs.getBool(_keyGlassEffect) ?? true,
      glassBlur:
          _clampFiniteDouble(prefs.getDouble(_keyGlassBlur), 16.0, 0.0, 30.0),
      glassOpacity: _clampFiniteDouble(
          prefs.getDouble(_keyGlassOpacity), 0.18, 0.05, 0.50),
      enableLyricsAnimation: prefs.getBool(_keyEnableLyricsAnimation) ?? true,
      reduceMotion: prefs.getBool(_keyReduceMotion) ?? false,
      glowIntensity:
          _clampFiniteDouble(prefs.getDouble(_keyGlowIntensity), 0.75, 0.0, 1.0),
      lyricsAnimationSpeed: _clampFiniteDouble(
          prefs.getDouble(_keyLyricsAnimationSpeed), 1.0, 0.7, 1.4),
      backgroundBlurIntensity: _clampFiniteDouble(
          prefs.getDouble(_keyBackgroundBlurIntensity), 1.0, 0.0, 1.5),
      animatedArtwork: prefs.getBool(_keyAnimatedArtwork) ?? false,
      liveLyricsInNotification:
          prefs.getBool(keyLiveLyricsInNotification) ?? false,
    );
  }

  Future<void> saveAppearanceSettings(AppearanceSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyPureBlack, settings.usePureBlack);
    await prefs.setBool(_keyGlassEffect, settings.useGlassEffect);
    await prefs.setDouble(_keyGlassBlur, settings.glassBlur);
    await prefs.setDouble(_keyGlassOpacity, settings.glassOpacity);
    await prefs.setBool(
        _keyEnableLyricsAnimation, settings.enableLyricsAnimation);
    await prefs.setBool(_keyReduceMotion, settings.reduceMotion);
    await prefs.setDouble(_keyGlowIntensity, settings.glowIntensity);
    await prefs.setDouble(
        _keyLyricsAnimationSpeed, settings.lyricsAnimationSpeed);
    await prefs.setDouble(
        _keyBackgroundBlurIntensity, settings.backgroundBlurIntensity);
    await prefs.setBool(_keyAnimatedArtwork, settings.animatedArtwork);
    await prefs.setBool(
      keyLiveLyricsInNotification,
      settings.liveLyricsInNotification,
    );
  }

  // ==================== Per-Output Lyrics Delay Preferences ====================

  Future<Map<String, int>> getLyricsDelayPerOutput() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(keyLyricsDelayPerOutput);
    if (raw == null || raw.trim().isEmpty) return const <String, int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const <String, int>{};
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final key = entry.key.trim();
        if (key.isEmpty) continue;
        final val = entry.value;
        if (val is num) {
          result[key] = val.round().clamp(-3000, 3000);
        }
      }
      return result;
    } catch (_) {
      return const <String, int>{};
    }
  }

  Future<void> setLyricsDelayPerOutput(Map<String, int> delays) async {
    final prefs = await SharedPreferences.getInstance();
    final sanitized = <String, int>{
      for (final entry in delays.entries)
        if (entry.key.trim().isNotEmpty)
          entry.key.trim(): entry.value.clamp(-3000, 3000),
    };
    await prefs.setString(keyLyricsDelayPerOutput, jsonEncode(sanitized));
  }

  Future<bool> getAutoBluetoothLyricsOffset() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(keyAutoBluetoothLyricsOffset) ?? false;
  }

  Future<void> setAutoBluetoothLyricsOffset(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(keyAutoBluetoothLyricsOffset, enabled);
  }

  Future<ThemeMode> getThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_keyThemeMode) ?? 'system';
    switch (value) {
      case 'dark':
        return ThemeMode.dark;
      case 'light':
        return ThemeMode.light;
      case 'system':
      default:
        return ThemeMode.system;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    final value = switch (mode) {
      ThemeMode.dark => 'dark',
      ThemeMode.light => 'light',
      ThemeMode.system => 'system',
    };
    await prefs.setString(_keyThemeMode, value);
  }

  // ==================== Playback Preferences ====================

  Future<PlaybackSettings> getPlaybackSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return PlaybackSettings(
      resumePlayback: prefs.getBool(_keyResumePlayback) ?? true,
      autoPlay: prefs.getBool(_keyAutoPlay) ?? true,
      rememberQueue: prefs.getBool(_keyRememberQueue) ?? true,
      defaultShuffle: prefs.getBool(_keyDefaultShuffle) ?? false,
      defaultRepeat: prefs.getString(_keyDefaultRepeat) ?? 'off',
      enableNotification: prefs.getBool(_keyEnableNotification) ?? true,
    );
  }

  Future<void> savePlaybackSettings(PlaybackSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyResumePlayback, settings.resumePlayback);
    await prefs.setBool(_keyAutoPlay, settings.autoPlay);
    await prefs.setBool(_keyRememberQueue, settings.rememberQueue);
    await prefs.setBool(_keyDefaultShuffle, settings.defaultShuffle);
    await prefs.setString(_keyDefaultRepeat, settings.defaultRepeat);
    await prefs.setBool(_keyEnableNotification, settings.enableNotification);
  }

  // ==================== YouTube Music Sync Preferences ====================

  Future<bool> getYtmSyncHistory() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyYtmSyncHistory) ?? true;
  }

  Future<void> setYtmSyncHistory(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyYtmSyncHistory, enabled);
  }

  Future<bool> getYtmPreferStudioAudio() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyYtmPreferStudioAudio) ?? true;
  }

  Future<void> setYtmPreferStudioAudio(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyYtmPreferStudioAudio, enabled);
  }

  // ==================== Scrobbling (non-secret flags only) ====================

  Future<bool> getLastFmEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyLastFmEnabled) ?? false;
  }

  Future<void> setLastFmEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyLastFmEnabled, enabled);
  }

  Future<String?> getLastFmUsername() async {
    final prefs = await SharedPreferences.getInstance();
    final v = prefs.getString(_keyLastFmUsername)?.trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  Future<void> setLastFmUsername(String? username) async {
    final prefs = await SharedPreferences.getInstance();
    final v = username?.trim() ?? '';
    if (v.isEmpty) {
      await prefs.remove(_keyLastFmUsername);
    } else {
      await prefs.setString(_keyLastFmUsername, v);
    }
  }

  Future<bool> getListenBrainzEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyListenBrainzEnabled) ?? false;
  }

  Future<void> setListenBrainzEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyListenBrainzEnabled, enabled);
  }

  Future<bool> getYtmServerQueueHandoff() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyYtmServerQueueHandoff) ?? true;
  }

  Future<void> setYtmServerQueueHandoff(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyYtmServerQueueHandoff, enabled);
  }

  // ==================== Real-time Jam ====================

  Future<String> getJamRelayUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyJamRelayUrl)?.trim() ?? '';
    return raw.isEmpty ? defaultJamRelayUrl : raw;
  }

  Future<void> setJamRelayUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      await prefs.remove(_keyJamRelayUrl);
    } else {
      await prefs.setString(_keyJamRelayUrl, trimmed);
    }
  }

  Future<DateTime?> getYtmLastLocalPlaybackAt() async {
    final prefs = await SharedPreferences.getInstance();
    final epochMs = prefs.getInt(keyYtmLastLocalPlaybackAtMs);
    if (epochMs == null || epochMs <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true);
  }

  Future<void> setYtmLastLocalPlaybackAt(DateTime? timestamp) async {
    final prefs = await SharedPreferences.getInstance();
    if (timestamp == null) {
      await prefs.remove(keyYtmLastLocalPlaybackAtMs);
    } else {
      await prefs.setInt(
        keyYtmLastLocalPlaybackAtMs,
        timestamp.toUtc().millisecondsSinceEpoch,
      );
    }
  }

  // ==================== Storage & Folders ====================

  Future<StorageStats> getStorageStats() async {
    final songCountCol = database.musicSongs.id.count();
    final totalBytesCol = database.musicSongs.fileSize.sum();
    final songStats = await (database.selectOnly(database.musicSongs)
          ..addColumns([songCountCol, totalBytesCol]))
        .getSingle();

    final songCount = songStats.read(songCountCol) ?? 0;
    final totalBytes = (songStats.read(totalBytesCol) ?? 0).toInt();

    final albumCountQuery = await database.customSelect(
      'SELECT COUNT(DISTINCT album) as c FROM music_songs;',
      readsFrom: {database.musicSongs},
    ).getSingle();
    final albumCount = albumCountQuery.read<int>('c');

    final artistCountQuery = await database.customSelect(
      'SELECT COUNT(DISTINCT artist) as c FROM music_songs;',
      readsFrom: {database.musicSongs},
    ).getSingle();
    final artistCount = artistCountQuery.read<int>('c');

    final playlistCountCol = database.playlists.id.count();
    final playlistStats = await (database.selectOnly(database.playlists)
          ..addColumns([playlistCountCol]))
        .getSingle();
    final playlistCount = playlistStats.read(playlistCountCol) ?? 0;

    return StorageStats(
      songCount: songCount,
      albumCount: albumCount,
      artistCount: artistCount,
      playlistCount: playlistCount,
      totalBytes: totalBytes,
    );
  }

  Future<List<FolderInfo>> getScannedFolders() async {
    final query = database.selectOnly(database.musicSongs)
      ..addColumns([database.musicSongs.filePath]);
    final rows = await query.get();
    final folderMap = <String, int>{};

    for (final row in rows) {
      final filePath = row.read(database.musicSongs.filePath);
      if (filePath != null &&
          filePath.isNotEmpty &&
          !SongRepository.isRemoteOrContentUri(filePath)) {
        final file = File(filePath);
        final parentDir = file.parent.path;
        folderMap[parentDir] = (folderMap[parentDir] ?? 0) + 1;
      }
    }

    final list = folderMap.entries.map((e) {
      final name = e.key.split(Platform.pathSeparator).where((s) => s.isNotEmpty).lastOrNull ?? e.key;
      return FolderInfo(path: e.key, name: name, songCount: e.value);
    }).toList();

    list.sort((a, b) => b.songCount.compareTo(a.songCount));
    return list;
  }

  Future<int> removeMissingSongs({
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
    bool? scanCompleted,
  }) async {
    final repo = songRepository ?? SongRepository(database);
    return repo.removeMissingSongs(
      checkStoragePermission: checkStoragePermission,
      fileStatusProber: fileStatusProber,
      force: force,
      preserveReferencedSongs: preserveReferencedSongs,
      scanCompleted: scanCompleted,
    );
  }

  Future<MissingSongCleanupReport> removeMissingSongsDetailed({
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
    bool? scanCompleted,
  }) async {
    final repo = songRepository ?? SongRepository(database);
    return repo.removeMissingSongsDetailed(
      checkStoragePermission: checkStoragePermission,
      fileStatusProber: fileStatusProber,
      force: force,
      preserveReferencedSongs: preserveReferencedSongs,
      scanCompleted: scanCompleted,
    );
  }

  Future<int> deduplicateSongs() async {
    if (songRepository != null) {
      return songRepository!.deduplicateSongs();
    }
    return 0;
  }

  Future<void> clearArtworkCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      if (await tempDir.exists()) {
        await for (final entity in tempDir.list(recursive: true, followLinks: false)) {
          if (entity is File && (entity.path.endsWith('.jpg') || entity.path.endsWith('.png'))) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
    await ArtworkDiskCache.instance.clearCache();
  }
}

