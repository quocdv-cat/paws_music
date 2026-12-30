import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/favorites_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';

Song _makeSong(String id) {
  return Song(
    id: id,
    title: 'Title $id',
    artist: 'Artist $id',
    album: 'Album $id',
    albumArtist: 'Artist $id',
    genre: 'Indie',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 180000,
    filePath: 'content://media/external/audio/media/$id',
    fileName: '$id.flac',
    format: 'FLAC',
    bitrate: 960,
    sampleRate: 44100,
    fileSize: 1024,
    artworkPath: null,
    dateAdded: DateTime.utc(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  group('LyricsRepository hardening', () {
    late Directory tempRoot;
    late Directory lyricsDir;
    late LyricsRepository repo;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('paws_lyrics_hardening_');
      lyricsDir = Directory(p.join(tempRoot.path, 'lyrics'));
      await lyricsDir.create(recursive: true);
      repo = LyricsRepository(
        autoFetchByDefault: false,
        lyricsDirProvider: () async => lyricsDir,
      );
    });

    tearDown(() async {
      repo.close();
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('isSafeLyricsSongId accepts safe IDs and rejects traversal/NUL IDs', () {
      expect(LyricsRepository.isSafeLyricsSongId('song_123'), isTrue);
      expect(LyricsRepository.isSafeLyricsSongId('local_ytm_dQw4w9WgXcQ'), isTrue);
      expect(LyricsRepository.isSafeLyricsSongId('track-01.v2'), isTrue);

      const unsafeIds = <String>[
        '../escape',
        r'..\escape',
        'sub/file',
        r'sub\file',
        '..',
        '',
        'id\u0000bad',
      ];
      for (final id in unsafeIds) {
        expect(
          LyricsRepository.isSafeLyricsSongId(id),
          isFalse,
          reason: 'Expected unsafe songId to be rejected: $id',
        );
      }
    });

    test(
      'saveLyricsForSong writes UTF-8 .lrc cleanly, overwrites atomically, and leaves no .tmp.* orphans',
      () async {
        const firstLrc = '[00:01.00]Xin chào thế giới 🎵\n[00:05.00]Line 2\n';
        const secondLrc = '[00:02.00]Updated lời bài hát\n';

        await repo.saveLyricsForSong('track_utf8', firstLrc);

        final target = File(p.join(lyricsDir.path, 'track_utf8.lrc'));
        expect(await target.exists(), isTrue);
        expect(await target.readAsString(encoding: utf8), firstLrc);

        await repo.saveLyricsForSong('track_utf8', secondLrc);
        expect(await target.readAsString(encoding: utf8), secondLrc);

        final entries = await lyricsDir.list().toList();
        final tmpFiles = entries
            .where((entity) => p.basename(entity.path).contains('.tmp.'))
            .toList();
        expect(tmpFiles, isEmpty);
        expect(entries.length, 1);

        final parsed = await repo.getLyricsForSong(
          _makeSong('track_utf8'),
          autoFetchOnline: false,
        );
        expect(parsed, isNotNull);
        expect(parsed!.lines.single.text, 'Updated lời bài hát');
      },
    );

    test(
      'saveLyricsForSong rejects path traversal and NUL songIds without writing outside lyricsDir',
      () async {
        const unsafeIds = <String>[
          '../escape',
          r'..\escape',
          'sub/file',
          r'sub\file',
          '..',
          '',
          'id\u0000bad',
        ];

        for (final id in unsafeIds) {
          await expectLater(
            () => repo.saveLyricsForSong(id, '[00:01.00]evil'),
            throwsA(isA<ArgumentError>()),
            reason: 'Expected ArgumentError for songId: $id',
          );
        }

        final rootEntries = await tempRoot.list(recursive: true).toList();
        expect(
          rootEntries.whereType<File>().toList(),
          isEmpty,
          reason: 'No files should be created inside or outside lyricsDir',
        );
      },
    );

    test(
      'atomic write cleans up .tmp.* file when rename fails because target is a directory',
      () async {
        final collidingDir = Directory(p.join(lyricsDir.path, 'colliding.lrc'));
        await collidingDir.create(recursive: true);

        await expectLater(
          () => repo.saveLyricsForSong('colliding', '[00:01.00]should fail'),
          throwsA(isA<FileSystemException>()),
        );

        final entries = await lyricsDir.list().toList();
        final tmpFiles = entries
            .where((entity) => p.basename(entity.path).contains('.tmp.'))
            .toList();
        expect(tmpFiles, isEmpty);
        expect(await collidingDir.exists(), isTrue);
      },
    );

    test('deleteLyricsForSong does not delete a decoy file outside lyricsDir', () async {
      final decoy = File(p.join(tempRoot.path, 'escape.lrc'));
      await decoy.writeAsString('[00:01.00]decoy', encoding: utf8, flush: true);

      await repo.deleteLyricsForSong('../escape');
      await repo.deleteLyricsForSong(r'..\escape');

      expect(await decoy.exists(), isTrue);
      expect(await decoy.readAsString(encoding: utf8), '[00:01.00]decoy');
    });

    test('getLyricsForSong does not read a decoy file outside lyricsDir', () async {
      final decoy = File(p.join(tempRoot.path, 'escape.lrc'));
      await decoy.writeAsString('[00:01.00]secret decoy', encoding: utf8, flush: true);

      final parsedPosix = await repo.getLyricsForSong(
        _makeSong('../escape'),
        autoFetchOnline: false,
      );
      final parsedWindows = await repo.getLyricsForSong(
        _makeSong(r'..\escape'),
        autoFetchOnline: false,
      );
      final parsedNul = await repo.getLyricsForSong(
        _makeSong('escape\u0000bad'),
        autoFetchOnline: false,
      );

      expect(parsedPosix, isNull);
      expect(parsedWindows, isNull);
      expect(parsedNul, isNull);
    });
  });

  group('FavoritesRepository hardening', () {
    late Directory tempDir;
    late AppDatabase db;
    late FavoritesRepository repo;

    Future<void> insertSong(
      String id, {
      bool isFavorite = false,
      DateTime? dateAdded,
    }) async {
      await db.into(db.musicSongs).insert(
            MusicSongsCompanion.insert(
              id: id,
              title: 'Song $id',
              filePath: '/music/$id.flac',
              fileName: '$id.flac',
              isFavorite: Value(isFavorite),
              dateAdded: Value(dateAdded ?? DateTime.utc(2026, 1, 1)),
            ),
          );
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_fav_hardening_');
      final dbFile = File(p.join(tempDir.path, 'test_favorites.sqlite'));
      db = AppDatabase.forTesting(NativeDatabase(dbFile));
      repo = FavoritesRepository(db);
      final journalRow = await db.customSelect('PRAGMA journal_mode;').getSingle();
      expect(journalRow.read<String>('journal_mode').toLowerCase(), 'wal');
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'basic toggleFavorite, setFavorite, isFavorite, getFavoriteSongs, getFavoritesCount, clearAllFavorites, and unknown songId no-op',
      () async {
        await insertSong('s1', dateAdded: DateTime.utc(2026, 1, 1));
        await insertSong('s2', dateAdded: DateTime.utc(2026, 1, 2));

        expect(await repo.isFavorite('s1'), isFalse);
        expect(await repo.isFavorite('missing'), isFalse);
        expect(await repo.getFavoritesCount(), 0);
        expect(await repo.getFavoriteSongs(), isEmpty);

        // No-op on unknown songId
        await repo.toggleFavorite('missing');
        await repo.setFavorite('missing', true);
        expect(await repo.getFavoritesCount(), 0);

        await repo.toggleFavorite('s1');
        expect(await repo.isFavorite('s1'), isTrue);
        expect(await repo.getFavoritesCount(), 1);

        await repo.setFavorite('s2', true);
        expect(await repo.isFavorite('s2'), isTrue);
        expect(await repo.getFavoritesCount(), 2);

        final favSongs = await repo.getFavoriteSongs();
        expect(favSongs.map((s) => s.id).toList(), ['s2', 's1']);

        await repo.toggleFavorite('s1');
        expect(await repo.isFavorite('s1'), isFalse);
        expect(await repo.getFavoritesCount(), 1);

        await repo.clearAllFavorites();
        expect(await repo.getFavoritesCount(), 0);
        expect(await repo.isFavorite('s2'), isFalse);
        expect(await repo.getFavoriteSongs(), isEmpty);
      },
    );

    test(
      'concurrent toggleFavorite serializes inside transaction (even returns false, odd flips true)',
      () async {
        await insertSong('s_even', isFavorite: false);
        await insertSong('s_odd', isFavorite: false);

        await Future.wait(
          List.generate(6, (_) => repo.toggleFavorite('s_even')),
        );
        expect(await repo.isFavorite('s_even'), isFalse);

        await Future.wait(
          List.generate(5, (_) => repo.toggleFavorite('s_odd')),
        );
        expect(await repo.isFavorite('s_odd'), isTrue);
      },
    );
  });
}
