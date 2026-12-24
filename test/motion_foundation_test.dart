import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/animation/app_motion.dart';
import 'package:paws_music/core/animation/spring_motion.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'motion_test_player'};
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

  group('AppMotion tokens & helpers', () {
    test('exposes consistent durations, curves, springs, and scale constants',
        () {
      expect(AppMotion.instant, Duration.zero);
      expect(AppMotion.fast.inMilliseconds, greaterThan(0));
      expect(AppMotion.medium, greaterThan(AppMotion.fast));
      expect(AppMotion.slow, greaterThan(AppMotion.medium));
      expect(AppMotion.expressive, greaterThan(AppMotion.slow));

      expect(AppMotion.gentle.stiffness, lessThan(AppMotion.snappy.stiffness));
      expect(AppMotion.lyrics.mass, greaterThan(0));
      expect(AppMotion.sheet.damping, greaterThan(0));

      expect(AppMotion.pressScaleDown, inExclusiveRange(0.85, 1.0));
      expect(AppMotion.activeLineScale, greaterThan(1.0));
      expect(AppMotion.activeWordScale, greaterThanOrEqualTo(AppMotion.activeLineScale));
      expect(AppMotion.activeLineLiftY, lessThan(0));
      expect(AppMotion.defaultGlowIntensity, 0.75);
      expect(AppMotion.distantLineOpacity, closeTo(0.34, 0.001));
    });

    test('resolveDuration, scaleSpring, glow, and blur helpers handle bounds', () {
      expect(
        AppMotion.resolveDuration(const Duration(milliseconds: 200),
            reduceMotion: true),
        Duration.zero,
      );
      expect(
        AppMotion.resolveDuration(const Duration(milliseconds: 200), speed: 2.0),
        const Duration(milliseconds: 100),
      );
      expect(
        AppMotion.resolveDuration(const Duration(milliseconds: 200),
            speed: double.nan),
        const Duration(milliseconds: 200),
      );

      final faster = AppMotion.scaleSpring(AppMotion.lyrics, 1.4);
      expect(faster.stiffness, greaterThan(AppMotion.lyrics.stiffness));
      expect(faster.damping, greaterThan(AppMotion.lyrics.damping));

      expect(AppMotion.resolveGlowBlur(0.75, reduceMotion: true), 0.0);
      expect(AppMotion.resolveGlowBlur(1.0), AppMotion.maxGlowBlurRadius);
      expect(AppMotion.resolveGlowBlur(double.nan), 0.0);

      expect(AppMotion.resolveBackgroundBlur(1.0, reduceMotion: true), 0.0);
      expect(AppMotion.resolveBackgroundBlur(0.0), 0.0);
      expect(
        AppMotion.resolveBackgroundBlur(1.5),
        closeTo(AppMotion.defaultBackgroundBlur * 1.5, 0.01),
      );
    });

    testWidgets(
      'shouldReduceMotion honors MediaQuery.disableAnimationsOf and AppearanceSettings',
      (tester) async {
        var result = false;

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: false),
            child: Builder(
              builder: (context) {
                result = AppMotion.shouldReduceMotion(
                  context,
                  const AppearanceSettings(reduceMotion: false),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(result, isFalse);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Builder(
              builder: (context) {
                result = AppMotion.shouldReduceMotion(
                  context,
                  const AppearanceSettings(reduceMotion: false),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(result, isTrue);

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: false),
            child: Builder(
              builder: (context) {
                result = AppMotion.shouldReduceMotion(
                  context,
                  const AppearanceSettings(reduceMotion: true),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        expect(result, isTrue);
      },
    );
  });

  group('SpringMotion widgets', () {
    testWidgets('SpringAnimatedScale animates toward target and disposes cleanly',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SpringAnimatedScale(
              scale: 1.0,
              child: SizedBox(width: 40, height: 40),
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SpringAnimatedScale(
              scale: 1.15,
              spring: AppMotion.snappy,
              child: SizedBox(width: 40, height: 40),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 32));
      final transform = tester.widget<Transform>(find.byType(Transform));
      expect(transform.transform.getMaxScaleOnAxis(), greaterThan(1.0));

      await tester.pumpAndSettle();
      final settled = tester.widget<Transform>(find.byType(Transform));
      expect(settled.transform.getMaxScaleOnAxis(), closeTo(1.15, 0.01));

      // Dispose mid-flight without throwing
      await tester.pumpWidget(
        const MaterialApp(
          home: Center(
            child: SpringAnimatedScale(
              scale: 0.9,
              child: SizedBox(width: 40, height: 40),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });

    testWidgets('SpringAnimatedScale and SpringAnimatedOffset bypass on Reduce Motion',
        (tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: [
                SpringAnimatedScale(
                  scale: 1.0,
                  child: SizedBox(width: 20, height: 20),
                ),
                SpringAnimatedOffset(
                  offset: Offset.zero,
                  child: SizedBox(width: 20, height: 20),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(
              children: [
                SpringAnimatedScale(
                  scale: 1.25,
                  child: SizedBox(width: 20, height: 20),
                ),
                SpringAnimatedOffset(
                  offset: Offset(0, -12),
                  child: SizedBox(width: 20, height: 20),
                ),
              ],
            ),
          ),
        ),
      );

      // Should snap on the very first frame without needing pumpAndSettle
      final transforms = tester.widgetList<Transform>(find.byType(Transform)).toList();
      expect(transforms[0].transform.getMaxScaleOnAxis(), closeTo(1.25, 0.001));
      expect(transforms[1].transform.getTranslation().y, closeTo(-12.0, 0.001));
    });

    testWidgets('SpringAnimatedOffset animates offset cleanly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: SpringAnimatedOffset(
            offset: Offset.zero,
            child: SizedBox(width: 20, height: 20),
          ),
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: SpringAnimatedOffset(
            offset: Offset(0, -10),
            spring: AppMotion.lyrics,
            child: SizedBox(width: 20, height: 20),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 30));
      final mid = tester.widget<Transform>(find.byType(Transform));
      expect(mid.transform.getTranslation().y, lessThan(0));

      await tester.pumpAndSettle();
      final end = tester.widget<Transform>(find.byType(Transform));
      expect(end.transform.getTranslation().y, closeTo(-10.0, 0.05));
    });

    testWidgets('PressableScale scales down on press and fires onTap',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: PressableScale(
              pressedScale: 0.92,
              onTap: () => tapped = true,
              child: const SizedBox(width: 100, height: 48, child: Text('Press')),
            ),
          ),
        ),
      );

      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Press')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));

      final pressedTransform = tester.widget<Transform>(find.byType(Transform));
      expect(pressedTransform.transform.storage[0], lessThan(0.99));

      await gesture.up();
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
      final releasedTransform = tester.widget<Transform>(find.byType(Transform));
      expect(releasedTransform.transform.storage[0], closeTo(1.0, 0.01));
    });
  });

  group('AppTheme semantic Dark & OLED tokens', () {
    testWidgets('resolves distinct Dark, OLED, and Light semantic colors',
        (tester) async {
      late AppSemanticColors darkSemantic;
      late AppSemanticColors oledSemantic;
      late AppSemanticColors lightSemantic;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Builder(
            builder: (context) {
              darkSemantic = AppTheme.semanticColors(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.oledDarkTheme,
          home: Builder(
            builder: (context) {
              oledSemantic = AppTheme.semanticColors(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Builder(
            builder: (context) {
              lightSemantic = AppTheme.semanticColors(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(darkSemantic.isOled, isFalse);
      expect(darkSemantic.surfaceBase, AppTheme.darkBackground);
      expect(oledSemantic.isOled, isTrue);
      expect(oledSemantic.surfaceBase, Colors.black);
      expect(lightSemantic.isOled, isFalse);
      expect(AppTheme.fontFamily, 'GoogleSans');
    });
  });

  group('AppearanceSettings persistence & Settings UI', () {
    late AppDatabase db;
    late SettingsRepository settingsRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      settingsRepo = SettingsRepository(
        database: db,
        songRepository: SongRepository(db),
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('uses backward-compatible defaults when new keys are absent', () async {
      SharedPreferences.setMockInitialValues({
        'settings_pure_black': true,
        'settings_glass_blur': 20.0,
      });

      final loaded = await settingsRepo.getAppearanceSettings();
      expect(loaded.usePureBlack, isTrue);
      expect(loaded.glassBlur, 20.0);
      expect(loaded.enableLyricsAnimation, isTrue);
      expect(loaded.reduceMotion, isFalse);
      expect(loaded.glowIntensity, 0.75);
      expect(loaded.lyricsAnimationSpeed, 1.0);
      expect(loaded.backgroundBlurIntensity, 1.0);
    });

    test('persists, reloads, and clamps new motion fields safely', () async {
      const custom = AppearanceSettings(
        usePureBlack: true,
        useGlassEffect: true,
        glassBlur: 18.0,
        glassOpacity: 0.25,
        enableLyricsAnimation: false,
        reduceMotion: true,
        glowIntensity: 0.4,
        lyricsAnimationSpeed: 1.25,
        backgroundBlurIntensity: 1.35,
      );

      await settingsRepo.saveAppearanceSettings(custom);
      final reloaded = await settingsRepo.getAppearanceSettings();
      expect(reloaded, equals(custom));

      final clamped = custom.copyWith(
        glowIntensity: 9.0,
        lyricsAnimationSpeed: 0.1,
        backgroundBlurIntensity: -5.0,
      );
      expect(clamped.glowIntensity, 1.0);
      expect(clamped.lyricsAnimationSpeed, 0.7);
      expect(clamped.backgroundBlurIntensity, 0.0);

      final nanSafe = custom.copyWith(
        glowIntensity: double.nan,
        lyricsAnimationSpeed: double.infinity,
      );
      expect(nanSafe.glowIntensity, 0.4);
      expect(nanSafe.lyricsAnimationSpeed, 1.25);
    });

    test('AppearanceSettingsNotifier updates and persists motion fields',
        () async {
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ],
      );
      addTearDown(container.dispose);

      await container.read(appearanceSettingsProvider.future);
      final notifier = container.read(appearanceSettingsProvider.notifier);

      await notifier.toggleEnableLyricsAnimation();
      await notifier.toggleReduceMotion();
      await notifier.setGlowIntensity(0.5);
      await notifier.setLyricsAnimationSpeed(1.3);
      await notifier.setBackgroundBlurIntensity(0.8);

      final state = container.read(appearanceSettingsProvider).value!;
      expect(state.enableLyricsAnimation, isFalse);
      expect(state.reduceMotion, isTrue);
      expect(state.glowIntensity, 0.5);
      expect(state.lyricsAnimationSpeed, 1.3);
      expect(state.backgroundBlurIntensity, 0.8);

      final persisted = await settingsRepo.getAppearanceSettings();
      expect(persisted, equals(state));
    });

    testWidgets('Glass & Motion settings page toggles and sliders update provider',
        (tester) async {
      final songRepo = SongRepository(db);
      final albumRepo = AlbumRepository(db);
      final artistRepo = ArtistRepository(db);
      final playlistRepo = PlaylistRepository(db);

      late ProviderContainer container;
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
          child: Consumer(
            builder: (context, ref, child) {
              container = ProviderScope.containerOf(context);
              return const MaterialApp(home: SettingsScreen());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Glass'));
      await tester.pumpAndSettle();

      expect(find.text('Glass & Appearance'), findsOneWidget);

      final lyricsAnimSwitch =
          find.byKey(const ValueKey('settings_lyrics_animation_switch'));
      await tester.scrollUntilVisible(lyricsAnimSwitch, 200);
      await tester.ensureVisible(lyricsAnimSwitch);
      await tester.pumpAndSettle();
      await tester.tap(lyricsAnimSwitch);
      await tester.pumpAndSettle();

      final reduceMotionSwitch =
          find.byKey(const ValueKey('settings_reduce_motion_switch'));
      await tester.scrollUntilVisible(reduceMotionSwitch, 200);
      await tester.ensureVisible(reduceMotionSwitch);
      await tester.pumpAndSettle();
      await tester.tap(reduceMotionSwitch);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings_bg_blur_slider')),
        200,
      );

      final glowSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('settings_glow_intensity_slider')),
      );
      glowSlider.onChanged?.call(0.5);
      await tester.pumpAndSettle();

      final speedSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('settings_lyrics_speed_slider')),
      );
      speedSlider.onChanged?.call(1.2);
      await tester.pumpAndSettle();

      final blurSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('settings_bg_blur_slider')),
      );
      blurSlider.onChanged?.call(0.6);
      await tester.pumpAndSettle();

      final updated = container.read(appearanceSettingsProvider).value!;
      expect(updated.enableLyricsAnimation, isFalse);
      expect(updated.reduceMotion, isTrue);
      expect(updated.glowIntensity, 0.5);
      expect(updated.lyricsAnimationSpeed, 1.2);
      expect(updated.backgroundBlurIntensity, 0.6);
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('1.20x'), findsOneWidget);
      expect(find.text('60%'), findsOneWidget);
    });
  });

  group('AudioPlayerService fade & crossfade safety', () {
    setUp(() {
      SleepTimerService.instance.cancel();
      AudioPlayerService.instance
          .setCrossfadeConfig(const AudioCrossfadeConfig());
    });

    tearDown(() {
      SleepTimerService.instance.cancel();
      AudioPlayerService.instance
          .setCrossfadeConfig(const AudioCrossfadeConfig());
    });

    test('AudioCrossfadeConfig defaults disabled and maps seconds cleanly', () {
      const def = AudioCrossfadeConfig();
      expect(def.enabled, isFalse);
      expect(def.clampedSteps, 8);

      final off = AudioCrossfadeConfig.fromSeconds(0);
      expect(off.enabled, isFalse);

      final on = AudioCrossfadeConfig.fromSeconds(5);
      expect(on.enabled, isTrue);
      expect(on.clampedFadeOut.inMilliseconds, greaterThan(0));
      expect(on.clampedFadeIn.inMilliseconds, greaterThan(0));
    });

    test('AudioPlayerService crossfade config toggles safely via applyAdvancedSettings',
        () async {
      final service = AudioPlayerService.instance;
      expect(service.crossfadeConfig.enabled, isFalse);

      await service.applyAdvancedSettings(crossfadeSeconds: 4);
      expect(service.crossfadeConfig.enabled, isTrue);

      await service.applyAdvancedSettings(crossfadeSeconds: 0);
      expect(service.crossfadeConfig.enabled, isFalse);
    });

    test('fadeVolumeRange, fadeOutAndPause, and cancelSleepFade stay safe on edge inputs',
        () async {
      final service = AudioPlayerService.instance;

      await service.fadeVolumeRange(
        from: double.nan,
        to: 0.8,
        duration: Duration.zero,
      );
      await service.fadeVolumeRange(
        from: 1.0,
        to: 0.5,
        duration: const Duration(milliseconds: 12),
        steps: 3,
      );

      // Zero-duration fadeOutAndPause should exit immediately without hanging
      await service.fadeOutAndPause(duration: Duration.zero);
      expect(service.isSleepFading, isFalse);

      // Concurrent fade + immediate cancelSleepFade must reset fading state cleanly
      final fadeFuture =
          service.fadeOutAndPause(duration: const Duration(milliseconds: 80));
      service.cancelSleepFade();
      await fadeFuture;
      expect(service.isSleepFading, isFalse);

      // SleepTimerService start + cancel integration
      SleepTimerService.instance.setTimer(const Duration(seconds: 5));
      expect(SleepTimerService.instance.isActive, isTrue);
      SleepTimerService.instance.cancel();
      expect(SleepTimerService.instance.isActive, isFalse);
      expect(service.isSleepFading, isFalse);
    });
  });
}
