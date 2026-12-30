import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/media/artwork_disk_cache.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  String? filePath,
  int duration = 180000,
}) {
  return Song(
    id: id,
    title: title ?? 'Track $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: artist ?? 'Artist $id',
    genre: 'Electronic',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: filePath ?? '/storage/emulated/0/Music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4000000,
    artworkPath: null,
    dateAdded: DateTime.utc(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _SeekTrackingJustAudioMock {
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final List<Duration> recordedSeeks = [];
  String? _lastPlayerId;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          _lastPlayerId = playerId;
          _registerPlayer(playerId);
          return null;
        }
        return {};
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    );
  }

  void _registerPlayer(String playerId) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MethodChannel('com.ryanheise.just_audio.methods.$playerId'),
      (call) async {
        switch (call.method) {
          case 'load':
            _emitPlayback(
              playerId,
              processingStateIndex: 3,
              positionMicros: const Duration(seconds: 60).inMicroseconds,
              durationMicros: const Duration(minutes: 4).inMicroseconds,
            );
            return {'duration': const Duration(minutes: 4).inMicroseconds};
          case 'play':
            _dataSinks[playerId]?.success({'playing': true});
            return {};
          case 'pause':
            _dataSinks[playerId]?.success({'playing': false});
            return {};
          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            recordedSeeks.add(Duration(microseconds: posMicros));
            _emitPlayback(
              playerId,
              processingStateIndex: 3,
              positionMicros: posMicros,
              durationMicros: const Duration(minutes: 4).inMicroseconds,
            );
            return {};
          default:
            return {};
        }
      },
    );

    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.events.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _eventSinks[playerId] = events,
        onCancel: (_) => _eventSinks.remove(playerId),
      ),
    );
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.data.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _dataSinks[playerId] = events,
        onCancel: (_) => _dataSinks.remove(playerId),
      ),
    );
  }

  void emitPosition(Duration position) {
    final id = _lastPlayerId;
    if (id == null) return;
    _emitPlayback(
      id,
      processingStateIndex: 3,
      positionMicros: position.inMicroseconds,
      durationMicros: const Duration(minutes: 4).inMicroseconds,
    );
  }

  void _emitPlayback(
    String playerId, {
    required int processingStateIndex,
    required int positionMicros,
    required int durationMicros,
  }) {
    _eventSinks[playerId]?.success({
      'processingState': processingStateIndex,
      'updatePosition': positionMicros,
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'bufferedPosition': durationMicros,
      'duration': durationMicros,
      'currentIndex': 0,
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  // =========================================================================
  // P2-11(C): ArtworkDiskCache O(1) byte counter + 1-time lazy disk hydration
  // =========================================================================
  group('P2-11(C) ArtworkDiskCache O(1) byte counter', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_art_cache_p2_11_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'hydrates from disk at most once across writes, cache hits, and LRU evictions',
      () async {
        // Seed a pre-existing cached file on disk before creating cache instance.
        final artSubdir = Directory(
          p.join(tempDir.path, ArtworkDiskCache.cacheSubdirName),
        );
        await artSubdir.create(recursive: true);
        const seedUrl = 'https://example.com/art/seed.jpg';
        final seedFile = File(
          p.join(artSubdir.path, '${ArtworkDiskCache.cacheKeyForUrl(seedUrl)}.img'),
        );
        await seedFile.writeAsBytes(List<int>.filled(100, 7), flush: true);

        final client = MockClient((request) async {
          return http.Response.bytes(List<int>.filled(100, 42), 200);
        });
        addTearDown(client.close);

        final cache = ArtworkDiskCache(
          maxBytes: 250,
          cacheDirProvider: () async => tempDir,
          httpClient: client,
        );

        // Initial O(1) size check hydrates pre-existing file exactly once.
        expect(await cache.getCacheSizeBytes(), 100);
        expect(cache.diskScanCountForTest, 1);

        // Second size read does NOT re-scan disk.
        expect(await cache.getCacheSizeBytes(), 100);
        expect(cache.diskScanCountForTest, 1);

        // Writing 4 new 100-byte artworks triggers multiple LRU evictions
        // (maxBytes = 250 => at most 2 files = 200 bytes retained) with ZERO
        // extra cacheDir.list() scans.
        for (var i = 1; i <= 4; i++) {
          final file = await cache.getOrFetch('https://example.com/art/$i.jpg');
          expect(file, isNotNull);
          expect(await file!.exists(), isTrue);
        }
        await cache.waitForPendingIo();

        expect(cache.diskScanCountForTest, 1);
        final reportedBytes = await cache.getCacheSizeBytes();
        expect(reportedBytes, lessThanOrEqualTo(250));
        expect(reportedBytes, 200);

        // Verify tracked byte count matches actual bytes on disk.
        var diskBytes = 0;
        await for (final entity in artSubdir.list(followLinks: false)) {
          if (entity is File && entity.path.endsWith('.img')) {
            diskBytes += await entity.length();
          }
        }
        expect(reportedBytes, diskBytes);

        // clearCache deletes files and resets O(1) byte counter cleanly.
        await cache.clearCache();
        expect(await cache.getCacheSizeBytes(), 0);
      },
    );
  });

  // =========================================================================
  // P2-12(C): SleepTimerService.dispose() & provider teardown
  // =========================================================================
  group('P2-12(C) SleepTimerService teardown & dispose', () {
    test(
      'dispose cancels countdown, closes remainingStream, is idempotent, and blocks further timers',
      () async {
        final timerService = SleepTimerService.forTesting();
        final streamDone = Completer<void>();
        final events = <Duration?>[];
        final sub = timerService.remainingStream.listen(
          events.add,
          onDone: () {
            if (!streamDone.isCompleted) streamDone.complete();
          },
        );
        addTearDown(sub.cancel);

        timerService.setTimer(const Duration(minutes: 5));
        expect(timerService.isActive, isTrue);
        expect(timerService.remaining, const Duration(minutes: 5));
        expect(timerService.isDisposed, isFalse);

        timerService.dispose();
        expect(timerService.isDisposed, isTrue);
        expect(timerService.isActive, isFalse);
        expect(timerService.remaining, isNull);
        await streamDone.future.timeout(const Duration(seconds: 2));

        // Idempotent second dispose & post-dispose no-op guards.
        expect(() => timerService.dispose(), returnsNormally);
        expect(() => timerService.setTimer(const Duration(minutes: 1)), returnsNormally);
        expect(() => timerService.setStopAfterCurrentSong(), returnsNormally);
        expect(timerService.isActive, isFalse);
      },
    );

    test(
      'sleepTimerServiceProvider cancels active timer on ProviderContainer dispose',
      () {
        final container = ProviderContainer();
        final service = container.read(sleepTimerServiceProvider);
        service.setTimer(const Duration(minutes: 10));
        expect(service.isActive, isTrue);

        container.dispose();
        expect(service.isActive, isFalse);
        expect(service.remaining, isNull);
      },
    );
  });

  // =========================================================================
  // P2-15(C): MusicLibraryService.scanDevice() single-flight re-entrancy lock
  // =========================================================================
  group('P2-15(C) MusicLibraryService single-flight scan lock', () {
    late Directory tempDir;
    late AppDatabase db;
    late SongRepository songRepo;
    late File sampleMp3;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_scan_lock_p2_15_');
      db = AppDatabase.forTesting(
        NativeDatabase(File(p.join(tempDir.path, 'scan_lock.sqlite'))),
      );
      songRepo = SongRepository(db);
      sampleMp3 = File(p.join(tempDir.path, 'song1.mp3'));
      await sampleMp3.writeAsBytes(const <int>[0, 1, 2, 3], flush: true);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'coalesces overlapping Future.wait scans into a single native scan and releases lock after completion',
      () async {
        var nativeScanCalls = 0;
        final gate = Completer<void>();

        final service = MusicLibraryService(
          songRepo,
          isAndroidOverride: true,
          checkPermission: () async => true,
          nativeScanner: () async {
            nativeScanCalls++;
            await gate.future;
            return [
              {
                'id': 'ms_1',
                'title': 'Single Flight Song',
                'artist': 'Tester',
                'album': 'Test Album',
                'duration': 185000,
                'data': sampleMp3.path,
                'displayName': 'song1.mp3',
                'size': 4,
                'dateAdded': 1700000000,
              },
            ];
          },
        );

        final f1 = service.scanDevice();
        final f2 = service.scanDevice();
        final f3 = service.scanDeviceWithReport();

        expect(service.isScanning, isTrue);
        gate.complete();

        final results = await Future.wait<dynamic>([f1, f2, f3]);
        expect(nativeScanCalls, 1);
        expect(service.isScanning, isFalse);
        expect((results[0] as List<Song>).length, 1);
        expect((results[1] as List<Song>).length, 1);
        expect((results[2] as LibraryScanReport).songs.length, 1);
        expect((results[2] as LibraryScanReport).scanCompleted, isTrue);

        // A subsequent scan after completion runs fresh.
        final secondScan = await service.scanDevice();
        expect(nativeScanCalls, 2);
        expect(secondScan.length, 1);
        expect(service.isScanning, isFalse);
      },
    );

    test(
      'releases single-flight lock cleanly when scanner throws so retry succeeds',
      () async {
        var attempt = 0;
        final service = MusicLibraryService(
          songRepo,
          isAndroidOverride: true,
          checkPermission: () async => true,
          nativeScanner: () async {
            attempt++;
            if (attempt == 1) {
              throw StateError('Simulated MediaStore failure');
            }
            return [
              {
                'id': 'ms_retry',
                'title': 'Recovered Song',
                'artist': 'Tester',
                'album': 'Retry Album',
                'duration': 120000,
                'data': sampleMp3.path,
                'displayName': 'song1.mp3',
                'size': 4,
                'dateAdded': 1700000000,
              },
            ];
          },
        );

        await expectLater(
          Future.wait([service.scanDevice(), service.scanDevice()]),
          throwsA(isA<StateError>()),
        );
        expect(service.isScanning, isFalse);
        expect(attempt, 1);

        final retrySongs = await service.scanDevice();
        expect(attempt, 2);
        expect(retrySongs.length, 1);
        expect(retrySongs.first.title, 'Recovered Song');
        expect(service.isScanning, isFalse);
      },
    );
  });

  // =========================================================================
  // P3-1(C): BackupService single-listing lyrics directory export
  // =========================================================================
  group('P3-1(C) BackupService single-listing lyrics export', () {
    late Directory tempDir;
    late AppDatabase db;
    late SongRepository songRepo;
    late BackupService backupService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('paws_backup_lrc_p3_1_');
      db = AppDatabase.forTesting(
        NativeDatabase(File(p.join(tempDir.path, 'backup_p3_1.sqlite'))),
      );
      songRepo = SongRepository(db);
      backupService = BackupService(db, documentsDirProvider: () async => tempDir);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'exports valid .lrc files via single directory listing while filtering unsafe, oversized, empty, and non-lrc files',
      () async {
        final lyricsDir = Directory(p.join(tempDir.path, 'lyrics'));
        await lyricsDir.create(recursive: true);

        await songRepo.upsertSongs([
          _makeSong('valid_1', filePath: '/music/valid_1.mp3'),
          _makeSong('valid_2', filePath: '/music/valid_2.mp3'),
          _makeSong('oversized', filePath: '/music/oversized.mp3'),
          _makeSong('empty_lrc', filePath: '/music/empty.mp3'),
          _makeSong('missing_lrc', filePath: '/music/missing.mp3'),
          _makeSong('../escape', filePath: '/music/escape.mp3'),
        ]);

        await File(p.join(lyricsDir.path, 'valid_1.lrc'))
            .writeAsString('[00:01.00] Line one\n', flush: true);
        await File(p.join(lyricsDir.path, 'valid_2.lrc'))
            .writeAsString('[00:02.00] Tiếng Việt\n', flush: true);
        await File(p.join(lyricsDir.path, 'oversized.lrc')).writeAsString(
          'A' * (BackupService.maxBackupLyricsBytes + 10),
          flush: true,
        );
        await File(p.join(lyricsDir.path, 'empty_lrc.lrc'))
            .writeAsString('   \n', flush: true);
        await File(p.join(lyricsDir.path, 'ignored.txt'))
            .writeAsString('not an lrc file', flush: true);
        await Directory(p.join(lyricsDir.path, 'nested.lrc')).create();

        final payload = await backupService.buildBackupPayload();
        final lyrics = payload['lyrics'] as Map<String, dynamic>;

        expect(lyrics.length, 2);
        expect(lyrics['/music/valid_1.mp3'], '[00:01.00] Line one\n');
        expect(lyrics['/music/valid_2.mp3'], '[00:02.00] Tiếng Việt\n');
        expect(lyrics.containsKey('/music/oversized.mp3'), isFalse);
        expect(lyrics.containsKey('/music/empty.mp3'), isFalse);
        expect(lyrics.containsKey('/music/missing.mp3'), isFalse);
        expect(lyrics.containsKey('/music/escape.mp3'), isFalse);
      },
    );
  });

  // =========================================================================
  // P3-3(C): PawsAudioHandler configurable FF/RW skip intervals
  // =========================================================================
  group('P3-3(C) PawsAudioHandler configurable skip intervals', () {
    late _SeekTrackingJustAudioMock mockJustAudio;
    late AudioPlayerService playerService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      mockJustAudio = _SeekTrackingJustAudioMock()..install();
      playerService = AudioPlayerService.instance;
      await playerService.ensureInitialized();
      await playerService.applyPlaybackSettings(
        enableNotification: false,
        autoPlay: false,
        rememberQueue: false,
      );
      await playerService.clearQueue();
      await playerService.setQueue([_makeSong('skip_1')], startIndex: 0);
      await playerService.seek(const Duration(seconds: 60));
      await pumpEventQueue(times: 5);
      mockJustAudio.recordedSeeks.clear();
    });

    tearDown(() async {
      await playerService.clearQueue();
    });

    test('defaults to 10s and clamps out-of-range constructor/setter intervals to [5, 60]s', () async {
      final defaultHandler = PawsAudioHandler(playerService: playerService);
      addTearDown(defaultHandler.dispose);
      expect(defaultHandler.fastForwardInterval, const Duration(seconds: 10));
      expect(defaultHandler.rewindInterval, const Duration(seconds: 10));

      final clampedHandler = PawsAudioHandler(
        playerService: playerService,
        fastForwardInterval: const Duration(seconds: 1),
        rewindInterval: const Duration(seconds: 120),
      );
      addTearDown(clampedHandler.dispose);
      expect(clampedHandler.fastForwardInterval, const Duration(seconds: 5));
      expect(clampedHandler.rewindInterval, const Duration(seconds: 60));

      clampedHandler.setSkipIntervals(
        fastForward: const Duration(seconds: 25),
        rewind: const Duration(seconds: 15),
      );
      expect(clampedHandler.fastForwardInterval, const Duration(seconds: 25));
      expect(clampedHandler.rewindInterval, const Duration(seconds: 15));

      // Verify fastForward() and rewind() seek by the configured intervals.
      await clampedHandler.play();
      await clampedHandler.seek(const Duration(seconds: 60));
      for (var i = 0; i < 40; i++) {
        if (playerService.currentState.position.inSeconds >= 59) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(playerService.currentState.position.inSeconds, inInclusiveRange(59, 61));

      await clampedHandler.fastForward();
      for (var i = 0; i < 40; i++) {
        if (playerService.currentState.position.inSeconds >= 84) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(playerService.currentState.position.inSeconds, inInclusiveRange(84, 86));

      await clampedHandler.rewind();
      for (var i = 0; i < 40; i++) {
        if (playerService.currentState.position.inSeconds <= 71) break;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(playerService.currentState.position.inSeconds, inInclusiveRange(69, 71));
    });
  });

  // =========================================================================
  // P3-4(C): HistoryRepository retention & transactional pruning (SQLite WAL)
  // =========================================================================
  group('P3-4(C) HistoryRepository retention & pruning (SQLite WAL)', () {
    late Directory tempDir;
    late File dbFile;
    late AppDatabase db;
    late SongRepository songRepo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_history_p3_4_');
      dbFile = File(p.join(tempDir.path, 'history_wal.sqlite'));
      db = AppDatabase.forTesting(
        NativeDatabase(
          dbFile,
          setup: (rawDb) {
            rawDb.execute('PRAGMA journal_mode = WAL;');
            rawDb.execute('PRAGMA foreign_keys = ON;');
          },
        ),
      );
      songRepo = SongRepository(db);
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'prunes oldest history rows beyond maxHistoryEntries atomically while keeping queries and FK integrity intact',
      () async {
        final songs = List<Song>.generate(
          5,
          (i) => _makeSong('hist_song_$i', duration: 120000 + i * 10000),
        );
        await songRepo.upsertSongs(songs);

        final repo = HistoryRepository(db, maxHistoryEntries: 10);
        final now = DateTime.now();
        final baseTime = DateTime(now.year, now.month, now.day, 8, 0, 0);

        for (var i = 0; i < 25; i++) {
          await repo.recordPlayedSong(
            songs[i % songs.length].id,
            playedAt: baseTime.add(Duration(minutes: i)),
          );
        }

        // Only the 10 newest rows should remain (i = 15..24).
        final allEntries = await repo.getHistoryEntriesByPeriod(
          HistoryPeriod.allTime,
          limit: 100,
        );
        expect(allEntries.length, 10);
        expect(allEntries.first.playedAt, baseTime.add(const Duration(minutes: 24)));
        expect(allEntries.last.playedAt, baseTime.add(const Duration(minutes: 15)));

        // Recently played songs remain valid and deduplicated.
        final recentSongs = await repo.getRecentlyPlayedSongs(limit: 10);
        expect(recentSongs.length, 5);
        expect(recentSongs.first.id, songs[24 % songs.length].id);

        // Listening insights match the retained 10 rows.
        final insights = await repo.getListeningInsights(days: 14);
        expect(insights.totalPlaysInPeriod, 10);
        expect(insights.totalTimeMsInPeriod, greaterThan(0));

        // Explicit pruneExcessHistory trims down to a smaller cap and returns deleted count.
        final deleted = await repo.pruneExcessHistory(maxEntries: 4);
        expect(deleted, 6);
        final afterExplicitPrune = await repo.getHistoryEntriesByPeriod(
          HistoryPeriod.allTime,
          limit: 100,
        );
        expect(afterExplicitPrune.length, 4);
        expect(
          afterExplicitPrune.first.playedAt,
          baseTime.add(const Duration(minutes: 24)),
        );
        expect(
          afterExplicitPrune.last.playedAt,
          baseTime.add(const Duration(minutes: 21)),
        );

        // SQLite WAL integrity & FK checks must be completely clean.
        final fkRows = await db.customSelect('PRAGMA foreign_key_check').get();
        expect(fkRows, isEmpty);
        final integrityRow =
            await db.customSelect('PRAGMA integrity_check').getSingle();
        expect(integrityRow.data.values.first, 'ok');
      },
    );
  });
}
