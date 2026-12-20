import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_challenge_solver.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_watchtime_reporter.dart';
import 'package:paws_music/models/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => null;
}

class _FakeChallengeSolver implements YouTubeChallengeSolver {
  _FakeChallengeSolver({
    this.supported = true,
    this.signatureTimestamp = 20543,
    this.throwOnPrepare,
    this.throwOnSolve,
  });

  bool supported;
  int signatureTimestamp;
  Object? throwOnPrepare;
  Object? throwOnSolve;

  int isSupportedCalls = 0;
  int preparePlayerCalls = 0;
  int solveCalls = 0;
  int resetCalls = 0;
  final List<({List<String> n, List<String> sig})> solveRequests = [];

  @override
  Future<bool> isSupported() async {
    isSupportedCalls++;
    return supported;
  }

  @override
  Future<YouTubePreparedPlayer?> preparePlayer() async {
    preparePlayerCalls++;
    if (throwOnPrepare != null) {
      throw throwOnPrepare!;
    }
    return YouTubePreparedPlayer(
      playerId: 'abc12345',
      signatureTimestamp: signatureTimestamp,
    );
  }

  @override
  Future<YouTubeChallengeSolution?> solve({
    List<String> n = const [],
    List<String> sig = const [],
  }) async {
    solveCalls++;
    solveRequests.add((n: List<String>.from(n), sig: List<String>.from(sig)));
    if (throwOnSolve != null) {
      throw throwOnSolve!;
    }
    final solvedN = <String, String>{
      for (final item in n) item: 'solved_n_$item',
    };
    final solvedSig = <String, String>{
      for (final item in sig) item: 'solved_sig_$item',
    };
    return YouTubeChallengeSolution(
      n: solvedN,
      sig: solvedSig,
      signatureTimestamp: signatureTimestamp,
    );
  }

  @override
  Future<void> reset() async {
    resetCalls++;
  }
}

http.Response _utf8JsonResponse(Object body, [int statusCode = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    statusCode,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

String _encodeProtobufAcontXtags(String acontValue) {
  final keyBytes = utf8.encode('acont');
  final valBytes = utf8.encode(acontValue);
  final entryBytes = <int>[
    0x0a,
    keyBytes.length,
    ...keyBytes,
    0x12,
    valBytes.length,
    ...valBytes,
  ];
  final payload = <int>[
    0x0a,
    entryBytes.length,
    ...entryBytes,
  ];
  return base64Url.encode(payload).replaceAll('=', '');
}

String _expectedOriginSapisidDigest(int ts, String sapisid, String origin) {
  return sha1.convert(utf8.encode('$ts $sapisid $origin')).toString();
}

Song _ytmSong(String videoId) => Song(
      id: 'ytm_$videoId',
      title: 'Track $videoId',
      artist: 'Artist',
      album: 'YouTube Music',
      albumArtist: 'Artist',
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
      artworkPath: null,
      dateAdded: DateTime(2026, 12, 1),
      playCount: 0,
      isFavorite: false,
    );

Map<String, dynamic> _browseTopbarJson({
  String? iconType,
  Map<String, dynamic>? tooltipText,
}) {
  return {
    'topbar': {
      'desktopTopbarRenderer': {
        'logo': {
          'topbarLogoRenderer': {
            if (iconType != null) 'iconImage': {'iconType': iconType},
            'tooltipText': ?tooltipText,
          },
        },
      },
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Batch 3 P2 — MethodChannel Solver & Cipher Helpers', () {
    test('parseSignatureCipher & applySolvedUrlParams decode s/sp, replace n, encode cleanly, and preserve other query params', () {
      final rawUrl =
          'https://rr2---sn-abc.googlevideo.com/videoplayback?expire=1799999999&sparams=expire%2Cei%2Cip%2Clmt&lmt=12345&n=rawN_123&mime=audio%2Fwebm';
      final cipher =
          's=${Uri.encodeQueryComponent('enc+sig/val=1')}&sp=sig&url=${Uri.encodeQueryComponent(rawUrl)}';

      final parsed = parseSignatureCipher(cipher);
      expect(parsed, isNotNull);
      expect(parsed!.url, rawUrl);
      expect(parsed.signature, 'enc+sig/val=1');
      expect(parsed.signatureParam, 'sig');
      expect(extractNParam(parsed.url), 'rawN_123');

      final applied = applySolvedUrlParams(
        parsed.url,
        solvedSig: 'dec+sig/val=9&x',
        sigParam: parsed.signatureParam,
        solvedN: 'new_n+val/2',
      );
      expect(applied, contains('sparams=expire%2Cei%2Cip%2Clmt'));
      expect(applied, contains('mime=audio%2Fwebm'));
      expect(applied, contains('lmt=12345'));
      expect(applied, contains('n=new_n%2Bval%2F2'));
      expect(applied, contains('sig=dec%2Bsig%2Fval%3D9%26x'));
      expect(applied, isNot(contains('n=rawN_123')));

      // Default sp falls back to 'signature' when omitted
      final defaultSpCipher =
          's=rawSigOnly&url=${Uri.encodeQueryComponent('https://rr1.googlevideo.com/videoplayback?itag=251&n=n0#frag')}';
      final parsedDefault = ParsedSignatureCipher.parse(defaultSpCipher);
      expect(parsedDefault, isNotNull);
      expect(parsedDefault!.signatureParam, 'signature');

      final appliedDefault = applySolvedUrlParams(
        parsedDefault.url,
        solvedSig: 'SIG_OK',
        sigParam: parsedDefault.signatureParam,
        solvedN: 'N_OK',
      );
      expect(
        appliedDefault,
        'https://rr1.googlevideo.com/videoplayback?itag=251&n=N_OK&signature=SIG_OK#frag',
      );

      // Replaces existing sig param in-place instead of duplicating it
      final replacedExisting = applySolvedUrlParams(
        'https://rr1.googlevideo.com/videoplayback?itag=774&sig=OLD&n=OLD_N',
        solvedSig: 'NEW_SIG',
        sigParam: 'sig',
        solvedN: 'NEW_N',
      );
      expect(
        replacedExisting,
        'https://rr1.googlevideo.com/videoplayback?itag=774&sig=NEW_SIG&n=NEW_N',
      );

      // Invalid/incomplete cipher returns null
      expect(parseSignatureCipher('url=https://example.com'), isNull);
      expect(parseSignatureCipher('s=only_sig'), isNull);
      expect(parseSignatureCipher(''), isNull);
    });

    test('MethodChannelYouTubeChallengeSolver honors contract, skips default in FLUTTER_TEST, and handles SOLVER_UNSUPPORTED / MissingPluginException', () async {
      // Default instance in FLUTTER_TEST skips platform channel cleanly
      final defaultSolver = MethodChannelYouTubeChallengeSolver();
      expect(await defaultSolver.isSupported(), isFalse);
      expect(await defaultSolver.preparePlayer(), isNull);
      expect(await defaultSolver.solve(n: ['a'], sig: ['b']), isNull);
      await defaultSolver.reset();

      // Custom test channel exercising exact method/argument/result contract
      const testChannel = MethodChannel('com.example.paws_music/ytm_solver_test');
      final recordedCalls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'isSupported':
            return true;
          case 'preparePlayer':
            return {'playerId': 'abcd1234', 'signatureTimestamp': 20488};
          case 'solve':
            return {
              'n': {'n1': 'solved_n1'},
              'sig': {'s1': 'solved_s1'},
              'signatureTimestamp': 20488,
            };
          case 'reset':
            return true;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(testChannel, null);
      });

      final solver = MethodChannelYouTubeChallengeSolver(channel: testChannel);
      expect(await solver.isSupported(), isTrue);
      final prepared = await solver.preparePlayer();
      expect(prepared?.playerId, 'abcd1234');
      expect(prepared?.signatureTimestamp, 20488);

      final solution = await solver.solve(n: ['n1'], sig: ['s1']);
      expect(solution?.n, {'n1': 'solved_n1'});
      expect(solution?.sig, {'s1': 'solved_s1'});
      expect(solution?.signatureTimestamp, 20488);
      await solver.reset();

      expect(recordedCalls.map((c) => c.method).toList(), [
        'isSupported',
        'preparePlayer',
        'solve',
        'reset',
      ]);
      expect(recordedCalls[2].arguments, {'n': ['n1'], 'sig': ['s1']});

      // SOLVER_UNSUPPORTED PlatformException maps cleanly to unsupported
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
        throw PlatformException(code: 'SOLVER_UNSUPPORTED', message: 'no engine');
      });
      expect(await solver.isSupported(), isFalse);
      expect(await solver.preparePlayer(), isNull);
      expect(await solver.solve(n: ['n1']), isNull);
      await solver.reset();

      // MissingPluginException maps cleanly to unsupported
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, null);
      expect(await solver.isSupported(), isFalse);
      expect(await solver.preparePlayer(), isNull);
      expect(await solver.solve(n: ['n1']), isNull);
      await solver.reset();
    });
  });

  group('Batch 3 P2 — Premium 256kbps (WEB_REMIX) & Fallback', () {
    const premiumSession = YouTubeAccountSession(
      cookie: 'SAPISID=prem_sapi; __Secure-1PAPISID=prem_1p; __Secure-3PAPISID=prem_3p',
      visitorData: 'VD_PREM',
      dataSyncId: '998877||',
    );

    test('resolves 256kbps via WEB_REMIX in 774 -> 141 -> 251 -> 140 priority with original-audio preference, cipher+n solve, and requiresProxy: true', () async {
      final originalXtags = _encodeProtobufAcontXtags('original');
      final dubXtags = _encodeProtobufAcontXtags('dubbed');

      Future<({ResolvedAudioStream stream, http.Request playerReq, _FakeChallengeSolver solver})>
          runWithItags(List<Map<String, dynamic>> formats) async {
        final solver = _FakeChallengeSolver(signatureTimestamp: 20777);
        late http.Request capturedPlayerReq;

        final svc = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.host == 'music.youtube.com' &&
                req.url.path.contains('/youtubei/v1/player')) {
              capturedPlayerReq = req;
              return http.Response(
                jsonEncode({
                  'playabilityStatus': {'status': 'OK'},
                  'playerConfig': {
                    'audioConfig': {'loudnessDb': -2.5},
                  },
                  'streamingData': {
                    'expiresInSeconds': '21600',
                    'adaptiveFormats': formats,
                  },
                }),
                200,
              );
            }
            return http.Response('{}', 404);
          }),
          challengeSolver: solver,
        );
        addTearDown(svc.dispose);

        final stream = await svc.resolveAudioStream(
          'prem_vid_${formats.length}',
          quality: StreamQuality.high,
          session: premiumSession,
          isPremiumAccount: true,
        );
        return (stream: stream, playerReq: capturedPlayerReq, solver: solver);
      }

      // Case 1: 774 (dub + original), 141, 251, 140 -> picks original 774 and solves signatureCipher + n
      final cipher774Orig =
          's=ENC_774_ORIG&sp=sig&url=${Uri.encodeQueryComponent('https://rr1.googlevideo.com/videoplayback?itag=774&n=N774&track=orig')}';
      final res774 = await runWithItags([
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&n=N140',
        },
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&n=N251',
        },
        {
          'itag': 141,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 256000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=141&n=N141',
        },
        {
          'itag': 774,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 256000,
          'xtags': dubXtags,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=774&n=NDUB&track=dub',
        },
        {
          'itag': 774,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 256000,
          'contentLength': '5432100',
          'xtags': originalXtags,
          'signatureCipher': cipher774Orig,
        },
      ]);

      expect(res774.stream.requiresProxy, isTrue);
      expect(res774.stream.bitrateKbps, 256);
      expect(res774.stream.format, 'WEBM');
      expect(res774.stream.loudnessDb, -2.5);
      expect(res774.stream.url, contains('itag=774'));
      expect(res774.stream.url, contains('track=orig'));
      expect(res774.stream.url, contains('n=solved_n_N774'));
      expect(res774.stream.url, contains('sig=solved_sig_ENC_774_ORIG'));
      // Auth headers must never leak into ResolvedAudioStream.headers
      expect(res774.stream.headers.containsKey('Cookie'), isFalse);
      expect(res774.stream.headers.containsKey('Authorization'), isFalse);

      // Verify WEB_REMIX request body and headers
      final body = jsonDecode(res774.playerReq.body) as Map<String, dynamic>;
      expect(body['context']['client']['clientName'], 'WEB_REMIX');
      expect(
        body['playbackContext']['contentPlaybackContext']['signatureTimestamp'],
        20777,
      );
      expect(
        body['playbackContext']['contentPlaybackContext']['html5Preference'],
        'HTML5_PREF_WANTS',
      );
      expect(res774.playerReq.headers['Origin'], 'https://music.youtube.com');
      expect(res774.playerReq.headers['Authorization'], startsWith('SAPISIDHASH '));
      expect(res774.playerReq.headers['Authorization'], contains('SAPISID1PHASH '));
      expect(res774.playerReq.headers['Authorization'], contains('SAPISID3PHASH '));
      expect(res774.playerReq.headers.containsKey('X-Goog-PageId'), isFalse);

      // Case 2: No 774 -> picks 141 over 251 and 140
      final res141 = await runWithItags([
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&n=N140',
        },
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&n=N251',
        },
        {
          'itag': 141,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 256000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=141&n=N141',
        },
      ]);
      expect(res141.stream.url, contains('itag=141'));
      expect(res141.stream.url, contains('n=solved_n_N141'));
      expect(res141.stream.format, 'MP4');

      // Case 3: No 774 or 141 -> picks 251 over 140
      final res251 = await runWithItags([
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&n=N140',
        },
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&n=N251',
        },
      ]);
      expect(res251.stream.url, contains('itag=251'));

      // Case 4: Only 140 -> picks 140
      final res140 = await runWithItags([
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'url': 'https://rr1.googlevideo.com/videoplayback?itag=140&n=N140',
        },
      ]);
      expect(res140.stream.url, contains('itag=140'));
    });

    test('falls back smoothly to anonymous VISIONOS when solver is unsupported or throws (calling reset() on failure)', () async {
      // Subcase A: solver unsupported -> skips WEB_REMIX and succeeds via anonymous VISIONOS
      final unsupportedSolver = _FakeChallengeSolver(supported: false);
      final hostsSeenA = <String>[];
      final svcA = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'ANON_VD'}}),
              200,
            );
          }
          hostsSeenA.add(req.url.host);
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 251,
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&src=visionos',
                  },
                ],
              },
            }),
            200,
          );
        }),
        challengeSolver: unsupportedSolver,
      );
      addTearDown(svcA.dispose);

      final resolvedA = await svcA.resolveAudioStream(
        'fallback_unsup_vid',
        quality: StreamQuality.high,
        session: premiumSession,
        isPremiumAccount: true,
      );
      expect(resolvedA.url, contains('src=visionos'));
      expect(hostsSeenA, ['www.youtube.com']);
      expect(unsupportedSolver.resetCalls, 0);

      // Subcase B: solver throws during solve() -> calls reset() and falls back to anonymous VISIONOS
      final throwingSolver = _FakeChallengeSolver(
        throwOnSolve: StateError('QuickJS crash'),
      );
      final hostsSeenB = <String>[];
      final svcB = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'ANON_VD_B'}}),
              200,
            );
          }
          hostsSeenB.add(req.url.host);
          if (req.url.host == 'music.youtube.com') {
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 774,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 256000,
                      'signatureCipher':
                          's=BAD_SIG&sp=sig&url=${Uri.encodeQueryComponent('https://rr1.googlevideo.com/videoplayback?itag=774&n=N1')}',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 251,
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&src=visionos_after_throw',
                  },
                ],
              },
            }),
            200,
          );
        }),
        challengeSolver: throwingSolver,
      );
      addTearDown(svcB.dispose);

      final resolvedB = await svcB.resolveAudioStream(
        'fallback_throw_vid',
        quality: StreamQuality.high,
        session: premiumSession,
        isPremiumAccount: true,
      );
      expect(resolvedB.url, contains('src=visionos_after_throw'));
      expect(hostsSeenB, ['music.youtube.com', 'www.youtube.com']);
      expect(throwingSolver.resetCalls, 1);
    });
  });

  group('Batch 3 P2 — TVHTML5 Samsung UKS9800 Fallback & awaitReady', () {
    const brandSession = YouTubeAccountSession(
      cookie: 'SAPISID=tv_sapi; __Secure-1PAPISID=tv_1p; __Secure-3PAPISID=tv_3p',
      visitorData: 'VD_TV_BRAND',
      dataSyncId: '555111222||999000111',
      authUser: '1',
    );
    const personalSession = YouTubeAccountSession(
      cookie: 'SAPISID=tv_pers_sapi; __Secure-3PAPISID=tv_pers_3p',
      visitorData: 'VD_TV_PERS',
      dataSyncId: '555111222||',
      authUser: '0',
    );

    test('triggers TVHTML5 Samsung UKS9800 on AGE_CHECK_REQUIRED, LOGIN_REQUIRED, and bot-check with exact headers/body, Brand-only X-Goog-PageId, cipher+n solve, and awaitReady', () async {
      final triggers = <({String status, String reason, YouTubeAccountSession session, bool expectPageId})>[
        (
          status: 'AGE_CHECK_REQUIRED',
          reason: 'Sign in to confirm your age',
          session: brandSession,
          expectPageId: true,
        ),
        (
          status: 'LOGIN_REQUIRED',
          reason: 'This video is private.',
          session: personalSession,
          expectPageId: false,
        ),
        (
          status: 'LOGIN_REQUIRED',
          reason: "Sign in to confirm you're not a bot",
          session: brandSession,
          expectPageId: true,
        ),
        (
          status: 'UNPLAYABLE',
          reason: 'Sign in to confirm you\u2019re not a bot',
          session: personalSession,
          expectPageId: false,
        ),
      ];

      for (var i = 0; i < triggers.length; i++) {
        final tc = triggers[i];
        final solver = _FakeChallengeSolver(signatureTimestamp: 20901);
        http.Request? tvReq;
        var cdnPollCount = 0;
        final recordedDelays = <Duration>[];

        final svc = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/youtubei/v1/visitor_id')) {
              return http.Response(
                jsonEncode({'responseContext': {'visitorData': 'ANON_VD_TV'}}),
                200,
              );
            }
            if (req.url.path.contains('/youtubei/v1/player')) {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              final clientName = body['context']['client']['clientName'];
              if (clientName == 'VISIONOS') {
                return _utf8JsonResponse({
                  'playabilityStatus': {
                    'status': tc.status,
                    'reason': tc.reason,
                  },
                });
              }
              if (clientName == 'TVHTML5') {
                tvReq = req;
                final cipher =
                    's=TV_RAW_SIG&sp=sig&url=${Uri.encodeQueryComponent('https://rr3.googlevideo.com/videoplayback?itag=251&n=TV_N_$i')}';
                return http.Response(
                  jsonEncode({
                    'playabilityStatus': {'status': 'OK'},
                    'streamingData': {
                      'expiresInSeconds': '21600',
                      'adaptiveFormats': [
                        {
                          'itag': 251,
                          'mimeType': 'audio/webm; codecs="opus"',
                          'bitrate': 160000,
                          'contentLength': '999999',
                          'signatureCipher': cipher,
                        },
                      ],
                    },
                  }),
                  200,
                );
              }
            }
            if (req.url.host == 'rr3.googlevideo.com') {
              cdnPollCount++;
              expect(req.method, 'GET');
              expect(req.headers['Range'], 'bytes=0-1');
              // Poll past 2x 403 -> 206
              return http.Response(
                cdnPollCount < 3 ? 'Forbidden' : 'ab',
                cdnPollCount < 3 ? 403 : 206,
              );
            }
            return http.Response('{}', 404);
          }),
          challengeSolver: solver,
          delayFn: (d) async => recordedDelays.add(d),
        );

        final resolved = await svc.resolveAudioStream(
          'tv_trigger_vid_$i',
          session: tc.session,
        );

        expect(tvReq, isNotNull, reason: 'Expected TVHTML5 request for case $i');
        final tvBody = jsonDecode(tvReq!.body) as Map<String, dynamic>;
        final tvClient = tvBody['context']['client'] as Map<String, dynamic>;
        expect(tvClient['clientName'], 'TVHTML5');
        expect(tvClient['clientVersion'], '5.20260707');
        expect(tvClient['deviceMake'], 'Samsung');
        expect(tvClient['deviceModel'], 'UKS9800');
        expect(tvClient['osName'], 'Tizen');
        expect(tvClient['osVersion'], '2.4.0');
        expect(
          tvBody['playbackContext']['contentPlaybackContext']['signatureTimestamp'],
          20901,
        );

        // Verify exact TVHTML5 headers & www.youtube.com origin Authorization
        expect(tvReq!.headers['Origin'], 'https://www.youtube.com');
        expect(tvReq!.headers['X-Origin'], 'https://www.youtube.com');
        expect(tvReq!.headers['X-Youtube-Client-Name'], '7');
        expect(tvReq!.headers['X-Youtube-Client-Version'], '5.20260707');
        expect(
          tvReq!.headers['User-Agent'],
          'Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1',
        );
        expect(tvReq!.headers['X-Goog-AuthUser'], tc.session.authUser);
        expect(tvReq!.headers['X-Goog-Visitor-Id'], tc.session.visitorData);

        final authHeader = tvReq!.headers['Authorization'] ?? '';
        expect(authHeader, startsWith('SAPISIDHASH '));
        final firstToken = authHeader.split(' ')[1];
        final ts = int.parse(firstToken.split('_')[0]);
        final actualDigest = firstToken.split('_')[1];
        final sapisid = YouTubeAuthService.extractSapisid(tc.session.cookie)!;
        expect(
          actualDigest,
          _expectedOriginSapisidDigest(ts, sapisid, 'https://www.youtube.com'),
        );

        if (tc.expectPageId) {
          expect(tvReq!.headers['X-Goog-PageId'], '555111222');
        } else {
          expect(tvReq!.headers.containsKey('X-Goog-PageId'), isFalse);
        }

        // Verify solved URL, awaitReady polling (2x 403 -> 206), and proxy flag
        expect(cdnPollCount, 3);
        expect(recordedDelays, [
          const Duration(milliseconds: 500),
          const Duration(milliseconds: 500),
        ]);
        expect(resolved.url, contains('n=solved_n_TV_N_$i'));
        expect(resolved.url, contains('sig=solved_sig_TV_RAW_SIG'));
        expect(resolved.requiresProxy, isTrue);
        expect(resolved.headers.containsKey('Cookie'), isFalse);
        expect(resolved.headers.containsKey('Authorization'), isFalse);
        svc.dispose();
      }
    });

    test('awaitReady polls past 2x 403 -> 206, respects 10s timeout, and aborts immediately on cancelToken.cancel()', () async {
      // 1) Polls 2x 403 -> 206
      var attempts = 0;
      final delays = <Duration>[];
      var now = DateTime.utc(2026, 12, 17, 12, 0, 0);
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          attempts++;
          expect(req.headers['Range'], 'bytes=0-1');
          return http.Response('', attempts <= 2 ? 403 : 206);
        }),
        delayFn: (d) async {
          delays.add(d);
          now = now.add(d);
        },
        nowFn: () => now,
      );
      addTearDown(svc.dispose);

      final ok = await svc.awaitReady(
        'https://rr4.googlevideo.com/videoplayback?itag=251',
        null,
        startedAt: now,
      );
      expect(ok, isTrue);
      expect(attempts, 3);
      expect(delays, [
        const Duration(milliseconds: 500),
        const Duration(milliseconds: 500),
      ]);

      // 2) Persistent 403 stops at 10s timeout and returns false
      var timeoutAttempts = 0;
      var clock2 = DateTime.utc(2026, 12, 17, 13, 0, 0);
      final svcTimeout = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          timeoutAttempts++;
          return http.Response('403', 403);
        }),
        delayFn: (d) async {
          clock2 = clock2.add(d);
        },
        nowFn: () => clock2,
      );
      addTearDown(svcTimeout.dispose);

      final timedOut = await svcTimeout.awaitReady(
        'https://rr4.googlevideo.com/videoplayback?itag=251',
        null,
        startedAt: clock2,
      );
      expect(timedOut, isFalse);
      // t=0, 0.5, 1.0, ..., 10.0s => 21 probes
      expect(timeoutAttempts, 21);

      // 3) Cancel mid-delay aborts immediately with YouTubeCancelledException
      final cancelToken = YouTubeCancelToken();
      final delayStarted = Completer<void>();
      final neverFinishingDelay = Completer<void>();
      var cancelPolls = 0;
      final svcCancel = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          cancelPolls++;
          return http.Response('403', 403);
        }),
        delayFn: (d) {
          if (!delayStarted.isCompleted) delayStarted.complete();
          return neverFinishingDelay.future;
        },
      );
      addTearDown(svcCancel.dispose);

      final future = svcCancel.awaitReady(
        'https://rr4.googlevideo.com/videoplayback?itag=251',
        cancelToken,
      );
      await delayStarted.future;
      cancelToken.cancel();
      await expectLater(future, throwsA(isA<YouTubeCancelledException>()));
      expect(cancelPolls, 1);
    });
  });

  group('Batch 3 P2 — Premium Detection, Caching, Error Backoff & Warm-Up', () {
    const testSession = YouTubeAccountSession(
      cookie: 'SAPISID=chk_sapi; __Secure-1PAPISID=chk_1p; __Secure-3PAPISID=chk_3p',
      visitorData: 'VD_CHK',
      dataSyncId: '444||',
    );

    test('parseIsPremiumFromBrowse distinguishes YOUTUBE_PREMIUM_LOGO and premium tooltipText vs Free', () {
      expect(
        YouTubeInnerTubeService.parseIsPremiumFromBrowse(
          _browseTopbarJson(iconType: 'YOUTUBE_PREMIUM_LOGO'),
        ),
        isTrue,
      );
      expect(
        YouTubeInnerTubeService.parseIsPremiumFromBrowse(
          _browseTopbarJson(
            iconType: 'YOUTUBE_LOGO',
            tooltipText: {'simpleText': 'YouTube Premium Home'},
          ),
        ),
        isTrue,
      );
      expect(
        YouTubeInnerTubeService.parseIsPremiumFromBrowse(
          _browseTopbarJson(
            iconType: 'YOUTUBE_LOGO',
            tooltipText: {
              'runs': [
                {'text': 'YouTube '},
                {'text': 'PREMIUM'},
              ],
            },
          ),
        ),
        isTrue,
      );
      expect(
        YouTubeInnerTubeService.parseIsPremiumFromBrowse(
          _browseTopbarJson(
            iconType: 'YOUTUBE_LOGO',
            tooltipText: {'simpleText': 'YouTube Home'},
          ),
        ),
        isFalse,
      );
      expect(YouTubeInnerTubeService.parseIsPremiumFromBrowse({}), isFalse);
    });

    test('checkIsPremium sends WEB FEwhat_to_watch to www.youtube.com with www origin auth, caches per sessionEpoch, backs off 5m on error, and triggers solver warm-up', () async {
      var now = DateTime.utc(2026, 12, 17, 14, 0, 0);
      var browseCalls = 0;
      var mode = 'error'; // 'error' -> 'premium' -> 'free'
      http.Request? lastReq;

      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: InMemoryYouTubeSecureStorage(),
      );
      await authSvc.saveSession(testSession);

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          browseCalls++;
          lastReq = req;
          if (mode == 'error') {
            return http.Response('upstream error', 503);
          }
          if (mode == 'premium') {
            return http.Response(
              jsonEncode(_browseTopbarJson(iconType: 'YOUTUBE_PREMIUM_LOGO')),
              200,
            );
          }
          return http.Response(
            jsonEncode(
              _browseTopbarJson(
                iconType: 'YOUTUBE_LOGO',
                tooltipText: {'simpleText': 'YouTube Home'},
              ),
            ),
            200,
          );
        }),
        nowFn: () => now,
      );
      addTearDown(innerTube.close);

      final solver = _FakeChallengeSolver(signatureTimestamp: 20999);
      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: innerTube,
        musicService: musicSvc,
        challengeSolver: solver,
        nowFn: () => now,
        connectivityChecker: () async => true,
      );

      // 1) Network/HTTP error returns false and caches 5-minute backoff
      expect(await backend.checkIsPremium(session: testSession), isFalse);
      expect(browseCalls, 1);
      expect(solver.preparePlayerCalls, 0);

      // Verify exact request sent to www.youtube.com
      expect(
        lastReq!.url.toString(),
        'https://www.youtube.com/youtubei/v1/browse?prettyPrint=false',
      );
      expect(lastReq!.headers['Origin'], 'https://www.youtube.com');
      final reqAuth = lastReq!.headers['Authorization']!;
      expect(reqAuth, startsWith('SAPISIDHASH '));
      expect(reqAuth, contains('SAPISID1PHASH '));
      expect(reqAuth, contains('SAPISID3PHASH '));
      final ts = int.parse(reqAuth.split(' ')[1].split('_')[0]);
      expect(
        reqAuth.split(' ')[1].split('_')[1],
        _expectedOriginSapisidDigest(ts, 'chk_sapi', 'https://www.youtube.com'),
      );
      final reqBody = jsonDecode(lastReq!.body) as Map<String, dynamic>;
      expect(reqBody['context']['client']['clientName'], 'WEB');
      expect(reqBody['context']['client']['hl'], 'en');
      expect(reqBody['browseId'], 'FEwhat_to_watch');

      // 2) At +4m59s, still within 5-minute error backoff -> no HTTP call
      now = now.add(const Duration(minutes: 4, seconds: 59));
      mode = 'premium';
      expect(await backend.checkIsPremium(session: testSession), isFalse);
      expect(browseCalls, 1);

      // 3) At +5m00s, backoff expires -> retries, sees Premium, caches result, triggers warm-up
      now = now.add(const Duration(seconds: 1));
      expect(await backend.checkIsPremium(session: testSession), isTrue);
      expect(browseCalls, 2);
      await Future<void>.delayed(Duration.zero);
      expect(solver.preparePlayerCalls, 1);

      // 4) Subsequent call within same sessionEpoch uses cache (no extra browse or warm-up)
      expect(await backend.checkIsPremium(session: testSession), isTrue);
      expect(browseCalls, 2);
      await Future<void>.delayed(Duration.zero);
      expect(solver.preparePlayerCalls, 1);

      // 5) sessionEpoch change resets cache -> re-fetches and sees Free
      mode = 'free';
      final newSession = await backend.signInWithCookie(
        'SAPISID=free_sapi; __Secure-3PAPISID=free_3p',
      );
      expect(await backend.checkIsPremium(session: newSession), isFalse);
      expect(browseCalls, 3);
      expect(solver.preparePlayerCalls, 1);
    });
  });

  group('Batch 3 P2 — Watchtime Reporter signatureTimestamp Wiring', () {
    const watchSession = YouTubeAccountSession(
      cookie: 'SAPISID=wt_sapi; __Secure-3PAPISID=wt_3p',
      visitorData: 'VD_WT',
    );

    test('YouTubeWatchtimeReporter.fromBackend passes solver signatureTimestamp into /player', () async {
      final solver = _FakeChallengeSolver(signatureTimestamp: 20654);
      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: InMemoryYouTubeSecureStorage(),
      );
      await authSvc.saveSession(watchSession);

      Map<String, dynamic>? capturedPlayerBody;
      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/player')) {
            capturedPlayerBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'playbackTracking': {
                  'videostatsPlaybackUrl': {
                    'baseUrl': 'https://s.youtube.com/api/stats/playback?docid=wt1',
                  },
                  'videostatsWatchtimeUrl': {
                    'baseUrl': 'https://s.youtube.com/api/stats/watchtime?docid=wt1',
                  },
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(innerTube.close);

      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: innerTube,
        musicService: YouTubeMusicService.forTesting(),
        challengeSolver: solver,
        connectivityChecker: () async => true,
      );

      final statsUrls = <Uri>[];
      final reporter = YouTubeWatchtimeReporter.fromBackend(
        backend,
        client: MockClient((req) async {
          statsUrls.add(req.url);
          return http.Response('', 204);
        }),
        random: Random(42),
      );
      addTearDown(reporter.dispose);

      reporter.onPlaybackState(
        song: _ytmSong('wt_vid_sts'),
        position: Duration.zero,
        isPlaying: true,
        isCompleted: false,
      );
      await reporter.waitForPendingRequests();

      expect(solver.preparePlayerCalls, 1);
      expect(capturedPlayerBody, isNotNull);
      expect(
        capturedPlayerBody!['playbackContext']['contentPlaybackContext']['signatureTimestamp'],
        20654,
      );
      expect(statsUrls, hasLength(1));
      expect(statsUrls.single.path, '/api/stats/playback');
    });

    test('YouTubeWatchtimeReporter with failing solver is fail-safe and still calls /player with sts omitted', () async {
      final failingSolver = _FakeChallengeSolver(
        throwOnPrepare: StateError('solver boom'),
      );
      Map<String, dynamic>? capturedPlayerBody;

      final reporter = YouTubeWatchtimeReporter(
        client: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/player')) {
            capturedPlayerBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'playbackTracking': {
                  'videostatsPlaybackUrl': {
                    'baseUrl': 'https://s.youtube.com/api/stats/playback?docid=wt2',
                  },
                  'videostatsWatchtimeUrl': {
                    'baseUrl': 'https://s.youtube.com/api/stats/watchtime?docid=wt2',
                  },
                },
              }),
              200,
            );
          }
          return http.Response('', 204);
        }),
        sessionProvider: () async => watchSession,
        challengeSolver: failingSolver,
        random: Random(7),
      );
      addTearDown(reporter.dispose);

      reporter.onPlaybackState(
        song: _ytmSong('wt_vid_failsafe'),
        position: Duration.zero,
        isPlaying: true,
        isCompleted: false,
      );
      await reporter.waitForPendingRequests();

      expect(capturedPlayerBody, isNotNull);
      expect(capturedPlayerBody!.containsKey('playbackContext'), isFalse);
    });

    test('non-solver errors on WEB_REMIX Premium and TVHTML5 do NOT call solver.reset()', () async {
      // 1) WEB_REMIX HTTP 500 -> resetCalls == 0
      final solver500 = _FakeChallengeSolver(signatureTimestamp: 20400);
      final svc500 = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'ANON_VD'}}),
              200,
            );
          }
          if (req.url.host == 'music.youtube.com') {
            return http.Response('server error', 500);
          }
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 251,
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&src=anon',
                  },
                ],
              },
            }),
            200,
          );
        }),
        challengeSolver: solver500,
      );
      addTearDown(svc500.dispose);
      await svc500.resolveAudioStream(
        'nosolve_500_vid',
        quality: StreamQuality.high,
        session: watchSession,
        isPremiumAccount: true,
      );
      expect(solver500.resetCalls, 0);

      // 2) WEB_REMIX UNPLAYABLE -> resetCalls == 0
      final solverUnplayable = _FakeChallengeSolver(signatureTimestamp: 20400);
      final svcUnplayable = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'ANON_VD'}}),
              200,
            );
          }
          if (req.url.host == 'music.youtube.com') {
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'UNPLAYABLE', 'reason': 'geo'},
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 251,
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&src=anon2',
                  },
                ],
              },
            }),
            200,
          );
        }),
        challengeSolver: solverUnplayable,
      );
      addTearDown(svcUnplayable.dispose);
      await svcUnplayable.resolveAudioStream(
        'nosolve_unplayable_vid',
        quality: StreamQuality.high,
        session: watchSession,
        isPremiumAccount: true,
      );
      expect(solverUnplayable.resetCalls, 0);

      // 3) WEB_REMIX missing streamingData -> resetCalls == 0
      final solverMissingData = _FakeChallengeSolver(signatureTimestamp: 20400);
      final svcMissingData = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'ANON_VD'}}),
              200,
            );
          }
          if (req.url.host == 'music.youtube.com') {
            return http.Response(
              jsonEncode({'playabilityStatus': {'status': 'OK'}}),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'itag': 251,
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'url': 'https://rr1.googlevideo.com/videoplayback?itag=251&src=anon3',
                  },
                ],
              },
            }),
            200,
          );
        }),
        challengeSolver: solverMissingData,
      );
      addTearDown(svcMissingData.dispose);
      await svcMissingData.resolveAudioStream(
        'nosolve_nodata_vid',
        quality: StreamQuality.high,
        session: watchSession,
        isPremiumAccount: true,
      );
      expect(solverMissingData.resetCalls, 0);

      // 4) TVHTML5 non-solver HTTP 500 -> resetCalls == 0
      final solverTv500 = _FakeChallengeSolver(signatureTimestamp: 20400);
      final svcTv500 = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'ANON_VD'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final clientName = body['context']['client']['clientName'];
            if (clientName == 'VISIONOS') {
              return http.Response(
                jsonEncode({
                  'playabilityStatus': {
                    'status': 'AGE_CHECK_REQUIRED',
                    'reason': 'age',
                  },
                }),
                200,
              );
            }
            if (clientName == 'TVHTML5') {
              return http.Response('boom', 500);
            }
          }
          return http.Response('{}', 404);
        }),
        challengeSolver: solverTv500,
      );
      addTearDown(svcTv500.dispose);
      await expectLater(
        svcTv500.resolveAudioStream(
          'nosolve_tv500_vid',
          session: watchSession,
        ),
        throwsA(isA<YouTubeStreamException>()),
      );
      expect(solverTv500.resetCalls, 0);
    });

    test('clientVersionProvider overrides X-Youtube-Client-Version and body clientVersion in WEB_REMIX Premium', () async {
      http.Request? capturedReq;
      final solver = _FakeChallengeSolver(signatureTimestamp: 20488);
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.host == 'music.youtube.com') {
            capturedReq = req;
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 774,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 256000,
                      'url': 'https://rr1.googlevideo.com/videoplayback?itag=774&n=N_VER',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('', 206);
        }),
        challengeSolver: solver,
        clientVersionProvider: () async => '1.20990101.00.00',
      );
      addTearDown(svc.dispose);

      await svc.resolveAudioStream(
        'dyn_ver_vid',
        quality: StreamQuality.high,
        session: watchSession,
        isPremiumAccount: true,
      );

      expect(capturedReq, isNotNull);
      expect(capturedReq!.headers['X-Youtube-Client-Version'], '1.20990101.00.00');
      final body = jsonDecode(capturedReq!.body) as Map<String, dynamic>;
      expect(body['context']['client']['clientVersion'], '1.20990101.00.00');
    });
  });
}
