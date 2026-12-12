import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'helpers/just_audio_test_mock.dart';

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => {
        'cookie': 'SAPISID=web_sap; SID=web_sid',
        'visitorData': 'VIS_1',
        'authUser': '2',
      };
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
      fileSize: 4000000,
      artworkPath: null,
      dateAdded: DateTime(2026, 6, 1),
      playCount: 0,
      isFavorite: false,
    );

Song _ytmSong(String videoId, {String? artworkUrl}) => Song(
      id: 'ytm_$videoId',
      title: 'YTM $videoId',
      artist: 'YTM Artist',
      album: 'YouTube Music',
      albumArtist: 'YTM Artist',
      genre: 'YouTube Music',
      year: 2026,
      trackNumber: 0,
      discNumber: 0,
      duration: 200000,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: artworkUrl,
      dateAdded: DateTime(2026, 6, 1),
      playCount: 0,
      isFavorite: false,
    );

Map<String, dynamic> _browseResponsiveTrack(
  String videoId,
  String title, {
  List<String> extraRuns = const [],
}) {
  return {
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
                for (final r in extraRuns) {'text': r},
                {'text': '3:15'},
              ],
            },
          },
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

  group('Wave 3A: Cache TTL, Sweep & Opus Scoring (YTM-09, YTM-17, YTM-10)', () {
    test('YTM-09: computeEffectiveStreamExpiry clamps to min(expire - 120s, 15m)', () {
      final now = DateTime.utc(2026, 12, 12, 10, 0, 0);
      final expire180 = (now.millisecondsSinceEpoch ~/ 1000) + 180;
      final shortExpiry = YouTubeMusicService.computeEffectiveStreamExpiry(
        'https://rr1.googlevideo.com/videoplayback?expire=$expire180',
        now: now,
      );
      expect(
        shortExpiry.toUtc(),
        now.add(const Duration(seconds: 60)),
      );

      final expireFar = (now.millisecondsSinceEpoch ~/ 1000) + 7200;
      final cappedExpiry = YouTubeMusicService.computeEffectiveStreamExpiry(
        'https://rr1.googlevideo.com/videoplayback?expire=$expireFar',
        now: now,
      );
      expect(
        cappedExpiry.toUtc(),
        now.add(YouTubeMusicService.streamCacheTtl),
      );
    });

    test('YTM-09: short-TTL (<120s) upstream URL is not reused from cache', () async {
      var playerCalls = 0;
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VIS'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            playerCalls++;
            final expireSoon =
                (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000) + 90;
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '1000',
                      'url':
                          'https://rr1.googlevideo.com/videoplayback?expire=$expireSoon',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
        localeNameProvider: () => 'en_US',
      );

      await svc.resolveAudioStream('short_ttl_1');
      expect(svc.streamCacheLengthForTest, 0);
      await svc.resolveAudioStream('short_ttl_1');
      expect(playerCalls, 2);
      svc.dispose();
    });

    test('YTM-17: stream cache caps at 64 entries and sweepExpiredCaches purges expired backend caches', () async {
      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VIS'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            final expireFar =
                (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000) + 3600;
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final vid = body['videoId'];
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 160000,
                      'contentLength': '1000',
                      'url':
                          'https://rr1.googlevideo.com/videoplayback?id=$vid&expire=$expireFar',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
        localeNameProvider: () => 'en_US',
      );

      for (var i = 0; i < 70; i++) {
        await svc.resolveAudioStream('vid_$i');
      }
      expect(svc.streamCacheLengthForTest, 64);

      final backend = YouTubeBackend(
        authService: YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        ),
        innerTubeService: YouTubeInnerTubeService(),
        musicService: svc,
      );
      backend.sweepExpiredCaches();
      expect(backend.streamCacheLengthForTest, 0);
      svc.dispose();
    });

    test('YTM-10: cancelToken aborts resolution immediately without fallback cascade & Opus beats equal-bitrate AAC', () async {
      var fallbackCalls = 0;
      final token = YouTubeCancelToken();
      final completer = Completer<http.Response>();

      final svc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VIS'}}),
              200,
            );
          }
          if (req.url.path.contains('/youtubei/v1/player')) {
            token.cancel();
            completer.complete(
              http.Response(jsonEncode({'playabilityStatus': {'status': 'OK'}}), 200),
            );
            return completer.future;
          }
          return http.Response('{}', 404);
        }),
        fallbackManifestFetcher: (videoId, clients) async {
          fallbackCalls++;
          return StreamManifest(const []);
        },
        localeNameProvider: () => 'en_US',
      );

      await expectLater(
        svc.resolveAudioStream('cancel_me', cancelToken: token),
        throwsA(isA<YouTubeCancelledException>()),
      );
      expect(fallbackCalls, 0);
      svc.dispose();

      // Verify Opus codec preference over equal-bitrate AAC, while 256 kbps AAC wins over 128 kbps Opus
      final opusSvc = YouTubeMusicService.forTesting(
        httpClient: MockClient((req) async {
          if (req.url.path.contains('visitor_id')) {
            return http.Response(
              jsonEncode({'responseContext': {'visitorData': 'VIS'}}),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 128000,
                    'contentLength': '1000',
                    'url': 'https://rr1.googlevideo.com/aac128',
                  },
                  {
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 128000,
                    'contentLength': '1000',
                    'url': 'https://rr1.googlevideo.com/opus128',
                  },
                ],
              },
            }),
            200,
          );
        }),
        localeNameProvider: () => 'en_US',
      );

      final chosen = await opusSvc.resolveAudioStream('opus_pref', quality: StreamQuality.high);
      expect(chosen.url, contains('opus128'));
      expect(
        YouTubeMusicService.computeAudioFormatScore(
          bitrateBps: 256000,
          mimeType: 'audio/mp4',
          codecs: 'mp4a.40.2',
        ),
        greaterThan(
          YouTubeMusicService.computeAudioFormatScore(
            bitrateBps: 128000,
            mimeType: 'audio/webm',
            codecs: 'opus',
          ),
        ),
      );
      opusSvc.dispose();
    });
  });

  group('Wave 3A: Auth User, Startup Revalidation & Sign-Out Queue Isolation (YTM-02, YTM-05)', () {
    test('YTM-05: buildAuthHeaders sends dynamic X-Goog-AuthUser and startup revalidation expires 401 session', () async {
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=test_sap; SID=test_sid',
        authUser: '2',
      );
      final headers = YouTubeAuthService.buildAuthHeaders(session);
      expect(headers['X-Goog-AuthUser'], '2');

      SharedPreferences.setMockInitialValues({});
      final secureStore = InMemoryYouTubeSecureStorage();
      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: secureStore,
      );
      final signed = await authSvc.signInWithWebView();
      expect(signed?.authUser, '2');

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async => http.Response('{}', 401)),
      );
      final backend = YouTubeBackend(
        authService: authSvc,
        innerTubeService: innerTube,
        musicService: YouTubeMusicService.forTesting(),
      );

      final container = ProviderContainer(
        overrides: [
          youtubeBackendProvider.overrideWithValue(backend),
        ],
      );
      addTearDown(() {
        innerTube.close();
        container.dispose();
      });

      final loaded = await container.read(ytmAccountProvider.future);
      expect(loaded, isNotNull);

      await container.read(ytmAccountProvider.notifier).revalidateSessionForTest();
      expect(container.read(ytmAccountProvider).asData?.value, isNull);
      expect(container.read(ytmAuthExpiredProvider), isTrue);
    });

    test('YTM-02: signOut stops active ytm:// playback, keeps local playback alive, and preserves local saved queue entries', () async {
      SharedPreferences.setMockInitialValues({});
      final player = AudioPlayerService.instance;
      await player.ensureInitialized();
      await player.applyPlaybackSettings(rememberQueue: true);

      // Case 1: Mixed queue with active ytm:// track -> stops & switches to local[0] paused
      await player.setQueue([_ytmSong('v1'), _localSong('loc1')], startIndex: 0);
      await player.play();
      expect(player.currentState.currentSong?.filePath, 'ytm://v1');
      await player.stopAndStripYouTubeTracksOnSignOut();
      expect(player.currentState.queue.map((s) => s.id).toList(), ['loc1']);
      expect(player.currentState.currentSong?.id, 'loc1');
      expect(player.currentState.isPlaying, isFalse);

      // Case 2: Mixed queue while local track is playing -> local track stays playing at remapped index
      await player.setQueue(
        [_ytmSong('v1'), _localSong('locA'), _ytmSong('v2')],
        startIndex: 1,
      );
      await player.play();
      await player.stopAndStripYouTubeTracksOnSignOut();
      expect(player.currentState.queue.map((s) => s.id).toList(), ['locA']);
      expect(player.currentState.currentIndex, 0);
      expect(player.currentState.isPlaying, isTrue);
      await player.clearQueue();

      // Case 3: v2 compact saved queue strips ONLY ytm_ IDs and preserves local IDs
      final prefs = await SharedPreferences.getInstance();
      final loc = _localSong('loc_keep');
      final ytm = _ytmSong('ytm_drop');
      await prefs.setString(
        'player_saved_queue',
        jsonEncode({
          'version': 2,
          'songIds': ['ytm_ytm_drop', 'loc_keep'],
          'inlineSongs': {'ytm_ytm_drop': ytm.toJson(), 'loc_keep': loc.toJson()},
        }),
      );
      await prefs.setInt('player_saved_index', 1);
      await prefs.setInt('player_saved_position_ms', 45000);

      final authSvc = YouTubeAuthService(
        bridge: _FakeAuthBridge(),
        secureStorage: InMemoryYouTubeSecureStorage(),
      );
      await authSvc.signOut();

      final afterV2 = jsonDecode(prefs.getString('player_saved_queue')!) as Map<String, dynamic>;
      expect(afterV2['songIds'], ['loc_keep']);
      expect(prefs.getInt('player_saved_index'), 0);
      // Current saved track was local ('loc_keep'), so position should be preserved
      expect(prefs.getInt('player_saved_position_ms'), 45000);
    });
  });

  group('Wave 3B: Resilient Offline Downloads (YTM-14, YTM-15, YTM-16)', () {
    late Directory tempRoot;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempRoot = await Directory.systemTemp.createTemp('paws_wave3_dl_');
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        for (var i = 0; i < 5; i++) {
          try {
            await tempRoot.delete(recursive: true);
            break;
          } on FileSystemException {
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
        }
      }
    });

    test('YTM-14/YTM-16: coalesces concurrent same-videoId downloads, supports cancel -> Range resume, orphan cleanup & local artwork', () async {
      var audioGetCalls = 0;
      var rangeHeadersSeen = <String>[];
      final audioBytes = List<int>.generate(256, (i) => i & 0xFF);
      final artBytes = <int>[137, 80, 78, 71, 1, 2, 3, 4];

      final client = MockClient.streaming((req, bodyStream) async {
        final path = req.url.path;
        if (path.contains('visitor_id')) {
          final bytes = utf8.encode(
            jsonEncode({'responseContext': {'visitorData': 'VIS'}}),
          );
          return http.StreamedResponse(Stream.value(bytes), 200);
        }
        if (path.contains('/youtubei/v1/player')) {
          final bytes = utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/webm; codecs="opus"',
                    'bitrate': 160000,
                    'contentLength': '${audioBytes.length}',
                    'url': 'https://cdn.example/audio/dl_track',
                  },
                ],
              },
            }),
          );
          return http.StreamedResponse(Stream.value(bytes), 200);
        }
        if (path.contains('/art/')) {
          return http.StreamedResponse(Stream.value(artBytes), 200);
        }
        if (path.contains('/audio/')) {
          audioGetCalls++;
          final range = req.headers['Range'] ?? req.headers['range'];
          if (range != null) {
            rangeHeadersSeen.add(range);
            final start = int.parse(range.replaceFirst('bytes=', '').replaceFirst('-', ''));
            final slice = audioBytes.sublist(start);
            return http.StreamedResponse(
              Stream.value(slice),
              206,
              contentLength: slice.length,
            );
          }
          // Multi-chunk stream with pause so caller can cancel mid-flight cleanly
          final controller = StreamController<List<int>>();
          () async {
            controller.add(audioBytes.sublist(0, 128));
            await Future<void>.delayed(const Duration(milliseconds: 25));
            controller.add(audioBytes.sublist(128));
            await controller.close();
          }();
          return http.StreamedResponse(
            controller.stream,
            200,
            contentLength: audioBytes.length,
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final svc = YouTubeMusicService.forTesting(
        httpClient: client,
        downloadsDirectoryProvider: () async => tempRoot,
        availableStorageBytesProvider: (_) async => 1024 * 1024 * 1024,
        downloadQuotaBytesProvider: () async => 500 * 1024 * 1024,
      );

      final track = _ytmSong('dl_track', artworkUrl: 'https://img.example/art/dl_track.jpg');

      // 1. Cancel mid-stream leaves resumable .part
      final cancelToken = YouTubeCancelToken();
      final firstAttempt = svc.downloadTrackToLocal(
        track,
        cancelToken: cancelToken,
        onProgress: (p) {
          if (p > 0.1) cancelToken.cancel();
        },
      );
      await expectLater(firstAttempt, throwsA(isA<YouTubeCancelledException>()));

      final partFile = File(p.join(tempRoot.path, 'dl_track.webm.part'));
      expect(await partFile.exists(), isTrue);
      expect(await partFile.length(), 128);

      // 2. Concurrent second + third calls coalesce and resume via Range: bytes=128-
      final f1 = svc.downloadTrackToLocal(track);
      final f2 = svc.downloadTrackToLocal(track);
      final results = await Future.wait([f1, f2]);
      expect(audioGetCalls, 2); // 1 canceled + 1 resumed
      expect(rangeHeadersSeen, ['bytes=128-']);
      expect(results[0].fileSize, 256);
      expect(results[1].fileSize, 256);
      expect(await File(results[0].filePath).exists(), isTrue);
      expect(results[0].artworkPath, p.join(tempRoot.path, 'art', 'dl_track.jpg'));
      expect(await File(results[0].artworkPath!).exists(), isTrue);

      // 3. Orphan .part sweeper deletes stale .part files
      final orphan = File(p.join(tempRoot.path, 'stale.webm.part'));
      await orphan.writeAsBytes([1, 2, 3]);
      final cleaned = await svc.cleanupOrphanPartFiles(maxAge: Duration.zero);
      expect(cleaned, 1);
      expect(await orphan.exists(), isFalse);
      svc.dispose();
    });

    test('YTM-15: rejects offline download when free disk space or quota is insufficient', () async {
      final lowDiskSvc = YouTubeMusicService.forTesting(
        downloadsDirectoryProvider: () async => tempRoot,
        availableStorageBytesProvider: (_) async => 10 * 1024 * 1024, // < 50MB floor
        downloadQuotaBytesProvider: () async => 500 * 1024 * 1024,
      );
      await expectLater(
        lowDiskSvc.downloadTrackToLocal(_ytmSong('low_disk')),
        throwsA(isA<DownloadStorageException>()),
      );
      lowDiskSvc.dispose();

      // Seed existing file exceeding 100-byte quota
      await File(p.join(tempRoot.path, 'existing.m4a')).writeAsBytes(List.filled(150, 1));
      final quotaSvc = YouTubeMusicService.forTesting(
        downloadsDirectoryProvider: () async => tempRoot,
        availableStorageBytesProvider: (_) async => 1024 * 1024 * 1024,
        downloadQuotaBytesProvider: () async => 100,
      );
      await expectLater(
        quotaSvc.downloadTrackToLocal(_ytmSong('over_quota')),
        throwsA(isA<DownloadStorageException>()),
      );
      quotaSvc.dispose();
    });
  });

  group('Wave 3C: InnerTube Continuation Pagination & Multilingual Badges (YTM-18)', () {
    test('paginates through continuation tokens with loop protection and strips localized badges', () async {
      const session = YouTubeAccountSession(cookie: 'SAPISID=sap; SID=sid');
      final requests = <Map<String, dynamic>>[];

      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          requests.add(body);
          if (body['browseId'] == 'FEmusic_liked_videos') {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'contents': {
                    'items': [
                      _browseResponsiveTrack(
                        'vid_1',
                        'Track One',
                        extraRuns: ['Bài hát', 'Artist VN', '1,2 Tr lượt phát'],
                      ),
                    ],
                  },
                  'continuationContents': {
                    'musicShelfContinuation': {
                      'continuations': [
                        {'nextContinuationData': {'continuation': 'tok_page_2'}},
                      ],
                    },
                  },
                }),
              ),
              200,
            );
          }
          if (body['continuation'] == 'tok_page_2') {
            return http.Response(
              jsonEncode({
                'continuationContents': {
                  'items': [
                    _browseResponsiveTrack('vid_2', 'Track Two', extraRuns: ['Artist 2']),
                    {
                      'continuationItemRenderer': {
                        'continuationEndpoint': {
                          'continuationCommand': {'token': 'tok_page_3'},
                        },
                      },
                    },
                  ],
                },
              }),
              200,
            );
          }
          // Page 3 repeats 'tok_page_2' -> must stop instead of infinite loop
          return http.Response(
            jsonEncode({
              'continuationContents': {
                'items': [
                  _browseResponsiveTrack('vid_3', 'Track Three', extraRuns: ['Artist 3']),
                ],
                'continuations': [
                  {'nextContinuationData': {'continuation': 'tok_page_2'}},
                ],
              },
            }),
            200,
          );
        }),
      );

      final songs = await innerTube.getLikedSongs(session);
      expect(songs.map((s) => s.id).toList(), ['ytm_vid_1', 'ytm_vid_2', 'ytm_vid_3']);
      expect(songs.first.artist, 'Artist VN');
      expect(requests.length, 3);
      innerTube.close();
    });
  });
}
