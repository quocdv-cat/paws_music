import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/replay_gain_parser.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/metadata/song_credits_service.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/widgets/artwork_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  String genre = 'Indie',
  String? filePath,
  String? artworkPath,
  int playCount = 0,
}) {
  final path = filePath ?? '/storage/emulated/0/Music/$id.mp3';
  return Song(
    id: id,
    title: title ?? 'Track $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: artist ?? 'Artist $id',
    genre: genre,
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 185000,
    filePath: path,
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4500000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 6, 1),
    playCount: playCount,
    isFavorite: false,
  );
}

Uint8List _buildFlacWithVorbisComments(List<String> comments) {
  final block = BytesBuilder();
  // Vendor string ("test")
  final vendor = utf8.encode('test');
  block.add(_u32le(vendor.length));
  block.add(vendor);
  block.add(_u32le(comments.length));
  for (final c in comments) {
    final encoded = utf8.encode(c);
    block.add(_u32le(encoded.length));
    block.add(encoded);
  }
  final payload = block.toBytes();
  final header = BytesBuilder();
  header.add(ascii.encode('fLaC'));
  // Last-metadata-block flag (0x80) | blockType 4 (VORBIS_COMMENT)
  header.addByte(0x80 | 4);
  header.addByte((payload.length >> 16) & 0xFF);
  header.addByte((payload.length >> 8) & 0xFF);
  header.addByte(payload.length & 0xFF);
  header.add(payload);
  return header.toBytes();
}

Uint8List _buildMp4Box(String type, List<int> payload, {bool fullBox = false}) {
  final body = BytesBuilder();
  if (fullBox) {
    body.add([0, 0, 0, 0]);
  }
  body.add(payload);
  final bodyBytes = body.toBytes();
  final size = 8 + bodyBytes.length;
  final out = BytesBuilder();
  out.add(_u32be(size));
  out.add(latin1.encode(type));
  out.add(bodyBytes);
  return out.toBytes();
}

Uint8List _buildMp4WithWriterAndReplayGain() {
  // \xa9wrt item with UTF-8 data atom
  final writerText = utf8.encode('MP4 Writer');
  final writerDataPayload = BytesBuilder()
    ..add([0, 0, 0, 1]) // type 1 UTF-8
    ..add([0, 0, 0, 0]) // locale
    ..add(writerText);
  final writerDataBox = _buildMp4Box('data', writerDataPayload.toBytes());
  final writerItem = _buildMp4Box('\xa9wrt', writerDataBox);

  // \xa9ART item
  final artistText = utf8.encode('MP4 Artist');
  final artistDataPayload = BytesBuilder()
    ..add([0, 0, 0, 1, 0, 0, 0, 0])
    ..add(artistText);
  final artistItem = _buildMp4Box(
    '\xa9ART',
    _buildMp4Box('data', artistDataPayload.toBytes()),
  );

  // ---- iTunes freeform atom for REPLAYGAIN_TRACK_GAIN
  final meanBox = _buildMp4Box('mean', utf8.encode('com.apple.iTunes'), fullBox: true);
  final nameBox = _buildMp4Box('name', utf8.encode('replaygain_track_gain'), fullBox: true);
  final rgPayload = BytesBuilder()
    ..add([0, 0, 0, 1, 0, 0, 0, 0])
    ..add(utf8.encode('-3.75 dB'));
  final rgDataBox = _buildMp4Box('data', rgPayload.toBytes());
  final freeformBox = _buildMp4Box(
    '----',
    (BytesBuilder()
          ..add(meanBox)
          ..add(nameBox)
          ..add(rgDataBox))
        .toBytes(),
  );

  final ilst = _buildMp4Box(
    'ilst',
    (BytesBuilder()
          ..add(writerItem)
          ..add(artistItem)
          ..add(freeformBox))
        .toBytes(),
  );
  final meta = _buildMp4Box('meta', ilst, fullBox: true);
  final udta = _buildMp4Box('udta', meta);
  final moov = _buildMp4Box('moov', udta);
  final ftyp = _buildMp4Box('ftyp', ascii.encode('M4A \x00\x00\x00\x00'));
  return (BytesBuilder()
        ..add(ftyp)
        ..add(moov))
      .toBytes();
}

List<int> _u32le(int v) => [
      v & 0xFF,
      (v >> 8) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 24) & 0xFF,
    ];

List<int> _u32be(int v) => [
      (v >> 24) & 0xFF,
      (v >> 16) & 0xFF,
      (v >> 8) & 0xFF,
      v & 0xFF,
    ];

// Valid 1x1 transparent PNG
final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock(respectInitialIndex: true);

  setUpAll(() {
    justAudioMock.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.example.paws_music/audio_effects'),
      (call) async => {'isHardwareSupported': true},
    );
  });

  tearDown(() {
    ReplayGainParser.contentHeaderReaderForTest = null;
    SongCreditsService.contentHeaderReaderForTest = null;
    AudioPlayerService.instance.queueSongHydrator = null;
  });

  group('Wave 2B: Playlist & SongRepository scaling (P1-7, P1-6, P1-9)', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late PlaylistRepository playlistRepo;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      playlistRepo = PlaylistRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('P1-7: reorderPlaylistSong moves forward/backward & normalizes contiguous 0..N-1', () async {
      final songs = [for (var i = 0; i < 5; i++) _makeSong('s$i')];
      await songRepo.upsertSongs(songs);
      final plId = await playlistRepo.createPlaylist(name: 'Mix');
      final otherPlId = await playlistRepo.createPlaylist(name: 'Other');

      // Insert with deliberately gapped/duplicate positions
      for (var i = 0; i < songs.length; i++) {
        await db.into(db.playlistEntries).insert(
          PlaylistEntriesCompanion(
            playlistId: Value(plId),
            songId: Value('s$i'),
            position: Value(i == 2 ? 1 : i * 10),
          ),
        );
      }
      await playlistRepo.addSongToPlaylist(otherPlId, 's0');

      // With raw positions (0, 10, 1, 30, 40), initial order is [s0, s2, s1, s3, s4].
      // Moving s0 from index 0 -> 3 yields [s2, s1, s3, s0, s4].
      await playlistRepo.reorderPlaylistSong(plId, 's0', 3);
      var loaded = await playlistRepo.getPlaylistWithSongs(plId);
      expect(loaded, isNotNull);
      expect(loaded!.songs.map((s) => s.id).toList(), ['s2', 's1', 's3', 's0', 's4']);

      // Verify persisted raw rows have contiguous positions 0..4
      final rawEntries = await (db.select(db.playlistEntries)
            ..where((e) => e.playlistId.equals(plId))
            ..orderBy([(e) => OrderingTerm.asc(e.position)]))
          .get();
      expect(rawEntries.map((e) => e.position).toList(), [0, 1, 2, 3, 4]);

      // Move s4 from index 4 -> clamped -5 (index 0)
      await playlistRepo.reorderPlaylistSong(plId, 's4', -5);
      loaded = await playlistRepo.getPlaylistWithSongs(plId);
      expect(loaded!.songs.map((s) => s.id).toList(), ['s4', 's2', 's1', 's3', 's0']);

      // Verify other playlist unaffected
      final otherLoaded = await playlistRepo.getPlaylistWithSongs(otherPlId);
      expect(otherLoaded!.songs.map((s) => s.id).toList(), ['s0']);
    });

    test('P1-9: getSongsByIds chunks >500 IDs and preserves request order', () async {
      final songs = [for (var i = 0; i < 620; i++) _makeSong('id_$i')];
      await songRepo.upsertSongs(songs);

      final requested = ['id_619', 'id_10', 'missing_id', 'id_450', 'id_10', 'id_0'];
      final fetched = await songRepo.getSongsByIds(requested);
      expect(fetched.map((s) => s.id).toList(), ['id_619', 'id_10', 'id_450', 'id_10', 'id_0']);

      // Also test full 620 IDs exceeding _chunkSize (400)
      final allIds = songs.reversed.map((s) => s.id).toList();
      final allFetched = await songRepo.getSongsByIds(allIds);
      expect(allFetched.length, 620);
      expect(allFetched.first.id, 'id_619');
      expect(allFetched.last.id, 'id_0');
    });

    test('P1-6/P1-9: searchSongsPage, counts, downloaded queries & smart queue SQL', () async {
      final local1 = _makeSong(
        'loc1',
        title: 'Midnight Rain',
        artist: 'LoFi Collective',
        genre: 'Chill',
        playCount: 5,
      );
      final local2 = _makeSong(
        'loc2',
        title: 'Sunrise Walk',
        artist: 'LoFi Collective',
        genre: 'Chill',
        playCount: 20,
      );
      final downloaded = _makeSong(
        'local_ytm_abc',
        title: 'Midnight Mirage',
        artist: 'Synth Wave',
        genre: 'Synth',
        filePath: '/data/user/0/downloads/abc.m4a',
      );
      final remote = _makeSong(
        'ytm_xyz',
        title: 'Remote Midnight',
        artist: 'Cloud',
        filePath: 'ytm://xyz',
      );
      await songRepo.upsertSongs([local1, local2, downloaded, remote]);

      expect(await songRepo.getLocalDeviceSongCount(), 2);
      expect(await songRepo.getDownloadedSongCount(), 1);
      expect(await songRepo.getDownloadedSongIds(), {'local_ytm_abc'});

      final dlSongs = await songRepo.getDownloadedSongs();
      expect(dlSongs.map((s) => s.id).toList(), ['local_ytm_abc']);

      final searched = await songRepo.searchSongsPage(
        query: 'midnight',
        limit: 10,
        offset: 0,
        sortBy: 'title',
        ascending: true,
      );
      expect(searched.length, 3);

      final smartCandidates = await songRepo.getSmartQueueCandidates(
        seedArtist: 'LoFi Collective',
        seedGenre: 'Chill',
        excludeIds: {'loc1'},
        limit: 5,
      );
      expect(smartCandidates.map((s) => s.id).toList(), contains('loc2'));
      expect(smartCandidates.any((s) => s.id == 'loc1'), isFalse);
    });
  });

  group('Wave 2B: Queue persistence v2 & debounce (P1-8)', () {
    late AudioPlayerService player;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      player = AudioPlayerService.instance;
      player.queueSongHydrator = null;
      await player.ensureInitialized();
      await player.applyPlaybackSettings(rememberQueue: true);
      await player.clearQueue();
    });

    test('saves compact v2 JSON for 5,000 tracks & restores via queueSongHydrator', () async {
      final songs = [
        for (var i = 0; i < 4999; i++) _makeSong('q_$i'),
        _makeSong('ytm_tail', title: 'Online Tail', filePath: 'ytm://tail123'),
      ];
      final dbMap = {for (final s in songs.take(4999)) s.id: s};

      player.queueSongHydrator = (ids) async => {
            for (final id in ids)
              if (dbMap[id] != null) id: dbMap[id]!,
          };
      await player.setQueue(songs, startIndex: 250);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('player_saved_queue');
      expect(raw, isNotNull);
      // Compact payload should avoid full 5,000 JSON copies (<< 500 KB)
      expect(raw!.length, lessThan(200000));

      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['version'], 2);
      expect((decoded['songIds'] as List).length, 5000);
      final inline = decoded['inlineSongs'] as Map<String, dynamic>;
      expect(inline.keys.toList(), ['ytm_tail']);

      // Clear in-memory queue first, then seed prefs with the compact v2 payload
      await player.clearQueue();
      await prefs.setString('player_saved_queue', raw);
      await prefs.setInt('player_saved_index', 250);
      await player.restoreQueueStateForTest(prefs);
      expect(player.currentState.queue.length, 5000);
      expect(player.currentState.currentIndex, 250);
      expect(player.currentState.currentSong?.id, 'q_250');
      expect(player.currentState.queue.last.id, 'ytm_tail');
    });

    test('restores legacy v1 List<Map> queue JSON cleanly', () async {
      await player.clearQueue();
      final legacySongs = [_makeSong('old1'), _makeSong('old2')];
      SharedPreferences.setMockInitialValues({
        'player_saved_queue': jsonEncode(legacySongs.map((s) => s.toJson()).toList()),
        'player_saved_index': 1,
      });
      final prefs = await SharedPreferences.getInstance();
      await player.restoreQueueStateForTest(prefs);
      expect(player.currentState.queue.map((s) => s.id).toList(), ['old1', 'old2']);
      expect(player.currentState.currentIndex, 1);
      expect(player.currentState.currentSong?.id, 'old2');
    });

    test('rememberQueue=false cancels pending debounce timer & keeps prefs clear', () async {
      await player.setQueue([_makeSong('s1')], startIndex: 0);

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('player_saved_queue');

      // Mutate queue to arm the 350ms debounce timer, then immediately disable rememberQueue
      await player.addToQueue(_makeSong('s2'));
      await player.applyPlaybackSettings(rememberQueue: false);

      await Future<void>.delayed(
        AudioPlayerService.queueSaveDebounceDuration + const Duration(milliseconds: 120),
      );
      expect(prefs.getString('player_saved_queue'), isNull);
    });
  });

  group('Wave 2B: Android 10 Scoped Storage & content:// fallbacks (P2-4, P2-5, P2-13)', () {
    test('MusicLibraryService maps albumId to albumart URI & falls back to contentUri', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final songRepo = SongRepository(db);

      final service = MusicLibraryService(
        songRepo,
        checkPermission: () async => true,
        isAndroidOverride: true,
        nativeScanner: () async => [
          {
            'id': 55,
            'contentUri': 'content://media/external/audio/media/55',
            'data': '/nonexistent/scoped/emulated/0/Music/hidden.flac',
            'displayName': 'hidden.flac',
            'title': 'Hidden FLAC',
            'artist': 'Scoped Artist',
            'album': 'Scoped Album',
            'genre': 'Ambient',
            'duration': 210000,
            'size': 24000000,
            'track': 3,
            'year': 2025,
            'mimeType': 'audio/flac',
            'albumId': 987,
          },
        ],
      );

      final scanned = await service.scanDevice();
      expect(scanned.length, 1);
      expect(scanned.first.filePath, 'content://media/external/audio/media/55');
      expect(
        scanned.first.artworkPath,
        'content://media/external/audio/albumart/987',
      );
    });

    test('ReplayGainParser & SongCreditsService parse FLAC and MP4 headers over content://', () async {
      final flacBytes = _buildFlacWithVorbisComments([
        'REPLAYGAIN_TRACK_GAIN=-5.25 dB',
        'ARTIST=FLAC Artist',
        'COMPOSER=FLAC Composer',
        'PRODUCER=FLAC Producer',
      ]);
      final mp4Bytes = _buildMp4WithWriterAndReplayGain();

      ReplayGainParser.contentHeaderReaderForTest = (uri) async =>
          uri.endsWith('/1') ? flacBytes : mp4Bytes;
      SongCreditsService.contentHeaderReaderForTest = (uri) async =>
          uri.endsWith('/1') ? flacBytes : mp4Bytes;

      final flacRg = await ReplayGainParser.parseFile('content://media/external/audio/media/1');
      expect(flacRg.trackGainDb, closeTo(-5.25, 0.001));

      final flacCredits =
          await SongCreditsService.parseLocalAudioFile('content://media/external/audio/media/1');
      expect(flacCredits.artists, contains('FLAC Artist'));
      expect(flacCredits.songwriters, contains('FLAC Composer'));
      expect(flacCredits.producers, contains('FLAC Producer'));

      final mp4Rg = await ReplayGainParser.parseFile('content://media/external/audio/media/2');
      expect(mp4Rg.trackGainDb, closeTo(-3.75, 0.001));

      final mp4Credits =
          await SongCreditsService.parseLocalAudioFile('content://media/external/audio/media/2');
      expect(mp4Credits.artists, contains('MP4 Artist'));
      expect(mp4Credits.songwriters, contains('MP4 Writer'));
    });

    testWidgets('ArtworkImage resolves content:// URI via MediaArtworkHelper channel', (tester) async {
      var calls = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.example.paws_music/media_artwork'),
        (call) async {
          if (call.method == 'extractContentArtwork') {
            calls++;
            return _tinyPng;
          }
          return null;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.example.paws_music/media_artwork'),
          null,
        );
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ArtworkImage(
              artworkPath: 'content://media/external/audio/albumart/42',
              size: 64,
              enableFrameFade: false,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(calls, greaterThanOrEqualTo(1));
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
