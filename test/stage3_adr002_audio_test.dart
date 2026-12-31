import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mediaScannerChannel =
      MethodChannel('com.example.paws_music/media_scanner');

  group('Stage 3 ADR-002: MusicLibraryService native MediaStore (no on_audio_query_pluse)', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late Directory tempDir;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      tempDir = await Directory.systemTemp.createTemp('paws_stage3_library_');
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.lucasjosino.on_audio_query'),
        null,
      );
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('scans API 30+ and legacy API 26-29 MediaStore maps cleanly via MethodChannel', () async {
      final api30File = File(p.join(tempDir.path, 'studio_master.flac'))
        ..writeAsBytesSync(List<int>.filled(16, 7));

      var legacyChannelInvoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.lucasjosino.on_audio_query'),
        (call) async {
          legacyChannelInvoked = true;
          return <dynamic>[];
        },
      );

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, (call) async {
        expect(call.method, 'scanDeviceAudio');
        return <Map<String, dynamic>>[
          {
            'id': 101,
            'contentUri': 'content://media/external/audio/media/101',
            'data': api30File.path,
            'displayName': 'studio_master.flac',
            'title': 'Studio Master',
            'artist': 'Artist One',
            'album': 'Album One',
            'genre': 'Jazz',
            'duration': 245000,
            'size': 0, // fallback to file stat size (16)
            'track': 2004, // disc 2, track 4
            'year': 2026,
            'dateAdded': 1700000000, // seconds epoch
            'bitrate': 960000, // bps -> 960 kbps
            'mimeType': 'audio/flac',
            'albumId': 77,
            'artworkUri': 'content://media/external/audio/albumart/77',
          },
          {
            // Minimal/null API 26-29 scoped row
            'id': 202,
            'contentUri': 'content://media/external/audio/media/202',
            'data': p.join(tempDir.path, 'missing_scoped.mp3'),
            'displayName': 'missing_scoped.mp3',
            'title': null,
            'artist': '<unknown>',
            'album': null,
            'genre': '',
            'duration': null,
            'size': -5,
            'track': -1,
            'year': -10,
            'mimeType': 'audio/mpeg',
            'albumId': 0,
          },
          {
            // Unsupported format without audio MIME should be skipped
            'id': 303,
            'contentUri': 'content://media/external/audio/media/303',
            'data': p.join(tempDir.path, 'notes.txt'),
            'displayName': 'notes.txt',
            'mimeType': 'text/plain',
          },
          {
            // Completely blank row should be skipped safely
            'id': 404,
            'contentUri': '',
            'data': '',
            'mimeType': 'audio/mpeg',
          },
        ];
      });

      final service = MusicLibraryService(
        songRepo,
        checkPermission: () async => true,
        isAndroidOverride: true,
      );

      final report = await service.scanDeviceWithReport();
      expect(legacyChannelInvoked, isFalse);
      expect(report.scanCompleted, isTrue);
      expect(report.usedNativeMediaStore, isTrue);
      expect(report.songs, hasLength(2));

      final flac = report.songs[0];
      expect(flac.title, 'Studio Master');
      expect(flac.filePath, api30File.path);
      expect(flac.format, 'FLAC');
      expect(flac.fileSize, 16);
      expect(flac.discNumber, 2);
      expect(flac.trackNumber, 4);
      expect(flac.year, 2026);
      expect(flac.bitrate, 960);
      expect(
        flac.dateAdded,
        DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000),
      );
      expect(flac.artworkPath, 'content://media/external/audio/albumart/77');

      final legacy = report.songs[1];
      expect(legacy.title, 'missing_scoped');
      expect(legacy.artist, 'Unknown Artist');
      expect(legacy.album, 'Unknown Album');
      expect(legacy.genre, 'Unknown Genre');
      expect(legacy.filePath, 'content://media/external/audio/media/202');
      expect(legacy.duration, 0);
      expect(legacy.fileSize, 0);
      expect(legacy.trackNumber, 0);
      expect(legacy.discNumber, 0);
      expect(legacy.year, 0);
      expect(legacy.bitrate, 0);
      expect(legacy.artworkPath, isNull);
    });

    test('empty native MediaStore scan never calls legacy plugin channel', () async {
      var legacyCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.lucasjosino.on_audio_query'),
        (call) async {
          legacyCalled = true;
          return <dynamic>[];
        },
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, (call) async {
        return <dynamic>[];
      });

      final service = MusicLibraryService(
        songRepo,
        checkPermission: () async => true,
        isAndroidOverride: true,
      );

      final report = await service.scanDeviceWithReport();
      expect(legacyCalled, isFalse);
      expect(report.songs, isEmpty);
      expect(report.scanCompleted, isTrue);
      expect(report.usedNativeMediaStore, isTrue);
    });

    test('native SCAN_ERROR without fallback marks scanCompleted=false', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, (call) async {
        throw PlatformException(code: 'SCAN_ERROR', message: 'MediaStore failed');
      });

      final service = MusicLibraryService(
        songRepo,
        checkPermission: () async => true,
        isAndroidOverride: true,
      );

      final report = await service.scanDeviceWithReport();
      expect(report.songs, isEmpty);
      expect(report.scanCompleted, isFalse);
      expect(report.usedNativeMediaStore, isFalse);
    });

    test('injected fallbackScanner accepts legacy Map rows', () async {
      final fallbackFile = File(p.join(tempDir.path, 'fallback_track.mp3'))
        ..writeAsBytesSync([1, 2, 3, 4]);

      final service = MusicLibraryService(
        songRepo,
        checkPermission: () async => true,
        isAndroidOverride: true,
        nativeScanner: () async => throw PlatformException(code: 'SCAN_ERROR'),
        fallbackScanner: () async => [
          {
            '_data': fallbackFile.path,
            '_display_name': 'fallback_track.mp3',
            '_size': 4,
            'title': 'Fallback Song',
            'artist': '<unknown>',
            'album': 'Fallback Album',
            'duration': 90000,
            'albumId': 55,
          },
        ],
      );

      final report = await service.scanDeviceWithReport();
      expect(report.scanCompleted, isTrue);
      expect(report.usedNativeMediaStore, isFalse);
      expect(report.songs, hasLength(1));
      expect(report.songs.first.title, 'Fallback Song');
      expect(report.songs.first.artist, 'Unknown Artist');
      expect(
        report.songs.first.artworkPath,
        'content://media/external/audio/albumart/55',
      );
    });
  });

  group('Stage 3 ADR-002: Smooth AudioFocus ducking', () {
    late AudioPlayerService service;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      service = AudioPlayerService.instance;
      await service.ensureInitialized();
      service.resetDuckForTest();
      await service.setVolume(1.0);
    });

    tearDown(() async {
      service.resetDuckForTest();
      await service.setVolume(1.0);
    });

    test('duck begin and end ramp smoothly between 1.0 and 0.25', () async {
      expect(service.isDuckingForTest, isFalse);
      expect(service.duckEnvelopeForTest, closeTo(1.0, 0.001));

      // Trigger duck begin -> should NOT snap immediately to 0.25
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      expect(service.isDuckingForTest, isTrue);
      expect(service.hasActiveDuckTimerForTest, isTrue);
      expect(service.duckEnvelopeForTest, greaterThan(0.9));

      // Mid-ramp check
      await waitUntil(
        () =>
            service.duckEnvelopeForTest < 0.99 &&
            service.duckEnvelopeForTest >
                AudioPlayerService.duckedEnvelopeTarget,
        reason: 'Duck ramp-down did not enter intermediate envelope range',
      );
      final midDown = service.duckEnvelopeForTest;
      expect(midDown, lessThan(0.99));
      expect(midDown, greaterThan(AudioPlayerService.duckedEnvelopeTarget));

      // Wait for ramp to finish
      await waitUntil(
        () =>
            !service.hasActiveDuckTimerForTest &&
            (service.duckEnvelopeForTest -
                        AudioPlayerService.duckedEnvelopeTarget)
                    .abs() <
                0.001,
        reason: 'Duck ramp-down did not converge to duckedEnvelopeTarget',
      );
      expect(service.isDuckingForTest, isTrue);
      expect(
        service.duckEnvelopeForTest,
        closeTo(AudioPlayerService.duckedEnvelopeTarget, 0.001),
      );
      expect(
        service.currentAppliedVolumeForTest,
        closeTo(AudioPlayerService.duckedEnvelopeTarget, 0.001),
      );

      // Trigger duck end -> smoothly ramp back up to 1.0
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      expect(service.isDuckingForTest, isFalse);
      expect(service.hasActiveDuckTimerForTest, isTrue);
      expect(service.duckEnvelopeForTest, lessThan(0.4));

      await waitUntil(
        () =>
            service.duckEnvelopeForTest >
                AudioPlayerService.duckedEnvelopeTarget &&
            service.duckEnvelopeForTest < 0.99,
        reason: 'Duck ramp-up did not enter intermediate envelope range',
      );
      final midUp = service.duckEnvelopeForTest;
      expect(midUp, greaterThan(AudioPlayerService.duckedEnvelopeTarget));
      expect(midUp, lessThan(0.99));

      await waitUntil(
        () =>
            !service.hasActiveDuckTimerForTest &&
            (service.duckEnvelopeForTest - 1.0).abs() < 0.001,
        reason: 'Duck ramp-up did not converge to 1.0',
      );
      expect(service.duckEnvelopeForTest, closeTo(1.0, 0.001));
      expect(service.currentAppliedVolumeForTest, closeTo(1.0, 0.001));
      expect(service.hasActiveDuckTimerForTest, isFalse);
    });

    test('overlapping duck interruptions cancel prior ramp and converge cleanly', () async {
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await waitUntil(
        () => service.duckEnvelopeForTest < 0.95,
        reason: 'Initial duck ramp-down did not start',
      );
      final afterFirstDown = service.duckEnvelopeForTest;
      // Overlap: end duck mid-ramp down
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(false, AudioInterruptionType.duck),
      );
      await waitUntil(
        () => service.duckEnvelopeForTest > afterFirstDown,
        reason: 'Overlapping duck ramp-up did not start',
      );
      // Overlap again: start duck mid-ramp up
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await waitUntil(
        () =>
            !service.hasActiveDuckTimerForTest &&
            (service.duckEnvelopeForTest -
                        AudioPlayerService.duckedEnvelopeTarget)
                    .abs() <
                0.001,
        reason: 'Overlapping duck interruptions did not converge cleanly',
      );
      expect(service.isDuckingForTest, isTrue);
      expect(service.hasActiveDuckTimerForTest, isFalse);
      expect(
        service.duckEnvelopeForTest,
        closeTo(AudioPlayerService.duckedEnvelopeTarget, 0.001),
      );
    });

    test('pause during active duck resets duck state and restores full volume', () async {
      final completed = await service.rampDuckEnvelopeForTest(
        target: AudioPlayerService.duckedEnvelopeTarget,
        duration: const Duration(milliseconds: 60),
        steps: 4,
      );
      expect(completed, isTrue);
      expect(service.duckEnvelopeForTest, closeTo(0.25, 0.001));

      // Simulate active duck interruption flag
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await service.pause();

      expect(service.isDuckingForTest, isFalse);
      expect(service.hasActiveDuckTimerForTest, isFalse);
      expect(service.duckEnvelopeForTest, closeTo(1.0, 0.001));
      expect(service.currentAppliedVolumeForTest, closeTo(1.0, 0.001));
    });

    test('stop during active duck ramp resets duck state cleanly', () async {
      service.handleAudioInterruptionForTest(
        AudioInterruptionEvent(true, AudioInterruptionType.duck),
      );
      await waitUntil(
        () =>
            service.hasActiveDuckTimerForTest &&
            service.duckEnvelopeForTest < 1.0,
        reason: 'Duck ramp did not begin before stop()',
      );
      expect(service.hasActiveDuckTimerForTest, isTrue);

      await service.stop();
      expect(service.isDuckingForTest, isFalse);
      expect(service.hasActiveDuckTimerForTest, isFalse);
      expect(service.duckEnvelopeForTest, closeTo(1.0, 0.001));
      expect(service.currentAppliedVolumeForTest, closeTo(1.0, 0.001));
    });
  });
}
