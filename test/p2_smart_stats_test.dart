import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/playback_tracker.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/smart_playlist_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/playlists/playlists_screen.dart';
import 'package:paws_music/screens/statistics/statistics_screen.dart';
import 'package:paws_music/widgets/listening_activity_chart.dart';
import 'package:paws_music/widgets/loading_skeletons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

class _RecordingPlaybackPositionRepository extends PlaybackPositionRepository {
  _RecordingPlaybackPositionRepository(super.db);

  final List<({String songId, int positionMs})> saves = [];

  @override
  Future<void> savePosition(String songId, int positionMs) async {
    saves.add((songId: songId, positionMs: positionMs));
    await super.savePosition(songId, positionMs);
  }
}

class _FakeTimer implements Timer {
  _FakeTimer.oneShot(this._onOneShot) : _periodicCallback = null;
  _FakeTimer.periodic(this._periodicCallback) : _onOneShot = null;

  final void Function()? _onOneShot;
  final void Function(Timer)? _periodicCallback;
  bool _active = true;
  int _tick = 0;

  @override
  bool get isActive => _active;

  @override
  int get tick => _tick;

  void fire() {
    if (!_active) return;
    _tick++;
    if (_periodicCallback != null) {
      _periodicCallback(this);
    } else {
      _active = false;
      _onOneShot?.call();
    }
  }

  @override
  void cancel() {
    _active = false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late HistoryRepository historyRepo;
  late _RecordingPlaybackPositionRepository positionRepo;

  final justAudioMock = JustAudioTestMock();

  Song makeSong(
    String id, {
    String? title,
    String? artist,
    String? album,
    String? genre,
    String? filePath,
    int duration = 180000,
    int playCount = 0,
    bool isFavorite = false,
    DateTime? dateAdded,
  }) {
    return Song(
      id: id,
      title: title ?? 'Track $id',
      artist: artist ?? 'Artist $id',
      album: album ?? 'Album $id',
      albumArtist: artist ?? 'Artist $id',
      genre: genre ?? 'Pop',
      year: 2025,
      trackNumber: 1,
      discNumber: 1,
      duration: duration,
      filePath: filePath ?? '/storage/music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: null,
      dateAdded: dateAdded ?? DateTime(2026, 12, 1),
      lastPlayed: null,
      playCount: playCount,
      isFavorite: isFavorite,
    );
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    AudioPlayerService.instance;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    playlistRepo = PlaylistRepository(db);
    historyRepo = HistoryRepository(db);
    positionRepo = _RecordingPlaybackPositionRepository(db);
  });

  tearDown(() async {
    await AudioPlayerService.instance.clearQueue();
    await db.close();
  });

  Widget wrapScope(
    Widget child, {
    ThemeData? theme,
    List<dynamic> extraOverrides = const [],
  }) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        historyRepositoryProvider.overrideWithValue(historyRepo),
        playbackPositionRepositoryProvider.overrideWithValue(positionRepo),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: child,
      ),
    );
  }

  group('#8 SmartPlaylistRepository & Broken Track Filtering', () {
    test('filters out broken tracks (duration <= 0 or empty filePath)', () async {
      await songRepo.upsertSongs([
        makeSong('valid_1', playCount: 5, isFavorite: true, duration: 350000),
        makeSong('broken_dur', playCount: 50, isFavorite: true, duration: 0),
        makeSong('broken_neg', playCount: 40, duration: -100),
        makeSong('broken_path', playCount: 30, filePath: '   ', duration: 350000),
      ]);

      final smartRepo = SmartPlaylistRepository(songRepo);
      final playlists = await smartRepo.getSmartPlaylists();

      for (final sp in playlists) {
        expect(sp.songs.map((s) => s.id), ['valid_1']);
      }
    });

    test('evaluates SmartPlaylistRule with AND/OR conditions and persists CRUD', () async {
      final now = DateTime(2026, 12, 5, 12, 0);
      await songRepo.upsertSongs([
        makeSong(
          's1',
          artist: 'Daft Punk',
          genre: 'Electronic',
          playCount: 10,
          duration: 240000,
          isFavorite: true,
          dateAdded: now.subtract(const Duration(days: 2)),
        ),
        makeSong(
          's2',
          artist: 'Daft Punk',
          genre: 'House',
          playCount: 1,
          duration: 120000,
          isFavorite: false,
          dateAdded: now.subtract(const Duration(days: 40)),
        ),
        makeSong(
          's3',
          artist: 'Miles Davis',
          genre: 'Jazz',
          playCount: 4,
          duration: 420000,
          isFavorite: true,
          dateAdded: now.subtract(const Duration(days: 5)),
        ),
        makeSong(
          'broken',
          artist: 'Daft Punk',
          genre: 'Electronic',
          playCount: 99,
          duration: 0,
          isFavorite: true,
          dateAdded: now,
        ),
      ]);

      final smartRepo = SmartPlaylistRepository(songRepo);

      // AND rule: artist contains "daft" AND minPlayCount >= 5 AND minDuration >= 180s
      const andRule = SmartPlaylistRule(
        id: 'rule_and',
        name: 'Daft Hits',
        matchMode: SmartRuleMatchMode.all,
        conditions: [
          SmartRuleCondition(field: SmartRuleField.artist, textValue: 'daft'),
          SmartRuleCondition(field: SmartRuleField.minPlayCount, intValue: 5),
          SmartRuleCondition(field: SmartRuleField.minDuration, intValue: 180),
          SmartRuleCondition(field: SmartRuleField.favorite, boolValue: true),
        ],
      );
      final andResults = await smartRepo.evaluateRule(andRule, nowOverride: now);
      expect(andResults.map((s) => s.id).toList(), ['s1']);

      // OR rule: genre contains "jazz" OR recentlyAdded within 7 days -> s1, s3 (never broken)
      const orRule = SmartPlaylistRule(
        id: 'rule_or',
        name: 'Jazz or Fresh',
        matchMode: SmartRuleMatchMode.any,
        conditions: [
          SmartRuleCondition(field: SmartRuleField.genre, textValue: 'jazz'),
          SmartRuleCondition(field: SmartRuleField.recentlyAdded, intValue: 7),
        ],
        sortBy: SmartRuleSortBy.titleAsc,
      );
      final orResults = await smartRepo.evaluateRule(orRule, nowOverride: now);
      expect(orResults.map((s) => s.id).toList(), ['s1', 's3']);

      // maxPlayCount check
      const maxRule = SmartPlaylistRule(
        id: 'rule_max',
        name: 'Low Play',
        conditions: [
          SmartRuleCondition(field: SmartRuleField.maxPlayCount, intValue: 4),
        ],
        sortBy: SmartRuleSortBy.titleAsc,
      );
      final maxResults = await smartRepo.evaluateRule(maxRule, nowOverride: now);
      expect(maxResults.map((s) => s.id).toList(), ['s2', 's3']);

      // Persistence CRUD + inclusion in getSmartPlaylists()
      await smartRepo.saveCustomRule(andRule);
      await smartRepo.saveCustomRule(orRule);
      expect((await smartRepo.getCustomRules()).length, 2);

      final allSmart = await smartRepo.getSmartPlaylists();
      final customPlaylists = allSmart.where((p) => p.isCustom).toList();
      expect(customPlaylists.length, 2);
      expect(customPlaylists.first.title, 'Daft Hits');

      await smartRepo.deleteCustomRule('rule_and');
      expect((await smartRepo.getCustomRules()).map((r) => r.id), ['rule_or']);
    });

    testWidgets('PlaylistsScreen creates and deletes custom SmartPlaylistRule via UI', (tester) async {
      await songRepo.upsertSongs([
        makeSong('ui_1', artist: 'Nujabes', genre: 'Lo-Fi', playCount: 7),
      ]);

      await tester.pumpWidget(wrapScope(const PlaylistsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('New Rule'), findsOneWidget);
      await tester.tap(find.text('New Rule'));
      await tester.pumpAndSettle();

      expect(find.text('New Smart Playlist'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Playlist Name'),
        'Chill Beats',
      );
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(find.text('Chill Beats'), findsOneWidget);

      // Tap custom smart playlist card to open sheet and delete rule
      await tester.tap(find.text('Chill Beats'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Delete rule'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete rule'));
      await tester.pumpAndSettle();

      expect(find.text('Chill Beats'), findsNothing);
    });
  });

  group('#9 & #24 PlaybackTracker Threshold & Rapid-Seek Throttling', () {
    test('computePlayThresholdMs applies min(30000, duration ~/ 2) with short track handling', () {
      final tracker = PlaybackTracker(
        playerService: AudioPlayerService.instance,
        historyRepository: historyRepo,
        playbackPositionRepository: positionRepo,
        database: db,
      );

      expect(tracker.computePlayThresholdMs(180000), 30000);
      expect(tracker.computePlayThresholdMs(60000), 30000);
      expect(tracker.computePlayThresholdMs(40000), 20000);
      expect(tracker.computePlayThresholdMs(10000), 5000);
      expect(tracker.computePlayThresholdMs(6000), 3000);
      expect(tracker.computePlayThresholdMs(0), 30000);

      final overrideTracker = PlaybackTracker(
        playerService: AudioPlayerService.instance,
        historyRepository: historyRepo,
        playbackPositionRepository: positionRepo,
        database: db,
        minPlayThresholdMs: 12000,
      );
      expect(overrideTracker.computePlayThresholdMs(180000), 12000);
    });

    test('accumulates listenedMs only while playing and ignores pauses and seek jumps', () async {
      final song = makeSong('pt_1', duration: 180000, playCount: 0);
      await songRepo.upsertSongs([song]);

      var fakeNow = DateTime(2026, 12, 5, 10, 0, 0);
      final controller = StreamController<PlayerStateModel>.broadcast();
      addTearDown(controller.close);

      final tracker = PlaybackTracker(
        playerService: AudioPlayerService.instance,
        historyRepository: historyRepo,
        playbackPositionRepository: positionRepo,
        database: db,
        stateStreamOverride: controller.stream,
        clock: () => fakeNow,
      );
      tracker.start();
      addTearDown(tracker.dispose);

      // Start playing at 0s -> should NOT record immediately
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: Duration.zero,
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(tracker.currentListenedMs, 0);
      expect((await songRepo.getSongById('pt_1'))!.playCount, 0);

      // Play continuously for 10s
      fakeNow = fakeNow.add(const Duration(seconds: 10));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(tracker.currentListenedMs, 10000);
      expect((await songRepo.getSongById('pt_1'))!.playCount, 0);

      // Pause for 60s, position stays 10s -> listenedMs must stay 10000
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: false,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 3),
      ));
      fakeNow = fakeNow.add(const Duration(seconds: 60));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(tracker.currentListenedMs, 10000);

      // Manual seek jump +40s in 50ms -> must NOT count toward listenedMs
      fakeNow = fakeNow.add(const Duration(milliseconds: 50));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 50),
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(tracker.currentListenedMs, 10000);
      expect((await songRepo.getSongById('pt_1'))!.playCount, 0);

      // Play another 15s (total 25s < 30s threshold)
      fakeNow = fakeNow.add(const Duration(seconds: 15));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 65),
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(tracker.currentListenedMs, 25000);
      expect((await songRepo.getSongById('pt_1'))!.playCount, 0);

      // Play 6 more seconds (total 31s >= 30s threshold) -> records once!
      fakeNow = fakeNow.add(const Duration(seconds: 6));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 71),
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(tracker.currentListenedMs, 31000);
      expect((await songRepo.getSongById('pt_1'))!.playCount, 1);
      expect(await historyRepo.getHistoryCount(), 1);

      // Continuing to play does NOT double-increment in same session
      fakeNow = fakeNow.add(const Duration(seconds: 10));
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 81),
        duration: const Duration(minutes: 3),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect((await songRepo.getSongById('pt_1'))!.playCount, 1);
    });

    test('suppresses periodic position DB writes during rapid seeks and writes once settled', () async {
      final song = makeSong('scrub_1', duration: 200000);
      await songRepo.upsertSongs([song]);

      var fakeNow = DateTime(2026, 12, 5, 11, 0, 0);
      final controller = StreamController<PlayerStateModel>.broadcast();
      addTearDown(controller.close);

      final periodicTimers = <_FakeTimer>[];
      final settleTimers = <_FakeTimer>[];

      final tracker = PlaybackTracker(
        playerService: AudioPlayerService.instance,
        historyRepository: historyRepo,
        playbackPositionRepository: positionRepo,
        database: db,
        stateStreamOverride: controller.stream,
        clock: () => fakeNow,
        positionSaveInterval: const Duration(milliseconds: 40),
        seekQuietWindow: const Duration(milliseconds: 90),
        oneShotTimerFactory: (_, callback) {
          final timer = _FakeTimer.oneShot(callback);
          settleTimers.add(timer);
          return timer;
        },
        periodicTimerFactory: (_, callback) {
          final timer = _FakeTimer.periodic(callback);
          periodicTimers.add(timer);
          return timer;
        },
      );
      tracker.start();
      addTearDown(tracker.dispose);

      // Playing at 5s
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        position: const Duration(seconds: 5),
        duration: const Duration(milliseconds: 200000),
      ));

      // Rapid seek scrubbing events (20s -> 45s -> 70s -> 95s)
      for (final sec in [20, 45, 70, 95]) {
        fakeNow = fakeNow.add(const Duration(milliseconds: 10));
        controller.add(PlayerStateModel(
          currentSong: song,
          isPlaying: true,
          position: Duration(seconds: sec),
          duration: const Duration(milliseconds: 200000),
        ));
      }

      // Flush stream event delivery deterministically
      await Future<void>.delayed(Duration.zero);
      expect(tracker.isSeekingSuppressed, isTrue);

      // Periodic timer ticks while inside seekQuietWindow must be suppressed
      expect(periodicTimers, isNotEmpty);
      periodicTimers.last.fire();
      await tracker.flushPendingWork();
      expect(positionRepo.saves, isEmpty);

      // Advance fake clock past quiet window and fire settle timer deterministically
      fakeNow = fakeNow.add(const Duration(milliseconds: 120));
      expect(settleTimers, isNotEmpty);
      settleTimers.last.fire();
      await tracker.flushPendingWork();

      expect(tracker.isSeekingSuppressed, isFalse);
      expect(positionRepo.saves.length, greaterThanOrEqualTo(1));
      expect(positionRepo.saves.last.positionMs, 95000);
    });
  });

  group('#9 & #18 HistoryRepository Insights, Chart & StatisticsScreen', () {
    test('getListeningInsights computes streaks, daily buckets, and peak hour', () async {
      await songRepo.upsertSongs([
        makeSong('i1', duration: 180000), // 3 min
        makeSong('i2', duration: 240000), // 4 min
      ]);

      final now = DateTime(2026, 12, 5, 16, 0);

      // Historical 4-day streak outside the 14-day window: Nov 10..13
      for (var d = 10; d <= 13; d++) {
        await historyRepo.recordPlayedSong(
          'i1',
          playedAt: DateTime(2026, 11, d, 20, 15),
        );
      }

      // Current 2-day streak: Dec 4 and Dec 5, with peak hour at 20:xx
      await historyRepo.recordPlayedSong(
        'i1',
        playedAt: DateTime(2026, 12, 4, 20, 30),
      );
      await historyRepo.recordPlayedSong(
        'i2',
        playedAt: DateTime(2026, 12, 5, 9, 0),
      );
      await historyRepo.recordPlayedSong(
        'i2',
        playedAt: DateTime(2026, 12, 5, 20, 45),
      );

      final insights = await historyRepo.getListeningInsights(
        days: 14,
        nowOverride: now,
      );

      expect(insights.currentStreakDays, 2);
      expect(insights.longestStreakDays, 4);
      expect(insights.activeDaysCount, 6);
      expect(insights.dailyActivity.length, 14);
      expect(insights.totalPlaysInPeriod, 3);
      expect(insights.totalTimeMsInPeriod, 180000 + 240000 + 240000);
      expect(insights.peakListeningHour, 20);
      expect(insights.formattedPeakHour, '8 PM');
      expect(insights.dailyActivity.last.date, DateTime(2026, 12, 5));
      expect(insights.dailyActivity.last.playCount, 2);
    });

    testWidgets('ListeningActivityChart renders in light/dark themes and fits 320px width', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final activity = List.generate(
        7,
        (i) => DailyListeningActivity(
          date: DateTime(2026, 11, 29 + i),
          playCount: i + 1,
          listeningTimeMs: (i + 1) * 180000,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.oledDarkTheme,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: ListeningActivityChart(dailyActivity: activity),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Listening Activity'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);

      // Toggle to Plays metric
      await tester.tap(find.text('Plays'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('StatisticsScreen displays ShimmerSkeleton while loading and integrates chart/insights', (tester) async {
      final completer = Completer<DetailedStatistics>();

      await tester.pumpWidget(
        wrapScope(
          const StatisticsScreen(),
          extraOverrides: [
            detailedStatisticsProvider.overrideWith((ref) => completer.future),
          ],
        ),
      );
      await tester.pump();

      expect(find.byType(ShimmerSkeleton), findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // Complete loading and verify insights + chart render cleanly
      final s = makeSong('st_1', playCount: 4, duration: 180000);
      await songRepo.upsertSongs([s]);
      await historyRepo.recordPlayedSong('st_1');

      completer.complete(
        DetailedStatistics(
          totalSongs: 1,
          totalAlbums: 1,
          totalArtists: 1,
          totalListeningTimeMs: 720000,
          mostPlayedSong: s,
          rankedSongs: [s],
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Streak'), findsOneWidget);
      expect(find.text('Peak Hour'), findsOneWidget);
      expect(find.byType(ListeningActivityChart), findsOneWidget);
    });

    test('ListeningActivityChart x-axis indices never overlap for 7, 14, and 30 days', () {
      for (final count in [7, 14, 30]) {
        for (final chartWidth in [240.0, 290.0, 320.0]) {
          final slotWidth = chartWidth / count;
          final indices = ListeningActivityChart.selectAxisLabelIndices(
            count,
            slotWidth,
          ).toList()
            ..sort();

          expect(indices.first, 0);
          expect(indices.last, count - 1);
          for (var i = 1; i < indices.length; i++) {
            final gapPx = (indices[i] - indices[i - 1]) * slotWidth;
            expect(
              gapPx,
              greaterThanOrEqualTo(46.0),
              reason: 'count=$count chartWidth=$chartWidth overlap between '
                  '${indices[i - 1]} and ${indices[i]} (gap=${gapPx}px)',
            );
          }
        }
      }

      // Specific regression from real-device Active 3 QA (14 days, 12/24 vs 12/25).
      final day14 = ListeningActivityChart.selectAxisLabelIndices(14, 21.0);
      expect(day14.contains(12) && day14.contains(13), isFalse);
      expect(day14.contains(13), isTrue);
    });

    testWidgets('ListeningActivityChart renders 14-day and 30-day ranges cleanly at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final count in [14, 30]) {
        final activity = List.generate(
          count,
          (i) => DailyListeningActivity(
            date: DateTime(2026, 12, 12 + i),
            playCount: i % 3 == 0 ? i + 1 : 0,
            listeningTimeMs: i % 3 == 0 ? (i + 1) * 180000 : 0,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: ListeningActivityChart(dailyActivity: activity),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Last $count days'), findsOneWidget);
      }
    });
  });
}
