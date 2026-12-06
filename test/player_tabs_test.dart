import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/metadata/song_credits_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/providers/song_credits_provider.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/screens/player/tabs/player_credits_tab.dart';
import 'package:paws_music/screens/player/tabs/player_effects_tab.dart';
import 'package:paws_music/screens/player/tabs/player_queue_tab.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyAudioPlayerService implements AudioPlayerService {
  final BehaviorSubject<PlayerStateModel> _subject =
      BehaviorSubject<PlayerStateModel>.seeded(const PlayerStateModel());

  int? lastPlayedIndex;
  final List<(int, int)> reorderedPairs = [];
  double? lastSpeed;
  double? lastPitch;
  EqualizerState? lastEqualizerState;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  void emitState(PlayerStateModel next) {
    _subject.add(next);
  }

  @override
  Future<void> playIndex(int index) async {
    lastPlayedIndex = index;
    final queue = _subject.value.queue;
    if (index >= 0 && index < queue.length) {
      _subject.add(
        _subject.value.copyWith(
          currentSong: queue[index],
          currentIndex: index,
          isPlaying: true,
        ),
      );
    }
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    reorderedPairs.add((oldIndex, newIndex));
    final list = List<Song>.from(_subject.value.queue);
    if (oldIndex < 0 || oldIndex >= list.length) return;
    final target = newIndex.clamp(0, list.length - 1);
    final item = list.removeAt(oldIndex);
    list.insert(target, item);
    final curId = _subject.value.currentSong?.id;
    final curIdx = curId == null ? 0 : list.indexWhere((s) => s.id == curId);
    _subject.add(
      _subject.value.copyWith(
        queue: List.unmodifiable(list),
        currentIndex: curIdx >= 0 ? curIdx : 0,
      ),
    );
  }

  @override
  Future<void> setSpeed(double speed) async {
    lastSpeed = speed;
    _subject.add(_subject.value.copyWith(speed: speed));
  }

  @override
  Future<void> setPitch(double pitch) async {
    lastPitch = pitch;
    _subject.add(_subject.value.copyWith(pitch: pitch));
  }

  @override
  Future<void> applyEqualizerState(EqualizerState eqState) async {
    lastEqualizerState = eqState;
  }

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FixedAppLanguageNotifier extends AppLanguageNotifier {
  _FixedAppLanguageNotifier(this._language);

  final AppLanguage _language;

  @override
  Future<AppLanguage> build() async => _language;
}

class _FakeLyricsRepository extends LyricsRepository {
  int savedDelayMs = 0;

  @override
  Future<int> getLyricsDelayMs() async => savedDelayMs;

  @override
  Future<void> setLyricsDelayMs(int ms) async {
    savedDelayMs = ms.clamp(-3000, 3000);
  }

  @override
  Future<ParsedLyrics?> getLyricsForSong(
    Song song, {
    bool autoFetchOnline = false,
  }) async =>
      null;
}

Song _makeSong(
  String id, {
  String title = 'Midnight Horizon',
  String artist = 'Pawse Ensemble',
  String album = 'OLED Sessions',
  String albumArtist = 'Pawse Studio',
  String genre = 'Electronic',
  int year = 2026,
  String filePath = '/music/track.flac',
  String format = 'FLAC',
  int bitrate = 1411,
  int sampleRate = 44100,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    genre: genre,
    year: year,
    trackNumber: 1,
    discNumber: 1,
    duration: 215000,
    filePath: filePath,
    fileName: '$id.flac',
    format: format,
    bitrate: bitrate,
    sampleRate: sampleRate,
    fileSize: 28000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _SpyAudioPlayerService spyPlayer;
  late _FakeLyricsRepository fakeLyricsRepo;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_player_tabs'};
        }
        return {};
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SleepTimerService.instance.cancel();
    spyPlayer = _SpyAudioPlayerService();
    fakeLyricsRepo = _FakeLyricsRepository();
  });

  tearDown(() {
    SleepTimerService.instance.cancel();
    spyPlayer.dispose();
  });

  Future<void> setViewport(
    WidgetTester tester, {
    required Size physicalSize,
    required double dpr,
  }) async {
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
  }

  Widget buildTabHarness(
    Widget child, {
    Key? scopeKey,
    AppLanguage language = AppLanguage.en,
    List<dynamic> extraOverrides = const [],
  }) {
    return ProviderScope(
      key: scopeKey,
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(spyPlayer),
        lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
        appLanguageProvider.overrideWith(
          () => _FixedAppLanguageNotifier(language),
        ),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        theme: AppTheme.oledDarkTheme,
        home: Scaffold(
          backgroundColor: const Color(0xFF282019),
          body: SizedBox.expand(child: child),
        ),
      ),
    );
  }

  group('LyricsDelayNotifier', () {
    test('setDelay clamps to -3000..3000, updates state, and persists', () async {
      final container = ProviderContainer(
        overrides: [
          lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(lyricsDelayMsProvider.notifier);

      await notifier.setDelay(850);
      expect(container.read(lyricsDelayMsProvider), 850);
      expect(fakeLyricsRepo.savedDelayMs, 850);

      await notifier.setDelay(9999);
      expect(container.read(lyricsDelayMsProvider), 3000);
      expect(fakeLyricsRepo.savedDelayMs, 3000);

      await notifier.setDelay(-9999);
      expect(container.read(lyricsDelayMsProvider), -3000);
      expect(fakeLyricsRepo.savedDelayMs, -3000);
    });
  });

  group('PlayerQueueTab', () {
    testWidgets(
      'renders Now Playing, Up Next album header, taps item to play, and drags to reorder',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );

        final songs = [
          _makeSong('s0', title: 'Sao Em Vo Tinh', artist: 'ICM, Jack', album: 'Kekekeke'),
          _makeSong('s1', title: 'Doi Loi', artist: 'Hoang Dung', album: 'Kekekeke'),
          _makeSong('s2', title: 'Tron Chay', artist: 'Obito, Shiki', album: 'Kekekeke'),
          _makeSong('s3', title: 'Bong Hoa Dep Nhat', artist: 'Quan A.P', album: 'Kekekeke'),
        ];
        spyPlayer.emitState(
          PlayerStateModel(
            currentSong: songs[0],
            queue: songs,
            currentIndex: 0,
            isPlaying: true,
          ),
        );

        await tester.pumpWidget(
          buildTabHarness(
            PlayerQueueTab(currentSong: songs[0]),
            language: AppLanguage.vi,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Đang phát'), findsOneWidget);
        expect(find.text('Sao Em Vo Tinh'), findsOneWidget);
        expect(find.text('Tiếp theo từ: Kekekeke'), findsOneWidget);
        expect(find.text('Doi Loi'), findsOneWidget);
        expect(find.text('Tron Chay'), findsOneWidget);
        expect(find.byIcon(Icons.drag_indicator_rounded), findsNWidgets(3));

        // Drag first upcoming item ('Doi Loi', queue idx 1) down past remaining items
        final firstHandle = find.byIcon(Icons.drag_indicator_rounded).first;
        await tester.drag(firstHandle, const Offset(0, 120));
        await tester.pumpAndSettle();

        expect(spyPlayer.reorderedPairs, isNotEmpty);
        expect(spyPlayer.reorderedPairs.first.$1, 1);

        // Tap 'Bong Hoa Dep Nhat' to play its updated queue index
        final expectedIdx = spyPlayer.currentState.queue
            .indexWhere((s) => s.title == 'Bong Hoa Dep Nhat');
        expect(expectedIdx, isNonNegative);
        await tester.tap(find.text('Bong Hoa Dep Nhat'));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastPlayedIndex, expectedIdx);
      },
    );

    testWidgets(
      'renders EN labels cleanly on compact 800x600 viewport without overflow',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(800, 600),
          dpr: 1.0,
        );

        final songs = [
          _makeSong('s0', title: 'Track Alpha', artist: 'Artist One', album: 'Night Tape'),
          _makeSong('s1', title: 'Track Beta', artist: 'Artist Two', album: 'Night Tape'),
        ];
        spyPlayer.emitState(
          PlayerStateModel(
            currentSong: songs[0],
            queue: songs,
            currentIndex: 0,
          ),
        );

        await tester.pumpWidget(
          buildTabHarness(
            PlayerQueueTab(currentSong: songs[0]),
            language: AppLanguage.en,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Now Playing'), findsOneWidget);
        expect(find.text('Up next from: Night Tape'), findsOneWidget);
        expect(find.text('Track Beta'), findsOneWidget);
      },
    );

    testWidgets(
      'handles empty upcoming queue gracefully when on last track',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );

        final onlySong = _makeSong('last', title: 'Solo Track', artist: 'Soloist', album: '');
        spyPlayer.emitState(
          PlayerStateModel(
            currentSong: onlySong,
            queue: [onlySong],
            currentIndex: 0,
          ),
        );

        await tester.pumpWidget(
          buildTabHarness(
            PlayerQueueTab(currentSong: onlySong),
            language: AppLanguage.en,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Now Playing'), findsOneWidget);
        expect(find.text('Solo Track'), findsOneWidget);
        expect(find.text('Up next from: Queue'), findsOneWidget);
        expect(find.text('No upcoming tracks in queue'), findsOneWidget);
      },
    );
  });

  group('PlayerEffectsTab', () {
    testWidgets(
      'applies presets, updates sliders, resets values, opens EQ, and controls SleepTimerService in VI and EN',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );

        var openedEqCount = 0;

        await tester.pumpWidget(
          buildTabHarness(
            PlayerEffectsTab(
              accentColor: const Color(0xFFD98448),
              onOpenEqualizer: () => openedEqCount++,
            ),
            language: AppLanguage.vi,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('CẤU HÌNH SẴN'), findsOneWidget);
        expect(find.text('Nguyên bản'), findsOneWidget);
        expect(find.text('TỐC ĐỘ'), findsOneWidget);
        expect(find.text('1,00×'), findsOneWidget);
        expect(find.text('CAO ĐỘ'), findsOneWidget);
        expect(find.text('+0,0 st'), findsOneWidget);
        expect(find.text('ĐỘ VANG'), findsOneWidget);
        expect(find.text('Tắt'), findsNWidgets(2)); // Reverb + Sleep Timer Off
        expect(find.text('ĐỘ TRỄ LỜI BÀI HÁT'), findsOneWidget);
        expect(find.text('+0,00 s'), findsOneWidget);
        expect(find.text('Hẹn giờ tắt'), findsOneWidget);

        // Tap Slowed + Reverb preset
        await tester.tap(find.text('Slowed + Reverb'));
        await tester.pumpAndSettle();

        expect(spyPlayer.lastSpeed, closeTo(0.85, 0.001));
        expect(
          spyPlayer.lastPitch,
          closeTo(math.pow(2.0, -2.2 / 12.0).toDouble(), 0.005),
        );
        expect(find.text('0,85×'), findsOneWidget);
        expect(find.text('-2,2 st'), findsOneWidget);
        expect(find.text('45%'), findsOneWidget);

        // Tap Deep Slowed preset (scroll horizontally if needed)
        await tester.ensureVisible(find.text('Deep Slowed'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Deep Slowed'));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastSpeed, closeTo(0.78, 0.001));
        expect(find.text('55%'), findsOneWidget);

        // Tap Nightcore and then Original
        await tester.ensureVisible(find.text('Nightcore'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nightcore'));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastSpeed, closeTo(1.25, 0.001));
        expect(find.text('+3,4 st'), findsOneWidget);

        await tester.ensureVisible(find.text('Nguyên bản'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Nguyên bản'));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastSpeed, closeTo(1.0, 0.001));
        expect(find.text('+0,0 st'), findsOneWidget);

        // Drag Speed, Pitch, Reverb, and Lyrics Delay sliders and reset each
        final sliders = find.byType(Slider);
        expect(sliders, findsNWidgets(4));

        await tester.drag(sliders.at(0), const Offset(60, 0));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastSpeed, isNot(closeTo(1.0, 0.01)));
        await tester.tap(find.text('Đặt lại').at(0));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastSpeed, closeTo(1.0, 0.001));
        expect(find.text('1,00×'), findsOneWidget);

        await tester.drag(sliders.at(1), const Offset(60, 0));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastPitch, isNot(closeTo(1.0, 0.01)));
        await tester.tap(find.text('Đặt lại').at(1));
        await tester.pumpAndSettle();
        expect(spyPlayer.lastPitch, closeTo(1.0, 0.001));
        expect(find.text('+0,0 st'), findsOneWidget);

        await tester.drag(sliders.at(2), const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(find.text('Tắt'), findsOneWidget); // only sleep timer Off remains
        await tester.tap(find.text('Đặt lại').at(2));
        await tester.pumpAndSettle();
        expect(find.text('Tắt'), findsNWidgets(2));

        await tester.drag(sliders.at(3), const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.savedDelayMs, isNot(0));

        // Reset Lyrics Delay (fourth Đặt lại button)
        await tester.tap(find.text('Đặt lại').at(3));
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.savedDelayMs, 0);
        expect(find.text('+0,00 s'), findsOneWidget);

        // Tap 5-Band EQ button
        await tester.tap(find.text('EQ 5 băng'));
        await tester.pumpAndSettle();
        expect(openedEqCount, 1);

        // Tap Sleep Timer 15 phút
        await tester.ensureVisible(find.text('15 phút'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('15 phút'));
        await tester.pump();
        expect(SleepTimerService.instance.isActive, isTrue);
        expect(SleepTimerService.instance.remaining?.inMinutes, 15);

        // Tap Tắt (sleep timer off - last Tắt pill)
        await tester.ensureVisible(find.text('Tắt').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tắt').last);
        await tester.pump();
        expect(SleepTimerService.instance.isActive, isFalse);
      },
    );

    testWidgets(
      'renders English labels and decimal formatting cleanly on 800x600 without overflow',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(800, 600),
          dpr: 1.0,
        );

        await tester.pumpWidget(
          buildTabHarness(
            PlayerEffectsTab(
              accentColor: Colors.amber,
              onOpenEqualizer: () {},
            ),
            language: AppLanguage.en,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('PRESETS'), findsOneWidget);
        expect(find.text('Original'), findsOneWidget);
        expect(find.text('SPEED'), findsOneWidget);
        expect(find.text('1.00×'), findsOneWidget);
        expect(find.text('PITCH'), findsOneWidget);
        expect(find.text('+0.0 st'), findsOneWidget);
        expect(find.text('REVERB'), findsOneWidget);
        expect(find.text('5-Band EQ'), findsOneWidget);
        expect(find.text('LYRICS DELAY'), findsOneWidget);
        expect(find.text('+0.00 s'), findsOneWidget);
        expect(find.text('Sleep Timer'), findsOneWidget);
        expect(find.text('Off'), findsNWidgets(2));
        expect(find.text('Reset'), findsNWidgets(4));
      },
    );
  });

  group('PlayerCreditsTab', () {
    testWidgets(
      'renders only Artists, Songwriters, Producers, and 311synd. in VI and EN without Driving Mode or overflow',
      (tester) async {
        final song = _makeSong(
          'c1',
          title: 'Sao Em Vo Tinh',
          artist: 'ICM, và, Jack ft. Guest Artist',
          album: 'Kekekeke',
          albumArtist: 'ICM Entertainment & Trinh Tran Phuong Tuan',
          genre: 'V-Pop',
          year: 2019,
          filePath: 'ytm://abc123',
          format: 'OPUS',
          bitrate: 160,
          sampleRate: 48000,
        );
        const resolvedCredits = SongCredits(
          artists: ['ICM', 'Jack', 'Guest Artist'],
          songwriters: ['Trịnh Trần Phương Tuấn'],
          producers: ['K-ICM'],
        );

        // Vietnamese on 1080x2400
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );
        await tester.pumpWidget(
          buildTabHarness(
            PlayerCreditsTab(song: song),
            scopeKey: const ValueKey('credits_vi'),
            language: AppLanguage.vi,
            extraOverrides: [
              songCreditsProvider(song)
                  .overrideWith((ref) async => resolvedCredits),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Nghệ sĩ:'), findsOneWidget);
        expect(find.text('ICM'), findsOneWidget);
        expect(find.text('Jack'), findsOneWidget);
        expect(find.text('Guest Artist'), findsOneWidget);
        expect(find.text('Nhạc sĩ:'), findsOneWidget);
        expect(find.text('Trịnh Trần Phương Tuấn'), findsOneWidget);
        expect(find.text('Nhà sản xuất:'), findsOneWidget);
        expect(find.text('K-ICM'), findsOneWidget);
        expect(find.text('Bên cung cấp dữ liệu âm nhạc:'), findsOneWidget);
        expect(find.text('311synd.'), findsOneWidget);
        expect(find.text('Album:'), findsNothing);
        expect(find.text('Thể loại & Năm:'), findsNothing);
        expect(find.text('Chất lượng âm thanh:'), findsNothing);
        expect(find.text('Sửa thẻ bài hát'), findsNothing);
        expect(find.text('Chế độ lái xe'), findsNothing);

        // English on compact 800x600 with unavailable writers/producers (never fabricated)
        final localNoCreditsSong = song.copyWith(
          id: 'c2',
          filePath: '/music/local.flac',
        );
        const partialCredits = SongCredits(
          artists: ['ICM', 'Jack'],
          songwriters: [],
          producers: [],
        );

        await setViewport(
          tester,
          physicalSize: const Size(800, 600),
          dpr: 1.0,
        );
        await tester.pumpWidget(
          buildTabHarness(
            PlayerCreditsTab(song: localNoCreditsSong),
            scopeKey: const ValueKey('credits_en'),
            language: AppLanguage.en,
            extraOverrides: [
              songCreditsProvider(localNoCreditsSong)
                  .overrideWith((ref) async => partialCredits),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Artists:'), findsOneWidget);
        expect(find.text('Songwriters:'), findsOneWidget);
        expect(find.text('Producers:'), findsOneWidget);
        expect(find.text('Not available'), findsNWidgets(2));
        expect(find.text('Music data provider:'), findsOneWidget);
        expect(find.text('311synd.'), findsOneWidget);
        expect(find.text('Tag Editor'), findsNothing);
        expect(find.text('Driving Mode'), findsNothing);
      },
    );
  });
}
