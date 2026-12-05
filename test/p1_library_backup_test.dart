import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/music_library_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/widgets/duplicate_songs_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  int duration = 180000,
  String? filePath,
  String? fileName,
  String? artworkPath,
  DateTime? dateAdded,
  DateTime? lastPlayed,
  int playCount = 0,
  bool isFavorite = false,
}) {
  final resolvedPath = filePath ?? '/storage/music/$id.mp3';
  final resolvedName = fileName ?? p.basename(resolvedPath);
  return Song(
    id: id,
    title: title ?? 'Title $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: artist ?? 'Artist $id',
    genre: 'Pop',
    year: 2024,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: resolvedPath,
    fileName: resolvedName,
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4000000,
    artworkPath: artworkPath,
    dateAdded: dateAdded ?? DateTime(2025, 1, 1),
    lastPlayed: lastPlayed,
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
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    playlistRepo = PlaylistRepository(db);
    settingsRepo = SettingsRepository(
      database: db,
      songRepository: songRepo,
      albumRepository: albumRepo,
      artistRepository: artistRepo,
      playlistRepository: playlistRepo,
    );
  });

  tearDown(() async {
    await db.close();
  });

  group('P1 #13 - Duplicate detection & transactional merge', () {
    test('findDuplicateGroups detects exactPath, contentUriAndPath, and metadataFingerprint', () async {
      await songRepo.upsertSongs([
        // (a) exactPath (case + whitespace)
        _makeSong(
          'exact_1',
          filePath: '/storage/Music/TrackA.mp3',
          playCount: 3,
          title: 'Track A',
          artist: 'Artist A',
        ),
        _makeSong(
          'exact_2',
          filePath: '  /storage/music/tracka.mp3  ',
          playCount: 10,
          isFavorite: true,
          title: 'Track A',
          artist: 'Artist A',
        ),
        // (b) content:// vs filesystem path with matching fileName and similar duration
        _makeSong(
          'content_1',
          filePath: 'content://media/external/audio/media/77',
          fileName: 'shared_name.mp3',
          duration: 210000,
          playCount: 50,
          title: 'MediaStore Title',
          artist: 'Unknown Artist',
        ),
        _makeSong(
          'local_1',
          filePath: '/storage/emulated/0/Music/SHARED_NAME.mp3',
          fileName: 'SHARED_NAME.mp3',
          duration: 211500,
          playCount: 1,
          title: 'Local Title',
          artist: 'Real Artist',
        ),
        // (c) metadata fingerprint (different path/fileName, same title+artist+duration~/2000)
        _makeSong(
          'meta_1',
          filePath: '/music/folder1/song_one.mp3',
          fileName: 'song_one.mp3',
          title: '  Midnight City ',
          artist: 'M83',
          duration: 244200,
          playCount: 2,
          isFavorite: true,
        ),
        _makeSong(
          'meta_2',
          filePath: '/downloads/m83_copy.flac',
          fileName: 'm83_copy.flac',
          title: 'midnight city',
          artist: ' m83 ',
          duration: 245800,
          playCount: 2,
          isFavorite: false,
        ),
        // Unknown tags should NOT match by metadata fingerprint
        _makeSong(
          'unk_1',
          filePath: '/music/unk1.mp3',
          title: 'Unknown Title',
          artist: 'Unknown Artist',
          duration: 180000,
        ),
        _makeSong(
          'unk_2',
          filePath: '/music/unk2.mp3',
          title: '<unknown>',
          artist: 'Unknown Artist',
          duration: 180000,
        ),
      ]);

      final groups = await songRepo.findDuplicateGroups();
      expect(groups, hasLength(3));

      final exactGroup = groups.firstWhere(
        (g) => g.reason == DuplicateMatchReason.exactPath,
      );
      expect(exactGroup.canonical.id, 'exact_2');
      expect(exactGroup.duplicates.map((s) => s.id), ['exact_1']);

      final contentGroup = groups.firstWhere(
        (g) => g.reason == DuplicateMatchReason.contentUriAndPath,
      );
      // Local filesystem path must beat content:// even with lower playCount
      expect(contentGroup.canonical.id, 'local_1');
      expect(contentGroup.duplicates.map((s) => s.id), ['content_1']);

      final metaGroup = groups.firstWhere(
        (g) => g.reason == DuplicateMatchReason.metadataFingerprint,
      );
      // Equal playCount -> favorite wins
      expect(metaGroup.canonical.id, 'meta_1');
      expect(metaGroup.duplicates.map((s) => s.id), ['meta_2']);
    });

    test('deduplicateSongs sums playCount, merges metadata, and migrates playlists/history/positions', () async {
      final earlierDate = DateTime(2024, 1, 1);
      final laterDate = DateTime(2025, 6, 1);
      final oldPlayed = DateTime(2025, 2, 1);
      final newestPlayed = DateTime(2025, 7, 15);

      await songRepo.upsertSongs([
        _makeSong(
          'keep_local',
          filePath: '/storage/music/hit.mp3',
          fileName: 'hit.mp3',
          duration: 200000,
          playCount: 4,
          isFavorite: false,
          dateAdded: laterDate,
          lastPlayed: oldPlayed,
          artworkPath: null,
        ),
        _makeSong(
          'dup_content',
          filePath: 'content://media/external/audio/media/999',
          fileName: 'hit.mp3',
          duration: 200500,
          playCount: 15,
          isFavorite: true,
          dateAdded: earlierDate,
          lastPlayed: newestPlayed,
          artworkPath: '/cache/hit_cover.jpg',
        ),
      ]);

      final plOnlyDup = await playlistRepo.createPlaylist(name: 'Only Dup');
      await playlistRepo.addSongToPlaylist(plOnlyDup, 'dup_content');

      final plBoth = await playlistRepo.createPlaylist(name: 'Both');
      await playlistRepo.addSongToPlaylist(plBoth, 'keep_local');
      await playlistRepo.addSongToPlaylist(plBoth, 'dup_content');

      await db.into(db.recentlyPlayedHistory).insert(
            RecentlyPlayedHistoryCompanion(
              songId: const Value('dup_content'),
              playedAt: Value(newestPlayed),
            ),
          );

      await db.into(db.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('keep_local'),
              positionMs: const Value(12000),
              lastUpdated: Value(oldPlayed),
            ),
          );
      await db.into(db.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('dup_content'),
              positionMs: const Value(95000),
              lastUpdated: Value(newestPlayed),
            ),
          );

      final removed = await songRepo.deduplicateSongs();
      expect(removed, 1);

      final remaining = await songRepo.getAllSongs();
      expect(remaining, hasLength(1));
      final merged = remaining.first;
      expect(merged.id, 'keep_local');
      expect(merged.playCount, 19);
      expect(merged.isFavorite, isTrue);
      expect(merged.dateAdded, earlierDate);
      expect(merged.lastPlayed, newestPlayed);
      expect(merged.artworkPath, '/cache/hit_cover.jpg');

      final onlyDupPl = await playlistRepo.getPlaylistWithSongs(plOnlyDup);
      expect(onlyDupPl?.songs.map((s) => s.id).toList(), ['keep_local']);

      final bothPl = await playlistRepo.getPlaylistWithSongs(plBoth);
      expect(bothPl?.songs.map((s) => s.id).toList(), ['keep_local']);

      final historyRows = await db.select(db.recentlyPlayedHistory).get();
      expect(historyRows, hasLength(1));
      expect(historyRows.first.songId, 'keep_local');

      final posRows = await db.select(db.playbackPositions).get();
      expect(posRows, hasLength(1));
      expect(posRows.first.songId, 'keep_local');
      expect(posRows.first.positionMs, 95000);
    });

    testWidgets('showDuplicateSongsSheet previews groups and merges on confirmation', (tester) async {
      await songRepo.upsertSongs([
        _makeSong(
          's_keep',
          title: 'Preview Song',
          artist: 'Preview Artist',
          filePath: '/music/preview.mp3',
          playCount: 5,
        ),
        _makeSong(
          's_dup',
          title: 'Preview Song',
          artist: 'Preview Artist',
          filePath: '/MUSIC/preview.mp3',
          playCount: 3,
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            songRepositoryProvider.overrideWithValue(songRepo),
            albumRepositoryProvider.overrideWithValue(albumRepo),
            artistRepositoryProvider.overrideWithValue(artistRepo),
            playlistRepositoryProvider.overrideWithValue(playlistRepo),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => Center(
                  child: ElevatedButton(
                    onPressed: () => showDuplicateSongsSheet(context, ref),
                    child: const Text('Open Duplicates'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Duplicates'));
      await tester.pumpAndSettle();

      expect(find.text('Preview Song'), findsOneWidget);
      expect(find.text('Exact Path'), findsOneWidget);
      expect(find.text('Merge & Remove (1)'), findsOneWidget);

      await tester.tap(find.text('Merge & Remove (1)'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();

      final remaining = await songRepo.getAllSongs();
      expect(remaining, hasLength(1));
      expect(remaining.first.playCount, 8);
    });
  });

  group('P1 #20 - SQL pagination & PaginatedLibrarySongsNotifier', () {
    test('getSongsPage, getSongCount, and paginatedLibrarySongsProvider paginate 250 songs', () async {
      final songs = List<Song>.generate(
        250,
        (i) => _makeSong(
          'p_${i.toString().padLeft(3, '0')}',
          title: 'Track ${i.toString().padLeft(3, '0')}',
          dateAdded: DateTime(2025, 1, 1).add(Duration(minutes: i)),
          playCount: i,
        ),
      );
      await songRepo.upsertSongs(songs);

      expect(await songRepo.getSongCount(), 250);

      final sqlPage1 = await songRepo.getSongsPage(
        limit: 200,
        offset: 0,
        sortBy: 'title',
        ascending: true,
      );
      final sqlPage2 = await songRepo.getSongsPage(
        limit: 200,
        offset: 200,
        sortBy: 'title',
        ascending: true,
      );
      expect(sqlPage1, hasLength(200));
      expect(sqlPage2, hasLength(50));
      expect(sqlPage1.first.title, 'Track 000');
      expect(sqlPage2.last.title, 'Track 249');

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          songRepositoryProvider.overrideWithValue(songRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(paginatedLibrarySongsProvider.notifier);
      await notifier.refresh();

      var state = container.read(paginatedLibrarySongsProvider);
      expect(state.totalCount, 250);
      expect(state.songs, hasLength(200));
      expect(state.hasMore, isTrue);

      await notifier.loadMore();
      state = container.read(paginatedLibrarySongsProvider);
      expect(state.songs, hasLength(250));
      expect(state.hasMore, isFalse);
    });

    testWidgets('LibraryScreen loads additional pages on scroll near bottom', (tester) async {
      final songs = List<Song>.generate(
        220,
        (i) => _makeSong(
          'lib_${i.toString().padLeft(3, '0')}',
          title: 'Paginated Song ${i.toString().padLeft(3, '0')}',
          dateAdded: DateTime(2025, 1, 1).add(Duration(minutes: 220 - i)),
        ),
      );
      await songRepo.upsertSongs(songs);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          songRepositoryProvider.overrideWithValue(songRepo),
          albumRepositoryProvider.overrideWithValue(albumRepo),
          artistRepositoryProvider.overrideWithValue(artistRepo),
          playlistRepositoryProvider.overrideWithValue(playlistRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: LibraryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Songs'));
      await tester.pumpAndSettle();

      expect(container.read(paginatedLibrarySongsProvider).songs, hasLength(200));
      expect(container.read(paginatedLibrarySongsProvider).hasMore, isTrue);

      final scrollable = find.byType(Scrollable).first;
      await tester.fling(scrollable, const Offset(0, -16000), 5000);
      await tester.pumpAndSettle();

      expect(container.read(paginatedLibrarySongsProvider).songs, hasLength(220));
      expect(container.read(paginatedLibrarySongsProvider).hasMore, isFalse);
    });
  });

  group('P1 #28 - BackupService v2 .lrc lyrics export & restore', () {
    test('exports and restores .lrc files while enforcing 100 KB and 500-entry caps', () async {
      final tempDir = await Directory.systemTemp.createTemp('paws_backup_lrc_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final lyricsDir = Directory(p.join(tempDir.path, 'lyrics'));
      await lyricsDir.create(recursive: true);

      await songRepo.upsertSongs([
        _makeSong('s1', filePath: '/music/s1.mp3'),
        _makeSong('s_big', filePath: '/music/s_big.mp3'),
        _makeSong('s_missing_lrc', filePath: '/music/s_missing.mp3'),
      ]);

      const expectedLrc = '[00:01.00]Line one\n[00:05.50]Line two';
      final s1File = File(p.join(lyricsDir.path, 's1.lrc'));
      await s1File.writeAsString(expectedLrc, encoding: utf8, flush: true);

      // Exceeds 100 KB cap
      final bigContent = 'A' * (BackupService.maxBackupLyricsBytes + 10);
      await File(p.join(lyricsDir.path, 's_big.lrc'))
          .writeAsString(bigContent, encoding: utf8, flush: true);

      final backupService = BackupService(
        db,
        documentsDirProvider: () async => tempDir,
      );

      final payload = await backupService.buildBackupPayload();
      final exportedLyrics = payload['lyrics'] as Map<String, dynamic>?;
      expect(exportedLyrics, isNotNull);
      expect(exportedLyrics!.keys, ['/music/s1.mp3']);
      expect(exportedLyrics['/music/s1.mp3'], expectedLrc);

      // Remove original .lrc file and restore from JSON
      await s1File.delete();
      expect(await s1File.exists(), isFalse);

      final restoreResult =
          await backupService.restoreFromJsonString(jsonEncode(payload));
      expect(restoreResult.lyricsRestored, 1);
      expect(await s1File.exists(), isTrue);
      expect(await s1File.readAsString(encoding: utf8), expectedLrc);

      // Backwards compatibility with v1/v2 backup missing 'lyrics'
      final legacyPayload = Map<String, dynamic>.from(payload)..remove('lyrics');
      final legacyResult =
          await backupService.restoreFromJsonString(jsonEncode(legacyPayload));
      expect(legacyResult.lyricsRestored, 0);
    });

    test('caps exported lyrics at 500 entries', () async {
      final tempDir = await Directory.systemTemp.createTemp('paws_backup_cap_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final lyricsDir = Directory(p.join(tempDir.path, 'lyrics'));
      await lyricsDir.create(recursive: true);

      final songs = List<Song>.generate(
        510,
        (i) => _makeSong('cap_$i', filePath: '/music/cap_$i.mp3'),
      );
      await songRepo.upsertSongs(songs);

      for (final song in songs) {
        await File(p.join(lyricsDir.path, '${song.id}.lrc'))
            .writeAsString('[00:00.00]Lyrics ${song.id}', flush: true);
      }

      final backupService = BackupService(
        db,
        documentsDirProvider: () async => tempDir,
      );
      final payload = await backupService.buildBackupPayload();
      final exportedLyrics = payload['lyrics'] as Map<String, dynamic>;
      expect(exportedLyrics.length, BackupService.maxBackupLyricsEntries);
    });
  });
}
