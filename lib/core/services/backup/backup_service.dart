import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../audio/equalizer_service.dart';
import '../database/app_database.dart';

class BackupRestoreResult {
  const BackupRestoreResult({
    required this.playlistsRestored,
    required this.favoritesRestored,
    this.lyricsRestored = 0,
    this.metadataRestored = 0,
  });

  final int playlistsRestored;
  final int favoritesRestored;
  final int lyricsRestored;
  final int metadataRestored;
}

class BackupService {
  BackupService(
    this._database, {
    Future<Directory> Function()? documentsDirProvider,
  }) : _documentsDirProvider =
            documentsDirProvider ?? getApplicationDocumentsDirectory;

  final AppDatabase _database;
  final Future<Directory> Function() _documentsDirProvider;

  static const int minSupportedBackupVersion = 1;
  static const int currentBackupVersion = 2;
  static const int _maxBackupHistoryEntries = 500;
  static const int _maxRetainedBackupFiles = 5;
  static const int maxBackupLyricsBytes = 100 * 1024;
  static const int maxBackupLyricsEntries = 500;
  static const int _maxEqualizerBands = 32;
  static const int _maxPresetNameLength = 64;
  static const int _maxTagLength = 256;

  static const Set<String> _allowedThemeModes = {'system', 'light', 'dark'};
  static const Set<String> _allowedLanguages = {'en', 'vi'};
  static const Set<String> _allowedRepeatModes = {'off', 'all', 'one'};

  static const Map<String, ({double min, double max})> _doubleSettingBounds = {
    'settings_glass_blur': (min: 0.0, max: 30.0),
    'settings_glass_opacity': (min: 0.05, max: 0.50),
    'settings_glow_intensity': (min: 0.0, max: 1.0),
    'settings_lyrics_animation_speed': (min: 0.7, max: 1.4),
    'settings_background_blur_intensity': (min: 0.0, max: 1.5),
  };

  static const List<String> _boolSettingKeys = [
    'settings_pure_black',
    'settings_glass_effect',
    'settings_enable_lyrics_animation',
    'settings_reduce_motion',
    'settings_resume_playback',
    'settings_auto_play',
    'settings_remember_queue',
    'settings_default_shuffle',
    'settings_enable_notification',
  ];

  static const List<String> _doubleSettingKeys = [
    'settings_glass_blur',
    'settings_glass_opacity',
    'settings_glow_intensity',
    'settings_lyrics_animation_speed',
    'settings_background_blur_intensity',
  ];

  static const List<String> _stringSettingKeys = [
    'settings_theme_mode',
    'settings_language',
    'settings_default_repeat',
  ];

  static const List<String> _intSettingKeys = [
    'lyrics_delay_ms',
  ];

  static String? _sanitizeTagString(dynamic raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.length <= _maxTagLength
        ? trimmed
        : trimmed.substring(0, _maxTagLength);
  }

  static int? _sanitizeBoundedInt(dynamic raw, int min, int max) {
    if (raw is! num || !raw.isFinite) return null;
    return raw.toInt().clamp(min, max);
  }

  static EqualizerState _sanitizeEqualizerMap(Map<dynamic, dynamic> rawMap) {
    final normalized = <String, dynamic>{};
    if (rawMap['enabled'] is bool) {
      normalized['enabled'] = rawMap['enabled'] as bool;
    }
    final rawPreset = rawMap['currentPreset'];
    if (rawPreset is String) {
      final trimmed = rawPreset.trim();
      if (trimmed.isNotEmpty) {
        normalized['currentPreset'] = trimmed.length <= _maxPresetNameLength
            ? trimmed
            : trimmed.substring(0, _maxPresetNameLength);
      }
    }
    final rawBands = rawMap['bands'];
    if (rawBands is List && rawBands.isNotEmpty) {
      normalized['bands'] = rawBands
          .take(_maxEqualizerBands)
          .map(
            (e) => e is num
                ? EqualizerState.clampBandGain(
                    e.toDouble(),
                    minDb: EqualizerState.minHardwareGainDb,
                    maxDb: EqualizerState.maxHardwareGainDb,
                  )
                : 0.0,
          )
          .toList(growable: false);
    }
    for (final unitKey in const ['bassBoost', 'virtualizer', 'reverb']) {
      final v = rawMap[unitKey];
      if (v is num && v.isFinite) {
        normalized[unitKey] = v.toDouble().clamp(0.0, 1.0);
      }
    }
    return EqualizerState.fromJson(normalized);
  }

  static bool _isSafeLyricsSongId(String songId) {
    return songId.isNotEmpty &&
        !songId.contains('/') &&
        !songId.contains(r'\') &&
        !songId.contains('..');
  }

  static Future<void> _writeFileAtomically(File target, String content) async {
    final tempFile = File(
      '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await tempFile.writeAsString(content, encoding: utf8, flush: true);
      await tempFile.rename(target.path);
    } catch (_) {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  Future<Directory?> _resolveLyricsDir({bool create = false}) async {
    try {
      final docs = await _documentsDirProvider();
      final dir = Directory(p.join(docs.path, 'lyrics'));
      if (await dir.exists()) return dir;
      if (create) {
        await dir.create(recursive: true);
        return dir;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readLyricsContent(File file) async {
    try {
      return await file.readAsString(encoding: utf8);
    } catch (_) {
      try {
        final bytes = await file.readAsBytes();
        return latin1.decode(bytes);
      } catch (_) {
        return null;
      }
    }
  }

  Future<Map<String, dynamic>> buildBackupPayload() async {
    final songs = await _database.select(_database.musicSongs).get();
    final playlists = await _database.select(_database.playlists).get();
    final entries = await _database.select(_database.playlistEntries).get();
    final positions = await _database.select(_database.playbackPositions).get();
    final historyRows = await (_database.select(_database.recentlyPlayedHistory)
          ..orderBy([
            (t) => OrderingTerm(expression: t.playedAt, mode: OrderingMode.desc),
          ])
          ..limit(_maxBackupHistoryEntries))
        .get();

    final favoritePaths = songs
        .where((s) => s.isFavorite)
        .map((s) => s.filePath)
        .toList();

    final songPathById = {for (final s in songs) s.id: s.filePath};

    final songMetadata = songs
        .where((s) => s.filePath.trim().isNotEmpty)
        .map((s) => {
              'filePath': s.filePath,
              'title': s.title,
              'artist': s.artist,
              'album': s.album,
              'albumArtist': s.albumArtist,
              'genre': s.genre,
              'year': s.year,
              'trackNumber': s.trackNumber,
              'discNumber': s.discNumber,
            })
        .toList();

    final songStats = songs
        .where(
          (s) => s.isFavorite || s.playCount > 0 || s.lastPlayed != null,
        )
        .map((s) => {
              'filePath': s.filePath,
              'playCount': s.playCount,
              'isFavorite': s.isFavorite,
              if (s.lastPlayed != null)
                'lastPlayed': s.lastPlayed!.toIso8601String(),
              'dateAdded': s.dateAdded.toIso8601String(),
            })
        .toList();

    final playlistMaps = playlists.map((pl) {
      final plEntries = entries
          .where((e) => e.playlistId == pl.id)
          .toList()
        ..sort((a, b) => a.position.compareTo(b.position));
      return {
        'id': pl.id,
        'name': pl.name,
        'description': pl.description,
        if (pl.cover != null) 'cover': pl.cover,
        'createdAt': pl.createdAt.toIso8601String(),
        'songPaths': plEntries
            .map((e) => songPathById[e.songId])
            .whereType<String>()
            .toList(),
      };
    }).toList();

    final positionMaps = positions
        .where((pos) => pos.positionMs > 0 && songPathById.containsKey(pos.songId))
        .map((pos) => {
              'filePath': songPathById[pos.songId]!,
              'positionMs': pos.positionMs,
              'lastUpdated': pos.lastUpdated.toIso8601String(),
            })
        .toList();

    final historyMaps = historyRows
        .where((h) => songPathById.containsKey(h.songId))
        .map((h) => {
              'filePath': songPathById[h.songId]!,
              'playedAt': h.playedAt.toIso8601String(),
            })
        .toList();

    final prefs = await SharedPreferences.getInstance();
    final eqJson = prefs.getString('paws_equalizer_settings');
    dynamic decodedEq;
    if (eqJson != null) {
      try {
        decodedEq = jsonDecode(eqJson);
      } catch (_) {}
    }

    final settingsMap = <String, dynamic>{};
    for (final key in _boolSettingKeys) {
      final v = prefs.getBool(key);
      if (v != null) settingsMap[key] = v;
    }
    for (final key in _doubleSettingKeys) {
      final v = prefs.getDouble(key);
      if (v != null && v.isFinite) settingsMap[key] = v;
    }
    for (final key in _stringSettingKeys) {
      final v = prefs.getString(key);
      if (v != null) settingsMap[key] = v;
    }
    for (final key in _intSettingKeys) {
      final v = prefs.getInt(key);
      if (v != null) settingsMap[key] = v;
    }

    final lyricsMap = <String, String>{};
    final lyricsDir = await _resolveLyricsDir();
    if (lyricsDir != null) {
      for (final song in songs) {
        if (lyricsMap.length >= maxBackupLyricsEntries) break;
        if (song.filePath.isEmpty || lyricsMap.containsKey(song.filePath)) {
          continue;
        }
        final lrcFile = File(p.join(lyricsDir.path, '${song.id}.lrc'));
        if (!await lrcFile.exists()) continue;
        try {
          final fileLength = await lrcFile.length();
          if (fileLength <= 0 || fileLength > maxBackupLyricsBytes) continue;
          final content = await _readLyricsContent(lrcFile);
          if (content == null || content.trim().isEmpty) continue;
          if (utf8.encode(content).length > maxBackupLyricsBytes) continue;
          lyricsMap[song.filePath] = content;
        } catch (_) {}
      }
    }

    return {
      'version': currentBackupVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'favorites': favoritePaths,
      'playlists': playlistMaps,
      'songStats': songStats,
      if (songMetadata.isNotEmpty) 'songMetadata': songMetadata,
      'playbackPositions': positionMaps,
      'history': historyMaps,
      'equalizer': ?decodedEq,
      if (settingsMap.isNotEmpty) 'settings': settingsMap,
      if (lyricsMap.isNotEmpty) 'lyrics': lyricsMap,
    };
  }

  Future<File> exportAndShareBackup() async {
    final payload = await buildBackupPayload();
    final dir = await _documentsDirProvider();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final file = File(p.join(dir.path, 'paws_music_backup_$ts.json'));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );

    await _cleanupOldBackupFiles(dir, keepFile: file.path);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: 'Pawse Library Backup',
      ),
    );
    return file;
  }

  Future<void> _cleanupOldBackupFiles(
    Directory dir, {
    required String keepFile,
  }) async {
    try {
      final backupFiles = <({File file, DateTime modified})>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File &&
            p.basename(entity.path).startsWith('paws_music_backup_') &&
            entity.path.endsWith('.json') &&
            entity.path != keepFile) {
          final stat = await entity.stat();
          backupFiles.add((file: entity, modified: stat.modified));
        }
      }
      if (backupFiles.length <= _maxRetainedBackupFiles - 1) return;
      backupFiles.sort((a, b) => b.modified.compareTo(a.modified));
      for (final old in backupFiles.skip(_maxRetainedBackupFiles - 1)) {
        try {
          await old.file.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<BackupRestoreResult?> importBackupFromPicker() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (picked.isEmpty) return null;
    final path = picked.first.path;
    if (path == null) return null;

    final content = await File(path).readAsString();
    return restoreFromJsonString(content);
  }

  Future<BackupRestoreResult> restoreFromJsonString(String jsonStr) async {
    final decoded = jsonDecode(jsonStr);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup JSON root must be an object.');
    }
    final data = decoded;
    final rawVersion = data['version'];
    if (rawVersion is! int ||
        rawVersion < minSupportedBackupVersion ||
        rawVersion > currentBackupVersion) {
      throw FormatException(
        'Unsupported backup version: $rawVersion. '
        'Supported versions: $minSupportedBackupVersion..$currentBackupVersion.',
      );
    }

    final allSongs = await _database.select(_database.musicSongs).get();
    final songByPath = {
      for (final s in allSongs) s.filePath.toLowerCase(): s,
    };

    var favoritesRestored = 0;
    var playlistsRestored = 0;
    var metadataRestored = 0;
    final restoredFavoriteIds = <String>{};

    await _database.transaction(() async {
      // 1. Restore favorites list (v1 & v2)
      final favPaths = (data['favorites'] as List<dynamic>? ?? [])
          .whereType<String>()
          .map((e) => e.toLowerCase());
      for (final path in favPaths) {
        final song = songByPath[path];
        if (song != null && restoredFavoriteIds.add(song.id)) {
          await (_database.update(_database.musicSongs)
                ..where((t) => t.id.equals(song.id)))
              .write(const MusicSongsCompanion(isFavorite: Value(true)));
          favoritesRestored++;
        }
      }

      // 2. Restore songStats (v2)
      final songStats = data['songStats'] as List<dynamic>? ?? const [];
      for (final statItem in songStats) {
        if (statItem is! Map<String, dynamic>) continue;
        final fp = statItem['filePath'] as String?;
        if (fp == null || fp.isEmpty) continue;
        final song = songByPath[fp.toLowerCase()];
        if (song == null) continue;

        final restoredPlayCount = (statItem['playCount'] as num?)?.toInt() ?? 0;
        final restoredIsFavorite = statItem['isFavorite'] as bool? ?? false;
        final restoredLastPlayed = statItem['lastPlayed'] is String
            ? DateTime.tryParse(statItem['lastPlayed'] as String)
            : null;

        final mergedPlayCount = math.max(song.playCount, restoredPlayCount);
        final mergedFavorite = song.isFavorite || restoredIsFavorite;
        DateTime? mergedLastPlayed = song.lastPlayed;
        if (restoredLastPlayed != null &&
            (mergedLastPlayed == null ||
                restoredLastPlayed.isAfter(mergedLastPlayed))) {
          mergedLastPlayed = restoredLastPlayed;
        }

        await (_database.update(_database.musicSongs)
              ..where((t) => t.id.equals(song.id)))
            .write(
          MusicSongsCompanion(
            playCount: Value(mergedPlayCount),
            isFavorite: Value(mergedFavorite),
            lastPlayed: Value(mergedLastPlayed),
          ),
        );

        if (restoredIsFavorite && restoredFavoriteIds.add(song.id)) {
          favoritesRestored++;
        }
      }

      // 3. Restore playlists and entries with collision-safe position offset
      final playlists = data['playlists'] as List<dynamic>? ?? [];
      for (final item in playlists) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id'] as String?;
        final name = item['name'] as String?;
        if (id == null || id.trim().isEmpty || name == null || name.trim().isEmpty) {
          continue;
        }

        final createdAt = item['createdAt'] is String
            ? DateTime.tryParse(item['createdAt'] as String)
            : null;

        await _database.into(_database.playlists).insert(
              PlaylistsCompanion(
                id: Value(id),
                name: Value(name),
                description: Value(item['description'] as String? ?? ''),
                cover: item['cover'] is String
                    ? Value(item['cover'] as String)
                    : const Value.absent(),
                createdAt: createdAt != null
                    ? Value(createdAt)
                    : const Value.absent(),
              ),
              mode: InsertMode.insertOrIgnore,
            );

        // Compute nextPos from existing max(position) in this playlist so entries
        // restored into a pre-populated playlist never collide on position 0.
        final maxPosExpr = _database.playlistEntries.position.max();
        final maxRow = await (_database.selectOnly(_database.playlistEntries)
              ..where(_database.playlistEntries.playlistId.equals(id))
              ..addColumns([maxPosExpr]))
            .getSingleOrNull();
        var nextPos = (maxRow?.read(maxPosExpr) ?? -1) + 1;

        final existingEntryRows = await (_database.select(_database.playlistEntries)
              ..where((e) => e.playlistId.equals(id)))
            .get();
        final existingSongIds = existingEntryRows.map((e) => e.songId).toSet();

        final songPaths = (item['songPaths'] as List<dynamic>? ?? [])
            .whereType<String>();
        for (final sp in songPaths) {
          final song = songByPath[sp.toLowerCase()];
          if (song != null && existingSongIds.add(song.id)) {
            await _database.into(_database.playlistEntries).insert(
                  PlaylistEntriesCompanion(
                    playlistId: Value(id),
                    songId: Value(song.id),
                    position: Value(nextPos++),
                  ),
                  mode: InsertMode.insertOrIgnore,
                );
          }
        }
        playlistsRestored++;
      }

      // 4. Restore playback positions (v2)
      final posItems = data['playbackPositions'] as List<dynamic>? ?? const [];
      for (final item in posItems) {
        if (item is! Map<String, dynamic>) continue;
        final fp = item['filePath'] as String?;
        final positionMs = (item['positionMs'] as num?)?.toInt() ?? 0;
        if (fp == null || fp.isEmpty || positionMs <= 0) continue;
        final song = songByPath[fp.toLowerCase()];
        if (song == null) continue;

        final restoredUpdated = item['lastUpdated'] is String
            ? DateTime.tryParse(item['lastUpdated'] as String)
            : null;
        final existing = await (_database.select(_database.playbackPositions)
              ..where((p) => p.songId.equals(song.id)))
            .getSingleOrNull();
        if (existing != null &&
            restoredUpdated != null &&
            !restoredUpdated.isAfter(existing.lastUpdated)) {
          continue;
        }

        await _database.into(_database.playbackPositions).insertOnConflictUpdate(
              PlaybackPositionsCompanion(
                songId: Value(song.id),
                positionMs: Value(positionMs),
                lastUpdated: Value(restoredUpdated ?? DateTime.now()),
              ),
            );
      }

      // 5. Restore history (v2)
      final histItems = data['history'] as List<dynamic>? ?? const [];
      if (histItems.isNotEmpty) {
        final existingHistory =
            await _database.select(_database.recentlyPlayedHistory).get();
        final existingKeys = {
          for (final h in existingHistory)
            '${h.songId}:${h.playedAt.millisecondsSinceEpoch ~/ 1000}',
        };
        for (final item in histItems) {
          if (item is! Map<String, dynamic>) continue;
          final fp = item['filePath'] as String?;
          final playedAt = item['playedAt'] is String
              ? DateTime.tryParse(item['playedAt'] as String)
              : null;
          if (fp == null || fp.isEmpty || playedAt == null) continue;
          final song = songByPath[fp.toLowerCase()];
          if (song == null) continue;

          final key = '${song.id}:${playedAt.millisecondsSinceEpoch ~/ 1000}';
          if (!existingKeys.add(key)) continue;
          await _database.into(_database.recentlyPlayedHistory).insert(
                RecentlyPlayedHistoryCompanion(
                  songId: Value(song.id),
                  playedAt: Value(playedAt),
                ),
              );
        }
      }

      // 6. Restore user-edited song metadata tags (v2+)
      final rawMetadata = data['songMetadata'] as List<dynamic>? ?? const [];
      for (final item in rawMetadata) {
        if (item is! Map) continue;
        final fp = item['filePath'];
        if (fp is! String || fp.trim().isEmpty) continue;
        final song = songByPath[fp.toLowerCase()];
        if (song == null) continue;

        final title = _sanitizeTagString(item['title']);
        final artist = _sanitizeTagString(item['artist']);
        final album = _sanitizeTagString(item['album']);
        final albumArtist = _sanitizeTagString(item['albumArtist']);
        final genre = _sanitizeTagString(item['genre']);
        final year = _sanitizeBoundedInt(item['year'], 0, 9999);
        final trackNumber = _sanitizeBoundedInt(item['trackNumber'], 0, 9999);
        final discNumber = _sanitizeBoundedInt(item['discNumber'], 0, 999);

        final hasAnyChange = (title != null && title != song.title) ||
            (artist != null && artist != song.artist) ||
            (album != null && album != song.album) ||
            (albumArtist != null && albumArtist != song.albumArtist) ||
            (genre != null && genre != song.genre) ||
            (year != null && year != song.year) ||
            (trackNumber != null && trackNumber != song.trackNumber) ||
            (discNumber != null && discNumber != song.discNumber);
        if (!hasAnyChange) continue;

        await (_database.update(_database.musicSongs)
              ..where((t) => t.id.equals(song.id)))
            .write(
          MusicSongsCompanion(
            title: title != null ? Value(title) : const Value.absent(),
            artist: artist != null ? Value(artist) : const Value.absent(),
            album: album != null ? Value(album) : const Value.absent(),
            albumArtist:
                albumArtist != null ? Value(albumArtist) : const Value.absent(),
            genre: genre != null ? Value(genre) : const Value.absent(),
            year: year != null ? Value(year) : const Value.absent(),
            trackNumber:
                trackNumber != null ? Value(trackNumber) : const Value.absent(),
            discNumber:
                discNumber != null ? Value(discNumber) : const Value.absent(),
          ),
        );
        metadataRestored++;
      }
    });

    final rawEq = data['equalizer'];
    if (rawEq is Map) {
      try {
        final sanitizedEq = _sanitizeEqualizerMap(rawEq);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'paws_equalizer_settings',
          jsonEncode(sanitizedEq.toJson()),
        );
      } catch (_) {}
    }

    if (data['settings'] is Map) {
      final settings = data['settings'] as Map;
      try {
        final prefs = await SharedPreferences.getInstance();
        for (final key in _boolSettingKeys) {
          final v = settings[key];
          if (v is bool) await prefs.setBool(key, v);
        }
        for (final key in _doubleSettingKeys) {
          final v = settings[key];
          final bounds = _doubleSettingBounds[key];
          if (v is num && v.toDouble().isFinite && bounds != null) {
            await prefs.setDouble(
              key,
              v.toDouble().clamp(bounds.min, bounds.max).toDouble(),
            );
          }
        }
        for (final key in _stringSettingKeys) {
          final v = settings[key];
          if (v is! String) continue;
          final allowed = switch (key) {
            'settings_theme_mode' => _allowedThemeModes,
            'settings_language' => _allowedLanguages,
            'settings_default_repeat' => _allowedRepeatModes,
            _ => null,
          };
          if (allowed != null && allowed.contains(v)) {
            await prefs.setString(key, v);
          }
        }
        for (final key in _intSettingKeys) {
          final v = settings[key];
          if (v is int && key == 'lyrics_delay_ms') {
            await prefs.setInt(key, v.clamp(-3000, 3000));
          }
        }
      } catch (_) {}
    }

    var lyricsRestored = 0;
    final rawLyrics = data['lyrics'];
    if (rawLyrics is Map) {
      final lyricsDir = await _resolveLyricsDir(create: true);
      if (lyricsDir != null) {
        for (final entry in rawLyrics.entries) {
          if (lyricsRestored >= maxBackupLyricsEntries) break;
          final key = entry.key;
          final value = entry.value;
          if (key is! String || value is! String) continue;
          final filePath = key.trim();
          if (filePath.isEmpty || value.trim().isEmpty) continue;
          if (utf8.encode(value).length > maxBackupLyricsBytes) continue;

          final song = songByPath[filePath.toLowerCase()];
          if (song == null || !_isSafeLyricsSongId(song.id)) continue;

          try {
            final lrcFile = File(p.join(lyricsDir.path, '${song.id}.lrc'));
            await _writeFileAtomically(lrcFile, value);
            lyricsRestored++;
          } catch (_) {}
        }
      }
    }

    return BackupRestoreResult(
      playlistsRestored: playlistsRestored,
      favoritesRestored: favoritesRestored,
      lyricsRestored: lyricsRestored,
      metadataRestored: metadataRestored,
    );
  }
}
