import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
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
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/widgets/edit_song_tags_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_file_picker.dart';

Song _makeSong({
  required String id,
  required String filePath,
  String title = 'Test Track',
}) {
  return Song(
    id: id,
    title: title,
    artist: 'Test Artist',
    album: 'Test Album',
    albumArtist: 'Test Artist',
    genre: 'Indie',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 180000,
    filePath: filePath,
    fileName: p.basename(filePath),
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 1024,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: null,
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('file_picker 13.x PlatformFile.length() nullable contract', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_fp13_contract_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('distinguishes genuinely empty 0-byte file from null unknown length', () async {
      final emptyFile = File(p.join(tempDir.path, 'empty.json'));
      await emptyFile.writeAsBytes(const <int>[]);

      final emptyPlatformFile = FakePlatformFile.fromFile(emptyFile);
      expect(emptyPlatformFile.lengthSync(), 0);
      expect(await emptyPlatformFile.length(), 0);

      final missingFile = File(p.join(tempDir.path, 'unreadable.json'));
      final missingPlatformFile = FakePlatformFile.fromFile(missingFile);
      expect(missingPlatformFile.lengthSync(), isNull);
      expect(await missingPlatformFile.length(), isNull);

      final forcedNullFile = FakePlatformFile.fromFile(
        emptyFile,
        forceNullLength: true,
      );
      expect(forcedNullFile.lengthSync(), isNull);
      expect(await forcedNullFile.length(), isNull);

      final contentUriFile = FakePlatformFile(
        name: 'saf_doc.json',
        uri: Uri.parse('content://com.android.externalstorage.documents/doc/42'),
      );
      expect(contentUriFile.path, isNull);
      expect(contentUriFile.lengthSync(), isNull);
      expect(await contentUriFile.length(), isNull);
    });

    test('FakeFilePickerPlatform captures calls, supports pickFile, and propagates errors', () async {
      final sampleFile = File(p.join(tempDir.path, 'sample.txt'));
      await sampleFile.writeAsString('hello');

      final fake = FakeFilePickerPlatform([
        FakePlatformFile.fromFile(sampleFile),
      ]);
      final restore = fake.install();
      addTearDown(restore);

      final pickedList = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['txt'],
      );
      expect(pickedList, hasLength(1));
      expect(pickedList.single.name, 'sample.txt');

      final pickedSingle = await FilePicker.pickFile(
        type: FileType.image,
      );
      expect(pickedSingle?.path, sampleFile.path);

      expect(fake.pickCalls, hasLength(2));
      expect(fake.pickCalls[0].method, 'pickFiles');
      expect(fake.pickCalls[0].type, FileType.custom);
      expect(fake.pickCalls[0].allowedExtensions, ['txt']);
      expect(fake.pickCalls[1].method, 'pickFile');
      expect(fake.pickCalls[1].type, FileType.image);

      fake.error = StateError('picker unavailable');
      await expectLater(
        FilePicker.pickFiles(type: FileType.any),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('file_picker 13.x null length() compatibility across lib/ call sites', () {
    late Directory tempDir;
    late AppDatabase db;
    late SongRepository songRepo;
    late FilePickerPlatform originalPicker;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('paws_fp13_sites_');
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      originalPicker = FilePickerPlatform.instance;
    });

    tearDown(() async {
      FilePickerPlatform.instance = originalPicker;
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('BackupService.importBackupFromPicker succeeds when PlatformFile.length() returns null and handles content:// URI', () async {
      const trackPath = '/storage/emulated/0/Music/v13_track.mp3';
      await songRepo.upsertSongs([
        _makeSong(id: 'song_1', filePath: trackPath, title: 'V13 Track'),
      ]);

      final backupFile = File(p.join(tempDir.path, 'backup.json'));
      await backupFile.writeAsString(
        jsonEncode({
          'version': BackupService.currentBackupVersion,
          'favorites': [trackPath],
          'playlists': <Object>[],
        }),
      );

      final pickedFile = FakePlatformFile.fromFile(
        backupFile,
        forceNullLength: true,
      );
      expect(await pickedFile.length(), isNull);
      expect(pickedFile.lengthSync(), isNull);

      final fake = FakeFilePickerPlatform([pickedFile]);
      FilePickerPlatform.instance = fake;

      final service = BackupService(
        db,
        documentsDirProvider: () async => tempDir,
      );
      final result = await service.importBackupFromPicker();

      expect(result, isNotNull);
      expect(result!.favoritesRestored, 1);
      expect(fake.pickCalls.single.type, FileType.custom);
      expect(fake.pickCalls.single.allowedExtensions, ['json']);

      // Non-local SAF content:// URI (path == null, length() == null) returns null cleanly.
      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(
          name: 'remote_backup.json',
          uri: Uri.parse('content://com.android.providers.downloads/doc/99'),
        ),
      ]);
      expect(await service.importBackupFromPicker(), isNull);
    });

    test('MusicLibraryService.importSelectedFiles succeeds when PlatformFile.length() returns null and skips content:// URI', () async {
      final audioFile = File(p.join(tempDir.path, 'v13_import.mp3'));
      await audioFile.writeAsBytes(List<int>.filled(4096, 5));

      final pickedFile = FakePlatformFile.fromFile(
        audioFile,
        forceNullLength: true,
      );
      expect(await pickedFile.length(), isNull);
      expect(pickedFile.lengthSync(), isNull);

      final contentOnlyFile = FakePlatformFile(
        name: 'saf_only.mp3',
        uri: Uri.parse('content://com.android.externalstorage.documents/doc/7'),
      );
      expect(contentOnlyFile.path, isNull);
      expect(await contentOnlyFile.length(), isNull);

      final fake = FakeFilePickerPlatform([pickedFile, contentOnlyFile]);
      FilePickerPlatform.instance = fake;

      final service = MusicLibraryService(
        songRepo,
        metadataExtractor: (_) async => <String, dynamic>{
          'title': 'Null Length Safe',
          'artist': 'Picker Artist',
          'duration': 200000,
          'bitrate': 320000,
        },
      );

      final imported = await service.importSelectedFiles();
      expect(imported, hasLength(1));
      expect(imported.single.title, 'Null Length Safe');
      expect(imported.single.fileSize, 4096);
      expect(fake.pickCalls.single.type, FileType.custom);
      expect(
        fake.pickCalls.single.allowedExtensions,
        containsAll(['mp3', 'flac', 'm4a']),
      );
    });

    test('LyricsRepository.importLyricsFile succeeds when PlatformFile.length() returns null and handles content:// URI', () async {
      final lyricsDir = Directory(p.join(tempDir.path, 'lyrics'));
      await lyricsDir.create(recursive: true);

      final lrcFile = File(p.join(tempDir.path, 'track.lrc'));
      await lrcFile.writeAsString('[00:01.00]First line\n[00:05.50]Second line');

      final pickedFile = FakePlatformFile.fromFile(
        lrcFile,
        forceNullLength: true,
      );
      expect(await pickedFile.length(), isNull);
      expect(pickedFile.lengthSync(), isNull);

      final fake = FakeFilePickerPlatform([pickedFile]);
      FilePickerPlatform.instance = fake;

      final repo = LyricsRepository(
        autoFetchByDefault: false,
        lyricsDirProvider: () async => lyricsDir,
      );
      addTearDown(repo.close);

      final parsed = await repo.importLyricsFile('song_v13');
      expect(parsed, isNotNull);
      expect(parsed!.lines, hasLength(2));
      expect(parsed.lines.first.text, 'First line');
      expect(fake.pickCalls.single.type, FileType.custom);
      expect(fake.pickCalls.single.allowedExtensions, ['lrc', 'txt']);

      // Non-local SAF content:// URI returns null safely.
      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(
          name: 'remote.lrc',
          uri: Uri.parse('content://com.android.providers.downloads/doc/12'),
        ),
      ]);
      expect(await repo.importLyricsFile('song_v13_saf'), isNull);
    });

    testWidgets(
      'EditSongTagsDialog default FilePicker.pickFiles path handles PlatformFile with null length()',
      (tester) async {
        late File coverFile;
        await tester.runAsync(() async {
          coverFile = File(p.join(tempDir.path, 'cover.png'));
          await coverFile.writeAsBytes(const <int>[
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
        addTearDown(() {
          PaintingBinding.instance.imageCache.clear();
          PaintingBinding.instance.imageCache.clearLiveImages();
        });

        final pickedCover = FakePlatformFile.fromFile(
          coverFile,
          forceNullLength: true,
        );
        expect(await tester.runAsync(() => pickedCover.length()), isNull);

        final fake = FakeFilePickerPlatform([pickedCover]);
        FilePickerPlatform.instance = fake;

        final albumRepo = AlbumRepository(db);
        final artistRepo = ArtistRepository(db);
        final playlistRepo = PlaylistRepository(db);
        final favoritesRepo = FavoritesRepository(db);
        final historyRepo = HistoryRepository(db);
        final positionRepo = PlaybackPositionRepository(db);
        final settingsRepo = SettingsRepository(
          database: db,
          songRepository: songRepo,
          albumRepository: albumRepo,
          artistRepository: artistRepo,
          playlistRepository: playlistRepo,
        );

        final song = _makeSong(
          id: 'tag_v13',
          filePath: '/storage/emulated/0/Music/tag_v13.mp3',
        );
        await tester.runAsync(() => songRepo.upsertSongs([song]));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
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
              home: Consumer(
                builder: (context, ref, _) {
                  return Scaffold(
                    body: ElevatedButton(
                      onPressed: () {
                        showEditSongTagsDialog(
                          context,
                          ref,
                          song,
                          artworkStorageDirProvider: () async => tempDir,
                        );
                      },
                      child: const Text('Open Dialog'),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Dialog'));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Pick Artwork'));
        await tester.tap(find.text('Pick Artwork'));
        await tester.pumpAndSettle();

        expect(fake.pickCalls, hasLength(1));
        expect(fake.pickCalls.single.type, FileType.image);
        expect(find.text('Clear'), findsOneWidget);
      },
    );
  });
}
