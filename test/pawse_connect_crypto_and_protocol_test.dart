import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/connect/connect_crypto.dart';
import 'package:paws_music/core/services/connect/connect_key_store.dart';
import 'package:paws_music/core/services/connect/connect_models.dart';
import 'package:paws_music/core/services/connect/connect_playback_executor.dart';
import 'package:paws_music/core/services/connect/pawse_connect_client.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart'
    show InMemoryYouTubeSecureStorage;
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/connect_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:rxdart/rxdart.dart';

/// Fake [AudioPlayerService] recording all playback mutations offline.
class _FakeConnectAudioService implements AudioPlayerService {
  _FakeConnectAudioService(PlayerStateModel initial)
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;
  final List<String> calls = <String>[];
  Duration? lastFadeOutDuration;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  void emit(PlayerStateModel next) => _subject.add(next);

  @override
  Future<void> play() async {
    calls.add('play');
    _subject.add(_subject.value.copyWith(isPlaying: true));
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    _subject.add(_subject.value.copyWith(isPlaying: false));
  }

  @override
  Future<void> fadeOutAndPause({
    Duration duration = const Duration(seconds: 10),
  }) async {
    lastFadeOutDuration = duration;
    calls.add('fadeOutAndPause:${duration.inMilliseconds}');
    _subject.add(_subject.value.copyWith(isPlaying: false));
  }

  @override
  Future<void> seek(Duration position) async {
    calls.add('seek:${position.inMilliseconds}');
    _subject.add(_subject.value.copyWith(position: position));
  }

  @override
  Future<void> next() async {
    calls.add('next');
    final s = _subject.value;
    if (s.queue.isEmpty) return;
    final nextIdx = (s.currentIndex + 1).clamp(0, s.queue.length - 1);
    _subject.add(
      s.copyWith(currentIndex: nextIdx, currentSong: s.queue[nextIdx]),
    );
  }

  @override
  Future<void> previous() async {
    calls.add('previous');
    final s = _subject.value;
    if (s.queue.isEmpty) return;
    final prevIdx = (s.currentIndex - 1).clamp(0, s.queue.length - 1);
    _subject.add(
      s.copyWith(currentIndex: prevIdx, currentSong: s.queue[prevIdx]),
    );
  }

  @override
  Future<void> setVolume(double volume) async {
    calls.add('setVolume:${volume.toStringAsFixed(2)}');
    _subject.add(_subject.value.copyWith(volume: volume.clamp(0.0, 1.0)));
  }

  @override
  Future<void> setQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool autoSkipOnMissing = false,
  }) async {
    calls.add('setQueue:${songs.length}:$startIndex');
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
  Future<void> addToQueue(Song song) async {
    calls.add('addToQueue:${song.id}');
    final next = <Song>[..._subject.value.queue, song];
    _subject.add(_subject.value.copyWith(queue: next));
  }

  @override
  Future<void> addNext(Song song) async {
    calls.add('addNext:${song.id}');
    final s = _subject.value;
    final next = List<Song>.from(s.queue);
    final insertAt = (s.currentIndex + 1).clamp(0, next.length);
    next.insert(insertAt, song);
    _subject.add(s.copyWith(queue: next));
  }

  @override
  Future<void> playIndex(int index) async {
    calls.add('playIndex:$index');
    final s = _subject.value;
    if (index < 0 || index >= s.queue.length) return;
    _subject.add(
      s.copyWith(
        currentIndex: index,
        currentSong: s.queue[index],
        isPlaying: true,
      ),
    );
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    calls.add('setRepeat:${mode.name}');
    _subject.add(_subject.value.copyWith(repeatMode: mode));
  }

  @override
  Future<void> toggleShuffle() async {
    calls.add('toggleShuffle');
    final s = _subject.value;
    final next =
        s.shuffleMode == ShuffleMode.on ? ShuffleMode.off : ShuffleMode.on;
    _subject.add(s.copyWith(shuffleMode: next));
  }

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Minimal in-process loopback ConnectHub stand-in for integration tests.
class _LoopbackConnectRelay {
  late final HttpServer _server;
  final Map<String, String> registeredHubs = <String, String>{};
  final Map<String, WebSocket> peerSockets = <String, WebSocket>{};
  final Map<String, Map<String, dynamic>> peerMeta =
      <String, Map<String, dynamic>>{};
  final Map<String, String> socketToDevice = <String, String>{};
  final List<Map<String, dynamic>> seenEnvelopes = <Map<String, dynamic>>[];

  int epoch = 0;
  String? activeDeviceId;
  Map<String, dynamic>? latestSnapshotEnv;
  int serverClockSkewMs = 2500;
  int _sessionCounter = 0;

  int get port => _server.port;
  String get origin => 'http://127.0.0.1:$port';
  int _now() => DateTime.now().millisecondsSinceEpoch + serverClockSkewMs;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handleHttp);
  }

  Future<void> _handleHttp(HttpRequest req) async {
    final path = req.uri.path;
    if (path == '/connect/v1/hubs' && req.method == 'POST') {
      final raw = await utf8.decoder.bind(req).join();
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final hubId = body['hubId'] as String;
      final pkHub = body['pkHub'] as String;
      final pkBytes = ConnectCrypto.base64UrlNoPadDecode(pkHub)!;
      if (ConnectCrypto.computeHubId(pkBytes) != hubId) {
        req.response.statusCode = 400;
        await req.response.close();
        return;
      }
      registeredHubs[hubId] = pkHub;
      req.response
        ..statusCode = 201
        ..write(jsonEncode(<String, dynamic>{'ok': true, 'hubId': hubId}));
      await req.response.close();
      return;
    }

    final match = RegExp(r'^/connect/v1/hubs/([^/]+)/ws$').firstMatch(path);
    if (match != null) {
      final hubId = match.group(1)!;
      final ws = await WebSocketTransformer.upgrade(req);
      final nonce = ConnectCrypto.base64UrlNoPadEncode(
        ConnectCrypto.randomBytes(32),
      );
      ws.add(jsonEncode(<String, dynamic>{
        'v': 1,
        'type': 'CHALLENGE',
        'hubId': hubId,
        'nonce': nonce,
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
          peerSockets[deviceId!] = ws;
          peerMeta[deviceId!] = Map<String, dynamic>.from(msg['device'] as Map);
          if (activeDeviceId == null) {
            activeDeviceId = deviceId;
            epoch = epoch == 0 ? 1 : epoch + 1;
          }
          final sessionId = 'ses_loop_${++_sessionCounter}';
          ws.add(jsonEncode(<String, dynamic>{
            'v': 1,
            'type': 'WELCOME',
            'hubId': hubId,
            'sessionId': sessionId,
            'serverMs': _now(),
            'epoch': epoch,
            'activeDeviceId': activeDeviceId,
            'peers': _peersList(),
            'latestSnapshotEnvelope': latestSnapshotEnv,
          }));
          _broadcastPresence(hubId);
          return;
        }

        seenEnvelopes.add(msg);
        if (type == 'STATE_SNAPSHOT') {
          if (msg['queueOmitted'] != true) latestSnapshotEnv = msg;
          for (final entry in peerSockets.entries) {
            if (entry.key != deviceId) entry.value.add(jsonEncode(msg));
          }
        } else if (type == 'COMMAND' || type == 'COMMAND_ACK') {
          final target = (msg['to'] as String?) ?? activeDeviceId;
          if (target != null && peerSockets[target] != null) {
            peerSockets[target]!.add(jsonEncode(msg));
          }
        } else if (type == 'TRANSFER_TO') {
          final target = msg['to'] as String;
          final expected = msg['epoch'] as int;
          if (expected != epoch) {
            ws.add(jsonEncode(<String, dynamic>{
              'v': 1,
              'type': 'ERROR',
              'code': 'EPOCH_CONFLICT',
              'message': 'Epoch conflict',
              'currentEpoch': epoch,
              'activeDeviceId': activeDeviceId,
            }));
            return;
          }
          final prev = activeDeviceId;
          epoch += 1;
          activeDeviceId = target;
          final granted = jsonEncode(<String, dynamic>{
            'v': 1,
            'type': 'TRANSFER_GRANTED',
            'hubId': hubId,
            'transferId': msg['id'],
            'previousActiveDeviceId': prev,
            'newActiveDeviceId': target,
            'epoch': epoch,
            'serverMs': _now(),
            'carriedSnapshotEnvelope': latestSnapshotEnv,
            'transferEnvelope': msg,
          });
          for (final sock in peerSockets.values) {
            sock.add(granted);
          }
          _broadcastPresence(hubId);
        } else if (type == 'REVOKE_HUB') {
          for (final sock in peerSockets.values) {
            sock.close(4010, 'revoked');
          }
          peerSockets.clear();
        }
      }, onDone: () {
        if (deviceId != null) {
          peerSockets.remove(deviceId);
        }
      });
      return;
    }

    req.response.statusCode = 404;
    await req.response.close();
  }

  List<Map<String, dynamic>> _peersList() {
    return peerSockets.keys.map((id) {
      final meta = peerMeta[id] ?? const <String, dynamic>{};
      return <String, dynamic>{
        'deviceId': id,
        'name': meta['name'] ?? id,
        'platform': meta['platform'] ?? 'android',
        'role': id == activeDeviceId ? 'active' : 'standby',
        'online': true,
        'headless': meta['headless'] == true,
      };
    }).toList();
  }

  void _broadcastPresence(String hubId) {
    final frame = jsonEncode(<String, dynamic>{
      'v': 1,
      'type': 'PRESENCE',
      'hubId': hubId,
      'epoch': epoch,
      'activeDeviceId': activeDeviceId,
      'peers': _peersList(),
    });
    for (final sock in peerSockets.values) {
      sock.add(frame);
    }
  }

  Future<void> stop() async {
    final sockets = List<WebSocket>.from(peerSockets.values);
    peerSockets.clear();
    for (final sock in sockets) {
      await sock.close();
    }
    await _server.close(force: true);
  }
}

Song _ytmSong(String vid, {String title = 'Cloud Track'}) {
  return Song(
    id: 'ytm_$vid',
    title: title,
    artist: 'YTM Artist',
    album: 'YTM Album',
    albumArtist: 'YTM Artist',
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 210000,
    filePath: 'ytm://$vid',
    fileName: '$vid.webm',
    format: 'YTM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: 'https://i.ytimg.com/vi/$vid/hqdefault.jpg',
    dateAdded: DateTime.utc(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _localSong(String id, {String title = 'Local FLAC'}) {
  return Song(
    id: id,
    title: title,
    artist: 'Local Artist',
    album: 'Local Album',
    albumArtist: 'Local Artist',
    genre: 'Rock',
    year: 2025,
    trackNumber: 1,
    discNumber: 1,
    duration: 195000,
    filePath: '/storage/emulated/0/Music/$id.flac',
    fileName: '$id.flac',
    format: 'FLAC',
    bitrate: 980,
    sampleRate: 44100,
    fileSize: 28000000,
    artworkPath: null,
    dateAdded: DateTime.utc(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  group('Pawse Connect v1 — Crypto, 3 Patches & Golden Test Vectors', () {
    test('deterministic Golden Test Vectors match exact cross-language spec', () async {
      final kMaster = Uint8List.fromList(List<int>.generate(32, (i) => i));
      final devSeed =
          Uint8List.fromList(List<int>.generate(32, (i) => 0xA0 + i));
      final iv = Uint8List.fromList(List<int>.generate(12, (i) => 0x10 + i));

      const deviceId = 'dev_android_golden01';
      const targetDeviceId = 'dev_desktop_golden02';
      const sessionId = 'ses_0123456789abcdef';
      const msgId = 'msg_golden_0001';
      const epoch = 7;
      const seq = 1;
      const ts = 1798855600123;
      const certIssuedAtMs = 1798855000000;

      // Patch 1: self-certifying hubId
      final hubKeys = await ConnectCrypto.deriveHubKeys(kMaster);
      expect(hubKeys.hubId.length, 22);
      expect(ConnectCrypto.computeHubId(hubKeys.pkHubBytes), hubKeys.hubId);

      // Device identity & cert
      final dev = await ConnectCrypto.deriveEd25519FromSeed(devSeed);
      final deviceCert = await ConnectCrypto.signDeviceCert(
        hubKeyPair: hubKeys.keyPair,
        hubId: hubKeys.hubId,
        deviceId: deviceId,
        pkDevB64: dev.pkB64,
        certIssuedAtMs: certIssuedAtMs,
      );
      expect(
        await ConnectCrypto.verifyEd25519String(
          hubKeys.pkHubBytes,
          'PAWSE-CERT-V1|${hubKeys.hubId}|$deviceId|${dev.pkB64}|$certIssuedAtMs',
          deviceCert,
        ),
        isTrue,
      );

      // Patch 2: per-device K_e2ee_dev separation
      final kMac = await ConnectCrypto.deriveMacKey(kMaster, hubKeys.hubId);
      final kE2eeDevA = await ConnectCrypto.deriveDeviceE2eeKey(
        kMaster,
        hubKeys.hubId,
        deviceId,
      );
      final kE2eeDevB = await ConnectCrypto.deriveDeviceE2eeKey(
        kMaster,
        hubKeys.hubId,
        targetDeviceId,
      );
      expect(kE2eeDevA, isNot(equals(kE2eeDevB)));

      // Patch 3: sessionId inside canonicalAad
      final bodyPayload = SplayTreeMap<String, dynamic>.from(<String, dynamic>{
        'action': 'SEEK',
        'cmdId': 'cmd_golden_1',
        'expectedEpoch': epoch,
        'params': <String, dynamic>{'positionMs': 42500},
      });

      final sealed = await ConnectCrypto.sealEnvelope(
        kMaster: kMaster,
        deviceKeyPair: dev.keyPair,
        sessionId: sessionId,
        type: 'COMMAND',
        id: msgId,
        hubId: hubKeys.hubId,
        from: deviceId,
        to: targetDeviceId,
        epoch: epoch,
        seq: seq,
        ts: ts,
        e2eeEnabled: true,
        bodyPayload: bodyPayload,
        ivOverride: iv,
      );

      expect(
        sealed.canonicalAad,
        'v1|$sessionId|COMMAND|$msgId|${hubKeys.hubId}|$deviceId|$targetDeviceId|$epoch|$seq|$ts|aes-256-gcm',
      );

      // Round-trip open succeeds and verifies both MAC & Ed25519 sig
      final opened = await ConnectCrypto.openEnvelope(
        kMaster: kMaster,
        sessionId: sessionId,
        type: 'COMMAND',
        id: msgId,
        hubId: hubKeys.hubId,
        from: deviceId,
        to: targetDeviceId,
        epoch: epoch,
        seq: seq,
        ts: ts,
        enc: sealed.enc,
        iv: sealed.iv,
        body: sealed.body,
        mac: sealed.mac,
        sig: sealed.sig,
        senderPkDev: dev.pkBytes,
      );
      expect(opened['action'], 'SEEK');
      expect((opened['params'] as Map)['positionMs'], 42500);

      // Patch 2: enc="none" uses unpadded Base64URL JSON string on the wire
      final sealedNone = await ConnectCrypto.sealEnvelope(
        kMaster: kMaster,
        deviceKeyPair: dev.keyPair,
        sessionId: sessionId,
        type: 'COMMAND',
        id: 'msg_golden_none',
        hubId: hubKeys.hubId,
        from: deviceId,
        to: targetDeviceId,
        epoch: epoch,
        seq: 2,
        ts: ts,
        e2eeEnabled: false,
        bodyPayload: bodyPayload,
      );
      expect(sealedNone.iv, isNull);
      expect(sealedNone.body.contains('='), isFalse);
      final openedNone = await ConnectCrypto.openEnvelope(
        kMaster: kMaster,
        sessionId: sessionId,
        type: 'COMMAND',
        id: 'msg_golden_none',
        hubId: hubKeys.hubId,
        from: deviceId,
        to: targetDeviceId,
        epoch: epoch,
        seq: 2,
        ts: ts,
        enc: 'none',
        iv: null,
        body: sealedNone.body,
        mac: sealedNone.mac,
        sig: sealedNone.sig,
        senderPkDev: dev.pkBytes,
      );
      expect(openedNone['action'], 'SEEK');

      // CREATE / HELLO / REVOKE signature verification
      final proofSig = await ConnectCrypto.signCreateHubProof(
        hubKeyPair: hubKeys.keyPair,
        hubId: hubKeys.hubId,
        ts: ts,
      );
      expect(
        await ConnectCrypto.verifyEd25519String(
          hubKeys.pkHubBytes,
          'CREATE|${hubKeys.hubId}|$ts',
          proofSig,
        ),
        isTrue,
      );
      final helloSigs = await ConnectCrypto.signHello(
        hubKeyPair: hubKeys.keyPair,
        deviceKeyPair: dev.keyPair,
        hubId: hubKeys.hubId,
        deviceId: deviceId,
        nonce: 'nonce_golden_32bytes_0123456789ab',
        ts: ts,
      );
      final revokeSig = await ConnectCrypto.signRevokeHub(
        hubKeyPair: hubKeys.keyPair,
        hubId: hubKeys.hubId,
        msgId: 'msg_revoke_1',
        ts: ts,
      );

      // Pin byte-for-byte Golden Test Vectors (cross-verified against OpenSSL / Node.js
      // and exported to D:\PawsMusic-QA\PAWSE_CONNECT_V1_TEST_VECTORS.json for Rust Phase 2).
      expect(
        ConnectCrypto.base64UrlNoPadEncode(hubKeys.seed),
        'a7i1zg5XwcivX16n16u8HYWgCYWMBi5BqS1SIEMy9rI',
      );
      expect(hubKeys.pkHubB64, 'U8bCy0mfjy0ArKvzdYSRw0RK0eq88G6MMANsCCWllqI');
      expect(hubKeys.hubId, 'K8yqLXU0CJxI_kt4pPSfcg');
      expect(dev.pkB64, 'T9CZzNR9eJPf6ewkQU7LDZtUICMqrTDZHEZb4zy-ZcQ');
      expect(
        ConnectCrypto.base64UrlNoPadEncode(kMac),
        '5CkVs9K9ZF-Py9_-jwkhE9i_gjDgPo_z6pNvq1Vhwok',
      );
      expect(
        ConnectCrypto.base64UrlNoPadEncode(kE2eeDevA),
        'aGfJs6W0j9LYOpgV5de7Dlf_KFRATW04E6k5zRPxBls',
      );
      expect(
        ConnectCrypto.base64UrlNoPadEncode(kE2eeDevB),
        'WkvO_w_YQkz_w7vnalcPAng_bmrvZ6k7oknmXuigKDM',
      );
      expect(
        proofSig,
        'nuraXJoxhu9C4reVMTOwZdzttvSaTV_lBeP64fDwbLb5nIMxM17SXAcSXHiqtCKdrHSY9gzuJg8aW7nW6qLsDg',
      );
      expect(
        deviceCert,
        'LuDT3sVVnCGvDWu9SyfLzjv7USJJRop5ldWI_s3m-iFNmUmH7FhQa2KUg7qBVyXcVmbnYomCl1TqgcIzvGBeBw',
      );
      expect(
        helloSigs.hubProof,
        'Xfu3O_VbStdJz_rZ8QVHln59_PRNQyaIMwIos1s8WCrG3TR8yG0X2BShNslIWzmx0mfwnYj02655S-rh3JHbAw',
      );
      expect(
        helloSigs.sig,
        '7Scd1yY-wOWROmef_2jzIeLujnO18azJwgLW5Hsij9W3nLDQEzRSzl9CMgUQtWAhJWsA-bc5rcvCao0FnwpMCw',
      );
      expect(
        revokeSig,
        '83MtChrnp5Z0Mcw-cavInN4Q16q7kaCGg_4rYURGDyApGKRek3GP3MCFSOaq2rtzul5ODbMjFMJOYHbnKR_ZCQ',
      );
      expect(
        sealed.canonicalAad,
        'v1|ses_0123456789abcdef|COMMAND|msg_golden_0001|K8yqLXU0CJxI_kt4pPSfcg|dev_android_golden01|dev_desktop_golden02|7|1|1798855600123|aes-256-gcm',
      );
      expect(sealed.iv, 'EBESExQVFhcYGRob');
      expect(
        sealed.body,
        '7IqrHVM_b0PtFc3Vy8VPqPlsnNiLj8oPMF4CAdN4wTEKrHSXU52lh-8bYOaOUxH40ZiE88gx9xQBeGtv1kYmAebuCg3Z0Un7fscSqXO30ETfj8MWUzOlH-2UV0DuWTo-VxeX4YM0q8A',
      );
      expect(
        sealed.mac,
        'dXZ_kuwz6OWRbEKq5ke0GS0l5pV8XKd7hp5XhrLWbTI',
      );
      expect(
        sealed.sig,
        'JywDSNwq5u4-COb0cRIQl36yEhIpFhSMy8_sjU0F38G64t0zxCjoLpy4omIN7NJMl7CVgKa4g8RmBvEklxMKBw',
      );
      expect(
        sealedNone.body,
        'eyJhY3Rpb24iOiJTRUVLIiwiY21kSWQiOiJjbWRfZ29sZGVuXzEiLCJleHBlY3RlZEVwb2NoIjo3LCJwYXJhbXMiOnsicG9zaXRpb25NcyI6NDI1MDB9fQ',
      );
      expect(
        sealedNone.mac,
        'tC4zVUMhtsv1fH4DF5iGfKjB9u59AaFgaqZKFLjq3VE',
      );
      expect(
        sealedNone.sig,
        'kJA_5uIpsHAcNgUsDoUXa1gyyNZtdND8dsfOYjr6V1G3f-eWCqt2cWsGOHw6Oy18qrf744Jfrb36dKdzUFAUDQ',
      );
    });

    test('detects tampering in body, mac, sig, sessionId, and cross-device key misuse', () async {
      final kMaster = ConnectCrypto.generateMasterSecret();
      final hubKeys = await ConnectCrypto.deriveHubKeys(kMaster);
      final dev = await ConnectCrypto.generateDeviceKeyPair();

      final sealed = await ConnectCrypto.sealEnvelope(
        kMaster: kMaster,
        deviceKeyPair: dev.keyPair,
        sessionId: 'ses_abc',
        type: 'STATE_SNAPSHOT',
        id: 'm1',
        hubId: hubKeys.hubId,
        from: 'dev_a',
        epoch: 1,
        seq: 1,
        ts: 1798855600000,
        e2eeEnabled: true,
        bodyPayload: <String, dynamic>{'playing': true},
      );

      // 1. Tampered body fails MAC
      final tamperedBody = '${sealed.body.substring(0, sealed.body.length - 1)}'
          '${sealed.body.endsWith('A') ? 'B' : 'A'}';
      await expectLater(
        ConnectCrypto.openEnvelope(
          kMaster: kMaster,
          sessionId: 'ses_abc',
          type: 'STATE_SNAPSHOT',
          id: 'm1',
          hubId: hubKeys.hubId,
          from: 'dev_a',
          epoch: 1,
          seq: 1,
          ts: 1798855600000,
          enc: 'aes-256-gcm',
          iv: sealed.iv,
          body: tamperedBody,
          mac: sealed.mac,
          sig: sealed.sig,
          senderPkDev: dev.pkBytes,
        ),
        throwsA(isA<ConnectCryptoException>().having((e) => e.code, 'code', 'INVALID_MAC')),
      );

      // 2. Wrong sessionId fails MAC (Patch 3)
      await expectLater(
        ConnectCrypto.openEnvelope(
          kMaster: kMaster,
          sessionId: 'ses_OTHER',
          type: 'STATE_SNAPSHOT',
          id: 'm1',
          hubId: hubKeys.hubId,
          from: 'dev_a',
          epoch: 1,
          seq: 1,
          ts: 1798855600000,
          enc: 'aes-256-gcm',
          iv: sealed.iv,
          body: sealed.body,
          mac: sealed.mac,
        ),
        throwsA(isA<ConnectCryptoException>().having((e) => e.code, 'code', 'INVALID_MAC')),
      );

      // 3. Wrong sender Ed25519 key fails signature check
      final otherDev = await ConnectCrypto.generateDeviceKeyPair();
      await expectLater(
        ConnectCrypto.openEnvelope(
          kMaster: kMaster,
          sessionId: 'ses_abc',
          type: 'STATE_SNAPSHOT',
          id: 'm1',
          hubId: hubKeys.hubId,
          from: 'dev_a',
          epoch: 1,
          seq: 1,
          ts: 1798855600000,
          enc: 'aes-256-gcm',
          iv: sealed.iv,
          body: sealed.body,
          mac: sealed.mac,
          sig: sealed.sig,
          senderPkDev: otherDev.pkBytes,
        ),
        throwsA(isA<ConnectCryptoException>().having((e) => e.code, 'code', 'INVALID_SIGNATURE')),
      );
    });

    test('validates pawse://connect pairing URI strictly (self-certifying hubId, scheme, userinfo, exp ±30s)', () async {
      final kMaster = ConnectCrypto.generateMasterSecret();
      final hubKeys = await ConnectCrypto.deriveHubKeys(kMaster);
      const nowSec = 1800000000;

      final validUri = ConnectPairingUri(
        hubId: hubKeys.hubId,
        kMaster: kMaster,
        relayOrigin: 'wss://paws-jam-relay.dongquochn1-206.workers.dev',
        e2eeEnabled: true,
        expiresAtSec: nowSec + 300,
      ).encode();

      final parsed = await ConnectCrypto.parsePairingUri(validUri, nowSec: nowSec);
      expect(parsed.hubId, hubKeys.hubId);
      expect(parsed.e2eeEnabled, isTrue);

      // Within 30s skew past exp is allowed
      await ConnectCrypto.parsePairingUri(validUri, nowSec: nowSec + 330);

      // > 30s past exp is rejected
      await expectLater(
        ConnectCrypto.parsePairingUri(validUri, nowSec: nowSec + 331),
        throwsA(isA<ConnectCryptoException>().having((e) => e.code, 'code', 'PAIRING_EXPIRED')),
      );

      // Non-loopback http:// rejected
      final httpUri = ConnectPairingUri(
        hubId: hubKeys.hubId,
        kMaster: kMaster,
        relayOrigin: 'http://evil.example.com',
        e2eeEnabled: true,
      ).encode();
      await expectLater(
        ConnectCrypto.parsePairingUri(httpUri),
        throwsA(isA<ConnectCryptoException>()),
      );

      // Loopback http://127.0.0.1:8787 allowed for dev/test
      final loopbackUri = ConnectPairingUri(
        hubId: hubKeys.hubId,
        kMaster: kMaster,
        relayOrigin: 'http://127.0.0.1:8787',
        e2eeEnabled: true,
      ).encode();
      final parsedLoop = await ConnectCrypto.parsePairingUri(loopbackUri);
      expect(parsedLoop.relayOrigin, 'http://127.0.0.1:8787');

      // Userinfo in relay URL rejected
      final userinfoUri = ConnectPairingUri(
        hubId: hubKeys.hubId,
        kMaster: kMaster,
        relayOrigin: 'https://user:pass@relay.example.com',
        e2eeEnabled: true,
      ).encode();
      await expectLater(
        ConnectCrypto.parsePairingUri(userinfoUri),
        throwsA(isA<ConnectCryptoException>()),
      );

      // Mismatched hubId rejected
      final badHubUri = ConnectPairingUri(
        hubId: 'AAAAAAAAAAAAAAAAAAAAAA',
        kMaster: kMaster,
        relayOrigin: 'wss://paws-jam-relay.dongquochn1-206.workers.dev',
        e2eeEnabled: true,
      ).encode();
      await expectLater(
        ConnectCrypto.parsePairingUri(badHubUri),
        throwsA(isA<ConnectCryptoException>().having((e) => e.code, 'code', 'HUB_ID_MISMATCH')),
      );
    });

    test('ConnectKeyStore redacts secrets in toString and round-trips via secure storage', () async {
      final storage = InMemoryYouTubeSecureStorage();
      final store = ConnectKeyStore(secureStorage: storage);
      final id1 = await store.getOrCreateDeviceIdentity();
      final id2 = await store.getOrCreateDeviceIdentity();
      expect(id1.deviceId, id2.deviceId);
      expect(id1.toString().contains(ConnectCrypto.base64UrlNoPadEncode(id1.seed)), isFalse);

      final kMaster = ConnectCrypto.generateMasterSecret();
      final hubKeys = await ConnectCrypto.deriveHubKeys(kMaster);
      final creds = ConnectHubCredentials(
        hubId: hubKeys.hubId,
        kMaster: kMaster,
        relayOrigin: 'wss://paws-jam-relay.dongquochn1-206.workers.dev',
        e2eeEnabled: true,
        pairedAtMs: 1798855000000,
      );
      expect(creds.toString().contains(ConnectCrypto.base64UrlNoPadEncode(kMaster)), isFalse);
      await store.saveHubCredentials(creds);
      final loaded = await store.readHubCredentials();
      expect(loaded?.hubId, hubKeys.hubId);
      await store.clearHubCredentials();
      expect(await store.readHubCredentials(), isNull);
    });

    test('NTP 4-timestamp clock offset, backoff curve, replay guard, and FLUTTER_TEST network guard', () async {
      // NTP 4-timestamp samples: server is +5000ms ahead of client
      const samples = <ConnectClockSample>[
        ConnectClockSample(
          t1ClientSentMs: 1000,
          t2ServerRecvMs: 6040,
          t3ServerSendMs: 6042,
          t4ClientRecvMs: 1120,
        ), // rtt=118, offset=4981
        ConnectClockSample(
          t1ClientSentMs: 2000,
          t2ServerRecvMs: 7010,
          t3ServerSendMs: 7012,
          t4ClientRecvMs: 2022,
        ), // rtt=20, offset=5000 (best min RTT!)
        ConnectClockSample(
          t1ClientSentMs: 3000,
          t2ServerRecvMs: 8050,
          t3ServerSendMs: 8050,
          t4ClientRecvMs: 3150,
        ), // rtt=150, offset=4975
      ];
      expect(ConnectClockSample.selectMinRttOffsetMs(samples), 5000);
      expect(ConnectClockSample.selectSlidingMedianOffsetMs(samples), 4981);

      // Exponential backoff 0.5s -> 1s -> 2s -> 4s -> 8s -> 16s cap
      expect(PawseConnectClient.computeBackoffDelay(0).inMilliseconds, 500);
      expect(PawseConnectClient.computeBackoffDelay(1).inMilliseconds, 1000);
      expect(PawseConnectClient.computeBackoffDelay(5).inMilliseconds, 16000);
      expect(PawseConnectClient.computeBackoffDelay(12).inMilliseconds, 16000);

      // Replay guard per sessionId + cmdId dedupe
      final guard = ConnectReplayGuard();
      expect(guard.isReplayedSeq('ses_1', 1), isFalse);
      guard.recordAcceptedSeq('ses_1', 1);
      expect(guard.isReplayedSeq('ses_1', 1), isTrue);
      expect(guard.isReplayedSeq('ses_2', 1), isFalse); // Patch 3: fresh session!
      expect(guard.recordCmdIdIfNew('cmd_a', 1000), isTrue);
      expect(guard.recordCmdIdIfNew('cmd_a', 2000), isFalse);
      expect(guard.recordCmdIdIfNew('cmd_a', 65000), isTrue); // past 60s TTL

      // FLUTTER_TEST external network guard blocks remote URLs
      final client = PawseConnectClient();
      final kMaster = ConnectCrypto.generateMasterSecret();
      final hub = await ConnectCrypto.deriveHubKeys(kMaster);
      await expectLater(
        client.registerHubOnRelay(
          credentials: ConnectHubCredentials(
            hubId: hub.hubId,
            kMaster: kMaster,
            relayOrigin: 'https://paws-jam-relay.dongquochn1-206.workers.dev',
            e2eeEnabled: true,
            pairedAtMs: 1,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      await client.dispose();
    });
  });

  group('Pawse Connect v1 — Loopback Protocol, All 10 Commands, Handoff & Local Policies', () {
    test('end-to-end 2-device Hub over 127.0.0.1: all 10 commands, dedupe, transfer split-brain fade-out, local policies', () async {
      final relay = _LoopbackConnectRelay();
      await relay.start();
      addTearDown(relay.stop);

      final track1 = _ytmSong('dQw4w9WgXcQ', title: 'Track One');
      final track2 = _ytmSong('9bZkp7q19f0', title: 'Track Two');
      final audioA = _FakeConnectAudioService(
        PlayerStateModel(
          currentSong: track1,
          isPlaying: true,
          position: const Duration(milliseconds: 12000),
          duration: const Duration(milliseconds: 210000),
          queue: <Song>[track1, track2],
          currentIndex: 0,
          volume: 0.8,
        ),
      );
      final audioB = _FakeConnectAudioService(const PlayerStateModel());
      addTearDown(audioA.dispose);
      addTearDown(audioB.dispose);

      final containerA = ProviderContainer(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioA),
          connectKeyStoreProvider.overrideWithValue(
            ConnectKeyStore(secureStorage: InMemoryYouTubeSecureStorage()),
          ),
          connectClientFactoryProvider.overrideWithValue(
            () => PawseConnectClient(
              initialPingCount: 2,
              initialPingInterval: const Duration(milliseconds: 20),
              autoReconnect: false,
            ),
          ),
        ],
      );
      final containerB = ProviderContainer(
        overrides: [
          audioPlayerServiceProvider.overrideWithValue(audioB),
          connectKeyStoreProvider.overrideWithValue(
            ConnectKeyStore(secureStorage: InMemoryYouTubeSecureStorage()),
          ),
          connectClientFactoryProvider.overrideWithValue(
            () => PawseConnectClient(
              initialPingCount: 2,
              initialPingInterval: const Duration(milliseconds: 20),
              autoReconnect: false,
            ),
          ),
          connectCounterpartResolverProvider.overrideWithValue(
            (localTrack) async => _ytmSong('kJQP7kiw5Fk', title: localTrack.title),
          ),
        ],
      );
      addTearDown(containerA.dispose);
      addTearDown(containerB.dispose);

      // 1. Device A creates Hub -> becomes active at epoch 1
      final created = await containerA
          .read(connectProvider.notifier)
          .createHub(relayOrigin: relay.origin, deviceName: 'Pixel 6a');
      expect(created, isTrue);
      expect(containerA.read(connectProvider).isActiveDevice, isTrue);
      expect(containerA.read(connectProvider).epoch, 1);

      // 2. Device B pairs using encoded pawse://connect URI
      final pairingUri =
          await containerA.read(connectProvider.notifier).buildPairingUri();
      expect(pairingUri, isNotNull);
      final paired = await containerB
          .read(connectProvider.notifier)
          .pairFromUri(pairingUri!, deviceName: 'Pixel Tab');
      expect(paired, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(containerA.read(connectProvider).hasMultipleOnlineDevices, isTrue);
      expect(containerB.read(connectProvider).isActiveDevice, isFalse);

      // Verify E2EE opacity: relay envelopes NEVER contain plaintext song title!
      expect(
        relay.seenEnvelopes.any(
          (e) => jsonEncode(e).contains('Track One'),
        ),
        isFalse,
      );

      // 3. Device B sends all 10 COMMAND actions to Active Device A
      final notifierB = containerB.read(connectProvider.notifier);
      await notifierB.sendRemoteCommand(ConnectCommandAction.pause);
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.seek,
        params: <String, dynamic>{'positionMs': 45000},
      );
      await notifierB.sendRemoteCommand(ConnectCommandAction.play);
      await notifierB.sendRemoteCommand(ConnectCommandAction.next);
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.prev,
        params: <String, dynamic>{'forcePrevious': true},
      );
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.setVolume,
        params: <String, dynamic>{'volume': 0.55},
      );
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.setRepeat,
        params: <String, dynamic>{'mode': 'one'},
      );
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.setShuffle,
        params: <String, dynamic>{'enabled': true},
      );
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.addToQueue,
        params: <String, dynamic>{
          'placement': 'next',
          'tracks': <Map<String, dynamic>>[
            ConnectTrack.fromSong(_ytmSong('3JZ_D3ELwOQ', title: 'Next Track'))
                .toJson(),
          ],
        },
      );
      await notifierB.sendRemoteCommand(
        ConnectCommandAction.setQueue,
        params: <String, dynamic>{
          'startIndex': 0,
          'autoplay': true,
          'tracks': <Map<String, dynamic>>[
            ConnectTrack.fromSong(track1).toJson(),
            ConnectTrack.fromSong(track2).toJson(),
          ],
        },
      );

      bool hasFinalPostSetQueueSnapshot() {
        final snap = containerB.read(connectProvider).remoteSnapshot;
        return audioA.calls.contains('setQueue:2:0') &&
            audioA.currentState.isPlaying &&
            snap != null &&
            snap.currentTrack?.videoId == 'dQw4w9WgXcQ' &&
            snap.playbackState == ConnectPlaybackState.playing &&
            snap.queue.length == 2 &&
            snap.repeatMode == 'one' &&
            snap.shuffleMode == 'on';
      }

      for (var i = 0; i < 120 && !hasFinalPostSetQueueSnapshot(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(audioA.calls, containsAll(<String>[
        'pause',
        'seek:45000',
        'play',
        'next',
        'previous',
        'setVolume:0.55',
        'setRepeat:one',
        'toggleShuffle',
        'addNext:ytm_3JZ_D3ELwOQ',
        'setQueue:2:0',
      ]));

      // 4. Handoff TRANSFER_TO Device B -> A fades out <= 150ms (no split-brain!), B becomes active at epoch 2
      final targetB = containerB.read(connectProvider).deviceId!;
      await notifierB.transferPlaybackTo(targetB);
      for (var i = 0;
          i < 120 &&
              (containerB.read(connectProvider).epoch < 2 ||
                  !containerB.read(connectProvider).isActiveDevice ||
                  containerA.read(connectProvider).isActiveDevice ||
                  audioA.currentState.isPlaying ||
                  !audioB.currentState.isPlaying);
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      expect(containerB.read(connectProvider).epoch, 2);
      expect(containerB.read(connectProvider).isActiveDevice, isTrue);
      expect(containerA.read(connectProvider).isActiveDevice, isFalse);
      expect(audioA.lastFadeOutDuration, const Duration(milliseconds: 120));
      expect(audioA.currentState.isPlaying, isFalse);
      expect(audioB.currentState.isPlaying, isTrue);
      expect(audioB.currentState.currentSong?.filePath, 'ytm://dQw4w9WgXcQ');
    });

    test('enforces all 3 local-track handoff policies (reject, skipToNextYtm, matchYtmCounterpart)', () async {
      final executor = ConnectPlaybackExecutor();
      final localTrack = ConnectTrack.fromSong(_localSong('loc_1', title: 'Master FLAC'));
      final cloudTrack = ConnectTrack.fromSong(_ytmSong('dQw4w9WgXcQ', title: 'Cloud Song'));

      // Never leaks raw OS path
      expect(localTrack.toJson().toString().contains('/storage/emulated'), isFalse);
      expect(localTrack.handoffable, isFalse);

      final snap = ConnectStateSnapshot(
        revision: 1,
        activeDeviceId: 'dev_a',
        playbackState: ConnectPlaybackState.playing,
        positionMs: 10000,
        capturedServerMs: 1800000000000,
        currentIndex: 0,
        queueHash: ConnectStateSnapshot.computeQueueHash(<ConnectTrack>[localTrack, cloudTrack]),
        currentTrack: localTrack,
        queue: <ConnectTrack>[localTrack, cloudTrack],
      );

      // 1. reject -> null
      final rejected = await executor.resolveHandoffQueue(
        snapshot: snap,
        policy: ConnectLocalTrackPolicy.reject,
        counterpartLookup: (_) async => null,
      );
      expect(rejected, isNull);

      // 2. skipToNextYtm -> skips local and starts on cloudTrack
      final skipped = await executor.resolveHandoffQueue(
        snapshot: snap,
        policy: ConnectLocalTrackPolicy.skipToNextYtm,
        counterpartLookup: (_) async => null,
      );
      expect(skipped, isNotNull);
      expect(skipped!.songs.length, 1);
      expect(skipped.songs.first.filePath, 'ytm://dQw4w9WgXcQ');

      // 3. matchYtmCounterpart -> substitutes matched YTM song at index 0
      final matched = await executor.resolveHandoffQueue(
        snapshot: snap,
        policy: ConnectLocalTrackPolicy.matchYtmCounterpart,
        counterpartLookup: (t) async => _ytmSong('kJQP7kiw5Fk', title: t.title),
      );
      expect(matched, isNotNull);
      expect(matched!.songs.length, 2);
      expect(matched.startIndex, 0);
      expect(matched.songs.first.filePath, 'ytm://kJQP7kiw5Fk');
    });
  });
}
