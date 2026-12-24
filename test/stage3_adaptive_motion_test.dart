import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/download_progress_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/widgets/download_progress_pill.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

class _StaticAppearanceNotifier extends AppearanceSettingsNotifier {
  @override
  Future<AppearanceSettings> build() async => const AppearanceSettings();
}

Song _sampleSong() => Song(
      id: 'stage3_song_1',
      title: 'Velvet Horizon',
      artist: 'Aurora Lane',
      album: 'Glass Drift',
      albumArtist: 'Aurora Lane',
      genre: 'Electronic',
      year: 2026,
      trackNumber: 1,
      discNumber: 1,
      duration: 215000,
      filePath: '/music/stage3_song_1.mp3',
      fileName: 'stage3_song_1.mp3',
      format: 'FLAC',
      bitrate: 1411,
      sampleRate: 44100,
      fileSize: 24000000,
      artworkPath: null,
      dateAdded: DateTime(2026, 2, 1),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final lighter = l1 > l2 ? l1 : l2;
  final darker = l1 > l2 ? l2 : l1;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    justAudioMock.install();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Stage 3: Responsive Navigation Shell', () {
    Future<void> pumpShellAtSize(
      WidgetTester tester, {
      required Size logicalSize,
      Song? currentSong,
    }) async {
      tester.view.physicalSize = logicalSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final router = GoRouter(
        initialLocation: AppRoutes.home,
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(child: child),
            routes: [
              for (final r in const [
                AppRoutes.home,
                AppRoutes.explore,
                AppRoutes.radio,
                AppRoutes.library,
                AppRoutes.search,
              ])
                GoRoute(
                  path: r,
                  builder: (_, _) => const SizedBox.expand(),
                ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appearanceSettingsProvider.overrideWith(
              _StaticAppearanceNotifier.new,
            ),
            playerStateStreamProvider.overrideWith(
              (ref) => Stream.value(
                PlayerStateModel(currentSong: currentSong),
              ),
            ),
            currentSongProvider.overrideWith((ref) => Stream.value(currentSong)),
            hasCurrentSongProvider
                .overrideWith((ref) => Stream.value(currentSong != null)),
            isPlayingProvider.overrideWith((ref) => Stream.value(false)),
          ],
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('renders floating pill bottom nav bar at 390x844',
        (tester) async {
      await pumpShellAtSize(tester, logicalSize: const Size(390, 844));

      expect(
        find.byKey(const Key('floating_pill_nav_bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('adaptive_navigation_rail')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders compact NavigationRail at 700x900', (tester) async {
      await pumpShellAtSize(
        tester,
        logicalSize: const Size(700, 900),
        currentSong: _sampleSong(),
      );

      final railFinder = find.byKey(const ValueKey('adaptive_navigation_rail'));
      expect(railFinder, findsOneWidget);
      final rail = tester.widget<NavigationRail>(railFinder);
      expect(rail.extended, isFalse);
      expect(rail.destinations.length, appNavigationItems.length);
      expect(find.byKey(const Key('floating_pill_nav_bar')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders extended NavigationRail and caps dock width at 1024x768',
        (tester) async {
      await pumpShellAtSize(
        tester,
        logicalSize: const Size(1024, 768),
        currentSong: _sampleSong(),
      );

      final railFinder = find.byKey(const ValueKey('adaptive_navigation_rail'));
      expect(railFinder, findsOneWidget);
      final rail = tester.widget<NavigationRail>(railFinder);
      expect(rail.extended, isTrue);

      final dockConstraints = tester.widget<ConstrainedBox>(
        find.byKey(const ValueKey('rail_dock_constraints')),
      );
      expect(dockConstraints.constraints.maxWidth, 680);
      expect(tester.getSize(find.byKey(const ValueKey('rail_dock_constraints'))).width,
          lessThanOrEqualTo(680));
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders NavigationRail with zero overflow at 844x390 landscape',
        (tester) async {
      await pumpShellAtSize(
        tester,
        logicalSize: const Size(844, 390),
        currentSong: _sampleSong(),
      );

      expect(
        find.byKey(const ValueKey('adaptive_navigation_rail')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('Stage 3: PlayerScreen 2-Column Landscape Layout', () {
    Future<void> pumpPlayerAtSize(
      WidgetTester tester, {
      required Size logicalSize,
    }) async {
      tester.view.physicalSize = logicalSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final song = _sampleSong();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appearanceSettingsProvider.overrideWith(
              _StaticAppearanceNotifier.new,
            ),
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(false)),
            shuffleModeProvider
                .overrideWith((ref) => Stream.value(ShuffleMode.off)),
            repeatModeProvider
                .overrideWith((ref) => Stream.value(RepeatMode.off)),
            playbackProgressProvider.overrideWith(
              (ref) => Stream.value((
                position: const Duration(seconds: 45),
                duration: const Duration(seconds: 215),
              )),
            ),
            playerStateStreamProvider.overrideWith(
              (ref) => Stream.value(
                PlayerStateModel(
                  currentSong: song,
                  isPlaying: false,
                  queue: [song],
                  currentIndex: 0,
                  processingState: ProcessingState.ready,
                ),
              ),
            ),
            isSongFavoriteProvider(song.id).overrideWith((ref) async => false),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const PlayerScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
    }

    testWidgets('renders 2-column layout with zero overflow at 844x390',
        (tester) async {
      await pumpPlayerAtSize(tester, logicalSize: const Size(844, 390));

      expect(
        find.byKey(const ValueKey('player_two_column_layout')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('player_side_panel_tab_bar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders 2-column layout and switches tabs cleanly at 1024x768',
        (tester) async {
      await pumpPlayerAtSize(tester, logicalSize: const Size(1024, 768));

      expect(
        find.byKey(const ValueKey('player_two_column_layout')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player_tab_lyrics')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player_mode_tab_4')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      expect(find.byKey(const ValueKey('player_tab_credits')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('keeps portrait layout on 390x844', (tester) async {
      await pumpPlayerAtSize(tester, logicalSize: const Size(390, 844));

      expect(
        find.byKey(const ValueKey('player_two_column_layout')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('player_mode_tab_0')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Stage 3: Material You Dynamic Color Theme Builders', () {
    test('build*Theme accepts seedColor while preserving AppSemanticColors contrast',
        () {
      const customSeed = Color(0xFF4F46E5);

      final lightSeeded = AppTheme.buildLightTheme(seedColor: customSeed);
      final darkSeeded = AppTheme.buildDarkTheme(seedColor: customSeed);
      final oledSeeded = AppTheme.buildOledDarkTheme(seedColor: customSeed);

      expect(
        lightSeeded.colorScheme.primary,
        isNot(AppTheme.lightTheme.colorScheme.primary),
      );
      expect(
        darkSeeded.colorScheme.primary,
        isNot(AppTheme.darkTheme.colorScheme.primary),
      );
      expect(
        oledSeeded.colorScheme.primary,
        isNot(AppTheme.oledDarkTheme.colorScheme.primary),
      );
      expect(oledSeeded.scaffoldBackgroundColor, Colors.black);

      final lightSem = lightSeeded.extension<AppSemanticColors>()!;
      final darkSem = darkSeeded.extension<AppSemanticColors>()!;
      final oledSem = oledSeeded.extension<AppSemanticColors>()!;

      expect(_contrastRatio(lightSem.textPrimary, lightSem.surfaceBase),
          greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(darkSem.textPrimary, darkSem.surfaceBase),
          greaterThanOrEqualTo(4.5));
      expect(_contrastRatio(oledSem.textPrimary, oledSem.surfaceBase),
          greaterThanOrEqualTo(4.5));
      expect(oledSem.isOled, isTrue);
    });

    test('build*Theme defaults match static themes when seedColor is null', () {
      expect(
        AppTheme.buildLightTheme(seedColor: null).colorScheme.primary,
        AppTheme.lightTheme.colorScheme.primary,
      );
      expect(
        AppTheme.buildDarkTheme(seedColor: null).colorScheme.primary,
        AppTheme.darkTheme.colorScheme.primary,
      );
      expect(
        AppTheme.buildOledDarkTheme(seedColor: null).colorScheme.primary,
        AppTheme.oledDarkTheme.colorScheme.primary,
      );
    });

    test('useDynamicColorProvider persists and seed provider returns null in tests',
        () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(await container.read(useDynamicColorProvider.future), isTrue);
      await container.read(useDynamicColorProvider.notifier).setEnabled(false);
      expect(container.read(useDynamicColorProvider).value, isFalse);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kUseDynamicColorPrefKey), isFalse);

      expect(await container.read(materialYouSeedColorProvider.future), isNull);
    });
  });

  group('Stage 3: DownloadProgressPill & Notifier', () {
    testWidgets(
        'renders indeterminate, determinate, completed states and auto-dismisses',
        (tester) async {
      final container = ProviderContainer(
        overrides: [
          appearanceSettingsProvider.overrideWith(
            _StaticAppearanceNotifier.new,
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: DownloadProgressPill(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hidden when idle
      expect(
        find.byKey(const ValueKey('download_pill_empty')),
        findsOneWidget,
      );

      // Start indeterminate download
      final notifier = container.read(downloadProgressProvider.notifier);
      notifier.startDownload('dl_1', 'Starlight Symphony');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));

      expect(find.byKey(const ValueKey('download_pill_active')), findsOneWidget);
      expect(find.text('Starlight Symphony'), findsOneWidget);
      expect(find.text('Downloading…'), findsOneWidget);
      final indetBar = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('download_pill_progress')),
      );
      expect(indetBar.value, isNull);

      // Dismiss button meets >= 48dp touch target
      final dismissSize = tester.getSize(
        find.byKey(const ValueKey('download_pill_dismiss')),
      );
      expect(dismissSize.width, greaterThanOrEqualTo(48.0));
      expect(dismissSize.height, greaterThanOrEqualTo(48.0));

      // Determinate progress update
      notifier.updateProgress('dl_1', 0.45);
      await tester.pump();
      expect(find.text('Downloading · 45%'), findsOneWidget);
      final detBar = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('download_pill_progress')),
      );
      expect(detBar.value, closeTo(0.45, 0.001));

      // Completed state shows check icon
      notifier.completeDownload('dl_1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Downloaded'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

      // Auto-dismisses after 2 seconds
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('download_pill_empty')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Stage 3: AppRouter.buildPlayerPage Motion Signature', () {
    testWidgets('respects reduceMotion with Duration.zero and raw child',
        (tester) async {
      late CustomTransitionPage<void> pageNormal;
      late CustomTransitionPage<void> pageReduced;

      final routerNormal = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) {
              pageNormal = AppRouter.buildPlayerPage(
                context: context,
                state: state,
                child: const Text('Player'),
              );
              return const SizedBox.shrink();
            },
          ),
        ],
      );
      addTearDown(routerNormal.dispose);

      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: routerNormal,
          builder: (context, child) => MediaQuery(
            data: const MediaQueryData(disableAnimations: false),
            child: child!,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(pageNormal.transitionDuration, const Duration(milliseconds: 300));
      final ctx = tester.element(find.byType(SizedBox).first);
      final transition = pageNormal.transitionsBuilder(
        ctx,
        const AlwaysStoppedAnimation<double>(0.5),
        kAlwaysDismissedAnimation,
        const Text('Child'),
      );
      expect(transition, isA<FadeTransition>());
      final slide = (transition as FadeTransition).child as SlideTransition;
      expect(slide.child, isA<ScaleTransition>());

      final routerReduced = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) {
              pageReduced = AppRouter.buildPlayerPage(
                context: context,
                state: state,
                child: const Text('Player'),
              );
              return const SizedBox.shrink();
            },
          ),
        ],
      );
      addTearDown(routerReduced.dispose);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: MaterialApp.router(routerConfig: routerReduced),
        ),
      );
      await tester.pumpAndSettle();

      expect(pageReduced.transitionDuration, Duration.zero);
      expect(pageReduced.reverseTransitionDuration, Duration.zero);
      const rawChild = Text('Raw');
      expect(
        pageReduced.transitionsBuilder(
          tester.element(find.byType(SizedBox).first),
          const AlwaysStoppedAnimation<double>(0.5),
          kAlwaysDismissedAnimation,
          rawChild,
        ),
        same(rawChild),
      );
    });
  });
}
