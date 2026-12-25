import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/player/widgets/music_video_overlay.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _StaticAppearanceNotifier extends AppearanceSettingsNotifier {
  @override
  Future<AppearanceSettings> build() async => const AppearanceSettings();
}

class _EnglishAppLanguageNotifier extends AppLanguageNotifier {
  @override
  Future<AppLanguage> build() async => AppLanguage.en;
}

class _FakeAudioPlayerService implements AudioPlayerService {
  _FakeAudioPlayerService(PlayerStateModel initial)
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  void emit(PlayerStateModel next) => _subject.add(next);

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeVideoController implements VideoOverlayController {
  _FakeVideoController({this.initException});

  final Object? initException;
  bool initialized = false;
  bool disposed = false;
  int disposeCount = 0;
  bool playing = false;
  double? lastVolume;
  bool? lastLooping;
  final List<Duration> seekHistory = [];
  Duration _position = Duration.zero;

  @override
  Future<void> initialize() async {
    if (initException != null) {
      throw initException!;
    }
    initialized = true;
  }

  @override
  Future<void> setVolume(double volume) async {
    lastVolume = volume;
  }

  @override
  Future<void> setLooping(bool looping) async {
    lastLooping = looping;
  }

  @override
  Future<void> play() async {
    playing = true;
  }

  @override
  Future<void> pause() async {
    playing = false;
  }

  @override
  Future<void> seekTo(Duration position) async {
    seekHistory.add(position);
    _position = position;
  }

  void setSimulatedPosition(Duration pos) {
    _position = pos;
  }

  @override
  Duration get position => _position;

  @override
  bool get isPlaying => playing;

  @override
  bool get isInitialized => initialized;

  @override
  double get aspectRatio => 16 / 9;

  @override
  Widget buildView(BuildContext context) =>
      const ColoredBox(color: Colors.blueGrey);

  @override
  Future<void> dispose() async {
    disposed = true;
    disposeCount++;
  }
}

Song _ytmSong({
  String id = 'ytm_abc123',
  String videoId = 'abc123',
  String title = 'Midnight Echo',
}) {
  return Song(
    id: id,
    title: title,
    artist: 'Luna Drift',
    album: 'Night Tapes',
    albumArtist: 'Luna Drift',
    genre: 'Synth',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 210000,
    filePath: 'ytm://$videoId',
    fileName: '$videoId.webm',
    format: 'YTM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: null,
    dateAdded: DateTime(2026, 3, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _localSong({String id = 'local_1'}) {
  return Song(
    id: id,
    title: 'Warm Vinyl',
    artist: 'Studio Trio',
    album: 'Sessions',
    albumArtist: 'Studio Trio',
    genre: 'Jazz',
    year: 2025,
    trackNumber: 1,
    discNumber: 1,
    duration: 185000,
    filePath: '/music/warm_vinyl.flac',
    fileName: 'warm_vinyl.flac',
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 22000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 3, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final justAudioMock = JustAudioTestMock();

  setUpAll(() {
    justAudioMock.install();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Stage 4B: AndroidManifest PiP configuration', () {
    test('MainActivity declares android:supportsPictureInPicture="true"', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:name=".MainActivity"'));
      expect(manifest, contains('android:supportsPictureInPicture="true"'));
      expect(manifest, contains('smallestScreenSize'));
      expect(manifest, contains('screenSize'));
    });
  });

  group('Stage 4B: YouTubeMusicService.selectBestVideoFormat', () {
    test('prefers H.264 MP4 <= 720p over WebM and 1080p', () {
      final json = <String, dynamic>{
        'streamingData': {
          'expiresInSeconds': '3600',
          'formats': [
            {
              'url': 'https://cdn.example.com/muxed_360.mp4',
              'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
              'width': 640,
              'height': 360,
              'bitrate': 500000,
            },
          ],
          'adaptiveFormats': [
            {
              'url': 'https://cdn.example.com/video_1080.mp4',
              'mimeType': 'video/mp4; codecs="avc1.640028"',
              'width': 1920,
              'height': 1080,
              'bitrate': 4000000,
            },
            {
              'url': 'https://cdn.example.com/video_720.webm',
              'mimeType': 'video/webm; codecs="vp9"',
              'width': 1280,
              'height': 720,
              'bitrate': 1800000,
            },
            {
              'url': 'https://cdn.example.com/video_720_av1.mp4',
              'mimeType': 'video/mp4; codecs="av01.0.05M.08"',
              'width': 1280,
              'height': 720,
              'bitrate': 1600000,
            },
            {
              'url': 'https://cdn.example.com/video_720_avc.mp4',
              'mimeType': 'video/mp4; codecs="avc1.4d401f"',
              'width': 1280,
              'height': 720,
              'bitrate': 1500000,
            },
            {
              'url': 'https://cdn.example.com/audio_140.mp4',
              'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
              'bitrate': 128000,
            },
          ],
        },
      };

      final best = YouTubeMusicService.selectBestVideoFormat(
        json,
        headers: const {'User-Agent': 'test-ua'},
        now: DateTime.utc(2026, 12, 24, 18, 0),
      );
      expect(best, isNotNull);
      expect(best!.url, 'https://cdn.example.com/video_720_avc.mp4');
      expect(best.width, 1280);
      expect(best.height, 720);
      expect(best.mimeType, 'video/mp4');
      expect(best.headers['User-Agent'], 'test-ua');
      expect(best.expiresAt, isNotNull);
    });

    test('falls back to lowest resolution above cap when only >720p exists', () {
      final json = <String, dynamic>{
        'streamingData': {
          'adaptiveFormats': [
            {
              'url': 'https://cdn.example.com/video_2160.mp4',
              'mimeType': 'video/mp4; codecs="avc1.640033"',
              'width': 3840,
              'height': 2160,
              'bitrate': 12000000,
            },
            {
              'url': 'https://cdn.example.com/video_1080.mp4',
              'mimeType': 'video/mp4; codecs="avc1.640028"',
              'width': 1920,
              'height': 1080,
              'bitrate': 4000000,
            },
          ],
        },
      };

      final best = YouTubeMusicService.selectBestVideoFormat(json);
      expect(best, isNotNull);
      expect(best!.height, 1080);
    });

    test('returns null safely for missing, empty, cipher-only, or audio-only formats', () {
      expect(YouTubeMusicService.selectBestVideoFormat({}), isNull);
      expect(
        YouTubeMusicService.selectBestVideoFormat({'streamingData': {}}),
        isNull,
      );
      expect(
        YouTubeMusicService.selectBestVideoFormat({
          'streamingData': {
            'adaptiveFormats': [
              {
                'signatureCipher': 's=abc&url=https://example.com/v.mp4',
                'mimeType': 'video/mp4; codecs="avc1.4d401f"',
                'width': 1280,
                'height': 720,
              },
              {
                'url': 'https://example.com/audio.mp4',
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
              },
              {
                'url': 'not-a-valid-host',
                'mimeType': 'video/mp4',
                'width': 640,
                'height': 360,
              },
            ],
          },
        }),
        isNull,
      );
    });

    test('resolveVideoStreamUrl returns null for blank videoId', () async {
      final svc = YouTubeMusicService.forTesting();
      addTearDown(svc.dispose);
      expect(await svc.resolveVideoStreamUrl('   '), isNull);
    });

    test('resolveVideoStreamUrl probes candidates, skips 403, and bypasses cache on forceRefresh', () async {
      final probedUrls = <String>[];
      var playerCalls = 0;
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/youtubei/v1/player')) {
          playerCalls++;
          final body = jsonEncode({
            'playabilityStatus': {'status': 'OK'},
            'streamingData': {
              'expiresInSeconds': '3600',
              'formats': [
                {
                  'url': 'https://cdn.example.com/muxed_360_v$playerCalls.mp4',
                  'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                  'width': 640,
                  'height': 360,
                  'bitrate': 500000,
                },
              ],
              'adaptiveFormats': [
                {
                  'url': 'https://cdn.example.com/video_720_blocked.mp4',
                  'mimeType': 'video/mp4; codecs="avc1.4d401f"',
                  'width': 1280,
                  'height': 720,
                  'bitrate': 1500000,
                },
              ],
            },
          });
          return http.Response(body, 200);
        }
        probedUrls.add(request.url.toString());
        if (request.url.path.contains('blocked')) {
          return http.Response('forbidden', 403);
        }
        return http.Response.bytes([0, 1, 2, 3], 206);
      });

      final svc = YouTubeMusicService.forTesting(httpClient: mockClient);
      addTearDown(svc.dispose);

      final first = await svc.resolveVideoStreamUrl('abc123', skipProbe: false);
      expect(first, isNotNull);
      expect(first!.url, 'https://cdn.example.com/muxed_360_v1.mp4');
      expect(first.isMuxed, isTrue);
      expect(probedUrls.any((u) => u.contains('blocked')), isTrue);
      expect(playerCalls, 1);

      // Cached hit does not hit player again.
      final cached = await svc.resolveVideoStreamUrl('abc123', skipProbe: false);
      expect(cached!.url, first.url);
      expect(playerCalls, 1);

      // forceRefresh bypasses cache and resolves fresh URL.
      final refreshed = await svc.resolveVideoStreamUrl(
        'abc123',
        skipProbe: false,
        forceRefresh: true,
      );
      expect(refreshed!.url, 'https://cdn.example.com/muxed_360_v2.mp4');
      expect(playerCalls, 2);

      // invalidateVideoStreamCache clears cached entry cleanly.
      svc.invalidateVideoStreamCache('abc123');
      final afterInvalidate = await svc.resolveVideoStreamUrl(
        'abc123',
        skipProbe: false,
      );
      expect(afterInvalidate!.url, 'https://cdn.example.com/muxed_360_v3.mp4');
      expect(playerCalls, 3);
    });

    test('propagates contentLength and mimeType in selectVideoFormatCandidates', () {
      final json = <String, dynamic>{
        'streamingData': {
          'expiresInSeconds': '3600',
          'adaptiveFormats': [
            {
              'url': 'https://cdn.example.com/video_720.mp4',
              'mimeType': 'video/mp4; codecs="avc1.4d401f"',
              'width': 1280,
              'height': 720,
              'bitrate': 1500000,
              'contentLength': '12345678',
            },
            {
              'url': 'https://cdn.example.com/video_360.webm',
              'mimeType': 'video/webm; codecs="vp9"',
              'width': 640,
              'height': 360,
              'bitrate': 400000,
            },
          ],
        },
      };

      final candidates = YouTubeMusicService.selectVideoFormatCandidates(json);
      expect(candidates, hasLength(2));
      expect(candidates[0].mimeType, 'video/mp4');
      expect(candidates[0].contentLength, 12345678);
      expect(candidates[1].mimeType, 'video/webm');
      expect(candidates[1].contentLength, isNull);
    });

    test('selectVideoFormatCandidates(maxHeight: 360) prefers itag 18 / baseline MP4 and falls back to VP9/WebM without H.264', () {
      final jsonWithItag18 = <String, dynamic>{
        'streamingData': {
          'formats': [
            {
              'itag': 18,
              'url': 'https://cdn.example.com/muxed_360_itag18.mp4',
              'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
              'width': 640,
              'height': 360,
              'bitrate': 500000,
            },
          ],
          'adaptiveFormats': [
            {
              'itag': 136,
              'url': 'https://cdn.example.com/video_720_high.mp4',
              'mimeType': 'video/mp4; codecs="avc1.64001F"',
              'width': 1280,
              'height': 720,
              'bitrate': 1800000,
            },
            {
              'itag': 134,
              'url': 'https://cdn.example.com/video_360_main.mp4',
              'mimeType': 'video/mp4; codecs="avc1.4D401E"',
              'width': 640,
              'height': 360,
              'bitrate': 700000,
            },
            {
              'itag': 243,
              'url': 'https://cdn.example.com/video_360_vp9.webm',
              'mimeType': 'video/webm; codecs="vp9"',
              'width': 640,
              'height': 360,
              'bitrate': 450000,
            },
          ],
        },
      };

      final ranked = YouTubeMusicService.selectVideoFormatCandidates(
        jsonWithItag18,
        maxHeight: 360,
      );
      expect(ranked.map((c) => c.url).toList(), [
        'https://cdn.example.com/muxed_360_itag18.mp4',
        'https://cdn.example.com/video_360_main.mp4',
        'https://cdn.example.com/video_360_vp9.webm',
        'https://cdn.example.com/video_720_high.mp4',
      ]);

      final jsonWithoutItag18 = <String, dynamic>{
        'streamingData': {
          'adaptiveFormats': [
            {
              'itag': 134,
              'url': 'https://cdn.example.com/video_360_main.mp4',
              'mimeType': 'video/mp4; codecs="avc1.4D401E"',
              'width': 640,
              'height': 360,
              'bitrate': 800000,
            },
            {
              'url': 'https://cdn.example.com/video_360_baseline.mp4',
              'mimeType': 'video/mp4; codecs="avc1.42001E"',
              'width': 640,
              'height': 360,
              'bitrate': 500000,
            },
            {
              'itag': 243,
              'url': 'https://cdn.example.com/video_360_vp9.webm',
              'mimeType': 'video/webm; codecs="vp9"',
              'width': 640,
              'height': 360,
              'bitrate': 450000,
            },
          ],
        },
      };
      final baselineRanked = YouTubeMusicService.selectVideoFormatCandidates(
        jsonWithoutItag18,
        maxHeight: 360,
      );
      expect(
        baselineRanked.first.url,
        'https://cdn.example.com/video_360_baseline.mp4',
      );

      final jsonWithoutH264 = <String, dynamic>{
        'streamingData': {
          'adaptiveFormats': [
            {
              'itag': 396,
              'url': 'https://cdn.example.com/video_360_av1.mp4',
              'mimeType': 'video/mp4; codecs="av01.0.01M.08"',
              'width': 640,
              'height': 360,
              'bitrate': 600000,
            },
            {
              'itag': 243,
              'url': 'https://cdn.example.com/video_360_vp9.webm',
              'mimeType': 'video/webm; codecs="vp9"',
              'width': 640,
              'height': 360,
              'bitrate': 450000,
            },
          ],
        },
      };
      final webmFallback = YouTubeMusicService.selectVideoFormatCandidates(
        jsonWithoutH264,
        maxHeight: 360,
      );
      expect(
        webmFallback.first.url,
        'https://cdn.example.com/video_360_vp9.webm',
      );
      expect(webmFallback.first.mimeType, 'video/webm');
    });

    test('YouTubeStreamProxy serves registered video/mp4 stream with bounded Range requests and refresh on 403', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(150000, (i) => i % 251);
        final receivedRanges = <String?>[];
        final receivedUserAgents = <String?>[];
        var rejectFirst = true;

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => upstream.close(force: true));

        upstream.listen((req) async {
          receivedRanges.add(req.headers.value(HttpHeaders.rangeHeader));
          receivedUserAgents.add(req.headers.value(HttpHeaders.userAgentHeader));

          if (req.uri.path == '/expired.mp4' && rejectFirst) {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }

          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range != null && range.startsWith('bytes=')) {
            final parts = range.substring(6).split('-');
            final start = int.parse(parts[0]);
            final end = parts[1].isNotEmpty
                ? int.parse(parts[1]).clamp(0, payload.length - 1)
                : payload.length - 1;
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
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
            return;
          }

          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(
          firstChunkSizeBytes: 64 * 1024,
          chunkSizeBytes: 64 * 1024,
          retryBaseDelay: Duration.zero,
        );
        addTearDown(proxy.close);

        final refreshedUrl = 'http://127.0.0.1:${upstream.port}/fresh.mp4';
        var refreshCalls = 0;

        final proxiedUri = await proxy.registerStream(
          key: 'video_abc123',
          stream: ResolvedAudioStream(
            url: 'http://127.0.0.1:${upstream.port}/expired.mp4',
            format: 'mp4',
            bitrateKbps: 0,
            headers: const {'User-Agent': 'PawseVideoTest/1.0'},
            contentLength: payload.length,
            mimeType: 'video/mp4',
            requiresProxy: true,
          ),
          onRefreshStream: (_) async {
            refreshCalls++;
            rejectFirst = false;
            return ResolvedAudioStream(
              url: refreshedUrl,
              format: 'mp4',
              bitrateKbps: 0,
              headers: const {'User-Agent': 'PawseVideoTest/1.0'},
              contentLength: payload.length,
              mimeType: 'video/mp4',
              requiresProxy: true,
            );
          },
        );

        expect(proxiedUri.scheme, 'http');
        expect(proxiedUri.host, '127.0.0.1');
        expect(proxiedUri.path, '/stream/video_abc123');

        final client = HttpClient();
        addTearDown(() => client.close(force: true));

        final req = await client.getUrl(proxiedUri);
        final res = await req.close();
        final bytes = await res.fold<List<int>>(<int>[], (acc, chunk) {
          acc.addAll(chunk);
          return acc;
        });

        expect(res.statusCode, HttpStatus.ok);
        expect(res.headers.contentType?.mimeType, 'video/mp4');
        expect(res.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
        expect(bytes, payload);
        expect(refreshCalls, 1);
        expect(receivedRanges, everyElement(isNotNull));
        expect(receivedRanges, everyElement(startsWith('bytes=')));
        expect(receivedUserAgents, everyElement('PawseVideoTest/1.0'));
      }, _RealHttpOverrides());
    });
  });

  group('Stage 4B: MusicVideoOverlay states & disposal', () {
    Future<void> pumpOverlay(
      WidgetTester tester, {
      required Song song,
      required _FakeAudioPlayerService player,
      required VideoStreamResolver resolver,
      VideoStreamResolverWithHeight? fallbackResolver,
      required VideoControllerFactory controllerFactory,
      required VoidCallback onClose,
      EnterPipCallback? onEnterPip,
      bool pipSupported = true,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(player),
            appLanguageProvider.overrideWith(_EnglishAppLanguageNotifier.new),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 240,
                child: MusicVideoOverlay(
                  song: song,
                  accentColor: const Color(0xFFFF6B4A),
                  onCloseVideo: onClose,
                  reduceMotion: true,
                  videoStreamResolver: resolver,
                  fallbackVideoStreamResolver: fallbackResolver,
                  videoControllerFactory: controllerFactory,
                  videoSurfaceBuilder: (_, _) => const ColoredBox(
                    key: ValueKey('fake_video_surface'),
                    color: Color(0xFF1E293B),
                  ),
                  onEnterPip: onEnterPip,
                  pipSupportedOverride: pipSupported,
                  audioPlayerServiceOverride: player,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('shows loading state with >=48dp close button, then plays muted and synced',
        (tester) async {
      final song = _ytmSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(
          currentSong: song,
          isPlaying: true,
          position: const Duration(seconds: 12),
          duration: const Duration(minutes: 3),
        ),
      );
      addTearDown(player.dispose);

      final completer = Completer<ResolvedVideoStream?>();
      _FakeVideoController? createdCtrl;
      var closedCount = 0;
      var pipCalls = 0;

      await pumpOverlay(
        tester,
        song: song,
        player: player,
        resolver: (_) => completer.future,
        controllerFactory: (_) {
          createdCtrl = _FakeVideoController();
          return createdCtrl!;
        },
        onClose: () => closedCount++,
        onEnterPip: () async {
          pipCalls++;
          return true;
        },
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('music_video_loading')), findsOneWidget);
      final loadingCloseSize = tester.getSize(
        find.byKey(const ValueKey('music_video_loading_close_button')),
      );
      expect(loadingCloseSize.width, greaterThanOrEqualTo(48));
      expect(loadingCloseSize.height, greaterThanOrEqualTo(48));

      completer.complete(
        const ResolvedVideoStream(
          url: 'https://cdn.example.com/v720.mp4',
          width: 1280,
          height: 720,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const ValueKey('music_video_playing')), findsOneWidget);
      expect(find.byKey(const ValueKey('fake_video_surface')), findsOneWidget);
      expect(find.byKey(const ValueKey('music_video_sync_badge')), findsOneWidget);

      final pipSize = tester.getSize(
        find.byKey(const ValueKey('music_video_pip_button')),
      );
      final audioSize = tester.getSize(
        find.byKey(const ValueKey('music_video_audio_toggle_button')),
      );
      expect(pipSize.width, greaterThanOrEqualTo(48));
      expect(pipSize.height, greaterThanOrEqualTo(48));
      expect(audioSize.width, greaterThanOrEqualTo(48));
      expect(audioSize.height, greaterThanOrEqualTo(48));

      expect(createdCtrl, isNotNull);
      expect(createdCtrl!.lastVolume, 0.0);
      expect(createdCtrl!.playing, isTrue);
      expect(createdCtrl!.seekHistory, contains(const Duration(seconds: 12)));

      await tester.tap(find.byKey(const ValueKey('music_video_pip_button')));
      await tester.pump();
      expect(pipCalls, 1);

      // Simulate audio drift > 800ms and advance sync timer.
      player.emit(
        player.currentState.copyWith(position: const Duration(seconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 1050));
      expect(createdCtrl!.seekHistory.last, const Duration(seconds: 25));

      // Audio pause pauses video too.
      player.emit(player.currentState.copyWith(isPlaying: false));
      await tester.pump();
      expect(createdCtrl!.playing, isFalse);

      // Tapping back-to-audio triggers callback.
      await tester.tap(
        find.byKey(const ValueKey('music_video_audio_toggle_button')),
      );
      await tester.pump();
      expect(closedCount, 1);

      // Unmounting cleanly disposes video controller.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(createdCtrl!.disposed, isTrue);
    });

    testWidgets('stays at Duration.zero when audio is paused with unknown duration',
        (tester) async {
      final song = _ytmSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(
          currentSong: song,
          isPlaying: false,
          position: const Duration(minutes: 3, seconds: 5),
          duration: Duration.zero,
        ),
      );
      addTearDown(player.dispose);

      _FakeVideoController? createdCtrl;
      await pumpOverlay(
        tester,
        song: song,
        player: player,
        resolver: (_) async => const ResolvedVideoStream(
          url: 'https://cdn.example.com/v720.mp4',
          width: 1280,
          height: 720,
        ),
        controllerFactory: (_) {
          createdCtrl = _FakeVideoController();
          return createdCtrl!;
        },
        onClose: () {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(createdCtrl, isNotNull);
      expect(createdCtrl!.seekHistory, isEmpty);
      expect(createdCtrl!.playing, isFalse);

      // Sync timer also avoids seeking to stale restored position while duration == 0.
      await tester.pump(const Duration(milliseconds: 1050));
      expect(createdCtrl!.seekHistory, isEmpty);
    });

    testWidgets('shows error fallback with Retry and Back to Audio (>=48dp) and recovers on retry',
        (tester) async {
      final song = _ytmSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(currentSong: song, isPlaying: false),
      );
      addTearDown(player.dispose);

      var attempts = 0;
      _FakeVideoController? ctrl;
      var closedCount = 0;

      await pumpOverlay(
        tester,
        song: song,
        player: player,
        resolver: (_) async {
          attempts++;
          if (attempts == 1) return null;
          return const ResolvedVideoStream(
            url: 'https://cdn.example.com/retry.mp4',
            width: 1280,
            height: 720,
          );
        },
        controllerFactory: (_) {
          ctrl = _FakeVideoController();
          return ctrl!;
        },
        onClose: () => closedCount++,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('music_video_error')), findsOneWidget);
      final retrySize = tester.getSize(
        find.byKey(const ValueKey('music_video_retry_button')),
      );
      final exitSize = tester.getSize(
        find.byKey(const ValueKey('music_video_back_to_audio_button')),
      );
      expect(retrySize.height, greaterThanOrEqualTo(48));
      expect(exitSize.height, greaterThanOrEqualTo(48));

      await tester.tap(find.byKey(const ValueKey('music_video_retry_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(attempts, 2);
      expect(find.byKey(const ValueKey('music_video_playing')), findsOneWidget);
      expect(ctrl!.lastVolume, 0.0);

      await tester.tap(
        find.byKey(const ValueKey('music_video_audio_toggle_button')),
      );
      await tester.pump();
      expect(closedCount, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(ctrl!.disposed, isTrue);
    });

    testWidgets('retries once at 360p on PlatformException decoder init failure and plays fallback',
        (tester) async {
      final song = _ytmSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(currentSong: song, isPlaying: true),
      );
      addTearDown(player.dispose);

      final createdControllers = <_FakeVideoController>[];
      final requestedUrls = <String>[];
      int? fallbackMaxHeight;
      bool? fallbackForceRefresh;

      await pumpOverlay(
        tester,
        song: song,
        player: player,
        resolver: (_) async => const ResolvedVideoStream(
          url: 'https://cdn.example.com/v720_mtk_fail.mp4',
          width: 1280,
          height: 720,
        ),
        fallbackResolver: (_, {int maxHeight = 720, bool forceRefresh = false}) async {
          fallbackMaxHeight = maxHeight;
          fallbackForceRefresh = forceRefresh;
          return const ResolvedVideoStream(
            url: 'https://cdn.example.com/v360_baseline.mp4',
            width: 640,
            height: 360,
          );
        },
        controllerFactory: (stream) {
          requestedUrls.add(stream.url);
          final ctrl = _FakeVideoController(
            initException: stream.height > 360
                ? PlatformException(
                    code: 'VideoError',
                    message: 'Decoder init failed: OMX.MTK.VIDEO.DECODER.AVC',
                  )
                : null,
          );
          createdControllers.add(ctrl);
          return ctrl;
        },
        onClose: () {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(requestedUrls, [
        'https://cdn.example.com/v720_mtk_fail.mp4',
        'https://cdn.example.com/v360_baseline.mp4',
      ]);
      expect(fallbackMaxHeight, 360);
      expect(fallbackForceRefresh, isTrue);
      expect(createdControllers, hasLength(2));
      expect(createdControllers.first.disposed, isTrue);
      expect(createdControllers.last.initialized, isTrue);
      expect(find.byKey(const ValueKey('music_video_playing')), findsOneWidget);
      expect(find.byKey(const ValueKey('music_video_error')), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(createdControllers.last.disposed, isTrue);
    });

    testWidgets('shows error state after single automatic retry if PlatformException persists',
        (tester) async {
      final song = _ytmSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(currentSong: song, isPlaying: false),
      );
      addTearDown(player.dispose);

      final createdControllers = <_FakeVideoController>[];
      var fallbackCalls = 0;

      await pumpOverlay(
        tester,
        song: song,
        player: player,
        resolver: (_) async => const ResolvedVideoStream(
          url: 'https://cdn.example.com/v720_fail.mp4',
          width: 1280,
          height: 720,
        ),
        fallbackResolver: (_, {int maxHeight = 720, bool forceRefresh = false}) async {
          fallbackCalls++;
          return const ResolvedVideoStream(
            url: 'https://cdn.example.com/v360_fail.mp4',
            width: 640,
            height: 360,
          );
        },
        controllerFactory: (_) {
          final ctrl = _FakeVideoController(
            initException: PlatformException(
              code: 'VideoError',
              message: 'MediaCodec start failed',
            ),
          );
          createdControllers.add(ctrl);
          return ctrl;
        },
        onClose: () {},
      );
      await tester.pumpAndSettle();

      expect(fallbackCalls, 1);
      expect(createdControllers, hasLength(2));
      expect(createdControllers[0].disposed, isTrue);
      expect(createdControllers[1].disposed, isTrue);
      expect(find.byKey(const ValueKey('music_video_error')), findsOneWidget);
    });
  });

  group('Stage 4B: PlayerScreen Audio <-> Video integration', () {
    Future<void> pumpPlayer(
      WidgetTester tester, {
      required Size size,
      required _FakeAudioPlayerService player,
      required Song? song,
      required VideoControllerFactory controllerFactory,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(player),
            appearanceSettingsProvider
                .overrideWith(_StaticAppearanceNotifier.new),
            appLanguageProvider.overrideWith(_EnglishAppLanguageNotifier.new),
            playerStateStreamProvider.overrideWith((ref) => player.stateStream),
            currentSongProvider.overrideWith(
              (ref) => player.stateStream.map((s) => s.currentSong).distinct(),
            ),
            isPlayingProvider.overrideWith(
              (ref) => player.stateStream.map((s) => s.isPlaying).distinct(),
            ),
            playbackProgressProvider.overrideWith(
              (ref) => player.stateStream
                  .map((s) => (position: s.position, duration: s.duration))
                  .distinct(),
            ),
            shuffleModeProvider.overrideWith(
              (ref) => player.stateStream.map((s) => s.shuffleMode).distinct(),
            ),
            repeatModeProvider.overrideWith(
              (ref) => player.stateStream.map((s) => s.repeatMode).distinct(),
            ),
            abLoopProvider.overrideWith((ref) => Stream.value(const ABLoopState())),
            currentSponsorSegmentsProvider
                .overrideWith((ref) => Stream.value(const [])),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: PlayerScreen(
              videoStreamResolver: (_) async => const ResolvedVideoStream(
                url: 'https://cdn.example.com/player_test.mp4',
                width: 1280,
                height: 720,
              ),
              videoControllerFactory: controllerFactory,
              videoSurfaceBuilder: (_, _) => const ColoredBox(
                key: ValueKey('player_fake_video_surface'),
                color: Color(0xFF0F172A),
              ),
              onEnterPip: () async => true,
              pipSupportedOverride: true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('hides video toggle for local tracks', (tester) async {
      final song = _localSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(currentSong: song, isPlaying: false),
      );
      addTearDown(player.dispose);

      await pumpPlayer(
        tester,
        size: const Size(390, 844),
        player: player,
        song: song,
        controllerFactory: (_) => _FakeVideoController(),
      );

      expect(
        find.byKey(const ValueKey('player_video_mode_toggle')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('toggles video overlay cleanly in portrait and disposes on switch to local track',
        (tester) async {
      final ytm = _ytmSong();
      final local = _localSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(currentSong: ytm, isPlaying: true),
      );
      addTearDown(player.dispose);

      final created = <_FakeVideoController>[];
      await pumpPlayer(
        tester,
        size: const Size(390, 844),
        player: player,
        song: ytm,
        controllerFactory: (_) {
          final c = _FakeVideoController();
          created.add(c);
          return c;
        },
      );

      final toggleFinder =
          find.byKey(const ValueKey('player_video_mode_toggle'));
      expect(toggleFinder, findsOneWidget);
      final toggleSize = tester.getSize(toggleFinder);
      expect(toggleSize.width, greaterThanOrEqualTo(48));
      expect(toggleSize.height, greaterThanOrEqualTo(48));

      await tester.tap(toggleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.byKey(const ValueKey('player_fake_video_surface')),
        findsOneWidget,
      );
      expect(created, hasLength(1));
      expect(created.first.lastVolume, 0.0);

      // Switching to a local track removes toggle and disposes video controller.
      player.emit(player.currentState.copyWith(currentSong: local));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(toggleFinder, findsNothing);
      expect(
        find.byKey(const ValueKey('player_fake_video_surface')),
        findsNothing,
      );
      expect(created.first.disposed, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('toggles video overlay cleanly in 2-column landscape layout (844x390)',
        (tester) async {
      final ytm = _ytmSong();
      final player = _FakeAudioPlayerService(
        PlayerStateModel(currentSong: ytm, isPlaying: true),
      );
      addTearDown(player.dispose);

      final created = <_FakeVideoController>[];
      await pumpPlayer(
        tester,
        size: const Size(844, 390),
        player: player,
        song: ytm,
        controllerFactory: (_) {
          final c = _FakeVideoController();
          created.add(c);
          return c;
        },
      );

      expect(
        find.byKey(const ValueKey('player_two_column_layout')),
        findsOneWidget,
      );
      final toggleFinder =
          find.byKey(const ValueKey('player_video_mode_toggle'));
      expect(toggleFinder, findsOneWidget);

      await tester.tap(toggleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.byKey(const ValueKey('player_fake_video_surface')),
        findsOneWidget,
      );
      expect(created, hasLength(1));
      expect(created.first.lastVolume, 0.0);

      // Exit video mode via top header toggle button.
      await tester.tap(toggleFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.byKey(const ValueKey('player_fake_video_surface')),
        findsNothing,
      );
      expect(created.first.disposed, isTrue);
      expect(tester.takeException(), isNull);
    });
  });
}
