import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/lyrics/lrclib_service.dart';
import 'package:paws_music/core/services/lyrics/lyrics_aggregator_service.dart';
import 'package:paws_music/core/services/lyrics/ttml_parser.dart';
import 'package:paws_music/core/services/youtube/sponsorblock_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

String _encodeOriginalXtags() {
  const bytes = <int>[
    0x05, 0x61, 0x63, 0x6f, 0x6e, 0x74, // \x05acont
    0x12, 0x08, // \x12\x08
    0x6f, 0x72, 0x69, 0x67, 0x69, 0x6e, 0x61, 0x6c, // original
  ];
  return base64Url.encode(bytes).replaceAll('=', '');
}

String _encodeDrcXtags({bool includeOriginal = false}) {
  final bytes = <int>[
    if (includeOriginal) ...<int>[
      0x05, 0x61, 0x63, 0x6f, 0x6e, 0x74,
      0x12, 0x08,
      0x6f, 0x72, 0x69, 0x67, 0x69, 0x6e, 0x61, 0x6c,
    ],
    0x03, 0x64, 0x72, 0x63, // \x03drc
    0x12, 0x01, 0x31, // \x12\x011
  ];
  return base64Url.encode(bytes).replaceAll('=', '');
}

Song _makeYtmSong(String videoId, {int durationMs = 180000}) {
  return Song(
    id: 'song_$videoId',
    title: 'Track $videoId',
    artist: 'Artist',
    album: 'Album',
    albumArtist: 'Artist',
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: durationMs,
    filePath: 'ytm://$videoId',
    fileName: '$videoId.webm',
    format: 'WEBM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Non-DRC audio prioritization', () {
    test('isDrcAudioFormat detects isDrc flag and xtags markers', () {
      expect(
        YouTubeMusicService.isDrcAudioFormat({'itag': 251, 'isDrc': true}),
        isTrue,
      );
      expect(
        YouTubeMusicService.isDrcAudioFormat({
          'itag': 251,
          'xtags': 'acont=original:drc=1',
        }),
        isTrue,
      );
      expect(
        YouTubeMusicService.isDrcAudioFormat({
          'itag': 251,
          'xtags': _encodeDrcXtags(includeOriginal: true),
        }),
        isTrue,
      );
      expect(
        YouTubeMusicService.isDrcAudioFormat({
          'itag': 251,
          'isDrc': false,
          'xtags': _encodeOriginalXtags(),
        }),
        isFalse,
      );
      expect(
        YouTubeMusicService.isDrcAudioFormat({'itag': 251}),
        isFalse,
      );
    });

    test('selectOrderedAudioFormats prefers non-DRC over DRC within same tier', () {
      final rawFormats = <Map<String, dynamic>>[
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://example.com/drc-original',
          'isDrc': true,
          'xtags': _encodeDrcXtags(includeOriginal: true),
        },
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://example.com/nodrc-original',
          'xtags': _encodeOriginalXtags(),
        },
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://example.com/nodrc-other',
        },
      ];

      final preferred = YouTubeMusicService.selectOrderedAudioFormats(
        rawFormats,
        preferNonDrc: true,
      );
      expect(preferred[0]['url'], 'https://example.com/nodrc-original');
      expect(preferred[1]['url'], 'https://example.com/drc-original');
      expect(preferred[2]['url'], 'https://example.com/nodrc-other');

      final rawOrder = YouTubeMusicService.selectOrderedAudioFormats(
        rawFormats,
        preferNonDrc: false,
      );
      expect(rawOrder[0]['url'], 'https://example.com/drc-original');
      expect(rawOrder[1]['url'], 'https://example.com/nodrc-original');
    });

    test('falls back to DRC when only DRC stream exists', () {
      final rawFormats = <Map<String, dynamic>>[
        {
          'itag': 251,
          'mimeType': 'audio/webm; codecs="opus"',
          'bitrate': 160000,
          'url': 'https://example.com/only-drc',
          'isDrc': true,
        },
      ];
      final result = YouTubeMusicService.selectOrderedAudioFormats(
        rawFormats,
        preferNonDrc: true,
      );
      expect(result, hasLength(1));
      expect(result.first['url'], 'https://example.com/only-drc');
    });
  });

  group('TtmlParser', () {
    test('converts word-timed TTML into Enhanced LRC parseable by LrcParser', () {
      const ttml = '''
<?xml version="1.0" encoding="UTF-8"?>
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
  <body>
    <div>
      <!-- comment -->
      <p begin="00:00:01.200" end="00:00:04.000">
        <span begin="00:00:01.200" end="00:00:01.800">Hello</span>
        <span begin="00:00:01.900" end="00:00:02.600">world &amp; &#39;friends&#39;</span>
        <span ttm:role="x-trans">Xin chao</span>
      </p>
      <p begin="00:00:05.000" end="00:00:07.500">Plain synced &quot;line&quot;</p>
    </div>
  </body>
</tt>
''';
      final lrc = TtmlParser.toEnhancedLrc(ttml);
      expect(lrc, isNotNull);
      expect(lrc, contains('[00:01.20]<00:01.20>Hello <00:01.90>world & \'friends\'<00:02.60>'));
      expect(lrc, isNot(contains('Xin chao')));
      expect(lrc, contains('[00:05.00]Plain synced "line"'));

      final parsed = LrcParser.parse(lrc!);
      expect(parsed.isSynced, isTrue);
      expect(parsed.lines, hasLength(2));
      expect(parsed.lines.first.hasWordTimings, isTrue);
      expect(parsed.lines.first.words, hasLength(2));
      expect(parsed.lines.first.endTimestamp, const Duration(milliseconds: 2600));
    });

    test('parseTimestamp handles multiple TTML formats and invalid input', () {
      expect(
        TtmlParser.parseTimestamp('01:02:03.450'),
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 450),
      );
      expect(
        TtmlParser.parseTimestamp('02:15.5'),
        const Duration(minutes: 2, seconds: 15, milliseconds: 500),
      );
      expect(TtmlParser.parseTimestamp('12.25s'), const Duration(milliseconds: 12250));
      expect(TtmlParser.parseTimestamp('750ms'), const Duration(milliseconds: 750));
      expect(TtmlParser.parseTimestamp('invalid'), isNull);
      expect(TtmlParser.toEnhancedLrc(''), isNull);
      expect(TtmlParser.toEnhancedLrc('<tt><body></body></tt>'), isNull);
    });
  });

  group('LyricsAggregatorService', () {
    test('returns word-synced Enhanced LRC immediately from LyricsPlus JSON', () async {
      final requestedHosts = <String>[];
      final client = MockClient((req) async {
        requestedHosts.add(req.url.host);
        if (req.url.host == 'lyricsplus.prjktla.my.id') {
          return http.Response(
            jsonEncode({
              'lyrics': [
                {
                  'time': 1000,
                  'duration': 2000,
                  'text': 'Test line',
                  'syllabus': [
                    {'time': 1000, 'duration': 500, 'text': 'Test'},
                    {'time': 1600, 'duration': 800, 'text': 'line'},
                  ],
                },
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final aggregator = LyricsAggregatorService(
        client: client,
        lrcLibService: LrcLibService(client: client),
      );
      addTearDown(aggregator.close);

      final result = await aggregator.fetchLyrics(
        title: 'Test Track (Official Audio)',
        artist: 'Test Artist - Topic',
        durationSeconds: 180,
        videoId: 'abc123',
      );
      expect(result, isNotNull);
      expect(LyricsAggregatorService.scoreLrcQuality(result), 3);
      expect(requestedHosts, contains('lyricsplus.prjktla.my.id'));
      expect(LrcParser.parse(result!).lines.first.hasWordTimings, isTrue);
    });

    test('falls back to BetterLyrics TTML when LyricsPlus fails', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'api.betterlyrics.org') {
          return http.Response(
            jsonEncode({
              'ttml':
                  '<tt><body><p begin="00:00:02.000" end="00:00:04.000"><span begin="00:00:02.000" end="00:00:03.000">Sky</span> <span begin="00:00:03.000" end="00:00:04.000">high</span></p></body></tt>',
            }),
            200,
          );
        }
        return http.Response('', 404);
      });

      final aggregator = LyricsAggregatorService(
        client: client,
        lrcLibService: LrcLibService(client: client),
      );
      addTearDown(aggregator.close);

      final result = await aggregator.fetchLyrics(
        title: 'Sky High',
        artist: 'Artist',
      );
      expect(result, isNotNull);
      expect(LyricsAggregatorService.scoreLrcQuality(result), 3);
      expect(result, contains('<00:02.00>Sky'));
    });

    test('falls back to SimpMusic richSyncLyrics by videoId', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'api-lyrics.simpmusic.org') {
          expect(req.url.path, '/v1/vid999');
          expect(req.headers['user-agent'], 'SimpMusicLyrics/1.0');
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'vote': 1,
                  'plainLyric': 'plain text',
                },
                {
                  'vote': 5,
                  'richSyncLyrics': '[00:01.00]<00:01.00>Best <00:01.50>line',
                },
              ],
            }),
            200,
          );
        }
        return http.Response('', 404);
      });

      final aggregator = LyricsAggregatorService(
        client: client,
        lrcLibService: LrcLibService(client: client),
      );
      addTearDown(aggregator.close);

      final result = await aggregator.fetchLyrics(
        title: 'Best',
        artist: 'Artist',
        videoId: 'vid999',
      );
      expect(result, '[00:01.00]<00:01.00>Best <00:01.50>line');
    });

    test('falls back to LRCLib when word-synced providers miss', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'lrclib.net' && req.url.path == '/api/get') {
          return http.Response(
            jsonEncode({'syncedLyrics': '[00:05.00]Fallback line'}),
            200,
          );
        }
        return http.Response('', 404);
      });

      final aggregator = LyricsAggregatorService(
        client: client,
        lrcLibService: LrcLibService(client: client),
      );
      addTearDown(aggregator.close);

      final result = await aggregator.fetchLyrics(
        title: 'Fallback',
        artist: 'Artist',
      );
      expect(result, '[00:05.00]Fallback line');
    });
  });

  group('SponsorBlockService', () {
    test('uses 4-char SHA-256 prefix, filters videoID and actionType', () async {
      final expectedPrefix = SponsorBlockService.hashPrefixForVideoId('vid123');
      expect(expectedPrefix, hasLength(4));

      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        expect(req.url.host, 'sponsor.ajay.app');
        expect(req.url.path, '/api/skipSegments/$expectedPrefix');
        return http.Response(
          jsonEncode([
            {
              'videoID': 'otherVid',
              'segments': [
                {
                  'UUID': 'u-other',
                  'category': 'sponsor',
                  'actionType': 'skip',
                  'segment': [10, 20],
                },
              ],
            },
            {
              'videoID': 'vid123',
              'segments': [
                {
                  'UUID': 'u-mute',
                  'category': 'sponsor',
                  'actionType': 'mute',
                  'segment': [5, 10],
                },
                {
                  'UUID': 'u-outro',
                  'category': 'outro',
                  'actionType': 'skip',
                  'segment': [100.0, 120.5],
                },
                {
                  'UUID': 'u-intro',
                  'category': 'intro',
                  'actionType': 'skip',
                  'segment': [0, 12.25],
                },
              ],
            },
          ]),
          200,
        );
      });

      final service = SponsorBlockService(client: client);
      addTearDown(service.close);

      final segs1 = await service.fetchSegments('vid123');
      final segs2 = await service.fetchSegments('vid123');
      expect(calls, 1, reason: 'Result should be cached in LRU cache');
      expect(segs1, hasLength(2));
      expect(segs2, segs1);
      expect(segs1[0].uuid, 'u-intro');
      expect(segs1[0].end, const Duration(milliseconds: 12250));
      expect(segs1[1].uuid, 'u-outro');
      expect(segs1[1].end, const Duration(milliseconds: 120500));
    });

    test('caches 404 as empty and does not throw on network errors', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        if (calls == 1) return http.Response('Not found', 404);
        throw http.ClientException('Network down');
      });

      final service = SponsorBlockService(client: client);
      addTearDown(service.close);

      expect(await service.fetchSegments('emptyVid'), isEmpty);
      expect(await service.fetchSegments('emptyVid'), isEmpty);
      expect(calls, 1);

      expect(await service.fetchSegments('errVid'), isEmpty);
      expect(calls, 2);
    });
  });

  group('AudioPlayerService skip silence, A-B loop, SponsorBlock', () {
    late JustAudioTestMock mock;
    late AudioPlayerService service;

    setUpAll(() {
      SharedPreferences.setMockInitialValues({});
      mock = JustAudioTestMock();
      mock.install();
      service = AudioPlayerService.instance;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      YouTubeBackend.instance.streamResolverOverride = (
        videoId, {
        quality = StreamQuality.high,
      }) async {
        return const ResolvedAudioStream(
          url: 'https://example.com/audio.webm',
          format: 'WEBM',
          bitrateKbps: 160,
        );
      };
      await service.clearQueue();
      await service.setSkipSilenceEnabled(false);
      await service.setSponsorBlockEnabled(false);
      service.clearABLoop();
      service.sponsorBlockServiceOverride = null;
      mock.recordedCalls.clear();
    });

    tearDown(() async {
      service.sponsorBlockServiceOverride = null;
      YouTubeBackend.instance.streamResolverOverride = null;
      await service.setSponsorBlockEnabled(false);
      service.clearABLoop();
      await service.clearQueue();
    });

    test('setSkipSilenceEnabled forwards call to just_audio player', () async {
      await service.playQueue([_makeYtmSong('ssVid1')]);
      await pumpEventQueue(times: 10);
      mock.recordedCalls.clear();
      await service.setSkipSilenceEnabled(true);
      await waitUntil(
        () => mock.recordedCalls.any((c) => c.method == 'setSkipSilence'),
        reason: 'setSkipSilence call did not reach just_audio mock',
      );
      expect(service.skipSilenceEnabled, isTrue);
      expect(
        mock.recordedCalls.any(
          (c) =>
              c.method == 'setSkipSilence' &&
              c.args is Map &&
              c.args['enabled'] == true,
        ),
        isTrue,
        reason: 'recorded calls: ${mock.recordedCalls}',
      );
    });

    test('ABLoopState toggles, seeks back past B, and clears on stop', () async {
      await service.playQueue([_makeYtmSong('abVid1')]);
      await pumpEventQueue(times: 10);
      mock.recordedCalls.clear();
      service.toggleABLoopStep(const Duration(seconds: 10));
      expect(service.abLoopState.start, const Duration(seconds: 10));
      expect(service.abLoopState.isActive, isFalse);

      service.toggleABLoopStep(const Duration(seconds: 25));
      expect(service.abLoopState.isActive, isTrue);
      expect(service.abLoopState.end, const Duration(seconds: 25));

      service.handlePositionUpdateForTest(const Duration(seconds: 26));
      await waitUntil(
        () => mock.recordedCalls.any((c) => c.method == 'seek'),
        reason: 'A-B loop seek did not reach just_audio mock',
      );
      final soughtToStart = mock.recordedCalls.any(
        (c) =>
            c.method == 'seek' &&
            c.args is Map &&
            c.args['position'] == const Duration(seconds: 10).inMicroseconds,
      );
      expect(soughtToStart, isTrue, reason: 'recorded calls: ${mock.recordedCalls}');

      await service.stop();
      expect(service.abLoopState.hasStart, isFalse);
    });

    test('SponsorBlock auto-skips each segment UUID once while playing', () async {
      final previousOverride = YouTubeBackend.instance.streamResolverOverride;
      YouTubeBackend.instance.streamResolverOverride = (
        videoId, {
        quality = StreamQuality.high,
      }) async {
        return const ResolvedAudioStream(
          url: 'https://example.com/audio.webm',
          format: 'WEBM',
          bitrateKbps: 160,
        );
      };
      addTearDown(() {
        YouTubeBackend.instance.streamResolverOverride = previousOverride;
      });

      final sbClient = MockClient((req) async {
        return http.Response(
          jsonEncode([
            {
              'videoID': 'sbVid1',
              'segments': [
                {
                  'UUID': 'seg-1',
                  'category': 'intro',
                  'actionType': 'skip',
                  'segment': [5.0, 15.0],
                },
              ],
            },
          ]),
          200,
        );
      });
      final sbService = SponsorBlockService(client: sbClient);
      addTearDown(sbService.close);
      service.sponsorBlockServiceOverride = sbService;

      await service.setSponsorBlockEnabled(true);
      await service.playQueue([_makeYtmSong('sbVid1')]);
      await waitUntil(
        () => service.currentSponsorSegments.length == 1,
        reason: 'SponsorBlock segments did not load',
      );

      expect(service.currentSponsorSegments, hasLength(1));
      mock.recordedCalls.clear();

      service.handlePositionUpdateForTest(const Duration(seconds: 6));
      await waitUntil(
        () => mock.recordedCalls.any((c) => c.method == 'seek'),
        reason: 'SponsorBlock skip seek did not trigger',
      );
      final firstSkip = mock.recordedCalls.where(
        (c) =>
            c.method == 'seek' &&
            c.args is Map &&
            c.args['position'] == const Duration(seconds: 15).inMicroseconds,
      );
      expect(firstSkip, hasLength(1));

      mock.recordedCalls.clear();
      service.handlePositionUpdateForTest(const Duration(seconds: 7));
      await pumpEventQueue(times: 10);
      expect(
        mock.recordedCalls.where((c) => c.method == 'seek'),
        isEmpty,
      );
    });
  });

  group('AdvancedPlaybackNotifier persistence', () {
    test('toggles and persists skipSilence, preferNonDrcAudio, sponsorBlockEnabled', () async {
      SharedPreferences.setMockInitialValues({});
      final mock = JustAudioTestMock()..install();
      expect(mock, isNotNull);

      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(advancedPlaybackSettingsProvider.notifier);
      final initial = container.read(advancedPlaybackSettingsProvider);
      expect(initial.skipSilence, isFalse);
      expect(initial.preferNonDrcAudio, isTrue);
      expect(initial.sponsorBlockEnabled, isFalse);

      notifier.toggleSkipSilence();
      notifier.togglePreferNonDrcAudio();
      notifier.toggleSponsorBlock();
      await pumpEventQueue(times: 10);

      final updated = container.read(advancedPlaybackSettingsProvider);
      expect(updated.skipSilence, isTrue);
      expect(updated.preferNonDrcAudio, isFalse);
      expect(updated.sponsorBlockEnabled, isTrue);
      expect(YouTubeBackend.instance.preferNonDrcAudio, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('adv_skip_silence'), isTrue);
      expect(prefs.getBool('adv_prefer_non_drc_audio'), isFalse);
      expect(prefs.getBool('adv_sponsor_block'), isTrue);

      // Restore default on singleton backend for test isolation.
      YouTubeBackend.instance.setPreferNonDrcAudio(true);
    });
  });
}
