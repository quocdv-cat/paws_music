import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/database/app_database.dart';
import 'album_repository.dart';
import 'artist_repository.dart';
import 'playlist_repository.dart';
import 'song_repository.dart';

class AppearanceSettings {
  const AppearanceSettings({
    this.usePureBlack = false,
    this.useGlassEffect = true,
    this.glassBlur = 16.0,
    this.glassOpacity = 0.18,
  });

  final bool usePureBlack;
  final bool useGlassEffect;
  final double glassBlur;
  final double glassOpacity;

  AppearanceSettings copyWith({
    bool? usePureBlack,
    bool? useGlassEffect,
    double? glassBlur,
    double? glassOpacity,
  }) {
    return AppearanceSettings(
      usePureBlack: usePureBlack ?? this.usePureBlack,
      useGlassEffect: useGlassEffect ?? this.useGlassEffect,
      glassBlur: (glassBlur ?? this.glassBlur).clamp(0.0, 30.0),
      glassOpacity: (glassOpacity ?? this.glassOpacity).clamp(0.05, 0.50),
    );
  }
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
  static const _keyResumePlayback = 'settings_resume_playback';
  static const _keyAutoPlay = 'settings_auto_play';
  static const _keyRememberQueue = 'settings_remember_queue';
  static const _keyDefaultShuffle = 'settings_default_shuffle';
  static const _keyDefaultRepeat = 'settings_default_repeat';
  static const _keyEnableNotification = 'settings_enable_notification';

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
      glassBlur: (prefs.getDouble(_keyGlassBlur) ?? 16.0).clamp(0.0, 30.0),
      glassOpacity: (prefs.getDouble(_keyGlassOpacity) ?? 0.18).clamp(0.05, 0.50),
    );
  }

  Future<void> saveAppearanceSettings(AppearanceSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyPureBlack, settings.usePureBlack);
    await prefs.setBool(_keyGlassEffect, settings.useGlassEffect);
    await prefs.setDouble(_keyGlassBlur, settings.glassBlur);
    await prefs.setDouble(_keyGlassOpacity, settings.glassOpacity);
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
    ).getSingle();
    final albumCount = albumCountQuery.read<int>('c');

    final artistCountQuery = await database.customSelect(
      'SELECT COUNT(DISTINCT artist) as c FROM music_songs;',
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
      if (filePath != null && filePath.isNotEmpty) {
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

  Future<int> removeMissingSongs() async {
    if (songRepository != null) {
      return songRepository!.removeMissingSongs();
    }

    final query = database.selectOnly(database.musicSongs)
      ..addColumns([database.musicSongs.id, database.musicSongs.filePath]);
    final rows = await query.get();

    final missingIds = <String>[];
    for (final row in rows) {
      final id = row.read(database.musicSongs.id);
      final filePath = row.read(database.musicSongs.filePath);
      if (id != null && filePath != null && filePath.isNotEmpty) {
        final isRemote = filePath.startsWith('ytm://') ||
            filePath.startsWith('content://') ||
            filePath.startsWith('http://') ||
            filePath.startsWith('https://');
        if (!isRemote && !File(filePath).existsSync()) {
          missingIds.add(id);
        }
      }
    }

    if (missingIds.isEmpty) return 0;

    await database.batch((batch) {
      for (final id in missingIds) {
        batch.deleteWhere(database.musicSongs, (tbl) => tbl.id.equals(id));
      }
    });

    return missingIds.length;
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
  }
}

