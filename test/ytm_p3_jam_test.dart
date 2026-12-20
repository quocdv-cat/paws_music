import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/jam/jam_client.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/jam_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/widgets/jam_session_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Minimal in-process stand-in for the Cloudflare relay (loopback only).
class _FakeRelay {
  _FakeRelay();

  static const int serverClockSkewMs = 5000;
  late final HttpServer _server;
  final List<WebSocket> guests = <WebSocket>[];
  WebSocket? host;
  final List<Map<String, dynamic>> pingsSeen = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> hostMessages = <Map<String, dynamic>>[];
  Map<String, dynamic>? welcomeState;

  void _sendIfOpen(WebSocket socket, String message) {
    if (socket.readyState != WebSocket.open) return;
    try {
      socket.add(message);
    } on StateError {
      // The client can close between checking readyState and writing.
    }
  }

  int get port => _server.port;
  String get baseUrl => 'http://127.0.0.1:$port';

  int _serverNow() => DateTime.now().millisecondsSinceEpoch + serverClockSkewMs;

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final segs = req.uri.pathSegments;
      if (segs.length != 2 || segs[0] != 'ws') {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      final role = req.uri.queryParameters['role'] ?? 'guest';
      final ws = await WebSocketTransformer.upgrade(req);
      if (role == 'host') {
        host = ws;
      } else {
        guests.add(ws);
      }
      ws.add(jsonEncode(<String, dynamic>{
        't': 'welcome',
        'peerId': 'peer${guests.length}',
        'roomCode': 'JM${segs[1]}',
        'role': role,
        'serverMs': _serverNow(),
        'participants': guests.length + (host == null ? 0 : 1),
        'state': welcomeState,
      }));
      ws.listen((data) {
        final msg = jsonDecode(data as String) as Map<String, dynamic>;
        switch (msg['t']) {
          case 'ping':
            pingsSeen.add(msg);
            if (ws.readyState == WebSocket.open) {
              _sendIfOpen(ws, jsonEncode(<String, dynamic>{
                't': 'pong',
                'c': msg['c'],
                's': _serverNow(),
              }));
            }
          case 'state':
          case 'tick':
            hostMessages.add(msg);
            final out = Map<String, dynamic>.from(msg)
              ..['sentAtMs'] = _serverNow();
            for (final g in guests) {
              _sendIfOpen(g, jsonEncode(out));
            }
        }
      });
    });
  }

  void broadcastToGuests(Map<String, dynamic> msg) {
    final encoded = jsonEncode(msg);
    for (final g in guests) {
      _sendIfOpen(g, encoded);
    }
  }

  Future<void> stop() async {
    for (final g in guests) {
      await g.close();
    }
    await host?.close();
    await _server.close(force: true);
  }
}

void main() {
  group('room codes', () {
    test('alphabet excludes 0 O 1 I L and has 31 chars', () {
      const a = JamClient.roomCodeAlphabet;
      expect(a, 'ABCDEFGHJKMNPQRSTUVWXYZ23456789');
      expect(a.length, 31);
      for (final bad in ['0', 'O', '1', 'I', 'L']) {
        expect(a.contains(bad), isFalse, reason: bad);
      }
    });

    test('generateRoomCode yields 6 alphabet chars, JM prefix optional', () {
      final rng = Random(42);
      for (var i = 0; i < 200; i++) {
        final withPrefix = JamClient.generateRoomCode(random: rng);
        expect(withPrefix.length, 8);
        expect(withPrefix.startsWith('JM'), isTrue);
        final bare = JamClient.generateRoomCode(withPrefix: false, random: rng);
        expect(bare.length, 6);
        for (final ch in bare.split('')) {
          expect(JamClient.roomCodeAlphabet.contains(ch), isTrue);
        }
        expect(JamClient.normalizeRoomCode(withPrefix), isNotNull);
      }
    });

    test('normalizeRoomCode strips JM prefix, hyphens, whitespace', () {
      expect(JamClient.normalizeRoomCode('ABCDEF'), 'ABCDEF');
      expect(JamClient.normalizeRoomCode('JM-ABCDEF'), 'ABCDEF');
      expect(JamClient.normalizeRoomCode('JMABCDEF'), 'ABCDEF');
      expect(JamClient.normalizeRoomCode(' jm-abc def '), 'ABCDEF');
      expect(JamClient.normalizeRoomCode('abc-def'), 'ABCDEF');
      expect(JamClient.formatRoomCode('ABCDEF'), 'JMABCDEF');
    });

    test('normalizeRoomCode rejects confusing chars and bad lengths', () {
      for (final bad in ['0', 'O', '1', 'I', 'L']) {
        expect(JamClient.normalizeRoomCode('ABCDE$bad'), isNull, reason: bad);
        expect(JamClient.normalizeRoomCode('JM-ABCDE${bad.toLowerCase()}'),
            isNull,
            reason: bad);
      }
      expect(JamClient.normalizeRoomCode(''), isNull);
      expect(JamClient.normalizeRoomCode('ABCDE'), isNull);
      expect(JamClient.normalizeRoomCode('ABCDEFG'), isNull);
      expect(JamClient.normalizeRoomCode('JMJMABCDEF'), isNull);
      expect(JamClient.normalizeRoomCode('AB!DEF'), isNull);
    });
  });

  group('clock offset (NTP style)', () {
    test('sample formula and RTT', () {
      const s = JamClockSample(
          clientSentMs: 1000, clientReceivedMs: 1100, serverMs: 6050);
      expect(s.rttMs, 100);
      expect(s.clockOffsetMs, 6050 - (1000 + 50));
    });

    test('selectBestClockOffsetMs picks minimum RTT sample', () {
      final samples = <JamClockSample>[
        const JamClockSample(
            clientSentMs: 0, clientReceivedMs: 300, serverMs: 5200),
        const JamClockSample(
            clientSentMs: 200, clientReceivedMs: 230, serverMs: 5216),
        const JamClockSample(
            clientSentMs: 400, clientReceivedMs: 600, serverMs: 5500),
        const JamClockSample(
            clientSentMs: 600, clientReceivedMs: 700, serverMs: 5640),
        const JamClockSample(
            clientSentMs: 800, clientReceivedMs: 1000, serverMs: 5990),
      ];
      // best = 2nd sample: rtt 30 -> offset 5216 - (200 + 15) = 5001
      expect(JamClient.selectBestClockOffsetMs(samples), 5001);
      expect(JamClient.selectBestClockOffsetMs(const []), isNull);
    });
  });

  group('drift', () {
    test('expected position extrapolates only while playing', () {
      expect(
        JamClient.computeExpectedPositionMs(
          reportedPosMs: 10000,
          reportedServerTimeMs: 50000,
          playing: true,
          nowClientMs: 46500,
          clockOffsetMs: 5000,
        ),
        11500,
      );
      expect(
        JamClient.computeExpectedPositionMs(
          reportedPosMs: 10000,
          reportedServerTimeMs: 50000,
          playing: false,
          nowClientMs: 99999,
          clockOffsetMs: 5000,
        ),
        10000,
      );
    });

    test('<= 1200ms returns null, > 1200ms returns expected target', () {
      expect(JamClient.driftCorrectionThresholdMs, 1200);
      expect(
          JamClient.computeDriftSeekTargetMs(
              currentLocalPosMs: 5000, expectedPosMs: 5000),
          isNull);
      expect(
          JamClient.computeDriftSeekTargetMs(
              currentLocalPosMs: 5000, expectedPosMs: 6200),
          isNull);
      expect(
          JamClient.computeDriftSeekTargetMs(
              currentLocalPosMs: 6200, expectedPosMs: 5000),
          isNull);
      expect(
          JamClient.computeDriftSeekTargetMs(
              currentLocalPosMs: 5000, expectedPosMs: 6201),
          6201);
      expect(
          JamClient.computeDriftSeekTargetMs(
              currentLocalPosMs: 9000, expectedPosMs: 7000),
          7000);
    });
  });

  group('peer sanitization', () {
    test('video id validation', () {
      expect(JamClient.isValidVideoId('dQw4w9WgXcQ'), isTrue);
      expect(JamClient.isValidVideoId('a-_B1234567'), isTrue);
      expect(JamClient.isValidVideoId(null), isFalse);
      expect(JamClient.isValidVideoId(''), isFalse);
      expect(JamClient.isValidVideoId('short'), isFalse);
      expect(JamClient.isValidVideoId('dQw4w9WgXcQ1'), isFalse);
      expect(JamClient.isValidVideoId('dQw4w9WgXc!'), isFalse);
      expect(JamClient.isValidVideoId('../../etc/pw'), isFalse);
      expect(JamClient.isValidVideoId('dQw4w9WgXcQ\n'), isFalse);
      expect(JamClient.isValidVideoId('dQw4w9WgXc Q'), isFalse);
    });

    test('artwork allow-list', () {
      for (final ok in [
        'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
        'https://lh3.googleusercontent.com/abc=w544-h544',
        'https://yt3.ggpht.com/abc=s176',
        'https://ytimg.com/x.jpg',
      ]) {
        expect(JamClient.sanitizeArtworkUrl(ok), ok, reason: ok);
      }
      for (final bad in [
        'http://i.ytimg.com/vi/x.jpg',
        'https://evil-ytimg.com/x.jpg',
        'https://attacker.com/ytimg.com',
        'https://ytimg.com.attacker.com/x.jpg',
        'javascript:alert(1)',
        'file:///etc/passwd',
        'https://user@i.ytimg.com/x.jpg',
        'https://i.ytimg.com@evil.com/x.jpg',
        'ftp://i.ytimg.com/x.jpg',
        '',
        'not a url',
      ]) {
        expect(JamClient.sanitizeArtworkUrl(bad), isNull, reason: bad);
      }
      expect(JamClient.sanitizeArtworkUrl(null), isNull);
    });

    test('sanitizePeerTrack drops bad ids and strips bad artwork', () {
      expect(
          JamClient.sanitizePeerTrack(
              <String, dynamic>{'vid': '../../x', 'title': 'x'}),
          isNull);
      expect(JamClient.sanitizePeerTrack(<String, dynamic>{'title': 'x'}),
          isNull);

      final t = JamClient.sanitizePeerTrack(<String, dynamic>{
        'vid': 'dQw4w9WgXcQ',
        'title': '  ${'T' * 500}\u0000  ',
        'artist': '',
        'durMs': 123456,
        'art': 'https://evil.com/a.jpg',
      })!;
      expect(t.videoId, 'dQw4w9WgXcQ');
      expect(t.title.length, lessThanOrEqualTo(JamClient.maxTextLength));
      expect(t.title.contains('\u0000'), isFalse);
      expect(t.artist, 'Unknown artist');
      expect(t.durationMs, 123456);
      expect(t.artworkUrl, isNull);
      expect(t.toSong().filePath, 'ytm://dQw4w9WgXcQ');

      final good = JamClient.sanitizePeerTrack(<String, dynamic>{
        'vid': 'dQw4w9WgXcQ',
        'title': 'Song',
        'artist': 'Artist',
        'art': 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hq.jpg',
      })!;
      expect(good.artworkUrl, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/hq.jpg');
    });

    test('JamRoomState.tryParse sanitizes queue and realigns index', () {
      final s = JamRoomState.tryParse(<String, dynamic>{
        'queue': [
          {'vid': 'bad', 'title': 'x'},
          {'vid': 'aaaaaaaaaaa', 'title': 'A'},
          {'vid': 'bbbbbbbbbbb', 'title': 'B', 'art': 'http://i.ytimg.com/x'},
        ],
        'index': 2,
        'vid': 'bbbbbbbbbbb',
        'posMs': 5000,
        'playing': true,
        'sentAtMs': 777,
      })!;
      expect(s.queue.length, 2);
      expect(s.index, 1);
      expect(s.queue[1].artworkUrl, isNull);
      expect(s.serverTimeMs, 777);
      expect(
          JamRoomState.tryParse(<String, dynamic>{
            'queue': [
              {'vid': 'aaaaaaaaaaa'}
            ],
            'vid': 'ccccccccccc',
          }),
          isNull);
    });

    test('URL building maps http(s) to ws(s) and rejects others', () {
      expect(
          JamClient.buildWebSocketUri(
                  'https://relay.example.workers.dev', 'ABCDEF', JamRole.host)
              .toString(),
          'wss://relay.example.workers.dev/ws/ABCDEF?role=host');
      expect(
          JamClient.buildWebSocketUri(
                  'http://127.0.0.1:8787/', 'ABCDEF', JamRole.guest)
              .toString(),
          'ws://127.0.0.1:8787/ws/ABCDEF?role=guest');
      expect(JamClient.buildWebSocketUri('ftp://x.y', 'ABCDEF', JamRole.guest),
          isNull);
    });
  });

  group('loopback WebSocket integration', () {
    late _FakeRelay relay;
    final clients = <JamClient>[];

    setUp(() async {
      relay = _FakeRelay();
      await relay.start();
    });

    tearDown(() async {
      for (final c in clients) {
        await c.dispose();
      }
      clients.clear();
      await relay.stop();
    });

    JamClient make() {
      final c = JamClient(pingInterval: const Duration(milliseconds: 15));
      clients.add(c);
      return c;
    }

    test('external sockets are blocked under FLUTTER_TEST', () async {
      final c = make();
      expect(
        () => c.connect(
          relayBaseUrl: 'wss://example.com',
          roomCode: 'ABCDEF',
          role: JamRole.guest,
        ),
        throwsStateError,
      );
    });

    test('rejects invalid room code', () async {
      final c = make();
      expect(
        () => c.connect(
          relayBaseUrl: relay.baseUrl,
          roomCode: 'ABCDE0',
          role: JamRole.guest,
        ),
        throwsArgumentError,
      );
    });

    test('welcome triggers 5 pings and min-RTT clock offset', () async {
      final guest = make();
      await guest.connect(
        relayBaseUrl: relay.baseUrl,
        roomCode: 'JM-ABCDEF',
        role: JamRole.guest,
      );
      await guest.clockSynced.timeout(const Duration(seconds: 5));

      expect(relay.pingsSeen.length, 5);
      expect(relay.pingsSeen.every((m) => m['t'] == 'ping' && m['c'] is int),
          isTrue);
      expect(guest.info.roomCode, 'ABCDEF');
      expect(guest.info.role, JamRole.guest);
      expect(guest.info.clockSynced, isTrue);

      final samples = guest.clockSamples;
      expect(samples.length, 5);
      var best = samples.first;
      for (final s in samples) {
        if (s.rttMs < best.rttMs) best = s;
        // exact formula for every sample (server skew is +5000ms)
        expect(s.clockOffsetMs,
            s.serverMs - (s.clientSentMs + (s.rttMs ~/ 2)));
      }
      expect(guest.clockOffsetMs, best.clockOffsetMs);
      expect(guest.clockOffsetMs, closeTo(5000, 200));
    });

    test('host publishes RoomState + Tick; guest gets sanitized data + drift',
        () async {
      final guest = make();
      final host = make();

      await guest.connect(
          relayBaseUrl: relay.baseUrl,
          roomCode: 'ABCDEF',
          role: JamRole.guest);
      await host.connect(
          relayBaseUrl: relay.baseUrl,
          roomCode: 'ABCDEF',
          role: JamRole.host);
      await guest.clockSynced.timeout(const Duration(seconds: 5));
      await host.clockSynced.timeout(const Duration(seconds: 5));
      expect(host.info.role, JamRole.host);

      final stateF = guest.roomStateStream.first;
      final tickF = guest.tickStream.first;

      // Host-side API only sends valid data; craft hostile data via the raw
      // relay socket to prove the guest sanitizes what it receives.
      expect(
        host.sendRoomState(
          queue: const [
            JamTrack(
              videoId: 'aaaaaaaaaaa',
              title: 'A',
              artist: 'Art',
              artworkUrl: 'https://evil.com/x.jpg',
            ),
            JamTrack(videoId: 'bbbbbbbbbbb', title: 'B', artist: 'Art'),
          ],
          index: 1,
          vid: 'bbbbbbbbbbb',
          posMs: 20000,
          playing: true,
        ),
        isTrue,
      );
      expect(host.sendRoomState(queue: const [], index: 0, vid: 'bad', posMs: 0, playing: false),
          isFalse);

      final room = await stateF.timeout(const Duration(seconds: 5));
      expect(room.vid, 'bbbbbbbbbbb');
      expect(room.index, 1);
      expect(room.queue.first.artworkUrl, isNull);
      expect(room.playing, isTrue);
      expect(room.posMs, 20000);

      expect(host.sendTick(vid: 'bbbbbbbbbbb', posMs: 25000, playing: true),
          isTrue);
      final tick = await tickF.timeout(const Duration(seconds: 5));
      expect(tick.vid, 'bbbbbbbbbbb');
      expect(tick.posMs, 25000);

      // Drift: guest is 3s behind the host's reported position -> seek.
      final expected = JamClient.computeExpectedPositionMs(
        reportedPosMs: tick.posMs,
        reportedServerTimeMs: tick.serverTimeMs,
        playing: tick.playing,
        nowClientMs: guest.clockMs(),
        clockOffsetMs: guest.clockOffsetMs,
      );
      expect(expected, closeTo(25000, 600));
      final target = JamClient.computeDriftSeekTargetMs(
          currentLocalPosMs: 22000, expectedPosMs: expected);
      expect(target, expected);
      expect(
          JamClient.computeDriftSeekTargetMs(
              currentLocalPosMs: expected - 500, expectedPosMs: expected),
          isNull);
    });

    test('hostile relay payloads are sanitized on the guest', () async {
      relay.welcomeState = <String, dynamic>{
        'queue': [
          {
            'vid': 'aaaaaaaaaaa',
            'title': 'Evil',
            'artist': 'X',
            'art': 'https://attacker.com/ytimg.com',
          },
          {'vid': '../../../etc', 'title': 'bad'},
        ],
        'index': 0,
        'vid': 'aaaaaaaaaaa',
        'posMs': 1000,
        'playing': false,
        'sentAtMs': 1,
      };
      final guest = make();
      final stateF = guest.roomStateStream.first;
      await guest.connect(
          relayBaseUrl: relay.baseUrl,
          roomCode: 'ABCDEF',
          role: JamRole.guest);
      final room = await stateF.timeout(const Duration(seconds: 5));
      expect(room.queue.length, 1);
      expect(room.queue.single.artworkUrl, isNull);
      expect(guest.lastRoomState, isNotNull);
    });

    test('dispose closes the socket cleanly', () async {
      final guest = make();
      await guest.connect(
          relayBaseUrl: relay.baseUrl,
          roomCode: 'ABCDEF',
          role: JamRole.guest);
      await guest.dispose();
      expect(guest.status, JamConnectionStatus.connected);
      await guest.dispose(); // idempotent
    });

    test('JamTrack.fromSong only shares valid ytm:// tracks', () {
      Song makeSong(String path, {String? art}) => Song(
            id: 'id',
            title: 'T',
            artist: 'A',
            album: 'Alb',
            albumArtist: 'A',
            genre: 'G',
            year: 2025,
            trackNumber: 1,
            discNumber: 1,
            duration: 180000,
            filePath: path,
            fileName: 'f',
            format: 'YTM',
            bitrate: 160,
            sampleRate: 48000,
            fileSize: 0,
            artworkPath: art,
            dateAdded: DateTime(2025),
            playCount: 0,
            isFavorite: false,
          );

      expect(JamTrack.fromSong(makeSong('/storage/emulated/0/song.mp3')), isNull);
      expect(JamTrack.fromSong(makeSong('ytm://invalid')), isNull);
      final ok = JamTrack.fromSong(makeSong(
        'ytm://dQw4w9WgXcQ',
        art: 'https://evil.example/cover.jpg',
      ));
      expect(ok, isNotNull);
      expect(ok!.videoId, 'dQw4w9WgXcQ');
      expect(ok.artworkUrl, isNull);
    });

    test('jamProvider validates room codes and joins/leaves loopback relay',
        () async {
      final container = ProviderContainer(
        overrides: [
          jamClientFactoryProvider.overrideWithValue(
            () => JamClient(pingInterval: const Duration(milliseconds: 15)),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(jamProvider.notifier);
      await notifier.joinRoom(relayBaseUrl: relay.baseUrl, roomCode: 'BAD000');
      expect(container.read(jamProvider).status, JamStatus.error);

      await notifier.joinRoom(
          relayBaseUrl: relay.baseUrl, roomCode: 'JM-ABCDEF');
      final joined = container.read(jamProvider);
      expect(joined.status, JamStatus.connected);
      expect(joined.role, JamRole.guest);
      expect(joined.roomCode, 'ABCDEF');
      expect(joined.displayRoomCode, 'JMABCDEF');

      await notifier.leaveRoom();
      expect(container.read(jamProvider).status, JamStatus.idle);
      expect(container.read(jamProvider).roomCode, isNull);
    });

    test('host_left followed by host peer_joined clears hostLeft and errorMessage',
        () async {
      final container = ProviderContainer(
        overrides: [
          jamClientFactoryProvider.overrideWithValue(
            () => JamClient(pingInterval: const Duration(milliseconds: 15)),
          ),
        ],
      );
      addTearDown(container.dispose);

      Future<void> waitUntil(bool Function() predicate) async {
        final deadline = DateTime.now().add(const Duration(seconds: 3));
        while (!predicate() && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      final notifier = container.read(jamProvider.notifier);
      await notifier.joinRoom(
        relayBaseUrl: relay.baseUrl,
        roomCode: 'JM-ABCDEF',
      );
      expect(container.read(jamProvider).status, JamStatus.connected);
      await waitUntil(() => container.read(jamProvider).participantCount > 0);
      expect(container.read(jamProvider).participantCount, greaterThan(0));
      expect(container.read(jamProvider).hostLeft, isFalse);

      relay.broadcastToGuests({'t': 'host_left'});
      await waitUntil(() => container.read(jamProvider).hostLeft);
      expect(container.read(jamProvider).hostLeft, isTrue);
      expect(container.read(jamProvider).errorMessage, 'Host left the Jam');

      relay.broadcastToGuests({
        't': 'peer_joined',
        'role': 'host',
        'participants': 2,
      });
      await waitUntil(() => !container.read(jamProvider).hostLeft);
      expect(container.read(jamProvider).hostLeft, isFalse);
      expect(container.read(jamProvider).errorMessage, isNull);
      expect(container.read(jamProvider).participantCount, 2);

      await notifier.leaveRoom();
    });

    testWidgets(
      'JamSessionSheet validates join code, hosts/displays room code, handles host reconnect, and leaves room',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final fakeNotifier = _FakeJamNotifier();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              jamProvider.overrideWith(() => fakeNotifier),
              jamRelayUrlProvider.overrideWith(
                () => _StaticJamRelayUrlNotifier(relay.baseUrl),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(body: JamSessionSheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Host Jam'), findsOneWidget);
        expect(find.text('Join Jam'), findsOneWidget);

        // Invalid room code shows inline validation error
        await tester.enterText(find.byType(TextField).first, 'BAD000');
        await tester.tap(find.text('Join Jam'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Invalid room code'), findsOneWidget);
        expect(fakeNotifier.joinCalls, 0);

        // Host Jam switches sheet to active view with room code & Leave Jam
        await tester.tap(find.text('Host Jam'));
        await tester.pumpAndSettle();
        expect(fakeNotifier.hostCalls, 1);
        expect(find.text('JMABCDEF'), findsOneWidget);
        expect(find.text('Leave Jam'), findsOneWidget);

        // Simulate guest seeing hostLeft warning, then clearing on host return
        fakeNotifier.setTestState(
          const JamSessionState(
            status: JamStatus.connected,
            role: JamRole.guest,
            roomCode: 'ABCDEF',
            participantCount: 1,
            hostLeft: true,
            errorMessage: 'Host left the Jam',
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Host disconnected'),
          findsOneWidget,
        );

        fakeNotifier.setTestState(
          const JamSessionState(
            status: JamStatus.connected,
            role: JamRole.guest,
            roomCode: 'ABCDEF',
            participantCount: 2,
            hostLeft: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Host disconnected'), findsNothing);

        // Leave Jam returns to idle view
        await tester.tap(find.text('Leave Jam'));
        await tester.pumpAndSettle();
        expect(fakeNotifier.leaveCalls, 1);
        expect(find.text('Host Jam'), findsOneWidget);
      },
    );
  });
}

class _StaticJamRelayUrlNotifier extends JamRelayUrlNotifier {
  _StaticJamRelayUrlNotifier(this._url);
  final String _url;

  @override
  Future<String> build() async => _url;
}

class _FakeJamNotifier extends JamNotifier {
  int hostCalls = 0;
  int joinCalls = 0;
  int leaveCalls = 0;

  @override
  JamSessionState build() => const JamSessionState();

  void setTestState(JamSessionState next) {
    state = next;
  }

  @override
  Future<void> hostRoom({
    required String relayBaseUrl,
    String? roomCode,
  }) async {
    hostCalls++;
    state = JamSessionState(
      status: JamStatus.connected,
      role: JamRole.host,
      roomCode: 'ABCDEF',
      participantCount: 1,
      relayUrl: relayBaseUrl,
    );
  }

  @override
  Future<void> joinRoom({
    required String relayBaseUrl,
    required String roomCode,
  }) async {
    joinCalls++;
    state = JamSessionState(
      status: JamStatus.connected,
      role: JamRole.guest,
      roomCode: JamClient.normalizeRoomCode(roomCode),
      participantCount: 2,
      relayUrl: relayBaseUrl,
    );
  }

  @override
  Future<void> leaveRoom() async {
    leaveCalls++;
    state = const JamSessionState();
  }
}
