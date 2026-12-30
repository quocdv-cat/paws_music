import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/lyrics/lyrics_screen.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/widgets/glass_container.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 1x1 opaque magenta PNG for local file-backed artwork tests.
final List<int> _kTinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
);

class _FakePlayerService implements AudioPlayerService {
  _FakePlayerService(PlayerStateModel initial)
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _LiveAppearanceNotifier extends AppearanceSettingsNotifier {
  _LiveAppearanceNotifier(this._initial);

  final AppearanceSettings _initial;

  @override
  Future<AppearanceSettings> build() async => _initial;

  void emitLive(AppearanceSettings next) {
    state = AsyncValue.data(next);
  }
}

class _LiveFasterGlassNotifier extends FasterGlassNotifier {
  _LiveFasterGlassNotifier(this._initial);

  final bool? _initial;

  @override
  Future<bool?> build() async => _initial;

  void emitMode(bool? next) {
    state = AsyncValue.data(next);
  }
}

Song _makeSong(String id, {String? artworkPath}) {
  return Song(
    id: id,
    title: 'Glass Track $id',
    artist: 'Glass Artist',
    album: 'Glass Album',
    albumArtist: 'Glass Artist',
    genre: 'Electronic',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 210000,
    filePath: '/storage/emulated/0/Music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 5000000,
    artworkPath: artworkPath,
    dateAdded: DateTime.utc(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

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
    PlayerScreen.forceRenderBackdropInTest = false;
    LyricsScreen.forceRenderBackdropInTest = false;
    await db.close();
  });

  group('GlassContainer live blur/opacity controls & BackdropFilter optimization (#9)', () {
    testWidgets(
      'updates BackdropFilter sigma and tint alpha live, decouples from backgroundBlurIntensity, and omits BackdropFilter when disabled/zero/reduceMotion',
      (tester) async {
        late ProviderContainer container;
        final notifier = _LiveAppearanceNotifier(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 6.0,
            glassOpacity: 0.08,
            backgroundBlurIntensity: 0.0, // must NOT kill GlassContainer blur
            reduceMotion: false,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider.overrideWith(() => _LiveFasterGlassNotifier(false)),
              appearanceSettingsProvider.overrideWith(() => notifier),
            ],
            child: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return MaterialApp(
                  theme: AppTheme.oledDarkTheme,
                  home: const Scaffold(
                    body: Center(
                      child: GlassContainer(
                        key: ValueKey('target_glass'),
                        padding: EdgeInsets.all(16),
                        child: Text('Glass Surface'),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Low blur (6px) & low opacity (8%) active even when backgroundBlurIntensity == 0.0
        final filterLow = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
        expect(
          filterLow.filter,
          ImageFilter.blur(sigmaX: 6.0, sigmaY: 6.0, tileMode: TileMode.clamp),
        );
        // Active BackdropFilter is wrapped in RepaintBoundary + ClipRRect
        expect(
          find.ancestor(
            of: find.byType(BackdropFilter),
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );
        final lowGrad = (tester
                .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                .decoration as BoxDecoration)
            .gradient as LinearGradient;
        expect(lowGrad.colors[1].a, closeTo(0.08, 0.02));

        // Live update to High blur (28px) & High opacity (48%)
        notifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 28.0,
            glassOpacity: 0.48,
            backgroundBlurIntensity: 0.0,
            reduceMotion: false,
          ),
        );
        await tester.pumpAndSettle();

        final filterHigh = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
        expect(
          filterHigh.filter,
          ImageFilter.blur(sigmaX: 28.0, sigmaY: 28.0, tileMode: TileMode.clamp),
        );
        final highGrad = (tester
                .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                .decoration as BoxDecoration)
            .gradient as LinearGradient;
        expect(highGrad.colors[1].a, closeTo(0.48, 0.02));
        expect(highGrad.colors[1].a, greaterThan(lowGrad.colors[1].a + 0.30));

        // glassBlur == 0.0 -> 0 BackdropFilter (zero saveLayer)
        notifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 0.0,
            glassOpacity: 0.48,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);

        // reduceMotion == true -> 0 BackdropFilter (zero saveLayer)
        notifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 24.0,
            glassOpacity: 0.25,
            reduceMotion: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);

        // useGlassEffect == false -> 0 BackdropFilter & opaque solid surface
        notifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: false,
            glassBlur: 24.0,
            glassOpacity: 0.10,
            reduceMotion: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);
        final offGrad = (tester
                .widget<AnimatedContainer>(find.byType(AnimatedContainer))
                .decoration as BoxDecoration)
            .gradient as LinearGradient;
        expect(offGrad.colors[1].a, greaterThanOrEqualTo(0.95));

        expect(container.read(appearanceSettingsProvider).value?.useGlassEffect, isFalse);
      },
    );

    testWidgets(
      'lowEnd device respects explicit Faster Glass OFF override while defaulting to 0 BackdropFilter in Auto mode',
      (tester) async {
        final fasterNotifier = _LiveFasterGlassNotifier(null);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deviceTierProvider.overrideWith((ref) async => DeviceTier.lowEnd),
              fasterGlassProvider.overrideWith(() => fasterNotifier),
              appearanceSettingsProvider.overrideWith(
                () => _LiveAppearanceNotifier(
                  const AppearanceSettings(
                    useGlassEffect: true,
                    glassBlur: 20.0,
                    glassOpacity: 0.20,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const Scaffold(
                body: GlassContainer(child: Text('LowEnd Glass')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Auto mode on lowEnd -> skips BackdropFilter
        expect(find.byType(BackdropFilter), findsNothing);

        // User explicitly turns OFF Faster Glass -> live blur activates at 20px
        fasterNotifier.emitMode(false);
        await tester.pumpAndSettle();
        final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
        expect(
          filter.filter,
          ImageFilter.blur(sigmaX: 20.0, sigmaY: 20.0, tileMode: TileMode.clamp),
        );
      },
    );
  });

  group('FloatingPillNavBar & MiniPlayer live glass propagation', () {
    testWidgets(
      'updates BackdropFilter sigma live across FloatingPillNavBar and MiniPlayer and drops to 0 BackdropFilter when OFF/zero/reduceMotion',
      (tester) async {
        final song = _makeSong('nav_mini_1');
        final fakePlayer = _FakePlayerService(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            currentIndex: 0,
            isPlaying: true,
          ),
        );
        addTearDown(fakePlayer.dispose);

        final appearanceNotifier = _LiveAppearanceNotifier(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 4.0,
            glassOpacity: 0.10,
            reduceMotion: false,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider.overrideWith(() => _LiveFasterGlassNotifier(false)),
              appearanceSettingsProvider.overrideWith(() => appearanceNotifier),
              audioPlayerServiceProvider.overrideWithValue(fakePlayer),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
              playerStateStreamProvider.overrideWith((ref) => fakePlayer.stateStream),
            ],
            child: MaterialApp(
              theme: AppTheme.oledDarkTheme,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MiniPlayer(),
                      FloatingPillNavBar(
                        selectedIndex: 0,
                        labels: const [
                          'Home',
                          'Library',
                          'Radio',
                          'Search',
                          'Settings',
                        ],
                        onDestinationSelected: (_) {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final lowFilters = tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
        expect(lowFilters.length, 2);
        for (final bf in lowFilters) {
          expect(
            bf.filter,
            ImageFilter.blur(sigmaX: 4.0, sigmaY: 4.0, tileMode: TileMode.clamp),
          );
        }

        // Update to high blur (26px)
        appearanceNotifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 26.0,
            glassOpacity: 0.45,
          ),
        );
        await tester.pumpAndSettle();
        final highFilters = tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
        expect(highFilters.length, 2);
        for (final bf in highFilters) {
          expect(
            bf.filter,
            ImageFilter.blur(sigmaX: 26.0, sigmaY: 26.0, tileMode: TileMode.clamp),
          );
        }

        // Turn OFF Liquid Glass -> 0 BackdropFilter across both components
        appearanceNotifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: false,
            glassBlur: 26.0,
            glassOpacity: 0.45,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);

        // Turn back ON with reduceMotion == true -> still 0 BackdropFilter
        appearanceNotifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 26.0,
            glassOpacity: 0.45,
            reduceMotion: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );
  });

  group('PlayerScreen & LyricsScreen backgroundBlurIntensity full 0..150% range', () {
    test('resolveBackdropBlurSigma scales cleanly past 1.0 up to 1.5 and zeroes on reduceMotion', () {
      expect(PlayerScreen.resolveBackdropBlurSigma(0.0, reduceMotion: false), 0.0);
      expect(PlayerScreen.resolveBackdropBlurSigma(1.0, reduceMotion: false), 18.0);
      expect(PlayerScreen.resolveBackdropBlurSigma(1.5, reduceMotion: false), 27.0);
      expect(PlayerScreen.resolveBackdropBlurSigma(1.5, reduceMotion: true), 0.0);

      expect(LyricsScreen.resolveBackdropBlurSigma(0.0, reduceMotion: false), 0.0);
      expect(LyricsScreen.resolveBackdropBlurSigma(1.0, reduceMotion: false), 24.0);
      expect(LyricsScreen.resolveBackdropBlurSigma(1.5, reduceMotion: false), 36.0);
      expect(LyricsScreen.resolveBackdropBlurSigma(1.5, reduceMotion: true), 0.0);
    });

    testWidgets(
      'PlayerScreen updates backdrop ImageFiltered live between 0.0 (unblurred, 0 filter) and 1.5 (27px blur)',
      (tester) async {
        final tempDir = Directory.systemTemp.createTempSync('paws_player_bg_');
        addTearDown(() {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        });
        final artFile = File(p.join(tempDir.path, 'cover.png'));
        artFile.writeAsBytesSync(_kTinyPngBytes, flush: true);

        PlayerScreen.forceRenderBackdropInTest = true;
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final song = _makeSong('player_bg_1', artworkPath: artFile.path);
        final fakePlayer = _FakePlayerService(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            currentIndex: 0,
            isPlaying: false,
            duration: const Duration(minutes: 3),
          ),
        );
        addTearDown(fakePlayer.dispose);

        final appearanceNotifier = _LiveAppearanceNotifier(
          const AppearanceSettings(
            useGlassEffect: true,
            backgroundBlurIntensity: 0.0,
            reduceMotion: false,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              albumRepositoryProvider.overrideWithValue(albumRepo),
              artistRepositoryProvider.overrideWithValue(artistRepo),
              playlistRepositoryProvider.overrideWithValue(playlistRepo),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider.overrideWith(() => _LiveFasterGlassNotifier(false)),
              appearanceSettingsProvider.overrideWith(() => appearanceNotifier),
              audioPlayerServiceProvider.overrideWithValue(fakePlayer),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              playerStateStreamProvider.overrideWith((ref) => fakePlayer.stateStream),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        // At 0.0 -> ImageFiltered is omitted (unblurred artwork rendered directly)
        expect(find.byKey(const ValueKey('player_backdrop_blur_filter')), findsNothing);

        // At 1.5 -> ImageFiltered uses full 27.0px sigma (18.0 * 1.5)
        appearanceNotifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            backgroundBlurIntensity: 1.5,
            reduceMotion: false,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final filterWidget = tester.widget<ImageFiltered>(
          find.byKey(const ValueKey('player_backdrop_blur_filter')),
        );
        expect(
          filterWidget.imageFilter,
          ImageFilter.blur(sigmaX: 27.0, sigmaY: 27.0, tileMode: TileMode.clamp),
        );
        // Drain ColorScheme.fromImageProvider timeout timer cleanly.
        await tester.pump(const Duration(seconds: 6));
      },
    );
  });

  group('PlaylistDetailScreen frosted controls honor Glass settings', () {
    testWidgets(
      'updates frosted buttons sigma live and omits all BackdropFilter when Glass OFF or reduceMotion ON',
      (tester) async {
        final song = _makeSong('pl_glass_1');
        await songRepo.upsertSongs([song]);
        final createdPlaylistId =
            await playlistRepo.createPlaylist(name: 'Glass Mix');
        await playlistRepo.addSongToPlaylist(createdPlaylistId, song.id);
        final playlistWithSongs =
            await playlistRepo.getPlaylistWithSongs(createdPlaylistId);
        expect(playlistWithSongs, isNotNull);

        final appearanceNotifier = _LiveAppearanceNotifier(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 22.0,
            glassOpacity: 0.30,
            reduceMotion: false,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              albumRepositoryProvider.overrideWithValue(albumRepo),
              artistRepositoryProvider.overrideWithValue(artistRepo),
              playlistRepositoryProvider.overrideWithValue(playlistRepo),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider.overrideWith(() => _LiveFasterGlassNotifier(false)),
              appearanceSettingsProvider.overrideWith(() => appearanceNotifier),
              playlistWithSongsProvider(createdPlaylistId)
                  .overrideWith((ref) async => playlistWithSongs),
              currentSongProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: PlaylistDetailScreen(playlistId: createdPlaylistId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final activeFilters =
            tester.widgetList<BackdropFilter>(find.byType(BackdropFilter)).toList();
        expect(activeFilters, isNotEmpty);
        for (final bf in activeFilters) {
          expect(
            bf.filter,
            ImageFilter.blur(sigmaX: 22.0, sigmaY: 22.0, tileMode: TileMode.clamp),
          );
        }

        // Disable Glass -> 0 BackdropFilter in PlaylistDetailScreen
        appearanceNotifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: false,
            glassBlur: 22.0,
            glassOpacity: 0.30,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);

        // Enable Glass + Reduce Motion -> still 0 BackdropFilter
        appearanceNotifier.emitLive(
          const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 22.0,
            glassOpacity: 0.30,
            reduceMotion: true,
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNothing);
      },
    );
  });

  group('Settings Glass & Appearance Live Preview & Persistence', () {
    testWidgets(
      'displays live preview, indicates 12px Faster Glass cap on midRange, unlocks 30px when toggled OFF, and persists across restart',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        SharedPreferences.setMockInitialValues({
          'settings_glass_effect': true,
          'settings_glass_blur': 30.0,
          'settings_glass_opacity': 0.20,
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
              deviceTierProvider.overrideWith((ref) async => DeviceTier.midRange),
            ],
            child: MaterialApp(
              theme: AppTheme.oledDarkTheme,
              home: const SettingsScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Navigate into Glass & Appearance subpage
        await tester.tap(find.byIcon(Icons.water_drop_outlined));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('settings_glass_live_preview')), findsOneWidget);
        expect(find.byKey(const ValueKey('settings_glass_preview_surface')), findsOneWidget);

        // On midRange with default Auto Faster Glass, 30px blur is clearly marked as capped to 12px
        final statusText = tester.widget<Text>(
          find.byKey(const ValueKey('settings_glass_preview_status')),
        );
        expect(statusText.data, contains('12 px'));
        final cappedFilter = tester.widget<BackdropFilter>(
          find.descendant(
            of: find.byKey(const ValueKey('settings_glass_preview_surface')),
            matching: find.byType(BackdropFilter),
          ),
        );
        expect(
          cappedFilter.filter,
          ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0, tileMode: TileMode.clamp),
        );

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_faster_glass_switch')),
          120,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_faster_glass_switch')),
        );
        await tester.pumpAndSettle();
        // Turn OFF Faster Glass -> live preview immediately jumps to full 30px blur
        await tester.tap(find.byKey(const ValueKey('settings_faster_glass_switch')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_glass_preview_surface')),
          -120,
        );
        final unlockedStatus = tester.widget<Text>(
          find.byKey(const ValueKey('settings_glass_preview_status')),
        );
        expect(unlockedStatus.data, contains('30 px'));
        final fullFilter = tester.widget<BackdropFilter>(
          find.descendant(
            of: find.byKey(const ValueKey('settings_glass_preview_surface')),
            matching: find.byType(BackdropFilter),
          ),
        );
        expect(
          fullFilter.filter,
          ImageFilter.blur(sigmaX: 30.0, sigmaY: 30.0, tileMode: TileMode.clamp),
        );

        // Scroll to confirm the Glass Blur readout matches 30 px
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_glass_blur_value')),
          120,
        );
        expect(find.text('30 px'), findsOneWidget);

        // Scroll back up to Liquid Glass switch & turn OFF -> removes BackdropFilter & persists
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_glass_effect_switch')),
          -120,
        );
        await tester.ensureVisible(
          find.byKey(const ValueKey('settings_glass_effect_switch')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('settings_glass_effect_switch')));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_glass_preview_surface')),
          -120,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('settings_glass_preview_surface')),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );

        final persisted = await settingsRepo.getAppearanceSettings();
        expect(persisted.useGlassEffect, isFalse);
        expect(persisted.glassBlur, 30.0);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(kFasterGlassModeKey), isFalse);
      },
    );

    test('serializes rapid slider persistence calls so final value wins in SharedPreferences', () async {
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          songRepositoryProvider.overrideWithValue(songRepo),
          albumRepositoryProvider.overrideWithValue(albumRepo),
          artistRepositoryProvider.overrideWithValue(artistRepo),
          playlistRepositoryProvider.overrideWithValue(playlistRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ],
      );
      addTearDown(container.dispose);

      await container.read(appearanceSettingsProvider.future);
      final notifier = container.read(appearanceSettingsProvider.notifier);

      await Future.wait([
        notifier.setGlassBlur(4.0),
        notifier.setGlassBlur(12.0),
        notifier.setGlassBlur(20.0),
        notifier.setGlassBlur(28.0),
      ]);

      final persisted = await settingsRepo.getAppearanceSettings();
      expect(persisted.glassBlur, 28.0);
    });
  });
}
