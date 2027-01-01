import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/services/spotify/spotify_transfer_models.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/providers/spotify_transfer_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/screens/spotify_transfer/spotify_transfer_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLanguageNotifier extends AppLanguageNotifier {
  _FixedLanguageNotifier(this._lang);
  final AppLanguage _lang;

  @override
  Future<AppLanguage> build() async => _lang;
}

class _FixedAppearanceNotifier extends AppearanceSettingsNotifier {
  _FixedAppearanceNotifier(this._value);
  final AppearanceSettings _value;

  @override
  Future<AppearanceSettings> build() async => _value;
}

class _FixedFasterGlassNotifier extends FasterGlassNotifier {
  _FixedFasterGlassNotifier(this._value);
  final bool _value;

  @override
  Future<bool?> build() async => _value;
}

class _FixedYtmAccountNotifier extends YtmAccountNotifier {
  _FixedYtmAccountNotifier(this._session);
  final YouTubeAccountSession? _session;

  @override
  Future<YouTubeAccountSession?> build() async => _session;
}

/// Deterministic fake [SpotifyTransferNotifier] that records UI interactions
/// without making network or database calls.
class _FakeSpotifyTransferNotifier extends SpotifyTransferNotifier {
  _FakeSpotifyTransferNotifier(this._initialState);

  final SpotifyTransferState _initialState;

  int startTransferCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  int cancelCalls = 0;
  int skipCalls = 0;
  int confirmCalls = 0;
  int keepRestCalls = 0;
  int resetCalls = 0;
  int backToAllCalls = 0;
  int openReviewCalls = 0;
  final List<SpotifyTransferFilter> filterHistory = <SpotifyTransferFilter>[];
  final List<int> selectedCandidateHistory = <int>[];
  final List<String> manualSearchQueries = <String>[];

  @override
  SpotifyTransferState build() => _initialState;

  @override
  void setInputUrl(String url) {
    if (url.trim().isEmpty) {
      state = state.copyWith(
        inputUrl: '',
        isLoadingPreview: false,
        clearPreview: true,
        clearPreviewError: true,
        targetPlaylistName: '',
        usedEmbedFallback: false,
      );
      return;
    }
    state = state.copyWith(inputUrl: url, clearPreviewError: true);
  }

  @override
  Future<void> loadPreview(
    String rawUrl, {
    String? defaultNameTemplate,
  }) async {
    state = state.copyWith(inputUrl: rawUrl);
  }

  @override
  Future<void> startTransfer() async {
    startTransferCalls++;
  }

  @override
  void pause() {
    pauseCalls++;
    state = state.copyWith(isPaused: true);
  }

  @override
  void resume() {
    resumeCalls++;
    state = state.copyWith(isPaused: false, rateLimitedNotice: false);
  }

  @override
  void cancel() {
    cancelCalls++;
    state = state.copyWith(stage: SpotifyTransferStage.input);
  }

  @override
  void setFilter(SpotifyTransferFilter filter) {
    filterHistory.add(filter);
    state = state.copyWith(activeFilter: filter);
  }

  @override
  void openReview({int? trackIndex, bool? showMatched}) {
    openReviewCalls++;
    super.openReview(trackIndex: trackIndex, showMatched: showMatched);
  }

  @override
  void backToAllTracks() {
    backToAllCalls++;
    super.backToAllTracks();
  }

  @override
  void selectCandidate(int candidateIndex) {
    selectedCandidateHistory.add(candidateIndex);
    super.selectCandidate(candidateIndex);
  }

  @override
  Future<void> manualSearch(String query) async {
    manualSearchQueries.add(query);
  }

  @override
  Future<void> skipCurrent() async {
    skipCalls++;
  }

  @override
  Future<void> confirmCurrent() async {
    confirmCalls++;
  }

  @override
  Future<void> keepRestAndCreate() async {
    keepRestCalls++;
  }

  @override
  Future<void> createPlaylist() async {}

  @override
  void reset() {
    resetCalls++;
    state = const SpotifyTransferState();
  }
}

Song _makeSong(String videoId, String title, String artist) {
  return Song(
    id: 'ytm_$videoId',
    title: title,
    artist: artist,
    album: 'Test Album',
    albumArtist: artist,
    genre: 'YouTube Music',
    year: 2025,
    trackNumber: 1,
    discNumber: 1,
    duration: 195000,
    filePath: 'ytm://$videoId',
    fileName: '$videoId.webm',
    format: 'YTM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

SpotifyMatchCandidate _makeCandidate(
  String videoId,
  String title,
  List<String> artists, {
  String album = 'Midnight Sessions',
  bool isMusicVideo = false,
  int score = 92,
}) {
  return SpotifyMatchCandidate(
    song: _makeSong(videoId, title, artists.join(', ')),
    videoId: videoId,
    title: title,
    artists: artists,
    album: album,
    durationMs: 195000,
    isMusicVideo: isMusicVideo,
    score: score,
  );
}

SpotifyPublicPlaylist _samplePreview({bool usedEmbedFallback = false}) {
  return SpotifyPublicPlaylist(
    playlistId: '0vvXsWCC9xrXsKd4FyS8kM',
    canonicalUrl: 'https://open.spotify.com/playlist/0vvXsWCC9xrXsKd4FyS8kM',
    name: 'Lofi Girl - beats to relax/study to',
    owner: 'Lofi Girl',
    totalCount: usedEmbedFallback ? 100 : 250,
    usedEmbedFallback: usedEmbedFallback,
  );
}

List<SpotifyTransferTrackItem> _sampleTrackItems() {
  final c1 = _makeCandidate('vid001', 'Snowball Fights', ['Nadav Cohen']);
  final c2 = _makeCandidate(
    'vid002',
    'Cruelty (Slowed + Reverb)',
    ['Dosi'],
    isMusicVideo: true,
    score: 68,
  );
  final c2Alt = _makeCandidate(
    'vid002b',
    'Cruelty',
    ['Dosi'],
    isMusicVideo: false,
    score: 96,
  );
  final c3 = _makeCandidate('vid003', 'Overgrown', ['Tenno']);

  return [
    SpotifyTransferTrackItem(
      index: 0,
      spotifyTrack: const SpotifyTrack(
        spotifyId: 'sp1',
        uri: 'spotify:track:sp1',
        title: 'Snowball Fights',
        artists: ['Nadav Cohen', 'Odd Panda'],
        album: 'Winter Collection 2026',
        durationMs: 143136,
      ),
      status: SpotifyMatchStatus.matched,
      candidates: [c1],
      selectedCandidateIndex: 0,
    ),
    SpotifyTransferTrackItem(
      index: 1,
      spotifyTrack: const SpotifyTrack(
        spotifyId: 'sp2',
        uri: 'spotify:track:sp2',
        title: 'Cruelty',
        artists: ['Dosi'],
        album: 'Fallen Souls',
        durationMs: 160000,
      ),
      status: SpotifyMatchStatus.needsReview,
      candidates: [c2, c2Alt],
      selectedCandidateIndex: 0,
    ),
    SpotifyTransferTrackItem(
      index: 2,
      spotifyTrack: const SpotifyTrack(
        spotifyId: 'sp3',
        uri: 'spotify:track:sp3',
        title: 'Rare Underground B-Side',
        artists: ['Unknown Producer'],
        album: 'Vault',
        durationMs: 210000,
      ),
      status: SpotifyMatchStatus.notFound,
    ),
    SpotifyTransferTrackItem(
      index: 3,
      spotifyTrack: const SpotifyTrack(
        spotifyId: 'sp4',
        uri: 'spotify:track:sp4',
        title: 'Overgrown',
        artists: ['Tenno'],
        album: 'The Inner Light',
        durationMs: 137910,
      ),
      status: SpotifyMatchStatus.matched,
      candidates: [c3],
      selectedCandidateIndex: 0,
    ),
  ];
}

SpotifyTransferState _stage1State({bool withPreview = true}) {
  return SpotifyTransferState(
    stage: SpotifyTransferStage.input,
    inputUrl: withPreview
        ? 'https://open.spotify.com/playlist/0vvXsWCC9xrXsKd4FyS8kM'
        : '',
    preview: withPreview ? _samplePreview() : null,
    targetPlaylistName:
        withPreview ? 'Lofi Girl - beats to relax/study to from Spotify' : '',
    keepSynced: true,
  );
}

SpotifyTransferState _stage2State({
  bool paused = false,
  bool finished = true,
  bool rateLimitedNotice = false,
  SpotifyTransferFilter filter = SpotifyTransferFilter.all,
}) {
  final items = _sampleTrackItems();
  return SpotifyTransferState(
    stage: SpotifyTransferStage.running,
    preview: _samplePreview(),
    targetPlaylistName: 'Lofi Girl from Spotify',
    isPaused: paused,
    rateLimitedNotice: rateLimitedNotice,
    currentStep: finished
        ? SpotifyTransferStep.reviewSuspicious
        : SpotifyTransferStep.searchYtm,
    spotifyReadElapsedMs: 1400,
    totalRawTracks: 5,
    duplicatesRemoved: 1,
    items: items,
    completedCount: finished ? items.length : 2,
    estimatedRemainingSeconds: finished ? 0 : 12,
    activeFilter: filter,
  );
}

SpotifyTransferState _stage3State() {
  final items = _sampleTrackItems();
  return SpotifyTransferState(
    stage: SpotifyTransferStage.review,
    preview: _samplePreview(),
    targetPlaylistName: 'Lofi Girl from Spotify',
    currentStep: SpotifyTransferStep.reviewSuspicious,
    items: items,
    completedCount: items.length,
    activeReviewIndex: 0,
    reviewTabShowsMatched: false,
  );
}

SpotifyTransferState _stage4State() {
  final items = _sampleTrackItems();
  return SpotifyTransferState(
    stage: SpotifyTransferStage.summary,
    preview: _samplePreview(),
    targetPlaylistName: 'Lofi Girl from Spotify',
    items: items,
    completedCount: items.length,
    summary: SpotifyTransferSummary(
      destination: SpotifyTransferDestination.pawsLocal,
      createdPlaylistId: 'pl-local-123',
      playlistName: 'Lofi Girl from Spotify',
      addedCount: 2,
      duplicatesCount: 1,
      skippedInReviewCount: 1,
      notFoundCount: 1,
      elapsedSeconds: 9,
      synced: true,
      notAddedItems: [items[2]],
    ),
  );
}

void _assertNoSpotifyLoginOrCookieUi(WidgetTester tester) {
  final allTexts = tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => (t.data ?? t.textSpan?.toPlainText() ?? '').toLowerCase())
      .join(' ');
  expect(allTexts.contains('sp_dc'), isFalse,
      reason: 'UI must never mention sp_dc cookie');
  expect(allTexts.contains('spotify login'), isFalse,
      reason: 'UI must never ask for Spotify login');
  expect(allTexts.contains('đăng nhập spotify'), isFalse,
      reason: 'UI must never ask for Spotify login in Vietnamese');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<_FakeSpotifyTransferNotifier> pumpTransferScreen(
    WidgetTester tester, {
    required SpotifyTransferState initialState,
    required Size viewport,
    AppLanguage language = AppLanguage.en,
    double textScale = 1.0,
    AppearanceSettings appearance = const AppearanceSettings(
      useGlassEffect: false,
      glassBlur: 16.0,
      glassOpacity: 0.20,
      reduceMotion: true,
    ),
    YouTubeAccountSession? ytmSession,
    List<SpotifySyncedPlaylist> syncedPlaylists = const [],
    void Function(String location)? onPushedLocation,
    void Function(YtmPlaylistInfo info)? onPushedYtmPlaylist,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeNotifier = _FakeSpotifyTransferNotifier(initialState);

    final router = GoRouter(
      initialLocation: AppRoutes.spotifyTransfer,
      routes: [
        GoRoute(
          path: AppRoutes.spotifyTransfer,
          builder: (context, state) => const SpotifyTransferScreen(),
        ),
        GoRoute(
          path: AppRoutes.playlistDetail,
          builder: (context, state) {
            onPushedLocation?.call(state.uri.toString());
            return Scaffold(
              body: Text('PlaylistDetail:${state.uri.queryParameters['playlistId']}'),
            );
          },
        ),
        GoRoute(
          path: AppRoutes.ytmPlaylist,
          builder: (context, state) {
            final extra = state.extra;
            if (extra is YtmPlaylistInfo) {
              onPushedYtmPlaylist?.call(extra);
            }
            return Scaffold(
              body: Text(
                'YtmPlaylist:${extra is YtmPlaylistInfo ? extra.browseId : ''}',
              ),
            );
          },
        ),
        GoRoute(
          path: AppRoutes.settings,
          builder: (context, state) => const SettingsScreen(),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        retry: (retryCount, error) => null,
        overrides: [
          appLanguageProvider.overrideWith(() => _FixedLanguageNotifier(language)),
          deviceTierProvider.overrideWith((ref) async => DeviceTier.midRange),
          fasterGlassProvider.overrideWith(() => _FixedFasterGlassNotifier(false)),
          appearanceSettingsProvider
              .overrideWith(() => _FixedAppearanceNotifier(appearance)),
          ytmAccountProvider
              .overrideWith(() => _FixedYtmAccountNotifier(ytmSession)),
          currentSongProvider.overrideWith((ref) => Stream.value(null)),
          isPlayingProvider.overrideWith((ref) => Stream.value(false)),
          spotifySyncedPlaylistsProvider.overrideWith(
            (ref) async => syncedPlaylists,
          ),
          spotifyTransferProvider.overrideWith(() => fakeNotifier),
        ],
        child: MaterialApp.router(
          theme: AppTheme.darkTheme,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQueryData(
              size: viewport,
              textScaler: TextScaler.linear(textScale),
              disableAnimations: appearance.reduceMotion,
            ),
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fakeNotifier;
  }

  group('Responsive & Localization Layout Matrix (0 RenderFlex overflow)', () {
    final stageBuilders = <({String name, SpotifyTransferState Function() build})>[
      (name: 'Stage 1 (Input)', build: () => _stage1State(withPreview: true)),
      (name: 'Stage 2 (Progress)', build: () => _stage2State(finished: true)),
      (name: 'Stage 3 (Review)', build: _stage3State),
      (name: 'Stage 4 (Summary)', build: _stage4State),
    ];

    for (final stage in stageBuilders) {
      for (final lang in const [AppLanguage.en, AppLanguage.vi]) {
        for (final viewport in const [Size(360, 800), Size(412, 915)]) {
          for (final textScale in const [1.0, 1.3]) {
            testWidgets(
              '${stage.name} [${lang.name}] at ${viewport.width.toInt()}x${viewport.height.toInt()} scale $textScale',
              (tester) async {
                await pumpTransferScreen(
                  tester,
                  initialState: stage.build(),
                  viewport: viewport,
                  language: lang,
                  textScale: textScale,
                );

                expect(tester.takeException(), isNull);
                _assertNoSpotifyLoginOrCookieUi(tester);
                // Glass off -> zero BackdropFilter instances.
                expect(find.byType(BackdropFilter), findsNothing);
              },
            );
          }
        }
      }
    }
  });

  group('Stage 1 Input interactions', () {
    testWidgets('Start button disabled without preview and enabled with preview',
        (tester) async {
      await pumpTransferScreen(
        tester,
        initialState: _stage1State(withPreview: false),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
      );

      final startBtnDisabled = tester.widget<FilledButton>(
        find.byKey(const ValueKey('spotify_transfer_start_button')),
      );
      expect(startBtnDisabled.onPressed, isNull);
      expect(find.text('Chuyển từ Spotify'), findsWidgets);

      final fake = await pumpTransferScreen(
        tester,
        initialState: _stage1State(withPreview: true),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
      );

      final startFinder =
          find.byKey(const ValueKey('spotify_transfer_start_button'));
      await tester.ensureVisible(startFinder);
      await tester.pumpAndSettle();
      final startBtnEnabled = tester.widget<FilledButton>(startFinder);
      expect(startBtnEnabled.onPressed, isNotNull);

      await tester.tap(startFinder);
      await tester.pumpAndSettle();
      expect(fake.startTransferCalls, 1);

      // Destination selector hidden when YTM account is signed out.
      expect(
        find.byKey(const ValueKey('spotify_destination_ytm')),
        findsNothing,
      );

      // Tapping Clear removes preview and disables Start button.
      final clearFinder =
          find.byKey(const ValueKey('spotify_transfer_clear_button'));
      await tester.ensureVisible(clearFinder);
      await tester.pumpAndSettle();
      await tester.tap(clearFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('spotify_preview_card')), findsNothing);
      final startAfterClear = tester.widget<FilledButton>(
        find.byKey(const ValueKey('spotify_transfer_start_button')),
      );
      expect(startAfterClear.onPressed, isNull);
    });

    testWidgets(
      'Destination selector shown when YTM signed in + embed fallback notice shown',
      (tester) async {
        const fakeSession = YouTubeAccountSession(
          cookie: 'SAPISID=abc1234567890; SID=xyz',
          accountName: 'Test User',
        );

        await pumpTransferScreen(
          tester,
          initialState: SpotifyTransferState(
            stage: SpotifyTransferStage.input,
            inputUrl:
                'https://open.spotify.com/playlist/0vvXsWCC9xrXsKd4FyS8kM',
            preview: _samplePreview(usedEmbedFallback: true),
            targetPlaylistName: 'Lofi Girl từ Spotify',
            usedEmbedFallback: true,
          ),
          viewport: const Size(412, 915),
          language: AppLanguage.vi,
          ytmSession: fakeSession,
        );

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('spotify_embed_fallback_banner')),
          findsOneWidget,
        );
        expect(
          find.text('Chỉ hiển thị 100 bài đầu (chế độ dự phòng)'),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('spotify_destination_paws')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('spotify_destination_ytm')),
          findsOneWidget,
        );
      },
    );
  });

  group('Stage 2 Progress interactions', () {
    testWidgets('Pause/Resume, Cancel confirmation, filter chips, and Review CTA',
        (tester) async {
      // Pause -> Resume enabled while search is still in progress.
      final activeFake = await pumpTransferScreen(
        tester,
        initialState: _stage2State(paused: false, finished: false),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
      );

      final pauseBtn =
          find.byKey(const ValueKey('spotify_transfer_pause_button'));
      expect(find.text('Tạm dừng'), findsOneWidget);
      await tester.tap(pauseBtn);
      await tester.pumpAndSettle();
      expect(activeFake.pauseCalls, 1);
      expect(find.text('Tiếp tục'), findsOneWidget);

      await tester.tap(pauseBtn);
      await tester.pumpAndSettle();
      expect(activeFake.resumeCalls, 1);

      // Review button hidden until search finishes.
      expect(
        find.byKey(const ValueKey('spotify_transfer_review_button')),
        findsNothing,
      );

      // Once finished, Pause is disabled, filter chips work, and Review CTA appears.
      final finishedFake = await pumpTransferScreen(
        tester,
        initialState: _stage2State(paused: false, finished: true),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
      );

      final pauseBtnAfterFinish = tester.widget<TextButton>(
        find.byKey(const ValueKey('spotify_transfer_pause_button')),
      );
      expect(pauseBtnAfterFinish.onPressed, isNull);

      final needsReviewChip =
          find.byKey(const ValueKey('spotify_filter_needs_review'));
      await tester.ensureVisible(needsReviewChip);
      await tester.pumpAndSettle();
      await tester.tap(needsReviewChip);
      await tester.pumpAndSettle();
      expect(
        finishedFake.filterHistory,
        contains(SpotifyTransferFilter.needsReview),
      );

      final reviewBtn =
          find.byKey(const ValueKey('spotify_transfer_review_button'));
      expect(reviewBtn, findsOneWidget);
      await tester.tap(reviewBtn);
      await tester.pumpAndSettle();
      expect(finishedFake.openReviewCalls, 1);

      // Cancel confirmation dialog
      final fake2 = await pumpTransferScreen(
        tester,
        initialState: _stage2State(paused: false, finished: false),
        viewport: const Size(360, 800),
        language: AppLanguage.en,
      );
      await tester
          .tap(find.byKey(const ValueKey('spotify_transfer_cancel_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(fake2.cancelCalls, 1);
    });

    for (final lang in const [AppLanguage.en, AppLanguage.vi]) {
      testWidgets(
        'QA-V210-P2-01: rate-limit banner visible in [${lang.name}] at 360x800 1.3x with 0 overflow and hides after Resume',
        (tester) async {
          final strings = AppStrings.of(lang);
          final fake = await pumpTransferScreen(
            tester,
            initialState: _stage2State(
              paused: true,
              finished: false,
              rateLimitedNotice: true,
            ),
            viewport: const Size(360, 800),
            language: lang,
            textScale: 1.3,
          );

          expect(tester.takeException(), isNull);
          final bannerFinder =
              find.byKey(const ValueKey('spotify_transfer_rate_limit_banner'));
          expect(bannerFinder, findsOneWidget);
          expect(find.text(strings.spotifyTransferRateLimitNotice), findsOneWidget);

          // Tapping Resume clears the rate-limit banner cleanly
          final resumeBtn =
              find.byKey(const ValueKey('spotify_transfer_pause_button'));
          await tester.tap(resumeBtn);
          await tester.pumpAndSettle();
          expect(fake.resumeCalls, 1);
          expect(bannerFinder, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('Stage 3 Review interactions', () {
    testWidgets('Candidate select, Skip, Confirm, and Keep rest callbacks',
        (tester) async {
      final fake = await pumpTransferScreen(
        tester,
        initialState: _stage3State(),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('LỰA CHỌN HIỆN TẠI'), findsOneWidget);
      expect(find.text('Giữ nguyên lựa chọn hiện tại'), findsOneWidget);

      // Selecting second candidate updates confirm CTA label to "Chọn bài này"
      final secondCandidate =
          find.byKey(const ValueKey('spotify_candidate_tile_1'));
      await tester.ensureVisible(secondCandidate);
      await tester.pumpAndSettle();
      await tester.tap(secondCandidate);
      await tester.pumpAndSettle();
      expect(fake.selectedCandidateHistory, [1]);
      expect(find.text('Chọn bài này'), findsOneWidget);

      await tester
          .tap(find.byKey(const ValueKey('spotify_review_confirm_button')));
      await tester.pumpAndSettle();
      expect(fake.confirmCalls, 1);

      // Wait past 400ms double-tap guard before testing skip & keep-rest.
      await tester.pump(const Duration(milliseconds: 450));
      await tester
          .tap(find.byKey(const ValueKey('spotify_review_skip_button')));
      await tester.pumpAndSettle();
      expect(fake.skipCalls, 1);

      await tester.pump(const Duration(milliseconds: 450));
      await tester
          .tap(find.byKey(const ValueKey('spotify_review_keep_rest_button')));
      await tester.pumpAndSettle();
      expect(fake.keepRestCalls, 1);
    });

    testWidgets('Stage 3 renders createErrorCode banner when playlist creation fails',
        (tester) async {
      await pumpTransferScreen(
        tester,
        initialState: _stage3State().copyWith(
          createErrorCode: SpotifyFetchErrorCode.networkError,
        ),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
      );

      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('spotify_review_create_error')),
        findsOneWidget,
      );
    });
  });

  group('Stage 4 Summary interactions', () {
    testWidgets('Open playlist navigates with playlistId & Transfer another resets',
        (tester) async {
      String? pushedLocation;
      final fake = await pumpTransferScreen(
        tester,
        initialState: _stage4State(),
        viewport: const Size(360, 800),
        language: AppLanguage.vi,
        onPushedLocation: (loc) => pushedLocation = loc,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('CHUYỂN HOÀN TẤT'), findsOneWidget);

      final againBtn =
          find.byKey(const ValueKey('spotify_summary_again_button'));
      await tester.ensureVisible(againBtn);
      await tester.pumpAndSettle();
      await tester.tap(againBtn);
      await tester.pumpAndSettle();
      expect(fake.resetCalls, 1);

      // Re-pump summary to verify Open playlist navigation.
      await pumpTransferScreen(
        tester,
        initialState: _stage4State(),
        viewport: const Size(360, 800),
        language: AppLanguage.en,
        onPushedLocation: (loc) => pushedLocation = loc,
      );
      final openBtn = find.byKey(const ValueKey('spotify_summary_open_button'));
      await tester.ensureVisible(openBtn);
      await tester.pumpAndSettle();
      await tester.tap(openBtn);
      await tester.pumpAndSettle();
      expect(pushedLocation, '${AppRoutes.playlistDetail}?playlistId=pl-local-123');
    });

    testWidgets('Open playlist pushes YtmPlaylistInfo with VL browseId for ytmPrivate',
        (tester) async {
      YtmPlaylistInfo? pushedYtm;
      await pumpTransferScreen(
        tester,
        initialState: SpotifyTransferState(
          stage: SpotifyTransferStage.summary,
          preview: _samplePreview(),
          targetPlaylistName: 'Lofi Girl from Spotify',
          destination: SpotifyTransferDestination.ytmPrivate,
          summary: const SpotifyTransferSummary(
            destination: SpotifyTransferDestination.ytmPrivate,
            createdPlaylistId: 'PLytm12345',
            playlistName: 'Lofi Girl from Spotify',
            addedCount: 2,
            duplicatesCount: 0,
            skippedInReviewCount: 0,
            notFoundCount: 0,
            elapsedSeconds: 5,
            synced: false,
          ),
        ),
        viewport: const Size(360, 800),
        language: AppLanguage.en,
        onPushedYtmPlaylist: (info) => pushedYtm = info,
      );

      final openBtn = find.byKey(const ValueKey('spotify_summary_open_button'));
      await tester.ensureVisible(openBtn);
      await tester.pumpAndSettle();
      await tester.tap(openBtn);
      await tester.pumpAndSettle();

      expect(pushedYtm, isNotNull);
      expect(pushedYtm!.id, 'PLytm12345');
      expect(pushedYtm!.browseId, 'VLPLytm12345');
      expect(pushedYtm!.isEditable, isTrue);
    });
  });

  group('Settings entry point', () {
    testWidgets(
      'Settings card visible, shows live progress, preserves protected Bento items, and navigates to transfer screen',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fake = _FakeSpotifyTransferNotifier(
          _stage2State(paused: false, finished: false),
        );

        final router = GoRouter(
          initialLocation: AppRoutes.settings,
          routes: [
            GoRoute(
              path: AppRoutes.settings,
              builder: (context, state) => const SettingsScreen(),
            ),
            GoRoute(
              path: AppRoutes.spotifyTransfer,
              builder: (context, state) => const SpotifyTransferScreen(),
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            retry: (retryCount, error) => null,
            overrides: [
              appLanguageProvider
                  .overrideWith(() => _FixedLanguageNotifier(AppLanguage.en)),
              deviceTierProvider.overrideWith((ref) async => DeviceTier.midRange),
              fasterGlassProvider
                  .overrideWith(() => _FixedFasterGlassNotifier(false)),
              appearanceSettingsProvider.overrideWith(
                () => _FixedAppearanceNotifier(
                  const AppearanceSettings(
                    useGlassEffect: false,
                    reduceMotion: true,
                  ),
                ),
              ),
              ytmAccountProvider
                  .overrideWith(() => _FixedYtmAccountNotifier(null)),
              currentSongProvider.overrideWith((ref) => Stream.value(null)),
              isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              spotifyTransferProvider.overrideWith(() => fake),
            ],
            child: MaterialApp.router(
              theme: AppTheme.darkTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final cardFinder =
            find.byKey(const ValueKey('settings_spotify_transfer_card'));
        expect(cardFinder, findsOneWidget);
        expect(find.text('Transfer from Spotify'), findsOneWidget);
        expect(find.text('2/4'), findsOneWidget);
        expect(find.text('Playback'), findsOneWidget);
        expect(find.text('Equalizer'), findsOneWidget);

        await tester.tap(cardFinder);
        await tester.pumpAndSettle();

        expect(find.byType(SpotifyTransferScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
