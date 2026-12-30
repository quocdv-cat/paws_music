import 'dart:io';

import 'package:drift/drift.dart' show OrderingTerm, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

const Set<String> _expectedIndexes = {
  'idx_songs_title',
  'idx_songs_artist',
  'idx_songs_album',
  'idx_songs_genre',
  'idx_songs_is_favorite',
  'idx_songs_play_count',
  'idx_songs_date_added',
  'idx_songs_file_path',
  'idx_history_played_at',
  'idx_history_song_id',
  'idx_positions_last_updated',
  'idx_playlist_entries_song_id',
};

DateTime _utcSec(
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
  int second = 0,
]) =>
    DateTime.utc(year, month, day, hour, minute, second);

int _toUnixSec(DateTime dt) => dt.toUtc().millisecondsSinceEpoch ~/ 1000;

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  String? albumArtist,
  String genre = 'Synthwave',
  int year = 2024,
  int trackNumber = 1,
  int discNumber = 1,
  int duration = 200000,
  String? filePath,
  String? fileName,
  String format = 'FLAC',
  int bitrate = 960,
  int sampleRate = 48000,
  int fileSize = 20000000,
  String? artworkPath,
  DateTime? dateAdded,
  DateTime? lastPlayed,
  int playCount = 0,
  bool isFavorite = false,
}) {
  return Song(
    id: id,
    title: title ?? 'Track $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: albumArtist ?? artist ?? 'Artist $id',
    genre: genre,
    year: year,
    trackNumber: trackNumber,
    discNumber: discNumber,
    duration: duration,
    filePath: filePath ?? '/storage/emulated/0/Music/$id.flac',
    fileName: fileName ?? '$id.flac',
    format: format,
    bitrate: bitrate,
    sampleRate: sampleRate,
    fileSize: fileSize,
    artworkPath: artworkPath,
    dateAdded: dateAdded ?? _utcSec(2025, 4, 1, 10, 0, 0),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

raw_sqlite.Database _createLegacySqliteFile(
  File dbFile, {
  required int schemaVersion,
}) {
  assert(schemaVersion >= 1 && schemaVersion <= 3);
  final raw = raw_sqlite.sqlite3.open(dbFile.path);

  raw.execute('''
    CREATE TABLE music_songs (
      id TEXT NOT NULL PRIMARY KEY,
      title TEXT NOT NULL,
      artist TEXT NOT NULL DEFAULT 'Unknown Artist',
      album TEXT NOT NULL DEFAULT 'Unknown Album',
      album_artist TEXT NOT NULL DEFAULT 'Unknown Artist',
      genre TEXT NOT NULL DEFAULT 'Unknown Genre',
      year INTEGER NOT NULL DEFAULT 0,
      track_number INTEGER NOT NULL DEFAULT 0,
      disc_number INTEGER NOT NULL DEFAULT 0,
      duration INTEGER NOT NULL DEFAULT 0,
      file_path TEXT NOT NULL,
      file_name TEXT NOT NULL,
      format TEXT NOT NULL DEFAULT 'UNKNOWN',
      bitrate INTEGER NOT NULL DEFAULT 0,
      sample_rate INTEGER NOT NULL DEFAULT 0,
      file_size INTEGER NOT NULL DEFAULT 0,
      artwork_path TEXT NULL,
      date_added INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER)),
      last_played INTEGER NULL,
      play_count INTEGER NOT NULL DEFAULT 0,
      is_favorite INTEGER NOT NULL DEFAULT 0 CHECK (is_favorite IN (0, 1))
    );
  ''');
  raw.execute('''
    CREATE TABLE playlists (
      id TEXT NOT NULL PRIMARY KEY,
      name TEXT NOT NULL,
      description TEXT NOT NULL DEFAULT '',
      cover TEXT NULL,
      created_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
    );
  ''');

  if (schemaVersion < 3) {
    raw.execute('''
      CREATE TABLE playlist_entries (
        playlist_id TEXT NOT NULL,
        song_id TEXT NOT NULL,
        position INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (playlist_id, song_id)
      );
    ''');
    raw.execute('''
      CREATE TABLE recently_played_history (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        song_id TEXT NOT NULL,
        played_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
      );
    ''');
    raw.execute('''
      CREATE TABLE playback_positions (
        song_id TEXT NOT NULL PRIMARY KEY,
        position_ms INTEGER NOT NULL DEFAULT 0,
        last_updated INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
      );
    ''');
  } else {
    raw.execute('''
      CREATE TABLE playlist_entries (
        playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
        song_id TEXT NOT NULL REFERENCES music_songs(id) ON DELETE CASCADE,
        position INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (playlist_id, song_id)
      );
    ''');
    raw.execute('''
      CREATE TABLE recently_played_history (
        id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
        song_id TEXT NOT NULL REFERENCES music_songs(id) ON DELETE CASCADE,
        played_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
      );
    ''');
    raw.execute('''
      CREATE TABLE playback_positions (
        song_id TEXT NOT NULL PRIMARY KEY REFERENCES music_songs(id) ON DELETE CASCADE,
        position_ms INTEGER NOT NULL DEFAULT 0,
        last_updated INTEGER NOT NULL DEFAULT (CAST(strftime('%s', CURRENT_TIMESTAMP) AS INTEGER))
      );
    ''');
  }

  if (schemaVersion >= 2) {
    for (final idxSql in const [
      'CREATE INDEX IF NOT EXISTS idx_songs_title ON music_songs(title);',
      'CREATE INDEX IF NOT EXISTS idx_songs_artist ON music_songs(artist);',
      'CREATE INDEX IF NOT EXISTS idx_songs_album ON music_songs(album);',
      'CREATE INDEX IF NOT EXISTS idx_songs_genre ON music_songs(genre);',
      'CREATE INDEX IF NOT EXISTS idx_songs_is_favorite ON music_songs(is_favorite);',
      'CREATE INDEX IF NOT EXISTS idx_songs_play_count ON music_songs(play_count);',
      'CREATE INDEX IF NOT EXISTS idx_songs_date_added ON music_songs(date_added);',
      'CREATE INDEX IF NOT EXISTS idx_songs_file_path ON music_songs(file_path);',
    ]) {
      raw.execute(idxSql);
    }
  }

  if (schemaVersion >= 3) {
    for (final idxSql in const [
      'CREATE INDEX IF NOT EXISTS idx_history_played_at ON recently_played_history(played_at DESC);',
      'CREATE INDEX IF NOT EXISTS idx_history_song_id ON recently_played_history(song_id);',
      'CREATE INDEX IF NOT EXISTS idx_positions_last_updated ON playback_positions(last_updated DESC);',
      'CREATE INDEX IF NOT EXISTS idx_playlist_entries_song_id ON playlist_entries(song_id);',
    ]) {
      raw.execute(idxSql);
    }
  }

  raw.execute('PRAGMA user_version = $schemaVersion;');
  return raw;
}

void _insertLegacySong(raw_sqlite.Database raw, Song s) {
  raw.execute(
    '''
    INSERT INTO music_songs (
      id, title, artist, album, album_artist, genre, year, track_number,
      disc_number, duration, file_path, file_name, format, bitrate,
      sample_rate, file_size, artwork_path, date_added, last_played,
      play_count, is_favorite
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
    ''',
    [
      s.id,
      s.title,
      s.artist,
      s.album,
      s.albumArtist,
      s.genre,
      s.year,
      s.trackNumber,
      s.discNumber,
      s.duration,
      s.filePath,
      s.fileName,
      s.format,
      s.bitrate,
      s.sampleRate,
      s.fileSize,
      s.artworkPath,
      _toUnixSec(s.dateAdded),
      s.lastPlayed == null ? null : _toUnixSec(s.lastPlayed!),
      s.playCount,
      s.isFavorite ? 1 : 0,
    ],
  );
}

void _expectSongFieldsEqual(Song actual, Song expected, {String? reason}) {
  final ctx = reason ?? 'song=${expected.id}';
  expect(actual.id, expected.id, reason: '$ctx id');
  expect(actual.title, expected.title, reason: '$ctx title');
  expect(actual.artist, expected.artist, reason: '$ctx artist');
  expect(actual.album, expected.album, reason: '$ctx album');
  expect(actual.albumArtist, expected.albumArtist, reason: '$ctx albumArtist');
  expect(actual.genre, expected.genre, reason: '$ctx genre');
  expect(actual.year, expected.year, reason: '$ctx year');
  expect(actual.trackNumber, expected.trackNumber, reason: '$ctx trackNumber');
  expect(actual.discNumber, expected.discNumber, reason: '$ctx discNumber');
  expect(actual.duration, expected.duration, reason: '$ctx duration');
  expect(actual.filePath, expected.filePath, reason: '$ctx filePath');
  expect(actual.fileName, expected.fileName, reason: '$ctx fileName');
  expect(actual.format, expected.format, reason: '$ctx format');
  expect(actual.bitrate, expected.bitrate, reason: '$ctx bitrate');
  expect(actual.sampleRate, expected.sampleRate, reason: '$ctx sampleRate');
  expect(actual.fileSize, expected.fileSize, reason: '$ctx fileSize');
  expect(actual.artworkPath, expected.artworkPath, reason: '$ctx artworkPath');
  expect(
    _toUnixSec(actual.dateAdded),
    _toUnixSec(expected.dateAdded),
    reason: '$ctx dateAdded',
  );
  expect(
    actual.lastPlayed == null ? null : _toUnixSec(actual.lastPlayed!),
    expected.lastPlayed == null ? null : _toUnixSec(expected.lastPlayed!),
    reason: '$ctx lastPlayed',
  );
  expect(actual.playCount, expected.playCount, reason: '$ctx playCount');
  expect(actual.isFavorite, expected.isFavorite, reason: '$ctx isFavorite');
}

Future<void> _assertV4Invariants(AppDatabase db) async {
  final versionRow = await db.customSelect('PRAGMA user_version;').getSingle();
  expect(versionRow.read<int>('user_version'), 4);

  final fkRow = await db.customSelect('PRAGMA foreign_keys;').getSingle();
  expect(fkRow.read<int>('foreign_keys'), 1);

  final journalRow = await db.customSelect('PRAGMA journal_mode;').getSingle();
  expect(journalRow.read<String>('journal_mode').toLowerCase(), 'wal');

  final indexRows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name NOT LIKE 'sqlite_autoindex_%';",
      )
      .get();
  final indexNames = indexRows.map((r) => r.read<String>('name')).toSet();
  expect(indexNames, equals(_expectedIndexes));

  final fkCheck = await db.customSelect('PRAGMA foreign_key_check;').get();
  expect(fkCheck, isEmpty);

  final integrity = await db.customSelect('PRAGMA integrity_check;').getSingle();
  expect(integrity.read<String>('integrity_check').toLowerCase(), 'ok');

  for (final table in ['playlist_entries', 'recently_played_history', 'playback_positions']) {
    final fks = await db.customSelect("PRAGMA foreign_key_list('$table');").get();
    expect(fks, isNotEmpty, reason: '$table must have FK constraints');
    for (final fk in fks) {
      expect(fk.read<String>('on_delete').toUpperCase(), 'CASCADE');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  Directory createTempDbDir() {
    final dir = Directory.systemTemp.createTempSync('paws_phase21_db_v4_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    return dir;
  }

  group('1. Atomic upgrade paths v1->v4, v2->v4, v3->v4 (file-backed WAL)', () {
    for (final sourceVersion in [1, 2, 3]) {
      test(
        'migrates v$sourceVersion -> v4 normalizing whitespace/blanks/Unicode tags while preserving all relational data field-by-field',
        () async {
          final tempDir = createTempDbDir();
          final dbFile =
              File(p.join(tempDir.path, 'legacy_v$sourceVersion.sqlite'));

          final preSongs = [
            _makeSong(
              'song_ws',
              title: '  \tMidnight Echo\r\n  ',
              artist: '\n  Kavinsky \t',
              album: ' \rOutRun  \n',
              albumArtist: '\t  Kavinsky VA  \r\n',
              genre: '  Synthwave\t\r\n',
              year: 2013,
              trackNumber: 2,
              discNumber: 1,
              duration: 215000,
              fileSize: 18000000,
              artworkPath: '/covers/outrun.jpg',
              dateAdded: _utcSec(2025, 1, 10, 8, 30, 0),
              lastPlayed: _utcSec(2025, 2, 20, 22, 15, 0),
              playCount: 15,
              isFavorite: true,
            ),
            _makeSong(
              'song_blank',
              title: '   \t\r\n  ',
              artist: '\t\n',
              album: '   ',
              albumArtist: '\r\n\t ',
              genre: '  \r\n',
              year: 2020,
              trackNumber: 1,
              discNumber: 1,
              duration: 180000,
              fileSize: 12000000,
              artworkPath: null,
              dateAdded: _utcSec(2025, 2, 1, 9, 0, 0),
              lastPlayed: null,
              playCount: 3,
              isFavorite: false,
            ),
            _makeSong(
              'song_vi',
              title: '  Nắng Sớm & Café 100%\t\n',
              artist: '\r\n  Trịnh Công Sơn  \t',
              album: '  Biển Nhớ (Remastered)\r\n',
              albumArtist: '\t Various Artists \n',
              genre: '  Nhạc Trịnh\t ',
              year: 1998,
              trackNumber: 4,
              discNumber: 2,
              duration: 243500,
              filePath: '/storage/emulated/0/Music/Viet/nang_som.flac',
              fileName: 'nang_som.flac',
              bitrate: 1024,
              sampleRate: 96000,
              fileSize: 38291004,
              artworkPath: '/covers/bien_nho.jpg',
              dateAdded: _utcSec(2024, 11, 20, 8, 15, 30),
              lastPlayed: _utcSec(2025, 12, 1, 21, 45, 12),
              playCount: 42,
              isFavorite: true,
            ),
            _makeSong(
              'song_clean',
              title: 'Clean Song',
              artist: 'Clean Artist',
              album: 'Clean Album',
              albumArtist: 'Clean Artist',
              genre: 'Electronic',
              year: 2025,
              trackNumber: 7,
              discNumber: 1,
              duration: 195000,
              fileSize: 15000000,
              dateAdded: _utcSec(2025, 5, 5, 12, 0, 0),
              playCount: 8,
              isFavorite: false,
            ),
          ];

          final expectedSongs = [
            preSongs[0].copyWith(
              title: 'Midnight Echo',
              artist: 'Kavinsky',
              album: 'OutRun',
              albumArtist: 'Kavinsky VA',
              genre: 'Synthwave',
            ),
            preSongs[1].copyWith(
              title: 'Unknown Title',
              artist: 'Unknown Artist',
              album: 'Unknown Album',
              albumArtist: 'Unknown Artist',
              genre: 'Unknown Genre',
            ),
            preSongs[2].copyWith(
              title: 'Nắng Sớm & Café 100%',
              artist: 'Trịnh Công Sơn',
              album: 'Biển Nhớ (Remastered)',
              albumArtist: 'Various Artists',
              genre: 'Nhạc Trịnh',
            ),
            preSongs[3],
          ];

          final prePlaylists = [
            (
              id: 'pl_main',
              name: 'Favorites Mix',
              description: 'Mixed tracks',
              cover: '/covers/mix.png',
              createdAt: _utcSec(2025, 3, 1, 18, 0, 0),
            ),
          ];

          final preEntries = [
            (playlistId: 'pl_main', songId: 'song_vi', position: 0),
            (playlistId: 'pl_main', songId: 'song_ws', position: 1),
            (playlistId: 'pl_main', songId: 'song_blank', position: 2),
          ];

          final preHistory = [
            (id: 12, songId: 'song_ws', playedAt: _utcSec(2025, 2, 20, 22, 15, 0)),
            (id: 55, songId: 'song_vi', playedAt: _utcSec(2025, 12, 1, 21, 45, 12)),
          ];

          final prePositions = [
            (
              songId: 'song_ws',
              positionMs: 42100,
              lastUpdated: _utcSec(2025, 2, 20, 22, 16, 0),
            ),
            (
              songId: 'song_vi',
              positionMs: 118500,
              lastUpdated: _utcSec(2025, 12, 1, 21, 46, 30),
            ),
          ];

          final raw = _createLegacySqliteFile(
            dbFile,
            schemaVersion: sourceVersion,
          );
          try {
            for (final s in preSongs) {
              _insertLegacySong(raw, s);
            }
            for (final pl in prePlaylists) {
              raw.execute(
                'INSERT INTO playlists (id, name, description, cover, created_at) VALUES (?, ?, ?, ?, ?);',
                [
                  pl.id,
                  pl.name,
                  pl.description,
                  pl.cover,
                  _toUnixSec(pl.createdAt),
                ],
              );
            }
            for (final e in preEntries) {
              raw.execute(
                'INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES (?, ?, ?);',
                [e.playlistId, e.songId, e.position],
              );
            }
            for (final h in preHistory) {
              raw.execute(
                'INSERT INTO recently_played_history (id, song_id, played_at) VALUES (?, ?, ?);',
                [h.id, h.songId, _toUnixSec(h.playedAt)],
              );
            }
            for (final pos in prePositions) {
              raw.execute(
                'INSERT INTO playback_positions (song_id, position_ms, last_updated) VALUES (?, ?, ?);',
                [pos.songId, pos.positionMs, _toUnixSec(pos.lastUpdated)],
              );
            }
            // For pre-v3 databases, also seed orphan rows that must be cleaned up.
            if (sourceVersion < 3) {
              raw.execute(
                "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('pl_main', 'missing_song', 99);",
              );
              raw.execute(
                'INSERT INTO recently_played_history (id, song_id, played_at) VALUES (99, ?, ?);',
                ['missing_song', _toUnixSec(_utcSec(2025, 1, 1))],
              );
              raw.execute(
                'INSERT INTO playback_positions (song_id, position_ms, last_updated) VALUES (?, ?, ?);',
                ['missing_song', 1234, _toUnixSec(_utcSec(2025, 1, 1))],
              );
            }
          } finally {
            raw.close();
          }

          final db = AppDatabase.forTesting(NativeDatabase(dbFile));
          addTearDown(() async => db.close());

          await _assertV4Invariants(db);

          final songRepo = SongRepository(db);
          final playlistRepo = PlaylistRepository(db);
          final historyRepo = HistoryRepository(db);
          final posRepo = PlaybackPositionRepository(db);

          // 1. Songs normalized and all other fields identical
          final afterSongs = await songRepo.getAllSongs();
          expect(afterSongs, hasLength(expectedSongs.length));
          final byId = {for (final s in afterSongs) s.id: s};
          for (final exp in expectedSongs) {
            _expectSongFieldsEqual(byId[exp.id]!, exp);
          }

          // 2. Playlists + entry ordering preserved (orphans removed for v1/v2)
          final pl = await playlistRepo.getPlaylistWithSongs('pl_main');
          expect(pl, isNotNull);
          expect(pl!.name, 'Favorites Mix');
          expect(pl.description, 'Mixed tracks');
          expect(pl.cover, '/covers/mix.png');
          final rawPl = await (db.select(db.playlists)
                ..where((p) => p.id.equals('pl_main')))
              .getSingle();
          expect(
            _toUnixSec(rawPl.createdAt),
            _toUnixSec(prePlaylists.single.createdAt),
          );
          expect(
            pl.songs.map((s) => s.id).toList(),
            ['song_vi', 'song_ws', 'song_blank'],
          );

          // 3. History rows preserved & AUTOINCREMENT continuity maintained
          final rawHistory = await (db.select(db.recentlyPlayedHistory)
                ..orderBy([(h) => OrderingTerm.asc(h.id)]))
              .get();
          expect(rawHistory, hasLength(preHistory.length));
          for (var i = 0; i < preHistory.length; i++) {
            expect(rawHistory[i].id, preHistory[i].id);
            expect(rawHistory[i].songId, preHistory[i].songId);
            expect(
              _toUnixSec(rawHistory[i].playedAt),
              _toUnixSec(preHistory[i].playedAt),
            );
          }
          await historyRepo.recordPlayedSong(
            'song_clean',
            playedAt: _utcSec(2026, 1, 1, 12, 0, 0),
          );
          final newest = await (db.select(db.recentlyPlayedHistory)
                ..orderBy([(h) => OrderingTerm.desc(h.id)])
                ..limit(1))
              .getSingle();
          expect(newest.id, greaterThan(55));
          expect(newest.songId, 'song_clean');

          // 4. Playback positions preserved
          final rawPositions = await (db.select(db.playbackPositions)
                ..orderBy([(p) => OrderingTerm.asc(p.songId)]))
              .get();
          expect(rawPositions, hasLength(prePositions.length));
          expect(await posRepo.getPosition('song_ws'), 42100);
          expect(await posRepo.getPosition('song_vi'), 118500);
          final viPosRow =
              rawPositions.firstWhere((r) => r.songId == 'song_vi');
          expect(
            _toUnixSec(viPosRow.lastUpdated),
            _toUnixSec(prePositions[1].lastUpdated),
          );

          // 5. Direct-equality queries work with both normalized and dirty inputs
          expect(
            (await songRepo.getSongsByAlbum('  OutRun\t')).map((s) => s.id),
            ['song_ws'],
          );
          expect(
            (await songRepo.getSongsByArtist('  \nTrịnh Công Sơn\t'))
                .map((s) => s.id),
            ['song_vi'],
          );
          expect(
            (await songRepo.getSongsByGenre('   ')).map((s) => s.id),
            ['song_blank'],
          );
          expect(
            (await songRepo.getMostPlayedSongsByArtist('  Kavinsky  '))
                .map((s) => s.id),
            ['song_ws'],
          );
        },
      );
    }
  });

  group('2. Write-time normalization & cross-repository count consistency', () {
    test(
      'normalizes tags in upsertSongs (insert + update) and updateSongMetadata, and SettingsRepository.getStorageStats matches Album/Artist repositories',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'write_time_norm.sqlite'));
        final db = AppDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(() async => db.close());

        final songRepo = SongRepository(db);
        final albumRepo = AlbumRepository(db);
        final artistRepo = ArtistRepository(db);
        final playlistRepo = PlaylistRepository(db);
        final settingsRepo = SettingsRepository(
          database: db,
          albumRepository: albumRepo,
          artistRepository: artistRepo,
          playlistRepository: playlistRepo,
          songRepository: songRepo,
        );

        // Insert dirty + blank songs
        await songRepo.upsertSongs([
          _makeSong(
            'ins_dirty',
            title: '  Hello World\t\n',
            artist: '\r Artist One  ',
            album: '  Album One\t',
            albumArtist: '  VA One  ',
            genre: '\tPop  ',
          ),
          _makeSong(
            'ins_blank',
            title: '   \t',
            artist: '\r\n',
            album: '   ',
            albumArtist: '\t ',
            genre: ' ',
          ),
          _makeSong(
            'ins_same_album',
            title: 'Second Track',
            artist: ' Artist One ',
            album: ' Album One ',
            albumArtist: '  VA One\n',
            genre: ' Pop ',
          ),
        ]);

        final dirtyInserted = await songRepo.getSongById('ins_dirty');
        expect(dirtyInserted!.title, 'Hello World');
        expect(dirtyInserted.artist, 'Artist One');
        expect(dirtyInserted.album, 'Album One');
        expect(dirtyInserted.albumArtist, 'VA One');
        expect(dirtyInserted.genre, 'Pop');

        final blankInserted = await songRepo.getSongById('ins_blank');
        expect(blankInserted!.title, 'Unknown Title');
        expect(blankInserted.artist, 'Unknown Artist');
        expect(blankInserted.album, 'Unknown Album');
        expect(blankInserted.albumArtist, 'Unknown Artist');
        expect(blankInserted.genre, 'Unknown Genre');

        // Seed an untrimmed existing row directly to test _pickTag normalization on update
        await db.into(db.musicSongs).insert(
              _makeSong(
                'upd_target',
                title: '  Existing Title  ',
                artist: '  Unknown Artist  ',
                album: '   ',
                albumArtist: '  Existing AA\t',
                genre: '\n<unknown>\t',
              ).toCompanion(),
            );
        await songRepo.upsertSongs([
          _makeSong(
            'upd_target',
            title: '  Ignored Title  ',
            artist: '\tIncoming Artist \r\n',
            album: '  Incoming Album  ',
            albumArtist: '   ',
            genre: '  Indie Rock\n',
          ),
        ]);

        final updatedRow = await songRepo.getSongById('upd_target');
        expect(updatedRow!.title, 'Existing Title');
        expect(updatedRow.artist, 'Incoming Artist');
        expect(updatedRow.album, 'Incoming Album');
        expect(updatedRow.albumArtist, 'Existing AA');
        expect(updatedRow.genre, 'Indie Rock');

        // updateSongMetadata normalizes all provided tag fields (incl. blanks)
        await songRepo.updateSongMetadata(
          id: 'upd_target',
          title: '  Edited Title\r\n',
          artist: '\t\n',
          album: '  Edited Album  ',
          albumArtist: '   ',
          genre: '  Ambient\t',
        );
        final editedRow = await songRepo.getSongById('upd_target');
        expect(editedRow!.title, 'Edited Title');
        expect(editedRow.artist, 'Unknown Artist');
        expect(editedRow.album, 'Edited Album');
        expect(editedRow.albumArtist, 'Unknown Artist');
        expect(editedRow.genre, 'Ambient');

        // Cross-repository count consistency
        final albums = await albumRepo.getAlbums();
        final artists = await artistRepo.getArtists();
        final stats = await settingsRepo.getStorageStats();

        expect(stats.songCount, 4);
        expect(stats.albumCount, albums.length);
        expect(stats.artistCount, artists.length);
        expect(stats.albumCount, 3); // Album One, Unknown Album, Edited Album
        expect(stats.artistCount, 2); // Artist One, Unknown Artist

        // Album/Artist search and detail queries agree
        final albumDetails = await albumRepo.getAlbumDetails('  Album One  ');
        expect(albumDetails, isNotNull);
        expect(albumDetails!.songs, hasLength(2));
        final artistDetails = await artistRepo.getArtistDetails('  \t  ');
        expect(artistDetails, isNotNull);
        expect(artistDetails!.allSongs, hasLength(2));
        expect(await albumRepo.searchAlbums('Album One'), hasLength(1));
        expect(await artistRepo.searchArtists('Artist One'), hasLength(1));
      },
    );
  });

  group('3. Atomic rollback on mid-upgrade v3->v4 failure', () {
    test(
      'rolls back row 1 and keeps user_version == 3 when BEFORE UPDATE trigger aborts on 2nd dirty row',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'rollback_v3.sqlite'));

        final raw = _createLegacySqliteFile(dbFile, schemaVersion: 3);
        try {
          _insertLegacySong(
            raw,
            _makeSong(
              'dirty_1',
              title: '  First Dirty\t',
              artist: ' Artist A ',
              album: ' Album A ',
            ),
          );
          _insertLegacySong(
            raw,
            _makeSong(
              'dirty_2',
              title: '  Second Dirty\n',
              artist: '\tArtist B\r\n',
              album: '   ',
            ),
          );
          _insertLegacySong(
            raw,
            _makeSong(
              'dirty_3',
              title: '  Third Dirty  ',
              artist: ' Artist C ',
              album: ' Album C ',
            ),
          );
          // Trigger fires on the 2nd dirty row updated in rowid scan order.
          raw.execute('''
            CREATE TRIGGER abort_v4_on_second_dirty_row
            BEFORE UPDATE ON music_songs
            WHEN OLD.id = 'dirty_2'
            BEGIN
              SELECT RAISE(ABORT, 'simulated_v4_failure');
            END;
          ''');
        } finally {
          raw.close();
        }

        final failingDb = AppDatabase.forTesting(NativeDatabase(dbFile));
        Object? caughtError;
        try {
          await failingDb.customSelect('SELECT COUNT(*) FROM music_songs;').get();
        } catch (e) {
          caughtError = e;
        } finally {
          await failingDb.close();
        }

        expect(caughtError, isNotNull);
        expect(caughtError.toString(), contains('simulated_v4_failure'));

        // Inspect raw SQLite file: user_version must stay 3 and row 1 must be rolled back.
        final inspect = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          final version =
              inspect.select('PRAGMA user_version;').single['user_version'] as int;
          expect(version, 3);

          final rows = inspect.select(
            'SELECT id, title, artist, album FROM music_songs ORDER BY rowid ASC;',
          );
          expect(rows, hasLength(3));
          expect(rows[0]['id'], 'dirty_1');
          expect(rows[0]['title'], '  First Dirty\t');
          expect(rows[0]['artist'], ' Artist A ');
          expect(rows[0]['album'], ' Album A ');
          expect(rows[1]['id'], 'dirty_2');
          expect(rows[1]['title'], '  Second Dirty\n');
          expect(rows[1]['artist'], '\tArtist B\r\n');
          expect(rows[1]['album'], '   ');
          expect(rows[2]['id'], 'dirty_3');
          expect(rows[2]['title'], '  Third Dirty  ');

          final integrity = inspect
              .select('PRAGMA integrity_check;')
              .single['integrity_check'] as String;
          expect(integrity.toLowerCase(), 'ok');

          // Drop trigger to confirm retry succeeds cleanly to v4
          inspect.execute('DROP TRIGGER abort_v4_on_second_dirty_row;');
        } finally {
          inspect.close();
        }

        final retryDb = AppDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(() async => retryDb.close());
        await _assertV4Invariants(retryDb);

        final songRepo = SongRepository(retryDb);
        expect((await songRepo.getSongById('dirty_1'))!.title, 'First Dirty');
        expect((await songRepo.getSongById('dirty_2'))!.title, 'Second Dirty');
        expect((await songRepo.getSongById('dirty_2'))!.album, 'Unknown Album');
        expect((await songRepo.getSongById('dirty_3'))!.title, 'Third Dirty');
      },
    );
  });

  group('4. EXPLAIN QUERY PLAN verification (B-tree index usage)', () {
    test(
      'post-v4 equality predicates use idx_songs_album / idx_songs_artist / idx_songs_genre instead of SCAN music_songs',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'query_plan_v4.sqlite'));
        final db = AppDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(() async => db.close());

        final songRepo = SongRepository(db);
        final genres = ['Synthwave', 'Electronic', 'Acoustic', 'Ambient', 'Rock'];
        final songs = [
          for (var i = 0; i < 60; i++)
            _makeSong(
              'qp_$i',
              title: 'Track ${i.toString().padLeft(2, '0')}',
              artist: 'Artist ${i % 6}',
              album: 'Album ${i % 10}',
              albumArtist: 'Artist ${i % 6}',
              genre: genres[i % genres.length],
              playCount: i,
            ),
        ];
        await songRepo.upsertSongs(songs);

        Future<List<String>> explain(String sql, [List<Object?> args = const []]) async {
          final raw = raw_sqlite.sqlite3.open(dbFile.path);
          try {
            final rows = raw.select('EXPLAIN QUERY PLAN $sql', args);
            return [for (final r in rows) r['detail'] as String];
          } finally {
            raw.close();
          }
        }

        final legacyAlbumPlan = await explain(
          'SELECT * FROM music_songs WHERE TRIM(album) = ? ORDER BY title ASC',
          ['Album 3'],
        );
        final newAlbumPlan = await explain(
          'SELECT * FROM music_songs WHERE album = ? ORDER BY title ASC',
          ['Album 3'],
        );

        final legacyArtistPlan = await explain(
          'SELECT * FROM music_songs WHERE TRIM(artist) = ? ORDER BY title ASC',
          ['Artist 2'],
        );
        final newArtistPlan = await explain(
          'SELECT * FROM music_songs WHERE artist = ? ORDER BY title ASC',
          ['Artist 2'],
        );

        final legacyGenrePlan = await explain(
          'SELECT * FROM music_songs WHERE TRIM(genre) = ? ORDER BY title ASC',
          ['Synthwave'],
        );
        final newGenrePlan = await explain(
          'SELECT * FROM music_songs WHERE genre = ? ORDER BY title ASC',
          ['Synthwave'],
        );

        final legacyGetAlbumsPlan = await explain('''
          SELECT
            CASE WHEN TRIM(album) = '' THEN 'Unknown Album' ELSE TRIM(album) END AS album_key,
            COUNT(*) AS song_count
          FROM music_songs
          GROUP BY album_key
        ''');
        final newGetAlbumsPlan = await explain('''
          SELECT
            album AS album_key,
            COUNT(*) AS song_count
          FROM music_songs
          GROUP BY album
        ''');

        final legacyGetArtistsPlan = await explain('''
          SELECT
            CASE WHEN TRIM(artist) = '' THEN 'Unknown Artist' ELSE TRIM(artist) END AS artist_key,
            COUNT(*) AS song_count,
            COUNT(DISTINCT CASE WHEN TRIM(album) = '' THEN 'Unknown Album' ELSE TRIM(album) END) AS album_count
          FROM music_songs
          GROUP BY artist_key
        ''');
        final newGetArtistsPlan = await explain('''
          SELECT
            artist AS artist_key,
            COUNT(*) AS song_count,
            COUNT(DISTINCT album) AS album_count
          FROM music_songs
          GROUP BY artist
        ''');

        // ignore: avoid_print
        print('=== EXPLAIN QUERY PLAN (60 seeded songs, SQLite v4 WAL) ===');
        // ignore: avoid_print
        print('[album] LEGACY: $legacyAlbumPlan');
        // ignore: avoid_print
        print('[album] NEW   : $newAlbumPlan');
        // ignore: avoid_print
        print('[artist] LEGACY: $legacyArtistPlan');
        // ignore: avoid_print
        print('[artist] NEW   : $newArtistPlan');
        // ignore: avoid_print
        print('[genre] LEGACY: $legacyGenrePlan');
        // ignore: avoid_print
        print('[genre] NEW   : $newGenrePlan');
        // ignore: avoid_print
        print('[getAlbums GROUP BY] LEGACY: $legacyGetAlbumsPlan');
        // ignore: avoid_print
        print('[getAlbums GROUP BY] NEW   : $newGetAlbumsPlan');
        // ignore: avoid_print
        print('[getArtists GROUP BY] LEGACY: $legacyGetArtistsPlan');
        // ignore: avoid_print
        print('[getArtists GROUP BY] NEW   : $newGetArtistsPlan');
        // ignore: avoid_print
        print('==========================================================');

        expect(
          newAlbumPlan.join(' | '),
          contains('SEARCH music_songs USING INDEX idx_songs_album'),
        );
        expect(newAlbumPlan.join(' | '), isNot(contains('SCAN music_songs')));

        expect(
          newArtistPlan.join(' | '),
          contains('SEARCH music_songs USING INDEX idx_songs_artist'),
        );
        expect(newArtistPlan.join(' | '), isNot(contains('SCAN music_songs')));

        expect(
          newGenrePlan.join(' | '),
          contains('SEARCH music_songs USING INDEX idx_songs_genre'),
        );
        expect(newGenrePlan.join(' | '), isNot(contains('SCAN music_songs')));
      },
    );
  });
}
