import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:paws_music/screens/splash/splash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

class _TestAppearanceSettingsNotifier extends AppearanceSettingsNotifier {
  @override
  Future<AppearanceSettings> build() async => const AppearanceSettings();
}

class _TestShellNavCollapsedNotifier extends ShellNavCollapsedNotifier {
  _TestShellNavCollapsedNotifier(this._initial);

  final bool _initial;

  @override
  bool build() => _initial;
}

Song _sampleSong() => Song(
      id: 'song_1',
      title: 'Midnight Drift',
      artist: 'Kairo',
      album: 'Neon Skies',
      albumArtist: 'Kairo',
      genre: 'Electronic',
      year: 2026,
      trackNumber: 1,
      discNumber: 1,
      duration: 210000,
      filePath: '/music/song_1.mp3',
      fileName: 'song_1.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 5200000,
      artworkPath: null,
      dateAdded: DateTime(2026, 1, 1),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
  });

  group('Stage 1 nav-chrome: Predictive Back & AppRoutes', () {
    test('AndroidManifest enables predictive back callback', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:enableOnBackInvokedCallback="true"'));
    });

    test('AppRoutes defines ytmPlaylist and AppConstants defines appVersion', () {
      expect(AppRoutes.ytmPlaylist, '/ytm-playlist');
      expect(AppConstants.appVersion, '2.0.9');
      expect(AppConstants.appBuildNumber, 4030);
    });

    testWidgets('AppRouter ytmPlaylist route handles null extra safely',
        (tester) async {
      final router = AppRouter.router;
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appearanceSettingsProvider.overrideWith(
              _TestAppearanceSettingsNotifier.new,
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );

      await tester.pump();
      router.go(AppRoutes.ytmPlaylist, extra: null);
      await tester.pumpAndSettle();

      expect(find.text('Playlist Unavailable'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AppRouter ytmPlaylist route opens YtmPlaylistDetailScreen with extra',
        (tester) async {
      final router = AppRouter.router;
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      const playlist = YtmPlaylistInfo(
        id: 'VL_stage1_test',
        browseId: 'VL_stage1_test',
        title: 'Stage 1 Mix',
        subtitle: 'Curated',
        isEditable: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appearanceSettingsProvider.overrideWith(
              _TestAppearanceSettingsNotifier.new,
            ),
            ytmPlaylistTracksProvider('VL_stage1_test').overrideWith(
              (ref) async => const <Song>[],
            ),
            currentSongProvider.overrideWith((ref) => Stream.value(null)),
            hasCurrentSongProvider.overrideWith((ref) => Stream.value(false)),
            isPlayingProvider.overrideWith((ref) => Stream.value(false)),
            playerStateStreamProvider.overrideWith(
              (ref) => Stream.value(const PlayerStateModel()),
            ),
          ],
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );

      await tester.pump();
      router.go(AppRoutes.ytmPlaylist, extra: playlist);
      await tester.pumpAndSettle();

      expect(find.byType(YtmPlaylistDetailScreen), findsOneWidget);
      expect(find.text('Stage 1 Mix'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('Stage 1 nav-chrome: Compact floating dock', () {
    for (final caseEntry in const [
      (route: AppRoutes.home, expectsCompact: true),
      (route: AppRoutes.explore, expectsCompact: true),
      (route: AppRoutes.radio, expectsCompact: true),
      (route: AppRoutes.library, expectsCompact: false),
      (route: AppRoutes.search, expectsCompact: false),
    ]) {
      testWidgets(
        'compact dock on ${caseEntry.route} is ${caseEntry.expectsCompact ? "enabled" : "disabled"}',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final db = AppDatabase.forTesting(NativeDatabase.memory());
          addTearDown(db.close);

          final router = GoRouter(
            initialLocation: caseEntry.route,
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
                shellNavCollapsedProvider.overrideWith(
                  () => _TestShellNavCollapsedNotifier(true),
                ),
                appearanceSettingsProvider.overrideWith(
                  _TestAppearanceSettingsNotifier.new,
                ),
                playerStateStreamProvider.overrideWith(
                  (ref) => Stream.value(const PlayerStateModel()),
                ),
                currentSongProvider.overrideWith((ref) => Stream.value(null)),
                hasCurrentSongProvider.overrideWith((ref) => Stream.value(false)),
                isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              ],
              child: MaterialApp.router(
                theme: AppTheme.darkTheme,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(const ValueKey('dock_compact')),
            caseEntry.expectsCompact ? findsOneWidget : findsNothing,
          );
          expect(
            find.byKey(const ValueKey('dock_expanded')),
            caseEntry.expectsCompact ? findsNothing : findsOneWidget,
          );
        },
      );
    }
  });

  group('Stage 1 nav-chrome: Fast SplashScreen', () {
    testWidgets('navigates promptly (~280ms) with updated EN tagline',
        (tester) async {
      final router = GoRouter(
        initialLocation: AppRoutes.splash,
        routes: [
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, _) => const SplashScreen(),
          ),
          GoRoute(
            path: AppRoutes.home,
            builder: (_, _) => const Scaffold(body: Text('HOME_ARRIVED')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );

      expect(find.text('Your Music, Local & Online'), findsOneWidget);
      expect(find.text('Your Local Music Companion'), findsNothing);

      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      expect(find.text('HOME_ARRIVED'), findsOneWidget);
    });

    testWidgets('shows Vietnamese tagline when language is vi', (tester) async {
      final router = GoRouter(
        initialLocation: AppRoutes.splash,
        routes: [
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, _) => const SplashScreen(),
          ),
          GoRoute(
            path: AppRoutes.home,
            builder: (_, _) => const Scaffold(body: Text('HOME_VI')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appStringsProvider.overrideWithValue(const AppStrings.vi()),
          ],
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );

      expect(find.text('Âm nhạc của bạn, Offline & Online'), findsOneWidget);
    });

    testWidgets('respects disableAnimations and navigates immediately',
        (tester) async {
      final router = GoRouter(
        initialLocation: AppRoutes.splash,
        routes: [
          GoRoute(
            path: AppRoutes.splash,
            builder: (_, _) => const SplashScreen(),
          ),
          GoRoute(
            path: AppRoutes.home,
            builder: (_, _) => const Scaffold(body: Text('HOME_INSTANT')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          child: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp.router(
              theme: AppTheme.darkTheme,
              routerConfig: router,
            ),
          ),
        ),
      );

      // Post-frame callback fires on next frame without waiting 280ms or 1400ms.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.text('HOME_INSTANT'), findsOneWidget);
    });
  });

  group('Stage 1 nav-chrome: PlayerScreen semantics & 48dp hit targets', () {
    testWidgets('5-mode bottom bar exposes semantics, active state, and >=48dp targets',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final semanticsHandle = tester.ensureSemantics();
      try {
        final song = _sampleSong();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appearanceSettingsProvider.overrideWith(
              _TestAppearanceSettingsNotifier.new,
            ),
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(false)),
            shuffleModeProvider
                .overrideWith((ref) => Stream.value(ShuffleMode.off)),
            repeatModeProvider
                .overrideWith((ref) => Stream.value(RepeatMode.off)),
            playbackProgressProvider.overrideWith(
              (ref) => Stream.value((
                position: const Duration(seconds: 30),
                duration: const Duration(seconds: 210),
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
      await tester.pump(const Duration(milliseconds: 200));

      for (var i = 0; i < 5; i++) {
        final tabFinder = find.byKey(ValueKey('player_mode_tab_$i'));
        expect(tabFinder, findsOneWidget);
        final size = tester.getSize(tabFinder);
        expect(
          size.width,
          greaterThanOrEqualTo(48.0),
          reason: 'mode tab $i width < 48dp',
        );
        expect(
          size.height,
          greaterThanOrEqualTo(48.0),
          reason: 'mode tab $i height < 48dp',
        );
      }

      // Verify initial selected tab semantic label.
      final nowPlayingSem = tester.getSemantics(
        find.byKey(const ValueKey('player_mode_tab_0')),
      );
      expect(nowPlayingSem.label, 'Now Playing');
      expect(
        nowPlayingSem.flagsCollection.isSelected,
        Tristate.isTrue,
      );

      // Verify header & pill action circle buttons have >= 48x48 hit target.
      expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
      expect(find.byIcon(Icons.smart_display_outlined), findsNothing);
      for (final tooltip in ['Close', 'Jam', 'More options', 'Start Radio', 'Add to Playlist']) {
        final btn = find.byTooltip(tooltip);
        expect(btn, findsOneWidget, reason: 'missing button "$tooltip"');
        final size = tester.getSize(btn);
        expect(
          size.width,
          greaterThanOrEqualTo(48.0),
          reason: '"$tooltip" width < 48dp',
        );
        expect(
          size.height,
          greaterThanOrEqualTo(48.0),
          reason: '"$tooltip" height < 48dp',
        );
      }

      // Tap Lyrics tab and verify active selection updates.
      await tester.tap(find.byKey(const ValueKey('player_mode_tab_1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final lyricsSem = tester.getSemantics(
        find.byKey(const ValueKey('player_mode_tab_1')),
      );
      expect(lyricsSem.label, 'Lyrics');
      expect(lyricsSem.flagsCollection.isSelected, Tristate.isTrue);

        final nowPlayingSemAfter = tester.getSemantics(
          find.byKey(const ValueKey('player_mode_tab_0')),
        );
        expect(nowPlayingSemAfter.flagsCollection.isSelected, Tristate.isFalse);

        expect(tester.takeException(), isNull);
      } finally {
        semanticsHandle.dispose();
      }
    });
  });
}
