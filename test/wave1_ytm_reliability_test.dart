import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> validPlayerJson({
    String url = 'https://rr1.googlevideo.com/videoplayback?itag=251',
    String mimeType = 'audio/webm; codecs="opus"',
    int bitrate = 160000,
  }) {
    return {
      'playabilityStatus': {'status': 'OK'},
      'streamingData': {
        'adaptiveFormats': [
          {
            'mimeType': mimeType,
            'bitrate': bitrate,
            'contentLength': '123456',
            'url': url,
          },
        ],
      },
    };
  }

  group('Wave 1 YTM-07 — Authenticated & Locale-Aware Stream Resolution', () {
    test('decouples VISIONOS from user auth by default and forwards auth headers only when opted in without leaking auth into ResolvedAudioStream.headers', () async {
      final anonRequests = <http.Request>[];
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=test_sapisid_secret; SID=test_sid_secret; LOGIN_INFO=login_secret',
        visitorData: 'CgtWX1ZJU0lUT1JfMQ==',
        dataSyncId: '1084756192||0',
      );

      final anonSvc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          anonRequests.add(req);
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'ANON_VD_DEFAULT'},
              }),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            return http.Response(jsonEncode(validPlayerJson()), 200);
          }
          return http.Response('{}', 404);
        }),
        localeNameProvider: () => 'vi_VN',
      );
      addTearDown(anonSvc.dispose);

      // Default call decouples user session from VISIONOS stream extraction
      final anonResolved = await anonSvc.resolveAudioStream(
        'auth_vid_anon_default',
        session: session,
      );
      final anonPlayerReq = anonRequests
          .where((r) => r.url.path.contains('/youtubei/v1/player'))
          .single;
      expect(anonPlayerReq.headers.containsKey('Cookie'), isFalse);
      expect(anonPlayerReq.headers.containsKey('Authorization'), isFalse);
      expect(anonPlayerReq.headers.containsKey('X-Goog-PageId'), isFalse);
      expect(anonResolved.requiresProxy, isTrue);

      // Explicit opt-in (useAuthHeaders: true) forwards auth headers for Brand channel
      final capturedRequests = <http.Request>[];
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          capturedRequests.add(req);
          if (req.url.path.contains('/youtubei/v1/player')) {
            return http.Response(jsonEncode(validPlayerJson()), 200);
          }
          return http.Response('{}', 404);
        }),
        localeNameProvider: () => 'vi_VN',
      );
      addTearDown(svc.dispose);

      final resolved = await svc.resolveAudioStream(
        'auth_vid_1',
        session: session,
        useAuthHeaders: true,
      );

      expect(capturedRequests.length, 1);
      final req = capturedRequests.single;
      expect(req.headers['Cookie'], contains('SAPISID=test_sapisid_secret'));
      expect(req.headers['Authorization'], startsWith('SAPISIDHASH '));
      expect(req.headers['Origin'], 'https://www.youtube.com');
      expect(req.headers['Referer'], 'https://www.youtube.com/');
      expect(req.headers['X-Goog-Visitor-Id'], 'CgtWX1ZJU0lUT1JfMQ==');
      expect(req.headers['X-Goog-PageId'], '1084756192');

      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final clientCtx =
          (body['context'] as Map<String, dynamic>)['client']
              as Map<String, dynamic>;
      expect(clientCtx['hl'], 'vi');
      expect(clientCtx['gl'], 'VN');
      expect(clientCtx['visitorData'], 'CgtWX1ZJU0lUT1JfMQ==');

      // Ensure auth secrets never leak into returned stream headers
      expect(resolved.headers.containsKey('Cookie'), isFalse);
      expect(resolved.headers.containsKey('Authorization'), isFalse);
      expect(resolved.headers.containsKey('X-Goog-Visitor-Id'), isFalse);
      expect(resolved.headers.containsKey('X-Goog-PageId'), isFalse);
      expect(resolved.format, 'WEBM');
      expect(resolved.bitrateKbps, 160);
      expect(resolved.requiresProxy, isTrue);
    });

    test('falls back cleanly to anonymous resolution if authenticated player call returns HTTP 401', () async {
      var authCalls = 0;
      var anonCalls = 0;
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=expired_sapisid_secret; SID=expired_sid',
        visitorData: 'VD_FALLBACK',
      );

      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'ANON_VD_1'},
              }),
              200,
            );
          }
          if (req.headers.containsKey('Authorization')) {
            authCalls++;
            return http.Response('{"error":{"code":401}}', 401);
          }
          anonCalls++;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final clientCtx =
              (body['context'] as Map<String, dynamic>)['client']
                  as Map<String, dynamic>;
          expect(clientCtx['hl'], 'en');
          expect(clientCtx['gl'], 'GB');
          return http.Response(jsonEncode(validPlayerJson()), 200);
        }),
        localeNameProvider: () => 'en-GB',
      );
      addTearDown(svc.dispose);

      final resolved = await svc.resolveAudioStream(
        'auth_fallback_vid',
        session: session,
        useAuthHeaders: true,
      );

      expect(authCalls, 1);
      expect(anonCalls, 1);
      expect(resolved.url, contains('itag=251'));
      expect(resolved.headers.containsKey('Cookie'), isFalse);
    });
  });

  group('Wave 1 YTM-08 — Playability Fail-Fast, Timeout & HTTP 429 Backoff', () {
    test('fails fast without invoking fallback clients for UNPLAYABLE, LOGIN_REQUIRED, AGE_CHECK_REQUIRED, and LIVE_STREAM_OFFLINE', () async {
      final cases = <({String status, String reason, YouTubePlayabilityError expected})>[
        (
          status: 'UNPLAYABLE',
          reason: 'This video is unavailable in your country.',
          expected: YouTubePlayabilityError.unplayable,
        ),
        (
          status: 'LOGIN_REQUIRED',
          reason: 'Sign in to confirm your age',
          expected: YouTubePlayabilityError.ageRestricted,
        ),
        (
          status: 'LOGIN_REQUIRED',
          reason: 'This is a private track.',
          expected: YouTubePlayabilityError.loginRequired,
        ),
        (
          status: 'AGE_CHECK_REQUIRED',
          reason: 'Age verification required',
          expected: YouTubePlayabilityError.ageRestricted,
        ),
        (
          status: 'LIVE_STREAM_OFFLINE',
          reason: 'Premieres in 2 hours',
          expected: YouTubePlayabilityError.liveStreamOffline,
        ),
      ];

      for (final tc in cases) {
        var fallbackInvoked = 0;
        final svc = YouTubeMusicService.forTesting(
          httpClient: MockClient((req) async {
            if (req.url.path.contains('/youtubei/v1/visitor_id')) {
              return http.Response(
                jsonEncode({
                  'responseContext': {'visitorData': 'VD_FF'},
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'playabilityStatus': {
                  'status': tc.status,
                  'reason': tc.reason,
                },
              }),
              200,
            );
          }),
          fallbackManifestFetcher: (videoId, clients) async {
            fallbackInvoked++;
            throw StateError('Fallback should not run for fail-fast status ${tc.status}');
          },
        );

        await expectLater(
          svc.resolveAudioStream('vid_${tc.status}_${tc.expected.name}'),
          throwsA(
            isA<YouTubeStreamException>()
                .having((e) => e.type, 'type', tc.expected)
                .having((e) => e.isFailFast, 'isFailFast', isTrue),
          ),
        );
        expect(fallbackInvoked, 0);
        svc.dispose();
      }
    });

    test('applies Retry-After and exponential backoff + jitter on HTTP 429/503 and fails fast when 429 exhausts retries', () async {
      final recordedDelays = <Duration>[];
      var playerAttempts = 0;
      var fallbackInvoked = 0;

      // Case 1: 429 with Retry-After -> succeeds on 2nd retry; 503 uses exp backoff + jitter
      final svcRecover = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'VD_RETRY'},
              }),
              200,
            );
          }
          playerAttempts++;
          if (playerAttempts == 1) {
            return http.Response('rate limited', 429, headers: {'retry-after': '2'});
          }
          if (playerAttempts == 2) {
            return http.Response('upstream busy', 503);
          }
          return http.Response(jsonEncode(validPlayerJson()), 200);
        }),
        delayFn: (d) async => recordedDelays.add(d),
        jitterFn: () => 0.5, // attempt=1 => 400*2 + 0.5*200 = 900ms
      );

      final stream = await svcRecover.resolveAudioStream('retry_vid');
      expect(stream.bitrateKbps, 160);
      expect(playerAttempts, 3);
      expect(recordedDelays, [
        const Duration(seconds: 2),
        const Duration(milliseconds: 900),
      ]);
      svcRecover.dispose();

      // Case 2: Exhausted 429 fails fast with rateLimited without hitting fallback loop
      final exhaustedDelays = <Duration>[];
      final svcExhausted = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'VD_429'},
              }),
              200,
            );
          }
          return http.Response('rate limited', 429);
        }),
        delayFn: (d) async => exhaustedDelays.add(d),
        jitterFn: () => 0.0,
        fallbackManifestFetcher: (videoId, clients) async {
          fallbackInvoked++;
          throw StateError('Should not hammer fallback clients after HTTP 429 exhaustion');
        },
      );

      await expectLater(
        svcExhausted.resolveAudioStream('rate_limited_vid'),
        throwsA(
          isA<YouTubeStreamException>()
              .having((e) => e.type, 'type', YouTubePlayabilityError.rateLimited)
              .having((e) => e.statusCode, 'statusCode', 429),
        ),
      );
      expect(exhaustedDelays, [
        const Duration(milliseconds: 400),
        const Duration(milliseconds: 800),
      ]);
      expect(fallbackInvoked, 0);
      svcExhausted.dispose();
    });

    test('aborts stalled youtube_explode_dart fallback clients via per-client timeout', () async {
      var fallbackCalls = 0;
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/visitor_id')) {
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'VD_TIMEOUT'},
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
        fallbackClientTimeout: const Duration(milliseconds: 30),
        fallbackManifestFetcher: (videoId, clients) async {
          fallbackCalls++;
          await Completer<void>().future; // Stall indefinitely
          throw UnimplementedError();
        },
      );
      addTearDown(svc.dispose);

      await expectLater(
        svc.resolveAudioStream('stalled_fallback_vid'),
        throwsA(
          isA<YouTubeStreamException>().having(
            (e) => e.type,
            'type',
            YouTubePlayabilityError.timeout,
          ),
        ),
      );
      expect(fallbackCalls, 5);
    });
  });

  group('Wave 1 YTM-11, YTM-12, YTM-13 — Proxy Security, Backpressure, Retry & Coalescing', () {
    test('YouTubeStreamProxy rejects unauthorized loopback requests missing or mismatching ephemeral token', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final proxy = YouTubeStreamProxy();
        final client = HttpClient();
        try {
          final validUri = await proxy.registerStream(
            key: 'auth_check_vid',
            stream: const ResolvedAudioStream(
              url: 'https://example.com/audio.mp4',
              format: 'MP4',
              bitrateKbps: 128,
              contentLength: 1000,
            ),
          );

          final noTokenUri = validUri.replace(queryParameters: {'v': '1'});
          final req1 = await client.getUrl(noTokenUri);
          final res1 = await req1.close();
          expect(res1.statusCode, HttpStatus.forbidden);
          await res1.drain<void>();

          final badTokenUri = validUri.replace(
            queryParameters: {'v': '1', 'token': 'invalid_token_value'},
          );
          final req2 = await client.getUrl(badTokenUri);
          final res2 = await req2.close();
          expect(res2.statusCode, HttpStatus.forbidden);
          await res2.drain<void>();
        } finally {
          client.close(force: true);
          await proxy.close();
        }
      }, _RealHttpOverrides());
    });

    test('YouTubeStreamProxy enforces backpressure for paused/slow consumer and cleans up on early cancel', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(64 * 1024, (i) => i % 251);
        final upstreamDone = Completer<void>();

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final range = req.headers.value(HttpHeaders.rangeHeader) ?? 'bytes=0-1023';
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final rawEnd = int.parse(parts[1]);
          final safeEnd = rawEnd >= payload.length ? payload.length - 1 : rawEnd;

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$safeEnd/${payload.length}',
          );
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${safeEnd - start + 1}',
          );
          req.response.add(payload.sublist(start, safeEnd + 1));
          await req.response.close();
          if (!upstreamDone.isCompleted) upstreamDone.complete();
        });

        final proxy = YouTubeStreamProxy(chunkSizeBytes: 16 * 1024);
        final client = HttpClient();
        try {
          final uri = await proxy.registerStream(
            key: 'bp_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/videoplayback',
              format: 'MP4',
              bitrateKbps: 128,
              contentLength: payload.length,
            ),
          );

          // 1. Slow consumer pauses & resumes reading chunks cleanly
          final slowReq = await client.getUrl(uri);
          final slowRes = await slowReq.close();
          expect(slowRes.statusCode, HttpStatus.ok);

          final received = <int>[];
          final readDone = Completer<void>();
          late StreamSubscription<List<int>> sub;
          sub = slowRes.listen(
            (chunk) {
              received.addAll(chunk);
              sub.pause(Future<void>.delayed(const Duration(milliseconds: 10)));
            },
            onDone: readDone.complete,
            onError: readDone.completeError,
          );
          await readDone.future;
          expect(received, payload);

          // 2. Client cancels early without hanging or crashing proxy
          final cancelReq = await client.getUrl(uri);
          final cancelRes = await cancelReq.close();
          final cancelSub = cancelRes.listen((_) {});
          await cancelSub.cancel();
          // Confirm proxy continues serving subsequent requests cleanly
          final followReq = await client.getUrl(uri);
          final followRes = await followReq.close();
          expect(followRes.statusCode, HttpStatus.ok);
          await followRes.drain<void>();
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('YouTubeStreamProxy retries transient 503 upstream failure and refreshes expired 403 URL via onRefreshStream', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(2048, (i) => (i * 7) % 253);
        var mode = 'transient_503';
        var attemptsOnOldUrl = 0;
        var refreshCalls = 0;

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          final range = req.headers.value(HttpHeaders.rangeHeader)!;
          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final safeEnd = int.parse(parts[1]).clamp(0, payload.length - 1);

          if (req.uri.path == '/expired') {
            attemptsOnOldUrl++;
            if (mode == 'transient_503' && attemptsOnOldUrl == 1) {
              req.response.statusCode = HttpStatus.serviceUnavailable;
              await req.response.close();
              return;
            }
            if (mode == 'expired_403') {
              req.response.statusCode = HttpStatus.forbidden;
              await req.response.close();
              return;
            }
          }

          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$safeEnd/${payload.length}',
          );
          req.response.headers.set(
            HttpHeaders.contentLengthHeader,
            '${safeEnd - start + 1}',
          );
          req.response.add(payload.sublist(start, safeEnd + 1));
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          chunkSizeBytes: 1024,
          maxChunkRetries: 2,
          retryBaseDelay: const Duration(milliseconds: 5),
        );
        final client = HttpClient();
        try {
          final uri = await proxy.registerStream(
            key: 'retry_refresh_vid',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/expired',
              format: 'MP4',
              bitrateKbps: 128,
              contentLength: payload.length,
            ),
            onRefreshStream: (key) async {
              refreshCalls++;
              return ResolvedAudioStream(
                url: 'http://127.0.0.1:${upstream.port}/fresh',
                format: 'MP4',
                bitrateKbps: 128,
                contentLength: payload.length,
              );
            },
          );

          // 1. Transient 503 recovers cleanly within retry budget
          final req1 = await client.getUrl(uri);
          final res1 = await req1.close();
          expect(res1.statusCode, HttpStatus.ok);
          final bytes1 = await res1.expand((c) => c).toList();
          expect(bytes1, payload);

          // 2. Expired 403 triggers single onRefreshStream and completes range
          mode = 'expired_403';
          final req2 = await client.getUrl(uri);
          final res2 = await req2.close();
          expect(res2.statusCode, HttpStatus.ok);
          final bytes2 = await res2.expand((c) => c).toList();
          expect(bytes2, payload);
          expect(refreshCalls, 1);
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('YouTubeBackend short-circuits when offline and coalesces concurrent identical search/related calls', () async {
      var isOnline = false;
      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);

      final backend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        musicService: musicSvc,
        connectivityChecker: () async => isOnline,
      );

      // 1. Offline short-circuit raises SocketException immediately
      await expectLater(
        backend.searchTracks('lofi beats'),
        throwsA(isA<SocketException>()),
      );
      await expectLater(
        backend.resolveStream('offline_vid'),
        throwsA(isA<SocketException>()),
      );

      // 2. Online concurrent identical resolveStream calls coalesce
      isOnline = true;
      var resolverCalls = 0;
      backend.streamResolverOverride = (videoId, {quality = StreamQuality.high}) async {
        resolverCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 25));
        return ResolvedAudioStream(
          url: 'https://example.com/$videoId.m4a',
          format: 'MP4',
          bitrateKbps: 128,
        );
      };

      final results = await Future.wait([
        backend.resolveStream('coalesce_vid'),
        backend.resolveStream('coalesce_vid'),
        backend.resolveStream('coalesce_vid'),
      ]);
      expect(results.length, 3);
      expect(resolverCalls, 1);

      // 3. Concurrent identical getPersonalizedHome calls coalesce into 1 HTTP call
      var innerTubeCalls = 0;
      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          innerTubeCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 25));
          return http.Response(
            jsonEncode({'contents': {}}),
            200,
          );
        }),
      );
      addTearDown(innerTube.close);
      final coalesceBackend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        innerTubeService: innerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
      );
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=coalesce_sapi; SID=coalesce_sid',
      );
      await Future.wait([
        coalesceBackend.getPersonalizedHome(session),
        coalesceBackend.getPersonalizedHome(session),
        coalesceBackend.getPersonalizedHome(session),
      ]);
      expect(innerTubeCalls, 1);
    });

    test('searchPublicSongs parses anonymous WEB_REMIX search and serves YouTubeBackend.searchTracks without auth', () async {
      var requests = 0;
      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          requests++;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['context']?['client']?['clientName'], equals('WEB_REMIX'));
          expect(body['query'], equals('piano'));
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'contents': {
                'tabbedSearchResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicShelfRenderer': {
                                  'contents': [
                                    {
                                      'musicResponsiveListItemRenderer': {
                                        'playlistItemData': {
                                          'videoId': 'm1MYLge2zqc',
                                        },
                                        'flexColumns': [
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Relaxing Piano'}
                                                ]
                                              }
                                            }
                                          },
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Studio Keys'},
                                                  {'text': ' • '},
                                                  {'text': '3:45'}
                                                ]
                                              }
                                            }
                                          }
                                        ]
                                      }
                                    }
                                  ]
                                }
                              }
                            ]
                          }
                        }
                      }
                    }
                  ]
                }
              }
            })),
            200,
          );
        }),
      );
      addTearDown(innerTube.close);

      final musicSvc = YouTubeMusicService.forTesting();
      addTearDown(musicSvc.dispose);
      String? resolvedVideoId;
      final backend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        innerTubeService: innerTube,
        musicService: musicSvc,
        connectivityChecker: () async => true,
        streamResolverOverride: (
          videoId, {
          StreamQuality quality = StreamQuality.high,
        }) async {
          resolvedVideoId = videoId;
          return const ResolvedAudioStream(
            url: 'https://rr1.googlevideo.com/videoplayback?id=m1MYLge2zqc',
            format: 'WEBM',
            bitrateKbps: 160,
          );
        },
      );

      final songs = await backend.searchTracks('piano', limit: 10);
      expect(requests, equals(1));
      expect(songs, hasLength(1));
      expect(songs.first.id, equals('ytm_m1MYLge2zqc'));
      expect(songs.first.filePath, equals('ytm://m1MYLge2zqc'));
      expect(songs.first.title, equals('Relaxing Piano'));
      expect(songs.first.artist, equals('Studio Keys'));
      expect(songs.first.duration, equals(225000));

      final extractedId =
          YouTubeMusicService.extractVideoId(songs.first.filePath);
      expect(extractedId, equals('m1MYLge2zqc'));
      final stream = await backend.resolveStream(extractedId!);
      expect(resolvedVideoId, equals('m1MYLge2zqc'));
      expect(
        stream.url,
        equals('https://rr1.googlevideo.com/videoplayback?id=m1MYLge2zqc'),
      );
    });

    test('parseHomeFeedPage extracts mood chips, straplines, 4-row quick picks, carousels, and continuation visitorData', () async {
      final homeJson = {
        'responseContext': {'visitorData': 'CgtWTl9WSVNJVE9S'},
        'contents': {
          'singleColumnBrowseResultsRenderer': {
            'tabs': [
              {
                'tabRenderer': {
                  'content': {
                    'sectionListRenderer': {
                      'continuations': [
                        {
                          'nextContinuationData': {
                            'continuation': '4qmFsgHomePage2Token',
                          }
                        }
                      ],
                      'contents': [
                        {
                          'chipCloudRenderer': {
                            'chips': [
                              {
                                'chipCloudChipRenderer': {
                                  'text': {
                                    'runs': [
                                      {'text': 'Nạp năng lượng'}
                                    ]
                                  },
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'FEmusic_home',
                                      'params': 'ggM8Energize'
                                    }
                                  },
                                  'isSelected': false,
                                }
                              },
                              {
                                'chipCloudChipRenderer': {
                                  'text': {
                                    'runs': [
                                      {'text': 'Thư giãn'}
                                    ]
                                  },
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'FEmusic_home',
                                      'params': 'ggM8Relax'
                                    }
                                  },
                                  'isSelected': true,
                                }
                              },
                            ]
                          }
                        },
                        {
                          'musicCarouselShelfRenderer': {
                            'numItemsPerColumn': 4,
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'title': {
                                  'runs': [
                                    {'text': 'Tuyển tập bài hát'}
                                  ]
                                }
                              }
                            },
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {'videoId': 'jq--He8OEgA'},
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer': {
                                        'text': {
                                          'runs': [
                                            {'text': 'Không Môn Đăng Hộ Đối'}
                                          ]
                                        }
                                      }
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer': {
                                        'text': {
                                          'runs': [
                                            {'text': 'Nguyễn Vĩ'},
                                            {'text': ' • '},
                                            {'text': '16 Tr lượt phát'}
                                          ]
                                        }
                                      }
                                    }
                                  ],
                                  'thumbnail': {
                                    'musicThumbnailRenderer': {
                                      'thumbnail': {
                                        'thumbnails': [
                                          {'url': 'https://lh3.googleusercontent.com/t1'}
                                        ]
                                      }
                                    }
                                  }
                                }
                              }
                            ]
                          }
                        },
                        {
                          'musicCarouselShelfRenderer': {
                            'header': {
                              'musicCarouselShelfBasicHeaderRenderer': {
                                'strapline': {
                                  'runs': [
                                    {'text': 'TOP TUNES RIGHT NOW'}
                                  ]
                                },
                                'title': {
                                  'runs': [
                                    {'text': "Today's Hits"}
                                  ]
                                }
                              }
                            },
                            'contents': [
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': 'K-HITLIST'}
                                    ]
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'IVE'},
                                      {'text': ', '},
                                      {'text': 'aespa'}
                                    ]
                                  },
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'VLRDCLAK5uy_khitlist',
                                      'browseEndpointContextSupportedConfigs': {
                                        'browseEndpointContextMusicConfig': {
                                          'pageType': 'MUSIC_PAGE_TYPE_PLAYLIST'
                                        }
                                      }
                                    }
                                  },
                                  'thumbnailRenderer': {
                                    'musicThumbnailRenderer': {
                                      'thumbnail': {
                                        'thumbnails': [
                                          {'url': 'https://lh3.googleusercontent.com/pl1'}
                                        ]
                                      }
                                    }
                                  }
                                }
                              },
                              {
                                'musicTwoRowItemRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': 'Grand Theft Auto VI'}
                                    ]
                                  },
                                  'subtitle': {
                                    'runs': [
                                      {'text': 'Đĩa nhạc'},
                                      {'text': ' • '},
                                      {'text': 'Justice'}
                                    ]
                                  },
                                  'navigationEndpoint': {
                                    'browseEndpoint': {
                                      'browseId': 'MPREb_gta6',
                                      'browseEndpointContextSupportedConfigs': {
                                        'browseEndpointContextMusicConfig': {
                                          'pageType': 'MUSIC_PAGE_TYPE_ALBUM'
                                        }
                                      }
                                    }
                                  }
                                }
                              }
                            ]
                          }
                        }
                      ]
                    }
                  }
                }
              }
            ]
          }
        }
      };

      final page = YouTubeInnerTubeService.parseHomeFeedPage(homeJson);
      expect(page.visitorData, equals('CgtWTl9WSVNJVE9S'));
      expect(page.continuationToken, equals('4qmFsgHomePage2Token'));
      expect(page.chips, hasLength(2));
      expect(page.chips[0].title, equals('Nạp năng lượng'));
      expect(page.chips[0].params, equals('ggM8Energize'));
      expect(page.chips[1].isSelected, isTrue);

      expect(page.shelves, hasLength(2));
      final quickPicks = page.shelves[0];
      expect(quickPicks.layout, equals(YtmHomeShelfLayout.quickPicksColumns));
      expect(quickPicks.numItemsPerColumn, equals(4));
      expect(quickPicks.items.single.type, equals(YtmHomeItemType.song));
      expect(quickPicks.items.single.subtitle, equals('Nguyễn Vĩ'));

      final hits = page.shelves[1];
      expect(hits.strapline, equals('TOP TUNES RIGHT NOW'));
      expect(hits.title, equals("Today's Hits"));
      expect(hits.layout, equals(YtmHomeShelfLayout.cardCarousel));
      expect(hits.items, hasLength(2));
      expect(hits.items[0].type, equals(YtmHomeItemType.playlist));
      expect(hits.items[0].browseId, equals('VLRDCLAK5uy_khitlist'));
      expect(hits.items[0].subtitle, equals('IVE, aespa'));
      expect(hits.items[1].type, equals(YtmHomeItemType.album));
      expect(hits.items[1].subtitle, equals('Justice'));
    });

    test('parseHomeFeedPage handles string-encoded numItemsPerColumn from live InnerTube', () {
      final homeJson = <String, dynamic>{
        'contents': {
          'musicCarouselShelfRenderer': {
            'numItemsPerColumn': '4',
            'header': {
              'musicCarouselShelfBasicHeaderRenderer': {
                'title': {
                  'runs': [
                    {'text': 'Quick picks'}
                  ]
                }
              }
            },
            'contents': [
              {
                'musicResponsiveListItemRenderer': {
                  'playlistItemData': {'videoId': 'dQw4w9WgXcQ'},
                  'flexColumns': [
                    {
                      'musicResponsiveListItemFlexColumnRenderer': {
                        'text': {
                          'runs': [
                            {'text': 'Song A'}
                          ]
                        }
                      }
                    },
                    {
                      'musicResponsiveListItemFlexColumnRenderer': {
                        'text': {
                          'runs': [
                            {'text': 'Artist A'}
                          ]
                        }
                      }
                    }
                  ]
                }
              }
            ]
          }
        }
      };

      final page = YouTubeInnerTubeService.parseHomeFeedPage(homeJson);
      expect(page.shelves, hasLength(1));
      expect(page.shelves.single.layout, equals(YtmHomeShelfLayout.quickPicksColumns));
      expect(page.shelves.single.numItemsPerColumn, equals(4));
    });

    test('getPublicOrAuthPlaylistTracks fetches public album tracks with header artwork fallback when unsigned', () async {
      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['browseId'], equals('MPREb_album01'));
          expect(req.headers.containsKey('Authorization'), isFalse);
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'header': {
                'musicResponsiveHeaderRenderer': {
                  'thumbnail': {
                    'musicThumbnailRenderer': {
                      'thumbnail': {
                        'thumbnails': [
                          {'url': 'https://lh3.googleusercontent.com/album_cover'}
                        ]
                      }
                    }
                  }
                }
              },
              'contents': {
                'twoColumnBrowseResultsRenderer': {
                  'secondaryContents': {
                    'sectionListRenderer': {
                      'contents': [
                        {
                          'musicShelfRenderer': {
                            'contents': [
                              {
                                'musicResponsiveListItemRenderer': {
                                  'playlistItemData': {'videoId': 'm1MYLge2zqc'},
                                  'flexColumns': [
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer': {
                                        'text': {
                                          'runs': [
                                            {'text': 'Album Track One'}
                                          ]
                                        }
                                      }
                                    },
                                    {
                                      'musicResponsiveListItemFlexColumnRenderer': {
                                        'text': {
                                          'runs': [
                                            {'text': 'Justice'},
                                            {'text': ' • '},
                                            {'text': '4:10'}
                                          ]
                                        }
                                      }
                                    }
                                  ]
                                }
                              }
                            ]
                          }
                        }
                      ]
                    }
                  }
                }
              }
            })),
            200,
          );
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

      final songs = await backend.getPublicOrAuthPlaylistTracks(
        browseId: 'MPREb_album01',
        playlistTitle: 'GTA VI Score',
      );
      expect(songs, hasLength(1));
      expect(songs.first.title, equals('Album Track One'));
      expect(songs.first.artist, equals('Justice'));
      expect(
        songs.first.artworkPath,
        equals('https://lh3.googleusercontent.com/album_cover'),
      );
    });
  });
}
