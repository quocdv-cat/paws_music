import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart'
    show OrderingMode, OrderingTerm, Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart' show XFile;
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _kShareChannel = MethodChannel(
  'dev.fluttercommunity.plus/share',
);

final class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile(this._file);

  final File _file;

  @override
  String get name => p.basename(_file.path);

  @override
  Uri get uri => _file.uri;

  @override
  XFile get xFile => XFile(_file.path);

  @override
  int? lengthSync() => _file.lengthSync();

  @override
  Future<int> length() => _file.length();

  @override
  Future<Uint8List> readAsBytes() => _file.readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() =>
      _file.openRead().map((chunk) => Uint8List.fromList(chunk));
}

class _FakeFilePickerPlatform extends FilePickerPlatform {
  _FakeFilePickerPlatform(this._files);

  final List<PlatformFile> _files;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = true,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    Object? androidSafOptions,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    return _files;
  }
}

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  String? albumArtist,
  String genre = 'Pop',
  int year = 2024,
  int trackNumber = 1,
  int discNumber = 1,
  int duration = 180000,
  String? filePath,
  String? artworkPath,
  DateTime? dateAdded,
  DateTime? lastPlayed,
  int playCount = 0,
  bool isFavorite = false,
}) {
  final resolvedPath = filePath ?? '/storage/music/$id.mp3';
  return Song(
    id: id,
    title: title ?? 'Title $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: albumArtist ?? artist ?? 'Artist $id',
    genre: genre,
    year: year,
    trackNumber: trackNumber,
    discNumber: discNumber,
    duration: duration,
    filePath: resolvedPath,
    fileName: p.basename(resolvedPath),
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4000000,
    artworkPath: artworkPath,
    dateAdded: dateAdded ?? DateTime(2025, 1, 1, 0, 0, 0),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

Future<AppDatabase> _openFileBackedDb(File dbFile) async {
  final db = AppDatabase.forTesting(NativeDatabase(dbFile));
  // Trigger beforeOpen + onCreate immediately so PRAGMAs and tables exist.
  await db.customSelect('SELECT 1').get();
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    // Tests intentionally open distinct file-backed temp DBs (DB #1 & DB #2).
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  late Directory tempRoot;
  late List<AppDatabase> openedDbs;
  late List<MethodCall> shareCalls;
  late FilePickerPlatform originalFilePicker;

  Future<AppDatabase> createTempDb(String filename) async {
    final db = await _openFileBackedDb(File(p.join(tempRoot.path, filename)));
    openedDbs.add(db);
    return db;
  }

  Directory createTempSubdir(String name) {
    final dir = Directory(p.join(tempRoot.path, name));
    dir.createSync(recursive: true);
    return dir;
  }

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('paws_phase13_backup_');
    openedDbs = <AppDatabase>[];
    shareCalls = <MethodCall>[];
    originalFilePicker = FilePickerPlatform.instance;

    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_kShareChannel, (call) async {
      shareCalls.add(call);
      return 'dev.fluttercommunity.plus/share/unavailable';
    });
  });

  tearDown(() async {
    FilePickerPlatform.instance = originalFilePicker;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_kShareChannel, null);

    for (final db in openedDbs) {
      try {
        await db.close();
      } catch (_) {}
    }
    openedDbs.clear();

    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  // ===========================================================================
  // Group 1: Backup Schema Version & Compatibility
  // ===========================================================================
  group('1. Backup Schema Version & Compatibility', () {
    test('exposes exact schema version and lyrics cap constants', () {
      expect(BackupService.minSupportedBackupVersion, 1);
      expect(BackupService.currentBackupVersion, 3);
      expect(BackupService.maxBackupLyricsBytes, 100 * 1024);
      expect(BackupService.maxBackupLyricsEntries, 500);
    });

    test('imports v1 backup payload cleanly for backwards compatibility',
        () async {
      final db = await createTempDb('v1_compat.sqlite');
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);
      final docsDir = createTempSubdir('docs_v1');

      await songRepo.upsertSongs([
        _makeSong('s1', filePath: '/Storage/Music/Alpha.mp3'),
        _makeSong('s2', filePath: '/Storage/Music/Beta.mp3'),
        _makeSong('s3', filePath: '/Storage/Music/Gamma.mp3'),
      ]);

      final v1Payload = jsonEncode({
        'version': 1,
        'exportedAt': '2025-05-01T10:00:00.000',
        'favorites': ['/storage/music/alpha.mp3', '/STORAGE/MUSIC/GAMMA.MP3'],
        'playlists': [
          {
            'id': 'pl_v1_legacy',
            'name': 'Legacy v1 Mix',
            'description': 'Migrated from v1',
            'createdAt': '2025-04-20T08:30:00.000',
            'songPaths': [
              '/storage/music/gamma.mp3',
              '/storage/music/alpha.mp3',
            ],
          },
        ],
        'equalizer': {
          'enabled': true,
          'currentPreset': 'Rock',
          'bands': [4.0, 2.0, -1.0, 3.0, 5.0],
          'bassBoost': 0.3,
          'virtualizer': 0.2,
          'reverb': 0.1,
        },
        'settings': {
          'settings_theme_mode': 'dark',
          'settings_language': 'vi',
          'settings_pure_black': true,
        },
      });

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final result = await service.restoreFromJsonString(v1Payload);

      expect(result.favoritesRestored, 2);
      expect(result.playlistsRestored, 1);
      expect(result.metadataRestored, 0);
      expect(result.lyricsRestored, 0);

      expect((await songRepo.getSongById('s1'))?.isFavorite, isTrue);
      expect((await songRepo.getSongById('s2'))?.isFavorite, isFalse);
      expect((await songRepo.getSongById('s3'))?.isFavorite, isTrue);

      final pl = await playlistRepo.getPlaylistWithSongs('pl_v1_legacy');
      expect(pl, isNotNull);
      expect(pl!.name, 'Legacy v1 Mix');
      expect(pl.description, 'Migrated from v1');
      expect(pl.songs.map((s) => s.id).toList(), ['s3', 's1']);

      final eq = await EqualizerService.forTesting().loadState();
      expect(eq.currentPreset, 'Rock');
      expect(eq.bands, [4.0, 2.0, -1.0, 3.0, 5.0]);
      expect(eq.bassBoost, 0.3);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('settings_theme_mode'), 'dark');
      expect(prefs.getString('settings_language'), 'vi');
      expect(prefs.getBool('settings_pure_black'), isTrue);
    });

    test('exports exact v2 schema fields and imports cleanly', () async {
      final db = await createTempDb('v2_schema.sqlite');
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);
      final historyRepo = HistoryRepository(db);
      final posRepo = PlaybackPositionRepository(db);
      final docsDir = createTempSubdir('docs_v2');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      final playedAt = DateTime(2026, 6, 15, 14, 30, 0);
      final addedAt = DateTime(2025, 2, 1, 9, 0, 0);

      await songRepo.upsertSongs([
        _makeSong(
          'v2_s1',
          title: 'Schema Track',
          artist: 'Schema Artist',
          album: 'Schema Album',
          albumArtist: 'Schema AA',
          genre: 'Jazz',
          year: 2022,
          trackNumber: 4,
          discNumber: 1,
          filePath: '/music/v2_s1.mp3',
          dateAdded: addedAt,
          lastPlayed: playedAt,
          playCount: 7,
          isFavorite: true,
        ),
      ]);

      final plId = await playlistRepo.createPlaylist(
        name: 'V2 Playlist',
        description: 'V2 Desc',
        cover: '/covers/v2.png',
      );
      await playlistRepo.addSongToPlaylist(plId, 'v2_s1');
      await posRepo.savePosition('v2_s1', 42000);
      await historyRepo.recordPlayedSong('v2_s1', playedAt: playedAt);

      await EqualizerService.forTesting().saveState(
        const EqualizerState(
          enabled: true,
          currentPreset: 'Jazz',
          bands: [3.0, 2.0, 1.0, 2.0, 4.0],
          bassBoost: 0.4,
          virtualizer: 0.25,
          reverb: 0.15,
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'dark');
      await prefs.setInt('lyrics_delay_ms', -250);

      await File(p.join(lyricsDir.path, 'v2_s1.lrc'))
          .writeAsString('[00:01.00]Schema lyric', encoding: utf8, flush: true);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();

      expect(payload['version'], 3);
      expect(DateTime.tryParse(payload['exportedAt'] as String), isNotNull);
      expect(
        payload.keys.toSet(),
        containsAll([
          'version',
          'exportedAt',
          'favorites',
          'playlists',
          'songStats',
          'songMetadata',
          'playbackPositions',
          'history',
          'equalizer',
          'settings',
          'lyrics',
        ]),
      );

      final metaList = payload['songMetadata'] as List<dynamic>;
      expect(metaList, hasLength(1));
      expect(
        (metaList.first as Map<String, dynamic>).keys.toSet(),
        {
          'filePath',
          'title',
          'artist',
          'album',
          'albumArtist',
          'genre',
          'year',
          'trackNumber',
          'discNumber',
        },
      );

      final statsList = payload['songStats'] as List<dynamic>;
      expect(statsList, hasLength(1));
      expect(
        (statsList.first as Map<String, dynamic>).keys.toSet(),
        {'filePath', 'playCount', 'isFavorite', 'lastPlayed', 'dateAdded'},
      );

      final plList = payload['playlists'] as List<dynamic>;
      expect(plList, hasLength(1));
      expect(
        (plList.first as Map<String, dynamic>).keys.toSet(),
        {'id', 'name', 'description', 'cover', 'createdAt', 'songPaths'},
      );

      final posList = payload['playbackPositions'] as List<dynamic>;
      expect(posList, hasLength(1));
      expect(
        (posList.first as Map<String, dynamic>).keys.toSet(),
        {'filePath', 'positionMs', 'lastUpdated'},
      );

      final histList = payload['history'] as List<dynamic>;
      expect(histList, hasLength(1));
      expect(
        (histList.first as Map<String, dynamic>).keys.toSet(),
        {'filePath', 'playedAt'},
      );

      final eqMap = payload['equalizer'] as Map<String, dynamic>;
      expect(
        eqMap.keys.toSet(),
        {'enabled', 'currentPreset', 'bands', 'bassBoost', 'virtualizer', 'reverb'},
      );
    });

    test(
        'rejects unsupported versions (0, -1, 4, 99, "2", null, missing, 1.5) with ZERO mutation of DB, prefs, and lyrics',
        () async {
      final db = await createTempDb('bad_versions.sqlite');
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);
      final docsDir = createTempSubdir('docs_bad_ver');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      await songRepo.upsertSongs([
        _makeSong(
          'orig_1',
          title: 'Original Title',
          filePath: '/music/orig_1.mp3',
          playCount: 3,
          isFavorite: false,
        ),
      ]);
      final existingPlId = await playlistRepo.createPlaylist(
        name: 'Keep Me',
        description: 'Pre-existing',
      );
      await playlistRepo.addSongToPlaylist(existingPlId, 'orig_1');

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'light');
      await EqualizerService.forTesting().saveState(
        const EqualizerState(currentPreset: 'Classical', bassBoost: 0.2),
      );
      final lrcFile = File(p.join(lyricsDir.path, 'orig_1.lrc'));
      await lrcFile.writeAsString('[00:00.00]Original LRC', flush: true);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      final badVersions = <Map<String, dynamic>>[
        {'version': 0},
        {'version': -1},
        {'version': 4},
        {'version': 99},
        {'version': '2'},
        {'version': null},
        {}, // missing version
        {'version': 1.5},
      ];

      for (final versionPart in badVersions) {
        final payload = <String, dynamic>{
          ...versionPart,
          'favorites': ['/music/orig_1.mp3'],
          'playlists': [
            {
              'id': 'pl_injected',
              'name': 'Injected',
              'songPaths': ['/music/orig_1.mp3'],
            },
          ],
          'songMetadata': [
            {'filePath': '/music/orig_1.mp3', 'title': 'Hacked Title'},
          ],
          'settings': {'settings_theme_mode': 'dark'},
          'equalizer': {'currentPreset': 'Pop', 'bassBoost': 0.9},
          'lyrics': {'/music/orig_1.mp3': '[00:00.00]Overwritten'},
        };

        await expectLater(
          () => service.restoreFromJsonString(jsonEncode(payload)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('Unsupported backup version'),
            ),
          ),
        );
      }

      // Assert ZERO mutation across DB, prefs, EQ, and lyrics files.
      final song = await songRepo.getSongById('orig_1');
      expect(song?.title, 'Original Title');
      expect(song?.isFavorite, isFalse);
      expect(song?.playCount, 3);

      final playlists = await playlistRepo.getAllPlaylists();
      expect(playlists.map((pl) => pl.id).toList(), [existingPlId]);

      expect(prefs.getString('settings_theme_mode'), 'light');
      final eq = await EqualizerService.forTesting().loadState();
      expect(eq.currentPreset, 'Classical');
      expect(eq.bassBoost, 0.2);

      expect(await lrcFile.readAsString(encoding: utf8), '[00:00.00]Original LRC');
    });
  });

  // ===========================================================================
  // Group 2: Complete Serialization & Deserialization Coverage
  // ===========================================================================
  group('2. Complete Serialization & Deserialization Coverage', () {
    test('round-trips all 8 user-edited song metadata fields with Unicode/Vietnamese text',
        () async {
      final db = await createTempDb('metadata_unicode.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_meta');

      await songRepo.upsertSongs([
        _makeSong(
          'vn_1',
          title: 'Đêm Trăng Sài Gòn (Acoustic)',
          artist: 'Trịnh Công Sơn & Khánh Ly',
          album: 'Tuyển Tập Nhạc Trịnh — Vol. 1',
          albumArtist: 'Nhiều Nghệ Sĩ',
          genre: 'Nhạc Trữ Tình',
          year: 1975,
          trackNumber: 11,
          discNumber: 2,
          filePath: '/storage/emulated/0/Music/Nhạc Việt/Đêm_Trăng.flac',
        ),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();

      // Reset tags to scanner defaults in DB.
      await songRepo.updateSongMetadata(
        id: 'vn_1',
        title: 'Đêm_Trăng',
        artist: 'Unknown Artist',
        album: 'Unknown Album',
        albumArtist: 'Unknown Artist',
        genre: 'Unknown Genre',
        year: 0,
        trackNumber: 0,
        discNumber: 0,
      );

      final result = await service.restoreFromJsonString(jsonEncode(payload));
      expect(result.metadataRestored, 1);

      final restored = await songRepo.getSongById('vn_1');
      expect(restored?.title, 'Đêm Trăng Sài Gòn (Acoustic)');
      expect(restored?.artist, 'Trịnh Công Sơn & Khánh Ly');
      expect(restored?.album, 'Tuyển Tập Nhạc Trịnh — Vol. 1');
      expect(restored?.albumArtist, 'Nhiều Nghệ Sĩ');
      expect(restored?.genre, 'Nhạc Trữ Tình');
      expect(restored?.year, 1975);
      expect(restored?.trackNumber, 11);
      expect(restored?.discNumber, 2);
    });

    test(
        'preserves playlists metadata, exact song order, and collision-safe append into pre-populated playlist',
        () async {
      final db = await createTempDb('playlists_order.sqlite');
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);
      final docsDir = createTempSubdir('docs_pl');

      await songRepo.upsertSongs([
        _makeSong('s1', filePath: '/music/1.mp3'),
        _makeSong('s2', filePath: '/music/2.mp3'),
        _makeSong('s3', filePath: '/music/3.mp3'),
        _makeSong('s4', filePath: '/music/4.mp3'),
      ]);

      final createdAt = DateTime(2025, 8, 12, 16, 45, 0);
      await db.into(db.playlists).insert(
            PlaylistsCompanion(
              id: const Value('pl_ordered'),
              name: const Value('Ordered Playlist'),
              description: const Value('Exact sequence matters'),
              cover: const Value('/covers/ordered.jpg'),
              createdAt: Value(createdAt),
            ),
          );
      await playlistRepo.addSongToPlaylist('pl_ordered', 's3');
      await playlistRepo.addSongToPlaylist('pl_ordered', 's1');
      await playlistRepo.addSongToPlaylist('pl_ordered', 's2');

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();

      // Clear playlist and pre-seed the same playlist ID with s4 at position 0.
      await playlistRepo.deletePlaylist('pl_ordered');
      await db.into(db.playlists).insert(
            PlaylistsCompanion(
              id: const Value('pl_ordered'),
              name: const Value('Existing Local Name'),
              description: const Value('Local desc'),
              createdAt: Value(DateTime(2026, 1, 1, 0, 0, 0)),
            ),
          );
      await playlistRepo.addSongToPlaylist('pl_ordered', 's4');

      // Restore appends missing songs after existing max(position) without collision.
      final mergeResult = await service.restoreFromJsonString(jsonEncode(payload));
      expect(mergeResult.playlistsRestored, 1);

      final merged = await playlistRepo.getPlaylistWithSongs('pl_ordered');
      expect(merged?.name, 'Existing Local Name'); // insertOrIgnore preserves existing row
      expect(merged?.songs.map((s) => s.id).toList(), ['s4', 's3', 's1', 's2']);

      // Fresh restore (after deleting playlist) restores metadata, cover, createdAt, and exact order.
      await playlistRepo.deletePlaylist('pl_ordered');
      await service.restoreFromJsonString(jsonEncode(payload));

      final freshRow = await (db.select(db.playlists)
            ..where((t) => t.id.equals('pl_ordered')))
          .getSingle();
      expect(freshRow.name, 'Ordered Playlist');
      expect(freshRow.description, 'Exact sequence matters');
      expect(freshRow.cover, '/covers/ordered.jpg');
      expect(freshRow.createdAt, createdAt);

      final freshWithSongs = await playlistRepo.getPlaylistWithSongs('pl_ordered');
      expect(freshWithSongs?.songs.map((s) => s.id).toList(), ['s3', 's1', 's2']);
    });

    test('merges favorites & songStats (max playCount, OR favorite, latest lastPlayed)',
        () async {
      final db = await createTempDb('stats_merge.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_stats');

      final tOld = DateTime(2025, 1, 10, 12, 0, 0);
      final tMid = DateTime(2025, 6, 10, 12, 0, 0);
      final tNew = DateTime(2026, 2, 10, 12, 0, 0);

      await songRepo.upsertSongs([
        _makeSong(
          'local_higher',
          filePath: '/music/local_higher.mp3',
          playCount: 20,
          isFavorite: true,
          lastPlayed: tNew,
        ),
        _makeSong(
          'backup_higher',
          filePath: '/music/backup_higher.mp3',
          playCount: 2,
          isFavorite: false,
          lastPlayed: tOld,
        ),
        _makeSong(
          'untouched',
          filePath: '/music/untouched.mp3',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        ),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      // Export check: untouched song with playCount=0, !isFavorite, lastPlayed=null excluded from songStats.
      final exported = await service.buildBackupPayload();
      final exportedStatsPaths = (exported['songStats'] as List<dynamic>)
          .map((e) => (e as Map<String, dynamic>)['filePath'])
          .toList();
      expect(exportedStatsPaths, containsAll(['/music/local_higher.mp3', '/music/backup_higher.mp3']));
      expect(exportedStatsPaths, isNot(contains('/music/untouched.mp3')));

      final restorePayload = jsonEncode({
        'version': 2,
        'songStats': [
          {
            'filePath': '/music/local_higher.mp3',
            'playCount': 5,
            'isFavorite': false,
            'lastPlayed': tOld.toIso8601String(),
          },
          {
            'filePath': '/music/backup_higher.mp3',
            'playCount': 35,
            'isFavorite': true,
            'lastPlayed': tMid.toIso8601String(),
          },
        ],
      });

      final res = await service.restoreFromJsonString(restorePayload);
      expect(res.favoritesRestored, 1);

      final sLocal = await songRepo.getSongById('local_higher');
      expect(sLocal?.playCount, 20);
      expect(sLocal?.isFavorite, isTrue);
      expect(sLocal?.lastPlayed, tNew);

      final sBackup = await songRepo.getSongById('backup_higher');
      expect(sBackup?.playCount, 35);
      expect(sBackup?.isFavorite, isTrue);
      expect(sBackup?.lastPlayed, tMid);
    });

    test(
        'BUG-1 regression: favorites list is not clobbered by songStats omitting isFavorite and duplicate songStats entries merge cleanly',
        () async {
      final db = await createTempDb('bug1_stale_snapshot.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_bug1');

      final tEarlier = DateTime(2025, 4, 1, 10, 0, 0);
      final tLater = DateTime(2026, 5, 1, 10, 0, 0);

      await songRepo.upsertSongs([
        _makeSong(
          'fav_song',
          filePath: '/music/fav_song.mp3',
          playCount: 0,
          isFavorite: false,
        ),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      // Valid payload where song is in `favorites`, followed by duplicate `songStats`
      // entries (first higher playCount/newer lastPlayed, second lower & isFavorite: false).
      final payload = jsonEncode({
        'version': 2,
        'favorites': ['/music/fav_song.mp3'],
        'songStats': [
          {
            'filePath': '/music/fav_song.mp3',
            'playCount': 12,
            'lastPlayed': tLater.toIso8601String(),
          },
          {
            'filePath': '/music/fav_song.mp3',
            'playCount': 3,
            'isFavorite': false,
            'lastPlayed': tEarlier.toIso8601String(),
          },
        ],
      });

      final res = await service.restoreFromJsonString(payload);
      expect(res.favoritesRestored, 1);

      final restored = await songRepo.getSongById('fav_song');
      expect(restored?.playCount, 12);
      expect(restored?.lastPlayed, tLater);
      expect(restored?.isFavorite, isTrue);
    });

    test(
        'BUG-3 regression: songStats exports and restores earlier dateAdded while preserving even-earlier local dateAdded',
        () async {
      final db1 = await createTempDb('bug3_dateadded_src.sqlite');
      final db2 = await createTempDb('bug3_dateadded_dst.sqlite');
      final docsDir = createTempSubdir('docs_bug3');

      final originalDateAdded = DateTime(2023, 3, 14, 10, 0, 0);
      final evenEarlierLocal = DateTime(2021, 1, 5, 8, 0, 0);
      final rescanDateAdded = DateTime(2026, 12, 20, 15, 0, 0);

      await SongRepository(db1).upsertSongs([
        _makeSong(
          's1',
          filePath: '/music/vintage.mp3',
          playCount: 5,
          isFavorite: true,
          dateAdded: originalDateAdded,
        ),
        _makeSong(
          's2',
          filePath: '/music/older_local.mp3',
          playCount: 2,
          isFavorite: false,
          dateAdded: originalDateAdded,
        ),
      ]);
      await SongRepository(db2).upsertSongs([
        _makeSong(
          's1_new',
          filePath: '/music/vintage.mp3',
          playCount: 0,
          isFavorite: false,
          dateAdded: rescanDateAdded,
        ),
        _makeSong(
          's2_local',
          filePath: '/music/older_local.mp3',
          playCount: 0,
          isFavorite: false,
          dateAdded: evenEarlierLocal,
        ),
      ]);

      final srcService = BackupService(
        db1,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await srcService.buildBackupPayload();

      // Confirm dateAdded IS exported in songStats.
      final exportedStats = (payload['songStats'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final vintageStat = exportedStats
          .firstWhere((e) => e['filePath'] == '/music/vintage.mp3');
      expect(vintageStat['dateAdded'], originalDateAdded.toIso8601String());

      final dstService = BackupService(
        db2,
        documentsDirProvider: () async => docsDir,
      );
      await dstService.restoreFromJsonString(jsonEncode(payload));

      // Freshly scanned song adopts earlier original dateAdded from backup.
      final restoredVintage = await SongRepository(db2).getSongById('s1_new');
      expect(restoredVintage?.dateAdded, originalDateAdded);

      // Existing song with even earlier local dateAdded keeps its earlier local date.
      final restoredOlderLocal =
          await SongRepository(db2).getSongById('s2_local');
      expect(restoredOlderLocal?.dateAdded, evenEarlierLocal);
    });

    test(
        'exports & restores recently played history (500-entry export cap, 1s dedup) and playback positions (newest wins, zero skipped)',
        () async {
      final db1 = await createTempDb('hist_pos_src.sqlite');
      final db2 = await createTempDb('hist_pos_dst.sqlite');
      final docsDir = createTempSubdir('docs_hist_pos');

      final srcSongs = SongRepository(db1);
      final dstSongs = SongRepository(db2);
      await srcSongs.upsertSongs([
        _makeSong('h1', filePath: '/music/h1.mp3'),
        _makeSong('h2', filePath: '/music/h2.mp3'),
      ]);
      await dstSongs.upsertSongs([
        _makeSong('dst_h1', filePath: '/music/h1.mp3'),
        _makeSong('dst_h2', filePath: '/music/h2.mp3'),
      ]);

      // Insert 520 history entries; backup must cap to 500 most recent.
      final baseTime = DateTime(2026, 1, 1, 0, 0, 0);
      await db1.batch((batch) {
        for (var i = 0; i < 520; i++) {
          batch.insert(
            db1.recentlyPlayedHistory,
            RecentlyPlayedHistoryCompanion.insert(
              songId: i.isEven ? 'h1' : 'h2',
              playedAt: Value(baseTime.add(Duration(seconds: i * 10))),
            ),
          );
        }
      });

      // Insert playback positions: h1 > 0 (exported), h2 == 0 (excluded from export).
      final posTime = DateTime(2026, 7, 1, 12, 0, 0);
      await db1.into(db1.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('h1'),
              positionMs: const Value(65432),
              lastUpdated: Value(posTime),
            ),
          );
      await db1.into(db1.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('h2'),
              positionMs: const Value(0),
              lastUpdated: Value(posTime),
            ),
          );

      final srcService = BackupService(
        db1,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await srcService.buildBackupPayload();

      final exportedHistory = payload['history'] as List<dynamic>;
      expect(exportedHistory, hasLength(500));
      // Most recent entry is index 519; oldest exported is index 20.
      expect(
        DateTime.parse(
          (exportedHistory.first as Map<String, dynamic>)['playedAt'] as String,
        ),
        baseTime.add(const Duration(seconds: 519 * 10)),
      );
      expect(
        DateTime.parse(
          (exportedHistory.last as Map<String, dynamic>)['playedAt'] as String,
        ),
        baseTime.add(const Duration(seconds: 20 * 10)),
      );

      final exportedPositions = payload['playbackPositions'] as List<dynamic>;
      expect(exportedPositions, hasLength(1));
      expect((exportedPositions.first as Map<String, dynamic>)['filePath'],
          '/music/h1.mp3');
      expect((exportedPositions.first as Map<String, dynamic>)['positionMs'],
          65432);

      // Restore into db2 (first time).
      final dstService = BackupService(
        db2,
        documentsDirProvider: () async => docsDir,
      );
      await dstService.restoreFromJsonString(jsonEncode(payload));

      final restoredHistory = await db2.select(db2.recentlyPlayedHistory).get();
      expect(restoredHistory, hasLength(500));
      expect(
        await PlaybackPositionRepository(db2).getPosition('dst_h1'),
        65432,
      );
      expect(
        await PlaybackPositionRepository(db2).getPosition('dst_h2'),
        isNull,
      );

      // Re-importing the same payload must NOT duplicate history rows (1-second dedup).
      await dstService.restoreFromJsonString(jsonEncode(payload));
      final dedupHistory = await db2.select(db2.recentlyPlayedHistory).get();
      expect(dedupHistory, hasLength(500));

      // Newer local playback position must NOT be overwritten by older backup position.
      final newerTime = posTime.add(const Duration(hours: 2));
      await db2.into(db2.playbackPositions).insertOnConflictUpdate(
            PlaybackPositionsCompanion(
              songId: const Value('dst_h1'),
              positionMs: const Value(99999),
              lastUpdated: Value(newerTime),
            ),
          );
      await dstService.restoreFromJsonString(jsonEncode(payload));
      expect(
        await PlaybackPositionRepository(db2).getPosition('dst_h1'),
        99999,
      );
    });

    test(
        'round-trips all 18 legacy + 12 SettingsRepository User Settings keys in v3',
        () async {
      final db = await createTempDb('settings_audit.sqlite');
      final docsDir = createTempSubdir('docs_settings');
      final songRepo = SongRepository(db);
      final settingsRepo = SettingsRepository(
        database: db,
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
        songRepository: songRepo,
      );
      final lyricsRepo = LyricsRepository(
        autoFetchByDefault: false,
        lyricsDirProvider: () async => Directory(p.join(docsDir.path, 'lyrics')),
      );

      // Populate ALL 18 backed-up settings via production repositories.
      await settingsRepo.setThemeMode(ThemeMode.dark);
      await settingsRepo.setLanguage(AppLanguage.vi);
      await settingsRepo.saveAppearanceSettings(
        const AppearanceSettings(
          usePureBlack: true,
          useGlassEffect: false,
          glassBlur: 22.5,
          glassOpacity: 0.35,
          enableLyricsAnimation: false,
          reduceMotion: true,
          glowIntensity: 0.4,
          lyricsAnimationSpeed: 1.25,
          backgroundBlurIntensity: 0.65,
          // Not currently backed up by BackupService:
          animatedArtwork: true,
          liveLyricsInNotification: true,
        ),
      );
      await settingsRepo.savePlaybackSettings(
        const PlaybackSettings(
          resumePlayback: false,
          autoPlay: false,
          rememberQueue: false,
          defaultShuffle: true,
          defaultRepeat: 'one',
          enableNotification: false,
        ),
      );
      await lyricsRepo.setLyricsDelayMs(-750);

      // Also populate the remaining SettingsRepository keys to audit what is NOT backed up.
      await settingsRepo.setLyricsDelayPerOutput({'bluetooth': 250});
      await settingsRepo.setAutoBluetoothLyricsOffset(true);
      await settingsRepo.setYtmSyncHistory(false);
      await settingsRepo.setYtmServerQueueHandoff(false);
      await settingsRepo.setYtmPreferStudioAudio(false);
      await settingsRepo.setLastFmEnabled(true);
      await settingsRepo.setLastFmUsername('paws_user');
      await settingsRepo.setListenBrainzEnabled(true);
      await settingsRepo.setJamRelayUrl('wss://custom-jam.example.com');
      await settingsRepo.setYtmLastLocalPlaybackAt(DateTime.utc(2026, 10, 1));

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();
      final exportedSettings = payload['settings'] as Map<String, dynamic>;

      // All 30 SettingsRepository/lyrics keys exported by BackupService v3 (18 legacy + 12 new).
      const backedUpKeys = <String>{
        'settings_pure_black',
        'settings_glass_effect',
        'settings_enable_lyrics_animation',
        'settings_reduce_motion',
        'settings_resume_playback',
        'settings_auto_play',
        'settings_remember_queue',
        'settings_default_shuffle',
        'settings_enable_notification',
        'settings_glass_blur',
        'settings_glass_opacity',
        'settings_glow_intensity',
        'settings_lyrics_animation_speed',
        'settings_background_blur_intensity',
        'settings_theme_mode',
        'settings_language',
        'settings_default_repeat',
        'lyrics_delay_ms',
        'appearance_animated_artwork',
        'live_lyrics_in_notification',
        'lyrics_delay_per_output',
        'auto_bluetooth_lyrics_offset',
        'settings_ytm_sync_history',
        'settings_ytm_server_queue_handoff',
        'settings_ytm_prefer_studio_audio',
        'settings_scrobble_lastfm_enabled',
        'settings_scrobble_lastfm_username',
        'settings_scrobble_listenbrainz_enabled',
        'settings_jam_relay_url',
        'settings_ytm_last_local_playback_at_ms',
      };
      expect(exportedSettings.keys.toSet(), backedUpKeys);

      // Wipe SharedPreferences completely and restore from exported backup.
      SharedPreferences.setMockInitialValues({});
      await service.restoreFromJsonString(jsonEncode(payload));

      expect(await settingsRepo.getThemeMode(), ThemeMode.dark);
      expect(await settingsRepo.getLanguage(), AppLanguage.vi);
      final restoredAppearance = await settingsRepo.getAppearanceSettings();
      expect(restoredAppearance.usePureBlack, isTrue);
      expect(restoredAppearance.useGlassEffect, isFalse);
      expect(restoredAppearance.glassBlur, 22.5);
      expect(restoredAppearance.glassOpacity, 0.35);
      expect(restoredAppearance.enableLyricsAnimation, isFalse);
      expect(restoredAppearance.reduceMotion, isTrue);
      expect(restoredAppearance.glowIntensity, 0.4);
      expect(restoredAppearance.lyricsAnimationSpeed, 1.25);
      expect(restoredAppearance.backgroundBlurIntensity, 0.65);
      expect(restoredAppearance.animatedArtwork, isTrue);
      expect(restoredAppearance.liveLyricsInNotification, isTrue);

      final restoredPlayback = await settingsRepo.getPlaybackSettings();
      expect(restoredPlayback.resumePlayback, isFalse);
      expect(restoredPlayback.autoPlay, isFalse);
      expect(restoredPlayback.rememberQueue, isFalse);
      expect(restoredPlayback.defaultShuffle, isTrue);
      expect(restoredPlayback.defaultRepeat, 'one');
      expect(restoredPlayback.enableNotification, isFalse);

      expect(await lyricsRepo.getLyricsDelayMs(), -750);
      expect(await settingsRepo.getLyricsDelayPerOutput(), {'bluetooth': 250});
      expect(await settingsRepo.getAutoBluetoothLyricsOffset(), isTrue);
      expect(await settingsRepo.getYtmSyncHistory(), isFalse);
      expect(await settingsRepo.getYtmServerQueueHandoff(), isFalse);
      expect(await settingsRepo.getYtmPreferStudioAudio(), isFalse);
      expect(await settingsRepo.getLastFmEnabled(), isTrue);
      expect(await settingsRepo.getLastFmUsername(), 'paws_user');
      expect(await settingsRepo.getListenBrainzEnabled(), isTrue);
      expect(await settingsRepo.getJamRelayUrl(), 'wss://custom-jam.example.com');
      expect(
        await settingsRepo.getYtmLastLocalPlaybackAt(),
        DateTime.utc(2026, 10, 1),
      );
    });

    test('round-trips EqualizerState including custom multi-band curve and audio effects',
        () async {
      final db = await createTempDb('eq_roundtrip.sqlite');
      final docsDir = createTempSubdir('docs_eq');
      final eqService = EqualizerService.forTesting();

      const original = EqualizerState(
        enabled: false,
        currentPreset: 'Custom Studio 10-Band',
        bands: [-6.5, -3.0, 0.0, 1.5, 4.25, 2.0, -1.5, 3.75, 6.0, -2.25],
        bassBoost: 0.62,
        virtualizer: 0.48,
        reverb: 0.31,
      );
      await eqService.saveState(original);

      final backup = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await backup.buildBackupPayload();

      // Clear prefs and restore.
      SharedPreferences.setMockInitialValues({});
      await backup.restoreFromJsonString(jsonEncode(payload));

      final restored = await eqService.loadState();
      expect(restored.enabled, original.enabled);
      expect(restored.currentPreset, original.currentPreset);
      expect(restored.bands, original.bands);
      expect(restored.bassBoost, original.bassBoost);
      expect(restored.virtualizer, original.virtualizer);
      expect(restored.reverb, original.reverb);
    });

    test(
        'local .lrc lyrics: UTF-8 & Latin-1 read, exact 100 KB boundary, 500 restore cap, and restore path-traversal rejection',
        () async {
      final db = await createTempDb('lyrics_coverage.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_lyrics');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      await songRepo.upsertSongs([
        _makeSong('utf8_song', filePath: '/music/utf8.mp3'),
        _makeSong('latin1_song', filePath: '/music/latin1.mp3'),
        _makeSong('exact_100k', filePath: '/music/exact_100k.mp3'),
        _makeSong('over_100k', filePath: '/music/over_100k.mp3'),
        _makeSong('../evil_restore', filePath: '/music/evil_restore.mp3'),
        _makeSong(r'sub\evil_win', filePath: '/music/evil_win.mp3'),
      ]);

      const utf8Lrc = '[00:01.00]Ánh trăng đêm nay thật đẹp 🌙\n[00:05.00]Line 2';
      await File(p.join(lyricsDir.path, 'utf8_song.lrc'))
          .writeAsString(utf8Lrc, encoding: utf8, flush: true);

      // Write non-UTF-8 Latin-1 bytes ("Caf\xE9 r\xE9sum\xE9 \xFCber").
      const latin1Text = '[00:02.00]Café résumé über';
      await File(p.join(lyricsDir.path, 'latin1_song.lrc'))
          .writeAsBytes(latin1.encode(latin1Text), flush: true);

      // Exact 100 KB limit (inclusive) vs 100 KB + 1 (rejected).
      final exact100kContent = 'X' * BackupService.maxBackupLyricsBytes;
      final over100kContent = 'Y' * (BackupService.maxBackupLyricsBytes + 1);
      await File(p.join(lyricsDir.path, 'exact_100k.lrc'))
          .writeAsString(exact100kContent, encoding: utf8, flush: true);
      await File(p.join(lyricsDir.path, 'over_100k.lrc'))
          .writeAsString(over100kContent, encoding: utf8, flush: true);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();
      final exportedLyrics = payload['lyrics'] as Map<String, dynamic>;

      expect(exportedLyrics['/music/utf8.mp3'], utf8Lrc);
      expect(exportedLyrics['/music/latin1.mp3'], latin1Text);
      expect(exportedLyrics['/music/exact_100k.mp3'], exact100kContent);
      expect(exportedLyrics.containsKey('/music/over_100k.mp3'), isFalse);

      // Restore into a fresh docs dir while injecting hostile lyrics entries.
      final restoreDocsDir = createTempSubdir('docs_lyrics_restore');
      final restoreService = BackupService(
        db,
        documentsDirProvider: () async => restoreDocsDir,
      );

      final restorePayload = <String, dynamic>{
        'version': 2,
        'lyrics': {
          '/music/utf8.mp3': utf8Lrc,
          '/music/latin1.mp3': latin1Text,
          '/music/exact_100k.mp3': exact100kContent,
          '/music/over_100k.mp3': over100kContent,
          '/music/evil_restore.mp3': '[00:00.00]Escape attempt',
          '/music/evil_win.mp3': '[00:00.00]Backslash escape attempt',
        },
      };

      final res =
          await restoreService.restoreFromJsonString(jsonEncode(restorePayload));
      expect(res.lyricsRestored, 3);

      final restoreLyricsDir = Directory(p.join(restoreDocsDir.path, 'lyrics'));
      expect(
        await File(p.join(restoreLyricsDir.path, 'utf8_song.lrc'))
            .readAsString(encoding: utf8),
        utf8Lrc,
      );
      expect(
        await File(p.join(restoreLyricsDir.path, 'latin1_song.lrc'))
            .readAsString(encoding: utf8),
        latin1Text,
      );
      expect(
        await File(p.join(restoreLyricsDir.path, 'exact_100k.lrc'))
            .readAsString(encoding: utf8),
        exact100kContent,
      );
      expect(
        await File(p.join(restoreLyricsDir.path, 'over_100k.lrc')).exists(),
        isFalse,
      );
      // Path traversal target outside lyricsDir MUST NOT be created.
      expect(
        await File(p.join(restoreDocsDir.path, 'evil_restore.lrc')).exists(),
        isFalse,
      );
      // No leftover atomic temp files.
      final filesInLyricsDir = await restoreLyricsDir.list().toList();
      expect(
        filesInLyricsDir.where((e) => e.path.contains('.tmp.')),
        isEmpty,
      );

      // Restore 500-entry cap check (515 valid entries in backup -> max 500 restored).
      final capDb = await createTempDb('lyrics_restore_cap.sqlite');
      final capSongs = List<Song>.generate(
        515,
        (i) => _makeSong('rcap_$i', filePath: '/music/rcap_$i.mp3'),
      );
      await SongRepository(capDb).upsertSongs(capSongs);
      final capDocsDir = createTempSubdir('docs_restore_cap');
      final capService = BackupService(
        capDb,
        documentsDirProvider: () async => capDocsDir,
      );
      final capPayload = jsonEncode({
        'version': 2,
        'lyrics': {
          for (final s in capSongs) s.filePath: '[00:00.00]Lyric ${s.id}',
        },
      });
      final capRes = await capService.restoreFromJsonString(capPayload);
      expect(capRes.lyricsRestored, BackupService.maxBackupLyricsEntries);
      final capFiles = await Directory(p.join(capDocsDir.path, 'lyrics'))
          .list()
          .toList();
      expect(capFiles, hasLength(BackupService.maxBackupLyricsEntries));
    });

    test(
        'BUG-4 security regression: buildBackupPayload rejects path-traversal songId on .lrc export',
        () async {
      final db = await createTempDb('bug4_lrc_export_traversal.sqlite');
      final docsDir = createTempSubdir('docs_bug4');
      Directory(p.join(docsDir.path, 'lyrics')).createSync(recursive: true);

      // Decoy file outside lyrics/ directory (inside temp docsDir).
      final outsideFile = File(p.join(docsDir.path, 'outside_secret.lrc'));
      await outsideFile.writeAsString(
        '[00:00.00]SECRET OUTSIDE LYRICS DIR',
        flush: true,
      );

      await SongRepository(db).upsertSongs([
        _makeSong('../outside_secret', filePath: '/music/traversal.mp3'),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final payload = await service.buildBackupPayload();
      final exportedLyrics =
          payload['lyrics'] as Map<String, dynamic>? ?? const {};

      expect(exportedLyrics.containsKey('/music/traversal.mp3'), isFalse);
    });
  });

  // ===========================================================================
  // Group 3: Invalid, Missing-Field & Out-of-Bounds Backup Inputs
  // ===========================================================================
  group('3. Invalid, Missing-Field & Out-of-Bounds Backup Inputs', () {
    test(
        'rejects malformed/truncated JSON, JSON array/primitive roots, and empty input without mutating state',
        () async {
      final db = await createTempDb('malformed_json.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_malformed');

      await songRepo.upsertSongs([
        _makeSong('keep', filePath: '/music/keep.mp3', isFavorite: true),
      ]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_language', 'vi');

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      const badInputs = <String>[
        '',
        '   \n\t  ',
        '{"version": 2, "favorites": [', // truncated
        '[1, 2, 3]', // JSON array root
        '"hello"', // primitive string root
        '42', // primitive number root
        'null', // null root
        'true', // bool root
      ];

      for (final raw in badInputs) {
        await expectLater(
          () => service.restoreFromJsonString(raw),
          throwsFormatException,
          reason: 'Input should be rejected: $raw',
        );
      }

      expect((await songRepo.getSongById('keep'))?.isFavorite, isTrue);
      expect(prefs.getString('settings_language'), 'vi');
    });

    test('handles minimal payload with all optional sections omitted and skips malformed list items',
        () async {
      final db = await createTempDb('missing_sections.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_missing');

      await songRepo.upsertSongs([
        _makeSong('s1', title: 'Keep Tag', filePath: '/music/s1.mp3'),
      ]);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      // Minimal valid v2 object with no optional sections at all.
      final minimalRes = await service.restoreFromJsonString('{"version": 2}');
      expect(minimalRes.playlistsRestored, 0);
      expect(minimalRes.favoritesRestored, 0);
      expect(minimalRes.metadataRestored, 0);
      expect(minimalRes.lyricsRestored, 0);

      // Malformed items inside sections are safely skipped without crashing.
      final noisyPayload = jsonEncode({
        'version': 2,
        'favorites': [null, 123, '', '/music/nonexistent.mp3'],
        'songStats': [null, 'bad', {'filePath': ''}, {'playCount': 10}],
        'playlists': [
          null,
          'bad',
          {'id': '', 'name': 'Missing Id'},
          {'id': 'p_blank_name', 'name': '   '},
          {'id': 'p_ok', 'name': 'Valid Shell', 'songPaths': [null, 42]},
        ],
        'playbackPositions': [
          null,
          {'filePath': '/music/s1.mp3', 'positionMs': -100},
          {'filePath': '/music/s1.mp3', 'positionMs': 0},
        ],
        'history': [
          null,
          {'filePath': '/music/s1.mp3', 'playedAt': 'not-a-date'},
        ],
        'songMetadata': [
          null,
          'bad',
          {'filePath': '   ', 'title': 'Ignored'},
        ],
        'equalizer': 'not-a-map',
        'settings': 'not-a-map',
        'lyrics': 'not-a-map',
      });

      final noisyRes = await service.restoreFromJsonString(noisyPayload);
      expect(noisyRes.playlistsRestored, 1);
      expect(noisyRes.favoritesRestored, 0);
      expect(noisyRes.metadataRestored, 0);
      expect(noisyRes.lyricsRestored, 0);
      expect((await songRepo.getSongById('s1'))?.title, 'Keep Tag');
      expect(await db.select(db.playbackPositions).get(), isEmpty);
      expect(await db.select(db.recentlyPlayedHistory).get(), isEmpty);
    });

    test(
        'clamps/sanitizes out-of-bounds settings, 64-band EQ, oversized tags, and invalid enums without erasing existing valid prefs',
        () async {
      final db = await createTempDb('oob_inputs.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_oob');

      await songRepo.upsertSongs([
        _makeSong(
          'tag_s1',
          title: 'Original Title',
          artist: 'Original Artist',
          year: 2021,
          trackNumber: 5,
          discNumber: 2,
          filePath: '/music/tag_s1.mp3',
        ),
        _makeSong(
          'tag_s2',
          title: 'Tag S2',
          year: 2020,
          trackNumber: 3,
          discNumber: 1,
          filePath: '/music/tag_s2.mp3',
        ),
        _makeSong(
          'tag_s3',
          title: 'Tag S3',
          year: 2019,
          trackNumber: 8,
          discNumber: 2,
          filePath: '/music/tag_s3.mp3',
        ),
      ]);

      // Pre-seed valid enums to confirm invalid enums in backup do NOT overwrite them.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'dark');
      await prefs.setString('settings_language', 'vi');
      await prefs.setString('settings_default_repeat', 'all');

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      final oobPayload = jsonEncode({
        'version': 2,
        'settings': {
          'settings_glass_blur': 9999,
          'settings_glass_opacity': -5,
          'settings_glow_intensity': 50.0,
          'settings_lyrics_animation_speed': 0.01,
          'settings_background_blur_intensity': -10.0,
          'lyrics_delay_ms': -999999,
          'settings_theme_mode': 'neon',
          'settings_language': 'fr',
          'settings_default_repeat': 'forever',
        },
        'equalizer': {
          'enabled': true,
          'currentPreset': 'X' * 100,
          'bands': List<double>.generate(
            64,
            (i) => i.isEven ? 999.0 : -999.0,
          ),
          'bassBoost': 99.0,
          'virtualizer': -99.0,
          'reverb': 1.5,
        },
        'songMetadata': [
          {
            'filePath': '/music/tag_s1.mp3',
            'title': 'T' * 400,
            'artist': '   ', // blank -> ignored, keeps Original Artist
            'album': 'A' * 300,
            'year': 'NaN', // non-num -> ignored, keeps 2021
            'trackNumber': null, // null -> ignored, keeps 5
            'discNumber': 'invalid', // non-num -> ignored, keeps 2
          },
          {
            'filePath': '/music/tag_s2.mp3',
            'year': 999999,
            'trackNumber': 50000,
            'discNumber': 5000,
          },
          {
            'filePath': '/music/tag_s3.mp3',
            'year': -50,
            'trackNumber': -5,
            'discNumber': -2,
          },
        ],
      });

      final res = await service.restoreFromJsonString(oobPayload);
      expect(res.metadataRestored, 2);

      // Settings bounds & invalid enum rejection (pre-existing valid values preserved).
      expect(prefs.getDouble('settings_glass_blur'), 30.0);
      expect(prefs.getDouble('settings_glass_opacity'), 0.05);
      expect(prefs.getDouble('settings_glow_intensity'), 1.0);
      expect(prefs.getDouble('settings_lyrics_animation_speed'), 0.7);
      expect(prefs.getDouble('settings_background_blur_intensity'), 0.0);
      expect(prefs.getInt('lyrics_delay_ms'), -3000);
      expect(prefs.getString('settings_theme_mode'), 'dark');
      expect(prefs.getString('settings_language'), 'vi');
      expect(prefs.getString('settings_default_repeat'), 'all');

      // EQ capped at 32 bands, gains clamped to +/-24 dB, preset <= 64 chars.
      final eq = await EqualizerService.forTesting().loadState();
      expect(eq.bands, hasLength(32));
      expect(eq.bands[0], EqualizerState.maxHardwareGainDb);
      expect(eq.bands[1], EqualizerState.minHardwareGainDb);
      expect(eq.currentPreset.length, 64);
      expect(eq.bassBoost, 1.0);
      expect(eq.virtualizer, 0.0);
      expect(eq.reverb, 1.0);

      // Song metadata truncation & bounds.
      final s1 = await songRepo.getSongById('tag_s1');
      expect(s1?.title.length, 256);
      expect(s1?.artist, 'Original Artist');
      expect(s1?.album.length, 256);
      expect(s1?.year, 2021);
      expect(s1?.trackNumber, 5);
      expect(s1?.discNumber, 2);

      final s2 = await songRepo.getSongById('tag_s2');
      expect(s2?.year, 9999);
      expect(s2?.trackNumber, 9999);
      expect(s2?.discNumber, 999);

      // _sanitizeBoundedInt returns null for negative integers, preserving prior valid tags.
      final s3 = await songRepo.getSongById('tag_s3');
      expect(s3?.year, 2019);
      expect(s3?.trackNumber, 8);
      expect(s3?.discNumber, 2);
    });

    test(
        'exportAndShareBackup retains at most 5 backup files, preserves unrelated files, and leaves no .tmp.* orphans',
        () async {
      final db = await createTempDb('backup_pruning.sqlite');
      final docsDir = createTempSubdir('docs_pruning');

      // Seed 7 old backup files with distinct modification timestamps + 1 unrelated JSON.
      final baseMod = DateTime(2026, 1, 1, 12, 0, 0);
      for (var i = 1; i <= 7; i++) {
        final f = File(p.join(docsDir.path, 'paws_music_backup_1000$i.json'));
        await f.writeAsString('{"version": 2}', flush: true);
        await f.setLastModified(baseMod.add(Duration(minutes: i)));
      }
      final unrelated = File(p.join(docsDir.path, 'custom_notes.json'));
      await unrelated.writeAsString('{"keep": true}', flush: true);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      final exportedFile = await service.exportAndShareBackup();

      expect(await exportedFile.exists(), isTrue);
      expect(shareCalls, hasLength(1));
      final args = shareCalls.single.arguments as Map<dynamic, dynamic>;
      expect(args['text'], 'Pawse Library Backup');
      expect(args['paths'], [exportedFile.path]);

      final remainingBackupFiles = docsDir
          .listSync()
          .whereType<File>()
          .where(
            (f) =>
                p.basename(f.path).startsWith('paws_music_backup_') &&
                f.path.endsWith('.json'),
          )
          .map((f) => p.basename(f.path))
          .toSet();

      // New exported file + 4 newest pre-existing files (4, 5, 6, 7) = 5 total.
      expect(remainingBackupFiles, hasLength(5));
      expect(remainingBackupFiles, contains(p.basename(exportedFile.path)));
      expect(
        remainingBackupFiles,
        containsAll([
          'paws_music_backup_10004.json',
          'paws_music_backup_10005.json',
          'paws_music_backup_10006.json',
          'paws_music_backup_10007.json',
        ]),
      );
      expect(remainingBackupFiles, isNot(contains('paws_music_backup_10001.json')));
      expect(remainingBackupFiles, isNot(contains('paws_music_backup_10002.json')));
      expect(remainingBackupFiles, isNot(contains('paws_music_backup_10003.json')));

      // Unrelated file untouched & zero .tmp.* orphans.
      expect(await unrelated.exists(), isTrue);
      final tmpOrphans = docsDir
          .listSync(recursive: true)
          .where((e) => e.path.contains('.tmp.'))
          .toList();
      expect(tmpOrphans, isEmpty);
    });
  });

  // ===========================================================================
  // Group 4: Full File-Backed Round-Trip (DB #1 -> Export -> Fresh DB #2 -> Import -> Compare)
  // ===========================================================================
  group('4. Full File-Backed Round-Trip', () {
    test(
        'DB #1 -> exportAndShareBackup -> close -> Fresh DB #2 -> importBackupFromPicker -> deep field-by-field comparison',
        () async {
      final db1File = File(p.join(tempRoot.path, 'roundtrip_db1.sqlite'));
      final db2File = File(p.join(tempRoot.path, 'roundtrip_db2.sqlite'));
      final docs1 = createTempSubdir('docs_rt_1');
      final docs2 = createTempSubdir('docs_rt_2');
      final lyrics1 = Directory(p.join(docs1.path, 'lyrics'))
        ..createSync(recursive: true);

      // --- Populate DB #1 ---
      final db1 = await _openFileBackedDb(db1File);
      openedDbs.add(db1);
      final songRepo1 = SongRepository(db1);
      final playlistRepo1 = PlaylistRepository(db1);
      final historyRepo1 = HistoryRepository(db1);
      final settingsRepo1 = SettingsRepository(
        database: db1,
        albumRepository: AlbumRepository(db1),
        artistRepository: ArtistRepository(db1),
        playlistRepository: playlistRepo1,
        songRepository: songRepo1,
      );
      final lyricsRepo1 = LyricsRepository(
        autoFetchByDefault: false,
        lyricsDirProvider: () async => lyrics1,
      );

      final lastPlayedA = DateTime(2026, 11, 20, 18, 30, 0);
      final lastPlayedB = DateTime(2026, 12, 1, 22, 15, 0);
      final posTimeA = DateTime(2026, 12, 10, 20, 0, 0);
      final posTimeB = DateTime(2026, 12, 11, 21, 30, 0);
      final plCreated1 = DateTime(2025, 3, 15, 10, 20, 0);
      final plCreated2 = DateTime(2026, 1, 2, 8, 0, 0);

      await songRepo1.upsertSongs([
        _makeSong(
          'src_a',
          title: 'Đêm Đông Hà Nội',
          artist: 'Nguyễn Văn Thương',
          album: 'Nhạc Tiền Chiến',
          albumArtist: 'Various Artists',
          genre: 'Trữ Tình',
          year: 1945,
          trackNumber: 3,
          discNumber: 1,
          filePath: '/storage/emulated/0/Music/Viet/dem_dong.flac',
          playCount: 42,
          isFavorite: true,
          lastPlayed: lastPlayedA,
        ),
        _makeSong(
          'src_b',
          title: 'Midnight Synth (Extended)',
          artist: 'Kavinsky',
          album: 'OutRun',
          albumArtist: 'Kavinsky',
          genre: 'Synthwave',
          year: 2013,
          trackNumber: 1,
          discNumber: 2,
          filePath: '/storage/emulated/0/Music/Synth/nightcall.mp3',
          playCount: 15,
          isFavorite: false,
          lastPlayed: lastPlayedB,
        ),
        _makeSong(
          'src_c',
          title: 'Quiet Harbor',
          artist: 'Nils Frahm',
          album: 'Spaces',
          albumArtist: 'Nils Frahm',
          genre: 'Modern Classical',
          year: 2013,
          trackNumber: 4,
          discNumber: 1,
          filePath: '/storage/emulated/0/Music/Classical/harbor.flac',
          playCount: 0,
          isFavorite: true,
          lastPlayed: null,
        ),
        _makeSong(
          'src_d',
          title: 'Driftwood',
          artist: 'Ambient Lab',
          album: 'Deep Sleep',
          albumArtist: 'Ambient Lab',
          genre: 'Ambient',
          year: 2024,
          trackNumber: 9,
          discNumber: 1,
          filePath: '/storage/emulated/0/Music/Ambient/driftwood.ogg',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        ),
      ]);

      // Playlists with exact order & metadata.
      await db1.into(db1.playlists).insert(
            PlaylistsCompanion(
              id: const Value('pl_viet_mix'),
              name: const Value('Nhạc Việt Tuyển Chọn'),
              description: const Value('Nghe lúc đêm muộn'),
              cover: const Value('/covers/viet.jpg'),
              createdAt: Value(plCreated1),
            ),
          );
      await playlistRepo1.addSongToPlaylist('pl_viet_mix', 'src_c');
      await playlistRepo1.addSongToPlaylist('pl_viet_mix', 'src_a');
      await playlistRepo1.addSongToPlaylist('pl_viet_mix', 'src_b');

      await db1.into(db1.playlists).insert(
            PlaylistsCompanion(
              id: const Value('pl_drive'),
              name: const Value('Night Drive'),
              description: const Value(''),
              cover: const Value(null),
              createdAt: Value(plCreated2),
            ),
          );
      await playlistRepo1.addSongToPlaylist('pl_drive', 'src_b');
      await playlistRepo1.addSongToPlaylist('pl_drive', 'src_d');

      // Playback positions.
      await db1.into(db1.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('src_a'),
              positionMs: const Value(92500),
              lastUpdated: Value(posTimeA),
            ),
          );
      await db1.into(db1.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('src_b'),
              positionMs: const Value(145000),
              lastUpdated: Value(posTimeB),
            ),
          );

      // History entries.
      final histTimes = [
        DateTime(2026, 12, 10, 19, 0, 0),
        DateTime(2026, 12, 10, 19, 5, 0),
        DateTime(2026, 12, 11, 21, 0, 0),
      ];
      await historyRepo1.recordPlayedSong('src_a', playedAt: histTimes[0]);
      await historyRepo1.recordPlayedSong('src_b', playedAt: histTimes[1]);
      await historyRepo1.recordPlayedSong('src_c', playedAt: histTimes[2]);

      // Note: recordPlayedSong updates lastPlayed, so capture exact source snapshot!
      final expectedSongsByPath = {
        for (final s in await songRepo1.getAllSongs()) s.filePath.toLowerCase(): s,
      };

      // Settings & Equalizer.
      await settingsRepo1.setThemeMode(ThemeMode.dark);
      await settingsRepo1.setLanguage(AppLanguage.vi);
      await settingsRepo1.saveAppearanceSettings(
        const AppearanceSettings(
          usePureBlack: true,
          useGlassEffect: false,
          glassBlur: 18.5,
          glassOpacity: 0.28,
          enableLyricsAnimation: false,
          reduceMotion: true,
          glowIntensity: 0.55,
          lyricsAnimationSpeed: 1.15,
          backgroundBlurIntensity: 0.85,
        ),
      );
      await settingsRepo1.savePlaybackSettings(
        const PlaybackSettings(
          resumePlayback: false,
          autoPlay: true,
          rememberQueue: false,
          defaultShuffle: true,
          defaultRepeat: 'all',
          enableNotification: false,
        ),
      );
      await lyricsRepo1.setLyricsDelayMs(450);

      const expectedEq = EqualizerState(
        enabled: true,
        currentPreset: 'Night Drive EQ',
        bands: [4.5, 2.0, -1.0, 1.5, 3.0, 4.0, -0.5],
        bassBoost: 0.7,
        virtualizer: 0.35,
        reverb: 0.2,
      );
      await EqualizerService.forTesting().saveState(expectedEq);

      // Lyrics files (UTF-8 Vietnamese + Latin-1 French).
      const expectedLrcA = '[00:05.00]Chiều chưa đi màn đêm buông xuống';
      const expectedLrcB = '[00:10.00]Café au lait - résumé';
      await File(p.join(lyrics1.path, 'src_a.lrc'))
          .writeAsString(expectedLrcA, encoding: utf8, flush: true);
      await File(p.join(lyrics1.path, 'src_b.lrc'))
          .writeAsBytes(latin1.encode(expectedLrcB), flush: true);

      // --- Export real backup file & close DB #1 ---
      final service1 = BackupService(
        db1,
        documentsDirProvider: () async => docs1,
      );
      final backupFile = await service1.exportAndShareBackup();
      expect(await backupFile.exists(), isTrue);

      await db1.close();
      openedDbs.remove(db1);

      // --- Prepare clean device state + fresh DB #2 with re-scanned base songs ---
      SharedPreferences.setMockInitialValues({});
      var db2 = await _openFileBackedDb(db2File);
      openedDbs.add(db2);
      final songRepo2 = SongRepository(db2);

      // Different song IDs & one different-cased filePath to prove path-based matching!
      await songRepo2.upsertSongs([
        _makeSong(
          'fresh_a',
          title: 'dem_dong',
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          albumArtist: 'Unknown Artist',
          genre: 'Unknown Genre',
          year: 0,
          trackNumber: 0,
          discNumber: 0,
          filePath: '/STORAGE/EMULATED/0/MUSIC/VIET/DEM_DONG.FLAC',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        ),
        _makeSong(
          'fresh_b',
          title: 'nightcall',
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          albumArtist: 'Unknown Artist',
          genre: 'Unknown Genre',
          year: 0,
          trackNumber: 0,
          discNumber: 0,
          filePath: '/storage/emulated/0/Music/Synth/nightcall.mp3',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        ),
        _makeSong(
          'fresh_c',
          title: 'harbor',
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          albumArtist: 'Unknown Artist',
          genre: 'Unknown Genre',
          year: 0,
          trackNumber: 0,
          discNumber: 0,
          filePath: '/storage/emulated/0/Music/Classical/harbor.flac',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        ),
        _makeSong(
          'fresh_d',
          title: 'driftwood',
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          albumArtist: 'Unknown Artist',
          genre: 'Unknown Genre',
          year: 0,
          trackNumber: 0,
          discNumber: 0,
          filePath: '/storage/emulated/0/Music/Ambient/driftwood.ogg',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        ),
      ]);

      // Import via importBackupFromPicker using the real exported JSON file.
      FilePickerPlatform.instance = _FakeFilePickerPlatform([
        _FakePlatformFile(backupFile),
      ]);

      final service2 = BackupService(
        db2,
        documentsDirProvider: () async => docs2,
      );
      final restoreRes = await service2.importBackupFromPicker();
      expect(restoreRes, isNotNull);
      expect(restoreRes!.playlistsRestored, 2);
      expect(restoreRes.favoritesRestored, 2);
      expect(restoreRes.metadataRestored, 4);
      expect(restoreRes.lyricsRestored, 2);

      // Close and REOPEN DB #2 from disk to confirm durable SQLite persistence.
      await db2.close();
      openedDbs.remove(db2);
      db2 = await _openFileBackedDb(db2File);
      openedDbs.add(db2);

      // --- Deep field-by-field comparison ---
      final restoredSongs = await SongRepository(db2).getAllSongs();
      expect(restoredSongs, hasLength(4));
      for (final actual in restoredSongs) {
        final expected = expectedSongsByPath[actual.filePath.toLowerCase()]!;
        expect(actual.title, expected.title);
        expect(actual.artist, expected.artist);
        expect(actual.album, expected.album);
        expect(actual.albumArtist, expected.albumArtist);
        expect(actual.genre, expected.genre);
        expect(actual.year, expected.year);
        expect(actual.trackNumber, expected.trackNumber);
        expect(actual.discNumber, expected.discNumber);
        expect(actual.isFavorite, expected.isFavorite);
        expect(actual.playCount, expected.playCount);
        expect(actual.lastPlayed, expected.lastPlayed);
      }

      // Playlists & exact song order.
      final plRepo2 = PlaylistRepository(db2);
      final plViet = await plRepo2.getPlaylistWithSongs('pl_viet_mix');
      expect(plViet, isNotNull);
      expect(plViet!.name, 'Nhạc Việt Tuyển Chọn');
      expect(plViet.description, 'Nghe lúc đêm muộn');
      expect(plViet.cover, '/covers/viet.jpg');
      expect(plViet.songs.map((s) => s.id).toList(), ['fresh_c', 'fresh_a', 'fresh_b']);
      final plVietRow = await (db2.select(db2.playlists)
            ..where((t) => t.id.equals('pl_viet_mix')))
          .getSingle();
      expect(plVietRow.createdAt, plCreated1);

      final plDrive = await plRepo2.getPlaylistWithSongs('pl_drive');
      expect(plDrive, isNotNull);
      expect(plDrive!.name, 'Night Drive');
      expect(plDrive.description, '');
      expect(plDrive.cover, isNull);
      expect(plDrive.songs.map((s) => s.id).toList(), ['fresh_b', 'fresh_d']);
      final plDriveRow = await (db2.select(db2.playlists)
            ..where((t) => t.id.equals('pl_drive')))
          .getSingle();
      expect(plDriveRow.createdAt, plCreated2);

      // Playback positions.
      final restoredPositions = await db2.select(db2.playbackPositions).get();
      final posById = {for (final pos in restoredPositions) pos.songId: pos};
      expect(posById.keys.toSet(), {'fresh_a', 'fresh_b'});
      expect(posById['fresh_a']!.positionMs, 92500);
      expect(posById['fresh_a']!.lastUpdated, posTimeA);
      expect(posById['fresh_b']!.positionMs, 145000);
      expect(posById['fresh_b']!.lastUpdated, posTimeB);

      // History.
      final restoredHist = await (db2.select(db2.recentlyPlayedHistory)
            ..orderBy([
              (t) =>
                  OrderingTerm(expression: t.playedAt, mode: OrderingMode.asc),
            ]))
          .get();
      expect(restoredHist, hasLength(3));
      expect(restoredHist.map((h) => h.songId).toList(), ['fresh_a', 'fresh_b', 'fresh_c']);
      expect(restoredHist.map((h) => h.playedAt).toList(), histTimes);

      // Settings.
      final settingsRepo2 = SettingsRepository(
        database: db2,
        albumRepository: AlbumRepository(db2),
        artistRepository: ArtistRepository(db2),
        playlistRepository: plRepo2,
        songRepository: SongRepository(db2),
      );
      expect(await settingsRepo2.getThemeMode(), ThemeMode.dark);
      expect(await settingsRepo2.getLanguage(), AppLanguage.vi);
      final app2 = await settingsRepo2.getAppearanceSettings();
      expect(app2.usePureBlack, isTrue);
      expect(app2.useGlassEffect, isFalse);
      expect(app2.glassBlur, 18.5);
      expect(app2.glassOpacity, 0.28);
      expect(app2.enableLyricsAnimation, isFalse);
      expect(app2.reduceMotion, isTrue);
      expect(app2.glowIntensity, 0.55);
      expect(app2.lyricsAnimationSpeed, 1.15);
      expect(app2.backgroundBlurIntensity, 0.85);
      final play2 = await settingsRepo2.getPlaybackSettings();
      expect(play2.resumePlayback, isFalse);
      expect(play2.autoPlay, isTrue);
      expect(play2.rememberQueue, isFalse);
      expect(play2.defaultShuffle, isTrue);
      expect(play2.defaultRepeat, 'all');
      expect(play2.enableNotification, isFalse);
      expect(
        await LyricsRepository(autoFetchByDefault: false).getLyricsDelayMs(),
        450,
      );

      // Equalizer.
      final eq2 = await EqualizerService.forTesting().loadState();
      expect(eq2.enabled, expectedEq.enabled);
      expect(eq2.currentPreset, expectedEq.currentPreset);
      expect(eq2.bands, expectedEq.bands);
      expect(eq2.bassBoost, expectedEq.bassBoost);
      expect(eq2.virtualizer, expectedEq.virtualizer);
      expect(eq2.reverb, expectedEq.reverb);

      // Lyrics files mapped to DB #2's new song IDs, with zero .tmp.* orphans.
      final lyrics2 = Directory(p.join(docs2.path, 'lyrics'));
      expect(
        await File(p.join(lyrics2.path, 'fresh_a.lrc'))
            .readAsString(encoding: utf8),
        expectedLrcA,
      );
      expect(
        await File(p.join(lyrics2.path, 'fresh_b.lrc'))
            .readAsString(encoding: utf8),
        expectedLrcB,
      );
      expect(
        lyrics2.listSync().where((e) => e.path.contains('.tmp.')),
        isEmpty,
      );

      // PRAGMA integrity & FK check clean on DB #2.
      final fkViolations =
          await db2.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkViolations, isEmpty);
    });

    test(
        'importing real backup into an empty DB #2 (0 matching songs) succeeds gracefully with ZERO orphan entries',
        () async {
      final db1 = await createTempDb('empty_target_src.sqlite');
      final db2 = await createTempDb('empty_target_dst.sqlite');
      final docs1 = createTempSubdir('docs_empty_src');
      final docs2 = createTempSubdir('docs_empty_dst');
      final lyrics1 = Directory(p.join(docs1.path, 'lyrics'))
        ..createSync(recursive: true);

      await SongRepository(db1).upsertSongs([
        _makeSong(
          's1',
          filePath: '/music/only_in_db1.mp3',
          playCount: 10,
          isFavorite: true,
        ),
      ]);
      final plId = await PlaylistRepository(db1).createPlaylist(
        name: 'DB1 Playlist',
        description: 'Has unmatchable songs',
      );
      await PlaylistRepository(db1).addSongToPlaylist(plId, 's1');
      await PlaybackPositionRepository(db1).savePosition('s1', 30000);
      await HistoryRepository(db1).recordPlayedSong('s1');
      await File(p.join(lyrics1.path, 's1.lrc'))
          .writeAsString('[00:00.00]Orphan check', flush: true);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'dark');
      await EqualizerService.forTesting().saveState(
        const EqualizerState(currentPreset: 'Pop', bassBoost: 0.5),
      );

      final service1 = BackupService(
        db1,
        documentsDirProvider: () async => docs1,
      );
      final payloadJson = jsonEncode(await service1.buildBackupPayload());

      // Reset prefs and import into completely empty DB #2.
      SharedPreferences.setMockInitialValues({});
      final service2 = BackupService(
        db2,
        documentsDirProvider: () async => docs2,
      );
      final res = await service2.restoreFromJsonString(payloadJson);

      expect(res.favoritesRestored, 0);
      expect(res.metadataRestored, 0);
      expect(res.lyricsRestored, 0);
      expect(res.playlistsRestored, 1);

      // Zero songs, zero orphan playlist entries, zero orphan history/positions.
      expect(await db2.select(db2.musicSongs).get(), isEmpty);
      expect(await db2.select(db2.playlistEntries).get(), isEmpty);
      expect(await db2.select(db2.recentlyPlayedHistory).get(), isEmpty);
      expect(await db2.select(db2.playbackPositions).get(), isEmpty);

      final pl2 = await PlaylistRepository(db2).getPlaylistWithSongs(plId);
      expect(pl2, isNotNull);
      expect(pl2!.name, 'DB1 Playlist');
      expect(pl2.songs, isEmpty);

      // Settings & EQ still restore cleanly even without local songs.
      expect(
        (await SharedPreferences.getInstance()).getString('settings_theme_mode'),
        'dark',
      );
      expect((await EqualizerService.forTesting().loadState()).currentPreset, 'Pop');

      final fkViolations =
          await db2.customSelect('PRAGMA foreign_key_check;').get();
      expect(fkViolations, isEmpty);
    });
  });

  // ===========================================================================
  // Group 5: Mid-Restore Failure Atomicity (Zero Data Loss Requirement)
  // ===========================================================================
  group('5. Mid-Restore Failure Atomicity', () {
    test(
        'mid-transaction SQLite failure (trigger abort in Step 5 after Steps 1-4 ran) rolls back ALL DB changes and leaves prefs & lyrics untouched',
        () async {
      final db = await createTempDb('atomic_trigger_abort.sqlite');
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);
      final docsDir = createTempSubdir('docs_atomic_db');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      // Seed pre-existing state that MUST survive a failed restore intact.
      await songRepo.upsertSongs([
        _makeSong(
          'existing_s1',
          title: 'Pre-existing Title',
          artist: 'Pre-existing Artist',
          filePath: '/music/existing_s1.mp3',
          playCount: 4,
          isFavorite: false,
        ),
      ]);
      final prePlId = await playlistRepo.createPlaylist(
        name: 'Pre-existing Playlist',
        description: 'Must survive',
      );
      await playlistRepo.addSongToPlaylist(prePlId, 'existing_s1');
      await db.into(db.playbackPositions).insert(
            PlaybackPositionsCompanion(
              songId: const Value('existing_s1'),
              positionMs: const Value(11111),
              lastUpdated: Value(DateTime(2025, 1, 1, 12, 0, 0)),
            ),
          );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'light');
      await prefs.setBool('settings_pure_black', false);
      await EqualizerService.forTesting().saveState(
        const EqualizerState(currentPreset: 'Original EQ', bassBoost: 0.1),
      );
      final preLrc = File(p.join(lyricsDir.path, 'existing_s1.lrc'));
      await preLrc.writeAsString('[00:00.00]Pre-existing Lyrics', flush: true);

      // Install SQLite trigger that aborts during Step 5 (history insert),
      // AFTER Steps 1 (favorites), 2 (songStats), 3 (playlists), and 4 (positions) have executed!
      await db.customStatement('''
        CREATE TRIGGER fail_mid_restore_history
        BEFORE INSERT ON recently_played_history
        BEGIN
          SELECT RAISE(ABORT, 'simulated_mid_restore_db_failure');
        END;
      ''');

      final backupPayload = jsonEncode({
        'version': 2,
        'favorites': ['/music/existing_s1.mp3'],
        'songStats': [
          {
            'filePath': '/music/existing_s1.mp3',
            'playCount': 99,
            'isFavorite': true,
          },
        ],
        'playlists': [
          {
            'id': 'pl_from_failed_restore',
            'name': 'Should Be Rolled Back',
            'songPaths': ['/music/existing_s1.mp3'],
          },
        ],
        'playbackPositions': [
          {
            'filePath': '/music/existing_s1.mp3',
            'positionMs': 88888,
            'lastUpdated': DateTime(2026, 12, 1, 12, 0, 0).toIso8601String(),
          },
        ],
        'history': [
          {
            'filePath': '/music/existing_s1.mp3',
            'playedAt': DateTime(2026, 12, 1, 12, 0, 0).toIso8601String(),
          },
        ],
        'songMetadata': [
          {
            'filePath': '/music/existing_s1.mp3',
            'title': 'Mutated Title',
          },
        ],
        'settings': {
          'settings_theme_mode': 'dark',
          'settings_pure_black': true,
        },
        'equalizer': {
          'currentPreset': 'Mutated EQ',
          'bassBoost': 0.95,
        },
        'lyrics': {
          '/music/existing_s1.mp3': '[00:00.00]Overwritten Lyrics',
        },
      });

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      await expectLater(
        () => service.restoreFromJsonString(backupPayload),
        throwsA(anything),
      );

      await db.customStatement('DROP TRIGGER fail_mid_restore_history;');

      // Assert COMPLETE rollback across DB, SharedPreferences, EQ, and lyrics!
      final songAfter = await songRepo.getSongById('existing_s1');
      expect(songAfter?.title, 'Pre-existing Title');
      expect(songAfter?.artist, 'Pre-existing Artist');
      expect(songAfter?.isFavorite, isFalse);
      expect(songAfter?.playCount, 4);

      final playlistsAfter = await playlistRepo.getAllPlaylists();
      expect(playlistsAfter.map((p) => p.id).toList(), [prePlId]);

      final posAfter =
          await PlaybackPositionRepository(db).getPosition('existing_s1');
      expect(posAfter, 11111);

      expect(await db.select(db.recentlyPlayedHistory).get(), isEmpty);

      // SharedPreferences & EQ must NOT have been touched because DB tx failed first.
      expect(prefs.getString('settings_theme_mode'), 'light');
      expect(prefs.getBool('settings_pure_black'), isFalse);
      final eqAfter = await EqualizerService.forTesting().loadState();
      expect(eqAfter.currentPreset, 'Original EQ');
      expect(eqAfter.bassBoost, 0.1);

      // Pre-existing lyrics must NOT have been touched.
      expect(
        await preLrc.readAsString(encoding: utf8),
        '[00:00.00]Pre-existing Lyrics',
      );
    });

    test(
        'mid-transaction TypeError (wrong-typed playlists section after Steps 1-2 mutated DB) rolls back cleanly',
        () async {
      final db = await createTempDb('atomic_type_error.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_atomic_type');

      await songRepo.upsertSongs([
        _makeSong(
          's1',
          filePath: '/music/s1.mp3',
          playCount: 1,
          isFavorite: false,
        ),
      ]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_language', 'en');

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      final brokenPayload = jsonEncode({
        'version': 2,
        'favorites': ['/music/s1.mp3'],
        'songStats': [
          {'filePath': '/music/s1.mp3', 'playCount': 50, 'isFavorite': true},
        ],
        'playlists': {'not': 'a list'}, // triggers TypeError inside transaction
        'settings': {'settings_language': 'vi'},
      });

      await expectLater(
        () => service.restoreFromJsonString(brokenPayload),
        throwsA(isA<TypeError>()),
      );

      final songAfter = await songRepo.getSongById('s1');
      expect(songAfter?.isFavorite, isFalse);
      expect(songAfter?.playCount, 1);
      expect(prefs.getString('settings_language'), 'en');
    });

    test('closed-database failure leaves pre-existing SharedPreferences and lyrics untouched',
        () async {
      final db = await createTempDb('atomic_closed_db.sqlite');
      final docsDir = createTempSubdir('docs_closed_db');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'light');
      await EqualizerService.forTesting().saveState(
        const EqualizerState(currentPreset: 'Safe EQ'),
      );
      final lrc = File(p.join(lyricsDir.path, 's1.lrc'));
      await lrc.writeAsString('[00:00.00]Safe LRC', flush: true);

      await db.close();
      openedDbs.remove(db);

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );
      await expectLater(
        () => service.restoreFromJsonString(
          jsonEncode({
            'version': 2,
            'settings': {'settings_theme_mode': 'dark'},
            'equalizer': {'currentPreset': 'Overwritten'},
          }),
        ),
        throwsA(anything),
      );

      expect(prefs.getString('settings_theme_mode'), 'light');
      expect((await EqualizerService.forTesting().loadState()).currentPreset,
          'Safe EQ');
      expect(await lrc.readAsString(encoding: utf8), '[00:00.00]Safe LRC');
    });

    test(
        'post-DB-commit lyrics I/O failure documents best-effort cross-layer behavior (open MEDIUM atomicity finding)',
        () async {
      final db = await createTempDb('bug2_post_commit_io.sqlite');
      final songRepo = SongRepository(db);
      final docsDir = createTempSubdir('docs_bug2');
      final lyricsDir = Directory(p.join(docsDir.path, 'lyrics'))
        ..createSync(recursive: true);

      await songRepo.upsertSongs([
        _makeSong('s1', filePath: '/music/s1.mp3', isFavorite: false),
        _makeSong('s2', filePath: '/music/s2.mp3', isFavorite: false),
      ]);

      // Pre-existing lyrics for s1, and make s2.lrc an unwritable directory so
      // atomic rename fails mid-way during lyrics restore AFTER DB + prefs + s1.lrc mutated.
      final lrc1 = File(p.join(lyricsDir.path, 's1.lrc'));
      await lrc1.writeAsString('[00:00.00]Old S1 Lyrics', flush: true);
      Directory(p.join(lyricsDir.path, 's2.lrc')).createSync(recursive: true);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('settings_theme_mode', 'light');

      final service = BackupService(
        db,
        documentsDirProvider: () async => docsDir,
      );

      final payload = jsonEncode({
        'version': 2,
        'favorites': ['/music/s1.mp3', '/music/s2.mp3'],
        'settings': {'settings_theme_mode': 'dark'},
        'lyrics': {
          '/music/s1.mp3': '[00:00.00]New S1 Lyrics',
          '/music/s2.mp3': '[00:00.00]New S2 Lyrics',
        },
      });

      // Post-commit prefs/lyrics writes are best-effort and surface warnings
      // without rolling back DB/prefs or crashing headless runs.
      final res = await service.restoreFromJsonString(payload);
      expect(res.favoritesRestored, 2);
      expect(res.lyricsRestored, 1);
      expect(res.hasWarnings, isTrue);
      expect(res.failedOperationsCount, 1);
      expect(res.warnings, hasLength(1));
      expect(res.warnings.single, contains('s2'));

      expect((await songRepo.getSongById('s1'))?.isFavorite, isTrue);
      expect((await songRepo.getSongById('s2'))?.isFavorite, isTrue);
      expect(prefs.getString('settings_theme_mode'), 'dark');
      expect(await lrc1.readAsString(encoding: utf8), '[00:00.00]New S1 Lyrics');

      // Failed atomic write for s2.lrc MUST still clean up its temporary .tmp.* file.
      final tmpOrphans = lyricsDir
          .listSync()
          .where((e) => e.path.contains('.tmp.'))
          .toList();
      expect(tmpOrphans, isEmpty);
    });
  });
}
