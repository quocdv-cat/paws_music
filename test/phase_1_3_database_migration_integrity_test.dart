import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show OrderingTerm, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/favorites_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/search_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/sqlite3.dart' as raw_sqlite;

import 'helpers/just_audio_test_mock.dart';

const Set<String> _expectedTables = {
  'music_songs',
  'playlists',
  'playlist_entries',
  'recently_played_history',
  'playback_positions',
};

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

const Set<String> _legacyV2Indexes = {
  'idx_songs_title',
  'idx_songs_artist',
  'idx_songs_album',
  'idx_songs_genre',
  'idx_songs_is_favorite',
  'idx_songs_play_count',
  'idx_songs_date_added',
  'idx_songs_file_path',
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
  int trackNumber = 3,
  int discNumber = 1,
  int duration = 215000,
  String? filePath,
  String? fileName,
  String format = 'FLAC',
  int bitrate = 960,
  int sampleRate = 48000,
  int fileSize = 24500000,
  String? artworkPath,
  DateTime? dateAdded,
  DateTime? lastPlayed,
  int playCount = 0,
  bool isFavorite = false,
}) {
  final resolvedPath = filePath ?? '/storage/emulated/0/Music/$id.flac';
  final resolvedName = fileName ?? '$id.flac';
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
    filePath: resolvedPath,
    fileName: resolvedName,
    format: format,
    bitrate: bitrate,
    sampleRate: sampleRate,
    fileSize: fileSize,
    artworkPath: artworkPath,
    dateAdded: dateAdded ?? _utcSec(2025, 3, 10, 12, 0, 0),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

/// Creates a legacy v1 or v2 file-backed SQLite database matching Paws Music's
/// historical pre-v3 schema (5 tables WITHOUT `ON DELETE CASCADE` FKs).
///
/// - `schemaVersion == 1`: tables only (no custom indexes)
/// - `schemaVersion == 2`: tables + the 8 legacy `idx_songs_*` indexes
raw_sqlite.Database _createLegacySqliteFile(
  File dbFile, {
  required int schemaVersion,
  bool omitPlaybackPositionsLastUpdated = false,
}) {
  assert(schemaVersion == 1 || schemaVersion == 2);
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
  if (omitPlaybackPositionsLastUpdated) {
    // Deliberately malformed legacy table to force a mid-upgrade error at step 3.
    raw.execute('''
      CREATE TABLE playback_positions (
        song_id TEXT NOT NULL PRIMARY KEY,
        position_ms INTEGER NOT NULL DEFAULT 0
      );
    ''');
  } else {
    raw.execute('''
      CREATE TABLE playback_positions (
        song_id TEXT NOT NULL PRIMARY KEY,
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

Future<void> _assertV3SchemaAndPragmas(AppDatabase db) async {
  final versionRow =
      await db.customSelect('PRAGMA user_version;').getSingle();
  expect(versionRow.read<int>('user_version'), 4);

  final fkRow = await db.customSelect('PRAGMA foreign_keys;').getSingle();
  expect(fkRow.read<int>('foreign_keys'), 1);

  final journalRow = await db.customSelect('PRAGMA journal_mode;').getSingle();
  expect(journalRow.read<String>('journal_mode').toLowerCase(), 'wal');

  final busyRow = await db.customSelect('PRAGMA busy_timeout;').getSingle();
  expect(busyRow.read<int>('timeout'), 5000);

  final syncRow = await db.customSelect('PRAGMA synchronous;').getSingle();
  expect(syncRow.read<int>('synchronous'), 1); // NORMAL

  final tableRows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%';",
      )
      .get();
  final tableNames = tableRows.map((r) => r.read<String>('name')).toSet();
  expect(tableNames, equals(_expectedTables));

  final indexRows = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name NOT LIKE 'sqlite_autoindex_%';",
      )
      .get();
  final indexNames = indexRows.map((r) => r.read<String>('name')).toSet();
  expect(indexNames, equals(_expectedIndexes));

  // Verify ON DELETE CASCADE on all 3 child tables
  final peFks =
      await db.customSelect("PRAGMA foreign_key_list('playlist_entries');").get();
  expect(peFks, hasLength(2));
  final peFkByCol = {
    for (final r in peFks)
      r.read<String>('from'): (
        table: r.read<String>('table'),
        to: r.read<String>('to'),
        onDelete: r.read<String>('on_delete').toUpperCase(),
      ),
  };
  expect(
    peFkByCol['playlist_id'],
    (table: 'playlists', to: 'id', onDelete: 'CASCADE'),
  );
  expect(
    peFkByCol['song_id'],
    (table: 'music_songs', to: 'id', onDelete: 'CASCADE'),
  );

  final histFks = await db
      .customSelect("PRAGMA foreign_key_list('recently_played_history');")
      .get();
  expect(histFks, hasLength(1));
  expect(histFks.single.read<String>('from'), 'song_id');
  expect(histFks.single.read<String>('table'), 'music_songs');
  expect(histFks.single.read<String>('to'), 'id');
  expect(histFks.single.read<String>('on_delete').toUpperCase(), 'CASCADE');

  final posFks = await db
      .customSelect("PRAGMA foreign_key_list('playback_positions');")
      .get();
  expect(posFks, hasLength(1));
  expect(posFks.single.read<String>('from'), 'song_id');
  expect(posFks.single.read<String>('table'), 'music_songs');
  expect(posFks.single.read<String>('to'), 'id');
  expect(posFks.single.read<String>('on_delete').toUpperCase(), 'CASCADE');

  final fkCheck = await db.customSelect('PRAGMA foreign_key_check;').get();
  expect(fkCheck, isEmpty);

  final integrity = await db.customSelect('PRAGMA integrity_check;').getSingle();
  expect(integrity.read<String>('integrity_check').toLowerCase(), 'ok');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock(respectInitialIndex: true);

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    justAudioMock.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.example.paws_music/audio_effects'),
      (call) async => {'isHardwareSupported': true},
    );
  });

  /// Creates an isolated temp directory per test and guarantees cleanup even
  /// when a test fails.
  Directory createTempDbDir() {
    final dir = Directory.systemTemp.createTempSync('paws_phase13_db_');
    addTearDown(() {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    });
    return dir;
  }

  // ===========================================================================
  // GROUP 1: Fresh DB Creation & Schema Invariants (file-backed SQLite)
  // ===========================================================================
  group('1. Fresh DB Creation & Schema Invariants (file-backed SQLite)', () {
    test(
      'creates schema v3 with all 5 tables, 12 indexes, WAL, busy_timeout=5000, foreign_keys=ON, and ON DELETE CASCADE',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'fresh_v3.sqlite'));
        final db = AppDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(() async {
          await db.close();
        });

        await _assertV3SchemaAndPragmas(db);
        expect(dbFile.existsSync(), isTrue);
      },
    );
  });

  // ===========================================================================
  // GROUP 2: Migration Tests (file-backed SQLite raw sqlite3 -> Drift v3)
  // ===========================================================================
  group('2. Migration Tests (file-backed SQLite -> Drift v3)', () {
    for (final sourceVersion in [1, 2]) {
      test(
        'migrates v$sourceVersion -> v3 preserving every song, playlist, entry, favorite, history, playback position & user setting field-by-field',
        () async {
          SharedPreferences.setMockInitialValues({});
          final tempDir = createTempDbDir();
          final dbFile =
              File(p.join(tempDir.path, 'legacy_v$sourceVersion.sqlite'));

          // Seed user settings in SharedPreferences BEFORE migration
          final preSongs = [
            _makeSong(
              'song_alpha',
              title: 'Nắng Sớm & Café 100%',
              artist: 'Trịnh Công Sơn',
              album: 'Biển Nhớ (Remastered)',
              albumArtist: 'Various Artists',
              genre: 'Acoustic',
              year: 1998,
              trackNumber: 2,
              discNumber: 1,
              duration: 243500,
              filePath: '/storage/emulated/0/Music/Viet/nang_som.flac',
              fileName: 'nang_som.flac',
              format: 'FLAC',
              bitrate: 1024,
              sampleRate: 96000,
              fileSize: 38291004,
              artworkPath: '/data/user/0/cache/art_alpha.jpg',
              dateAdded: _utcSec(2024, 11, 20, 8, 15, 30),
              lastPlayed: _utcSec(2025, 12, 1, 21, 45, 12),
              playCount: 42,
              isFavorite: true,
            ),
            _makeSong(
              'song_beta',
              title: 'Midnight Drive',
              artist: 'Kavinsky',
              album: 'OutRun',
              albumArtist: 'Kavinsky',
              genre: 'Synthwave',
              year: 2013,
              trackNumber: 5,
              discNumber: 2,
              duration: 198000,
              filePath: '/storage/emulated/0/Music/OutRun/drive.mp3',
              fileName: 'drive.mp3',
              format: 'MP3',
              bitrate: 320,
              sampleRate: 44100,
              fileSize: 7920000,
              artworkPath: null,
              dateAdded: _utcSec(2025, 1, 5, 14, 0, 0),
              lastPlayed: null,
              playCount: 0,
              isFavorite: false,
            ),
            _makeSong(
              'song_gamma',
              title: 'Cloud Stream Track',
              artist: 'Online Band',
              album: 'Single',
              albumArtist: 'Online Band',
              genre: 'Electronic',
              year: 2026,
              trackNumber: 1,
              discNumber: 1,
              duration: 175250,
              filePath: 'ytm://video_gamma_99',
              fileName: 'video_gamma_99.m4a',
              format: 'AAC',
              bitrate: 256,
              sampleRate: 48000,
              fileSize: 5120000,
              artworkPath: 'https://cdn.example.com/gamma.webp',
              dateAdded: _utcSec(2026, 2, 14, 19, 30, 5),
              lastPlayed: _utcSec(2026, 2, 15, 7, 10, 0),
              playCount: 7,
              isFavorite: true,
            ),
          ];

          final prePlaylists = [
            (
              id: 'pl_1',
              name: 'Late Night Coding',
              description: 'Focus beats & synth',
              cover: '/covers/coding.png',
              createdAt: _utcSec(2025, 5, 1, 22, 0, 0),
            ),
            (
              id: 'pl_2',
              name: 'Acoustic Mornings',
              description: '',
              cover: null,
              createdAt: _utcSec(2025, 6, 12, 9, 30, 15),
            ),
          ];

          final preEntries = [
            (playlistId: 'pl_1', songId: 'song_beta', position: 0),
            (playlistId: 'pl_1', songId: 'song_alpha', position: 1),
            (playlistId: 'pl_1', songId: 'song_gamma', position: 2),
            (playlistId: 'pl_2', songId: 'song_alpha', position: 0),
          ];

          final preHistory = [
            (
              id: 10,
              songId: 'song_alpha',
              playedAt: _utcSec(2025, 12, 1, 20, 0, 0),
            ),
            (
              id: 25,
              songId: 'song_gamma',
              playedAt: _utcSec(2026, 2, 15, 7, 10, 0),
            ),
            (
              id: 40,
              songId: 'song_alpha',
              playedAt: _utcSec(2025, 12, 1, 21, 45, 12),
            ),
          ];

          final prePositions = [
            (
              songId: 'song_alpha',
              positionMs: 112345,
              lastUpdated: _utcSec(2025, 12, 1, 21, 46, 0),
            ),
            (
              songId: 'song_gamma',
              positionMs: 54321,
              lastUpdated: _utcSec(2026, 2, 15, 7, 11, 30),
            ),
          ];

          // Build real legacy SQLite DB on disk
          final raw = _createLegacySqliteFile(
            dbFile,
            schemaVersion: sourceVersion,
          );
          try {
            // Confirm legacy DB actually lacks FK constraints before upgrade
            expect(
              raw.select("PRAGMA foreign_key_list('playlist_entries');"),
              isEmpty,
            );
            expect(
              raw.select("PRAGMA foreign_key_list('recently_played_history');"),
              isEmpty,
            );
            expect(
              raw.select("PRAGMA foreign_key_list('playback_positions');"),
              isEmpty,
            );
            final preIdx = raw
                .select(
                  "SELECT name FROM sqlite_master WHERE type = 'index' AND name NOT LIKE 'sqlite_autoindex_%';",
                )
                .map((r) => r['name'] as String)
                .toSet();
            expect(
              preIdx,
              sourceVersion == 1 ? isEmpty : equals(_legacyV2Indexes),
            );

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
          } finally {
            raw.close();
          }

          // Persist user settings BEFORE opening migrated DB
          final expectedAppearance = const AppearanceSettings(
            usePureBlack: true,
            useGlassEffect: false,
            glassBlur: 22.5,
            glassOpacity: 0.32,
            enableLyricsAnimation: false,
            reduceMotion: true,
            glowIntensity: 0.4,
            lyricsAnimationSpeed: 1.25,
            backgroundBlurIntensity: 0.8,
            animatedArtwork: true,
            liveLyricsInNotification: true,
          );
          final expectedPlayback = const PlaybackSettings(
            resumePlayback: true,
            autoPlay: false,
            rememberQueue: true,
            defaultShuffle: true,
            defaultRepeat: 'all',
            enableNotification: false,
          );
          const expectedDelays = {'bluetooth_buds': -250, 'speaker': 100};

          // Open through Drift AppDatabase to trigger real onUpgrade(from -> 3)
          final db = AppDatabase.forTesting(NativeDatabase(dbFile));
          addTearDown(() async {
            await db.close();
          });

          final songRepo = SongRepository(db);
          final playlistRepo = PlaylistRepository(db);
          final favoritesRepo = FavoritesRepository(db);
          final historyRepo = HistoryRepository(db);
          final posRepo = PlaybackPositionRepository(db);
          final settingsRepo = SettingsRepository(
            database: db,
            albumRepository: AlbumRepository(db),
            artistRepository: ArtistRepository(db),
            playlistRepository: playlistRepo,
            songRepository: songRepo,
          );

          // Save user settings before first DB query triggers migration
          await settingsRepo.setThemeMode(ThemeMode.dark);
          await settingsRepo.setLanguage(AppLanguage.vi);
          await settingsRepo.saveAppearanceSettings(expectedAppearance);
          await settingsRepo.savePlaybackSettings(expectedPlayback);
          await settingsRepo.setLyricsDelayPerOutput(expectedDelays);

          // Trigger DB open + migration and verify full v3 schema & pragmas
          await _assertV3SchemaAndPragmas(db);

          // 1. Field-by-field equality for ALL songs
          final afterSongs = await songRepo.getAllSongs();
          expect(afterSongs, hasLength(preSongs.length));
          final afterSongById = {for (final s in afterSongs) s.id: s};
          for (final expected in preSongs) {
            expect(afterSongById.containsKey(expected.id), isTrue);
            _expectSongFieldsEqual(afterSongById[expected.id]!, expected);
          }

          // 2. Favorites preserved exactly
          expect(await favoritesRepo.getFavoritesCount(), 2);
          final favIds =
              (await favoritesRepo.getFavoriteSongs()).map((s) => s.id).toSet();
          expect(favIds, equals({'song_alpha', 'song_gamma'}));

          // 3. Field-by-field equality for ALL playlists
          final rawPlaylists = await db.select(db.playlists).get();
          expect(rawPlaylists, hasLength(prePlaylists.length));
          final plById = {for (final r in rawPlaylists) r.id: r};
          for (final expected in prePlaylists) {
            final actual = plById[expected.id];
            expect(actual, isNotNull);
            expect(actual!.name, expected.name);
            expect(actual.description, expected.description);
            expect(actual.cover, expected.cover);
            expect(
              _toUnixSec(actual.createdAt),
              _toUnixSec(expected.createdAt),
            );
          }

          // 4. Field-by-field equality for ALL playlist entries + exact ordering
          final rawEntries = await (db.select(db.playlistEntries)
                ..orderBy([
                  (e) => OrderingTerm.asc(e.playlistId),
                  (e) => OrderingTerm.asc(e.position),
                ]))
              .get();
          expect(rawEntries, hasLength(preEntries.length));
          for (var i = 0; i < preEntries.length; i++) {
            expect(rawEntries[i].playlistId, preEntries[i].playlistId);
            expect(rawEntries[i].songId, preEntries[i].songId);
            expect(rawEntries[i].position, preEntries[i].position);
          }
          final pl1Loaded = await playlistRepo.getPlaylistWithSongs('pl_1');
          expect(
            pl1Loaded!.songs.map((s) => s.id).toList(),
            ['song_beta', 'song_alpha', 'song_gamma'],
          );

          // 5. Field-by-field equality for ALL history rows (including exact IDs!)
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

          // Verify AUTOINCREMENT continues cleanly above max pre-migration ID (40)
          await historyRepo.recordPlayedSong(
            'song_beta',
            playedAt: _utcSec(2026, 3, 1, 10, 0, 0),
          );
          final newestHistory = await (db.select(db.recentlyPlayedHistory)
                ..orderBy([(h) => OrderingTerm.desc(h.id)])
                ..limit(1))
              .getSingle();
          expect(newestHistory.id, greaterThan(40));
          expect(newestHistory.songId, 'song_beta');

          // 6. Field-by-field equality for ALL playback positions
          final rawPositions = await (db.select(db.playbackPositions)
                ..orderBy([(p) => OrderingTerm.asc(p.songId)]))
              .get();
          expect(rawPositions, hasLength(prePositions.length));
          for (var i = 0; i < prePositions.length; i++) {
            expect(rawPositions[i].songId, prePositions[i].songId);
            expect(rawPositions[i].positionMs, prePositions[i].positionMs);
            expect(
              _toUnixSec(rawPositions[i].lastUpdated),
              _toUnixSec(prePositions[i].lastUpdated),
            );
          }
          expect(await posRepo.getPosition('song_alpha'), 112345);
          expect(await posRepo.getPosition('song_gamma'), 54321);

          // 7. User settings preserved intact across migration
          expect(await settingsRepo.getThemeMode(), ThemeMode.dark);
          expect(await settingsRepo.getLanguage(), AppLanguage.vi);
          expect(
            await settingsRepo.getAppearanceSettings(),
            expectedAppearance,
          );
          final actualPlayback = await settingsRepo.getPlaybackSettings();
          expect(actualPlayback.resumePlayback, expectedPlayback.resumePlayback);
          expect(actualPlayback.autoPlay, expectedPlayback.autoPlay);
          expect(actualPlayback.rememberQueue, expectedPlayback.rememberQueue);
          expect(actualPlayback.defaultShuffle, expectedPlayback.defaultShuffle);
          expect(actualPlayback.defaultRepeat, expectedPlayback.defaultRepeat);
          expect(
            actualPlayback.enableNotification,
            expectedPlayback.enableNotification,
          );
          expect(
            await settingsRepo.getLyricsDelayPerOutput(),
            expectedDelays,
          );

          // 8. Verify post-migration ON DELETE CASCADE works end-to-end
          await songRepo.deleteSong('song_alpha');
          expect(
            await (db.select(db.playlistEntries)
                  ..where((e) => e.songId.equals('song_alpha')))
                .get(),
            isEmpty,
          );
          expect(
            await (db.select(db.recentlyPlayedHistory)
                  ..where((h) => h.songId.equals('song_alpha')))
                .get(),
            isEmpty,
          );
          expect(await posRepo.getPosition('song_alpha'), isNull);
          expect(
            await db.customSelect('PRAGMA foreign_key_check;').get(),
            isEmpty,
          );
        },
      );
    }

    test(
      'migrates large v2 dataset (1,000 songs, 10 playlists, 500 history, 200 positions) with exact row counts & sampled field fidelity',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'large_v2_to_v3.sqlite'));

        const songCount = 1000;
        const playlistCount = 10;
        const entriesPerPlaylist = 40;
        const historyCount = 500;
        const positionCount = 200;

        final sampledSongIndices = [0, 1, 250, 499, 500, 777, 999];
        final expectedSamples = <String, Song>{};

        final raw = _createLegacySqliteFile(dbFile, schemaVersion: 2);
        try {
          raw.execute('BEGIN IMMEDIATE;');
          final songStmt = raw.prepare('''
            INSERT INTO music_songs (
              id, title, artist, album, album_artist, genre, year, track_number,
              disc_number, duration, file_path, file_name, format, bitrate,
              sample_rate, file_size, artwork_path, date_added, last_played,
              play_count, is_favorite
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
          ''');
          for (var i = 0; i < songCount; i++) {
            final song = _makeSong(
              's_${i.toString().padLeft(4, '0')}',
              title: 'Large Song #$i',
              artist: 'Artist ${i % 50}',
              album: 'Album ${i % 25}',
              albumArtist: 'AlbumArtist ${i % 25}',
              genre: 'Genre ${i % 8}',
              year: 2000 + (i % 27),
              trackNumber: (i % 15) + 1,
              discNumber: (i % 3) + 1,
              duration: 120000 + (i * 137),
              filePath: '/storage/emulated/0/Music/alb_${i % 25}/s_$i.mp3',
              fileName: 's_$i.mp3',
              format: i.isEven ? 'MP3' : 'FLAC',
              bitrate: i.isEven ? 320 : 1024,
              sampleRate: i.isEven ? 44100 : 96000,
              fileSize: 4000000 + i * 1024,
              artworkPath: i % 3 == 0 ? '/cache/art_${i % 25}.jpg' : null,
              dateAdded: _utcSec(2025, 1, 1, 0, 0, 0).add(Duration(seconds: i * 60)),
              lastPlayed: i % 4 == 0
                  ? _utcSec(2026, 1, 1, 12, 0, 0).add(Duration(seconds: i * 10))
                  : null,
              playCount: i % 30,
              isFavorite: i % 7 == 0,
            );
            if (sampledSongIndices.contains(i)) {
              expectedSamples[song.id] = song;
            }
            songStmt.execute([
              song.id,
              song.title,
              song.artist,
              song.album,
              song.albumArtist,
              song.genre,
              song.year,
              song.trackNumber,
              song.discNumber,
              song.duration,
              song.filePath,
              song.fileName,
              song.format,
              song.bitrate,
              song.sampleRate,
              song.fileSize,
              song.artworkPath,
              _toUnixSec(song.dateAdded),
              song.lastPlayed == null ? null : _toUnixSec(song.lastPlayed!),
              song.playCount,
              song.isFavorite ? 1 : 0,
            ]);
          }
          songStmt.close();

          final plStmt = raw.prepare(
            'INSERT INTO playlists (id, name, description, cover, created_at) VALUES (?, ?, ?, ?, ?);',
          );
          final peStmt = raw.prepare(
            'INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES (?, ?, ?);',
          );
          for (var pl = 0; pl < playlistCount; pl++) {
            final plId = 'pl_$pl';
            plStmt.execute([
              plId,
              'Playlist $pl',
              'Desc $pl',
              pl.isEven ? '/cover/$pl.jpg' : null,
              _toUnixSec(_utcSec(2025, 6, 1, pl, 0, 0)),
            ]);
            for (var pos = 0; pos < entriesPerPlaylist; pos++) {
              final songIdx = (pl * 73 + pos) % songCount;
              peStmt.execute([
                plId,
                's_${songIdx.toString().padLeft(4, '0')}',
                pos,
              ]);
            }
          }
          plStmt.close();
          peStmt.close();

          final histStmt = raw.prepare(
            'INSERT INTO recently_played_history (id, song_id, played_at) VALUES (?, ?, ?);',
          );
          for (var h = 0; h < historyCount; h++) {
            histStmt.execute([
              h + 1,
              's_${(h % songCount).toString().padLeft(4, '0')}',
              _toUnixSec(_utcSec(2026, 1, 1, 0, 0, 0).add(Duration(seconds: h * 90))),
            ]);
          }
          histStmt.close();

          final posStmt = raw.prepare(
            'INSERT INTO playback_positions (song_id, position_ms, last_updated) VALUES (?, ?, ?);',
          );
          for (var idx = 0; idx < positionCount; idx++) {
            posStmt.execute([
              's_${(idx * 5).toString().padLeft(4, '0')}',
              10000 + idx * 500,
              _toUnixSec(_utcSec(2026, 2, 1, 0, 0, 0).add(Duration(seconds: idx * 30))),
            ]);
          }
          posStmt.close();
          raw.execute('COMMIT;');
        } finally {
          raw.close();
        }

        final sw = Stopwatch()..start();
        final db = AppDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(() async {
          await db.close();
        });
        await _assertV3SchemaAndPragmas(db);
        sw.stop();

        debugPrint(
          '[BENCHMARK] migration_v2_to_v3_1k: elapsedMs=${sw.elapsedMilliseconds} '
          'songs=$songCount playlists=$playlistCount entries=${playlistCount * entriesPerPlaylist} '
          'history=$historyCount positions=$positionCount',
        );

        final songRepo = SongRepository(db);
        final playlistRepo = PlaylistRepository(db);
        final historyRepo = HistoryRepository(db);
        final posRepo = PlaybackPositionRepository(db);

        expect(await songRepo.getSongCount(), songCount);
        expect((await playlistRepo.getAllPlaylists()).length, playlistCount);
        expect(
          (await db.select(db.playlistEntries).get()).length,
          playlistCount * entriesPerPlaylist,
        );
        expect(await historyRepo.getHistoryCount(), historyCount);
        expect((await posRepo.getAllPositions()).length, positionCount);

        // Sampled field-by-field fidelity
        for (final entry in expectedSamples.entries) {
          final actual = await songRepo.getSongById(entry.key);
          expect(actual, isNotNull);
          _expectSongFieldsEqual(actual!, entry.value);
        }

        // Verify sampled playlist order, history row, and playback position
        final pl5 = await playlistRepo.getPlaylistWithSongs('pl_5');
        expect(pl5, isNotNull);
        expect(pl5!.name, 'Playlist 5');
        expect(pl5.songs, hasLength(entriesPerPlaylist));
        expect(pl5.songs.first.id, 's_0365');
        expect(pl5.songs.last.id, 's_0404');

        final hist250 = await (db.select(db.recentlyPlayedHistory)
              ..where((h) => h.id.equals(250)))
            .getSingle();
        expect(hist250.songId, 's_0249');
        expect(
          _toUnixSec(hist250.playedAt),
          _toUnixSec(_utcSec(2026, 1, 1, 0, 0, 0).add(const Duration(seconds: 249 * 90))),
        );

        expect(await posRepo.getPosition('s_0500'), 10000 + 100 * 500);
      },
    );

    test(
      'migrates v2 -> v3 with orphan records: purges all orphans, preserves 100% of valid rows, passes PRAGMA foreign_key_check',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'orphans_v2_to_v3.sqlite'));

        final validSong1 = _makeSong('valid_1', title: 'Valid One', isFavorite: true);
        final validSong2 = _makeSong('valid_2', title: 'Valid Two', playCount: 9);

        final raw = _createLegacySqliteFile(dbFile, schemaVersion: 2);
        try {
          _insertLegacySong(raw, validSong1);
          _insertLegacySong(raw, validSong2);
          raw.execute(
            "INSERT INTO playlists (id, name, description, cover, created_at) VALUES ('pl_valid', 'Keep Me', 'Valid', NULL, ?);",
            [_toUnixSec(_utcSec(2025, 7, 1))],
          );

          // Valid + orphan playlist_entries
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('pl_valid', 'valid_1', 0);",
          );
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('pl_valid', 'valid_2', 1);",
          );
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('pl_ghost', 'valid_1', 0);",
          );
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('pl_valid', 'song_ghost', 2);",
          );
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('pl_ghost', 'song_ghost', 0);",
          );

          // Valid + orphan recently_played_history
          raw.execute(
            "INSERT INTO recently_played_history (id, song_id, played_at) VALUES (1, 'valid_1', ?);",
            [_toUnixSec(_utcSec(2025, 8, 1, 10, 0, 0))],
          );
          raw.execute(
            "INSERT INTO recently_played_history (id, song_id, played_at) VALUES (2, 'song_ghost', ?);",
            [_toUnixSec(_utcSec(2025, 8, 1, 11, 0, 0))],
          );
          raw.execute(
            "INSERT INTO recently_played_history (id, song_id, played_at) VALUES (3, 'valid_2', ?);",
            [_toUnixSec(_utcSec(2025, 8, 1, 12, 0, 0))],
          );

          // Valid + orphan playback_positions
          raw.execute(
            "INSERT INTO playback_positions (song_id, position_ms, last_updated) VALUES ('valid_1', 33000, ?);",
            [_toUnixSec(_utcSec(2025, 8, 2, 9, 0, 0))],
          );
          raw.execute(
            "INSERT INTO playback_positions (song_id, position_ms, last_updated) VALUES ('song_ghost', 99000, ?);",
            [_toUnixSec(_utcSec(2025, 8, 2, 9, 5, 0))],
          );
        } finally {
          raw.close();
        }

        final db = AppDatabase.forTesting(NativeDatabase(dbFile));
        addTearDown(() async {
          await db.close();
        });

        await _assertV3SchemaAndPragmas(db);

        final entries = await (db.select(db.playlistEntries)
              ..orderBy([(e) => OrderingTerm.asc(e.position)]))
            .get();
        expect(entries, hasLength(2));
        expect(entries.map((e) => (e.playlistId, e.songId, e.position)), [
          ('pl_valid', 'valid_1', 0),
          ('pl_valid', 'valid_2', 1),
        ]);

        final hist = await (db.select(db.recentlyPlayedHistory)
              ..orderBy([(h) => OrderingTerm.asc(h.id)]))
            .get();
        expect(hist, hasLength(2));
        expect(hist.map((h) => (h.id, h.songId)), [
          (1, 'valid_1'),
          (3, 'valid_2'),
        ]);

        final positions = await db.select(db.playbackPositions).get();
        expect(positions, hasLength(1));
        expect(positions.single.songId, 'valid_1');
        expect(positions.single.positionMs, 33000);

        final songRepo = SongRepository(db);
        _expectSongFieldsEqual((await songRepo.getSongById('valid_1'))!, validSong1);
        _expectSongFieldsEqual((await songRepo.getSongById('valid_2'))!, validSong2);
      },
    );

    test(
      'P2-14(C) probe: verifies SQLite PRAGMA foreign_keys behavior inside vs outside transaction and during Drift onUpgrade',
      () async {
        final tempDir = createTempDbDir();

        // Part A: Demonstrate SQLite's fundamental rule: PRAGMA foreign_keys is a
        // silent no-op INSIDE an active transaction, and only mutates state OUTSIDE.
        final probeFile = File(p.join(tempDir.path, 'fk_pragma_probe.sqlite'));
        final raw = raw_sqlite.sqlite3.open(probeFile.path);
        try {
          // Default on fresh SQLite connection is OFF (0)
          expect(raw.select('PRAGMA foreign_keys;').single['foreign_keys'], 0);

          raw.execute('PRAGMA foreign_keys = ON;');
          expect(raw.select('PRAGMA foreign_keys;').single['foreign_keys'], 1);

          // Inside a transaction, PRAGMA foreign_keys = OFF is a SQLite NO-OP!
          raw.execute('BEGIN IMMEDIATE;');
          raw.execute('PRAGMA foreign_keys = OFF;');
          final fkInsideTx =
              raw.select('PRAGMA foreign_keys;').single['foreign_keys'];
          expect(
            fkInsideTx,
            1,
            reason:
                'SQLite silently ignores PRAGMA foreign_keys = OFF inside a transaction',
          );
          raw.execute('COMMIT;');

          // Outside a transaction, PRAGMA foreign_keys = OFF takes effect.
          raw.execute('PRAGMA foreign_keys = OFF;');
          expect(raw.select('PRAGMA foreign_keys;').single['foreign_keys'], 0);
        } finally {
          raw.close();
        }

        // Part B: Probe Drift's actual AppDatabase v2 -> v3 upgrade when
        // NativeDatabase.setup pre-enables PRAGMA foreign_keys = ON on connection open.
        final upgradeFile =
            File(p.join(tempDir.path, 'fk_upgrade_probe.sqlite'));
        final legacy = _createLegacySqliteFile(upgradeFile, schemaVersion: 2);
        try {
          _insertLegacySong(legacy, _makeSong('fk_s1'));
          legacy.execute(
            "INSERT INTO playlists (id, name, description, cover, created_at) VALUES ('fk_pl1', 'FK Test', '', NULL, ?);",
            [_toUnixSec(_utcSec(2025, 1, 1))],
          );
          legacy.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('fk_pl1', 'fk_s1', 0);",
          );
        } finally {
          legacy.close();
        }

        var fkAtConnectionSetup = -1;
        final db = AppDatabase.forTesting(
          NativeDatabase(
            upgradeFile,
            setup: (nativeDb) {
              nativeDb.execute('PRAGMA foreign_keys = ON;');
              fkAtConnectionSetup = nativeDb
                  .select('PRAGMA foreign_keys;')
                  .single['foreign_keys'] as int;
            },
          ),
        );
        addTearDown(() async {
          await db.close();
        });

        await _assertV3SchemaAndPragmas(db);
        expect(fkAtConnectionSetup, 1);

        // Verify parent & child rows survived intact and FK enforcement is ON after upgrade
        final entries = await db.select(db.playlistEntries).get();
        expect(entries, hasLength(1));
        expect(entries.single.songId, 'fk_s1');
      },
    );

    test(
      'failed mid-upgrade migration rolls back atomically with zero half-migrated state',
      () async {
        final tempDir = createTempDbDir();
        final dbFile = File(p.join(tempDir.path, 'failed_migration_v2.sqlite'));

        // Build a v2 DB where step 1 (playlist_entries) & step 2
        // (recently_played_history) succeed, but step 3 (playback_positions)
        // throws due to missing `last_updated` column.
        final raw = _createLegacySqliteFile(
          dbFile,
          schemaVersion: 2,
          omitPlaybackPositionsLastUpdated: true,
        );
        try {
          _insertLegacySong(raw, _makeSong('rb_song'));
          raw.execute(
            "INSERT INTO playlists (id, name, description, cover, created_at) VALUES ('rb_pl', 'Rollback PL', '', NULL, ?);",
            [_toUnixSec(_utcSec(2025, 5, 1))],
          );
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('rb_pl', 'rb_song', 0);",
          );
          // Seed an orphan row so we can detect whether step 1's DELETE rolled back.
          raw.execute(
            "INSERT INTO playlist_entries (playlist_id, song_id, position) VALUES ('rb_pl', 'orphan_before_fail', 1);",
          );
          raw.execute(
            "INSERT INTO recently_played_history (id, song_id, played_at) VALUES (7, 'rb_song', ?);",
            [_toUnixSec(_utcSec(2025, 5, 2))],
          );
          raw.execute(
            "INSERT INTO playback_positions (song_id, position_ms) VALUES ('rb_song', 15000);",
          );
        } finally {
          raw.close();
        }

        final db = AppDatabase.forTesting(NativeDatabase(dbFile));
        Object? caughtError;
        try {
          await db.customSelect('SELECT 1;').get();
        } catch (e) {
          caughtError = e;
        } finally {
          try {
            await db.close();
          } catch (_) {}
        }

        expect(
          caughtError,
          isNotNull,
          reason: 'Broken legacy playback_positions table must fail onUpgrade',
        );

        // Inspect raw SQLite file after failed upgrade to verify atomic rollback
        final inspect = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          final version =
              inspect.select('PRAGMA user_version;').single['user_version']
                  as int;
          final tables = inspect
              .select(
                "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%';",
              )
              .map((r) => r['name'] as String)
              .toSet();
          final peFks =
              inspect.select("PRAGMA foreign_key_list('playlist_entries');");
          final histFks = inspect
              .select("PRAGMA foreign_key_list('recently_played_history');");
          final entryCount = inspect
              .select('SELECT COUNT(*) AS c FROM playlist_entries;')
              .single['c'] as int;

          debugPrint(
            '[MIGRATION_ROLLBACK_PROBE] user_version=$version tables=$tables '
            'playlist_entries_fks=${peFks.length} history_fks=${histFks.length} '
            'playlist_entries_rows=$entryCount error=$caughtError',
          );

          expect(version, 2, reason: 'user_version must remain at v2 after failure');
          expect(
            tables,
            equals(_expectedTables),
            reason:
                'No leftover *_new temp tables may remain after a failed migration',
          );
          expect(
            peFks,
            isEmpty,
            reason:
                'playlist_entries must roll back to pre-migration v2 schema (no half-migrated CASCADE)',
          );
          expect(
            histFks,
            isEmpty,
            reason:
                'recently_played_history must roll back to pre-migration v2 schema',
          );
          expect(
            entryCount,
            2,
            reason:
                'Pre-migration playlist_entries rows must remain intact when upgrade fails',
          );
        } finally {
          inspect.close();
        }
      },
    );

    test(
      'corrupted/truncated DB copy surfaces a clean SQLite error without touching the intact original backup',
      () async {
        final tempDir = createTempDbDir();
        final intactFile = File(p.join(tempDir.path, 'intact_original.sqlite'));
        final corruptFile = File(p.join(tempDir.path, 'corrupt_copy.sqlite'));

        // Create and populate a healthy file-backed v3 DB
        final originalDb = AppDatabase.forTesting(NativeDatabase(intactFile));
        final repo = SongRepository(originalDb);
        await repo.upsertSongs([
          _makeSong('keep_1', title: 'Intact Track 1'),
          _makeSong('keep_2', title: 'Intact Track 2'),
        ]);
        await originalDb.close();

        // Make a corrupted copy (overwrite header & truncate mid-page)
        final bytes = intactFile.readAsBytesSync();
        expect(bytes.length, greaterThan(512));
        final corruptedBytes = List<int>.from(bytes.take(bytes.length ~/ 3));
        for (var i = 0; i < 64 && i < corruptedBytes.length; i++) {
          corruptedBytes[i] = 0xFF;
        }
        corruptFile.writeAsBytesSync(corruptedBytes, flush: true);

        // Attempt to open corrupted copy through AppDatabase
        final brokenDb = AppDatabase.forTesting(NativeDatabase(corruptFile));
        Object? corruptError;
        try {
          await SongRepository(brokenDb).getAllSongs();
        } catch (e) {
          corruptError = e;
        } finally {
          try {
            await brokenDb.close();
          } catch (_) {}
        }
        expect(
          corruptError,
          isNotNull,
          reason:
              'Corrupted SQLite file must surface an exception instead of silent empty data',
        );

        // Original intact DB copy must still reopen cleanly with all rows preserved
        final verifyDb = AppDatabase.forTesting(NativeDatabase(intactFile));
        addTearDown(() async {
          await verifyDb.close();
        });
        final verifiedSongs = await SongRepository(verifyDb).getAllSongs();
        expect(verifiedSongs.map((s) => s.id).toSet(), {'keep_1', 'keep_2'});
      },
    );
  });

  // ===========================================================================
  // GROUP 3: Data Integrity Tests (file-backed SQLite)
  // ===========================================================================
  group('3. Data Integrity Tests (file-backed SQLite)', () {
    late Directory tempDir;
    late File dbFile;
    late AppDatabase db;
    late SongRepository songRepo;
    late PlaylistRepository playlistRepo;
    late FavoritesRepository favoritesRepo;
    late HistoryRepository historyRepo;
    late PlaybackPositionRepository posRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tempDir = Directory.systemTemp.createTempSync('paws_phase13_db_');
      dbFile = File(p.join(tempDir.path, 'integrity.sqlite'));
      db = AppDatabase.forTesting(NativeDatabase(dbFile));
      songRepo = SongRepository(db);
      playlistRepo = PlaylistRepository(db);
      favoritesRepo = FavoritesRepository(db);
      historyRepo = HistoryRepository(db);
      posRepo = PlaybackPositionRepository(db);
    });

    tearDown(() async {
      AudioPlayerService.instance.queueSongHydrator = null;
      await AudioPlayerService.instance.clearQueue();
      await db.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'FK constraints & ON DELETE CASCADE enforce referential integrity across all child tables',
      () async {
        await songRepo.upsertSongs([
          _makeSong('s1'),
          _makeSong('s2'),
        ]);
        final pl1 = await playlistRepo.createPlaylist(name: 'PL One');
        final pl2 = await playlistRepo.createPlaylist(name: 'PL Two');
        await playlistRepo.addSongToPlaylist(pl1, 's1');
        await playlistRepo.addSongToPlaylist(pl1, 's2');
        await playlistRepo.addSongToPlaylist(pl2, 's1');
        await historyRepo.recordPlayedSong('s1');
        await historyRepo.recordPlayedSong('s2');
        await posRepo.savePosition('s1', 42000);
        await posRepo.savePosition('s2', 88000);

        // 1. Deleting song s1 cascades to playlist_entries, recently_played_history, playback_positions
        await songRepo.deleteSong('s1');
        expect(
          await (db.select(db.playlistEntries)
                ..where((e) => e.songId.equals('s1')))
              .get(),
          isEmpty,
        );
        expect(
          await (db.select(db.recentlyPlayedHistory)
                ..where((h) => h.songId.equals('s1')))
              .get(),
          isEmpty,
        );
        expect(await posRepo.getPosition('s1'), isNull);

        // s2 data remains intact
        expect(await playlistRepo.getPlaylistSongCount(pl1), 1);
        expect(await historyRepo.getHistoryCount(), 1);
        expect(await posRepo.getPosition('s2'), 88000);

        // 2. Direct DELETE on playlists triggers DB-level ON DELETE CASCADE on playlist_entries
        await (db.delete(db.playlists)..where((p) => p.id.equals(pl1))).go();
        expect(
          await (db.select(db.playlistEntries)
                ..where((e) => e.playlistId.equals(pl1)))
              .get(),
          isEmpty,
        );
        // Song s2 itself is NOT deleted when playlist is deleted
        expect(await songRepo.getSongById('s2'), isNotNull);

        // 3. Direct inserts with nonexistent foreign keys MUST throw SqliteException
        await expectLater(
          () => db.into(db.playlistEntries).insert(
                const PlaylistEntriesCompanion(
                  playlistId: Value('no_such_pl'),
                  songId: Value('s2'),
                  position: Value(0),
                ),
              ),
          throwsA(isA<raw_sqlite.SqliteException>()),
        );
        await expectLater(
          () => db.into(db.playlistEntries).insert(
                PlaylistEntriesCompanion(
                  playlistId: Value(pl2),
                  songId: const Value('no_such_song'),
                  position: const Value(0),
                ),
              ),
          throwsA(isA<raw_sqlite.SqliteException>()),
        );
        await expectLater(
          () => db.into(db.recentlyPlayedHistory).insert(
                const RecentlyPlayedHistoryCompanion(
                  songId: Value('no_such_song'),
                ),
              ),
          throwsA(isA<raw_sqlite.SqliteException>()),
        );
        await expectLater(
          () => db.into(db.playbackPositions).insert(
                const PlaybackPositionsCompanion(
                  songId: Value('no_such_song'),
                  positionMs: Value(1000),
                ),
              ),
          throwsA(isA<raw_sqlite.SqliteException>()),
        );

        // Defensive repository guards silently skip unknown songs without creating orphans
        await historyRepo.recordPlayedSong('no_such_song');
        await posRepo.savePosition('no_such_song', 5000);
        expect(await historyRepo.getHistoryCount(), 1);
        expect(await posRepo.getPosition('no_such_song'), isNull);

        expect(
          await db.customSelect('PRAGMA foreign_key_check;').get(),
          isEmpty,
        );
      },
    );

    test(
      'duplicate song.id, duplicate (playlist_id, song_id), and duplicate playback_positions.song_id produce zero duplicate rows',
      () async {
        // Duplicate song.id inside a single batch and across repeated upserts
        await songRepo.upsertSongs([
          _makeSong('dup_s', title: 'First Title', bitrate: 192),
          _makeSong('dup_s', title: 'Second Title', bitrate: 320),
        ]);
        expect(await songRepo.getSongCount(), 1);

        await songRepo.toggleFavorite('dup_s', true);
        await songRepo.upsertSongs([
          _makeSong('dup_s', title: 'Unknown Title', bitrate: 256, isFavorite: false),
        ]);
        expect(await songRepo.getSongCount(), 1);
        final persisted = (await songRepo.getSongById('dup_s'))!;
        expect(persisted.title, 'Second Title');
        expect(persisted.isFavorite, isTrue);

        // Duplicate (playlist_id, song_id) via PlaylistRepository
        final plId = await playlistRepo.createPlaylist(name: 'No Dupes');
        await playlistRepo.addSongToPlaylist(plId, 'dup_s');
        await playlistRepo.addSongToPlaylist(plId, 'dup_s');
        expect(await playlistRepo.getPlaylistSongCount(plId), 1);

        // Direct duplicate PK insert into playlist_entries throws SqliteException
        await expectLater(
          () => db.into(db.playlistEntries).insert(
                PlaylistEntriesCompanion(
                  playlistId: Value(plId),
                  songId: const Value('dup_s'),
                  position: const Value(99),
                ),
              ),
          throwsA(isA<raw_sqlite.SqliteException>()),
        );

        // Duplicate playback_positions.song_id upserts in place
        await posRepo.savePosition('dup_s', 12000);
        await posRepo.savePosition('dup_s', 34000);
        await posRepo.savePosition('dup_s', 56000);
        final allPosRows = await db.select(db.playbackPositions).get();
        expect(allPosRows, hasLength(1));
        expect(allPosRows.single.positionMs, 56000);
      },
    );

    test(
      'playlist ordering: first->last, last->first, middle->middle, rapid consecutive reorders, and middle removal maintain unique contiguous 0..N-1 positions',
      () async {
        final songs = [for (var i = 0; i < 6; i++) _makeSong('o$i')];
        await songRepo.upsertSongs(songs);
        final plId = await playlistRepo.createPlaylist(name: 'Ordered Mix');
        for (final s in songs) {
          await playlistRepo.addSongToPlaylist(plId, s.id);
        }

        Future<void> expectOrderAndContiguous(
          List<String> expectedIds,
          String step,
        ) async {
          final loaded = await playlistRepo.getPlaylistWithSongs(plId);
          expect(
            loaded!.songs.map((s) => s.id).toList(),
            expectedIds,
            reason: '$step: loaded song order mismatch',
          );
          final rawEntries = await (db.select(db.playlistEntries)
                ..where((e) => e.playlistId.equals(plId))
                ..orderBy([(e) => OrderingTerm.asc(e.position)]))
              .get();
          expect(
            rawEntries.map((e) => e.songId).toList(),
            expectedIds,
            reason: '$step: raw entry order mismatch',
          );
          final positions = rawEntries.map((e) => e.position).toList();
          expect(
            positions.toSet().length,
            positions.length,
            reason: '$step: duplicate positions detected: $positions',
          );
          expect(
            positions,
            List<int>.generate(expectedIds.length, (i) => i),
            reason: '$step: positions are not contiguous 0..N-1: $positions',
          );
        }

        await expectOrderAndContiguous(['o0', 'o1', 'o2', 'o3', 'o4', 'o5'], 'initial');

        // Move first -> last
        await playlistRepo.reorderPlaylistSong(plId, 'o0', 5);
        await expectOrderAndContiguous(['o1', 'o2', 'o3', 'o4', 'o5', 'o0'], 'first->last');

        // Move last -> first
        await playlistRepo.reorderPlaylistSong(plId, 'o0', 0);
        await expectOrderAndContiguous(['o0', 'o1', 'o2', 'o3', 'o4', 'o5'], 'last->first');

        // Move middle -> middle (forward and backward)
        await playlistRepo.reorderPlaylistSong(plId, 'o1', 4);
        await expectOrderAndContiguous(['o0', 'o2', 'o3', 'o4', 'o1', 'o5'], 'middle->middle fwd');

        await playlistRepo.reorderPlaylistSong(plId, 'o4', 1);
        await expectOrderAndContiguous(['o0', 'o4', 'o2', 'o3', 'o1', 'o5'], 'middle->middle bwd');

        // Rapid consecutive reorders
        final rapidMoves = [
          ('o5', 0),
          ('o2', 5),
          ('o0', 3),
          ('o1', 1),
          ('o3', 4),
          ('o4', 2),
          ('o5', 5),
          ('o2', 0),
        ];
        final simulated = ['o0', 'o4', 'o2', 'o3', 'o1', 'o5'];
        for (final (id, target) in rapidMoves) {
          final oldIdx = simulated.indexOf(id);
          simulated.removeAt(oldIdx);
          simulated.insert(target.clamp(0, simulated.length), id);
          await playlistRepo.reorderPlaylistSong(plId, id, target);
        }
        await expectOrderAndContiguous(simulated, 'rapid consecutive reorders');

        // Remove middle song
        final middleId = simulated[2];
        simulated.removeAt(2);
        await playlistRepo.removeSongFromPlaylist(plId, middleId);
        await expectOrderAndContiguous(simulated, 'after removing middle song');

        // Remove multiple non-adjacent songs via removeSongFromPlaylistByIds
        final batchRemoveIds = [simulated[0], simulated[2]];
        simulated.removeWhere(batchRemoveIds.contains);
        await playlistRepo.removeSongFromPlaylistByIds(plId, batchRemoveIds);
        await expectOrderAndContiguous(
          simulated,
          'after removeSongFromPlaylistByIds',
        );
      },
    );

    test(
      'queue persistence and playback position survive DB close + reopen',
      () async {
        final songs = [
          for (var i = 0; i < 5; i++)
            _makeSong('q_persist_$i', title: 'Queue Song $i'),
        ];
        await songRepo.upsertSongs(songs);
        await posRepo.savePosition('q_persist_2', 47250);

        final player = AudioPlayerService.instance;
        await player.ensureInitialized();
        await player.applyPlaybackSettings(
          rememberQueue: true,
          resumePlayback: true,
        );
        player.queueSongHydrator = (ids) async {
          final fetched = await songRepo.getSongsByIds(ids);
          return {for (final s in fetched) s.id: s};
        };

        await player.setQueue(songs, startIndex: 2);
        await player.seek(const Duration(milliseconds: 47250));
        await player.flushPendingQueueSaveForTest();

        // Snapshot persisted SharedPreferences keys before simulating cold restart
        final prefsBefore = await SharedPreferences.getInstance();
        final savedQueueJson = prefsBefore.getString('player_saved_queue');
        final savedIndex = prefsBefore.getInt('player_saved_index');
        final savedPosMs = prefsBefore.getInt('player_saved_position_ms');
        expect(savedQueueJson, isNotNull);
        expect(savedIndex, 2);
        expect(savedPosMs, 47250);

        // Close DB #1 and clear in-memory player state
        await db.close();
        await player.clearQueue();

        // Reopen fresh AppDatabase DB #2 against the SAME file-backed SQLite DB
        db = AppDatabase.forTesting(NativeDatabase(dbFile));
        songRepo = SongRepository(db);
        playlistRepo = PlaylistRepository(db);
        favoritesRepo = FavoritesRepository(db);
        historyRepo = HistoryRepository(db);
        posRepo = PlaybackPositionRepository(db);

        // Re-hydrate SharedPreferences snapshot + wire hydrator to reopened DB #2
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedQueueJson!,
          'player_saved_index': savedIndex!,
          'player_saved_position_ms': savedPosMs!,
        });
        final prefsAfter = await SharedPreferences.getInstance();
        player.queueSongHydrator = (ids) async {
          final fetched = await songRepo.getSongsByIds(ids);
          return {for (final s in fetched) s.id: s};
        };

        await player.restoreQueueStateForTest(prefsAfter);

        expect(
          player.currentState.queue.map((s) => s.id).toList(),
          ['q_persist_0', 'q_persist_1', 'q_persist_2', 'q_persist_3', 'q_persist_4'],
        );
        expect(player.currentState.currentIndex, 2);
        expect(player.currentState.currentSong?.id, 'q_persist_2');
        expect(player.currentState.position.inMilliseconds, 47250);
        expect(await posRepo.getPosition('q_persist_2'), 47250);
      },
    );

    test(
      'metadata, playCount, favorite, and upsert updates never trigger unintended ON DELETE CASCADE on child tables',
      () async {
        final keepSong = _makeSong(
          'meta_keep',
          title: 'Original Title',
          artist: 'Original Artist',
          album: 'Original Album',
          playCount: 3,
          isFavorite: false,
        );
        final controlSong = _makeSong('replace_control', title: 'Control');
        await songRepo.upsertSongs([keepSong, controlSong]);

        final pl1 = await playlistRepo.createPlaylist(name: 'Cascade Guard 1');
        final pl2 = await playlistRepo.createPlaylist(name: 'Cascade Guard 2');
        await playlistRepo.addSongToPlaylist(pl1, 'meta_keep');
        await playlistRepo.addSongToPlaylist(pl2, 'meta_keep');
        await playlistRepo.addSongToPlaylist(pl1, 'replace_control');

        await historyRepo.recordPlayedSong(
          'meta_keep',
          playedAt: _utcSec(2026, 1, 10, 10, 0, 0),
        );
        await historyRepo.recordPlayedSong(
          'meta_keep',
          playedAt: _utcSec(2026, 1, 10, 11, 0, 0),
        );
        await historyRepo.recordPlayedSong(
          'replace_control',
          playedAt: _utcSec(2026, 1, 10, 12, 0, 0),
        );

        await posRepo.savePosition('meta_keep', 65432);
        await posRepo.savePosition('replace_control', 12345);

        Future<void> assertChildrenIntact({
          required int expectedHistoryCount,
          required String afterStep,
        }) async {
          final entries = await (db.select(db.playlistEntries)
                ..where((e) => e.songId.equals('meta_keep')))
              .get();
          expect(
            entries.map((e) => e.playlistId).toSet(),
            {pl1, pl2},
            reason: '$afterStep dropped playlist_entries via cascade!',
          );
          final hist = await (db.select(db.recentlyPlayedHistory)
                ..where((h) => h.songId.equals('meta_keep')))
              .get();
          expect(
            hist,
            hasLength(expectedHistoryCount),
            reason: '$afterStep dropped recently_played_history via cascade!',
          );
          expect(
            await posRepo.getPosition('meta_keep'),
            65432,
            reason: '$afterStep dropped playback_positions via cascade!',
          );
        }

        // 1. SongRepository.upsertSongs on existing song ID
        await songRepo.upsertSongs([
          keepSong.copyWith(
            filePath: '/storage/emulated/0/Music/moved_meta_keep.flac',
            duration: 222000,
            bitrate: 1411,
          ),
        ]);
        await assertChildrenIntact(
          expectedHistoryCount: 2,
          afterStep: 'upsertSongs',
        );

        // 2. SongRepository.updateSongMetadata
        await songRepo.updateSongMetadata(
          id: 'meta_keep',
          title: 'Edited Title',
          artist: 'Edited Artist',
          album: 'Edited Album',
          albumArtist: 'Edited AA',
          genre: 'Jazz',
          year: 2026,
          trackNumber: 9,
          discNumber: 2,
          artworkPath: '/cache/new_art.jpg',
        );
        await assertChildrenIntact(
          expectedHistoryCount: 2,
          afterStep: 'updateSongMetadata',
        );

        // 3. SongRepository.updateSongDuration
        await songRepo.updateSongDuration('meta_keep', 250000);
        await assertChildrenIntact(
          expectedHistoryCount: 2,
          afterStep: 'updateSongDuration',
        );

        // 4. SongRepository.toggleFavorite & FavoritesRepository.toggleFavorite
        await songRepo.toggleFavorite('meta_keep', true);
        await favoritesRepo.toggleFavorite('meta_keep');
        await favoritesRepo.setFavorite('meta_keep', true);
        await assertChildrenIntact(
          expectedHistoryCount: 2,
          afterStep: 'toggleFavorite/setFavorite',
        );

        // 5. HistoryRepository.recordPlayedSong + playCount increment
        await historyRepo.recordPlayedSong(
          'meta_keep',
          playedAt: _utcSec(2026, 1, 11, 8, 0, 0),
        );
        await (db.update(db.musicSongs)..where((t) => t.id.equals('meta_keep')))
            .write(const MusicSongsCompanion(playCount: Value(4)));
        await assertChildrenIntact(
          expectedHistoryCount: 3,
          afterStep: 'recordPlayedSong + playCount update',
        );

        // Verify updated fields actually persisted
        final updated = (await songRepo.getSongById('meta_keep'))!;
        expect(updated.title, 'Edited Title');
        expect(updated.duration, 250000);
        expect(updated.playCount, 4);
        expect(updated.isFavorite, isTrue);

        // Negative control: confirm raw SQL INSERT OR REPLACE *does* trigger
        // ON DELETE CASCADE under PRAGMA foreign_keys = ON, proving this test
        // would catch any regression back to INSERT OR REPLACE.
        await db.customStatement(
          "INSERT OR REPLACE INTO music_songs (id, title, file_path, file_name) "
          "VALUES ('replace_control', 'Replaced', '/storage/emulated/0/Music/replace_control.flac', 'replace_control.flac');",
        );
        expect(
          await (db.select(db.playlistEntries)
                ..where((e) => e.songId.equals('replace_control')))
              .get(),
          isEmpty,
        );
        expect(
          await (db.select(db.recentlyPlayedHistory)
                ..where((h) => h.songId.equals('replace_control')))
              .get(),
          isEmpty,
        );
        expect(await posRepo.getPosition('replace_control'), isNull);
      },
    );

    test(
      'WAL concurrency, busy_timeout cooperation, and throwing transaction rollback',
      () async {
        // Seed base songs and playlists
        final baseSongs = [for (var i = 0; i < 30; i++) _makeSong('c_$i')];
        await songRepo.upsertSongs(baseSongs);
        final plId = await playlistRepo.createPlaylist(name: 'Concurrent PL');

        // Confirm WAL mode & busy_timeout on this file-backed DB
        final journalRow =
            await db.customSelect('PRAGMA journal_mode;').getSingle();
        expect(journalRow.read<String>('journal_mode').toLowerCase(), 'wal');

        // 1. Concurrent async writes across all repositories via Future.wait
        await Future.wait([
          songRepo.upsertSongs([
            for (var i = 30; i < 60; i++) _makeSong('c_$i'),
          ]),
          for (var i = 0; i < 20; i++)
            playlistRepo.addSongToPlaylist(plId, 'c_$i'),
          for (var i = 0; i < 15; i++)
            favoritesRepo.setFavorite('c_$i', true),
          for (var i = 0; i < 15; i++)
            historyRepo.recordPlayedSong('c_$i'),
          for (var i = 0; i < 15; i++)
            posRepo.savePosition('c_$i', (i + 1) * 1000),
        ]);

        expect(await songRepo.getSongCount(), 60);
        expect(await playlistRepo.getPlaylistSongCount(plId), 20);
        expect(await favoritesRepo.getFavoritesCount(), 15);
        expect(await historyRepo.getHistoryCount(), 15);
        expect((await posRepo.getAllPositions()).length, 15);

        // 2. Concurrent second raw SQLite reader connection under WAL mode
        final reader = raw_sqlite.sqlite3.open(dbFile.path);
        try {
          reader.execute('PRAGMA busy_timeout = 5000;');
          final readerCount = reader
              .select('SELECT COUNT(*) AS c FROM music_songs;')
              .single['c'] as int;
          expect(readerCount, 60);

          // Write via Drift while second connection reads under WAL
          await songRepo.upsertSongs([_makeSong('c_60')]);
          final readerCountAfter = reader
              .select('SELECT COUNT(*) AS c FROM music_songs;')
              .single['c'] as int;
          expect(readerCountAfter, 61);
        } finally {
          reader.close();
        }

        // 3. Throwing db.transaction rolls back ALL preceding writes atomically
        final preSongs = await songRepo.getSongCount();
        final prePlaylists = (await playlistRepo.getAllPlaylists()).length;
        final preEntries = (await db.select(db.playlistEntries).get()).length;
        final preHistory = await historyRepo.getHistoryCount();
        final prePositions = (await posRepo.getAllPositions()).length;

        await expectLater(
          () => db.transaction(() async {
            await db.into(db.musicSongs).insert(
                  _makeSong('tx_rollback_song').toCompanion(),
                );
            await db.into(db.playlists).insert(
                  const PlaylistsCompanion(
                    id: Value('tx_rollback_pl'),
                    name: Value('Will Rollback'),
                  ),
                );
            await db.into(db.playlistEntries).insert(
                  const PlaylistEntriesCompanion(
                    playlistId: Value('tx_rollback_pl'),
                    songId: Value('tx_rollback_song'),
                    position: Value(0),
                  ),
                );
            await db.into(db.recentlyPlayedHistory).insert(
                  const RecentlyPlayedHistoryCompanion(
                    songId: Value('tx_rollback_song'),
                  ),
                );
            await db.into(db.playbackPositions).insert(
                  const PlaybackPositionsCompanion(
                    songId: Value('tx_rollback_song'),
                    positionMs: Value(7777),
                  ),
                );
            throw StateError('simulated mid-transaction failure');
          }),
          throwsStateError,
        );

        expect(await songRepo.getSongCount(), preSongs);
        expect((await playlistRepo.getAllPlaylists()).length, prePlaylists);
        expect((await db.select(db.playlistEntries).get()).length, preEntries);
        expect(await historyRepo.getHistoryCount(), preHistory);
        expect((await posRepo.getAllPositions()).length, prePositions);
        expect(await songRepo.getSongById('tx_rollback_song'), isNull);
        expect(
          await db.customSelect('PRAGMA foreign_key_check;').get(),
          isEmpty,
        );
      },
    );
  });

  // ===========================================================================
  // GROUP 4: Performance Benchmarks (temp file-backed SQLite, baseline only)
  // ===========================================================================
  group('4. Performance Benchmarks (temp file-backed SQLite, host Dart VM baseline)', () {
    Future<void> runDatasetBenchmark({
      required String label,
      required int songCount,
      required int playlistCount,
      required int entriesPerPlaylist,
      required int historyCount,
      required int deepOffset,
      required bool benchmarkQueuePersistence,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = createTempDbDir();
      final dbFile = File(p.join(tempDir.path, 'bench_$label.sqlite'));

      final rssBeforeSeed = ProcessInfo.currentRss;
      var db = AppDatabase.forTesting(NativeDatabase(dbFile));
      var closed = false;
      addTearDown(() async {
        AudioPlayerService.instance.queueSongHydrator = null;
        await AudioPlayerService.instance.clearQueue();
        if (!closed) {
          await db.close();
        }
      });

      final songRepo = SongRepository(db);

      final songs = List<Song>.generate(songCount, (i) {
        final padded = i.toString().padLeft(4, '0');
        final isNeedle = i % 100 == 0;
        return _makeSong(
          'b_$padded',
          title: isNeedle ? 'Aurora Needle Track $padded' : 'Library Track $padded',
          artist: isNeedle ? 'Aurora Ensemble ${i % 10}' : 'Artist ${i % 120}',
          album: 'Album ${i % 80}',
          albumArtist: 'AlbumArtist ${i % 80}',
          genre: 'Genre ${i % 12}',
          year: 1995 + (i % 32),
          trackNumber: (i % 16) + 1,
          discNumber: (i % 2) + 1,
          duration: 150000 + (i % 240) * 1000,
          filePath: '/storage/emulated/0/Music/alb_${i % 80}/b_$padded.mp3',
          fileName: 'b_$padded.mp3',
          format: 'MP3',
          bitrate: 320,
          sampleRate: 44100,
          fileSize: 5000000 + (i % 50) * 100000,
          artworkPath: i % 4 == 0 ? '/cache/art_${i % 80}.jpg' : null,
          dateAdded: _utcSec(2025, 1, 1).add(Duration(minutes: i)),
          playCount: i % 40,
          isFavorite: i % 10 == 0,
        );
      });

      final seedWatch = Stopwatch()..start();
      await songRepo.upsertSongs(songs);

      final playlistIds = <String>[];
      await db.transaction(() async {
        for (var pIdx = 0; pIdx < playlistCount; pIdx++) {
          final plId = 'bench_pl_$pIdx';
          playlistIds.add(plId);
          await db.into(db.playlists).insert(
                PlaylistsCompanion(
                  id: Value(plId),
                  name: Value(
                    pIdx == 0 ? 'Aurora Favorites Mix' : 'Bench Playlist $pIdx',
                  ),
                  description: Value('Benchmark playlist #$pIdx'),
                ),
              );
        }
        await db.batch((batch) {
          for (var pIdx = 0; pIdx < playlistCount; pIdx++) {
            final plId = playlistIds[pIdx];
            for (var pos = 0; pos < entriesPerPlaylist; pos++) {
              final songIdx = (pIdx * 37 + pos) % songCount;
              batch.insert(
                db.playlistEntries,
                PlaylistEntriesCompanion(
                  playlistId: Value(plId),
                  songId: Value('b_${songIdx.toString().padLeft(4, '0')}'),
                  position: Value(pos),
                ),
              );
            }
          }
          final basePlayedAt = _utcSec(2026, 12, 1, 12, 0, 0);
          for (var h = 0; h < historyCount; h++) {
            batch.insert(
              db.recentlyPlayedHistory,
              RecentlyPlayedHistoryCompanion(
                songId: Value('b_${(h % songCount).toString().padLeft(4, '0')}'),
                playedAt: Value(
                  basePlayedAt.subtract(Duration(minutes: h * 17)),
                ),
              ),
            );
          }
        });
      });
      seedWatch.stop();

      final rssAfterSeed = ProcessInfo.currentRss;
      await db.close();
      closed = true;
      final fileBytes = dbFile.lengthSync();

      // Measure cold DB reopen + first query
      final openWatch = Stopwatch()..start();
      db = AppDatabase.forTesting(NativeDatabase(dbFile));
      closed = false;
      await db.customSelect('SELECT 1;').get();
      openWatch.stop();

      final reopenedSongs = SongRepository(db);
      final reopenedAlbums = AlbumRepository(db);
      final reopenedArtists = ArtistRepository(db);
      final reopenedPlaylists = PlaylistRepository(db);
      final reopenedHistory = HistoryRepository(db);
      final reopenedSearch = SearchRepository(
        database: db,
        songRepository: reopenedSongs,
        albumRepository: reopenedAlbums,
        artistRepository: reopenedArtists,
        playlistRepository: reopenedPlaylists,
      );

      final allWatch = Stopwatch()..start();
      final allLoaded = await reopenedSongs.getAllSongs();
      allWatch.stop();
      expect(allLoaded, hasLength(songCount));

      final page0Watch = Stopwatch()..start();
      final page0 = await reopenedSongs.getSongsPage(limit: 200, offset: 0);
      page0Watch.stop();
      expect(page0, hasLength(200));

      final pageDeepWatch = Stopwatch()..start();
      final pageDeep =
          await reopenedSongs.getSongsPage(limit: 200, offset: deepOffset);
      pageDeepWatch.stop();
      expect(pageDeep, hasLength(200));

      final searchPageWatch = Stopwatch()..start();
      final searchPage = await reopenedSongs.searchSongsPage(
        query: 'Aurora Needle',
        limit: 50,
        offset: 0,
      );
      searchPageWatch.stop();
      expect(searchPage, isNotEmpty);

      final searchAllWatch = Stopwatch()..start();
      final searchAll = await reopenedSearch.searchAll('Aurora');
      searchAllWatch.stop();
      expect(searchAll.songs, isNotEmpty);
      expect(searchAll.artists, isNotEmpty);
      expect(searchAll.playlists, isNotEmpty);

      final albumsWatch = Stopwatch()..start();
      final albums = await reopenedAlbums.getAlbums();
      albumsWatch.stop();
      expect(albums, isNotEmpty);

      final artistsWatch = Stopwatch()..start();
      final artists = await reopenedArtists.getArtists();
      artistsWatch.stop();
      expect(artists, isNotEmpty);

      final plWatch = Stopwatch()..start();
      final plLoaded =
          await reopenedPlaylists.getPlaylistWithSongs(playlistIds.first);
      plWatch.stop();
      expect(plLoaded, isNotNull);
      expect(plLoaded!.songs, hasLength(entriesPerPlaylist));

      final histInsightsWatch = Stopwatch()..start();
      final insights = await reopenedHistory.getListeningInsights(
        days: 14,
        nowOverride: _utcSec(2026, 12, 1, 18, 0, 0),
      );
      histInsightsWatch.stop();
      expect(insights.activeDaysCount, greaterThan(0));

      int? queueSaveMs;
      int? queueLoadMs;
      int? queuePayloadBytes;
      if (benchmarkQueuePersistence) {
        final player = AudioPlayerService.instance;
        await player.ensureInitialized();
        await player.applyPlaybackSettings(
          rememberQueue: true,
          resumePlayback: true,
        );
        player.queueSongHydrator = (ids) async {
          final hydrated = await reopenedSongs.getSongsByIds(ids);
          return {for (final s in hydrated) s.id: s};
        };

        final saveWatch = Stopwatch()..start();
        await player.setQueue(allLoaded, startIndex: songCount ~/ 2);
        await player.flushPendingQueueSaveForTest();
        saveWatch.stop();
        queueSaveMs = saveWatch.elapsedMilliseconds;

        final prefs = await SharedPreferences.getInstance();
        final rawQueue = prefs.getString('player_saved_queue')!;
        queuePayloadBytes = utf8.encode(rawQueue).length;
        final savedIdx = prefs.getInt('player_saved_index')!;

        await player.clearQueue();
        await prefs.setString('player_saved_queue', rawQueue);
        await prefs.setInt('player_saved_index', savedIdx);

        final loadWatch = Stopwatch()..start();
        await player.restoreQueueStateForTest(prefs);
        loadWatch.stop();
        queueLoadMs = loadWatch.elapsedMilliseconds;

        expect(player.currentState.queue, hasLength(songCount));
        expect(player.currentState.currentIndex, songCount ~/ 2);
      }

      final rssAfterQueries = ProcessInfo.currentRss;

      debugPrint(
        '[BENCHMARK] dataset=$label songs=$songCount playlists=$playlistCount '
        'history=$historyCount dbFileBytes=$fileBytes '
        'seedMs=${seedWatch.elapsedMilliseconds} '
        'dbOpenMs=${openWatch.elapsedMilliseconds} '
        'getAllSongsMs=${allWatch.elapsedMilliseconds} '
        'page0Ms=${page0Watch.elapsedMilliseconds} '
        'pageOffset${deepOffset}Ms=${pageDeepWatch.elapsedMilliseconds} '
        'searchSongsPageMs=${searchPageWatch.elapsedMilliseconds} '
        'searchAllMs=${searchAllWatch.elapsedMilliseconds} '
        'getAlbumsMs=${albumsWatch.elapsedMilliseconds} '
        'getArtistsMs=${artistsWatch.elapsedMilliseconds} '
        'getPlaylistWithSongsMs=${plWatch.elapsedMilliseconds} '
        'listeningInsightsMs=${histInsightsWatch.elapsedMilliseconds} '
        '${benchmarkQueuePersistence ? 'queueSave${songCount}Ms=$queueSaveMs queueLoad${songCount}Ms=$queueLoadMs queuePayloadBytes=$queuePayloadBytes ' : ''}'
        'hostDartVmRssBeforeMB=${(rssBeforeSeed / (1024 * 1024)).toStringAsFixed(2)} '
        'hostDartVmRssAfterSeedMB=${(rssAfterSeed / (1024 * 1024)).toStringAsFixed(2)} '
        'hostDartVmRssAfterQueriesMB=${(rssAfterQueries / (1024 * 1024)).toStringAsFixed(2)} '
        'hostDartVmRssDeltaMB=${((rssAfterQueries - rssBeforeSeed) / (1024 * 1024)).toStringAsFixed(2)} '
        '[HOST_DART_VM_RSS_NOT_ANDROID_RAM]',
      );
    }

    test('baseline benchmark: 1,000 songs (+ 10 playlists, 300 history rows)', () async {
      await runDatasetBenchmark(
        label: '1k',
        songCount: 1000,
        playlistCount: 10,
        entriesPerPlaylist: 50,
        historyCount: 300,
        deepOffset: 800,
        benchmarkQueuePersistence: false,
      );
    });

    test('baseline benchmark: 5,000 songs (+ 25 playlists, 1,000 history rows, 5k queue persistence)', () async {
      await runDatasetBenchmark(
        label: '5k',
        songCount: 5000,
        playlistCount: 25,
        entriesPerPlaylist: 100,
        historyCount: 1000,
        deepOffset: 2000,
        benchmarkQueuePersistence: true,
      );
    });
  });
}
