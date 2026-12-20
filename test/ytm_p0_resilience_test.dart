import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => null;
}

/// Encodes a real protobuf length-delimited `xtags` payload with an `acont`
/// key/value entry: `\x0a<len>\x0a\x05acont\x12<vlen><value>` so base64url
/// decoding matches real YouTube InnerTube `xtags` bytes.
String _encodeProtobufAcontXtags(String acontValue, {bool stripPadding = true}) {
  final keyBytes = utf8.encode('acont');
  final valBytes = utf8.encode(acontValue);
  // Inner message: field 1 (string "acont") + field 2 (string acontValue)
  final entryBytes = <int>[
    0x0a,
    keyBytes.length,
    ...keyBytes,
    0x12,
    valBytes.length,
    ...valBytes,
  ];
  // Outer message: field 1 (submessage entry) + extra field 1 (lang=en)
  final langKey = utf8.encode('lang');
  final langVal = utf8.encode('en');
  final langEntry = <int>[
    0x0a,
    langKey.length,
    ...langKey,
    0x12,
    langVal.length,
    ...langVal,
  ];
  final payload = <int>[
    0x0a,
    langEntry.length,
    ...langEntry,
    0x0a,
    entryBytes.length,
    ...entryBytes,
  ];
  final encoded = base64Url.encode(payload);
  return stripPadding ? encoded.replaceAll('=', '') : encoded;
}

String _expectedSha1Token(
  String scheme,
  int ts,
  String secret,
  String origin,
) {
  final digest = sha1.convert(utf8.encode('$ts $secret $origin')).toString();
  return '$scheme ${ts}_$digest';
}

Map<String, dynamic> _homePageJsonWithTrack(String videoId, String title) {
  return {
    'contents': {
      'singleColumnBrowseResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicCarouselShelfRenderer': {
                        'header': {
                          'musicCarouselShelfBasicHeaderRenderer': {
                            'title': {
                              'runs': [
                                {'text': 'Quick picks'},
                              ],
                            },
                          },
                        },
                        'contents': [
                          {
                            'musicResponsiveListItemRenderer': {
                              'playlistItemData': {'videoId': videoId},
                              'flexColumns': [
                                {
                                  'musicResponsiveListItemFlexColumnRenderer': {
                                    'text': {
                                      'runs': [
                                        {'text': title},
                                      ],
                                    },
                                  },
                                },
                                {
                                  'musicResponsiveListItemFlexColumnRenderer': {
                                    'text': {
                                      'runs': [
                                        {'text': 'Artist US'},
                                      ],
                                    },
                                  },
                                },
                              ],
                            },
                          },
                        ],
                      },
                    },
                  ],
                },
              },
            },
          },
        ],
      },
    },
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Batch 1 P0 — 3-Scheme Authorization & X-Goog-PageId Rules', () {
    test('buildAuthorizationHeader emits SAPISIDHASH first, then SAPISID1PHASH and SAPISID3PHASH with exact SHA-1 digests', () {
      const ts = 1765980000;
      const origin = 'https://music.youtube.com';
      const cookie =
          'SID=sid_val; SAPISID=sapi_main; __Secure-1PAPISID=sapi_1p; __Secure-3PAPISID=sapi_3p';

      final header = YouTubeAuthService.buildAuthorizationHeader(
        cookie,
        timestampSeconds: ts,
        origin: '$origin/',
      );

      final expected = [
        _expectedSha1Token('SAPISIDHASH', ts, 'sapi_main', origin),
        _expectedSha1Token('SAPISID1PHASH', ts, 'sapi_1p', origin),
        _expectedSha1Token('SAPISID3PHASH', ts, 'sapi_3p', origin),
      ].join(' ');
      expect(header, equals(expected));

      // Fallback when SAPISID is absent: SAPISIDHASH uses __Secure-3PAPISID and stays first
      const fallbackCookie =
          '__Secure-1PAPISID=only_1p; __Secure-3PAPISID=only_3p';
      final fallbackHeader = YouTubeAuthService.buildAuthorizationHeader(
        fallbackCookie,
        timestampSeconds: ts,
        origin: origin,
      );
      final expectedFallback = [
        _expectedSha1Token('SAPISIDHASH', ts, 'only_3p', origin),
        _expectedSha1Token('SAPISID1PHASH', ts, 'only_1p', origin),
        _expectedSha1Token('SAPISID3PHASH', ts, 'only_3p', origin),
      ].join(' ');
      expect(fallbackHeader, equals(expectedFallback));

      // Only SAPISID present -> single scheme
      final singleHeader = YouTubeAuthService.buildAuthorizationHeader(
        'SAPISID=just_main',
        timestampSeconds: ts,
        origin: origin,
      );
      expect(
        singleHeader,
        equals(_expectedSha1Token('SAPISIDHASH', ts, 'just_main', origin)),
      );
    });

    test('X-Goog-PageId is omitted for Personal accounts (123||) and included for Brand (page||user) or explicit pageId', () {
      const personalSession = YouTubeAccountSession(
        cookie: 'SAPISID=sapi_1; __Secure-1PAPISID=s1; __Secure-3PAPISID=s3',
        dataSyncId: '1234567890||',
      );
      expect(YouTubeAuthService.resolvePageId(personalSession), isNull);
      final personalHeaders = YouTubeAuthService.buildAuthHeaders(personalSession);
      expect(personalHeaders.containsKey('X-Goog-PageId'), isFalse);
      expect(personalHeaders['Authorization'], startsWith('SAPISIDHASH '));
      expect(personalHeaders['Authorization'], contains('SAPISID1PHASH '));
      expect(personalHeaders['Authorization'], contains('SAPISID3PHASH '));

      const brandSession = YouTubeAccountSession(
        cookie: 'SAPISID=sapi_2',
        dataSyncId: '1084756192||9988776655',
      );
      expect(YouTubeAuthService.resolvePageId(brandSession), '1084756192');
      final brandHeaders = YouTubeAuthService.buildAuthHeaders(brandSession);
      expect(brandHeaders['X-Goog-PageId'], '1084756192');

      const explicitPageSession = YouTubeAccountSession(
        cookie: 'SAPISID=sapi_3',
        dataSyncId: '1234567890||',
        pageId: '777888999',
      );
      expect(YouTubeAuthService.resolvePageId(explicitPageSession), '777888999');
      final explicitHeaders =
          YouTubeAuthService.buildAuthHeaders(explicitPageSession);
      expect(explicitHeaders['X-Goog-PageId'], '777888999');

      // Empty or malformed dataSyncId without separator omits header
      const noSepSession = YouTubeAccountSession(
        cookie: 'SAPISID=sapi_4',
        dataSyncId: '1234567890',
      );
      expect(YouTubeAuthService.resolvePageId(noSepSession), isNull);
      expect(
        YouTubeAuthService.buildAuthHeaders(noSepSession)
            .containsKey('X-Goog-PageId'),
        isFalse,
      );
    });
  });

  group('Batch 1 P0 — Set-Cookie Merging & Persistence', () {
    test('mergeSetCookies filters domains, preserves existing jar on empty/Max-Age<=0/expired, and parses comma-joined Expires headers', () {
      final now = DateTime.utc(2026, 12, 17, 12, 0, 0);
      const initial = YouTubeAccountSession(
        cookie: 'SAPISID=old_sapi; SID=old_sid; __Secure-3PSID=keep_3psid',
        visitorData: 'VD_1',
      );

      // Comma-joined Set-Cookie header as emitted by package:http with commas inside Expires
      const commaJoinedHeader =
          'SID=new_sid_val; Expires=Thu, 28-Oct-2027 00:00:00 GMT; Path=/; Domain=.youtube.com; Secure, '
          '__Secure-1PSIDTS=fresh_ts_1; Expires=Fri, 29-Oct-2027 12:34:56 GMT; Domain=youtube.com; HttpOnly, '
          'PREF=tz=Asia.Ho_Chi_Minh; Path=/; Domain=music.youtube.com, '
          'FOREIGN_COOKIE=evil; Expires=Thu, 28-Oct-2027 00:00:00 GMT; Domain=.google.com, '
          'SPOOF_COOKIE=bad; Domain=evil-youtube.com, '
          'SAPISID=; Path=/; Domain=.youtube.com, '
          '__Secure-3PSID=wiped; Max-Age=0; Domain=.youtube.com, '
          'NEG_MAX=neg; Max-Age=-100; Domain=.youtube.com, '
          'OLD_EXP=gone; Expires=Thu, 01-Jan-1970 00:00:00 GMT; Domain=.youtube.com';

      final split = YouTubeAuthService.splitSetCookieHeader(commaJoinedHeader);
      expect(split, hasLength(9));
      expect(split[0], contains('Expires=Thu, 28-Oct-2027 00:00:00 GMT'));
      expect(split[1], contains('__Secure-1PSIDTS=fresh_ts_1'));

      final merged = YouTubeAuthService.mergeResponseSetCookies(
        initial,
        {'set-cookie': commaJoinedHeader},
        now: now,
      );
      expect(merged, isNotNull);

      final jar = YouTubeAuthService.parseCookieMap(merged!.cookie);
      expect(jar['SID'], 'new_sid_val');
      expect(jar['__Secure-1PSIDTS'], 'fresh_ts_1');
      expect(jar['PREF'], 'tz=Asia.Ho_Chi_Minh');
      // Existing cookies MUST NOT be deleted by empty/Max-Age<=0/expired directives
      expect(jar['SAPISID'], 'old_sapi');
      expect(jar['__Secure-3PSID'], 'keep_3psid');
      // Foreign / expired / negative Max-Age cookies MUST be ignored
      expect(jar.containsKey('FOREIGN_COOKIE'), isFalse);
      expect(jar.containsKey('SPOOF_COOKIE'), isFalse);
      expect(jar.containsKey('NEG_MAX'), isFalse);
      expect(jar.containsKey('OLD_EXP'), isFalse);

      // Re-applying identical values returns null (no-op)
      final unchanged = merged.mergeSetCookies(
        ['SID=new_sid_val; Expires=Thu, 28-Oct-2027 00:00:00 GMT; Domain=.youtube.com'],
        now: now,
      );
      expect(unchanged, isNull);
    });

    test('InnerTube _post merges Set-Cookie responses and persists updated session via onSessionUpdated + YouTubeBackend', () async {
      final secureStore = InMemoryYouTubeSecureStorage();
      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: secureStore,
      );
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=sapi_orig; SID=sid_orig',
        visitorData: 'VD_PERSIST',
      );
      await authSvc.saveSession(session);

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'actions': [
                {
                  'openPopupAction': {
                    'popup': {
                      'multiPageMenuRenderer': {
                        'header': {
                          'activeAccountHeaderRenderer': {
                            'accountName': {
                              'runs': [
                                {'text': 'Paws Tester'},
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                },
              ],
            }),
            200,
            headers: {
              'set-cookie':
                  '__Secure-1PSIDTS=rotated_via_post; Expires=Thu, 28-Oct-2027 00:00:00 GMT; Domain=.youtube.com',
            },
          );
        }),
        nowFn: () => DateTime.utc(2026, 12, 17, 12, 0, 0),
      );
      addTearDown(innerTube.close);

      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: innerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      final emitted = <YouTubeAccountSession>[];
      final sub = backend.sessionUpdatedStream.listen(emitted.add);
      addTearDown(sub.cancel);

      final profile = await backend.getAccountInfo(session);
      expect(profile?.name, 'Paws Tester');
      await Future<void>.delayed(Duration.zero);

      expect(emitted, hasLength(1));
      expect(
        YouTubeAuthService.parseCookieMap(emitted.single.cookie)['__Secure-1PSIDTS'],
        'rotated_via_post',
      );

      final persisted = await authSvc.loadSession();
      expect(persisted, isNotNull);
      final persistedMap = YouTubeAuthService.parseCookieMap(persisted!.cookie);
      expect(persistedMap['__Secure-1PSIDTS'], 'rotated_via_post');
      expect(persistedMap['SAPISID'], 'sapi_orig');
    });
  });

  group('Batch 1 P0 — Cookie Rotation (rotateCookies)', () {
    test('rotateCookies handles 200 merge, >= 60s debounce, and 401 session expiration', () async {
      var clock = DateTime.utc(2026, 12, 17, 12, 0, 0);
      var rotateCalls = 0;
      var statusCodeToReturn = 200;
      http.Request? lastRequest;

      final secureStore = InMemoryYouTubeSecureStorage();
      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: secureStore,
      );
      const initialSession = YouTubeAccountSession(
        cookie: 'SAPISID=sapi_rot; SID=sid_rot',
      );
      await authSvc.saveSession(initialSession);

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          rotateCalls++;
          lastRequest = req;
          if (statusCodeToReturn == 401) {
            return http.Response('{"error":"unauthorized"}', 401);
          }
          return http.Response(
            '["1"]',
            200,
            headers: {
              'set-cookie':
                  '__Secure-1PSIDTS=rot_v$rotateCalls; Expires=Thu, 28-Oct-2027 00:00:00 GMT; Domain=.youtube.com',
            },
          );
        }),
        nowFn: () => clock,
      );
      addTearDown(innerTube.close);

      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: innerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      final authExpiredEvents = <YouTubeInnerTubeException>[];
      final expSub = backend.authExpiredStream.listen(authExpiredEvents.add);
      addTearDown(expSub.cancel);

      // 1. First call succeeds (HTTP 200) and merges Set-Cookie + persists
      final updated1 = await backend.rotateCookies(session: initialSession);
      expect(rotateCalls, 1);
      expect(lastRequest?.url.toString(), YouTubeInnerTubeService.rotateCookiesUrl);
      expect(lastRequest?.headers['Origin'], YouTubeInnerTubeService.rotateCookiesOrigin);
      expect(lastRequest?.headers['Content-Type'], startsWith('application/json'));
      expect(lastRequest?.headers['Cookie'], initialSession.cookie);
      expect(lastRequest?.body, YouTubeInnerTubeService.rotateCookiesBody);
      expect(updated1, isNotNull);
      expect(
        YouTubeAuthService.parseCookieMap(updated1!.cookie)['__Secure-1PSIDTS'],
        'rot_v1',
      );
      final persisted1 = await authSvc.loadSession();
      expect(
        YouTubeAuthService.parseCookieMap(persisted1!.cookie)['__Secure-1PSIDTS'],
        'rot_v1',
      );

      // 2. Call after 30s (< 60s) is debounced without making a network request
      clock = clock.add(const Duration(seconds: 30));
      final debounced = await backend.rotateCookies(session: updated1);
      expect(debounced, isNull);
      expect(rotateCalls, 1);

      // 3. Call at +60s passes debounce and rotates again
      clock = clock.add(const Duration(seconds: 30));
      final updated2 = await backend.rotateCookies(session: updated1);
      expect(rotateCalls, 2);
      expect(
        YouTubeAuthService.parseCookieMap(updated2!.cookie)['__Secure-1PSIDTS'],
        'rot_v2',
      );

      // 4. HTTP 401 triggers auth expiration and clears session in YouTubeBackend
      clock = clock.add(const Duration(seconds: 65));
      statusCodeToReturn = 401;
      await expectLater(
        backend.rotateCookies(session: updated2),
        throwsA(
          isA<YouTubeInnerTubeException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.isAuthExpired, 'isAuthExpired', isTrue),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(authExpiredEvents, hasLength(1));
      expect(await authSvc.loadSession(), isNull);
    });
  });

  group('Batch 1 P0 — HTTP 403 Retry, 6x Exponential Cooldown, 5xx & Strict Auth Expiry', () {
    test('HTTP 403 retries with backoff/jitter without logout, and permission 403 fails fast without logout', () async {
      final recordedDelays = <Duration>[];
      var calls = 0;
      const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_403');

      final secureStore = InMemoryYouTubeSecureStorage();
      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: secureStore,
      );
      await authSvc.saveSession(session);

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          calls++;
          if (calls <= 3) {
            return http.Response('{"error":"temporary forbidden"}', 403);
          }
          return http.Response(jsonEncode({'contents': {}}), 200);
        }),
        delayFn: (d) async => recordedDelays.add(d),
        jitterFn: () => 0.5, // +12.5% jitter: 788ms, 2250ms, 4500ms
      );
      addTearDown(innerTube.close);

      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);
      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: innerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      final authExpired = <YouTubeInnerTubeException>[];
      final sub = backend.authExpiredStream.listen(authExpired.add);
      addTearDown(sub.cancel);

      // Recovers on 4th attempt (after 3 retries)
      await backend.getAccountInfo(session);
      expect(calls, 4);
      expect(recordedDelays, [
        const Duration(milliseconds: 788),
        const Duration(milliseconds: 2250),
        const Duration(milliseconds: 4500),
      ]);
      expect(innerTube.consecutive403CountForTest, 0);
      expect(authExpired, isEmpty);
      expect(await authSvc.loadSession(), isNotNull);

      // Permission 403 fails fast (1 attempt, 0 retries) and does NOT log out
      var permCalls = 0;
      final permDelays = <Duration>[];
      final permInnerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          permCalls++;
          return http.Response(
            '{"error":{"message":"The caller does not have permission"}}',
            403,
          );
        }),
        delayFn: (d) async => permDelays.add(d),
      );
      addTearDown(permInnerTube.close);
      final permBackend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: permInnerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      await expectLater(
        permBackend.getAccountInfo(session),
        throwsA(
          isA<YouTubeInnerTubeException>()
              .having((e) => e.statusCode, 'statusCode', 403)
              .having((e) => e.isAuthExpired, 'isAuthExpired', isFalse),
        ),
      );
      expect(permCalls, 1);
      expect(permDelays, isEmpty);
      expect(await authSvc.loadSession(), isNotNull);
    });

    test('6 consecutive 403s engage exponential cooldown 5s -> 10s -> 20s -> 40s, while 502/503/504 do not increment 403 counter', () async {
      var clock = DateTime.utc(2026, 12, 17, 13, 0, 0);
      var responseStatus = 502;
      var networkCalls = 0;
      const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_cool');

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          networkCalls++;
          if (responseStatus == 200) {
            return http.Response(jsonEncode({'contents': {}}), 200);
          }
          return http.Response('{"error":"upstream"}', responseStatus);
        }),
        delayFn: (_) async {},
        jitterFn: () => 0.0,
        nowFn: () => clock,
      );
      addTearDown(innerTube.close);

      // 502, 503, 504 exhaust retries without incrementing consecutive 403 counter or expiring auth
      for (final code in [502, 503, 504]) {
        responseStatus = code;
        await expectLater(
          innerTube.getAccountInfo(session),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.statusCode, 'statusCode', code)
                .having((e) => e.isAuthExpired, 'isAuthExpired', isFalse),
          ),
        );
        expect(innerTube.consecutive403CountForTest, 0);
        expect(innerTube.isInSignedInCooldownForTest, isFalse);
      }

      // First 5 exhausted 403s increment counter without engaging cooldown
      responseStatus = 403;
      for (var i = 1; i <= 5; i++) {
        await expectLater(
          innerTube.getAccountInfo(session),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.statusCode, 'statusCode', 403)
                .having((e) => e.isAuthExpired, 'isAuthExpired', isFalse),
          ),
        );
        expect(innerTube.consecutive403CountForTest, i);
        expect(innerTube.isInSignedInCooldownForTest, isFalse);
      }

      // 6th, 7th, 8th, 9th consecutive 403s escalate cooldown: 5s -> 10s -> 20s -> 40s
      final expectedLadder = [
        const Duration(seconds: 5),
        const Duration(seconds: 10),
        const Duration(seconds: 20),
        const Duration(seconds: 40),
      ];
      for (final expectedCooldown in expectedLadder) {
        await expectLater(
          innerTube.getAccountInfo(session),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.statusCode, 'statusCode', 403)
                .having((e) => e.isAuthExpired, 'isAuthExpired', isFalse),
          ),
        );
        expect(innerTube.isInSignedInCooldownForTest, isTrue);
        expect(innerTube.currentSignedInCooldownDurationForTest, expectedCooldown);
        expect(innerTube.signedInCooldownUntilForTest, clock.add(expectedCooldown));

        // Calls during cooldown short-circuit without touching the HTTP client
        final callsBeforeShortCircuit = networkCalls;
        await expectLater(
          innerTube.getAccountInfo(session),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.statusCode, 'statusCode', 403)
                .having((e) => e.isAuthExpired, 'isAuthExpired', isFalse),
          ),
        );
        expect(networkCalls, callsBeforeShortCircuit);

        // Advance past cooldown window
        clock = clock.add(expectedCooldown);
        expect(innerTube.isInSignedInCooldownForTest, isFalse);
      }

      // Subsequent 200 resets counter and cooldown state
      responseStatus = 200;
      await innerTube.getAccountInfo(session);
      expect(innerTube.consecutive403CountForTest, 0);
      expect(innerTube.currentSignedInCooldownDurationForTest, isNull);
      expect(innerTube.signedInCooldownUntilForTest, isNull);
    });

    test('ONLY HTTP 401 or responseContext.serviceTrackingParams logged_in=0 sets isAuthExpired: true', () async {
      const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_exp');

      // Case 1: HTTP 401 -> isAuthExpired == true
      final svc401 = YouTubeInnerTubeService(
        client: MockClient((_) async => http.Response('{}', 401)),
      );
      addTearDown(svc401.close);
      await expectLater(
        svc401.getAccountInfo(session),
        throwsA(
          isA<YouTubeInnerTubeException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.isAuthExpired, 'isAuthExpired', isTrue),
        ),
      );

      // Case 2: HTTP 200 with nested params [{"key":"logged_in","value":"0"}] -> isAuthExpired == true
      final secureStore = InMemoryYouTubeSecureStorage();
      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: secureStore,
      );
      await authSvc.saveSession(session);

      final svcLoggedOut = YouTubeInnerTubeService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'responseContext': {
                'serviceTrackingParams': [
                  {
                    'service': 'GFEEDBACK',
                    'params': [
                      {'key': 'logged_in', 'value': '0'},
                    ],
                  },
                ],
              },
            }),
            200,
          ),
        ),
      );
      addTearDown(svcLoggedOut.close);
      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);
      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: svcLoggedOut,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      await expectLater(
        backend.getAccountInfo(session),
        throwsA(
          isA<YouTubeInnerTubeException>()
              .having((e) => e.isAuthExpired, 'isAuthExpired', isTrue),
        ),
      );
      expect(await authSvc.loadSession(), isNull);

      // Case 3: Direct entry check & logged_in=1 does NOT trigger expiry
      expect(
        YouTubeInnerTubeService.isLoggedOutResponseContext({
          'responseContext': {
            'serviceTrackingParams': [
              {'key': 'logged_in', 'value': '0'},
            ],
          },
        }),
        isTrue,
      );
      expect(
        YouTubeInnerTubeService.isLoggedOutResponseContext({
          'responseContext': {
            'serviceTrackingParams': [
              {
                'service': 'GFEEDBACK',
                'params': [
                  {'key': 'logged_in', 'value': '1'},
                ],
              },
            ],
          },
        }),
        isFalse,
      );
    });
  });

  group('Batch 1 P0 — Dynamic clientVersion & gl=US Region Fallback', () {
    test('dynamic clientVersion fetches with SOCS=CAISAiAD, caches 24h, and falls back when offline or in FLUTTER_TEST', () async {
      var clock = DateTime.utc(2026, 12, 17, 14, 0, 0);
      var bootstrapCalls = 0;
      var failBootstrap = false;
      String? capturedCookie;
      String? capturedClientVersionInPost;

      final liveSvc = YouTubeInnerTubeService(
        client: MockClient((req) async {
          if (req.method == 'GET' && req.url.toString() == 'https://music.youtube.com') {
            bootstrapCalls++;
            capturedCookie = req.headers['Cookie'];
            if (failBootstrap) {
              return http.Response('unavailable', 503);
            }
            return http.Response(
              '<script>ytcfg.set({"INNERTUBE_CLIENT_VERSION":"1.20261217.01.00","VISITOR_DATA":"CgtMSVZFX1ZEXzE="});</script>',
              200,
            );
          }
          if (req.method == 'POST' && req.url.path.contains('/youtubei/v1/search')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            capturedClientVersionInPost =
                body['context']?['client']?['clientVersion'] as String?;
            return http.Response(jsonEncode({'contents': {}}), 200);
          }
          return http.Response('{}', 404);
        }),
        nowFn: () => clock,
        allowLiveClientConfigFetch: true,
      );
      addTearDown(liveSvc.close);

      // Live fetch populates cache and sends SOCS=CAISAiAD
      final cfg1 = await liveSvc.resolveClientConfig();
      expect(bootstrapCalls, 1);
      expect(capturedCookie, 'SOCS=CAISAiAD');
      expect(cfg1.clientVersion, '1.20261217.01.00');
      expect(cfg1.visitorData, 'CgtMSVZFX1ZEXzE=');

      // Cached for < 24h (no second GET)
      clock = clock.add(const Duration(hours: 23));
      final cfgCached = await liveSvc.resolveClientConfig();
      expect(bootstrapCalls, 1);
      expect(cfgCached.clientVersion, '1.20261217.01.00');

      // Propagated into InnerTube request body
      await liveSvc.searchPublicSongs('jazz');
      expect(capturedClientVersionInPost, '1.20261217.01.00');

      // Expired at 24h -> refetches; if offline, falls back cleanly when cache cleared
      clock = clock.add(const Duration(hours: 1));
      await liveSvc.resolveClientConfig();
      expect(bootstrapCalls, 2);

      liveSvc.resetClientConfigCacheForTest();
      failBootstrap = true;
      final cfgOffline = await liveSvc.resolveClientConfig();
      expect(cfgOffline.clientVersion, YouTubeInnerTubeService.fallbackClientVersion);

      // Default in FLUTTER_TEST skips network fetch and uses fallback version
      var testModeGets = 0;
      final defaultTestSvc = YouTubeInnerTubeService(
        client: MockClient((req) async {
          testModeGets++;
          return http.Response('', 200);
        }),
      );
      addTearDown(defaultTestSvc.close);
      final cfgTestDefault = await defaultTestSvc.resolveClientConfig();
      expect(testModeGets, 0);
      expect(
        cfgTestDefault.clientVersion,
        YouTubeInnerTubeService.fallbackClientVersion,
      );
    });

    test('YouTubeBackend retries Home and Explore with gl=US preserving hl when local region shelves are empty and remembers fallback', () async {
      final homeCalls = <({String hl, String gl})>[];
      final exploreCalls = <({String hl, String gl})>[];

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final clientCtx =
              (body['context'] as Map<String, dynamic>)['client']
                  as Map<String, dynamic>;
          final hl = clientCtx['hl'] as String;
          final gl = clientCtx['gl'] as String;
          final browseId = body['browseId'] as String?;

          if (browseId == 'FEmusic_home') {
            homeCalls.add((hl: hl, gl: gl));
            if (gl != 'US') {
              return http.Response(jsonEncode({'contents': {}}), 200);
            }
            return http.Response(
              jsonEncode(_homePageJsonWithTrack('us_home_1', 'US Home Song')),
              200,
            );
          }

          if (browseId == 'FEmusic_explore') {
            exploreCalls.add((hl: hl, gl: gl));
            if (gl != 'US') {
              return http.Response(jsonEncode({'contents': {}}), 200);
            }
            return http.Response(
              jsonEncode(_homePageJsonWithTrack('us_exp_1', 'US Explore Song')),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(innerTube.close);

      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        innerTubeService: innerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );

      // 1. Home feed: VN returns empty -> retries with US preserving hl='vi'
      final homePage = await backend.getHomeFeedPage(hl: 'vi', gl: 'VN');
      expect(homeCalls, [(hl: 'vi', gl: 'VN'), (hl: 'vi', gl: 'US')]);
      expect(homePage.shelves, hasLength(1));
      expect(backend.activeRegionFallbackGlForTest, 'US');

      // Subsequent Home call remembers 'US' directly without retrying 'VN'
      await backend.getHomeFeedPage(hl: 'vi', gl: 'VN', forceRefresh: true);
      expect(homeCalls, [
        (hl: 'vi', gl: 'VN'),
        (hl: 'vi', gl: 'US'),
        (hl: 'vi', gl: 'US'),
      ]);

      // 2. Explore feed after reset: VN empty -> retries with US preserving hl='vi'
      backend.resetRegionFallbackForTest();
      const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_exp_reg');
      final exploreSongs = await backend.getExploreFeed(
        session,
        hl: 'vi',
        gl: 'VN',
      );
      expect(exploreCalls, [(hl: 'vi', gl: 'VN'), (hl: 'vi', gl: 'US')]);
      expect(exploreSongs, hasLength(1));
      expect(exploreSongs.single.title, 'US Explore Song');
      expect(backend.activeRegionFallbackGlForTest, 'US');
    });
  });

  group('Batch 1 P0 — Stream Extraction: xtags, Auto-Dub, HLS 234 & IOS_PRODUCER', () {
    test('isOriginalAudioXtags validates real protobuf base64url xtags and rejects dubbed/invalid/null', () {
      final originalUnpadded = _encodeProtobufAcontXtags('original', stripPadding: true);
      final originalPadded = _encodeProtobufAcontXtags('original', stripPadding: false);
      final dubbed = _encodeProtobufAcontXtags('dubbed', stripPadding: true);

      expect(YouTubeMusicService.isOriginalAudioXtags(originalUnpadded), isTrue);
      expect(YouTubeMusicService.isOriginalAudioXtags(originalPadded), isTrue);
      expect(YouTubeMusicService.isOriginalAudioXtags(dubbed), isFalse);
      expect(YouTubeMusicService.isOriginalAudioXtags(null), isFalse);
      expect(YouTubeMusicService.isOriginalAudioXtags(''), isFalse);
      expect(YouTubeMusicService.isOriginalAudioXtags('   '), isFalse);
      expect(YouTubeMusicService.isOriginalAudioXtags('a'), isFalse); // length % 4 == 1
      expect(YouTubeMusicService.isOriginalAudioXtags('!!!not-base64!!!'), isFalse);
    });

    test('adaptiveFormats prioritizes original xtags over dubbed tracks, then audioIsDefault, while setting VISIONOS v1.02 headers and requiresProxy: true', () async {
      final dubbedXtags = _encodeProtobufAcontXtags('dubbed');
      final originalXtags = _encodeProtobufAcontXtags('original');
      http.Request? capturedPlayerReq;

      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VD_VOS'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            capturedPlayerReq = req;
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 251,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '500000',
                      'xtags': dubbedXtags,
                      'audioTrack': {'id': 'es.4', 'audioIsDefault': true},
                      'url': 'https://rr1---sn-a.googlevideo.com/videoplayback?itag=251&dub=1',
                    },
                    {
                      'itag': 251,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '500000',
                      'xtags': originalXtags,
                      'audioTrack': {'id': 'en.4', 'audioIsDefault': false},
                      'url': 'https://rr1---sn-a.googlevideo.com/videoplayback?itag=251&orig=1',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(svc.dispose);

      // Even with a valid session, VISIONOS stays anonymous by default
      const session = YouTubeAccountSession(cookie: 'SAPISID=should_not_send');
      final resolved = await svc.resolveAudioStream('autodub_vid', session: session);

      expect(resolved.url, contains('orig=1'));
      expect(resolved.requiresProxy, isTrue);
      expect(capturedPlayerReq, isNotNull);
      expect(capturedPlayerReq!.headers['X-YouTube-Client-Name'], '101');
      expect(capturedPlayerReq!.headers['X-YouTube-Client-Version'], '1.02');
      expect(capturedPlayerReq!.headers['Origin'], 'https://www.youtube.com');
      expect(capturedPlayerReq!.headers.containsKey('Cookie'), isFalse);
      expect(capturedPlayerReq!.headers.containsKey('Authorization'), isFalse);

      final body = jsonDecode(capturedPlayerReq!.body) as Map<String, dynamic>;
      final clientCtx = body['context']['client'] as Map<String, dynamic>;
      expect(clientCtx['clientName'], 'VISIONOS');
      expect(clientCtx['clientVersion'], '1.02');
      expect(clientCtx['osName'], 'visionOS');
      expect(clientCtx['osVersion'], '26.5.23O471');
      expect(clientCtx['deviceMake'], 'Apple');
      expect(clientCtx['deviceModel'], 'RealityDevice17,1');

      // Pure helper check: audioIsDefault fallback when no xtags original exists
      final defaultFallback = YouTubeMusicService.selectOrderedAudioFormats([
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'audioTrack': {'id': 'fr.4', 'audioIsDefault': false},
          'url': 'https://rr1.googlevideo.com/non_default',
        },
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'audioTrack': {'id': 'en.4', 'audioIsDefault': true},
          'url': 'https://rr1.googlevideo.com/default_track',
        },
      ]);
      expect(defaultFallback.first['url'], contains('default_track'));
    });

    test('HLS master m3u8 extracts GROUP-ID="234" matching YT-EXT-AUDIO-CONTENT-ID and returns requiresProxy: false', () async {
      final originalXtags = _encodeProtobufAcontXtags('original');
      const masterM3u8 = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="233",NAME="Dubbed Low",YT-EXT-AUDIO-CONTENT-ID="en.4",URI="https://manifest.googlevideo.com/audio_233.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="Spanish Dub",DEFAULT=YES,YT-EXT-AUDIO-CONTENT-ID="es.4",URI="https://manifest.googlevideo.com/audio_234_es.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",NAME="English Original",DEFAULT=NO,YT-EXT-AUDIO-CONTENT-ID="en.4",URI="https://manifest.googlevideo.com/audio_234_en_orig.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=128000,AUDIO="234"
https://manifest.googlevideo.com/video.m3u8
''';

      // Pure parser unit checks
      expect(
        YouTubeMusicService.selectOriginalHlsAudioUrl(
          masterM3u8,
          preferredAudioContentId: 'en.4',
        ),
        'https://manifest.googlevideo.com/audio_234_en_orig.m3u8',
      );
      expect(
        YouTubeMusicService.selectOriginalHlsAudioUrl(
          masterM3u8,
          preferredAudioContentId: 'missing.id',
        ),
        isNull,
      );
      // Without preferred ID -> selects DEFAULT=YES inside GROUP-ID="234"
      expect(
        YouTubeMusicService.selectOriginalHlsAudioUrl(masterM3u8),
        'https://manifest.googlevideo.com/audio_234_es.m3u8',
      );

      // End-to-end resolveAudioStream HLS fallback
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VD_HLS'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  // Metadata entries without direct progressive url trigger HLS fallback
                  'adaptiveFormats': [
                    {
                      'itag': 251,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'xtags': originalXtags,
                      'audioTrack': {'id': 'en.4', 'audioIsDefault': false},
                    },
                  ],
                  'hlsManifestUrl':
                      'https://manifest.googlevideo.com/api/manifest/hls_variant/master.m3u8',
                },
              }),
              200,
            );
          }
          if (req.url.path.contains('master.m3u8')) {
            return http.Response(masterM3u8, 200);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(svc.dispose);

      final resolved = await svc.resolveAudioStream('hls_orig_vid');
      expect(resolved.format, 'HLS');
      expect(resolved.requiresProxy, isFalse);
      expect(
        resolved.url,
        'https://manifest.googlevideo.com/audio_234_en_orig.m3u8',
      );
    });

    test('IOS_PRODUCER fallback triggers on VISIONOS UNPLAYABLE (preferring AAC + requiresProxy: true) while LOGIN_REQUIRED/AGE_CHECK_REQUIRED fail fast', () async {
      final playerClientNames = <String>[];
      http.Request? iosProducerReq;
      var explodeFallbackCalls = 0;

      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VD_KIDS'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final clientName = body['context']['client']['clientName'] as String;
            playerClientNames.add(clientName);

            if (clientName == 'VISIONOS') {
              return http.Response(
                jsonEncode({
                  'playabilityStatus': {
                    'status': 'UNPLAYABLE',
                    'reason': 'This video is unavailable on this client',
                  },
                }),
                200,
              );
            }
            if (clientName == 'IOS_PRODUCER') {
              iosProducerReq = req;
              return http.Response(
                jsonEncode({
                  'playabilityStatus': {'status': 'OK'},
                  'streamingData': {
                    'adaptiveFormats': [
                      {
                        'itag': 251,
                        'mimeType': 'audio/webm; codecs="opus"',
                        'bitrate': 160000,
                        'contentLength': '400000',
                        'url': 'https://rr2---sn-kids.googlevideo.com/videoplayback?itag=251',
                      },
                      {
                        'itag': 140,
                        'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                        'bitrate': 128000,
                        'contentLength': '320000',
                        'url': 'https://rr2---sn-kids.googlevideo.com/videoplayback?itag=140',
                      },
                    ],
                  },
                }),
                200,
              );
            }
          }
          return http.Response('{}', 404);
        }),
        fallbackManifestFetcher: (videoId, clients) async {
          explodeFallbackCalls++;
          throw StateError('youtube_explode_dart should not be called');
        },
      );
      addTearDown(svc.dispose);

      final resolved = await svc.resolveAudioStream('kids_track_1');
      expect(playerClientNames, ['VISIONOS', 'IOS_PRODUCER']);
      expect(explodeFallbackCalls, 0);
      expect(resolved.url, contains('itag=140')); // Prefers AAC 140
      expect(resolved.format, 'MP4');
      expect(resolved.requiresProxy, isTrue);

      expect(iosProducerReq, isNotNull);
      expect(iosProducerReq!.headers['X-YouTube-Client-Name'], '92');
      expect(iosProducerReq!.headers['X-YouTube-Client-Version'], '0.147.945');
      expect(
        iosProducerReq!.headers['User-Agent'],
        contains('com.google.ios.youtubeproducer/0.147.945'),
      );
      final iosBody = jsonDecode(iosProducerReq!.body) as Map<String, dynamic>;
      final iosClient = iosBody['context']['client'] as Map<String, dynamic>;
      expect(iosClient['deviceMake'], 'Apple');
      expect(iosClient['deviceModel'], 'iPhone16,2');
      expect(iosClient['osName'], 'iPhone');
      expect(iosClient['osVersion'], '18.3.2.22D82');

      // Fail-fast check: LOGIN_REQUIRED and AGE_CHECK_REQUIRED MUST NOT invoke IOS_PRODUCER
      for (final status in ['LOGIN_REQUIRED', 'AGE_CHECK_REQUIRED']) {
        final clientsSeen = <String>[];
        final failFastSvc = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/youtubei/v1/visitor_id')) {
              return http.Response(
                jsonEncode({'responseContext': {'visitorData': 'VD_FF'}}),
                200,
              );
            }
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            clientsSeen.add(body['context']['client']['clientName'] as String);
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': status, 'reason': 'Restricted'},
              }),
              200,
            );
          }),
        );
        addTearDown(failFastSvc.dispose);

        await expectLater(
          failFastSvc.resolveAudioStream('ff_$status'),
          throwsA(isA<YouTubeStreamException>()),
        );
        expect(clientsSeen, ['VISIONOS']);
      }
    });
  });

  group('Batch 1 P0 — Proxy 64 KB First Chunk, computeSecondHostUrl & Live CDN Failover', () {
    test('computeSecondHostUrl handles query params, %2C/%2c, /mn/ path segments, non-googlevideo, and already-on-second-host', () {
      // 1. Standard query params
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr1---sn-aaa-bbb.googlevideo.com/videoplayback?mn=sn-aaa-bbb,sn-ccc-ddd&fvip=5&itag=251',
        ),
        'https://rr5---sn-ccc-ddd.googlevideo.com/videoplayback?mn=sn-aaa-bbb,sn-ccc-ddd&fvip=5&itag=251',
      );

      // 2. Percent-encoded %2C and %2c in query param
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr2---sn-first.googlevideo.com/videoplayback?mn=sn-first%2Csn-second-99&fvip=3',
        ),
        'https://rr3---sn-second-99.googlevideo.com/videoplayback?mn=sn-first%2Csn-second-99&fvip=3',
      );
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr2---sn-first.googlevideo.com/videoplayback?mn=sn-first%2csn-lower-1&fvip=4',
        ),
        'https://rr4---sn-lower-1.googlevideo.com/videoplayback?mn=sn-first%2Csn-lower-1&fvip=4',
      );

      // 3. Path-encoded /mn/<v>/ and /fvip/<v>/
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr1---sn-path1.googlevideo.com/videoplayback/mn/sn-path1,sn-path2-xyz/fvip/7/itag/140',
        ),
        'https://rr7---sn-path2-xyz.googlevideo.com/videoplayback/mn/sn-path1,sn-path2-xyz/fvip/7/itag/140',
      );

      // 4. Non-googlevideo host -> null
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://cdn.example.com/videoplayback?mn=sn-a,sn-b&fvip=2',
        ),
        isNull,
      );

      // 5. Already on second host -> null
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr5---sn-ccc-ddd.googlevideo.com/videoplayback?mn=sn-aaa-bbb,sn-ccc-ddd&fvip=5',
        ),
        isNull,
      );

      // 6. Malformed cluster / non-numeric fvip / missing second mn element -> null
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr1---sn-a.googlevideo.com/videoplayback?mn=sn-a,badcluster&fvip=5',
        ),
        isNull,
      );
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr1---sn-a.googlevideo.com/videoplayback?mn=sn-a,sn-b&fvip=abc',
        ),
        isNull,
      );
      expect(
        YouTubeStreamProxy.computeSecondHostUrl(
          'https://rr1---sn-a.googlevideo.com/videoplayback?mn=sn-onlyone&fvip=5',
        ),
        isNull,
      );
    });

    test('YouTubeStreamProxy fetches firstChunkSizeBytes (64 KB) on byte-0 requests and full chunkSizeBytes afterwards', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        const totalSize = 200 * 1024; // 200 KB
        final payload = List<int>.generate(totalSize, (i) => i % 251);
        final seenRanges = <String>[];

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final range = req.headers.value(HttpHeaders.rangeHeader)!;
          seenRanges.add(range);
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]).clamp(0, payload.length - 1);

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${end - start + 1}',
          );
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          chunkSizeBytes: 128 * 1024,
          firstChunkSizeBytes: 64 * 1024,
        );
        final client = HttpClient();
        try {
          final uri = await proxy.registerStream(
            key: 'first_chunk_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/videoplayback',
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
              requiresProxy: true,
            ),
          );

          final req = await client.getUrl(uri);
          final res = await req.close();
          expect(res.statusCode, HttpStatus.ok);
          final bytes = await res.expand((c) => c).toList();
          expect(bytes.length, payload.length);
          expect(bytes, payload);

          // First chunk from byte 0 MUST be 64 KB (0..65535); second chunk uses full 128 KB (65536..196607); tail is remainder
          expect(seenRanges, [
            'bytes=0-65535',
            'bytes=65536-196607',
            'bytes=196608-204799',
          ]);
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('YouTubeStreamProxy automatically fails over to secondary CDN host when primary host stalls or returns 503', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(16 * 1024, (i) => (i * 13) % 251);
        var primaryHits = 0;
        var secondaryHits = 0;

        // Primary server stalls indefinitely on first test, returns 503 on second
        var stallPrimary = true;
        final openStalledResponses = <HttpResponse>[];
        final primaryServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        primaryServer.listen((HttpRequest req) async {
          primaryHits++;
          if (stallPrimary) {
            // Never close response -> triggers upstreamRequestTimeout
            openStalledResponses.add(req.response);
            return;
          }
          req.response.statusCode = HttpStatus.serviceUnavailable;
          await req.response.close();
        });

        final secondaryServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        secondaryServer.listen((HttpRequest req) async {
          secondaryHits++;
          final range = req.headers.value(HttpHeaders.rangeHeader)!;
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]).clamp(0, payload.length - 1);

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${payload.length}',
          );
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${end - start + 1}',
          );
          req.response.add(payload.sublist(start, end + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          chunkSizeBytes: 8 * 1024,
          firstChunkSizeBytes: 8 * 1024,
          upstreamRequestTimeout: const Duration(milliseconds: 120),
          retryBaseDelay: const Duration(milliseconds: 5),
          upstreamUriMapper: (uri) {
            if (uri.host == 'rr1---sn-primary.googlevideo.com') {
              return uri.replace(
                scheme: 'http',
                host: '127.0.0.1',
                port: primaryServer.port,
              );
            }
            if (uri.host == 'rr5---sn-backup.googlevideo.com') {
              return uri.replace(
                scheme: 'http',
                host: '127.0.0.1',
                port: secondaryServer.port,
              );
            }
            return uri;
          },
        );
        final client = HttpClient();
        try {
          const primaryCdnUrl =
              'https://rr1---sn-primary.googlevideo.com/videoplayback?mn=sn-primary,sn-backup&fvip=5&itag=251';

          // Case 1: Primary stalls past upstreamRequestTimeout -> fails over to secondary host
          final uri1 = await proxy.registerStream(
            key: 'failover_stall_vid',
            stream: ResolvedAudioStream(
              url: primaryCdnUrl,
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
              requiresProxy: true,
            ),
          );
          final req1 = await client.getUrl(uri1);
          final res1 = await req1.close();
          expect(res1.statusCode, HttpStatus.ok);
          final bytes1 = await res1.expand((c) => c).toList();
          expect(bytes1, payload);
          expect(primaryHits, greaterThanOrEqualTo(1));
          expect(secondaryHits, greaterThanOrEqualTo(2)); // 2x 8KB chunks served from secondary

          // Case 2: Primary returns HTTP 503 -> fails over to secondary host immediately
          stallPrimary = false;
          final prevPrimary = primaryHits;
          final prevSecondary = secondaryHits;
          final uri2 = await proxy.registerStream(
            key: 'failover_503_vid',
            stream: ResolvedAudioStream(
              url: primaryCdnUrl,
              format: 'WEBM',
              bitrateKbps: 160,
              contentLength: payload.length,
              requiresProxy: true,
            ),
          );
          final req2 = await client.getUrl(uri2);
          final res2 = await req2.close();
          expect(res2.statusCode, HttpStatus.ok);
          final bytes2 = await res2.expand((c) => c).toList();
          expect(bytes2, payload);
          expect(primaryHits, prevPrimary + 1);
          expect(secondaryHits, prevSecondary + 2);
        } finally {
          for (final r in openStalledResponses) {
            try {
              await r.close();
            } catch (_) {}
          }
          client.close(force: true);
          await proxy.close();
          await primaryServer.close(force: true);
          await secondaryServer.close(force: true);
        }
      }, _RealHttpOverrides());
    });
  });
}
