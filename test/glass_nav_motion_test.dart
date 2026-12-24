import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';
import 'package:paws_music/app.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/home/home_screen.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/radio/radio_screen.dart';
import 'package:paws_music/screens/search/search_screen.dart';
import 'package:paws_music/widgets/animated_favorite_button.dart';
import 'package:paws_music/widgets/animated_play_pause_button.dart';
import 'package:paws_music/widgets/artwork_image.dart';
import 'package:paws_music/widgets/glass_container.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppearanceNotifier extends AppearanceSettingsNotifier {
  _FakeAppearanceNotifier(this._settings);

  final AppearanceSettings _settings;

  @override
  Future<AppearanceSettings> build() async => _settings;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  Song createSong(
    String id, {
    required String title,
    required String artist,
    String? artworkPath,
  }) {
    return Song(
      id: id,
      title: title,
      artist: artist,
      album: 'Album $id',
      albumArtist: artist,
      genre: 'Electronic',
      year: 2025,
      trackNumber: 1,
      discNumber: 1,
      duration: 200000,
      filePath: '/music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: artworkPath,
      dateAdded: DateTime(2025, 1, 1),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_glass_nav_player'};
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
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    playlistRepo = PlaylistRepository(db);
    settingsRepo = SettingsRepository(
      database: db,
      songRepository: songRepo,
      albumRepository: albumRepo,
      artistRepository: artistRepo,
      playlistRepository: playlistRepo,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Widget wrapWidget(
    Widget child, {
    ThemeData? theme,
    bool disableAnimations = false,
    AppearanceSettings appearance = const AppearanceSettings(),
    List<dynamic> extraOverrides = const [],
  }) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        appearanceSettingsProvider
            .overrideWith(() => _FakeAppearanceNotifier(appearance)),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.darkTheme,
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: disableAnimations),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );
  }

  group('GlassContainer Liquid Glass Tests', () {
    testWidgets('renders BackdropFilter, specular gradient, and border in Dark mode',
        (tester) async {
      await tester.pumpWidget(
        wrapWidget(
          const GlassContainer(
            padding: EdgeInsets.all(16),
            child: Text('Dark Glass'),
          ),
          theme: AppTheme.oledDarkTheme,
          appearance: const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 18.0,
            glassOpacity: 0.20,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dark Glass'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(find.byType(ClipRRect), findsOneWidget);

      final container =
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      expect(container.duration, const Duration(milliseconds: 220));
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.gradient, isA<LinearGradient>());
      expect(decoration.border, isNotNull);
    });

    testWidgets('renders cleanly in Light mode with BackdropFilter and border',
        (tester) async {
      await tester.pumpWidget(
        wrapWidget(
          const GlassContainer(
            padding: EdgeInsets.all(16),
            child: Text('Light Glass'),
          ),
          theme: AppTheme.lightTheme,
          appearance: const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 14.0,
            glassOpacity: 0.16,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Light Glass'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsOneWidget);
      final container =
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.gradient, isA<LinearGradient>());
      expect(decoration.border, isNotNull);
    });

    testWidgets(
        'omits BackdropFilter when useGlassEffect is false or blur is zero',
        (tester) async {
      await tester.pumpWidget(
        wrapWidget(
          const GlassContainer(
            margin: EdgeInsets.all(8),
            child: Text('Solid Fallback'),
          ),
          appearance: const AppearanceSettings(
            useGlassEffect: false,
            glassBlur: 16.0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Solid Fallback'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.pumpWidget(
        wrapWidget(
          const GlassContainer(
            blurOverride: 0.0,
            child: Text('Zero Blur Fallback'),
          ),
          appearance: const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 16.0,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Zero Blur Fallback'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('honors MediaQuery.disableAnimationsOf(context)', (tester) async {
      await tester.pumpWidget(
        wrapWidget(
          const GlassContainer(child: Text('Reduce Motion Glass')),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      final container =
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      expect(container.duration, Duration.zero);
    });
  });

  group('MiniPlayer Motion, Track Switching & Buffering Tests', () {
    testWidgets(
        'animates entrance/exit on currentSong appear/clear and switches tracks cleanly',
        (tester) async {
      final songController = StreamController<Song?>.broadcast();
      addTearDown(songController.close);

      final songA = createSong('a1', title: 'Midnight Drift', artist: 'Kairo');
      final songB = createSong('b2', title: 'Solar Flare', artist: 'Nova');

      await tester.pumpWidget(
        wrapWidget(
          const MiniPlayer(),
          extraOverrides: [
            currentSongProvider.overrideWith((ref) => songController.stream),
            isPlayingProvider.overrideWith((ref) => Stream.value(true)),
          ],
        ),
      );

      // Initially empty
      songController.add(null);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mini_player_empty')), findsOneWidget);

      // Track appears -> smooth entrance
      songController.add(songA);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(const ValueKey('mini_player_active')), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Midnight Drift'), findsOneWidget);
      expect(find.text('Kairo'), findsOneWidget);

      // Track switches -> AnimatedSwitcher + AnimatedArtworkSwitcher update
      songController.add(songB);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Solar Flare'), findsOneWidget);
      expect(find.text('Nova'), findsOneWidget);
      expect(find.text('Midnight Drift'), findsNothing);

      // Track clears -> smooth exit
      songController.add(null);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mini_player_empty')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows buffering indicator and indeterminate progress bar while buffering',
        (tester) async {
      final song = createSong('buf_1', title: 'Cloud Stream', artist: 'Radio DJ');
      final stateSubject = BehaviorSubject<PlayerStateModel>.seeded(
        PlayerStateModel(
          currentSong: song,
          isPlaying: true,
          processingState: ProcessingState.buffering,
        ),
      );
      addTearDown(stateSubject.close);

      await tester.pumpWidget(
        wrapWidget(
          const MiniPlayer(),
          extraOverrides: [
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(true)),
            playerStateStreamProvider.overrideWith((ref) => stateSubject.stream),
            playbackProgressProvider.overrideWith(
              (ref) => Stream.value((
                position: const Duration(seconds: 30),
                duration: const Duration(seconds: 120),
              )),
            ),
          ],
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));

      expect(
        find.byKey(const ValueKey('mini_player_buffering_indicator')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('mini_player_buffering_progress')),
        findsOneWidget,
      );
      final progress = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('mini_player_buffering_progress')),
      );
      expect(progress.value, isNull);
      expect(find.byType(AnimatedPlayPauseButton), findsOneWidget);

      // Verify tactile press-scale feedback on Next song button without errors
      final nextGesture = await tester.startGesture(
        tester.getCenter(find.byTooltip('Next song')),
      );
      await tester.pump(const Duration(milliseconds: 40));
      await nextGesture.up();
      await tester.pump(const Duration(milliseconds: 200));

      // Transition back to ready state -> buffering UI clears
      stateSubject.add(
        PlayerStateModel(
          currentSong: song,
          isPlaying: true,
          processingState: ProcessingState.ready,
        ),
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('mini_player_buffering_indicator')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('mini_player_buffering_progress')),
        findsNothing,
      );
      final settledProgress = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(settledProgress.value, closeTo(0.25, 0.01));
    });
  });

  group('AnimatedArtworkSwitcher & Micro-Interaction Reduce Motion Tests', () {
    testWidgets('AnimatedArtworkSwitcher animates transitions and honors Reduce Motion',
        (tester) async {
      Widget buildSwitcher({
        required Key artKey,
        required bool reduceMotion,
      }) {
        return MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduceMotion),
            child: Scaffold(
              body: AnimatedArtworkSwitcher(
                artworkKey: artKey,
                artworkPath: null,
                size: 120,
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        );
      }

      // Normal mode transition
      await tester.pumpWidget(
        buildSwitcher(artKey: const ValueKey('art_1'), reduceMotion: false),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        buildSwitcher(artKey: const ValueKey('art_2'), reduceMotion: false),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(FadeTransition), findsWidgets);
      expect(find.byType(ScaleTransition), findsWidgets);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('art_2')), findsOneWidget);

      // Reduce Motion mode: Duration.zero
      await tester.pumpWidget(
        buildSwitcher(artKey: const ValueKey('art_3'), reduceMotion: true),
      );
      final switcher =
          tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
      expect(switcher.duration, Duration.zero);
      await tester.pump();
      expect(find.byKey(const ValueKey('art_3')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ArtworkImage renders file frame fade-in and placeholder fallback cleanly',
        (tester) async {
      final missingFile = '${Directory.systemTemp.path}/non_existent_pawse_cover.png';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArtworkImage(
              artworkPath: missingFile,
              size: 80,
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.gaplessPlayback, isTrue);
      expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'AnimatedFavoriteButton and AnimatedPlayPauseButton honor Reduce Motion',
        (tester) async {
      bool fav = false;
      bool playing = false;

      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  return Row(
                    children: [
                      AnimatedFavoriteButton(
                        isFavorite: fav,
                        onToggle: () => setState(() => fav = !fav),
                      ),
                      AnimatedPlayPauseButton(
                        isPlaying: playing,
                        onToggle: () => setState(() => playing = !playing),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.byType(AnimatedFavoriteButton));
      await tester.tap(find.byType(AnimatedPlayPauseButton));
      await tester.pump();

      expect(fav, isTrue);
      expect(playing, isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('AppRouter Transition & Reduce Motion Tests', () {
    testWidgets(
        'buildSlideFadePage, buildPlayerPage, and buildFadePage configure expected transitions and honor Reduce Motion',
        (tester) async {
      late CustomTransitionPage<void> slideFadeNormal;
      late CustomTransitionPage<void> playerNormal;
      late CustomTransitionPage<void> fadeNormal;

      late CustomTransitionPage<void> slideFadeReduced;
      late CustomTransitionPage<void> playerReduced;
      late CustomTransitionPage<void> fadeReduced;

      final routerNormal = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) {
              slideFadeNormal = AppRouter.buildSlideFadePage(
                context: context,
                state: state,
                child: const Text('SlideFade'),
              );
              playerNormal = AppRouter.buildPlayerPage(
                context: context,
                state: state,
                child: const Text('Player'),
              );
              fadeNormal = AppRouter.buildFadePage(
                context: context,
                state: state,
                child: const Text('Fade'),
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

      expect(slideFadeNormal.transitionDuration, const Duration(milliseconds: 240));
      expect(playerNormal.transitionDuration, const Duration(milliseconds: 300));
      expect(fadeNormal.transitionDuration, const Duration(milliseconds: 220));

      // Verify transition builders emit expected transition widgets
      final anim = const AlwaysStoppedAnimation<double>(0.5);
      final dummyCtx = tester.element(find.byType(SizedBox).first);
      final slideFadeWidget = slideFadeNormal.transitionsBuilder(
        dummyCtx,
        anim,
        kAlwaysDismissedAnimation,
        const Text('Child'),
      );
      expect(slideFadeWidget, isA<FadeTransition>());
      expect((slideFadeWidget as FadeTransition).child, isA<SlideTransition>());

      final playerWidget = playerNormal.transitionsBuilder(
        dummyCtx,
        anim,
        kAlwaysDismissedAnimation,
        const Text('Child'),
      );
      expect(playerWidget, isA<FadeTransition>());
      final playerSlide = (playerWidget as FadeTransition).child as SlideTransition;
      expect(playerSlide.child, isA<ScaleTransition>());

      final fadeWidget = fadeNormal.transitionsBuilder(
        dummyCtx,
        anim,
        kAlwaysDismissedAnimation,
        const Text('Child'),
      );
      expect(fadeWidget, isA<FadeTransition>());

      // Verify Reduce Motion returns Duration.zero and raw child
      final routerReduced = GoRouter(
        initialLocation: '/home',
        routes: [
          GoRoute(
            path: '/home',
            builder: (context, state) {
              slideFadeReduced = AppRouter.buildSlideFadePage(
                context: context,
                state: state,
                child: const Text('SlideFadeReduced'),
              );
              playerReduced = AppRouter.buildPlayerPage(
                context: context,
                state: state,
                child: const Text('PlayerReduced'),
              );
              fadeReduced = AppRouter.buildFadePage(
                context: context,
                state: state,
                child: const Text('FadeReduced'),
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

      expect(slideFadeReduced.transitionDuration, Duration.zero);
      expect(playerReduced.transitionDuration, Duration.zero);
      expect(fadeReduced.transitionDuration, Duration.zero);

      final reducedCtx = tester.element(find.byType(SizedBox).first);
      const rawChild = Text('DirectChild');
      expect(
        slideFadeReduced.transitionsBuilder(
          reducedCtx,
          anim,
          kAlwaysDismissedAnimation,
          rawChild,
        ),
        same(rawChild),
      );
      expect(
        playerReduced.transitionsBuilder(
          reducedCtx,
          anim,
          kAlwaysDismissedAnimation,
          rawChild,
        ),
        same(rawChild),
      );
      expect(
        fadeReduced.transitionsBuilder(
          reducedCtx,
          anim,
          kAlwaysDismissedAnimation,
          rawChild,
        ),
        same(rawChild),
      );
    });

    testWidgets(
        'App shell tab switching and pushed route transitions work with zero exceptions',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            songRepositoryProvider.overrideWithValue(songRepo),
            albumRepositoryProvider.overrideWithValue(albumRepo),
            artistRepositoryProvider.overrideWithValue(artistRepo),
            playlistRepositoryProvider.overrideWithValue(playlistRepo),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
          ],
          child: const App(),
        ),
      );
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(HomeScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav_tab_${AppRoutes.radio}')));
      await tester.pumpAndSettle();
      expect(find.byType(RadioScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav_tab_${AppRoutes.library}')));
      await tester.pumpAndSettle();
      expect(find.byType(LibraryScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav_tab_${AppRoutes.search}')));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);

      expect(tester.takeException(), isNull);
    });
  });
}
