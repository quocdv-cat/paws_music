import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

class MusicSongs extends Table {
  TextColumn get id => text()();

  TextColumn get title => text()();

  TextColumn get artist => text().withDefault(const Constant('Unknown Artist'))();

  TextColumn get album => text().withDefault(const Constant('Unknown Album'))();

  TextColumn get albumArtist => text().withDefault(const Constant('Unknown Artist'))();

  TextColumn get genre => text().withDefault(const Constant('Unknown Genre'))();

  IntColumn get year => integer().withDefault(const Constant(0))();

  IntColumn get trackNumber => integer().withDefault(const Constant(0))();

  IntColumn get discNumber => integer().withDefault(const Constant(0))();

  IntColumn get duration => integer().withDefault(const Constant(0))();

  TextColumn get filePath => text()();

  TextColumn get fileName => text()();

  TextColumn get format => text().withDefault(const Constant('UNKNOWN'))();

  IntColumn get bitrate => integer().withDefault(const Constant(0))();

  IntColumn get sampleRate => integer().withDefault(const Constant(0))();

  IntColumn get fileSize => integer().withDefault(const Constant(0))();

  TextColumn get artworkPath => text().nullable()();

  DateTimeColumn get dateAdded => dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get lastPlayed => dateTime().nullable()();

  IntColumn get playCount => integer().withDefault(const Constant(0))();

  BoolColumn get isFavorite => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class Playlists extends Table {
  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get description => text().withDefault(const Constant(''))();

  TextColumn get cover => text().nullable()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

class PlaylistEntries extends Table {
  TextColumn get playlistId =>
      text().references(Playlists, #id, onDelete: KeyAction.cascade)();

  TextColumn get songId =>
      text().references(MusicSongs, #id, onDelete: KeyAction.cascade)();

  IntColumn get position => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {playlistId, songId};
}

class RecentlyPlayedHistory extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get songId =>
      text().references(MusicSongs, #id, onDelete: KeyAction.cascade)();

  DateTimeColumn get playedAt => dateTime().withDefault(currentDateAndTime)();
}

class PlaybackPositions extends Table {
  TextColumn get songId =>
      text().references(MusicSongs, #id, onDelete: KeyAction.cascade)();

  IntColumn get positionMs => integer().withDefault(const Constant(0))();

  DateTimeColumn get lastUpdated => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {songId};
}

@DriftDatabase(tables: [
  MusicSongs,
  Playlists,
  PlaylistEntries,
  RecentlyPlayedHistory,
  PlaybackPositions
])
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());
  AppDatabase.forTesting(super.e);

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await _createIndexes();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          if (from < 3) {
            await _migrateFromPreV3ToV4();
          } else if (from < 4) {
            await transaction(() async {
              await _normalizeMetadataTagsV4();
              await _createIndexes();
            });
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON;');
          await customStatement('PRAGMA busy_timeout = 5000;');
          await customStatement('PRAGMA journal_mode = WAL;');
          await customStatement('PRAGMA synchronous = NORMAL;');
        },
      );

  Future<void> _migrateFromPreV3ToV4() async {
    // SQLite ignores PRAGMA foreign_keys inside an active transaction, so
    // toggle it strictly outside the atomic migration transaction.
    await customStatement('PRAGMA foreign_keys = OFF;');
    try {
      await transaction(() async {
        // Purge orphaned rows before adding FK constraints.
        await customStatement(
          'DELETE FROM playlist_entries '
          'WHERE playlist_id NOT IN (SELECT id FROM playlists) '
          'OR song_id NOT IN (SELECT id FROM music_songs);',
        );
        await customStatement(
          'DELETE FROM recently_played_history '
          'WHERE song_id NOT IN (SELECT id FROM music_songs);',
        );
        await customStatement(
          'DELETE FROM playback_positions '
          'WHERE song_id NOT IN (SELECT id FROM music_songs);',
        );

        // Rebuild playlist_entries with ON DELETE CASCADE
        await customStatement('DROP TABLE IF EXISTS playlist_entries_new;');
        await customStatement('''
          CREATE TABLE playlist_entries_new (
            playlist_id TEXT NOT NULL REFERENCES playlists(id) ON DELETE CASCADE,
            song_id TEXT NOT NULL REFERENCES music_songs(id) ON DELETE CASCADE,
            position INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (playlist_id, song_id)
          );
        ''');
        await customStatement(
          'INSERT OR IGNORE INTO playlist_entries_new (playlist_id, song_id, position) '
          'SELECT playlist_id, song_id, position FROM playlist_entries;',
        );
        await customStatement('DROP TABLE playlist_entries;');
        await customStatement(
          'ALTER TABLE playlist_entries_new RENAME TO playlist_entries;',
        );

        // Rebuild recently_played_history with ON DELETE CASCADE
        await customStatement('DROP TABLE IF EXISTS recently_played_history_new;');
        await customStatement('''
          CREATE TABLE recently_played_history_new (
            id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            song_id TEXT NOT NULL REFERENCES music_songs(id) ON DELETE CASCADE,
            played_at INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER))
          );
        ''');
        await customStatement(
          'INSERT INTO recently_played_history_new (id, song_id, played_at) '
          'SELECT id, song_id, played_at FROM recently_played_history;',
        );
        await customStatement('DROP TABLE recently_played_history;');
        await customStatement(
          'ALTER TABLE recently_played_history_new RENAME TO recently_played_history;',
        );

        // Rebuild playback_positions with ON DELETE CASCADE
        await customStatement('DROP TABLE IF EXISTS playback_positions_new;');
        await customStatement('''
          CREATE TABLE playback_positions_new (
            song_id TEXT NOT NULL PRIMARY KEY REFERENCES music_songs(id) ON DELETE CASCADE,
            position_ms INTEGER NOT NULL DEFAULT 0,
            last_updated INTEGER NOT NULL DEFAULT (CAST(strftime('%s', 'now') AS INTEGER))
          );
        ''');
        await customStatement(
          'INSERT OR IGNORE INTO playback_positions_new (song_id, position_ms, last_updated) '
          'SELECT song_id, position_ms, last_updated FROM playback_positions;',
        );
        await customStatement('DROP TABLE playback_positions;');
        await customStatement(
          'ALTER TABLE playback_positions_new RENAME TO playback_positions;',
        );

        await _normalizeMetadataTagsV4();
        await _createIndexes();
      });
    } finally {
      await customStatement('PRAGMA foreign_keys = ON;');
    }
  }

  Future<void> _normalizeMetadataTagsV4() async {
    const ws = 'char(32, 9, 10, 13)';
    await customStatement('''
      UPDATE music_songs
      SET
        title = CASE WHEN TRIM(title, $ws) = '' THEN 'Unknown Title' ELSE TRIM(title, $ws) END,
        artist = CASE WHEN TRIM(artist, $ws) = '' THEN 'Unknown Artist' ELSE TRIM(artist, $ws) END,
        album = CASE WHEN TRIM(album, $ws) = '' THEN 'Unknown Album' ELSE TRIM(album, $ws) END,
        album_artist = CASE WHEN TRIM(album_artist, $ws) = '' THEN 'Unknown Artist' ELSE TRIM(album_artist, $ws) END,
        genre = CASE WHEN TRIM(genre, $ws) = '' THEN 'Unknown Genre' ELSE TRIM(genre, $ws) END
      WHERE
        title <> CASE WHEN TRIM(title, $ws) = '' THEN 'Unknown Title' ELSE TRIM(title, $ws) END
        OR artist <> CASE WHEN TRIM(artist, $ws) = '' THEN 'Unknown Artist' ELSE TRIM(artist, $ws) END
        OR album <> CASE WHEN TRIM(album, $ws) = '' THEN 'Unknown Album' ELSE TRIM(album, $ws) END
        OR album_artist <> CASE WHEN TRIM(album_artist, $ws) = '' THEN 'Unknown Artist' ELSE TRIM(album_artist, $ws) END
        OR genre <> CASE WHEN TRIM(genre, $ws) = '' THEN 'Unknown Genre' ELSE TRIM(genre, $ws) END;
    ''');
  }

  Future<void> _createIndexes() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_title ON music_songs(title);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_artist ON music_songs(artist);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_album ON music_songs(album);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_genre ON music_songs(genre);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_is_favorite ON music_songs(is_favorite);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_play_count ON music_songs(play_count);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_date_added ON music_songs(date_added);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_file_path ON music_songs(file_path);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_history_played_at ON recently_played_history(played_at DESC);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_history_song_id ON recently_played_history(song_id);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_positions_last_updated ON playback_positions(last_updated DESC);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_playlist_entries_song_id ON playlist_entries(song_id);');
  }

  static QueryExecutor _openConnection() {
    return LazyDatabase(() async {
      final dbFolder = await getApplicationDocumentsDirectory();
      final file = File(p.join(dbFolder.path, 'paws_music.sqlite'));
      return NativeDatabase.createInBackground(
        file,
        setup: (rawDb) {
          rawDb.execute('PRAGMA busy_timeout = 5000;');
        },
      );
    });
  }
}
