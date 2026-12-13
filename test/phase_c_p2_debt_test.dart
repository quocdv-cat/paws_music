import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  String? artworkPath,
  bool isFavorite = false,
  int playCount = 0,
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
    artworkPath: artworkPath,
    dateAdded: DateTime(2025, 1, 1),
    lastPlayed: null,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late HistoryRepository historyRepo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    historyRepo = HistoryRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('Phase C P2-7 — BackupService hardening & user metadata round-trip', () {
    test('rejects missing, non-integer, zero, negative, and future backup versions', () async {
      await songRepo.upsertSongs([_makeSong('v1', filePath: '/music/v1.mp3')]);
      final backup = BackupService(db);

      final invalidPayloads = <Map<String, dynamic>>[
        {'favorites': ['/music/v1.mp3']},
        {'version': '2', 'favorites': ['/music/v1.mp3']},
        {'version': 1.5, 'favorites': ['/music/v1.mp3']},
        {'version': 0, 'favorites': ['/music/v1.mp3']},
        {'version': -1, 'favorites': ['/music/v1.mp3']},
        {
          'version': BackupService.currentBackupVersion + 1,
          'favorites': ['/music/v1.mp3'],
        },
      ];

      for (final payload in invalidPayloads) {
        await expectLater(
          () => backup.restoreFromJsonString(jsonEncode(payload)),
          throwsFormatException,
        );
      }

      // Database state must remain completely untouched after rejected restores.
      final song = await songRepo.getSongById('v1');
      expect(song?.isFavorite, isFalse);
    });

    test('sanitizes malformed equalizer JSON and validates/clamps restored settings', () async {
      final backup = BackupService(db);
      final hostilePayload = jsonEncode({
        'version': BackupService.currentBackupVersion,
        'equalizer': {
          'enabled': true,
          'currentPreset': 'P' * 120,
          'bands': [
            999.0,
            -999.0,
            'bad',
            5.5,
            ...List<double>.filled(40, 12.0),
          ],
          'bassBoost': 4.5,
          'virtualizer': -2.0,
          'reverb': 0.75,
          'injectedKey': 'should_be_dropped',
        },
        'settings': {
          'settings_theme_mode': 'invalid_mode',
          'settings_language': 'vi',
          'settings_default_repeat': 'bogus',
          'settings_glass_blur': 999.0,
          'settings_glass_opacity': 0.001,
          'settings_glow_intensity': -5.0,
          'settings_lyrics_animation_speed': 5.0,
          'settings_background_blur_intensity': 9.0,
          'lyrics_delay_ms': 999999,
          'settings_pure_black': true,
        },
      });

      await backup.restoreFromJsonString(hostilePayload);

      final prefs = await SharedPreferences.getInstance();
      final eqRaw = prefs.getString('paws_equalizer_settings');
      expect(eqRaw, isNotNull);
      final eqMap = jsonDecode(eqRaw!) as Map<String, dynamic>;
      expect(eqMap.containsKey('injectedKey'), isFalse);
      expect((eqMap['currentPreset'] as String).length, 64);

      final eqState = EqualizerState.fromJson(eqMap);
      expect(eqState.bands.length, 32);
      expect(eqState.bands[0], EqualizerState.maxHardwareGainDb);
      expect(eqState.bands[1], EqualizerState.minHardwareGainDb);
      expect(eqState.bands[2], 0.0);
      expect(eqState.bands[3], 5.5);
      expect(eqState.bassBoost, 1.0);
      expect(eqState.virtualizer, 0.0);
      expect(eqState.reverb, 0.75);

      // Invalid string enums must be ignored; valid ones written.
      expect(prefs.getString('settings_theme_mode'), isNull);
      expect(prefs.getString('settings_default_repeat'), isNull);
      expect(prefs.getString('settings_language'), 'vi');
      expect(prefs.getBool('settings_pure_black'), isTrue);

      // Numeric bounds must be clamped cleanly.
      expect(prefs.getDouble('settings_glass_blur'), 30.0);
      expect(prefs.getDouble('settings_glass_opacity'), 0.05);
      expect(prefs.getDouble('settings_glow_intensity'), 0.0);
      expect(prefs.getDouble('settings_lyrics_animation_speed'), 1.4);
      expect(prefs.getDouble('settings_background_blur_intensity'), 1.5);
      expect(prefs.getInt('lyrics_delay_ms'), 3000);
    });

    test('exports and restores user-edited song metadata tags and writes .lrc atomically', () async {
      final tempDir = await Directory.systemTemp.createTemp('paws_p2_7_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final lyricsDir = Directory(p.join(tempDir.path, 'lyrics'));
      await lyricsDir.create(recursive: true);

      await songRepo.upsertSongs([
        _makeSong(
          'meta_song',
          title: 'Edited Title',
          artist: 'Edited Artist',
          album: 'Edited Album',
          albumArtist: 'Edited Album Artist',
          genre: 'Synthwave',
          year: 2023,
          trackNumber: 7,
          discNumber: 2,
          filePath: '/storage/music/meta_song.mp3',
        ),
      ]);

      final lrcFile = File(p.join(lyricsDir.path, 'meta_song.lrc'));
      const originalLrc = '[00:01.00]Restored lyrics line';
      await lrcFile.writeAsString(originalLrc, encoding: utf8, flush: true);

      final backup = BackupService(
        db,
        documentsDirProvider: () async => tempDir,
      );
      final payload = await backup.buildBackupPayload();
      expect(payload['songMetadata'], isA<List>());

      // Simulate re-scan resetting tags to raw defaults and overwriting .lrc.
      await songRepo.updateSongMetadata(
        id: 'meta_song',
        title: 'Raw Filename',
        artist: 'Unknown Artist',
        album: 'Unknown Album',
        albumArtist: 'Unknown Artist',
        genre: 'Unknown Genre',
        year: 0,
        trackNumber: 0,
        discNumber: 0,
      );
      await lrcFile.writeAsString('[00:00.00]Stale', encoding: utf8, flush: true);

      final result = await backup.restoreFromJsonString(jsonEncode(payload));
      expect(result.metadataRestored, 1);
      expect(result.lyricsRestored, 1);

      final restored = await songRepo.getSongById('meta_song');
      expect(restored?.title, 'Edited Title');
      expect(restored?.artist, 'Edited Artist');
      expect(restored?.album, 'Edited Album');
      expect(restored?.albumArtist, 'Edited Album Artist');
      expect(restored?.genre, 'Synthwave');
      expect(restored?.year, 2023);
      expect(restored?.trackNumber, 7);
      expect(restored?.discNumber, 2);

      // Atomic rename leaves no leftover .tmp files in lyricsDir.
      expect(await lrcFile.readAsString(encoding: utf8), originalLrc);
      final remainingFiles = await lyricsDir.list().toList();
      expect(
        remainingFiles.where((f) => f.path.contains('.tmp.')),
        isEmpty,
      );
    });
  });

  group('Phase C P2-9 — SQL GROUP BY + LIMIT album/artist search', () {
    test('searchAlbums aggregates in SQL, escapes wildcards, sorts case-insensitively, and enforces limit', () async {
      final songs = <Song>[
        // Album with 2 tracks, one with artwork & albumArtist
        _makeSong(
          'alb_1',
          album: '100% Pure_Hits',
          artist: 'Various',
          albumArtist: 'DJ Synth',
          year: 2022,
          duration: 120000,
          artworkPath: '/art/pure.jpg',
        ),
        _makeSong(
          'alb_2',
          album: '100% Pure_Hits',
          artist: 'Guest',
          albumArtist: 'Unknown Artist',
          year: 2024,
          duration: 180000,
        ),
        // Non-matching album that would match unescaped % / _ wildcards
        _makeSong(
          'alb_3',
          album: '1000 PureXHits',
          artist: 'Other',
        ),
        // 30 distinct albums matching "Echo"
        for (var i = 0; i < 30; i++)
          _makeSong(
            'echo_$i',
            album: i.isEven
                ? 'echo album ${i.toString().padLeft(2, '0')}'
                : 'Echo Album ${i.toString().padLeft(2, '0')}',
            artist: 'Echo Band',
            duration: 100000,
          ),
      ];
      await songRepo.upsertSongs(songs);

      // Wildcard escape check
      final escaped = await albumRepo.searchAlbums('100% Pure_');
      expect(escaped, hasLength(1));
      expect(escaped.first.name, '100% Pure_Hits');
      expect(escaped.first.artist, 'DJ Synth');
      expect(escaped.first.songCount, 2);
      expect(escaped.first.totalDurationMs, 300000);
      expect(escaped.first.year, 2022);
      expect(escaped.first.artworkPath, '/art/pure.jpg');

      // Limit & case-insensitive ordering check
      final limited = await albumRepo.searchAlbums('Echo', limit: 5);
      expect(limited, hasLength(5));
      expect(
        limited.map((a) => a.name.toLowerCase()).toList(),
        [
          'echo album 00',
          'echo album 01',
          'echo album 02',
          'echo album 03',
          'echo album 04',
        ],
      );

      expect(await albumRepo.searchAlbums('   '), isEmpty);
      expect(await albumRepo.searchAlbums('Echo', limit: 0), isEmpty);
    });

    test('searchArtists aggregates distinct albums in SQL, escapes wildcards, and enforces limit', () async {
      final songs = <Song>[
        _makeSong('ar_1', artist: 'A_B%C', album: 'Album 1', artworkPath: '/art/a.jpg'),
        _makeSong('ar_2', artist: 'A_B%C', album: 'Album 1'),
        _makeSong('ar_3', artist: 'A_B%C', album: 'Album 2'),
        _makeSong('ar_4', artist: 'AXBZZC', album: 'Album X'),
        for (var i = 0; i < 25; i++)
          _makeSong(
            'nova_$i',
            artist: 'Nova Artist ${i.toString().padLeft(2, '0')}',
            album: 'Disc ${i % 3}',
          ),
      ];
      await songRepo.upsertSongs(songs);

      final escaped = await artistRepo.searchArtists('A_B%');
      expect(escaped, hasLength(1));
      expect(escaped.first.name, 'A_B%C');
      expect(escaped.first.songCount, 3);
      expect(escaped.first.albumCount, 2);
      expect(escaped.first.artworkPath, '/art/a.jpg');

      final limited = await artistRepo.searchArtists('Nova', limit: 4);
      expect(limited, hasLength(4));
      expect(
        limited.map((a) => a.name).toList(),
        [
          'Nova Artist 00',
          'Nova Artist 01',
          'Nova Artist 02',
          'Nova Artist 03',
        ],
      );

      expect(await artistRepo.searchArtists(''), isEmpty);
      expect(await artistRepo.searchArtists('Nova', limit: -1), isEmpty);
    });
  });

  group('Phase C P2-10 — HistoryRepository bounded reads & SQL aggregations', () {
    test('getHistoryEntriesByPeriod bounds allTime reads by default and supports limit/offset pagination', () async {
      await songRepo.upsertSongs([_makeSong('h_song', duration: 200000)]);

      final baseTime = DateTime(2026, 10, 1, 12, 0);
      await db.batch((batch) {
        for (var i = 0; i < 550; i++) {
          batch.insert(
            db.recentlyPlayedHistory,
            RecentlyPlayedHistoryCompanion.insert(
              songId: 'h_song',
              playedAt: Value(baseTime.add(Duration(minutes: i))),
            ),
          );
        }
      });

      final defaultAllTime =
          await historyRepo.getHistoryEntriesByPeriod(HistoryPeriod.allTime);
      expect(defaultAllTime, hasLength(HistoryRepository.defaultHistoryPageLimit));
      expect(
        defaultAllTime.first.playedAt,
        baseTime.add(const Duration(minutes: 549)),
      );

      final page2 = await historyRepo.getHistoryEntriesByPeriod(
        HistoryPeriod.allTime,
        limit: 100,
        offset: 500,
      );
      expect(page2, hasLength(50));
      expect(page2.last.playedAt, baseTime);

      expect(
        await historyRepo.getHistoryEntriesByPeriod(
          HistoryPeriod.allTime,
          limit: 0,
        ),
        isEmpty,
      );
    });

    test('getListeningInsights computes streaks, daily totals, and peak hour via SQL on empty & large history', () async {
      // Empty database check
      final empty = await historyRepo.getListeningInsights(
        days: 7,
        nowOverride: DateTime(2026, 12, 10, 15, 0),
      );
      expect(empty.currentStreakDays, 0);
      expect(empty.longestStreakDays, 0);
      expect(empty.activeDaysCount, 0);
      expect(empty.peakListeningHour, isNull);
      expect(empty.peakHourPlayCount, 0);
      expect(empty.dailyActivity, hasLength(7));
      expect(empty.totalPlaysInPeriod, 0);
      expect(empty.totalTimeMsInPeriod, 0);

      // Populated history across multiple streaks (current streak ending yesterday)
      await songRepo.upsertSongs([
        _makeSong('ins_1', duration: 150000),
        _makeSong('ins_2', duration: 250000),
      ]);

      final now = DateTime(2026, 12, 10, 14, 0);
      await db.batch((batch) {
        // 5-day historical streak: Nov 1..5 at 18:xx
        for (var d = 1; d <= 5; d++) {
          batch.insert(
            db.recentlyPlayedHistory,
            RecentlyPlayedHistoryCompanion.insert(
              songId: 'ins_1',
              playedAt: Value(DateTime(2026, 11, d, 18, 10)),
            ),
          );
        }
        // 3-day current streak ending yesterday: Dec 7..9
        // Put 10 plays at hour 22 on Dec 8 so peak hour is clearly 22.
        batch.insert(
          db.recentlyPlayedHistory,
          RecentlyPlayedHistoryCompanion.insert(
            songId: 'ins_1',
            playedAt: Value(DateTime(2026, 12, 7, 10, 0)),
          ),
        );
        for (var i = 0; i < 10; i++) {
          batch.insert(
            db.recentlyPlayedHistory,
            RecentlyPlayedHistoryCompanion.insert(
              songId: 'ins_2',
              playedAt: Value(DateTime(2026, 12, 8, 22, i)),
            ),
          );
        }
        batch.insert(
          db.recentlyPlayedHistory,
          RecentlyPlayedHistoryCompanion.insert(
            songId: 'ins_1',
            playedAt: Value(DateTime(2026, 12, 9, 11, 30)),
          ),
        );
      });

      final insights = await historyRepo.getListeningInsights(
        days: 7,
        nowOverride: now,
      );
      expect(insights.currentStreakDays, 3);
      expect(insights.longestStreakDays, 5);
      expect(insights.activeDaysCount, 8);
      expect(insights.peakListeningHour, 22);
      expect(insights.peakHourPlayCount, 10);
      expect(insights.totalPlaysInPeriod, 12);
      expect(insights.totalTimeMsInPeriod, 2 * 150000 + 10 * 250000);
      expect(insights.dailyActivity.first.date, DateTime(2026, 12, 4));
      expect(insights.dailyActivity.last.date, DateTime(2026, 12, 10));
      expect(insights.dailyActivity.last.playCount, 0);
    });
  });
}
