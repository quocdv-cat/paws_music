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
    this.warnings = const <String>[],
    this.failedOperationsCount = 0,
  });

  final int playlistsRestored;
  final int favoritesRestored;
  final int lyricsRestored;
  final int metadataRestored;
  final List<String> warnings;
  final int failedOperationsCount;

  bool get hasWarnings => warnings.isNotEmpty || failedOperationsCount > 0;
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
  static const int currentBackupVersion = 3;
  static const int _maxBackupHistoryEntries = 500;
  static const int _maxRetainedBackupFiles = 5;
  static const int maxBackupLyricsBytes = 100 * 1024;
  static const int maxBackupLyricsEntries = 500;
  static const int _maxEqualizerBands = 32;
  static const int _maxPresetNameLength = 64;
  static const int _maxTagLength = 256;
  static const int _maxLastFmUsernameLength = 64;
  static const int _maxJamRelayUrlLength = 512;
  static const int _maxLyricsDelayPerOutputEntries = 64;
  static const int _maxOutputKeyLength = 64;
  static const int _maxEpochMs = 4102444800000; // 2100-01-01T00:00:00Z
  static const int _maxSmartPlaylistRules = 100;
  static const int _maxSmartRuleIdLength = 128;
  static const int _maxSmartRuleNameLength = 128;
  static const int _maxSmartRuleConditions = 32;
  static const int _maxSmartRuleTextValueLength = 256;

  static int _atomicWriteNonce = 0;

  static final RegExp _controlCharsRegex = RegExp(r'[\x00-\x1F\x7F]');

  static const String _keyLastFmUsername = 'settings_scrobble_lastfm_username';
  static const String _keyJamRelayUrl = 'settings_jam_relay_url';
  static const String _keyLyricsDelayPerOutput = 'lyrics_delay_per_output';
  static const String _keyYtmLastLocalPlaybackAtMs =
      'settings_ytm_last_local_playback_at_ms';
  static const String _keyCustomSmartPlaylistRules =
      'custom_smart_playlist_rules_v1';

  static const Set<String> _allowedThemeModes = {'system', 'light', 'dark'};
  static const Set<String> _allowedLanguages = {'en', 'vi'};
  static const Set<String> _allowedRepeatModes = {'off', 'all', 'one'};
  static const Set<String> _allowedReplayGainModes = {'off', 'track', 'album'};
  static const Set<String> _allowedJamRelaySchemes = {
    'ws',
    'wss',
    'http',
    'https',
  };
  static const Set<String> _allowedSmartMatchModes = {'all', 'any'};
  static const Set<String> _allowedSmartSortBy = {
    'playCountDesc',
    'dateAddedDesc',
    'titleAsc',
    'durationDesc',
    'lastPlayedDesc',
  };
  static const Set<String> _allowedSmartRuleFields = {
    'artist',
    'genre',
    'minPlayCount',
    'maxPlayCount',
    'recentlyAdded',
    'minDuration',
    'favorite',
  };

  static const Map<String, ({double min, double max})> _doubleSettingBounds = {
    'settings_glass_blur': (min: 0.0, max: 30.0),
    'settings_glass_opacity': (min: 0.05, max: 0.50),
    'settings_glow_intensity': (min: 0.0, max: 1.0),
    'settings_lyrics_animation_speed': (min: 0.7, max: 1.4),
    'settings_background_blur_intensity': (min: 0.0, max: 1.5),
    'adv_playback_speed': (min: 0.25, max: 3.0),
    'adv_playback_pitch': (min: 0.5, max: 2.0),
  };

  static const Map<String, ({int min, int max})> _intSettingBounds = {
    'lyrics_delay_ms': (min: -3000, max: 3000),
    'adv_crossfade_seconds': (min: 0, max: 12),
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
    // v3 SettingsRepository bools
    'appearance_animated_artwork',
    'live_lyrics_in_notification',
    'auto_bluetooth_lyrics_offset',
    'settings_ytm_sync_history',
    'settings_ytm_server_queue_handoff',
    'settings_ytm_prefer_studio_audio',
    'settings_scrobble_lastfm_enabled',
    'settings_scrobble_listenbrainz_enabled',
    // v3 AdvancedPlaybackNotifier bools
    'adv_gapless_playback',
    'adv_skip_silence',
    'adv_sponsor_block',
    'adv_volume_normalization',
    'adv_smart_queue_enabled',
  ];

  static const List<String> _doubleSettingKeys = [
    'settings_glass_blur',
    'settings_glass_opacity',
    'settings_glow_intensity',
    'settings_lyrics_animation_speed',
    'settings_background_blur_intensity',
    // v3 AdvancedPlaybackNotifier doubles
    'adv_playback_speed',
    'adv_playback_pitch',
  ];

  static const List<String> _stringSettingKeys = [
    'settings_theme_mode',
    'settings_language',
    'settings_default_repeat',
    // v3 AdvancedPlaybackNotifier enum
    'adv_replay_gain_mode',
  ];

  static const List<String> _intSettingKeys = [
    'lyrics_delay_ms',
    // v3 AdvancedPlaybackNotifier int
    'adv_crossfade_seconds',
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
    if (raw < min) return null;
    if (raw > max) return max;
    return raw.toInt();
  }

  static int? _clampFiniteInt(dynamic raw, int min, int max) {
    if (raw is! num || !raw.isFinite) return null;
    if (raw <= min) return min;
    if (raw >= max) return max;
    return raw.round();
  }

  static int? _sanitizeEpochMs(dynamic raw) {
    if (raw is! num || !raw.isFinite || raw <= 0) return null;
    if (raw >= _maxEpochMs) return _maxEpochMs;
    final value = raw.round();
    return value <= 0 ? null : value;
  }

  static String? _sanitizeLastFmUsername(dynamic raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _controlCharsRegex.hasMatch(trimmed)) return null;
    return trimmed.length <= _maxLastFmUsernameLength
        ? trimmed
        : trimmed.substring(0, _maxLastFmUsernameLength);
  }

  static String? _sanitizeJamRelayUrl(dynamic raw) {
    if (raw is! String) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > _maxJamRelayUrlLength ||
        _controlCharsRegex.hasMatch(trimmed)) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasAuthority ||
        uri.host.trim().isEmpty ||
        !_allowedJamRelaySchemes.contains(uri.scheme.toLowerCase())) {
      return null;
    }
    return trimmed;
  }

  static Map<String, int>? _sanitizeLyricsDelayPerOutput(dynamic raw) {
    dynamic decoded = raw;
    if (raw is String) {
      if (raw.trim().isEmpty) return null;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    if (decoded is! Map) return null;

    final sanitized = <String, int>{};
    for (final entry in decoded.entries) {
      if (sanitized.length >= _maxLyricsDelayPerOutputEntries) break;
      final rawKey = entry.key;
      if (rawKey is! String) continue;
      final key = rawKey.trim();
      if (key.isEmpty ||
          key.length > _maxOutputKeyLength ||
          _controlCharsRegex.hasMatch(key)) {
        continue;
      }
      final delay = _clampFiniteInt(entry.value, -3000, 3000);
      if (delay == null) continue;
      sanitized[key] = delay;
    }
    return sanitized;
  }

  static List<Map<String, dynamic>>? _sanitizeCustomSmartPlaylistRules(
    dynamic raw,
  ) {
    dynamic decoded = raw;
    if (raw is String) {
      if (raw.trim().isEmpty) return null;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    if (decoded is! List) return null;

    final sanitized = <Map<String, dynamic>>[];
    final seenIds = <String>{};

    for (final item in decoded) {
      if (sanitized.length >= _maxSmartPlaylistRules) break;
      if (item is! Map) continue;

      final rawId = item['id'];
      if (rawId is! String) continue;
      var id = rawId.trim();
      if (id.isEmpty) continue;
      if (id.length > _maxSmartRuleIdLength) {
        id = id.substring(0, _maxSmartRuleIdLength);
      }
      if (!seenIds.add(id)) continue;

      final rawName = item['name'];
      if (rawName is! String) continue;
      var name = rawName.trim();
      if (name.isEmpty) continue;
      if (name.length > _maxSmartRuleNameLength) {
        name = name.substring(0, _maxSmartRuleNameLength);
      }

      final rawMatchMode = item['matchMode'];
      final matchMode = rawMatchMode is String &&
              _allowedSmartMatchModes.contains(rawMatchMode)
          ? rawMatchMode
          : 'all';

      final rawSortBy = item['sortBy'];
      final sortBy =
          rawSortBy is String && _allowedSmartSortBy.contains(rawSortBy)
              ? rawSortBy
              : 'playCountDesc';

      final limit = _clampFiniteInt(item['limit'], 1, 500) ?? 50;

      final conditions = <Map<String, dynamic>>[];
      final rawConditions = item['conditions'];
      if (rawConditions is List) {
        for (final rawCond in rawConditions) {
          if (conditions.length >= _maxSmartRuleConditions) break;
          if (rawCond is! Map) continue;

          final field = rawCond['field'];
          if (field is! String || !_allowedSmartRuleFields.contains(field)) {
            continue;
          }

          var textValue = '';
          final rawText = rawCond['textValue'];
          if (rawText is String) {
            final trimmedText = rawText.trim();
            textValue = trimmedText.length <= _maxSmartRuleTextValueLength
                ? trimmedText
                : trimmedText.substring(0, _maxSmartRuleTextValueLength);
          }

          final intValue = field == 'recentlyAdded'
              ? (_clampFiniteInt(rawCond['intValue'], 1, 36500) ?? 1)
              : (_clampFiniteInt(rawCond['intValue'], 0, 1000000) ?? 0);

          final boolValue = rawCond['boolValue'] is bool
              ? rawCond['boolValue'] as bool
              : true;

          conditions.add({
            'field': field,
            'textValue': textValue,
            'intValue': intValue,
            'boolValue': boolValue,
          });
        }
      }

      sanitized.add({
        'id': id,
        'name': name,
        'matchMode': matchMode,
        'conditions': conditions,
        'sortBy': sortBy,
        'limit': limit,
      });
    }

    return sanitized;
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
        !songId.contains('\u0000') &&
        !songId.contains('/') &&
        !songId.contains(r'\') &&
        !songId.contains('..');
  }

  static Future<void> _writeFileAtomically(File target, String content) async {
    final tempFile = File(
      '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}.${++_atomicWriteNonce}',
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
    final lastFmUsername = _sanitizeLastFmUsername(
      prefs.getString(_keyLastFmUsername),
    );
    if (lastFmUsername != null) {
      settingsMap[_keyLastFmUsername] = lastFmUsername;
    }
    final jamRelayUrl = _sanitizeJamRelayUrl(prefs.getString(_keyJamRelayUrl));
    if (jamRelayUrl != null) {
      settingsMap[_keyJamRelayUrl] = jamRelayUrl;
    }
    final rawOutputDelays = prefs.getString(_keyLyricsDelayPerOutput);
    if (rawOutputDelays != null) {
      final sanitizedDelays = _sanitizeLyricsDelayPerOutput(rawOutputDelays);
      if (sanitizedDelays != null && sanitizedDelays.isNotEmpty) {
        settingsMap[_keyLyricsDelayPerOutput] = sanitizedDelays;
      }
    }
    final lastLocalPlaybackMs = _sanitizeEpochMs(
      prefs.getInt(_keyYtmLastLocalPlaybackAtMs),
    );
    if (lastLocalPlaybackMs != null) {
      settingsMap[_keyYtmLastLocalPlaybackAtMs] = lastLocalPlaybackMs;
    }
    final rawSmartRules = prefs.getString(_keyCustomSmartPlaylistRules);
    if (rawSmartRules != null) {
      final sanitizedRules = _sanitizeCustomSmartPlaylistRules(rawSmartRules);
      if (sanitizedRules != null && sanitizedRules.isNotEmpty) {
        settingsMap[_keyCustomSmartPlaylistRules] = sanitizedRules;
      }
    }

    final lyricsMap = <String, String>{};
    final lyricsDir = await _resolveLyricsDir();
    if (lyricsDir != null) {
      final lrcFilesByName = <String, File>{};
      try {
        await for (final entity in lyricsDir.list(followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.lrc')) {
            lrcFilesByName[p.basename(entity.path)] = entity;
          }
        }
      } catch (_) {}

      if (lrcFilesByName.isNotEmpty) {
        for (final song in songs) {
          if (lyricsMap.length >= maxBackupLyricsEntries) break;
          if (song.filePath.isEmpty ||
              lyricsMap.containsKey(song.filePath) ||
              !_isSafeLyricsSongId(song.id)) {
            continue;
          }
          final lrcFile = lrcFilesByName['${song.id}.lrc'];
          if (lrcFile == null) continue;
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
    await _writeFileAtomically(
      file,
      const JsonEncoder.withIndent('  ').convert(payload),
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
          songByPath[path] = song.copyWith(isFavorite: true);
          favoritesRestored++;
        }
      }

      // 2. Restore songStats (v2)
      final songStats = data['songStats'] as List<dynamic>? ?? const [];
      for (final statItem in songStats) {
        if (statItem is! Map<String, dynamic>) continue;
        final fp = statItem['filePath'] as String?;
        if (fp == null || fp.isEmpty) continue;
        final key = fp.toLowerCase();
        final song = songByPath[key];
        if (song == null) continue;

        final restoredPlayCount = (statItem['playCount'] as num?)?.toInt() ?? 0;
        final restoredIsFavorite = statItem['isFavorite'] as bool? ?? false;
        final restoredLastPlayed = statItem['lastPlayed'] is String
            ? DateTime.tryParse(statItem['lastPlayed'] as String)
            : null;
        final restoredDateAdded = statItem['dateAdded'] is String
            ? DateTime.tryParse(statItem['dateAdded'] as String)
            : null;

        final mergedPlayCount = math.max(song.playCount, restoredPlayCount);
        final mergedFavorite = song.isFavorite ||
            restoredFavoriteIds.contains(song.id) ||
            restoredIsFavorite;
        DateTime? mergedLastPlayed = song.lastPlayed;
        if (restoredLastPlayed != null &&
            (mergedLastPlayed == null ||
                restoredLastPlayed.isAfter(mergedLastPlayed))) {
          mergedLastPlayed = restoredLastPlayed;
        }
        final mergedDateAdded = restoredDateAdded != null &&
                restoredDateAdded.isBefore(song.dateAdded)
            ? restoredDateAdded
            : song.dateAdded;

        await (_database.update(_database.musicSongs)
              ..where((t) => t.id.equals(song.id)))
            .write(
          MusicSongsCompanion(
            playCount: Value(mergedPlayCount),
            isFavorite: Value(mergedFavorite),
            lastPlayed: Value(mergedLastPlayed),
            dateAdded: Value(mergedDateAdded),
          ),
        );
        songByPath[key] = song.copyWith(
          playCount: mergedPlayCount,
          isFavorite: mergedFavorite,
          lastPlayed: Value(mergedLastPlayed),
          dateAdded: mergedDateAdded,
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

    final warnings = <String>[];
    var failedOperationsCount = 0;

    final rawEq = data['equalizer'];
    if (rawEq is Map) {
      try {
        final sanitizedEq = _sanitizeEqualizerMap(rawEq);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'paws_equalizer_settings',
          jsonEncode(sanitizedEq.toJson()),
        );
      } catch (e) {
        failedOperationsCount++;
        warnings.add('Failed to restore equalizer settings: $e');
      }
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
            'adv_replay_gain_mode' => _allowedReplayGainModes,
            _ => null,
          };
          if (allowed != null && allowed.contains(v)) {
            await prefs.setString(key, v);
          }
        }
        for (final key in _intSettingKeys) {
          final bounds = _intSettingBounds[key];
          if (bounds == null) continue;
          final clamped = _clampFiniteInt(
            settings[key],
            bounds.min,
            bounds.max,
          );
          if (clamped != null) {
            await prefs.setInt(key, clamped);
          }
        }
        final lastFmUsername = _sanitizeLastFmUsername(
          settings[_keyLastFmUsername],
        );
        if (lastFmUsername != null) {
          await prefs.setString(_keyLastFmUsername, lastFmUsername);
        }
        final jamRelayUrl = _sanitizeJamRelayUrl(settings[_keyJamRelayUrl]);
        if (jamRelayUrl != null) {
          await prefs.setString(_keyJamRelayUrl, jamRelayUrl);
        }
        if (settings.containsKey(_keyLyricsDelayPerOutput)) {
          final sanitizedDelays = _sanitizeLyricsDelayPerOutput(
            settings[_keyLyricsDelayPerOutput],
          );
          if (sanitizedDelays != null && sanitizedDelays.isNotEmpty) {
            await prefs.setString(
              _keyLyricsDelayPerOutput,
              jsonEncode(sanitizedDelays),
            );
          }
        }
        final lastLocalPlaybackMs = _sanitizeEpochMs(
          settings[_keyYtmLastLocalPlaybackAtMs],
        );
        if (lastLocalPlaybackMs != null) {
          await prefs.setInt(
            _keyYtmLastLocalPlaybackAtMs,
            lastLocalPlaybackMs,
          );
        }
        if (settings.containsKey(_keyCustomSmartPlaylistRules)) {
          final sanitizedRules = _sanitizeCustomSmartPlaylistRules(
            settings[_keyCustomSmartPlaylistRules],
          );
          if (sanitizedRules != null && sanitizedRules.isNotEmpty) {
            await prefs.setString(
              _keyCustomSmartPlaylistRules,
              jsonEncode(sanitizedRules),
            );
          }
        }
      } catch (e) {
        failedOperationsCount++;
        warnings.add('Failed to restore settings: $e');
      }
    }

    var lyricsRestored = 0;
    final rawLyrics = data['lyrics'];
    if (rawLyrics is Map && rawLyrics.isNotEmpty) {
      final lyricsDir = await _resolveLyricsDir(create: true);
      if (lyricsDir == null) {
        failedOperationsCount++;
        warnings.add('Failed to resolve or create lyrics directory.');
      } else {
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
          } catch (e) {
            failedOperationsCount++;
            warnings.add('Failed to restore lyrics for "${song.id}": $e');
          }
        }
      }
    }

    return BackupRestoreResult(
      playlistsRestored: playlistsRestored,
      favoritesRestored: favoritesRestored,
      lyricsRestored: lyricsRestored,
      metadataRestored: metadataRestored,
      warnings: List.unmodifiable(warnings),
      failedOperationsCount: failedOperationsCount,
    );
  }
}
