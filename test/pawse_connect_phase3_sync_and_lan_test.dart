import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/connect/connect_crypto.dart';
import 'package:paws_music/core/services/connect/connect_key_store.dart';
import 'package:paws_music/core/services/connect/connect_lan_stream.dart';
import 'package:paws_music/core/services/connect/connect_models.dart';
import 'package:paws_music/core/services/connect/connect_playback_executor.dart';
import 'package:paws_music/core/services/connect/connect_sync_engine.dart';
import 'package:paws_music/core/services/connect/pawse_connect_client.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart'
    show InMemoryYouTubeSecureStorage;
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/connect_provider.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _ytmSong(
  String videoId, {
  String title = 'Cloud Track',
  String artist = 'Cloud Artist',
  int duration = 210000,
  bool isFavorite = false,
  int playCount = 0,
  DateTime? lastPlayed,
}) {
  return Song(
    id: 'ytm_$videoId',
    title: title,
    artist: artist,
    album: 'YouTube Music',
    albumArtist: artist,
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: 'ytm://$videoId',
    fileName: '$videoId.webm',
    format: 'YTM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: 'https://lh3.googleusercontent.com/art_$videoId',
    dateAdded: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

Song _localSong(
  String id, {
  required String filePath,
  required String fileName,
  required String title,
  required String artist,
  int duration = 240000,
  bool isFavorite = false,
  int playCount = 0,
  DateTime? lastPlayed,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: 'Local Master',
    albumArtist: artist,
    genre: 'Lossless',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: filePath,
    fileName: fileName,
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 42000000,
    artworkPath: null,
    dateAdded: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

class _FakeAudioService implements AudioPlayerService {
  _FakeAudioService([PlayerStateModel initial = const PlayerStateModel()])
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;
  final List<Song> lastQueuedSongs = <Song>[];

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  @override
  Future<void> setQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool autoSkipOnMissing = false,
  }) async {
    lastQueuedSongs
      ..clear()
      ..addAll(songs);
    final idx = songs.isEmpty ? 0 : startIndex.clamp(0, songs.length - 1);
    _subject.add(
      _subject.value.copyWith(
        queue: List<Song>.from(songs),
        currentIndex: idx,
        currentSong: songs.isEmpty ? null : songs[idx],
      ),
    );
  }

  @override
  Future<void> seek(Duration position) async {
    _subject.add(_subject.value.copyWith(position: position));
  }

  @override
  Future<void> play() async {
    _subject.add(_subject.value.copyWith(isPlaying: true));
  }

  @override
  Future<void> pause() async {
    _subject.add(_subject.value.copyWith(isPlaying: false));
  }

  @override
  Future<void> fadeOutAndPause({
    Duration duration = const Duration(seconds: 10),
  }) async {
    _subject.add(_subject.value.copyWith(isPlaying: false));
  }

  @override
  void dispose() => _subject.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Minimal ConnectHub DO stand-in enforcing live DO allowlist (`COMMAND_ACK`
/// carrier forwarded without epoch check; unknown top-level types rejected).
class _StrictLoopbackConnectRelay {
  late final HttpServer _server;
  final Map<String, WebSocket> peers = <String, WebSocket>{};
  final Map<String, Map<String, dynamic>> peerMeta =
      <String, Map<String, dynamic>>{};
  final List<Map<String, dynamic>> seenEnvelopes = <Map<String, dynamic>>[];

  int epoch = 0;
  String? activeDeviceId;
  int _sessionCounter = 0;

  String get origin => 'http://127.0.0.1:${_server.port}';
  int _now() => DateTime.now().millisecondsSinceEpoch;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handleHttp);
  }

  Future<void> _handleHttp(HttpRequest req) async {
    if (req.uri.path == '/connect/v1/hubs' && req.method == 'POST') {
      await utf8.decoder.bind(req).join();
      req.response
        ..statusCode = 201
        ..write('{"ok":true}');
      await req.response.close();
      return;
    }
    final m = RegExp(r'^/connect/v1/hubs/([^/]+)/ws$').firstMatch(req.uri.path);
    if (m == null) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    final hubId = m.group(1)!;
    final ws = await WebSocketTransformer.upgrade(req);
    ws.add(jsonEncode(<String, dynamic>{
      'v': 1,
      'type': 'CHALLENGE',
      'hubId': hubId,
      'nonce': ConnectCrypto.base64UrlNoPadEncode(ConnectCrypto.randomBytes(32)),
      'serverMs': _now(),
    }));
    String? deviceId;
    ws.listen((dynamic raw) {
      final msg = jsonDecode(raw as String) as Map<String, dynamic>;
      final type = msg['type'] as String;
      if (type == 'PING') {
        final t = _now();
        ws.add(jsonEncode(<String, dynamic>{
          'v': 1,
          'type': 'PONG',
          'seq': msg['seq'],
          't1': msg['t1'],
          't2': t,
          't3': t,
        }));
        return;
      }
      if (type == 'HELLO') {
        deviceId = msg['from'] as String;
        peers[deviceId!] = ws;
        peerMeta[deviceId!] = Map<String, dynamic>.from(msg['device'] as Map);
        if (activeDeviceId == null) {
          activeDeviceId = deviceId;
          epoch = 1;
        }
        ws.add(jsonEncode(<String, dynamic>{
          'v': 1,
          'type': 'WELCOME',
          'hubId': hubId,
          'sessionId': 'ses_${++_sessionCounter}',
          'serverMs': _now(),
          'epoch': epoch,
          'activeDeviceId': activeDeviceId,
          'peers': _peerList(),
        }));
        _broadcastPresence();
        return;
      }
      if (type == 'COMMAND_ACK' || type == 'STATE_SNAPSHOT') {
        seenEnvelopes.add(msg);
        final to = msg['to'] as String?;
        final encoded = jsonEncode(msg);
        if (to != null && to.isNotEmpty) {
          peers[to]?.add(encoded);
        } else {
          for (final e in peers.entries) {
            if (e.key != deviceId) e.value.add(encoded);
          }
        }
      }
    }, onDone: () {
      if (deviceId != null) peers.remove(deviceId);
    });
  }

  List<Map<String, dynamic>> _peerList() => <Map<String, dynamic>>[
        for (final e in peers.entries)
          <String, dynamic>{
            'deviceId': e.key,
            'name': peerMeta[e.key]?['name'] ?? e.key,
            'platform': peerMeta[e.key]?['platform'] ?? 'android',
            'role': e.key == activeDeviceId ? 'active' : 'standby',
            'online': true,
          },
      ];

  void _broadcastPresence() {
    final frame = jsonEncode(<String, dynamic>{
      'v': 1,
      'type': 'PRESENCE',
      'epoch': epoch,
      'activeDeviceId': activeDeviceId,
      'peers': _peerList(),
    });
    for (final ws in peers.values) {
      ws.add(frame);
    }
  }

  Future<void> stop() async {
    for (final ws in List<WebSocket>.from(peers.values)) {
      await ws.close();
    }
    peers.clear();
    await _server.close(force: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  setUp(() {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Phase 3 Phần C — Delta Sync E2EE (LWW, Tombstone, Monotonic, Fallback, Chunking)',
      () {
    test('preserves schemaVersion = 4, SyncTrackRef strips OS paths, and chunker caps <= 49152B',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      expect(db.schemaVersion, 4);

      final local = _localSong(
        'loc_1',
        filePath: r'C:\Users\SecretUser\Music\Private\master.flac',
        fileName: r'C:\Users\SecretUser\Music\Private\master.flac',
        title: 'Studio Master',
        artist: 'Pawse Band',
        duration: 215000,
      );
      final ref = SyncTrackRef.fromSong(local);
      final jsonStr = jsonEncode(ref.toJson());
      expect(ref.source, 'local');
      expect(ref.fileName, 'master.flac');
      expect(jsonStr.contains('SecretUser'), isFalse);
      expect(jsonStr.contains(r'C:\'), isFalse);

      // Generate > 80 KB payload to force multi-chunking <= 49152 UTF-8 bytes
      final bigFavorites = <SyncFavoriteDelta>[
        for (var i = 0; i < 320; i++)
          SyncFavoriteDelta(
            track: SyncTrackRef(
              source: 'ytm',
              videoId: 'vid${i.toString().padLeft(8, '0')}',
              title: 'Chunked Song Title Number $i with Extra Metadata Padding',
              artist: 'Chunked Artist Name $i',
              album: 'Chunked Album Title $i',
              durationMs: 200000 + i,
            ),
            isFavorite: true,
            favoriteUpdatedAtMs: 1800000000000 + i,
            playCount: i + 1,
            lastPlayedAtMs: 1800000000000 + i,
            originDeviceId: 'dev_desktop_01',
          ),
      ];

      final chunks = ConnectSyncChunker.splitIntoChunks(
        syncId: 'sync_big_1',
        generatedAtMs: 1800000100000,
        watermarkMs: 1800000100000,
        favorites: bigFavorites,
        maxChunkBytes: ConnectSyncChunker.defaultMaxChunkBytes,
      );
      expect(chunks.length, greaterThan(1));
      for (var i = 0; i < chunks.length; i++) {
        final bytes = utf8.encode(jsonEncode(chunks[i].toJson())).length;
        expect(bytes, lessThanOrEqualTo(49152));
        expect(chunks[i].chunkIndex, i);
        expect(chunks[i].totalChunks, chunks.length);
      }

      // Out-of-order reassembly
      final reassembler = ConnectSyncReassembler();
      ConnectSyncDelta? reassembled;
      for (final chunk in chunks.reversed) {
        reassembled = reassembler.addChunk(chunk, nowMs: 1800000101000);
      }
      expect(reassembled, isNotNull);
      expect(reassembled!.favorites.length, 320);
    });

    test('applies monotonic playCount/lastPlayed, LWW favorite tie-break, playlist tombstone anti-resurrection, local fallback matcher, history cap 500, positions LWW, and Backup v3 compat',
        () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);
      final engine = ConnectSyncEngine(database: db);

      // Seed local song on Android path and a YTM song
      final localAndroid = _localSong(
        'android_loc_1',
        filePath: '/storage/emulated/0/Music/lossless.flac',
        fileName: 'Lossless.FLAC',
        title: '  Midnight   Dream ',
        artist: 'Synth Wave',
        duration: 240000,
        isFavorite: false,
        playCount: 5,
        lastPlayed: DateTime.fromMillisecondsSinceEpoch(1790000000000),
      );
      final ytm1 = _ytmSong(
        'dQw4w9WgXcQ',
        title: 'Track Alpha',
        isFavorite: true,
        playCount: 10,
        lastPlayed: DateTime.fromMillisecondsSinceEpoch(1795000000000),
      );
      await songRepo.upsertSongs(<Song>[localAndroid, ytm1]);
      await engine.metadataStore
          .saveFavoriteStamp('ytm:dQw4w9WgXcQ', 1800000005000, 'dev_a');

      // Seed a local playlist that will be deleted by remote tombstone
      final plId = await playlistRepo.createPlaylist(name: 'Old Mix');
      await playlistRepo.addSongToPlaylist(plId, ytm1.id);
      await engine.metadataStore
          .savePlaylistStamp(plId, 1800000001000, 'dev_a');

      // Build remote delta from Desktop (different OS path, duration differs by 1500ms <= 2000ms)
      const desktopLocalRef = SyncTrackRef(
        source: 'local',
        title: 'midnight   dream',
        artist: '  SYNTH WAVE ',
        durationMs: 241500, // +1500ms <= 2000ms tolerance!
        fileName: 'lossless.flac',
      );
      const unmatchedLocalRef = SyncTrackRef(
        source: 'local',
        title: 'midnight   dream',
        artist: 'SYNTH WAVE',
        durationMs: 245000, // +5000ms > 2000ms -> MUST NOT match
        fileName: 'lossless.flac',
      );

      final delta1 = ConnectSyncDelta(
        syncId: 'sync_1',
        generatedAtMs: 1800000020000,
        watermarkMs: 1800000020000,
        favorites: <SyncFavoriteDelta>[
          // Matches Android local track via fallback matcher!
          const SyncFavoriteDelta(
            track: desktopLocalRef,
            isFavorite: true,
            favoriteUpdatedAtMs: 1800000010000,
            playCount: 12, // higher than 5 -> 12
            lastPlayedAtMs: 1799000000000, // newer -> wins
            originDeviceId: 'dev_desktop',
          ),
          // Equal timestamp tie-break: dev_z > dev_a -> isFavorite flips false,
          // while lower remote playCount (3 < 10) NEVER decreases local playCount!
          SyncFavoriteDelta(
            track: SyncTrackRef.fromSong(ytm1),
            isFavorite: false,
            favoriteUpdatedAtMs: 1800000005000, // tie with local dev_a!
            playCount: 3, // lower than 10 -> stays 10!
            lastPlayedAtMs: 1790000000000, // older -> stays 1795000000000!
            originDeviceId: 'dev_z',
          ),
          // Unmatched local track (>2s delta) -> skipped safely
          const SyncFavoriteDelta(
            track: unmatchedLocalRef,
            isFavorite: true,
            favoriteUpdatedAtMs: 1800000010000,
            playCount: 99,
            lastPlayedAtMs: 1800000010000,
            originDeviceId: 'dev_desktop',
          ),
        ],
        playlists: <SyncPlaylistDelta>[
          // Tombstone deleting plId
          SyncPlaylistDelta(
            id: plId,
            name: '',
            createdAtMs: 0,
            updatedAtMs: 1800000015000,
            deleted: true,
            deletedAtMs: 1800000015000,
            originDeviceId: 'dev_desktop',
          ),
          // New playlist from desktop containing both YTM + local fallback track
          const SyncPlaylistDelta(
            id: 'pl_remote_uuid_1',
            name: 'Synced Favorites',
            description: 'From Desktop',
            createdAtMs: 1800000000000,
            updatedAtMs: 1800000018000,
            deleted: false,
            entries: <SyncPlaylistEntryDelta>[
              SyncPlaylistEntryDelta(
                position: 0,
                track: SyncTrackRef(
                  source: 'ytm',
                  videoId: '9bZkp7q19f0',
                  title: 'Remote YTM Track',
                  artist: 'Remote Artist',
                  durationMs: 195000,
                ),
              ),
              SyncPlaylistEntryDelta(position: 1, track: desktopLocalRef),
            ],
            originDeviceId: 'dev_desktop',
          ),
        ],
        history: <SyncHistoryDelta>[
          // 520 unique seconds + duplicate within same second -> deduped & capped at 500
          for (var i = 0; i < 520; i++)
            SyncHistoryDelta(
              track: SyncTrackRef.fromSong(ytm1),
              playedAtMs: 1800000000000 + (i * 1000),
            ),
          SyncHistoryDelta(
            track: SyncTrackRef.fromSong(ytm1),
            playedAtMs: 1800000000500, // same second as i=0 -> deduped!
          ),
        ],
        positions: <SyncPositionDelta>[
          const SyncPositionDelta(
            track: desktopLocalRef,
            positionMs: 42000,
            updatedAtMs: 1800000019000,
          ),
        ],
      );

      final report1 = await engine.applyDelta(
        delta1,
        hubId: 'hub_test_1',
        localDeviceId: 'dev_a',
        peerDeviceId: 'dev_desktop',
        nowMs: 1800000020000,
      );
      expect(engine.isApplyingRemoteDelta, isFalse);
      expect(report1.playlistsDeleted, 1);
      expect(report1.playlistsUpserted, 1);
      expect(report1.unmatchedLocalTracks, 1);

      // Verify local fallback match applied stats & favorite without phantom row
      final updatedLocal = await songRepo.getSongById('android_loc_1');
      expect(updatedLocal?.isFavorite, isTrue);
      expect(updatedLocal?.playCount, 12);
      expect(
        updatedLocal?.lastPlayed?.millisecondsSinceEpoch,
        1799000000000,
      );
      expect(await songRepo.getSongCount(), 3); // local + ytm1 + new ytm_9bZkp7q19f0

      // Verify LWW tie-break + monotonic playCount/lastPlayed on ytm1
      final updatedYtm1 = await songRepo.getSongById(ytm1.id);
      expect(updatedYtm1?.isFavorite, isFalse); // dev_z beat dev_a on tie
      expect(updatedYtm1?.playCount, 10); // never decreased to 3
      expect(
        updatedYtm1?.lastPlayed?.millisecondsSinceEpoch,
        1795000000000,
      );

      // Verify deleted playlist gone and synced playlist created with 2 entries
      expect(await playlistRepo.getPlaylistWithSongs(plId), isNull);
      final syncedPl = await playlistRepo.getPlaylistWithSongs('pl_remote_uuid_1');
      expect(syncedPl, isNotNull);
      expect(syncedPl!.songs.map((s) => s.id).toList(), <String>[
        'ytm_9bZkp7q19f0',
        'android_loc_1',
      ]);

      // Verify history capped at 500
      final histCount = (await db.select(db.recentlyPlayedHistory).get()).length;
      expect(histCount, 500);

      // Verify position LWW: older update MUST NOT overwrite newer 42000ms
      final olderPosDelta = ConnectSyncDelta(
        syncId: 'sync_old_pos',
        generatedAtMs: 1800000025000,
        watermarkMs: 1800000025000,
        positions: const <SyncPositionDelta>[
          SyncPositionDelta(
            track: desktopLocalRef,
            positionMs: 1000,
            updatedAtMs: 1800000010000, // older than 1800000019000
          ),
        ],
        // Stale non-deleted playlist MUST NOT resurrect tombstoned plId!
        playlists: <SyncPlaylistDelta>[
          SyncPlaylistDelta(
            id: plId,
            name: 'Zombie Playlist',
            createdAtMs: 1800000000000,
            updatedAtMs: 1800000014000, // older than tombstone 1800000015000
            deleted: false,
            originDeviceId: 'dev_old',
          ),
        ],
      );
      final report2 = await engine.applyDelta(
        olderPosDelta,
        hubId: 'hub_test_1',
        localDeviceId: 'dev_a',
        nowMs: 1800000025000,
      );
      expect(report2.playlistsTombstoneBlocked, 1);
      expect(await playlistRepo.getPlaylistWithSongs(plId), isNull);
      final posRow = await (db.select(db.playbackPositions)
            ..where((p) => p.songId.equals('android_loc_1')))
          .getSingle();
      expect(posRow.positionMs, 42000);

      // Verify tombstone retained >= 30 days (still present at 29d, pruned at 31d)
      final kept = await engine.metadataStore.readPlaylistTombstones(
        pruneNowMs: 1800000015000 + (29 * 24 * 60 * 60 * 1000),
      );
      expect(kept.containsKey(plId), isTrue);
      final pruned = await engine.metadataStore.readPlaylistTombstones(
        pruneNowMs: 1800000015000 + (31 * 24 * 60 * 60 * 1000),
      );
      expect(pruned.containsKey(plId), isFalse);

      // Verify Backup v3 JSON export remains 100% compatible after sync
      final backupPayload = await BackupService(db).buildBackupPayload();
      expect(backupPayload['version'], 3);
      expect((backupPayload['playlists'] as List).length, 1);
      expect((backupPayload['favorites'] as List), contains('/storage/emulated/0/Music/lossless.flac'));
    });

    test('end-to-end 2-device E2EE SYNC_REQUEST -> SYNC_DELTA over COMMAND_ACK carrier on loopback relay',
        () async {
      final relay = _StrictLoopbackConnectRelay();
      await relay.start();
      addTearDown(relay.stop);

      final dbA = AppDatabase.forTesting(NativeDatabase.memory());
      final dbB = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(dbA.close);
      addTearDown(dbB.close);

      final songA = _ytmSong(
        '3JZ_D3ELwOQ',
        title: 'Secret Synced Title',
        isFavorite: true,
        playCount: 7,
      );
      await SongRepository(dbA).upsertSongs(<Song>[songA]);
      final plId = await PlaylistRepository(dbA).createPlaylist(name: 'E2EE Sync Playlist');
      await PlaylistRepository(dbA).addSongToPlaylist(plId, songA.id);

      final audioA = _FakeAudioService();
      final audioB = _FakeAudioService();
      addTearDown(audioA.dispose);
      addTearDown(audioB.dispose);

      final containerA = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(dbA),
          audioPlayerServiceProvider.overrideWithValue(audioA),
          connectKeyStoreProvider.overrideWithValue(
            ConnectKeyStore(secureStorage: InMemoryYouTubeSecureStorage()),
          ),
          connectClientFactoryProvider.overrideWithValue(
            () => PawseConnectClient(
              initialPingCount: 1,
              autoReconnect: false,
            ),
          ),
        ],
      );
      final containerB = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(dbB),
          audioPlayerServiceProvider.overrideWithValue(audioB),
          connectKeyStoreProvider.overrideWithValue(
            ConnectKeyStore(secureStorage: InMemoryYouTubeSecureStorage()),
          ),
          connectClientFactoryProvider.overrideWithValue(
            () => PawseConnectClient(
              initialPingCount: 1,
              autoReconnect: false,
            ),
          ),
        ],
      );
      addTearDown(containerA.dispose);
      addTearDown(containerB.dispose);

      expect(
        await containerA
            .read(connectProvider.notifier)
            .createHub(relayOrigin: relay.origin, deviceName: 'Device A'),
        isTrue,
      );
      final uri = await containerA.read(connectProvider.notifier).buildPairingUri();
      expect(
        await containerB
            .read(connectProvider.notifier)
            .pairFromUri(uri!, deviceName: 'Device B'),
        isTrue,
      );

      final sent = await containerB
          .read(connectProvider.notifier)
          .requestLibrarySync(sinceMs: 0);
      expect(sent, isTrue);

      for (var i = 0; i < 60; i++) {
        final pl = await PlaylistRepository(dbB).getPlaylistWithSongs(plId);
        if (pl != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      final syncedPl = await PlaylistRepository(dbB).getPlaylistWithSongs(plId);
      expect(syncedPl, isNotNull);
      expect(syncedPl!.name, 'E2EE Sync Playlist');
      expect(syncedPl.songs.first.id, 'ytm_3JZ_D3ELwOQ');

      final syncedSong = await SongRepository(dbB).getSongById('ytm_3JZ_D3ELwOQ');
      expect(syncedSong?.isFavorite, isTrue);
      expect(syncedSong?.playCount, 7);

      // Verify outer carrier was COMMAND_ACK and plaintext NEVER leaked to relay
      expect(
        relay.seenEnvelopes.any((e) => e['type'] == 'COMMAND_ACK'),
        isTrue,
      );
      expect(
        relay.seenEnvelopes.any(
          (e) => jsonEncode(e).contains('Secret Synced Title') ||
              jsonEncode(e).contains('E2EE Sync Playlist'),
        ),
        isFalse,
      );
    });
  });

  group('Phase 3 Phần D — LAN Direct Stream Guard, HMAC, mDNS & Loopback 206 Proxy',
      () {
    test('RFC1918 + loopback URL guard blocks WAN/CGNAT/link-local/hostnames/userinfo',
        () {
      const token = 'AbCdEfGh1234567890_-';
      // Allowed RFC1918 + loopback
      for (final ok in <String>[
        'http://10.0.0.5:8080/stream/$token',
        'http://172.16.0.1:4040/stream/$token',
        'http://172.31.255.254:65535/stream/$token',
        'http://192.168.1.42:9876/stream/$token',
        'http://127.0.0.1:51234/stream/$token',
      ]) {
        expect(ConnectLanStreamGuard.isAllowedLanUrl(ok), isTrue, reason: ok);
      }

      // Blocked WAN, CGNAT, link-local, hostnames, IPv6, userinfo, bad scheme/path
      for (final bad in <String>[
        'http://8.8.8.8:8080/stream/$token',
        'http://1.1.1.1:8080/stream/$token',
        'http://100.64.0.1:8080/stream/$token',
        'http://169.254.1.1:8080/stream/$token',
        'http://172.15.255.255:8080/stream/$token',
        'http://172.32.0.1:8080/stream/$token',
        'http://192.169.0.1:8080/stream/$token',
        'http://0.0.0.0:8080/stream/$token',
        'http://010.0.0.1:8080/stream/$token',
        'http://localhost:8080/stream/$token',
        'http://desktop.local:8080/stream/$token',
        'http://[::1]:8080/stream/$token',
        'https://192.168.1.42:8080/stream/$token',
        'http://user:pass@192.168.1.42:8080/stream/$token',
        'http://192.168.1.42:8080/stream/short',
        'http://192.168.1.42:8080/files/$token',
        'http://192.168.1.42:8080/stream/$token?x=1',
      ]) {
        expect(ConnectLanStreamGuard.isAllowedLanUrl(bad), isFalse, reason: bad);
      }
    });

    test('computes 11-char mDNS hh hash & verifies LAN HMAC token in constant time',
        () async {
      const hubId = 'K8yqLXU0CJxI_kt4pPSfcg';
      final hh = ConnectCrypto.computeMdnsHubHash(hubId);
      expect(hh.length, 11);
      expect(hh.contains(hubId), isFalse);
      expect(RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(hh), isTrue);

      final kMac = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
      final token = await ConnectCrypto.computeLanStreamHmacToken(
        kMac: kMac,
        hubId: hubId,
        sessionNonce: 'nonce_session_01',
        trackId: 'loc_track_42',
        expMs: 1900000000000,
      );
      expect(
        await ConnectCrypto.verifyLanStreamHmacToken(
          kMac: kMac,
          hubId: hubId,
          sessionNonce: 'nonce_session_01',
          trackId: 'loc_track_42',
          expMs: 1900000000000,
          providedToken: token,
        ),
        isTrue,
      );
      // Tampered trackId / expMs / token rejected
      expect(
        await ConnectCrypto.verifyLanStreamHmacToken(
          kMac: kMac,
          hubId: hubId,
          sessionNonce: 'nonce_session_01',
          trackId: 'loc_track_99',
          expMs: 1900000000000,
          providedToken: token,
        ),
        isFalse,
      );
      expect(
        await ConnectCrypto.verifyLanStreamHmacToken(
          kMac: kMac,
          hubId: hubId,
          sessionNonce: 'nonce_session_01',
          trackId: 'loc_track_42',
          expMs: 1900000000001,
          providedToken: token,
        ),
        isFalse,
      );

      // Fixed Cross-Repo Rust <-> Dart Parity Vector (#50 from desktop-connect-lan)
      const parityHubId = 'AbCdEfGhIjKlMnOpQrStUv';
      final parityKMac = Uint8List.fromList(List<int>.generate(32, (i) => i));
      const parityNonce = 'nonce_phase3_parity_01';
      const parityTrackId = 'local_track_abc123';
      const parityExpMs = 1800000000000;
      const expectedHmac = 'HGldFKxJVLi2DVmF3pMzrZ8SPoN0wPLBY7jUUCvXQEw';
      const expectedHh = 'zmoSUa5k5tQ';

      final parityHmac = await ConnectCrypto.computeLanStreamHmacToken(
        kMac: parityKMac,
        hubId: parityHubId,
        sessionNonce: parityNonce,
        trackId: parityTrackId,
        expMs: parityExpMs,
      );
      expect(parityHmac, expectedHmac);
      expect(parityHmac.length, 43);
      expect(
        await ConnectCrypto.verifyLanStreamHmacToken(
          kMac: parityKMac,
          hubId: parityHubId,
          sessionNonce: parityNonce,
          trackId: parityTrackId,
          expMs: parityExpMs,
          providedToken: expectedHmac,
        ),
        isTrue,
      );
      final parityHh = ConnectCrypto.computeMdnsHubHash(parityHubId);
      expect(parityHh, expectedHh);
      expect(parityHh.length, 11);
    });

    test('ConnectLanStreamProxy serves verified 206 Partial Content Range via 127.0.0.1 and falls back cleanly on 1.5s timeout / bad HMAC / expiry',
        () async {
      const hubId = 'K8yqLXU0CJxI_kt4pPSfcg';
      const trackToken = 'LanTrackTok_1234567890';
      const sessionNonce = 'ses_nonce_9988';
      const trackId = 'loc_flac_001';
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final expMs = nowMs + 60000;
      final kMac = Uint8List.fromList(List<int>.generate(32, (i) => 0xA0 + i));
      final hmacToken = await ConnectCrypto.computeLanStreamHmacToken(
        kMac: kMac,
        hubId: hubId,
        sessionNonce: sessionNonce,
        trackId: trackId,
        expMs: expMs,
      );

      final payloadBytes =
          Uint8List.fromList(List<int>.generate(1024, (i) => i & 0xFF));
      var stallMode = false;

      // Local mock Desktop LAN Range server on 127.0.0.1:0
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((HttpRequest req) async {
        if (stallMode) {
          // Intentionally never reply to trigger timeout fallback
          return;
        }
        if (req.uri.path != '/stream/$trackToken' ||
            req.headers.value('X-Pawse-Lan-Token') != hmacToken ||
            req.headers.value('X-Pawse-Lan-Nonce') != sessionNonce ||
            req.headers.value('X-Pawse-Lan-Exp') != '$expMs' ||
            req.headers.value('X-Pawse-Hub-Id') != hubId) {
          req.response.statusCode = HttpStatus.unauthorized;
          await req.response.close();
          return;
        }

        final range = req.headers.value(HttpHeaders.rangeHeader);
        req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/flac');

        if (req.method == 'HEAD') {
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${payloadBytes.length}',
          );
          await req.response.close();
          return;
        }

        if (range != null && range.startsWith('bytes=')) {
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = parts[1].isEmpty
              ? payloadBytes.length - 1
              : int.parse(parts[1]);
          final slice = payloadBytes.sublist(start, end + 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payloadBytes.length}',
          );
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${slice.length}',
          );
          req.response.add(slice);
          await req.response.close();
          return;
        }

        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(
          HttpHeaders.contentLengthHeader,
          '${payloadBytes.length}',
        );
        req.response.add(payloadBytes);
        await req.response.close();
      });

      final proxy = ConnectLanStreamProxy(
        probeTimeout: const Duration(milliseconds: 350),
        upstreamConnectTimeout: const Duration(milliseconds: 350),
        clockMs: () => nowMs,
      );
      addTearDown(proxy.dispose);

      final descriptor = ConnectLanStreamDescriptor(
        lanUrl: 'http://127.0.0.1:${upstream.port}/stream/$trackToken',
        trackToken: trackToken,
        trackId: trackId,
        sessionNonce: sessionNonce,
        sourceDeviceId: 'dev_desktop_1',
        expMs: expMs,
        hmacToken: hmacToken,
        mimeType: 'audio/flac',
        fileSizeBytes: payloadBytes.length,
      );

      // 1. Valid descriptor -> registers loopback proxy URI & serves 206 Range
      final reg = await proxy.probeAndRegister(
        descriptor: descriptor,
        hubId: hubId,
        kMac: kMac,
      );
      expect(reg.isSuccess, isTrue);
      expect(reg.proxyUri!.host, '127.0.0.1');
      expect(reg.proxyUri!.path, startsWith('/lan/'));

      final httpClient = HttpClient();
      addTearDown(() => httpClient.close(force: true));

      final rangeReq = await httpClient.getUrl(reg.proxyUri!);
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=100-199');
      final rangeRes = await rangeReq.close();
      final body = await rangeRes.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(rangeRes.statusCode, HttpStatus.partialContent);
      expect(
        rangeRes.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 100-199/1024',
      );
      expect(body, payloadBytes.sublist(100, 200));

      // 2. Rejects non-RFC1918 URL without hitting network
      final badUrlRes = await proxy.probeAndRegister(
        descriptor: ConnectLanStreamDescriptor(
          lanUrl: 'http://8.8.8.8:8080/stream/$trackToken',
          trackToken: trackToken,
          trackId: trackId,
          sessionNonce: sessionNonce,
          sourceDeviceId: 'dev_desktop_1',
          expMs: expMs,
          hmacToken: hmacToken,
          mimeType: 'audio/flac',
          fileSizeBytes: 1024,
        ),
        hubId: hubId,
        kMac: kMac,
      );
      expect(badUrlRes.fallbackReason, ConnectLanFallbackReason.invalidUrl);

      // 3. Rejects expired expMs
      final expiredRes = await proxy.probeAndRegister(
        descriptor: ConnectLanStreamDescriptor(
          lanUrl: descriptor.lanUrl,
          trackToken: trackToken,
          trackId: trackId,
          sessionNonce: sessionNonce,
          sourceDeviceId: 'dev_desktop_1',
          expMs: nowMs - 1000,
          hmacToken: hmacToken,
          mimeType: 'audio/flac',
          fileSizeBytes: 1024,
        ),
        hubId: hubId,
        kMac: kMac,
      );
      expect(expiredRes.fallbackReason, ConnectLanFallbackReason.expired);

      // 4. Rejects forged HMAC
      final badMacRes = await proxy.probeAndRegister(
        descriptor: ConnectLanStreamDescriptor(
          lanUrl: descriptor.lanUrl,
          trackToken: trackToken,
          trackId: trackId,
          sessionNonce: sessionNonce,
          sourceDeviceId: 'dev_desktop_1',
          expMs: expMs,
          hmacToken: ConnectCrypto.base64UrlNoPadEncode(List<int>.filled(32, 9)),
          mimeType: 'audio/flac',
          fileSizeBytes: 1024,
        ),
        hubId: hubId,
        kMac: kMac,
      );
      expect(badMacRes.fallbackReason, ConnectLanFallbackReason.invalidHmac);

      // 5. Timeout fallback + ConnectPlaybackExecutor graceful fallback to YTM
      stallMode = true;
      final timeoutRes = await proxy.probeAndRegister(
        descriptor: descriptor,
        hubId: hubId,
        kMac: kMac,
      );
      expect(timeoutRes.isSuccess, isFalse);
      expect(timeoutRes.fallbackReason, ConnectLanFallbackReason.timeout);

      final executor = ConnectPlaybackExecutor();
      final localTrack = ConnectTrack.fromSong(
        _localSong(
          trackId,
          filePath: '/music/master.flac',
          fileName: 'master.flac',
          title: 'Master FLAC',
          artist: 'Pawse',
        ),
      );
      final snap = ConnectStateSnapshot(
        revision: 2,
        activeDeviceId: 'dev_desktop_1',
        playbackState: ConnectPlaybackState.playing,
        positionMs: 5000,
        capturedServerMs: nowMs,
        queueHash: ConnectStateSnapshot.computeQueueHash(<ConnectTrack>[localTrack]),
        currentTrack: localTrack,
        queue: <ConnectTrack>[localTrack],
        lanStream: descriptor,
      );

      final fallbackQueue = await executor.resolveHandoffQueue(
        snapshot: snap,
        policy: ConnectLocalTrackPolicy.lanStream,
        lanStream: descriptor,
        lanStreamResolver: (_, d) async {
          final r = await proxy.probeAndRegister(
            descriptor: d,
            hubId: hubId,
            kMac: kMac,
          );
          return r.isSuccess ? null : null;
        },
        counterpartLookup: (t) async => _ytmSong('kJQP7kiw5Fk', title: t.title),
      );
      expect(fallbackQueue, isNotNull);
      expect(fallbackQueue!.songs.first.filePath, 'ytm://kJQP7kiw5Fk');
    });

    test('ConnectMdnsBridge sends 11-char hubHash and enforces RFC1918 peer filtering',
        () async {
      const channel = MethodChannel('com.example.paws_music/connect_mdns_test');
      const hubId = 'K8yqLXU0CJxI_kt4pPSfcg';
      String? capturedHubHash;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (MethodCall call) async {
        if (call.method == 'startDiscovery' && call.arguments is Map) {
          capturedHubHash = (call.arguments as Map)['hubHash'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = ConnectMdnsBridge(channel: channel);
      addTearDown(bridge.dispose);

      await bridge.startDiscoveryForHub(hubId);
      expect(capturedHubHash, ConnectCrypto.computeMdnsHubHash(hubId));
      expect(capturedHubHash!.length, 11);

      const codec = StandardMethodCodec();
      // Valid RFC1918 peer matching Kotlin ConnectMdnsBridge.kt exact payload shape
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          MethodCall('onPeerFound', <String, dynamic>{
            'serviceName': 'pawse-dev_win11_01',
            'host': '192.168.1.50',
            'port': 49152,
            'hh': capturedHubHash,
            'did': 'dev_win11_01',
            'proto': '1',
            'plat': 'windows',
            'ver': '0.1.0',
            'lan': '1',
            'hl': '1',
          }),
        ),
        (_) {},
      );
      // Public WAN IP rejected!
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          MethodCall('onPeerFound', <String, dynamic>{
            'serviceName': 'pawse-dev_evil_wan',
            'host': '8.8.8.8',
            'port': 49152,
            'hh': capturedHubHash,
            'did': 'dev_evil_wan',
            'plat': 'linux',
            'ver': '0.1.0',
            'lan': '1',
            'hl': '0',
          }),
        ),
        (_) {},
      );

      expect(bridge.peers.length, 1);
      expect(bridge.peers.first.deviceId, 'dev_win11_01');
      expect(bridge.peers.first.host, '192.168.1.50');
      expect(bridge.peers.first.headless, isTrue);

      // Peer lost matching Kotlin ConnectMdnsBridge.kt map payload removes it cleanly
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          const MethodCall('onPeerLost', <String, dynamic>{
            'serviceName': 'pawse-dev_win11_01',
            'did': 'dev_win11_01',
          }),
        ),
        (_) {},
      );
      expect(bridge.peers, isEmpty);
    });
  });
}
