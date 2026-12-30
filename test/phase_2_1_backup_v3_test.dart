import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/repositories/smart_playlist_repository.dart';
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _kShareChannel = MethodChannel(
  'dev.fluttercommunity.plus/share',
);

final class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile(this._file);

  final File _file;

  @override
  String get name => p.basename(_file.path);

  @override
  Uri get uri => _file.uri;

  @override
  XFile get xFile => XFile(_file.path);

  @override
  int? lengthSync() => _file.lengthSync();

  @override
  Future<int> length() => _file.length();

  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() =>
      _file.openRead().map((chunk) => Uint8List.fromList(chunk));
}

class _FakeFilePickerPlatform extends FilePickerPlatform {
  _FakeFilePickerPlatform(this._files);

  final List<PlatformFile> _files;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = true,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    Object? androidSafOptions,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    return _files;
  }
}

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  String? albumArtist,
  String genre = 'Pop',
  int year = 2024,
  int trackNumber = 1,
  int discNumber = 1,
  int duration = 180000,
  String? filePath,
  DateTime? dateAdded,
  DateTime? lastPlayed,
  int playCount = 0,
  bool isFavorite = false,
}) {
  final resolvedPath = filePath ?? '/storage/music/$id.mp3';
  return Song(
    id: id,
    title: title ?? 'Title $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: albumArtist ?? artist ?? 'Artist $id',
    genre: genre,
    year: year,
    trackNumber: trackNumber,
    discNumber: discNumber,
    duration: duration,
    filePath: resolvedPath,
    fileName: p.basename(resolvedPath),
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4000000,
    artworkPath: null,
    dateAdded: dateAdded ?? DateTime(2025, 1, 1, 0, 0, 0),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

Future<AppDatabase> _openFileBackedDb(File dbFile) async {
  final db = AppDatabase.forTesting(NativeDatabase(dbFile));
  await db.customSelect('SELECT 1').get();
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late Directory tempRoot;
  late List<AppDatabase> openedDbs;
  late FilePickerPlatform originalFilePicker;

  Future<AppDatabase> createTempDb(String filename) async {
    final db = await _openFileBackedDb(File(p.join(tempRoot.path, filename)));
    openedDbs.add(db);
    return db;
  }

  Directory createTempSubdir(String name) {
    final dir = Directory(p.join(tempRoot.path, name));
    dir.createSync(recursive: true);
    return dir;
  }

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('paws_phase21_backup_v3_');
    openedDbs = <AppDatabase>[];
    originalFilePicker = FilePickerPlatform.instance;

    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_kShareChannel, (call) async {
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
  });

  tearDown(() async {
    FilePickerPlatform.instance = originalFilePicker;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_kShareChannel, null);

    for (final db in openedDbs) {
      try {
        await db.close();
      } catch (_) {}
    }
    openedDbs.clear();

    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('Phase 2.1 — Backup v3 round-trips & backwards compatibility', () {
    test('v1 -> v3 imports legacy v1 backup cleanly', () async {
      final db = await createTempDb('v1_to_v3.sqlite');
      final songRepo = SongRepository(db);
      final plRepo = PlaylistRepository(db);
      final docsDir = createTempSubdir('docs_v1_v3');

      await songRepo.upsertSongs([
        _makeSong('s1', filePath: '/music/one.mp3'),
        _makeSong('s2', filePath: '/music/two.mp3'),
      ]);

      final v1Json = jsonEncode({
        'version': 1,
        'exportedAt': '2025-01-01T00:00:00.000',
        'favorites': ['/MUSIC/ONE.MP3'],
        'playlists': [
          {
            'id': 'pl_v1',
            'name': 'V1 Mix',
            'description': 'Legacy',
            'songPaths': ['/music/two.mp3', '/music/one.mp3'],
          },
        ],
        'equalizer': {
          'enabled': true,
          'currentPreset': 'Flat',
          'bands': [0.0, 1.0, -1.0, 2.0, 0.5],
        },
        'settings': {
          'settings_theme_mode': 'dark',
          'settings_language': 'vi',
          'lyrics_delay_ms': 250,
        },
      });

      final res = await BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      ).restoreFromJsonString(v1Json);

      expect(res.hasWarnings, isFalse);
      expect(res.failedOperationsCount, 0);
      expect(res.warnings, isEmpty);
      expect(res.favoritesRestored, 1);
      expect(res.playlistsRestored, 1);
      expect((await songRepo.getSongById('s1'))?.isFavorite, isTrue);

      final pl = await plRepo.getPlaylistWithSongs('pl_v1');
      expect(pl?.songs.map((s) => s.id).toList(), ['s2', 's1']);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings_theme_mode'), 'dark');
      expect(prefs.getString('settings_language'), 'vi');
      expect(prefs.getInt('lyrics_delay_ms'), 250);
    });

    test('v2 -> v3 imports full v2 backup cleanly', () async {
      final db = await createTempDb('v2_to_v3.sqlite');
      final songRepo = SongRepository(db);
      final plRepo = PlaylistRepository(db);
      final docsDir = createTempSubdir('docs_v2_v3');

      await songRepo.upsertSongs([
        _makeSong(
          's1',
          title: 'Old Title',
          year: 2000,
          filePath: '/music/v2.mp3',
        ),
      ]);

      final playedAt = DateTime(2026, 5, 10, 12, 0, 0);
      final v2Json = jsonEncode({
        'version': 2,
        'exportedAt': '2026-05-10T12:05:00.000',
        'favorites': ['/music/v2.mp3'],
        'songStats': [
          {
            'filePath': '/music/v2.mp3',
            'playCount': 9,
            'isFavorite': true,
            'lastPlayed': playedAt.toIso8601String(),
          },
        ],
        'songMetadata': [
          {
            'filePath': '/music/v2.mp3',
            'title': 'Updated V2 Title',
            'year': 2023,
          },
        ],
        'playlists': [
          {
            'id': 'pl_v2',
            'name': 'V2 List',
            'songPaths': ['/music/v2.mp3'],
          },
        ],
        'playbackPositions': [
          {
            'filePath': '/music/v2.mp3',
            'positionMs': 44000,
            'lastUpdated': playedAt.toIso8601String(),
          },
        ],
        'history': [
          {
            'filePath': '/music/v2.mp3',
            'playedAt': playedAt.toIso8601String(),
          },
        ],
        'settings': {
          'settings_theme_mode': 'light',
          'settings_glass_blur': 12.0,
          'lyrics_delay_ms': -500,
        },
        'lyrics': {
          '/music/v2.mp3': '[00:01.00]From v2 backup',
        },
      });

      final res = await BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      ).restoreFromJsonString(v2Json);

      expect(res.hasWarnings, isFalse);
      expect(res.favoritesRestored, 1);
      expect(res.metadataRestored, 1);
      expect(res.playlistsRestored, 1);
      expect(res.lyricsRestored, 1);

      final s1 = await songRepo.getSongById('s1');
      expect(s1?.title, 'Updated V2 Title');
      expect(s1?.year, 2023);
      expect(s1?.playCount, 9);
      expect(s1?.isFavorite, isTrue);
      expect((await plRepo.getPlaylistWithSongs('pl_v2'))?.name, 'V2 List');
      expect(await PlaybackPositionRepository(db).getPosition('s1'), 44000);
      expect(await db.select(db.recentlyPlayedHistory).get(), hasLength(1));

      final lrc = File(p.join(docsDir.path, 'lyrics', 's1.lrc'));
      expect(await lrc.readAsString(encoding: utf8), '[00:01.00]From v2 backup');
    });

    test(
        'v3 -> v3 file-backed round-trip preserves all 40 settings keys (18 legacy + 12 SettingsRepo + 9 adv_* + custom smart rules) with zero secrets',
        () async {
      final db1File = File(p.join(tempRoot.path, 'v3_src.sqlite'));
      final db2File = File(p.join(tempRoot.path, 'v3_dst.sqlite'));
      final docs1 = createTempSubdir('docs_v3_src');
      final docs2 = createTempSubdir('docs_v3_dst');

      final db1 = await _openFileBackedDb(db1File);
      openedDbs.add(db1);

      final songRepo1 = SongRepository(db1);
      final plRepo1 = PlaylistRepository(db1);
      final settingsRepo1 = SettingsRepository(
        database: db1,
        albumRepository: AlbumRepository(db1),
        artistRepository: ArtistRepository(db1),
        playlistRepository: plRepo1,
        songRepository: songRepo1,
      );
      final lyricsRepo1 = LyricsRepository(
        autoFetchByDefault: false,
        lyricsDirProvider: () async => Directory(p.join(docs1.path, 'lyrics')),
      );
      final smartRepo1 = SmartPlaylistRepository(songRepo1);

      await songRepo1.upsertSongs([
        _makeSong(
          'src_1',
          title: 'V3 Track',
          artist: 'Artist V3',
          genre: 'Lo-Fi',
          filePath: '/music/v3_track.flac',
          playCount: 14,
          isFavorite: true,
        ),
      ]);

      // Populate all 18 legacy + 12 SettingsRepository keys
      await settingsRepo1.setThemeMode(ThemeMode.dark);
      await settingsRepo1.setLanguage(AppLanguage.vi);
      await settingsRepo1.saveAppearanceSettings(
        const AppearanceSettings(
          usePureBlack: true,
          useGlassEffect: false,
          glassBlur: 20.5,
          glassOpacity: 0.3,
          enableLyricsAnimation: false,
          reduceMotion: true,
          glowIntensity: 0.6,
          lyricsAnimationSpeed: 1.2,
          backgroundBlurIntensity: 0.9,
          animatedArtwork: true,
          liveLyricsInNotification: true,
        ),
      );
      await settingsRepo1.savePlaybackSettings(
        const PlaybackSettings(
          resumePlayback: false,
          autoPlay: false,
          rememberQueue: false,
          defaultShuffle: true,
          defaultRepeat: 'one',
          enableNotification: false,
        ),
      );
      await lyricsRepo1.setLyricsDelayMs(-400);
      await settingsRepo1.setLyricsDelayPerOutput({
        'bluetooth': 250,
        'wired': -100,
        'speaker': 0,
      });
      await settingsRepo1.setAutoBluetoothLyricsOffset(true);
      await settingsRepo1.setYtmSyncHistory(false);
      await settingsRepo1.setYtmServerQueueHandoff(false);
      await settingsRepo1.setYtmPreferStudioAudio(false);
      await settingsRepo1.setLastFmEnabled(true);
      await settingsRepo1.setLastFmUsername('paws_listener');
      await settingsRepo1.setListenBrainzEnabled(true);
      await settingsRepo1.setJamRelayUrl('wss://jam.pawsmusic.example:8443/ws');
      final lastLocalPlayback = DateTime.utc(2026, 11, 20, 12, 30, 0);
      await settingsRepo1.setYtmLastLocalPlaybackAt(lastLocalPlayback);

      // Populate all 9 adv_* keys + custom smart rules + fake secret-like keys
      final prefs1 = await SharedPreferences.getInstance();
      await prefs1.setDouble('adv_playback_speed', 1.25);
      await prefs1.setDouble('adv_playback_pitch', 0.9);
      await prefs1.setBool('adv_gapless_playback', false);
      await prefs1.setBool('adv_skip_silence', true);
      await prefs1.setBool('adv_sponsor_block', true);
      await prefs1.setInt('adv_crossfade_seconds', 7);
      await prefs1.setBool('adv_volume_normalization', true);
      await prefs1.setString('adv_replay_gain_mode', 'album');
      await prefs1.setBool('adv_smart_queue_enabled', true);

      // Plant fake secret/cookie/token keys in prefs to verify export never leaks them
      await prefs1.setString('ytm_cookie', 'SAPISID=SECRET_COOKIE_VALUE');
      await prefs1.setString('lastfm_session_key', 'SECRET_SESSION_KEY');
      await prefs1.setString('listenbrainz_token', 'SECRET_LB_TOKEN');
      await prefs1.setString('api_key', 'SECRET_API_KEY');

      final smartRule = const SmartPlaylistRule(
        id: 'rule_focus',
        name: 'Late Night Focus',
        matchMode: SmartRuleMatchMode.any,
        sortBy: SmartRuleSortBy.lastPlayedDesc,
        limit: 75,
        conditions: [
          SmartRuleCondition(field: SmartRuleField.genre, textValue: 'Lo-Fi'),
          SmartRuleCondition(field: SmartRuleField.recentlyAdded, intValue: 30),
          SmartRuleCondition(field: SmartRuleField.favorite, boolValue: true),
        ],
      );
      await smartRepo1.saveCustomRule(smartRule);

      // Export to real JSON file
      final backupFile = await BackupService(
        db1,
        documentsDirProvider: () async => docs1,
      ).exportAndShareBackup();
      await db1.close();
      openedDbs.remove(db1);

      final rawJson = await backupFile.readAsString(encoding: utf8);
      final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
      expect(decoded['version'], 3);

      // Verify zero secrets/cookies/tokens leaked into exported JSON
      for (final secret in [
        'SECRET_COOKIE_VALUE',
        'SECRET_SESSION_KEY',
        'SECRET_LB_TOKEN',
        'SECRET_API_KEY',
        'ytm_cookie',
        'lastfm_session_key',
        'listenbrainz_token',
      ]) {
        expect(rawJson, isNot(contains(secret)));
      }

      // Verify all 40 settings keys are present
      final exportedSettings = decoded['settings'] as Map<String, dynamic>;
      expect(exportedSettings.keys, hasLength(40));
      expect(exportedSettings['lyrics_delay_per_output'], isA<Map>());
      expect(exportedSettings['custom_smart_playlist_rules_v1'], isA<List>());

      // Clear prefs and restore into fresh DB #2 via file picker
      SharedPreferences.setMockInitialValues({});
      var db2 = await _openFileBackedDb(db2File);
      openedDbs.add(db2);
      final songRepo2 = SongRepository(db2);
      await songRepo2.upsertSongs([
        _makeSong('dst_1', filePath: '/music/v3_track.flac'),
      ]);

      FilePickerPlatform.instance = _FakeFilePickerPlatform([
        _FakePlatformFile(backupFile),
      ]);
      final res = await BackupService(
        db2,
        documentsDirProvider: () async => docs2,
      ).importBackupFromPicker();

      expect(res, isNotNull);
      expect(res!.hasWarnings, isFalse);
      expect(res.favoritesRestored, 1);

      // Reopen DB #2 from disk
      await db2.close();
      openedDbs.remove(db2);
      db2 = await _openFileBackedDb(db2File);
      openedDbs.add(db2);

      final settingsRepo2 = SettingsRepository(
        database: db2,
        albumRepository: AlbumRepository(db2),
        artistRepository: ArtistRepository(db2),
        playlistRepository: PlaylistRepository(db2),
        songRepository: SongRepository(db2),
      );
      final restoredAppearance = await settingsRepo2.getAppearanceSettings();
      expect(restoredAppearance.animatedArtwork, isTrue);
      expect(restoredAppearance.liveLyricsInNotification, isTrue);
      expect(
        await settingsRepo2.getLyricsDelayPerOutput(),
        {'bluetooth': 250, 'wired': -100, 'speaker': 0},
      );
      expect(await settingsRepo2.getAutoBluetoothLyricsOffset(), isTrue);
      expect(await settingsRepo2.getYtmSyncHistory(), isFalse);
      expect(await settingsRepo2.getYtmServerQueueHandoff(), isFalse);
      expect(await settingsRepo2.getYtmPreferStudioAudio(), isFalse);
      expect(await settingsRepo2.getLastFmEnabled(), isTrue);
      expect(await settingsRepo2.getLastFmUsername(), 'paws_listener');
      expect(await settingsRepo2.getListenBrainzEnabled(), isTrue);
      expect(
        await settingsRepo2.getJamRelayUrl(),
        'wss://jam.pawsmusic.example:8443/ws',
      );
      expect(
        await settingsRepo2.getYtmLastLocalPlaybackAt(),
        lastLocalPlayback,
      );

      final prefs2 = await SharedPreferences.getInstance();
      expect(prefs2.getDouble('adv_playback_speed'), 1.25);
      expect(prefs2.getDouble('adv_playback_pitch'), 0.9);
      expect(prefs2.getBool('adv_gapless_playback'), isFalse);
      expect(prefs2.getBool('adv_skip_silence'), isTrue);
      expect(prefs2.getBool('adv_sponsor_block'), isTrue);
      expect(prefs2.getInt('adv_crossfade_seconds'), 7);
      expect(prefs2.getBool('adv_volume_normalization'), isTrue);
      expect(prefs2.getString('adv_replay_gain_mode'), 'album');
      expect(prefs2.getBool('adv_smart_queue_enabled'), isTrue);

      final smartRepo2 = SmartPlaylistRepository(SongRepository(db2));
      final restoredRules = await smartRepo2.getCustomRules();
      expect(restoredRules, hasLength(1));
      expect(restoredRules.single.id, 'rule_focus');
      expect(restoredRules.single.name, 'Late Night Focus');
      expect(restoredRules.single.matchMode, SmartRuleMatchMode.any);
      expect(restoredRules.single.sortBy, SmartRuleSortBy.lastPlayedDesc);
      expect(restoredRules.single.limit, 75);
      expect(restoredRules.single.conditions, hasLength(3));
      expect(restoredRules.single.conditions[0].field, SmartRuleField.genre);
      expect(restoredRules.single.conditions[0].textValue, 'Lo-Fi');
      expect(
        restoredRules.single.conditions[1].field,
        SmartRuleField.recentlyAdded,
      );
      expect(restoredRules.single.conditions[1].intValue, 30);
      expect(restoredRules.single.conditions[2].field, SmartRuleField.favorite);
      expect(restoredRules.single.conditions[2].boolValue, isTrue);
    });
  });

  group('Phase 2.1 — Hostile input sanitization & clamping for all 22 new keys',
      () {
    test('rejects invalid URLs, control chars, negative epoch ms, bad enums, and clamps numeric bounds',
        () async {
      final db = await createTempDb('sanitize_v3.sqlite');
      final docsDir = createTempSubdir('docs_sanitize_v3');
      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      // Seed valid existing preferences to ensure invalid backup values do NOT overwrite them.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_jam_relay_url', 'wss://valid.example');
      await prefs.setString('settings_scrobble_lastfm_username', 'keep_user');
      await prefs.setInt(
        'settings_ytm_last_local_playback_at_ms',
        1700000000000,
      );
      await prefs.setString('adv_replay_gain_mode', 'track');
      await prefs.setString(
        'lyrics_delay_per_output',
        jsonEncode({'existing': 150}),
      );
      await prefs.setString(
        'custom_smart_playlist_rules_v1',
        jsonEncode([
          {'id': 'existing_rule', 'name': 'Keep Me'},
        ]),
      );
      await prefs.setBool('appearance_animated_artwork', true);

      // 1. Reject hostile/invalid values -> existing valid prefs preserved
      final hostilePayload = jsonEncode({
        'version': 3,
        'settings': {
          'appearance_animated_artwork': 'not-a-bool',
          'live_lyrics_in_notification': 1,
          'auto_bluetooth_lyrics_offset': null,
          'settings_ytm_sync_history': 'false',
          'settings_ytm_server_queue_handoff': 0,
          'settings_ytm_prefer_studio_audio': [],
          'settings_scrobble_lastfm_enabled': 'yes',
          'settings_scrobble_listenbrainz_enabled': {},
          'settings_scrobble_lastfm_username': 'bad\nuser\x00name',
          'settings_jam_relay_url': 'javascript:alert(1)',
          'lyrics_delay_per_output': 'not-valid-json{',
          'settings_ytm_last_local_playback_at_ms': -5000,
          'adv_playback_speed': 99.0,
          'adv_playback_pitch': 0.01,
          'adv_gapless_playback': 'nope',
          'adv_skip_silence': 123,
          'adv_sponsor_block': null,
          'adv_crossfade_seconds': 99.6,
          'adv_volume_normalization': 'true',
          'adv_replay_gain_mode': 'ultra_boost',
          'adv_smart_queue_enabled': [],
          'custom_smart_playlist_rules_v1': '{"not": "a list"}',
        },
      });

      final res1 = await service.restoreFromJsonString(hostilePayload);
      expect(res1.hasWarnings, isFalse);

      expect(prefs.getBool('appearance_animated_artwork'), isTrue);
      expect(prefs.getString('settings_scrobble_lastfm_username'), 'keep_user');
      expect(prefs.getString('settings_jam_relay_url'), 'wss://valid.example');
      expect(
        prefs.getInt('settings_ytm_last_local_playback_at_ms'),
        1700000000000,
      );
      expect(
        jsonDecode(prefs.getString('lyrics_delay_per_output')!),
        {'existing': 150},
      );
      expect(prefs.getDouble('adv_playback_speed'), 3.0);
      expect(prefs.getDouble('adv_playback_pitch'), 0.5);
      expect(prefs.getInt('adv_crossfade_seconds'), 12);
      expect(prefs.getString('adv_replay_gain_mode'), 'track');
      expect(
        (jsonDecode(prefs.getString('custom_smart_playlist_rules_v1')!)
                as List)
            .single['id'],
        'existing_rule',
      );

      // 2. Test additional invalid URLs, control char 0x7F, epoch upper bound, and JSON-string forms
      final urlRejects = [
        'ftp://example.com/relay',
        'wss://',
        '/relative/path',
        'https://example.com/${'a' * 520}',
        'wss://good.example/\x7Fbad',
      ];
      for (final badUrl in urlRejects) {
        await service.restoreFromJsonString(jsonEncode({
          'version': 3,
          'settings': {'settings_jam_relay_url': badUrl},
        }));
        expect(
          prefs.getString('settings_jam_relay_url'),
          'wss://valid.example',
          reason: 'Should reject URL: $badUrl',
        );
      }

      // Username 0x7F rejected; oversized username capped at 64 chars
      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'settings_scrobble_lastfm_username': 'user\x7Fname'},
      }));
      expect(prefs.getString('settings_scrobble_lastfm_username'), 'keep_user');

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'settings_scrobble_lastfm_username': '  ${'u' * 100}  '},
      }));
      expect(
        prefs.getString('settings_scrobble_lastfm_username'),
        'u' * 64,
      );

      // Epoch ms accepts finite double and clamps upper bound to 4102444800000
      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'settings_ytm_last_local_playback_at_ms': 1700000000500.0},
      }));
      expect(
        prefs.getInt('settings_ytm_last_local_playback_at_ms'),
        1700000000500,
      );

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'settings_ytm_last_local_playback_at_ms': 9999999999999},
      }));
      expect(
        prefs.getInt('settings_ytm_last_local_playback_at_ms'),
        4102444800000,
      );

      // Zero epoch rejected
      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'settings_ytm_last_local_playback_at_ms': 0},
      }));
      expect(
        prefs.getInt('settings_ytm_last_local_playback_at_ms'),
        4102444800000,
      );

      // Lower-bound clamping for adv_* numeric fields
      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {
          'adv_playback_speed': 0.01,
          'adv_playback_pitch': 9.9,
          'adv_crossfade_seconds': -5.2,
        },
      }));
      expect(prefs.getDouble('adv_playback_speed'), 0.25);
      expect(prefs.getDouble('adv_playback_pitch'), 2.0);
      expect(prefs.getInt('adv_crossfade_seconds'), 0);
    });

    test('caps & sanitizes lyrics_delay_per_output (<= 64 entries, key <= 64, [-3000, 3000]) and accepts JSON string',
        () async {
      final db = await createTempDb('delays_v3.sqlite');
      final docsDir = createTempSubdir('docs_delays_v3');
      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      final hugeMap = <String, dynamic>{
        '   ': 100, // blank key skipped
        'k' * 65: 200, // oversized key skipped
        'bad_val': 'not_num', // non-num skipped
        '  bt_headset  ': 9999.4, // trimmed + clamped to 3000
        'wired_dac': -9999.2, // clamped to -3000
        'round_me': 123.6, // rounded to 124
        for (var i = 0; i < 80; i++) 'out_$i': i * 10,
      };

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'lyrics_delay_per_output': hugeMap},
      }));

      final prefs = await SharedPreferences.getInstance();
      final decoded = jsonDecode(prefs.getString('lyrics_delay_per_output')!)
          as Map<String, dynamic>;
      expect(decoded.length, 64);
      expect(decoded.containsKey(''), isFalse);
      expect(decoded.containsKey('k' * 65), isFalse);
      expect(decoded.containsKey('bad_val'), isFalse);
      expect(decoded['bt_headset'], 3000);
      expect(decoded['wired_dac'], -3000);
      expect(decoded['round_me'], 124);

      // Also accepts JSON-encoded String form
      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {
          'lyrics_delay_per_output': jsonEncode({'airpods': 220.4}),
        },
      }));
      final decodedFromStr =
          jsonDecode(prefs.getString('lyrics_delay_per_output')!)
              as Map<String, dynamic>;
      expect(decodedFromStr, {'airpods': 220});
    });

    test('sanitizes custom_smart_playlist_rules_v1 (caps, dedup, defaults, condition validation)',
        () async {
      final db = await createTempDb('smart_rules_v3.sqlite');
      final docsDir = createTempSubdir('docs_smart_rules_v3');
      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      final rulesInput = <dynamic>[
        'not-a-map',
        {'id': '   ', 'name': 'Missing ID'},
        {'id': 'no_name', 'name': '   '},
        {
          'id': '  r1  ',
          'name': '  ${'N' * 200}  ',
          'matchMode': 'invalid',
          'sortBy': 'invalid_sort',
          'limit': 9999.9,
          'conditions': [
            'bad-cond',
            {'field': 'unknownField', 'textValue': 'x'},
            {
              'field': 'artist',
              'textValue': '  ${'A' * 300}  ',
              'intValue': -10,
              'boolValue': 'not-bool',
            },
            {
              'field': 'recentlyAdded',
              'intValue': 0,
            },
            {
              'field': 'recentlyAdded',
              'intValue': 999999,
            },
            {
              'field': 'minPlayCount',
              'intValue': 5000000,
            },
            for (var i = 0; i < 40; i++)
              {'field': 'genre', 'textValue': 'g_$i'},
          ],
        },
        // Duplicate id after trim -> skipped
        {'id': 'r1', 'name': 'Duplicate Should Drop'},
        // Generate 120 more rules to verify max 100 cap
        for (var i = 0; i < 120; i++)
          {
            'id': 'bulk_$i',
            'name': 'Bulk $i',
            'limit': 0,
          },
      ];

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'custom_smart_playlist_rules_v1': rulesInput},
      }));

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('custom_smart_playlist_rules_v1')!;
      final saved = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      expect(saved, hasLength(100));

      final first = saved.first;
      expect(first['id'], 'r1');
      expect((first['name'] as String).length, 128);
      expect(first['matchMode'], 'all');
      expect(first['sortBy'], 'playCountDesc');
      expect(first['limit'], 500);

      final conds = (first['conditions'] as List).cast<Map<String, dynamic>>();
      expect(conds, hasLength(32));
      expect(conds[0]['field'], 'artist');
      expect((conds[0]['textValue'] as String).length, 256);
      expect(conds[0]['intValue'], 0);
      expect(conds[0]['boolValue'], isTrue);
      expect(conds[1]['field'], 'recentlyAdded');
      expect(conds[1]['intValue'], 1);
      expect(conds[2]['field'], 'recentlyAdded');
      expect(conds[2]['intValue'], 36500);
      expect(conds[3]['field'], 'minPlayCount');
      expect(conds[3]['intValue'], 1000000);

      // Bulk rules had limit 0 -> clamped to 1
      expect(saved[1]['id'], 'bulk_0');
      expect(saved[1]['limit'], 1);

      // Verify JSON-encoded String form also works and is readable via SmartPlaylistRepository
      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {
          'custom_smart_playlist_rules_v1': jsonEncode([
            {
              'id': 'from_str',
              'name': 'String Rule',
              'conditions': [
                {'field': 'favorite', 'boolValue': false},
              ],
            },
          ]),
        },
      }));
      final repoRules =
          await SmartPlaylistRepository(SongRepository(db)).getCustomRules();
      expect(repoRules, hasLength(1));
      expect(repoRules.single.id, 'from_str');
      expect(repoRules.single.conditions.single.boolValue, isFalse);
    });
  });

  group('Phase 2.1 — Bug regressions & hardening', () {
    test('_sanitizeBoundedInt preserves existing valid DB tags on negative values and clamps upper bounds',
        () async {
      final db = await createTempDb('bounded_int.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_bounded_int');

      await songRepo.upsertSongs([
        _makeSong(
          'neg',
          year: 2018,
          trackNumber: 6,
          discNumber: 2,
          filePath: '/music/neg.mp3',
        ),
        _makeSong(
          'pos_oob',
          year: 2018,
          trackNumber: 6,
          discNumber: 2,
          filePath: '/music/pos_oob.mp3',
        ),
      ]);

      final res = await BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      ).restoreFromJsonString(jsonEncode({
        'version': 3,
        'songMetadata': [
          {
            'filePath': '/music/neg.mp3',
            'year': -1999,
            'trackNumber': -3,
            'discNumber': -0.5,
          },
          {
            'filePath': '/music/pos_oob.mp3',
            'year': 50000,
            'trackNumber': 12345,
            'discNumber': 9999,
          },
        ],
      }));

      expect(res.metadataRestored, 1);
      final neg = await songRepo.getSongById('neg');
      expect(neg?.year, 2018);
      expect(neg?.trackNumber, 6);
      expect(neg?.discNumber, 2);

      final pos = await songRepo.getSongById('pos_oob');
      expect(pos?.year, 9999);
      expect(pos?.trackNumber, 9999);
      expect(pos?.discNumber, 999);
    });

    test('lyrics_delay_ms accepts JSON finite num values and clamps to [-3000, 3000]',
        () async {
      final db = await createTempDb('lyrics_delay_num.sqlite');
      final docsDir = createTempSubdir('docs_delay_num');
      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final prefs = await SharedPreferences.getInstance();

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'lyrics_delay_ms': 500.0},
      }));
      expect(prefs.getInt('lyrics_delay_ms'), 500);

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'lyrics_delay_ms': -1250.0},
      }));
      expect(prefs.getInt('lyrics_delay_ms'), -1250);

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'lyrics_delay_ms': 8500.7},
      }));
      expect(prefs.getInt('lyrics_delay_ms'), 3000);

      await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'settings': {'lyrics_delay_ms': -9999.2},
      }));
      expect(prefs.getInt('lyrics_delay_ms'), -3000);
    });

    test('rejects NUL byte in lyrics songId on both export and restore', () async {
      final db = await createTempDb('nul_song_id.sqlite');
      final docsDir = createTempSubdir('docs_nul_id');
      await SongRepository(db).upsertSongs([
        _makeSong('bad\u0000id', filePath: '/music/nul.mp3'),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();
      expect(payload.containsKey('lyrics'), isFalse);

      final res = await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'lyrics': {'/music/nul.mp3': '[00:00.00]Should skip'},
      }));
      expect(res.lyricsRestored, 0);
      expect(res.hasWarnings, isFalse);
    });

    test('post-commit .lrc I/O failure reports unmodifiable warnings while preserving DB and other lyrics',
        () async {
      final db = await createTempDb('warn_lrc.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_warn_lrc');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      await songRepo.upsertSongs([
        _makeSong('ok_song', filePath: '/music/ok.mp3', isFavorite: false),
        _makeSong('fail_song', filePath: '/music/fail.mp3', isFavorite: false),
      ]);
      // Create a directory where fail_song.lrc should be written so rename fails.
      Directory(p.join(lyricsDir.path, 'fail_song.lrc'))
          .createSync(recursive: true);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final res = await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'favorites': ['/music/ok.mp3', '/music/fail.mp3'],
        'settings': {'adv_skip_silence': true},
        'lyrics': {
          '/music/ok.mp3': '[00:01.00]Good lyric',
          '/music/fail.mp3': '[00:01.00]Failing lyric',
        },
      }));

      expect(res.favoritesRestored, 2);
      expect(res.lyricsRestored, 1);
      expect(res.hasWarnings, isTrue);
      expect(res.failedOperationsCount, greaterThanOrEqualTo(1));
      expect(res.warnings, isNotEmpty);
      expect(() => res.warnings.add('mutate'), throwsUnsupportedError);

      expect((await songRepo.getSongById('ok_song'))?.isFavorite, isTrue);
      expect((await songRepo.getSongById('fail_song'))?.isFavorite, isTrue);
      expect(
        await File(p.join(lyricsDir.path, 'ok_song.lrc'))
            .readAsString(encoding: utf8),
        '[00:01.00]Good lyric',
      );
      expect(
        (await SharedPreferences.getInstance()).getBool('adv_skip_silence'),
        isTrue,
      );
      expect(
        lyricsDir.listSync().where((e) => e.path.contains('.tmp.')),
        isEmpty,
      );
    });

    test('post-commit lyrics dir resolution failure reports warning when rawLyrics is non-empty',
        () async {
      final db = await createTempDb('warn_dir.sqlite');
      final songRepo = SongRepository(db);
      await songRepo.upsertSongs([
        _makeSong('s1', filePath: '/music/s1.mp3'),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => throw const FileSystemException(
          'Simulated storage unavailable',
        ),
      );
      final res = await service.restoreFromJsonString(jsonEncode({
        'version': 3,
        'favorites': ['/music/s1.mp3'],
        'settings': {'settings_theme_mode': 'dark'},
        'lyrics': {'/music/s1.mp3': '[00:01.00]Cannot write'},
      }));

      expect(res.favoritesRestored, 1);
      expect(res.lyricsRestored, 0);
      expect(res.hasWarnings, isTrue);
      expect(res.failedOperationsCount, 1);
      expect(res.warnings, hasLength(1));
      expect((await songRepo.getSongById('s1'))?.isFavorite, isTrue);
      expect(
        (await SharedPreferences.getInstance()).getString('settings_theme_mode'),
        'dark',
      );
    });
  });
}
