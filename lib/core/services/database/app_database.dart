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
  TextColumn get playlistId => text()();

  TextColumn get songId => text()();

  IntColumn get position => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {playlistId, songId};
}

class RecentlyPlayedHistory extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get songId => text()();

  DateTimeColumn get playedAt => dateTime().withDefault(currentDateAndTime)();
}

class PlaybackPositions extends Table {
  TextColumn get songId => text()();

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
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (Migrator m) async {
          await m.createAll();
          await _createIndexes();
        },
        onUpgrade: (Migrator m, int from, int to) async {
          await _createIndexes();
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON;');
          await customStatement('PRAGMA journal_mode = WAL;');
          await customStatement('PRAGMA synchronous = NORMAL;');
          await _createIndexes();
        },
      );

  Future<void> _createIndexes() async {
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_title ON music_songs(title);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_artist ON music_songs(artist);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_album ON music_songs(album);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_genre ON music_songs(genre);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_is_favorite ON music_songs(is_favorite);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_play_count ON music_songs(play_count);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_date_added ON music_songs(date_added);');
    await customStatement('CREATE INDEX IF NOT EXISTS idx_songs_file_path ON music_songs(file_path);');
  }

  static QueryExecutor _openConnection() {
    return LazyDatabase(() async {
      final dbFolder = await getApplicationDocumentsDirectory();
      final file = File(p.join(dbFolder.path, 'paws_music.sqlite'));
      return NativeDatabase(file);
    });
  }
}
