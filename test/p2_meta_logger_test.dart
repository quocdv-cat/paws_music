import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/diagnostics/app_logger.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/favorites_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/song_details/song_details_screen.dart';
import 'package:paws_music/widgets/edit_song_tags_dialog.dart';
import 'package:paws_music/widgets/loading_skeletons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _makeSong({
  required String id,
  String title = 'Original Title',
  String artist = 'Original Artist',
  String album = 'Original Album',
  String albumArtist = 'Original Album Artist',
  String genre = 'Pop',
  int year = 2024,
  int trackNumber = 2,
  int discNumber = 1,
  String? artworkPath,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    genre: genre,
    year: year,
    trackNumber: trackNumber,
    discNumber: discNumber,
    duration: 210000,
    filePath: '/storage/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4200000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2025, 1, 1),
    lastPlayed: null,
    playCount: 0,
    isFavorite: false,
  );
}

class _DelayedSongRepository extends SongRepository {
  _DelayedSongRepository(super.database, this.completer);

  final Completer<Song?> completer;

  @override
  Future<Song?> getSongById(String id) => completer.future;
}

void main() {
  group('AppLogger', () {
    late Directory tempDir;
    late List<String> consoleLines;
    late AppLogger logger;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('pawse_logger_test_');
      consoleLines = <String>[];
      logger = AppLogger(
        storageDirectory: tempDir,
        consoleSink: consoleLines.add,
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('logs all levels with tag, error, stackTrace and scrubs secrets', () async {
      const secretUrl =
          'https://rr1---sn.googlevideo.com/videoplayback?expire=1735000000&ip=203.0.113.9&sig=topSecretSig&lsig=topSecretLsig&token=secretTok&n=secretN&cpn=secretCpn&itag=251';
      await logger.debug('Fetching stream $secretUrl', tag: 'YTM-Proxy');
      await logger.info('Authorization: Bearer superSecretBearer123', tag: 'Auth');
      await logger.warn('Cookie: SAPISID=secretCookieValue', tag: 'Network');
      await logger.error(
        'Playback failure',
        tag: 'Player',
        error: StateError('Failed with SAPISID=inlineSecret99'),
        stackTrace: StackTrace.current,
      );

      expect(consoleLines, hasLength(4));
      expect(consoleLines[0], contains('[DEBUG] [YTM-Proxy]'));
      expect(consoleLines[1], contains('[INFO] [Auth]'));
      expect(consoleLines[2], contains('[WARN] [Network]'));
      expect(consoleLines[3], contains('[ERROR] [Player]'));

      final logs = await logger.readLogs();
      expect(logs, contains('[DEBUG] [YTM-Proxy]'));
      expect(logs, contains('[INFO] [Auth]'));
      expect(logs, contains('[WARN] [Network]'));
      expect(logs, contains('[ERROR] [Player]'));
      expect(logs, contains('Playback failure'));
      expect(logs, contains('Error: Bad state:'));
      expect(logs, contains('StackTrace:'));
      expect(logs, contains('itag=251'));

      for (final secret in const [
        '1735000000',
        '203.0.113.9',
        'topSecretSig',
        'topSecretLsig',
        'secretTok',
        'secretN',
        'secretCpn',
        'superSecretBearer123',
        'secretCookieValue',
        'inlineSecret99',
      ]) {
        expect(logs, isNot(contains(secret)));
        expect(consoleLines.join('\n'), isNot(contains(secret)));
      }
    });

    test('rotates at 256 KB to app_diagnostic.log.1 and exports/clears cleanly', () async {
      final path = await logger.getLogFilePath();
      expect(p.basename(path), equals(AppLogger.logFileName));

      // Write ~320 KB across multiple entries so rotation triggers past 256 KB.
      final payload = 'A' * (32 * 1024);
      for (var i = 0; i < 10; i++) {
        await logger.info('LOG_ENTRY_$i $payload', tag: 'Stress');
      }

      final activeSize = await logger.getLogSizeBytes();
      expect(activeSize, greaterThan(0));
      expect(activeSize, lessThanOrEqualTo(AppLogger.maxLogSizeBytes));

      final rotatedFile = File(p.join(tempDir.path, AppLogger.rotatedLogFileName));
      expect(await rotatedFile.exists(), isTrue);

      final activeLogs = await logger.readLogs();
      expect(activeLogs, contains('LOG_ENTRY_9'));
      expect(activeLogs, isNot(contains('LOG_ENTRY_0')));

      // Export to custom path and verify scrubbed contents.
      final exportedPath = p.join(tempDir.path, 'exported', 'diag_export.log');
      final exportedFile = await logger.exportLogFile(destinationPath: exportedPath);
      expect(await exportedFile.exists(), isTrue);
      final exportedContent = await exportedFile.readAsString();
      expect(exportedContent, contains('LOG_ENTRY_9'));
      expect(utf8.encode(exportedContent).length, lessThanOrEqualTo(AppLogger.maxLogSizeBytes));

      await logger.clearLogs();
      expect(await logger.readLogs(), isEmpty);
      expect(await logger.getLogSizeBytes(), equals(0));
      expect(await rotatedFile.exists(), isFalse);
    });

    test('caps single oversized entry > 256 KB and handles missing storage dir safely', () async {
      final huge = 'Z' * (AppLogger.maxLogSizeBytes + 4096);
      await logger.error('HUGE_START $huge HUGE_END', tag: 'Big');
      final size = await logger.getLogSizeBytes();
      expect(size, lessThanOrEqualTo(AppLogger.maxLogSizeBytes));
      final logs = await logger.readLogs();
      expect(logs, contains('HUGE_END'));

      final brokenLogger = AppLogger(
        storageDirProvider: () async => throw StateError('No storage'),
        consoleSink: (_) {},
      );
      await brokenLogger.warn('Should not throw', tag: 'Safe');
      expect(await brokenLogger.readLogs(), isEmpty);
      expect(await brokenLogger.getLogSizeBytes(), equals(0));
      await brokenLogger.clearLogs();
    });

    test('YouTubeStreamProxy redacts secrets and operates without path_provider', () async {
      final redacted = YouTubeStreamProxy.redactSensitiveParams(
        'https://example.com/videoplayback?sig=abc&ip=1.2.3.4&expire=999&token=secretTokVal&cpn=c1&itag=140',
      );
      expect(redacted, isNot(contains('abc')));
      expect(redacted, isNot(contains('1.2.3.4')));
      expect(redacted, isNot(contains('999')));
      expect(redacted, isNot(contains('secretTokVal')));
      expect(redacted, isNot(contains('c1')));
      expect(redacted, contains('itag=140'));

      final proxy = YouTubeStreamProxy();
      await proxy.ensureStarted();
      expect(proxy.isRunning, isTrue);
      await proxy.close();
      expect(proxy.isRunning, isFalse);
    });
  });

  group('Metadata Editing & SongDetails Skeleton', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late AlbumRepository albumRepo;
    late ArtistRepository artistRepo;
    late PlaylistRepository playlistRepo;
    late FavoritesRepository favoritesRepo;
    late HistoryRepository historyRepo;
    late PlaybackPositionRepository positionRepo;
    late SettingsRepository settingsRepo;
    final justAudioMock = JustAudioTestMock();

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      justAudioMock.install();
      AudioPlayerService.instance;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      albumRepo = AlbumRepository(db);
      artistRepo = ArtistRepository(db);
      playlistRepo = PlaylistRepository(db);
      favoritesRepo = FavoritesRepository(db);
      historyRepo = HistoryRepository(db);
      positionRepo = PlaybackPositionRepository(db);
      settingsRepo = SettingsRepository(
        database: db,
        songRepository: songRepo,
        albumRepository: albumRepo,
        artistRepository: artistRepo,
        playlistRepository: playlistRepo,
      );
    });

    tearDown(() async {
      await AudioPlayerService.instance.clearQueue();
      await db.close();
    });

    Widget wrapScope(Widget child, {SongRepository? overrideSongRepo}) {
      return ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          songRepositoryProvider.overrideWithValue(overrideSongRepo ?? songRepo),
          albumRepositoryProvider.overrideWithValue(albumRepo),
          artistRepositoryProvider.overrideWithValue(artistRepo),
          playlistRepositoryProvider.overrideWithValue(playlistRepo),
          favoritesRepositoryProvider.overrideWithValue(favoritesRepo),
          historyRepositoryProvider.overrideWithValue(historyRepo),
          playbackPositionRepositoryProvider.overrideWithValue(positionRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: child,
        ),
      );
    }

    test('SongRepository.updateSongMetadata persists discNumber and artworkPath cleanly', () async {
      await songRepo.upsertSongs([
        _makeSong(
          id: 'm1',
          discNumber: 1,
          artworkPath: '/initial/art.jpg',
        ),
      ]);

      // Backward-compatible call leaves discNumber and artworkPath untouched.
      await songRepo.updateSongMetadata(
        id: 'm1',
        title: 'Updated Title',
        artist: 'Updated Artist',
        album: 'Updated Album',
      );
      var song = await songRepo.getSongById('m1');
      expect(song!.title, 'Updated Title');
      expect(song.discNumber, 1);
      expect(song.artworkPath, '/initial/art.jpg');

      // Update discNumber and artworkPath explicitly.
      await songRepo.updateSongMetadata(
        id: 'm1',
        title: 'Updated Title',
        artist: 'Updated Artist',
        album: 'Updated Album',
        albumArtist: 'Various Artists',
        discNumber: 3,
        artworkPath: '/custom/cover.png',
      );
      song = await songRepo.getSongById('m1');
      expect(song!.albumArtist, 'Various Artists');
      expect(song.discNumber, 3);
      expect(song.artworkPath, '/custom/cover.png');

      // Clear artworkPath explicitly.
      await songRepo.updateSongMetadata(
        id: 'm1',
        title: 'Updated Title',
        artist: 'Updated Artist',
        album: 'Updated Album',
        clearArtwork: true,
      );
      song = await songRepo.getSongById('m1');
      expect(song!.artworkPath, isNull);
    });

    testWidgets(
      'EditSongTagsDialog edits Album Artist, Disc #, and picks/clears custom artwork',
      (tester) async {
        late Directory tempArtDir;
        late File customCover;
        await tester.runAsync(() async {
          tempArtDir = await Directory.systemTemp.createTemp('pawse_art_test_');
          customCover = File(p.join(tempArtDir.path, 'cover.png'));
          await customCover.writeAsBytes(<int>[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
            0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
            0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
            0x42, 0x60, 0x82,
          ]);
        });
        addTearDown(() async {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
          try {
            if (await tempArtDir.exists()) {
              await tempArtDir.delete(recursive: true);
            }
          } catch (_) {}
        });

        final initialSong = _makeSong(
          id: 'ed_full',
          albumArtist: 'Album Artist Initial',
          discNumber: 2,
        );
        await tester.runAsync(() => songRepo.upsertSongs([initialSong]));

        bool? dialogResult;
        await tester.pumpWidget(
          wrapScope(
            Consumer(
              builder: (context, ref, _) {
                return Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        dialogResult = await showEditSongTagsDialog(
                          context,
                          ref,
                          initialSong,
                          artworkPicker: () async => customCover.path,
                          artworkStorageDirProvider: () async => tempArtDir,
                        );
                      },
                      child: const Text('Open'),
                    ),
                  ),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('Album Artist Initial'), findsOneWidget);
        expect(find.text('2'), findsNWidgets(2)); // Track # and Disc #

        // Pick artwork first while visible at top of dialog, then edit fields.
        await tester.ensureVisible(find.text('Pick Artwork'));
        await tester.tap(find.text('Pick Artwork'));
        await tester.pumpAndSettle();
        expect(find.text('Clear'), findsOneWidget);

        await tester.enterText(
          find.widgetWithText(TextFormField, 'Album Artist'),
          'Edited Album Artist',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Disc #'),
          '4',
        );

        await tester.tap(find.text('Save'));
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.byType(AlertDialog).evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();

        expect(dialogResult, isTrue);
        final saved = await tester.runAsync(() => songRepo.getSongById('ed_full'));
        expect(saved, isNotNull);
        expect(saved!.albumArtist, 'Edited Album Artist');
        expect(saved.discNumber, 4);
        expect(saved.artworkPath, isNotNull);
        expect(saved.artworkPath, isNotEmpty);

        // Re-open with saved song and clear artwork.
        await tester.pumpWidget(
          wrapScope(
            Consumer(
              builder: (context, ref, _) {
                return Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async {
                        dialogResult = await showEditSongTagsDialog(
                          context,
                          ref,
                          saved,
                        );
                      },
                      child: const Text('Open2'),
                    ),
                  ),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Open2'));
        await tester.pumpAndSettle();
        expect(find.text('Clear'), findsOneWidget);
        await tester.tap(find.text('Clear'));
        await tester.pumpAndSettle();
        expect(find.text('Clear'), findsNothing);

        await tester.tap(find.text('Save'));
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump();
          if (find.byType(AlertDialog).evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();

        final cleared = await tester.runAsync(() => songRepo.getSongById('ed_full'));
        expect(cleared!.artworkPath, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'SongDetailsScreen renders ShimmerSkeleton while loading and details when resolved',
      (tester) async {
        final completer = Completer<Song?>();
        final delayedRepo = _DelayedSongRepository(db, completer);

        await tester.pumpWidget(
          wrapScope(
            const SongDetailsScreen(songId: 'sd1'),
            overrideSongRepo: delayedRepo,
          ),
        );
        await tester.pump();

        expect(find.byType(ShimmerSkeleton), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        completer.complete(
          _makeSong(
            id: 'sd1',
            title: 'Details Track',
            artist: 'Details Artist',
            albumArtist: 'Details Album Artist',
            discNumber: 3,
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ShimmerSkeleton), findsNothing);
        expect(find.text('Details Track'), findsNWidgets(2));
        expect(find.text('Details Album Artist'), findsOneWidget);
        expect(find.text('#3'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
