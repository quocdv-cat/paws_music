import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/diagnostics/app_logger.dart';
import 'package:paws_music/core/services/diagnostics/crash_reporter.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_challenge_solver.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'helpers/just_audio_test_mock.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _RecordingAuthBridge implements YouTubeAuthBridge {
  int clearCookiesCalls = 0;
  Map<String, String>? nextWebViewResult;

  @override
  Future<void> clearCookies() async {
    clearCookiesCalls++;
  }

  @override
  Future<Map<String, String>?> startWebViewLogin() async => nextWebViewResult;
}

class _FakeChallengeSolver implements YouTubeChallengeSolver {
  _FakeChallengeSolver({this.supported = true});

  bool supported;
  final int signatureTimestamp = 20600;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<YouTubePreparedPlayer?> preparePlayer() async =>
      YouTubePreparedPlayer(
        playerId: 'fake_player_id',
        signatureTimestamp: signatureTimestamp,
      );

  @override
  Future<YouTubeChallengeSolution?> solve({
    List<String> n = const [],
    List<String> sig = const [],
  }) async {
    return YouTubeChallengeSolution(
      n: {for (final item in n) item: 'solved_n_$item'},
      sig: {for (final item in sig) item: 'solved_sig_$item'},
      signatureTimestamp: signatureTimestamp,
    );
  }

  @override
  Future<void> reset() async {}
}

Song _localSong(String id) => Song(
      id: id,
      title: 'Local $id',
      artist: 'Local Artist',
      album: 'Local Album',
      albumArtist: 'Local Artist',
      genre: 'Indie',
      year: 2026,
      trackNumber: 1,
      discNumber: 1,
      duration: 180000,
      filePath: '/storage/emulated/0/Music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 3200000,
      artworkPath: null,
      dateAdded: DateTime(2026, 12, 1),
      playCount: 0,
      isFavorite: false,
    );

Song _ytmSong(String videoId, {String? artworkPath}) => Song(
      id: 'ytm_$videoId',
      title: 'YTM $videoId',
      artist: 'YTM Artist',
      album: 'YouTube Music',
      albumArtist: 'YTM Artist',
      genre: 'YouTube Music',
      year: 2026,
      trackNumber: 0,
      discNumber: 0,
      duration: 210000,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: artworkPath,
      dateAdded: DateTime(2026, 12, 1),
      playCount: 0,
      isFavorite: false,
    );

Uint8List _fakePngWithDimensions(int width, int height) {
  final data = ByteData(32);
  // PNG magic header
  const sig = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < sig.length; i++) {
    data.setUint8(i, sig[i]);
  }
  // IHDR chunk length = 13
  data.setUint32(8, 13, Endian.big);
  // 'IHDR'
  data.setUint8(12, 0x49);
  data.setUint8(13, 0x48);
  data.setUint8(14, 0x44);
  data.setUint8(15, 0x52);
  // Width & height (big-endian uint32)
  data.setUint32(16, width, Endian.big);
  data.setUint32(20, height, Endian.big);
  return data.buffer.asUint8List();
}

Map<String, dynamic> _accountMenuJson(String name, {String? handle}) {
  return {
    'actions': [
      {
        'openPopupAction': {
          'popup': {
            'multiPageMenuRenderer': {
              'header': {
                'activeAccountHeaderRenderer': {
                  'accountName': {
                    'runs': [
                      {'text': name},
                    ],
                  },
                  if (handle != null)
                    'channelHandle': {
                      'runs': [
                        {'text': handle},
                      ],
                    },
                },
              },
            },
          },
        },
      },
    ],
  };
}

Map<String, dynamic> _validPlayerJson({
  required String url,
  String mimeType = 'audio/webm; codecs="opus"',
  int bitrate = 160000,
  String? thumbnailUrl,
  int? expiresInSeconds,
}) {
  return {
    'playabilityStatus': {'status': 'OK'},
    if (thumbnailUrl != null)
      'videoDetails': {
        'thumbnail': {
          'thumbnails': [
            {'url': thumbnailUrl, 'width': 1200, 'height': 1200},
          ],
        },
      },
    'streamingData': {
      if (expiresInSeconds != null) 'expiresInSeconds': '$expiresInSeconds',
      'adaptiveFormats': [
        {
          'itag': 251,
          'mimeType': mimeType,
          'bitrate': bitrate,
          'contentLength': '123456',
          'url': url,
        },
      ],
    },
  };
}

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

  tearDown(() async {
    AudioPlayerService.instance.allowProxyInTest = false;
    YouTubeBackend.instance.streamResolverOverride = null;
    YouTubeBackend.instance.invalidateStreamCache();
    YouTubeStreamProxy.instance.clearAllStreams();
    await AudioPlayerService.instance.clearQueue();
    AudioPlayerService.instance.resetYtmRecoveryStateForTest();
  });

  // ===========================================================================
  // §2 Auth Lifecycle, Isolation & Validation (B4, B5, B8)
  // ===========================================================================
  group('§2 Auth Lifecycle, Cache Isolation & Input Validation', () {
    test('full save -> restart restore -> logout -> re-login lifecycle clears stream cache & proxy across transitions (B4)', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final secureStorage = InMemoryYouTubeSecureStorage();
        final bridge = _RecordingAuthBridge();

        final innerTube1 = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/account/account_menu')) {
              return http.Response(
                jsonEncode(_accountMenuJson('Synthetic User A', handle: '@synA')),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        );
        final musicSvc1 = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/visitor_id')) {
              return http.Response(
                jsonEncode({'responseContext': {'visitorData': 'FAKE_VD_1'}}),
                200,
              );
            }
            return http.Response(
              jsonEncode(_validPlayerJson(
                url: 'https://rr1.googlevideo.com/videoplayback?itag=251&v=1',
              )),
              200,
            );
          }),
        );
        final backend1 = YouTubeBackend(
          authService: YouTubeAuthService(
            bridge: bridge,
            secureStorage: secureStorage,
          ),
          innerTubeService: innerTube1,
          musicService: musicSvc1,
          connectivityChecker: () async => true,
        );
        addTearDown(() {
          innerTube1.close();
          musicSvc1.dispose();
        });

        final container1 = ProviderContainer(
          overrides: [youtubeBackendProvider.overrideWithValue(backend1)],
        );
        addTearDown(container1.dispose);

        await container1.read(ytmAccountProvider.future);
        final signedIn = await container1
            .read(ytmAccountProvider.notifier)
            .signInWithCookie(
              'SAPISID=fake_sapisid_user_a; SID=fake_sid_user_a',
              visitorData: 'FAKE_VD_A',
              authUser: '1',
            );
        expect(signedIn.accountName, 'Synthetic User A');
        expect(signedIn.authUser, '1');

        // Simulate app restart with fresh backend + ProviderContainer backed by same secure storage
        final innerTube2 = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/account/account_menu')) {
              return http.Response(
                jsonEncode(_accountMenuJson('Synthetic User B', handle: '@synB')),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        );
        final musicSvc2 = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/visitor_id')) {
              return http.Response(
                jsonEncode({'responseContext': {'visitorData': 'FAKE_VD_2'}}),
                200,
              );
            }
            return http.Response(
              jsonEncode(_validPlayerJson(
                url: 'https://rr1.googlevideo.com/videoplayback?itag=251&v=2',
              )),
              200,
            );
          }),
        );
        final backend2 = YouTubeBackend(
          authService: YouTubeAuthService(
            bridge: bridge,
            secureStorage: secureStorage,
          ),
          innerTubeService: innerTube2,
          musicService: musicSvc2,
          connectivityChecker: () async => true,
        );
        addTearDown(() {
          innerTube2.close();
          musicSvc2.dispose();
        });

        final container2 = ProviderContainer(
          overrides: [youtubeBackendProvider.overrideWithValue(backend2)],
        );
        addTearDown(container2.dispose);

        final restored = await container2.read(ytmAccountProvider.future);
        expect(restored, isNotNull);
        expect(restored!.accountName, 'Synthetic User A');
        expect(restored.authUser, '1');

        // Populate backend stream cache, musicService stream cache, and proxy stream
        await backend2.resolveStream('lifecycle_vid');
        await YouTubeStreamProxy.instance.registerStream(
          key: 'lifecycle_vid',
          stream: const ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 1000,
          ),
        );
        expect(backend2.streamCacheLengthForTest, 1);
        expect(musicSvc2.streamCacheLengthForTest, 1);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 1);

        // Logout clears caches, proxy, cookies, and session
        final epochBeforeLogout = backend2.sessionEpoch;
        await container2.read(ytmAccountProvider.notifier).signOut();
        expect(container2.read(ytmAccountProvider).asData?.value, isNull);
        expect(backend2.streamCacheLengthForTest, 0);
        expect(musicSvc2.streamCacheLengthForTest, 0);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 0);
        expect(bridge.clearCookiesCalls, greaterThanOrEqualTo(1));
        expect(backend2.sessionEpoch, epochBeforeLogout + 1);

        // Prime anonymous stream cache + proxy before re-login
        await backend2.resolveStream('anon_before_relogin');
        await YouTubeStreamProxy.instance.registerStream(
          key: 'anon_before_relogin',
          stream: const ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 1000,
          ),
        );
        expect(backend2.streamCacheLengthForTest, 1);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 1);

        // Re-login clears previous anonymous stream cache & proxy streams
        final relogged = await container2
            .read(ytmAccountProvider.notifier)
            .signInWithCookie(
              'SAPISID=fake_sapisid_user_b; SID=fake_sid_user_b',
              authUser: '2',
            );
        expect(relogged.accountName, 'Synthetic User B');
        expect(relogged.authUser, '2');
        expect(backend2.streamCacheLengthForTest, 0);
        expect(musicSvc2.streamCacheLengthForTest, 0);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 0);
      }, _RealHttpOverrides());
    });

    test('B4: auth-expiry via authExpiredStream (clearBackendSession: false) stops/strips ytm:// playback, clears caches, proxy, cookies & saved YTM queue', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final secureStorage = InMemoryYouTubeSecureStorage();
        final bridge = _RecordingAuthBridge();
        final authSvc = YouTubeAuthService(
          bridge: bridge,
          secureStorage: secureStorage,
        );
        const session = YouTubeAccountSession(
          cookie: 'SAPISID=fake_sapisid_exp; SID=fake_sid_exp',
          visitorData: 'FAKE_VD_EXP',
        );
        await authSvc.saveSession(session);

        // Seed persisted saved queue containing mixed ytm + local tracks
        final prefs = await SharedPreferences.getInstance();
        final ytmTrack = _ytmSong('exp_vid_1');
        final localTrack = _localSong('local_keep_exp');
        await prefs.setString(
          'player_saved_queue',
          jsonEncode({
            'version': 2,
            'songIds': [ytmTrack.id, localTrack.id],
            'inlineSongs': {
              ytmTrack.id: ytmTrack.toJson(),
              localTrack.id: localTrack.toJson(),
            },
          }),
        );
        await prefs.setInt('player_saved_index', 0);

        // Start active playback on ytm:// track in AudioPlayerService
        final player = AudioPlayerService.instance;
        await player.ensureInitialized();
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {quality = StreamQuality.high}) async =>
                const ResolvedAudioStream(
                  url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
                  format: 'WEBM',
                  bitrateKbps: 160,
                  contentLength: 1000,
                );
        await player.setQueue([ytmTrack, localTrack], startIndex: 0);
        await player.play();
        expect(player.currentState.currentSong?.filePath, 'ytm://exp_vid_1');
        expect(player.currentState.isPlaying, isTrue);

        // Backend whose InnerTube call returns 401 -> emits authExpiredStream
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((_) async => http.Response('Unauthorized', 401)),
        );
        final musicSvc = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/visitor_id')) {
              return http.Response(
                jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
                200,
              );
            }
            return http.Response(
              jsonEncode(_validPlayerJson(
                url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
              )),
              200,
            );
          }),
        );
        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );
        addTearDown(() {
          innerTube.close();
          musicSvc.dispose();
        });

        final container = ProviderContainer(
          overrides: [youtubeBackendProvider.overrideWithValue(backend)],
        );
        addTearDown(container.dispose);

        final loaded = await container.read(ytmAccountProvider.future);
        expect(loaded, isNotNull);

        // Populate backend stream cache, musicService stream cache, and proxy stream
        await backend.resolveStream('exp_vid_1');
        await YouTubeStreamProxy.instance.registerStream(
          key: 'exp_vid_1',
          stream: const ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 1000,
          ),
        );
        expect(backend.streamCacheLengthForTest, 1);
        expect(musicSvc.streamCacheLengthForTest, 1);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 1);

        final epochBefore = backend.sessionEpoch;
        await expectLater(
          backend.getAccountInfo(session),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.isAuthExpired, 'isAuthExpired', isTrue),
          ),
        );
        // Allow authExpiredStream listener -> markSessionExpired(clearBackendSession: false) to finish
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          if (container.read(ytmAuthExpiredProvider) &&
              !player.currentState.queue.any((s) => s.id == ytmTrack.id)) {
            break;
          }
        }

        expect(container.read(ytmAuthExpiredProvider), isTrue);
        expect(container.read(ytmAccountProvider).asData?.value, isNull);
        expect(backend.sessionEpoch, epochBefore + 1); // bumped once, not twice
        expect(backend.streamCacheLengthForTest, 0);
        expect(musicSvc.streamCacheLengthForTest, 0);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 0);
        expect(bridge.clearCookiesCalls, greaterThanOrEqualTo(1));

        // Active ytm:// playback stopped & stripped while local track preserved
        expect(player.currentState.isPlaying, isFalse);
        expect(
          player.currentState.queue.map((s) => s.id).toList(),
          [localTrack.id],
        );

        // Saved queue stripped of ytm_ entry
        final savedAfter = jsonDecode(prefs.getString('player_saved_queue')!)
            as Map<String, dynamic>;
        expect(savedAfter['songIds'], [localTrack.id]);
      }, _RealHttpOverrides());
    });

    test('B4: switchChannel clears stream cache, music service cache, and registered proxy streams', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final secureStorage = InMemoryYouTubeSecureStorage();
        final authSvc = YouTubeAuthService(
          bridge: _RecordingAuthBridge(),
          secureStorage: secureStorage,
        );
        const personalSession = YouTubeAccountSession(
          cookie: 'SAPISID=fake_sapisid_switch; SID=fake_sid_switch',
          dataSyncId: '900111222||',
          accountName: 'Personal User',
        );
        await authSvc.saveSession(personalSession);

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/account/account_menu')) {
              return http.Response(
                jsonEncode(_accountMenuJson('Brand Studio', handle: '@brand')),
                200,
              );
            }
            return http.Response('{}', 200);
          }),
        );
        final musicSvc = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/visitor_id')) {
              return http.Response(
                jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
                200,
              );
            }
            return http.Response(
              jsonEncode(_validPlayerJson(
                url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
              )),
              200,
            );
          }),
        );
        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );
        addTearDown(() {
          innerTube.close();
          musicSvc.dispose();
        });

        await backend.resolveStream('channel_switch_vid');
        await YouTubeStreamProxy.instance.registerStream(
          key: 'channel_switch_vid',
          stream: const ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 1000,
          ),
        );
        expect(backend.streamCacheLengthForTest, 1);
        expect(musicSvc.streamCacheLengthForTest, 1);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 1);

        const brandChannel = YtmAccountChannel(
          name: 'Brand Studio',
          handle: '@brand',
          pageId: '1084756192',
          dataSyncId: '1084756192||900111222',
        );
        final switched = await backend.switchChannel(brandChannel);
        expect(switched.pageId, '1084756192');
        expect(backend.streamCacheLengthForTest, 0);
        expect(musicSvc.streamCacheLengthForTest, 0);
        expect(YouTubeStreamProxy.instance.registeredStreamCount, 0);
      }, _RealHttpOverrides());
    });

    test('invalid/corrupt stored session JSON in secure storage auto-clears cleanly and recovers to anonymous mode', () async {
      SharedPreferences.setMockInitialValues({});
      for (final corruptPayload in [
        '{this is not valid json',
        '["unexpected_list"]',
        jsonEncode({'cookie': 'SID=fake_sid_without_sapisid'}),
      ]) {
        final secureStorage = InMemoryYouTubeSecureStorage();
        await secureStorage.write('ytm_account_session_v1', corruptPayload);
        final authSvc = YouTubeAuthService(
          bridge: _RecordingAuthBridge(),
          secureStorage: secureStorage,
        );
        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: YouTubeInnerTubeService(
            client: MockClient((_) async => http.Response('{}', 200)),
          ),
          musicService: YouTubeMusicService.forTesting(),
        );
        final container = ProviderContainer(
          overrides: [youtubeBackendProvider.overrideWithValue(backend)],
        );

        final restored = await container.read(ytmAccountProvider.future);
        expect(restored, isNull);
        expect(await secureStorage.read('ytm_account_session_v1'), isNull);
        expect(container.read(ytmAuthExpiredProvider), isFalse);
        container.dispose();
      }
    });

    test('B8: signInWithCookie rejects non-digit/CRLF authUser and CRLF in visitorData/dataSyncId/pageId', () async {
      SharedPreferences.setMockInitialValues({});
      final authSvc = YouTubeAuthService(
        bridge: _RecordingAuthBridge(),
        secureStorage: InMemoryYouTubeSecureStorage(),
      );
      const validCookie = 'SAPISID=fake_sapisid_val; SID=fake_sid_val';

      for (final badAuthUser in [
        'abc',
        '-1',
        '0; X-Evil=1',
        '0\r\nX-Injected: 1',
        '0\n',
        '1\r',
      ]) {
        await expectLater(
          authSvc.signInWithCookie(validCookie, authUser: badAuthUser),
          throwsA(isA<FormatException>()),
          reason: 'Expected FormatException for authUser="$badAuthUser"',
        );
      }

      await expectLater(
        authSvc.signInWithCookie(
          validCookie,
          visitorData: 'FAKE_VD\r\nX-Evil: 1',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        authSvc.signInWithCookie(
          validCookie,
          dataSyncId: '123||456\nX-Evil: 1',
        ),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        authSvc.signInWithCookie(
          validCookie,
          pageId: '987654\r\nX-Evil: 1',
        ),
        throwsA(isA<FormatException>()),
      );

      final clean = await authSvc.signInWithCookie(
        validCookie,
        visitorData: 'FAKE_VD_CLEAN',
        dataSyncId: '12345||67890',
        pageId: '12345',
        authUser: '3',
      );
      expect(clean.authUser, '3');
      expect(clean.pageId, '12345');
      expect(clean.visitorData, 'FAKE_VD_CLEAN');
    });

    test('B5 (YTM-07): gated auth fallback (TVHTML5 & auth VISIONOS) never poisons anon stream cache key', () async {
      const sessionA = YouTubeAccountSession(
        cookie: 'SAPISID=fake_sapisid_a; SID=fake_sid_a',
        visitorData: 'FAKE_VD_A',
        pageId: '1084756',
        authUser: '2',
      );
      const sessionB = YouTubeAccountSession(
        cookie: 'SAPISID=fake_sapisid_b; SID=fake_sid_b',
        visitorData: 'FAKE_VD_B',
        authUser: '0',
      );

      // Subcase 1: LOGIN_REQUIRED -> gated auth VISIONOS fallback (solver unsupported)
      var authedVisionCalls = 0;
      var anonVisionCalls = 0;
      final svcVision = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_ANON_VD'}}),
              200,
            );
          }
          if (req.url.path.contains('/player')) {
            if (req.headers.containsKey('Authorization')) {
              authedVisionCalls++;
              return http.Response(
                jsonEncode(_validPlayerJson(
                  url:
                      'https://rr1.googlevideo.com/videoplayback?itag=251&user=${req.headers['X-Goog-AuthUser']}',
                )),
                200,
              );
            }
            anonVisionCalls++;
            return http.Response(
              jsonEncode({
                'playabilityStatus': {
                  'status': 'LOGIN_REQUIRED',
                  'reason': 'Private track',
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
        challengeSolver: _FakeChallengeSolver(supported: false),
        localeNameProvider: () => 'en_US',
      );
      addTearDown(svcVision.dispose);

      final resA = await svcVision.resolveAudioStream(
        'gated_private_vid',
        session: sessionA,
        useAuthHeaders: false,
      );
      expect(resA.url, contains('user=2'));
      expect(anonVisionCalls, 1);
      expect(authedVisionCalls, 1);

      // Verify cache key uses authenticated scope, NEVER '_anon_'
      final keysVision = svcVision.streamCacheKeysForTest;
      expect(keysVision, hasLength(1));
      expect(keysVision.single, contains('_auth_2_1084756_'));
      expect(keysVision.single, isNot(contains('_anon_')));

      // Anonymous caller MUST NOT get user A's cached stream
      await expectLater(
        svcVision.resolveAudioStream('gated_private_vid', session: null),
        throwsA(
          isA<YouTubeStreamException>().having(
            (e) => e.type,
            'type',
            YouTubePlayabilityError.loginRequired,
          ),
        ),
      );
      expect(anonVisionCalls, 2);

      // Different signed-in account MUST NOT get user A's cached stream
      final resB = await svcVision.resolveAudioStream(
        'gated_private_vid',
        session: sessionB,
        useAuthHeaders: false,
      );
      expect(resB.url, contains('user=0'));
      expect(authedVisionCalls, 2);

      // Repeat call by same sessionA hits cache cleanly (no extra upstream calls)
      final resACached = await svcVision.resolveAudioStream(
        'gated_private_vid',
        session: sessionA,
        useAuthHeaders: false,
      );
      expect(resACached.url, contains('user=2'));
      expect(authedVisionCalls, 2);

      // Subcase 2: AGE_CHECK_REQUIRED -> gated auth TVHTML5 fallback
      var tvCalls = 0;
      final svcTv = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_ANON_VD'}}),
              200,
            );
          }
          if (req.url.path.contains('/player')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final clientName = body['context']['client']['clientName'];
            if (clientName == 'VISIONOS') {
              return http.Response(
                jsonEncode({
                  'playabilityStatus': {
                    'status': 'AGE_CHECK_REQUIRED',
                    'reason': 'Sign in to confirm your age',
                  },
                }),
                200,
              );
            }
            if (clientName == 'TVHTML5') {
              tvCalls++;
              return http.Response(
                jsonEncode(_validPlayerJson(
                  url: 'https://rr2.googlevideo.com/videoplayback?itag=251&src=tv',
                )),
                200,
              );
            }
          }
          if (req.url.host == 'rr2.googlevideo.com') {
            return http.Response('ab', 206);
          }
          return http.Response('{}', 404);
        }),
        challengeSolver: _FakeChallengeSolver(supported: true),
        delayFn: (_) async {},
        localeNameProvider: () => 'en_US',
      );
      addTearDown(svcTv.dispose);

      final tvStream = await svcTv.resolveAudioStream(
        'gated_age_vid',
        session: sessionA,
        useAuthHeaders: false,
      );
      expect(tvStream.url, contains('src=tv'));
      expect(tvCalls, 1);
      expect(svcTv.streamCacheKeysForTest.single, contains('_auth_2_1084756_'));
      expect(svcTv.streamCacheKeysForTest.single, isNot(contains('_anon_')));

      // Anonymous caller MUST NOT get TVHTML5 cached stream
      await expectLater(
        svcTv.resolveAudioStream('gated_age_vid', session: null),
        throwsA(
          isA<YouTubeStreamException>().having(
            (e) => e.type,
            'type',
            YouTubePlayabilityError.ageRestricted,
          ),
        ),
      );
    });
  });

  // ===========================================================================
  // §3 Stream Resolution Resilience, Cancellation & Fallback Chain (B7, B9)
  // ===========================================================================
  group('§3 Stream Resolution Backoff Cancel, SocketException, 5xx Cascade & InnerTube Retry', () {
    test('B7: _postWithBackoff aborts immediately on cancelToken.cancel() instead of waiting 15s Retry-After', () async {
      final delayEntered = Completer<Duration>();
      final neverEndingDelay = Completer<void>();
      var playerAttempts = 0;

      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          playerAttempts++;
          return http.Response(
            'rate limited',
            429,
            headers: const {'retry-after': '15'},
          );
        }),
        delayFn: (d) {
          if (!delayEntered.isCompleted) delayEntered.complete(d);
          return neverEndingDelay.future;
        },
      );
      addTearDown(svc.dispose);

      final token = YouTubeCancelToken();
      final future = svc.resolveAudioStream(
        'backoff_cancel_vid',
        cancelToken: token,
      );

      final requestedDelay = await delayEntered.future;
      expect(requestedDelay, const Duration(seconds: 15));

      token.cancel();
      await expectLater(future, throwsA(isA<YouTubeCancelledException>()));
      expect(playerAttempts, 1);
    });

    test('SocketException across VISIONOS, IOS_PRODUCER, and fallback surfaces clean error without hanging or infinite retries', () async {
      var httpCalls = 0;
      var fallbackCalls = 0;

      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          httpCalls++;
          throw const SocketException('Network unreachable');
        }),
        fallbackManifestFetcher: (videoId, clients) async {
          fallbackCalls++;
          throw const SocketException('Network unreachable');
        },
        delayFn: (_) async {},
      );
      addTearDown(svc.dispose);

      await expectLater(
        svc.resolveAudioStream('offline_socket_vid'),
        throwsA(isA<SocketException>()),
      );
      // Bounded attempts: visitor_id + VISIONOS + visitor_id + IOS_PRODUCER (4) and 5 fallback clients
      expect(httpCalls, lessThanOrEqualTo(6));
      expect(fallbackCalls, 5);
    });

    test('HTTP 500/502/504 across VISIONOS -> IOS_PRODUCER -> youtube_explode_dart fallback & timeout -> YouTubePlayabilityError.timeout', () async {
      // Subcase A: 500 on VISIONOS -> 502 on IOS_PRODUCER -> 504 on first 4 fallback clients -> 5th succeeds
      final clientsHit = <String>[];
      var fallbackIdx = 0;
      final svcCascade = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final clientName = body['context']['client']['clientName'] as String;
          clientsHit.add(clientName);
          if (clientName == 'VISIONOS') {
            return http.Response('internal error', 500);
          }
          if (clientName == 'IOS_PRODUCER') {
            return http.Response('bad gateway', 502);
          }
          return http.Response('gateway timeout', 504);
        }),
        delayFn: (_) async {},
        jitterFn: () => 0.0,
        fallbackManifestFetcher: (videoId, clients) async {
          fallbackIdx++;
          if (fallbackIdx < 5) {
            throw const YouTubeStreamException(
              type: YouTubePlayabilityError.transientHttp,
              statusCode: 504,
              message: 'Gateway timeout (504)',
            );
          }
          return StreamManifest([
            AudioOnlyStreamInfo.fromJson({
              'videoId': {'value': 'dQw4w9WgXcQ'},
              'tag': 251,
              'url':
                  'https://rr9.googlevideo.com/videoplayback?itag=251&fb=ok',
              'container': {'name': 'webm'},
              'size': {'totalBytes': 65536},
              'bitrate': {'bitsPerSecond': 160000},
              'audioCodec': 'opus',
              'qualityLabel': 'medium',
              'fragments': const <dynamic>[],
              'codec': 'audio/webm; codecs="opus"',
              'audioTrack': null,
            }),
          ]);
        },
      );
      addTearDown(svcCascade.dispose);

      final recovered = await svcCascade.resolveAudioStream('cascade_5xx_vid');
      expect(recovered.url, contains('fb=ok'));
      expect(clientsHit.where((c) => c == 'VISIONOS').length, 3); // 1 + 2 retries
      expect(clientsHit.where((c) => c == 'IOS_PRODUCER').length, 3);
      expect(fallbackIdx, 5);

      // Subcase B: 500 on VISIONOS -> 504 on IOS_PRODUCER -> all fallback clients time out -> timeout error
      final svcTimeout = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final clientName = body['context']['client']['clientName'] as String;
          return http.Response(
            'upstream error',
            clientName == 'VISIONOS' ? 500 : 504,
          );
        }),
        delayFn: (_) async {},
        fallbackClientTimeout: const Duration(milliseconds: 20),
        fallbackManifestFetcher: (videoId, clients) async {
          await Completer<void>().future;
          throw UnimplementedError();
        },
      );
      addTearDown(svcTimeout.dispose);

      await expectLater(
        svcTimeout.resolveAudioStream('cascade_timeout_vid'),
        throwsA(
          isA<YouTubeStreamException>().having(
            (e) => e.type,
            'type',
            YouTubePlayabilityError.timeout,
          ),
        ),
      );
    });

    test('B9: YouTubeInnerTubeService._post & _postPublic retry HTTP 429/5xx cleanly, and _resolveViaIosProducer decodes UTF-8 non-ASCII bytes', () async {
      // 1) _post retries HTTP 429 (with Retry-After) and HTTP 500, recovering on 3rd attempt
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=fake_sapisid_retry; SID=fake_sid_retry',
      );
      final postDelays = <Duration>[];
      var postCalls = 0;
      final innerTubeAuth = YouTubeInnerTubeService(
        client: MockClient((req) async {
          postCalls++;
          if (postCalls == 1) {
            return http.Response(
              'rate limited',
              429,
              headers: const {'retry-after': '2'},
            );
          }
          if (postCalls == 2) {
            return http.Response('internal error', 500);
          }
          return http.Response(
            jsonEncode(_accountMenuJson('Retry Recovered')),
            200,
          );
        }),
        delayFn: (d) async => postDelays.add(d),
        jitterFn: () => 0.0,
      );
      addTearDown(innerTubeAuth.close);

      final profile = await innerTubeAuth.getAccountInfo(session);
      expect(profile?.name, 'Retry Recovered');
      expect(postCalls, 3);
      expect(postDelays, [
        const Duration(seconds: 2),
        const Duration(seconds: 2),
      ]);
      expect(innerTubeAuth.consecutive403CountForTest, 0);

      // 2) _postPublic retries HTTP 429 (with Retry-After) and HTTP 503, recovering on 3rd attempt
      final pubDelays = <Duration>[];
      var pubCalls = 0;
      final innerTubePublic = YouTubeInnerTubeService(
        client: MockClient((req) async {
          pubCalls++;
          if (pubCalls == 1) {
            return http.Response(
              'rate limited',
              429,
              headers: const {'retry-after': '1'},
            );
          }
          if (pubCalls == 2) {
            return http.Response('unavailable', 503);
          }
          return http.Response(jsonEncode({'contents': {}}), 200);
        }),
        delayFn: (d) async => pubDelays.add(d),
        jitterFn: () => 0.0,
      );
      addTearDown(innerTubePublic.close);

      final publicSongs = await innerTubePublic.searchPublicSongs(
        'lofi',
        allowBroadFallback: false,
      );
      expect(publicSongs, isEmpty);
      expect(pubCalls, 3);
      expect(pubDelays, [
        const Duration(seconds: 1),
        const Duration(seconds: 2),
      ]);

      // 3) _resolveViaIosProducer decodes UTF-8 non-ASCII bytes without charset header
      final svcUtf8 = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final clientName = body['context']['client']['clientName'];
          if (clientName == 'VISIONOS') {
            return http.Response(
              jsonEncode({
                'playabilityStatus': {
                  'status': 'UNPLAYABLE',
                  'reason': 'Made for kids',
                },
              }),
              200,
            );
          }
          if (clientName == 'IOS_PRODUCER') {
            final payload = utf8.encode(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'videoDetails': {
                  'title': 'Bài Hát Tiếng Việt — 日本語テスト',
                  'thumbnail': {
                    'thumbnails': [
                      {
                        'url': 'https://lh3.googleusercontent.com/nhạc_việt_1200',
                        'width': 1200,
                        'height': 1200,
                      },
                    ],
                  },
                },
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 140,
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '98765',
                      'url':
                          'https://rr1.googlevideo.com/videoplayback?itag=140&ios=ok',
                    },
                  ],
                },
              }),
            );
            // Omit charset=utf-8 intentionally to prove bodyBytes UTF-8 decode works
            return http.Response.bytes(
              payload,
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(svcUtf8.dispose);

      final resolvedUtf8 = await svcUtf8.resolveAudioStream('utf8_kids_vid');
      expect(resolvedUtf8.url, contains('ios=ok'));
      expect(resolvedUtf8.artworkUrl, contains('nhạc_việt_1200'));
    });
  });

  // ===========================================================================
  // §4 Streaming Proxy Reliability, Lifecycle & Recovery (B2, B6a-d)
  // ===========================================================================
  group('§4 Streaming Proxy Reliability, Refresh Safety & Lifecycle', () {
    test('B2: _resolveTotalLength rejects HTTP 403/404/410/500 error bodies, triggering onRefreshStream instead of truncating', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final audioPayload = List<int>.generate(4096, (i) => (i * 5) % 251);
        final errorBody = List<int>.filled(512, 0x45); // 512-byte error page
        var errorStatus = HttpStatus.forbidden;

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          if (req.uri.path == '/broken') {
            req.response.statusCode = errorStatus;
            req.response.headers
                .set(HttpHeaders.contentLengthHeader, '${errorBody.length}');
            req.response.add(errorBody);
            await req.response.close();
            return;
          }
          final range = req.headers.value(HttpHeaders.rangeHeader)!;
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]).clamp(0, audioPayload.length - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${audioPayload.length}',
          );
          req.response.headers
              .set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.add(audioPayload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          chunkSizeBytes: 2048,
          firstChunkSizeBytes: 2048,
          retryBaseDelay: const Duration(milliseconds: 5),
        );
        final client = HttpClient();
        try {
          for (final status in [403, 404, 410, 500]) {
            errorStatus = status;
            var refreshCalls = 0;
            final uri = await proxy.registerStream(
              key: 'probe_err_$status',
              stream: ResolvedAudioStream(
                url: 'http://127.0.0.1:${upstream.port}/broken',
                format: 'WEBM',
                bitrateKbps: 160,
                contentLength: 0, // forces _resolveTotalLength probe
              ),
              onRefreshStream: (_) async {
                refreshCalls++;
                return ResolvedAudioStream(
                  url: 'http://127.0.0.1:${upstream.port}/good',
                  format: 'WEBM',
                  bitrateKbps: 160,
                  contentLength: 0,
                );
              },
            );

            final req = await client.getUrl(uri);
            final res = await req.close();
            expect(res.statusCode, HttpStatus.ok);
            final bytes = await res.expand((c) => c).toList();
            expect(bytes, audioPayload, reason: 'Failed for probe status $status');
            expect(refreshCalls, 1);
          }

          // Without onRefreshStream, HTTP 403 probe with body returns 502 (never 200 with error-body length)
          errorStatus = 403;
          final noRefreshUri = await proxy.registerStream(
            key: 'probe_no_refresh',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/broken',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: 0,
            ),
          );
          final failReq = await client.getUrl(noRefreshUri);
          final failRes = await failReq.close();
          expect(failRes.statusCode, HttpStatus.badGateway);
          await failRes.drain<void>();
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('B6a/B6b/B6c: _tryRefreshStream never resurrects cleared keys, coalesces concurrent refreshes, and aborts on mid-response framing mismatch', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(8192, (i) => (i * 3) % 251);
        var mismatchUrlHits = 0;

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final range = req.headers.value(HttpHeaders.rangeHeader) ?? 'bytes=0-4095';
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]).clamp(0, payload.length - 1);

          if (req.uri.path == '/always403') {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }
          if (req.uri.path == '/expire_chunk2') {
            if (start >= 4096) {
              req.response.statusCode = HttpStatus.forbidden;
              await req.response.close();
              return;
            }
          }
          if (req.uri.path == '/mismatched_target') {
            mismatchUrlHits++;
          }

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          req.response.headers
              .set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          chunkSizeBytes: 4096,
          firstChunkSizeBytes: 4096,
          retryBaseDelay: const Duration(milliseconds: 5),
        );
        final client = HttpClient();
        try {
          // 1) B6a: clearAllStreams() during inflight refresh prevents resurrecting key
          final refreshStarted = Completer<void>();
          final refreshGate = Completer<ResolvedAudioStream?>();
          final uriA = await proxy.registerStream(
            key: 'no_resurrect_key',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/always403',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
            ),
            onRefreshStream: (_) {
              if (!refreshStarted.isCompleted) refreshStarted.complete();
              return refreshGate.future;
            },
          );

          final reqFutureA = client.getUrl(uriA).then((r) => r.close());
          await refreshStarted.future;
          proxy.clearAllStreams();
          expect(proxy.registeredStreamCount, 0);

          refreshGate.complete(
            ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/fresh',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
            ),
          );
          try {
            final resA = await reqFutureA;
            await resA.drain<void>();
          } catch (_) {
            // Connection may be forcibly closed by clearAllStreams()
          }
          await Future<void>.delayed(const Duration(milliseconds: 20));
          expect(proxy.registeredStreamCount, 0);
          expect(proxy.hasRegisteredStreamForTest('no_resurrect_key'), isFalse);

          // 2) B6c: Coalesces concurrent _tryRefreshStream calls for the same key
          var coalescedRefreshCalls = 0;
          final coalesceGate = Completer<void>();
          final firstEntered = Completer<void>();
          final uriCoalesce = await proxy.registerStream(
            key: 'coalesce_refresh_key',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/always403',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
            ),
            onRefreshStream: (_) async {
              coalescedRefreshCalls++;
              if (!firstEntered.isCompleted) firstEntered.complete();
              await coalesceGate.future;
              return ResolvedAudioStream(
                url: 'http://127.0.0.1:${upstream.port}/fresh',
                format: 'WEBM',
                bitrateKbps: 160,
                contentLength: payload.length,
              );
            },
          );

          final f1 = client.getUrl(uriCoalesce).then((r) => r.close());
          final f2 = client.getUrl(uriCoalesce).then((r) => r.close());
          await firstEntered.future;
          // Give second concurrent request a brief moment to hit _tryRefreshStream
          await Future<void>.delayed(const Duration(milliseconds: 25));
          coalesceGate.complete();

          final responses = await Future.wait([f1, f2]);
          expect(coalescedRefreshCalls, 1);
          for (final res in responses) {
            expect(res.statusCode, HttpStatus.ok);
            expect(await res.expand((c) => c).toList(), payload);
          }

          // 3) B6b: Mid-response refresh changing mimeType OR contentLength aborts cleanly
          for (final mismatchCase in [
            (
              key: 'mismatch_mime',
              mime: 'audio/mp4',
              length: payload.length,
            ),
            (
              key: 'mismatch_len',
              mime: 'audio/webm',
              length: payload.length + 4096,
            ),
          ]) {
            mismatchUrlHits = 0;
            final uriM = await proxy.registerStream(
              key: mismatchCase.key,
              stream: ResolvedAudioStream(
                url: 'http://127.0.0.1:${upstream.port}/expire_chunk2',
                format: 'WEBM',
                bitrateKbps: 160,
                mimeType: 'audio/webm',
                contentLength: payload.length,
              ),
              onRefreshStream: (_) async => ResolvedAudioStream(
                url: 'http://127.0.0.1:${upstream.port}/mismatched_target',
                format: 'MP4',
                bitrateKbps: 160,
                mimeType: mismatchCase.mime,
                contentLength: mismatchCase.length,
              ),
            );

            final reqM = await client.getUrl(uriM);
            final resM = await reqM.close();
            expect(resM.statusCode, HttpStatus.ok);
            final received = <int>[];
            try {
              await for (final chunk in resM) {
                received.addAll(chunk);
              }
            } on HttpException {
              // Expected: proxy aborted response mid-stream instead of splicing mismatched bytes
            } on SocketException {
              // Expected on forced socket teardown
            }
            expect(received.length, lessThan(payload.length));
            expect(mismatchUrlHits, 0);
          }
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('B6c: mid-stream socket RST, upstream read stall, slow-consumer write stall timeout, and active request abort on unregisterStream/clearAllStreams', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(8192, (i) => (i * 11) % 251);
        final reusable64K = Uint8List.fromList(
          List<int>.generate(64 * 1024, (i) => i % 251),
        );
        const hugeVirtualLen = 32 * 1024 * 1024; // 32 MB virtual stream

        var rstTriggered = false;
        var readStallTriggered = false;
        Completer<void>? hangUpstreamEntered;
        final openHungResponses = <HttpResponse>[];

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final range = req.headers.value(HttpHeaders.rangeHeader) ?? 'bytes=0-4095';
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final rawEnd = int.parse(parts[1]);

          if (req.uri.path == '/rst_once' && !rstTriggered) {
            rstTriggered = true;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$rawEnd/${payload.length}',
            );
            req.response.headers.set(
              HttpHeaders.contentLengthHeader,
              '${rawEnd - start + 1}',
            );
            req.response.add(payload.sublist(start, start + 512));
            await req.response.flush();
            // Force abrupt mid-stream socket teardown after partial body
            req.response.addError(const SocketException('Simulated mid-stream RST'));
            try {
              await req.response.close();
            } catch (_) {}
            return;
          }

          if (req.uri.path == '/stall_read_once' && !readStallTriggered) {
            readStallTriggered = true;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$rawEnd/${payload.length}',
            );
            req.response.headers.set(
              HttpHeaders.contentLengthHeader,
              '${rawEnd - start + 1}',
            );
            req.response.add(payload.sublist(start, start + 256));
            await req.response.flush();
            // Stall without closing so chunkReadTimeout fires
            openHungResponses.add(req.response);
            return;
          }

          if (req.uri.path == '/hang_forever') {
            final hang = hangUpstreamEntered;
            if (hang != null && !hang.isCompleted) {
              hang.complete();
            }
            openHungResponses.add(req.response);
            return;
          }

          if (req.uri.path == '/huge_stream') {
            final end = rawEnd.clamp(0, hugeVirtualLen - 1);
            final len = end - start + 1;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/$hugeVirtualLen',
            );
            req.response.headers.set(HttpHeaders.contentLengthHeader, '$len');
            var remaining = len;
            while (remaining > 0) {
              final sliceLen =
                  remaining < reusable64K.length ? remaining : reusable64K.length;
              req.response.add(
                sliceLen == reusable64K.length
                    ? reusable64K
                    : Uint8List.sublistView(reusable64K, 0, sliceLen),
              );
              remaining -= sliceLen;
            }
            try {
              await req.response.close();
            } catch (_) {}
            return;
          }

          final end = rawEnd.clamp(0, payload.length - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          req.response.headers
              .set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          chunkSizeBytes: 256 * 1024,
          firstChunkSizeBytes: 4096,
          chunkReadTimeout: const Duration(milliseconds: 70),
          chunkWriteTimeout: const Duration(milliseconds: 100),
          upstreamRequestTimeout: const Duration(seconds: 5),
          retryBaseDelay: const Duration(milliseconds: 5),
          maxChunkRetries: 2,
        );
        final client = HttpClient();
        try {
          // 1) Mid-stream socket RST recovers seamlessly on retry
          final rstUri = await proxy.registerStream(
            key: 'rst_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/rst_once',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
            ),
          );
          final rstRes = await (await client.getUrl(rstUri)).close();
          expect(rstRes.statusCode, HttpStatus.ok);
          expect(await rstRes.expand((c) => c).toList(), payload);
          expect(rstTriggered, isTrue);

          // 2) Upstream read stall triggers chunkReadTimeout and recovers on retry
          final stallUri = await proxy.registerStream(
            key: 'stall_read_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/stall_read_once',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
            ),
          );
          final stallRes = await (await client.getUrl(stallUri)).close();
          expect(stallRes.statusCode, HttpStatus.ok);
          expect(await stallRes.expand((c) => c).toList(), payload);
          expect(readStallTriggered, isTrue);

          // 3) Slow/frozen consumer triggers chunkWriteTimeout and cleans up active request
          final hugeUri = await proxy.registerStream(
            key: 'slow_consumer_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/huge_stream',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: hugeVirtualLen,
            ),
          );
          final rawSocket = await Socket.connect(
            InternetAddress.loopbackIPv4,
            proxy.port!,
          );
          final firstChunkSeen = Completer<void>();
          late StreamSubscription<Uint8List> rawSub;
          rawSub = rawSocket.listen(
            (_) {
              if (!firstChunkSeen.isCompleted) {
                firstChunkSeen.complete();
                // Freeze consumer: never resume reading so kernel TCP send buffer fills
                rawSub.pause();
              }
            },
            onError: (_) {},
          );
          rawSocket.write(
            'GET ${hugeUri.path}?${hugeUri.query} HTTP/1.1\r\n'
            'Host: 127.0.0.1:${proxy.port}\r\n\r\n',
          );
          await rawSocket.flush();
          await firstChunkSeen.future;

          // Proxy must abort stalled consumer via chunkWriteTimeout well within 3s
          final deadline = DateTime.now().add(const Duration(seconds: 3));
          while (proxy.activeRequestCountForKeyForTest('slow_consumer_vid') > 0 &&
              DateTime.now().isBefore(deadline)) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          expect(
            proxy.activeRequestCountForKeyForTest('slow_consumer_vid'),
            0,
          );
          await rawSub.cancel();
          rawSocket.destroy();

          // 4) Active request abort on unregisterStream(key) & clearAllStreams()
          for (final useClearAll in [false, true]) {
            hangUpstreamEntered = Completer<void>();
            final key = useClearAll ? 'abort_clear_all' : 'abort_unregister';
            final hangUri = await proxy.registerStream(
              key: key,
              stream: ResolvedAudioStream(
                url: 'http://127.0.0.1:${upstream.port}/hang_forever',
                format: 'WEBM',
                bitrateKbps: 160,
                contentLength: payload.length,
              ),
            );

            final reqFuture = client.getUrl(hangUri).then((r) => r.close());
            await hangUpstreamEntered.future;
            expect(proxy.activeRequestCountForKeyForTest(key), 1);

            final sw = Stopwatch()..start();
            if (useClearAll) {
              proxy.clearAllStreams();
            } else {
              proxy.unregisterStream(key);
            }

            try {
              final res = await reqFuture;
              await res.drain<void>();
            } catch (_) {
              // Expected when proxy tears down aborted connection
            }
            sw.stop();
            // Must finish promptly (< 2s), NOT wait for 5s upstreamRequestTimeout
            expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
            expect(proxy.activeRequestCountForKeyForTest(key), 0);
          }
        } finally {
          for (final r in openHungResponses) {
            try {
              final sock = await r.detachSocket(writeHeaders: false);
              sock.destroy();
            } catch (_) {}
          }
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('concurrent range requests, HEAD, 416 Range Not Satisfiable, 405 Method Not Allowed, and malformed /stream/%ZZ path', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(2048, (i) => i % 251);
        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final range = req.headers.value(HttpHeaders.rangeHeader)!;
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]).clamp(0, payload.length - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          req.response.headers
              .set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(chunkSizeBytes: 512);
        final client = HttpClient();
        try {
          final uri = await proxy.registerStream(
            key: 'edge_http_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/audio',
              format: 'MP4',
              bitrateKbps: 128,
              mimeType: 'audio/mp4',
              contentLength: payload.length,
            ),
          );

          // 1) Duplicate concurrent range requests
          Future<({int status, String? contentRange, List<int> body})>
              fetchRange(String rangeVal) async {
            final req = await client.getUrl(uri);
            req.headers.set(HttpHeaders.rangeHeader, rangeVal);
            final res = await req.close();
            final bytes = await res.expand((c) => c).toList();
            return (
              status: res.statusCode,
              contentRange: res.headers.value(HttpHeaders.contentRangeHeader),
              body: bytes,
            );
          }

          final dupResults = await Future.wait([
            fetchRange('bytes=100-599'),
            fetchRange('bytes=100-599'),
          ]);
          for (final r in dupResults) {
            expect(r.status, HttpStatus.partialContent);
            expect(r.contentRange, 'bytes 100-599/${payload.length}');
            expect(r.body, payload.sublist(100, 600));
          }

          // 2) HEAD request returns headers with empty body
          final headReq = await client.headUrl(uri);
          final headRes = await headReq.close();
          expect(headRes.statusCode, HttpStatus.ok);
          expect(
            headRes.headers.value(HttpHeaders.contentLengthHeader),
            '${payload.length}',
          );
          expect(headRes.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
          expect(await headRes.expand((c) => c).toList(), isEmpty);

          // 3) Unsatisfiable Range -> 416 with bytes */<total>
          final badRangeReq = await client.getUrl(uri);
          badRangeReq.headers
              .set(HttpHeaders.rangeHeader, 'bytes=999999-1000000');
          final badRangeRes = await badRangeReq.close();
          expect(
            badRangeRes.statusCode,
            HttpStatus.requestedRangeNotSatisfiable,
          );
          expect(
            badRangeRes.headers.value(HttpHeaders.contentRangeHeader),
            'bytes */${payload.length}',
          );
          await badRangeRes.drain<void>();

          // 4) Non-GET/HEAD -> 405 Method Not Allowed
          final postReq = await client.postUrl(uri);
          final postRes = await postReq.close();
          expect(postRes.statusCode, HttpStatus.methodNotAllowed);
          await postRes.drain<void>();

          // 5) Malformed /stream/%ZZ (escaped to literal key -> 404) & /stream/%FF (invalid UTF-8 -> 400), zero crash
          for (final badCase in [
            (path: '/stream/%ZZ', expectedCode: '404'),
            (path: '/stream/%FF', expectedCode: '400'),
          ]) {
            final rawSock =
                await Socket.connect(InternetAddress.loopbackIPv4, proxy.port!);
            rawSock.write(
              'GET ${badCase.path}?token=${proxy.sessionTokenForTest} HTTP/1.1\r\n'
              'Host: 127.0.0.1:${proxy.port}\r\n'
              'Connection: close\r\n\r\n',
            );
            await rawSock.flush();
            final rawRespBytes = await rawSock.expand((c) => c).toList();
            final statusLine =
                utf8.decode(rawRespBytes, allowMalformed: true).split('\r\n').first;
            expect(
              statusLine,
              contains(badCase.expectedCode),
              reason: 'Unexpected status for ${badCase.path}: $statusLine',
            );
            rawSock.destroy();
          }
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('B6d: resetConnections() recreates upstream HttpClient and recovers cleanly across simulated network transition', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(4096, (i) => (i * 17) % 251);
        final remotePortsSeen = <int>[];

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final remotePort = req.connectionInfo?.remotePort;
          if (remotePort != null) remotePortsSeen.add(remotePort);

          final range = req.headers.value(HttpHeaders.rangeHeader)!;
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]).clamp(0, payload.length - 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          req.response.headers
              .set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(chunkSizeBytes: 4096);
        final client = HttpClient();
        try {
          final uri = await proxy.registerStream(
            key: 'net_switch_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/audio',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
            ),
          );

          // Request 1 before network switch
          final res1 = await (await client.getUrl(uri)).close();
          expect(res1.statusCode, HttpStatus.ok);
          expect(await res1.expand((c) => c).toList(), payload);
          final portsBeforeReset = Set<int>.from(remotePortsSeen);
          expect(portsBeforeReset, isNotEmpty);

          // Simulate Wi-Fi <-> cellular switch via resetConnections()
          proxy.resetConnections();
          expect(proxy.hasRegisteredStreamForTest('net_switch_vid'), isTrue);

          // Request 2 succeeds cleanly over a brand new upstream socket
          final res2 = await (await client.getUrl(uri)).close();
          expect(res2.statusCode, HttpStatus.ok);
          expect(await res2.expand((c) => c).toList(), payload);
          expect(remotePortsSeen.last, isNot(isIn(portsBeforeReset)));
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });

  // ===========================================================================
  // §5 Session Security & Zero-Secret Logging (B8)
  // ===========================================================================
  group('§5 Session Security Scrubbing & Zero-Secret Logging', () {
    test('B8: CrashReporter.scrubSensitiveData & AudioPlayerService._sanitizeError scrub expanded secret shapes & UI lastError', () async {
      const syntheticRaw = '''
Standalone hashes:
SAPISIDHASH 1700000000_fake_hash_zero
SAPISID1PHASH 1700000000_fake_hash_1p
SAPISID3PHASH 1700000000_fake_hash_3p
JSON payload: {"cookie":"SAPISID=fake_json_sapi; SID=fake_json_sid","authorization":"SAPISIDHASH 1700_fake_json_auth","ok":"keep_me"}
Single-quoted: {'cookie': 'SID=fake_sq_sid'}
Extra cookies: PAPISID=fake_papisid PSID=fake_psid OSID=fake_osid __Secure-OSID=fake_sec_osid SOCS=fake_socs NID=fake_nid AEC=fake_aec
Query params: https://rr1.googlevideo.com/videoplayback?itag=251&s=fake_cipher_s&pot=fake_pot_token&mime=audio/webm
Encoded query: https://proxy/x%3Fs%3Dfake_enc_s%26pot%3Dfake_enc_pot
Path params: https://rr1.googlevideo.com/videoplayback/sig/fake_path_sig/lsig/fake_path_lsig/ip/198.51.100.77/n/fake_path_n/itag/251
''';

      const secrets = [
        '1700000000_fake_hash_zero',
        '1700000000_fake_hash_1p',
        '1700000000_fake_hash_3p',
        'fake_json_sapi',
        'fake_json_sid',
        '1700_fake_json_auth',
        'fake_sq_sid',
        'fake_papisid',
        'fake_psid',
        'fake_osid',
        'fake_sec_osid',
        'fake_socs',
        'fake_nid',
        'fake_aec',
        'fake_cipher_s',
        'fake_pot_token',
        'fake_enc_s',
        'fake_enc_pot',
        'fake_path_sig',
        'fake_path_lsig',
        '198.51.100.77',
        'fake_path_n',
      ];

      final scrubbedCrash = CrashReporter.scrubSensitiveData(syntheticRaw);
      final scrubbedPlayer = AudioPlayerService.sanitizeErrorForTest(syntheticRaw);

      for (final secret in secrets) {
        expect(scrubbedCrash, isNot(contains(secret)), reason: 'CrashReporter leaked $secret');
        expect(scrubbedPlayer, isNot(contains(secret)), reason: 'AudioPlayerService leaked $secret');
      }
      expect(scrubbedCrash, contains('"ok":"keep_me"'));
      expect(scrubbedCrash, contains('itag=251'));
      expect(scrubbedCrash, contains('/itag/251'));

      // Verify UI lastError emitted by AudioPlayerService is scrubbed
      final player = AudioPlayerService.instance;
      await player.ensureInitialized();
      await player.setQueue([_localSong('loc_err_scrub')], startIndex: 0);
      player.simulatePlaybackStreamErrorForTest(
        'Failed with Cookie: SAPISID=fake_ui_sapi; SOCS=fake_ui_socs '
        'SAPISID3PHASH 1700_fake_ui_3phash '
        'https://rr1.googlevideo.com/videoplayback/sig/fake_ui_sig/ip/198.51.100.88?pot=fake_ui_pot',
      );
      final uiError = player.currentState.lastError ?? '';
      expect(uiError, isNotEmpty);
      for (final s in [
        'fake_ui_sapi',
        'fake_ui_socs',
        '1700_fake_ui_3phash',
        'fake_ui_sig',
        '198.51.100.88',
        'fake_ui_pot',
      ]) {
        expect(uiError, isNot(contains(s)));
      }
      expect(uiError, contains('[REDACTED]'));
    });

    test('zero-secret-logging assertion across auth + stream-resolve + proxy-error flow via AppLogger consoleSink & CrashReporter', () async {
      final tempDir = await Directory.systemTemp.createTemp('paws_zero_secret_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final capturedConsole = <String>[];
      final logger = AppLogger(
        storageDirectory: tempDir,
        consoleSink: capturedConsole.add,
      );
      final reporter = CrashReporter(storageDirProvider: () async => tempDir);

      const fakeSapisid = 'fake_sapisid_flow_secret_991';
      const fakeSid = 'fake_sid_flow_secret_992';
      const fakePot = 'fake_pot_flow_secret_993';
      const fakePathSig = 'fake_path_sig_secret_994';
      const fakeIp = '203.0.113.99';

      const session = YouTubeAccountSession(
        cookie: 'SAPISID=$fakeSapisid; SID=$fakeSid; __Secure-3PAPISID=$fakeSapisid',
        visitorData: 'fake_visitor_flow_995',
        pageId: 'fake_page_996',
      );
      final authHeaders = YouTubeAuthService.buildAuthHeaders(session);
      final authHeaderVal = authHeaders['Authorization']!;
      final rawUrl =
          'https://rr1.googlevideo.com/videoplayback/sig/$fakePathSig/ip/$fakeIp?pot=$fakePot&itag=251';

      // Log auth, stream-resolve, and proxy errors through AppLogger & CrashReporter
      await logger.warn(
        'Auth headers failed: Authorization: $authHeaderVal Cookie: ${session.cookie} X-Goog-Visitor-Id: ${session.visitorData} X-Goog-PageId: ${session.pageId}',
        tag: 'YTM-Auth',
      );
      await logger.error(
        'Proxy upstream error for $rawUrl',
        tag: 'YTM-Proxy',
        error: StateError('{"cookie":"${session.cookie}"} $authHeaderVal'),
      );
      await reporter.recordError(
        StateError('Stream error $rawUrl $authHeaderVal Cookie: ${session.cookie}'),
        StackTrace.current,
        context: 'YTM-Stream',
      );

      final combinedLogs = [
        ...capturedConsole,
        await logger.readLogs(),
        await reporter.readCrashLogs(),
      ].join('\n');

      expect(combinedLogs, isNotEmpty);
      expect(combinedLogs, contains('[REDACTED]'));
      for (final secret in [
        fakeSapisid,
        fakeSid,
        fakePot,
        fakePathSig,
        fakeIp,
        'fake_visitor_flow_995',
        'fake_page_996',
        // Extract the computed sha1 digest portion of SAPISIDHASH too
        authHeaderVal.split(' ')[1],
      ]) {
        expect(combinedLogs, isNot(contains(secret)));
      }
    });
  });

  // ===========================================================================
  // §6 Cache, Cancellation, Recovery & Playback State Sync (B3, B6c, B7, B9)
  // ===========================================================================
  group('§6 Recovery Race Protection, Cancellation, Coalescing & Deterministic Clocks', () {
    test('B3: skipping via next() or playIndex() while _recoverExpiredYtmStream is in flight cancels recovery and NEVER hijacks playback', () async {
      SharedPreferences.setMockInitialValues({});
      final player = AudioPlayerService.instance;
      await player.ensureInitialized();

      // Test both next() and playIndex()
      for (final usePlayIndex in [false, true]) {
        player.resetYtmRecoveryStateForTest();
        YouTubeBackend.instance.invalidateStreamCache();
        Completer<ResolvedAudioStream>? recoveryGate;
        var gateRecovery = false;

        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {quality = StreamQuality.high}) async {
          if (videoId == 'fail_vid_0' && gateRecovery) {
            recoveryGate = Completer<ResolvedAudioStream>();
            return recoveryGate!.future;
          }
          return ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?v=$videoId',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 1000,
          );
        };

        final track0 = _ytmSong('fail_vid_0');
        final track1 = _localSong('valid_local_1');
        await player.setQueue([track0, track1], startIndex: 0);
        await player.play();
        expect(player.currentState.currentIndex, 0);
        expect(player.currentState.currentSong?.id, track0.id);

        // Trigger stream error -> enters _recoverExpiredYtmStream
        gateRecovery = true;
        player.simulatePlaybackStreamErrorForTest('HTTP 403 expired stream');
        // Wait for recovery resolve to enter recoveryGate
        await waitUntil(
          () => recoveryGate != null,
          reason: 'Expected expired stream recovery to reach gate',
        );
        expect(recoveryGate, isNotNull);
        final recoveryToken = player.activeYtmResolveTokenForTest;
        expect(recoveryToken, isNotNull);
        expect(recoveryToken!.isCancelled, isFalse);

        // User skips away while recovery is in flight
        if (usePlayIndex) {
          await player.playIndex(1);
        } else {
          await player.next();
        }

        // Recovery token MUST have been cancelled immediately
        expect(recoveryToken.isCancelled, isTrue);
        expect(player.currentState.currentIndex, 1);
        expect(player.currentState.currentSong?.id, track1.id);

        // Complete the stale recovery future -> MUST NOT hijack playback back to track 0
        recoveryGate!.complete(
          const ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?v=stale_recovered',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 1000,
          ),
        );
        await pumpEventQueue(times: 20);

        expect(player.currentState.currentIndex, 1);
        expect(player.currentState.currentSong?.id, track1.id);
        expect(player.currentState.lastError, isNull);
        await player.clearQueue();
      }
    });

    test('B7: clearQueue() cancels & clears _activeYtmResolveToken; YouTubeBackend.resolveStream coalesces cancellable/non-cancellable callers safely', () async {
      // Part A: clearQueue() cancels & clears _activeYtmResolveToken
      SharedPreferences.setMockInitialValues({});
      final player = AudioPlayerService.instance;
      await player.ensureInitialized();

      final slowLoadGate = Completer<ResolvedAudioStream>();
      YouTubeBackend.instance.streamResolverOverride =
          (videoId, {quality = StreamQuality.high}) => slowLoadGate.future;

      final loadFuture = player.setQueue([_ytmSong('slow_clear_vid')]);
      // Wait deterministically for _loadIndex to attach _activeYtmResolveToken
      await waitUntil(
        () => player.activeYtmResolveTokenForTest != null,
        reason: 'Expected active YTM resolve token to be attached',
      );
      final activeToken = player.activeYtmResolveTokenForTest;
      expect(activeToken, isNotNull);
      expect(activeToken!.isCancelled, isFalse);

      await player.clearQueue();
      expect(activeToken.isCancelled, isTrue);
      expect(player.activeYtmResolveTokenForTest, isNull);

      slowLoadGate.complete(
        const ResolvedAudioStream(
          url: 'https://rr1.googlevideo.com/videoplayback?v=late',
          format: 'WEBM',
          bitrateKbps: 160,
        ),
      );
      await loadFuture;
      expect(player.currentState.queue, isEmpty);

      // Part B: YouTubeBackend.resolveStream coalescing & isolated cancellation
      var upstreamCalls = 0;
      var gate = Completer<http.Response>();
      final musicSvc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          upstreamCalls++;
          return gate.future;
        }),
      );
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _RecordingAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      // Case 1: Caller A (cancellable) starts, Caller B (non-cancellable prefetch) joins -> cancelling A rejects ONLY A
      final tokenA = YouTubeCancelToken();
      final futureA = backend.resolveStream('coalesce_iso_1', cancelToken: tokenA);
      final futureB = backend.resolveStream('coalesce_iso_1'); // prefetch
      await waitUntil(() => upstreamCalls == 1);
      expect(upstreamCalls, 1);

      tokenA.cancel();
      await expectLater(futureA, throwsA(isA<YouTubeCancelledException>()));

      gate.complete(
        http.Response(
          jsonEncode(_validPlayerJson(
            url: 'https://rr1.googlevideo.com/videoplayback?v=iso1',
          )),
          200,
        ),
      );
      final resolvedB = await futureB;
      expect(resolvedB.url, contains('v=iso1'));
      expect(upstreamCalls, 1);

      // Case 2: Non-cancellable prefetch starts first, cancellable caller joins -> 0 duplicate calls
      gate = Completer<http.Response>();
      final prefetchFirst = backend.resolveStream('coalesce_iso_2');
      await waitUntil(() => upstreamCalls == 2);
      final tokenC = YouTubeCancelToken();
      final cancellableSecond = backend.resolveStream(
        'coalesce_iso_2',
        cancelToken: tokenC,
      );
      expect(upstreamCalls, 2); // only 1 new call for coalesce_iso_2

      gate.complete(
        http.Response(
          jsonEncode(_validPlayerJson(
            url: 'https://rr1.googlevideo.com/videoplayback?v=iso2',
          )),
          200,
        ),
      );
      final both = await Future.wait([prefetchFirst, cancellableSecond]);
      expect(both[0].url, contains('v=iso2'));
      expect(both[1].url, contains('v=iso2'));
      expect(upstreamCalls, 2);
    });

    test('UI & PawsAudioHandler playback state sync: stream failure -> error state -> skip to valid track -> lastError cleared & playing synced', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('paws_handler_sync_');
      final player = AudioPlayerService.instance;
      await player.ensureInitialized();

      final handler = PawsAudioHandler(
        playerService: player,
        artworkResolver: NotificationArtworkResolver(
          fallbackFileProvider: () async =>
              File(p.join(tempDir.path, 'fallback.png')),
          assetBytesLoader: () async => _fakePngWithDimensions(64, 64),
        ),
      );
      addTearDown(() async {
        await handler.dispose();
        await player.clearQueue();
        await deleteTempDirSafely(tempDir);
      });

      YouTubeBackend.instance.streamResolverOverride =
          (videoId, {quality = StreamQuality.high}) async {
        throw const YouTubeStreamException(
          type: YouTubePlayabilityError.unplayable,
          message: 'Track unavailable in region',
        );
      };

      final failingYtm = _ytmSong('broken_sync_vid');
      final validLocal = _localSong('valid_sync_local');

      await player.playQueue([failingYtm, validLocal], startIndex: 0);
      await waitUntil(
        () =>
            player.currentState.lastError != null &&
            !player.currentState.isPlaying &&
            !handler.playbackState.value.playing,
      );

      expect(player.currentState.lastError, contains('Track unavailable'));
      expect(player.currentState.isPlaying, isFalse);
      expect(handler.playbackState.value.playing, isFalse);
      expect(
        handler.playbackState.value.processingState,
        AudioProcessingState.idle,
      );

      // Skip to next valid track via MediaSession handler
      await handler.skipToNext();
      await player.play();
      await waitUntil(
        () =>
            player.currentState.currentIndex == 1 &&
            player.currentState.isPlaying &&
            handler.playbackState.value.playing &&
            handler.playbackState.value.queueIndex == 1,
      );

      expect(player.currentState.currentIndex, 1);
      expect(player.currentState.currentSong?.id, validLocal.id);
      expect(player.currentState.lastError, isNull);
      expect(player.currentState.isPlaying, isTrue);
      expect(handler.playbackState.value.playing, isTrue);
      expect(handler.playbackState.value.queueIndex, 1);
    });

    test('B9: deterministic clock (_nowFn) expires YouTubeMusicService & YouTubeBackend caches cleanly, and upgradeExistingOfflineArtwork hits ${'videoId_'} cache key', () async {
      // Part A: Deterministic clock TTL expiration on both services
      var clock = DateTime.utc(2026, 12, 30, 10, 0, 0);
      var playerFetches = 0;

      final musicSvc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          playerFetches++;
          final expireEpoch =
              (clock.millisecondsSinceEpoch ~/ 1000) + 300; // +5m -> -120s margin = 3m TTL
          return http.Response(
            jsonEncode(_validPlayerJson(
              url:
                  'https://rr1.googlevideo.com/videoplayback?itag=251&fetch=$playerFetches&expire=$expireEpoch',
            )),
            200,
          );
        }),
        nowFn: () => clock,
        localeNameProvider: () => 'en_US',
      );
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _RecordingAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        musicService: musicSvc,
        nowFn: () => clock,
        connectivityChecker: () async => true,
      );

      final first = await backend.resolveStream('clock_vid_1');
      expect(first.url, contains('fetch=1'));
      expect(playerFetches, 1);
      expect(backend.streamCacheLengthForTest, 1);
      expect(musicSvc.streamCacheLengthForTest, 1);

      // At +2m59s (before 3m effective expiry), both caches hit (0 extra HTTP calls)
      clock = clock.add(const Duration(minutes: 2, seconds: 59));
      final cached = await backend.resolveStream('clock_vid_1');
      expect(cached.url, contains('fetch=1'));
      expect(playerFetches, 1);

      // Advance 2s past 3m effective expiry -> sweep purges both caches & next call re-fetches
      clock = clock.add(const Duration(seconds: 2));
      backend.sweepExpiredCaches();
      expect(backend.streamCacheLengthForTest, 0);
      expect(musicSvc.streamCacheLengthForTest, 0);

      final refreshed = await backend.resolveStream('clock_vid_1');
      expect(refreshed.url, contains('fetch=2'));
      expect(playerFetches, 2);

      // Part B: upgradeExistingOfflineArtwork finds cached stream under '${videoId}_' key
      final tempDir = await Directory.systemTemp.createTemp('paws_art_upgrade_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final localArtFile = File(p.join(tempDir.path, 'art_vid_1.jpg'));
      await localArtFile.writeAsBytes(_fakePngWithDimensions(160, 90), flush: true);

      const cachedThumbUrl =
          'https://lh3.googleusercontent.com/synthetic_cached_art_1200=w1200-h1200-l90-rj';
      final highResPng = _fakePngWithDimensions(1000, 1000);
      var fetchedCachedThumbUrl = false;

      final artSvc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'FAKE_VD'}}),
              200,
            );
          }
          if (req.url.host == 'music.youtube.com') {
            // Force fetchWebRemixArtworkUrl to return null so _streamCache fallback is used
            return http.Response('not found', 404);
          }
          if (req.url.host == 'www.youtube.com' &&
              req.url.path.contains('/player')) {
            return http.Response(
              jsonEncode(_validPlayerJson(
                url: 'https://rr1.googlevideo.com/videoplayback?itag=251',
                thumbnailUrl: cachedThumbUrl,
              )),
              200,
            );
          }
          if (req.url.host == 'lh3.googleusercontent.com') {
            fetchedCachedThumbUrl = true;
            return http.Response.bytes(highResPng, 200);
          }
          return http.Response('not found', 404);
        }),
        nowFn: () => clock,
      );
      addTearDown(artSvc.dispose);

      // Populate _streamCache under 'art_vid_1_high_anon_...'
      final resolvedWithArt = await artSvc.resolveAudioStream('art_vid_1');
      expect(resolvedWithArt.artworkUrl, cachedThumbUrl);

      final offlineSong = Song(
        id: 'local_ytm_art_vid_1',
        title: 'Offline Track',
        artist: 'Artist',
        album: 'YouTube Music',
        albumArtist: 'Artist',
        genre: 'YouTube Music',
        year: 2026,
        trackNumber: 0,
        discNumber: 0,
        duration: 200000,
        filePath: p.join(tempDir.path, 'art_vid_1.webm'),
        fileName: 'art_vid_1.webm',
        format: 'WEBM',
        bitrate: 160,
        sampleRate: 48000,
        fileSize: 1000,
        artworkPath: localArtFile.path,
        dateAdded: clock,
        playCount: 0,
        isFavorite: false,
      );

      final upgraded = await artSvc.upgradeExistingOfflineArtwork(offlineSong);
      expect(upgraded, isTrue);
      expect(fetchedCachedThumbUrl, isTrue);
      final upgradedDims =
          YouTubeMusicService.readImageDimensions(await localArtFile.readAsBytes());
      expect(upgradedDims, (width: 1000, height: 1000));
    });

    test('B6c: AudioPlayerService unregisters previous proxy key on track switch and guards onRefreshStream with load generation', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        SharedPreferences.setMockInitialValues({});
        final player = AudioPlayerService.instance;
        await player.ensureInitialized();
        player.allowProxyInTest = true;

        var resolveCallsForTrack0 = 0;
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {quality = StreamQuality.high}) async {
          if (videoId == 'proxy_gen_vid_0') {
            resolveCallsForTrack0++;
          }
          return ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?id=$videoId',
            format: 'WEBM',
            bitrateKbps: 160,
            contentLength: 4096,
            requiresProxy: true,
          );
        };

        await player.setQueue(
          [_ytmSong('proxy_gen_vid_0'), _localSong('proxy_gen_local_1')],
          startIndex: 0,
        );
        expect(resolveCallsForTrack0, 1);
        expect(
          YouTubeStreamProxy.instance
              .hasRegisteredStreamForTest('proxy_gen_vid_0'),
          isTrue,
        );

        // Skipping to local track unregisters previous YTM proxy key cleanly
        await player.next();
        expect(
          YouTubeStreamProxy.instance
              .hasRegisteredStreamForTest('proxy_gen_vid_0'),
          isFalse,
        );
        expect(player.currentState.currentIndex, 1);
        expect(resolveCallsForTrack0, 1);
      }, _RealHttpOverrides());
    });
  });
}
