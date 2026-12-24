import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/animation/smooth_playback_position.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/lyrics/instrumental_filter.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/lyrics/lrclib_service.dart';
import 'package:paws_music/core/services/lyrics/lyrics_aggregator_service.dart';
import 'package:paws_music/core/services/media/artwork_disk_cache.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/screens/lyrics/widgets/lyrics_motion_engine.dart';
import 'package:paws_music/widgets/lyric_card_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _makeSong(
  String id, {
  String title = 'Midnight Echo',
  String artist = 'Pawse Band',
  String album = 'Night Drive',
  String? artworkPath,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: artist,
    genre: 'Indie',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 210000,
    filePath: '/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 5000000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _InMemoryLyricsRepository extends LyricsRepository {
  int savedDelayMs = 0;

  @override
  Future<int> getLyricsDelayMs() async => savedDelayMs;

  @override
  Future<void> setLyricsDelayMs(int ms) async {
    savedDelayMs = ms;
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for condition.');
    }
    await pumpEventQueue(times: 5);
    if (predicate()) break;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('InstrumentalFilter', () {
    test('detects Chinese, English, Vietnamese, note-only, and timestamped placeholders', () {
      const placeholders = <String>[
        '纯音乐',
        '请欣赏',
        '纯音乐，请欣赏',
        '[00:00.00]纯音乐，请欣赏',
        '[ti:Track]\n[ar:Artist]\n[00:01.00]<00:01.00>纯音乐 <00:02.00>请欣赏',
        'Instrumental',
        'THIS IS AN INSTRUMENTAL',
        '[00:00.00] (Instrumental)',
        'Nhạc không lời',
        '[00:05.00] nhạc không lời ',
        'Music only',
        '♪',
        '♫ ♪ ♫',
        '[00:10.00]♪\n[00:20.00]...',
        '作曲 : Composer\n纯音乐，请欣赏',
      ];

      for (final sample in placeholders) {
        expect(
          InstrumentalFilter.isPlaceholder(sample),
          isTrue,
          reason: 'Expected placeholder: "$sample"',
        );
      }
    });

    test('preserves real lyrics including ones with interlude music notes', () {
      const realSamples = <String>[
        '',
        '   ',
        'Walking down the quiet street tonight',
        '[00:05.00]We dance under the city lights\n[00:10.00]♪\n[00:18.00]Hold on till morning',
        '[00:02.00]Playing an instrumental groove in my head',
        'Nghe bản nhạc không lời trong mưa rồi nhớ em',
      ];

      for (final sample in realSamples) {
        expect(
          InstrumentalFilter.isPlaceholder(sample),
          isFalse,
          reason: 'Expected real/non-placeholder: "$sample"',
        );
      }
    });
  });

  group('LyricsAggregatorService instrumental filtering', () {
    test('scores instrumental placeholders as 0', () {
      expect(LyricsAggregatorService.scoreLrcQuality('[00:00.00]纯音乐，请欣赏'), 0);
      expect(LyricsAggregatorService.scoreLrcQuality('[00:00.00]<00:00.00>Instrumental'), 0);
      expect(LyricsAggregatorService.scoreLrcQuality('Nhạc không lời'), 0);
      expect(LyricsAggregatorService.scoreLrcQuality('♪ ♫ ...'), 0);
      expect(LyricsAggregatorService.scoreLrcQuality('[00:00.00]   '), 0);
      expect(LyricsAggregatorService.scoreLrcQuality('[00:05.00]Real lyric line'), 2);
    });

    test('rejects placeholder from LyricsPlus and falls back to real LRCLib lyrics', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'lyricsplus.prjktla.my.id') {
          return http.Response(
            jsonEncode({
              'lyrics': [
                {
                  'time': 0,
                  'duration': 5000,
                  'text': '纯音乐，请欣赏',
                  'syllabus': [
                    {'time': 0, 'duration': 2000, 'text': '纯音乐，'},
                    {'time': 2000, 'duration': 2000, 'text': '请欣赏'},
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'lrclib.net' && req.url.path == '/api/get') {
          return http.Response(
            jsonEncode({'syncedLyrics': '[00:04.00]Real synced verse'}),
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
        title: 'Track',
        artist: 'Artist',
        videoId: 'vid1',
      );
      expect(result, '[00:04.00]Real synced verse');
    });

    test('returns null when every provider returns an instrumental placeholder', () async {
      final client = MockClient((req) async {
        if (req.url.host == 'api-lyrics.simpmusic.org') {
          return http.Response(
            jsonEncode({
              'success': true,
              'data': [
                {
                  'vote': 99,
                  'richSyncLyrics': '[00:00.00]<00:00.00>This is an instrumental',
                },
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'lrclib.net') {
          return http.Response(
            jsonEncode({'plainLyrics': 'Nhạc không lời'}),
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
        title: 'Beat Tape',
        artist: 'Producer',
        videoId: 'beat1',
      );
      expect(result, isNull);
    });
  });

  group('PawsAudioHandler live lyrics in notification', () {
    late JustAudioTestMock justAudioMock;
    late Directory tempDir;
    late ArtworkDiskCache diskCache;
    late PawsAudioHandler handler;

    setUpAll(() {
      SharedPreferences.setMockInitialValues({});
      justAudioMock = JustAudioTestMock()..install();
    });

    setUp(() async {
      expect(justAudioMock, isNotNull);
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('paws_live_lyric_test_');
      diskCache = ArtworkDiskCache(
        cacheDirProvider: () async => Directory(p.join(tempDir.path, 'cache')),
        httpClient: MockClient((_) async => http.Response('', 404)),
      );
      final resolver = NotificationArtworkResolver(
        artworkDiskCache: diskCache,
        fallbackFileProvider: () async => File(p.join(tempDir.path, 'fb.png')),
        assetBytesLoader: () async => Uint8List.fromList([1, 2, 3, 4]),
      );
      await AudioPlayerService.instance.ensureInitialized();
      await AudioPlayerService.instance.applyPlaybackSettings(
        enableNotification: true,
        autoPlay: false,
        rememberQueue: false,
      );
      await AudioPlayerService.instance.clearQueue();
      handler = PawsAudioHandler(
        playerService: AudioPlayerService.instance,
        artworkResolver: resolver,
      );
    });

    tearDown(() async {
      await handler.dispose();
      await diskCache.waitForPendingIo();
      await AudioPlayerService.instance.clearQueue();
      if (await tempDir.exists()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    test('deduplicates identical lines, skips placeholders, and restores artist on clear/pause', () async {
      final songA = _makeSong('la_1', artist: 'Original Artist A');
      final songB = _makeSong('la_2', artist: 'Original Artist B');
      await AudioPlayerService.instance.setQueue([songA, songB], startIndex: 0);
      await handler.play();
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.isPlaying &&
            handler.mediaItem.valueOrNull?.id == songA.id &&
            handler.mediaItem.valueOrNull?.artUri != null,
      );

      final emittedArtists = <String?>[];
      final sub = handler.mediaItem.listen((item) {
        if (item != null) emittedArtists.add(item.artist);
      });
      addTearDown(sub.cancel);
      await pumpEventQueue(times: 5);
      emittedArtists.clear();

      // First live lyric line updates artist once.
      handler.updateLiveLyricLine('First sung lyric');
      // Identical repeat must NOT emit duplicate MediaItem update.
      handler.updateLiveLyricLine('First sung lyric');
      handler.updateLiveLyricLine('  First sung lyric  ');
      await pumpEventQueue(times: 5);
      expect(emittedArtists, ['First sung lyric']);

      // Instrumental placeholder clears back to original artist.
      handler.updateLiveLyricLine('♪');
      await pumpEventQueue(times: 5);
      expect(emittedArtists.last, 'Original Artist A');
      expect(emittedArtists, ['First sung lyric', 'Original Artist A']);

      // Set a live line again, then verify pause restores original artist.
      handler.updateLiveLyricLine('Chorus drops loud');
      await pumpEventQueue(times: 5);
      expect(handler.mediaItem.valueOrNull?.artist, 'Chorus drops loud');

      await handler.pause();
      await _waitUntil(() => !AudioPlayerService.instance.currentState.isPlaying);
      await pumpEventQueue(times: 5);
      expect(handler.mediaItem.valueOrNull?.artist, 'Original Artist A');

      // Resume -> set line -> clearLiveLyricLine restores immediately.
      await handler.play();
      await _waitUntil(() => AudioPlayerService.instance.currentState.isPlaying);
      handler.updateLiveLyricLine('Bridge line');
      await pumpEventQueue(times: 5);
      expect(handler.mediaItem.valueOrNull?.artist, 'Bridge line');

      handler.clearLiveLyricLine();
      await pumpEventQueue(times: 5);
      expect(handler.mediaItem.valueOrNull?.artist, 'Original Artist A');

      // Track change publishes new track's real artist cleanly.
      handler.updateLiveLyricLine('Outro line');
      await handler.skipToNext();
      await _waitUntil(() => handler.mediaItem.valueOrNull?.id == songB.id);
      expect(handler.mediaItem.valueOrNull?.artist, 'Original Artist B');
    });
  });

  group('Per-output lyrics delay & Bluetooth auto-offset', () {
    test('readAudioOutputInfo parses MethodChannel map and fails safe on error', () async {
      const channel = MethodChannel('test.device_info');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'getAudioOutputInfo');
        return <String, dynamic>{
          'outputKey': 'bluetooth:AirPods',
          'isBluetooth': true,
          'estimatedLatencyMs': 185,
        };
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bt = await readAudioOutputInfo(channel: channel);
      expect(bt.outputKey, 'bluetooth:AirPods');
      expect(bt.isBluetooth, isTrue);
      expect(bt.estimatedLatencyMs, 185);

      // Fail-safe fallback when channel throws.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        throw MissingPluginException('not implemented');
      });
      final fallback = await readAudioOutputInfo(channel: channel);
      expect(fallback.outputKey, 'speaker');
      expect(fallback.isBluetooth, isFalse);
      expect(fallback.estimatedLatencyMs, 0);
    });

    test('computes effective delay and persists per-output map in SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({
        SettingsRepository.keyLyricsDelayPerOutput:
            jsonEncode({'speaker': 0, 'bluetooth:AirPods': 50}),
        SettingsRepository.keyAutoBluetoothLyricsOffset: true,
      });

      expect(
        computeEffectiveLyricsDelayMs(
          perOutputDelays: const {'bluetooth:AirPods': 50},
          fallbackDelayMs: 0,
          output: const AudioOutputInfo(
            outputKey: 'bluetooth:AirPods',
            isBluetooth: true,
            estimatedLatencyMs: 180,
          ),
          autoBluetoothOffset: true,
        ),
        230,
      );
      expect(
        computeEffectiveLyricsDelayMs(
          perOutputDelays: const {'bluetooth:AirPods': 50},
          fallbackDelayMs: 0,
          output: const AudioOutputInfo(
            outputKey: 'bluetooth:AirPods',
            isBluetooth: true,
            estimatedLatencyMs: 180,
          ),
          autoBluetoothOffset: false,
        ),
        50,
      );

      final fakeRepo = _InMemoryLyricsRepository();
      final container = ProviderContainer(
        overrides: [
          lyricsRepositoryProvider.overrideWithValue(fakeRepo),
          audioOutputInfoReaderProvider.overrideWithValue(
            () async => const AudioOutputInfo(
              outputKey: 'bluetooth:AirPods',
              isBluetooth: true,
              estimatedLatencyMs: 180,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Resolve async output info + saved prefs.
      await container.read(audioOutputInfoProvider.future);
      container.read(lyricsDelayPerOutputProvider);
      container.read(autoBluetoothLyricsOffsetProvider);
      await pumpEventQueue(times: 10);

      expect(container.read(lyricsDelayMsProvider), 50);
      expect(container.read(effectiveLyricsDelayMsProvider), 230);

      // Manual adjust persists under active output key without overwriting BT offset.
      await container.read(lyricsDelayMsProvider.notifier).adjust(100);
      await pumpEventQueue(times: 5);
      expect(container.read(lyricsDelayMsProvider), 150);
      expect(container.read(effectiveLyricsDelayMsProvider), 330);

      final prefs = await SharedPreferences.getInstance();
      final savedMap = jsonDecode(
        prefs.getString(SettingsRepository.keyLyricsDelayPerOutput) ?? '{}',
      ) as Map<String, dynamic>;
      expect(savedMap['bluetooth:AirPods'], 150);
      expect(savedMap['speaker'], 0);
    });
  });

  group('Duet & background vocal parsing/rendering', () {
    test('parses v2: duet markers and standalone/trailing background vocals', () {
      final duet = LyricsMotionEngine.parseLyricDisplay('v2: Meet me at dawn');
      expect(duet.isDuetSecondary, isTrue);
      expect(duet.mainText, 'Meet me at dawn');
      expect(duet.backgroundVocals, isEmpty);
      expect(duet.isBackgroundOnly, isFalse);

      final trailing =
          LyricsMotionEngine.parseLyricDisplay('v2: Stay close (oh yeah) (tonight)');
      expect(trailing.isDuetSecondary, isTrue);
      expect(trailing.mainText, 'Stay close');
      expect(trailing.backgroundVocals, ['oh yeah', 'tonight']);
      expect(trailing.isBackgroundOnly, isFalse);

      final standalone = LyricsMotionEngine.parseLyricDisplay('(ooh, ah)');
      expect(standalone.isDuetSecondary, isFalse);
      expect(standalone.isBackgroundOnly, isTrue);
      expect(standalone.backgroundVocals, ['ooh, ah']);

      final plain = LyricsMotionEngine.parseLyricDisplay('Regular lyric line');
      expect(plain.isDuetSecondary, isFalse);
      expect(plain.mainText, 'Regular lyric line');
      expect(plain.backgroundVocals, isEmpty);
      expect(plain.hasPrefix, isFalse);
    });

    testWidgets('renders v2 right-aligned, bg vocals smaller/italic, and fires onLongPressLine', (tester) async {
      const lrc = '''
[00:02.00]Lead singer line
[00:05.00]v2: Duet reply line (echo echo)
[00:09.00](soft backing ooh)
''';
      final parsed = LrcParser.parse(lrc);
      final controller = SmoothPlaybackPositionController(
        vsync: tester,
        initialPosition: const Duration(seconds: 6),
        initialDuration: const Duration(seconds: 30),
        initialIsPlaying: false,
      );
      addTearDown(controller.dispose);
      int? longPressedIndex;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.oledDarkTheme,
          home: Scaffold(
            body: LyricsMotionEngine(
              lyrics: parsed,
              positionController: controller,
              onLongPressLine: (index) => longPressedIndex = index,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Raw "v2:" prefix is stripped from visible output.
      expect(find.textContaining('v2:'), findsNothing);
      expect(find.text('Duet reply line'), findsOneWidget);
      expect(find.text('(echo echo)'), findsOneWidget);
      expect(find.text('(soft backing ooh)'), findsOneWidget);

      final duetAlign = tester.widget<Text>(find.text('Duet reply line')).textAlign;
      expect(duetAlign, TextAlign.right);

      final bgStyle = tester.widget<Text>(find.text('(echo echo)')).style;
      expect(bgStyle?.fontStyle, FontStyle.italic);

      await tester.longPress(find.text('Lead singer line'));
      await tester.pump();
      expect(longPressedIndex, 0);
    });
  });

  group('LyricCardSheet', () {
    testWidgets('selects 1-4 consecutive lines, switches themes, and renders cleanly in EN & VI', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final song = _makeSong('card_1', title: 'City Lights', artist: 'M83');
      const lines = <String>[
        'Line one in the night',
        'Line two by the river',
        'Line three under stars',
        'Line four heading home',
        'Line five after dawn',
      ];

      Future<void> tapLine(String text) async {
        final finder = find.text(text).last;
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      for (final lang in [AppLanguage.en, AppLanguage.vi]) {
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(lang),
            overrides: [
              appStringsProvider.overrideWithValue(AppStrings.of(lang)),
            ],
            child: MaterialApp(
              theme: AppTheme.oledDarkTheme,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: LyricCardSheet(
                    song: song,
                    lines: lines,
                    initialIndex: 0,
                    accentColor: const Color(0xFF65E9D4),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text(lang == AppLanguage.vi ? '1/4 dòng' : '1/4 lines'), findsOneWidget);

        // Extend consecutive selection up to 4 lines.
        await tapLine('Line two by the river');
        await tapLine('Line three under stars');
        await tapLine('Line four heading home');
        expect(find.text(lang == AppLanguage.vi ? '4/4 dòng' : '4/4 lines'), findsOneWidget);

        // Tapping a 5th line resets to single line so selection stays <= 4.
        await tapLine('Line five after dawn');
        expect(find.text(lang == AppLanguage.vi ? '1/4 dòng' : '1/4 lines'), findsOneWidget);

        // Switch card themes cleanly.
        await tapLine(lang == AppLanguage.vi ? 'Sáng' : 'Light');
        await tapLine(lang == AppLanguage.vi ? 'Tối' : 'Obsidian');
        expect(tester.takeException(), isNull);
      }
    });
  });
}
