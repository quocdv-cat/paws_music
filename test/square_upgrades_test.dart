import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/lyrics/lrclib_service.dart';
import 'package:paws_music/core/services/online/online_sources_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Enhanced LRC & Delay Offset Tests', () {
    test('parses word-by-word <mm:ss.xx> timings and resolves active word', () {
      const enhancedLrc = '''
[00:10.00]<00:10.00>Hello <00:10.50>world <00:11.20>today
[00:15.00]Plain synced line
''';
      final parsed = LrcParser.parse(enhancedLrc);
      expect(parsed.isSynced, isTrue);
      expect(parsed.lines.length, 2);

      final firstLine = parsed.lines[0];
      expect(firstLine.text, 'Hello world today');
      expect(firstLine.hasWordTimings, isTrue);
      expect(firstLine.words.length, 3);
      expect(firstLine.findActiveWordIndex(const Duration(seconds: 10, milliseconds: 100)), 0);
      expect(firstLine.findActiveWordIndex(const Duration(seconds: 10, milliseconds: 600)), 1);
      expect(firstLine.findActiveWordIndex(const Duration(seconds: 11, milliseconds: 500)), 2);

      // Bluetooth delay offset +500ms shifts playback backwards by 500ms
      expect(
        parsed.findActiveLineIndex(
          const Duration(seconds: 10, milliseconds: 200),
          extraOffsetMs: 500,
        ),
        -1,
      );
      expect(
        parsed.findActiveLineIndex(
          const Duration(seconds: 10, milliseconds: 600),
          extraOffsetMs: 500,
        ),
        0,
      );
    });
  });

  group('LrcLibService Tests', () {
    test('fetches exact synced lyrics from /api/get', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, '/api/get');
        return http.Response(
          jsonEncode({
            'syncedLyrics': '[00:01.00]Test line',
            'plainLyrics': 'Test line',
          }),
          200,
        );
      });

      final service = LrcLibService(client: mockClient);
      final lyrics = await service.fetchLyrics(
        title: 'Test Track (Official Audio)',
        artist: 'Test Artist',
        durationSeconds: 180,
      );
      expect(lyrics, '[00:01.00]Test line');
    });

    test('falls back to /api/search when /api/get returns 404', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        expect(request.url.path, '/api/search');
        return http.Response(
          jsonEncode([
            {'plainLyrics': 'Plain only'},
            {'syncedLyrics': '[00:05.00]Synced fallback'},
          ]),
          200,
        );
      });

      final service = LrcLibService(client: mockClient);
      final lyrics = await service.fetchLyrics(
        title: 'Fallback Song',
        artist: 'Some Artist',
      );
      expect(lyrics, '[00:05.00]Synced fallback');
    });
  });

  group('AppearanceSettings & Localization Tests', () {
    late AppDatabase db;
    late SettingsRepository settingsRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      settingsRepo = SettingsRepository(
        database: db,
        songRepository: SongRepository(db),
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('persists OLED pure black and Liquid Glass settings', () async {
      final initial = await settingsRepo.getAppearanceSettings();
      expect(initial.usePureBlack, isFalse);
      expect(initial.useGlassEffect, isTrue);
      expect(initial.glassBlur, 16.0);

      await settingsRepo.saveAppearanceSettings(
        const AppearanceSettings(
          usePureBlack: true,
          useGlassEffect: true,
          glassBlur: 24.0,
          glassOpacity: 0.30,
        ),
      );

      final reloaded = await settingsRepo.getAppearanceSettings();
      expect(reloaded.usePureBlack, isTrue);
      expect(reloaded.glassBlur, 24.0);
      expect(reloaded.glassOpacity, 0.30);
    });

    test('persists language preference and maps AppStrings', () async {
      expect(await settingsRepo.getLanguage(), AppLanguage.en);
      await settingsRepo.setLanguage(AppLanguage.vi);
      expect(await settingsRepo.getLanguage(), AppLanguage.vi);

      expect(AppStrings.of(AppLanguage.en).settingsTitle, 'Settings');
      expect(AppStrings.of(AppLanguage.vi).settingsTitle, 'Cài đặt');
    });
  });

  group('Online Sources & Remote Song Safety Tests', () {
    test('Subsonic auth params compute standard MD5 token', () {
      const config = SubsonicConfig(
        serverUrl: 'https://music.example.com',
        username: 'admin',
        password: 'secret',
      );
      final params = OnlineSourcesService.buildAuthParams(
        config,
        saltOverride: 'mysalt',
      );
      final expectedToken = md5.convert(utf8.encode('secretmysalt')).toString();
      expect(params['u'], 'admin');
      expect(params['s'], 'mysalt');
      expect(params['t'], expectedToken);
      expect(params['t']!.length, 32);
      expect(params['v'], '1.16.1');
    });

    test('RadioStation converts to playable Song', () {
      const station = RadioStation(
        id: 'test_radio',
        name: 'Chill FM',
        genre: 'Lo-Fi',
        streamUrl: 'https://stream.example.com/chill.mp3',
      );
      final song = station.toSong();
      expect(song.format, 'RADIO');
      expect(song.filePath, 'https://stream.example.com/chill.mp3');
    });

    test('YouTubeMusicService helpers parse ytm:// paths', () {
      expect(YouTubeMusicService.extractVideoId('ytm://dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(YouTubeMusicService.extractVideoId('/music/local.mp3'), isNull);
    });

    test('SongRepository.removeMissingSongs preserves ytm:// and https:// songs', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = SongRepository(db);

      await repo.upsertSongs([
        Song(
          id: 'ytm_1',
          title: 'Online Track',
          artist: 'Artist',
          album: 'YouTube Music',
          albumArtist: 'Artist',
          genre: 'Pop',
          year: 2026,
          trackNumber: 0,
          discNumber: 0,
          duration: 180000,
          filePath: 'ytm://abc123',
          fileName: 'abc123.webm',
          format: 'YTM',
          bitrate: 160,
          sampleRate: 48000,
          fileSize: 0,
          artworkPath: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
          dateAdded: DateTime.now(),
          playCount: 0,
          isFavorite: false,
        ),
        Song(
          id: 'missing_local',
          title: 'Gone File',
          artist: 'Artist',
          album: 'Local',
          albumArtist: 'Artist',
          genre: 'Pop',
          year: 2026,
          trackNumber: 0,
          discNumber: 0,
          duration: 180000,
          filePath: '/nonexistent/path/gone.mp3',
          fileName: 'gone.mp3',
          format: 'MP3',
          bitrate: 320,
          sampleRate: 44100,
          fileSize: 1000,
          artworkPath: null,
          dateAdded: DateTime.now(),
          playCount: 0,
          isFavorite: false,
        ),
      ]);

      final removedCount = await repo.removeMissingSongs();
      expect(removedCount, 1);

      final remaining = await repo.getAllSongs();
      expect(remaining.length, 1);
      expect(remaining.first.id, 'ytm_1');

      await db.close();
    });
  });
}
