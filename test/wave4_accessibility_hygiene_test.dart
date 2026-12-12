import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/queue/queue_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

double _linearizeChannel(double c) {
  return c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
}

double _relativeLuminance(Color color) {
  final r = _linearizeChannel(color.r);
  final g = _linearizeChannel(color.g);
  final b = _linearizeChannel(color.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _wcagContrast(Color foreground, Color background) {
  final blendedFg = Color.alphaBlend(foreground, background);
  final opaqueBg = background.a < 1.0
      ? Color.alphaBlend(background, Colors.black)
      : background;
  final l1 = _relativeLuminance(blendedFg);
  final l2 = _relativeLuminance(opaqueBg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

class _TestYtmAuthExpiredNotifier extends YtmAuthExpiredNotifier {
  _TestYtmAuthExpiredNotifier(this._initial);

  final bool _initial;

  @override
  bool build() => _initial;
}

class _TestAppearanceSettingsNotifier extends AppearanceSettingsNotifier {
  @override
  Future<AppearanceSettings> build() async => const AppearanceSettings();
}

Song _sampleSong(String id, {String title = 'Sample Song'}) {
  return Song(
    id: id,
    title: title,
    artist: 'Artist $id',
    album: 'Album $id',
    albumArtist: 'Artist $id',
    genre: 'Pop',
    year: 2025,
    trackNumber: 1,
    discNumber: 1,
    duration: 210000,
    filePath: '/storage/emulated/0/Music/$id.mp3',
    fileName: '$id.mp3',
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
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
  });

  group('PROD-06 WCAG 2.1 AA contrast tokens', () {
    test('textPrimary, textSecondary, and textMuted meet >= 4.5:1 across Light, Dark, and OLED', () {
      final cases = <String, ({AppSemanticColors tokens, List<Color> surfaces})>{
        'light': (
          tokens: AppSemanticColors.light,
          surfaces: [
            AppSemanticColors.light.surfaceBase,
            AppSemanticColors.light.surfaceElevated,
          ],
        ),
        'dark': (
          tokens: AppSemanticColors.dark,
          surfaces: [
            AppTheme.darkBackground,
            AppTheme.darkSurface,
            AppTheme.darkSurfaceElevated,
            AppTheme.darkSurfaceHighest,
          ],
        ),
        'oled': (
          tokens: AppSemanticColors.oled,
          surfaces: [
            AppTheme.oledBackground,
            AppTheme.oledSurface,
            AppTheme.oledSurfaceElevated,
            AppTheme.oledSurfaceHighest,
          ],
        ),
      };

      for (final entry in cases.entries) {
        final tokens = entry.value.tokens;
        for (final surface in entry.value.surfaces) {
          final primaryContrast = _wcagContrast(tokens.textPrimary, surface);
          final secondaryContrast = _wcagContrast(tokens.textSecondary, surface);
          final mutedContrast = _wcagContrast(tokens.textMuted, surface);

          expect(
            primaryContrast,
            greaterThanOrEqualTo(4.5),
            reason: '${entry.key} textPrimary over $surface failed AA',
          );
          expect(
            secondaryContrast,
            greaterThanOrEqualTo(4.5),
            reason: '${entry.key} textSecondary over $surface failed AA',
          );
          expect(
            mutedContrast,
            greaterThanOrEqualTo(4.5),
            reason: '${entry.key} textMuted over $surface failed AA ($mutedContrast)',
          );
          expect(primaryContrast, greaterThan(secondaryContrast));
          expect(secondaryContrast, greaterThan(mutedContrast));
        }
      }
    });
  });

  group('PROD-11 Accessibility touch targets, semantics & 2.0x text scaling', () {
    testWidgets('AppShell nav bar & expired-auth banner avoid overflow at 2.0x and meet >= 48dp targets', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2200);
      tester.view.devicePixelRatio = 3.0;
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
              GoRoute(
                path: AppRoutes.home,
                builder: (_, _) => const SizedBox.expand(),
              ),
              GoRoute(
                path: AppRoutes.explore,
                builder: (_, _) => const SizedBox.expand(),
              ),
              GoRoute(
                path: AppRoutes.radio,
                builder: (_, _) => const SizedBox.expand(),
              ),
              GoRoute(
                path: AppRoutes.library,
                builder: (_, _) => const SizedBox.expand(),
              ),
              GoRoute(
                path: AppRoutes.search,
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
            ytmAuthExpiredProvider.overrideWith(
              () => _TestYtmAuthExpiredNotifier(true),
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
            routerConfig: router,
            builder: (context, child) {
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child!,
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      final navBarBox = tester.renderObject<RenderBox>(
        find.byKey(const Key('floating_pill_nav_bar')),
      );
      expect(navBarBox.size.height, greaterThanOrEqualTo(64.0));

      expect(find.bySemanticsLabel('Home'), findsOneWidget);
      expect(find.bySemanticsLabel('Search'), findsOneWidget);

      final banner = find.byKey(const Key('ytm_auth_expired_banner'));
      expect(banner, findsOneWidget);

      final signInSize = tester.getSize(
        find.descendant(of: banner, matching: find.byType(TextButton)),
      );
      final dismissSize = tester.getSize(
        find.descendant(of: banner, matching: find.byType(IconButton)),
      );
      expect(signInSize.width, greaterThanOrEqualTo(48.0));
      expect(signInSize.height, greaterThanOrEqualTo(48.0));
      expect(dismissSize.width, greaterThanOrEqualTo(48.0));
      expect(dismissSize.height, greaterThanOrEqualTo(48.0));
    });

    testWidgets('QueueScreen satisfies >= 48dp remove button, Playing semantic label, and 2.0x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 1920);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final songs = [
        _sampleSong('q1', title: 'First Track Title'),
        _sampleSong('q2', title: 'Second Track Title'),
      ];
      final state = PlayerStateModel(
        currentSong: songs.first,
        isPlaying: true,
        queue: songs,
        currentIndex: 0,
        processingState: ProcessingState.ready,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerStateStreamProvider.overrideWith((ref) => Stream.value(state)),
          ],
          child: MaterialApp(
            builder: (context, child) {
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(2.0),
                ),
                child: child!,
              );
            },
            home: const QueueScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel(RegExp('Playing')), findsOneWidget);

      final removeButtons = find.byTooltip('Remove from queue');
      expect(removeButtons, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        final size = tester.getSize(removeButtons.at(i));
        expect(size.width, greaterThanOrEqualTo(48.0));
        expect(size.height, greaterThanOrEqualTo(48.0));
      }
    });
  });

  group('Phase C P3-2 File-backed 5,000-track SQLite benchmark', () {
    test('upserts and queries 5,000 tracks against file-backed NativeDatabase cleanly', () async {
      final tempDir = await Directory.systemTemp.createTemp('paws_5k_sqlite_');
      AppDatabase? db;
      try {
        final dbFile = File(p.join(tempDir.path, 'paws_5k.db'));
        db = AppDatabase.forTesting(NativeDatabase(dbFile));
        final repo = SongRepository(db);

        final songs = List<Song>.generate(
          5000,
          (i) => _sampleSong(
            'track_${i.toString().padLeft(4, '0')}',
            title: i % 100 == 0 ? 'Special Benchmark Song #$i' : 'Library Track #$i',
          ),
        );

        final insertWatch = Stopwatch()..start();
        await repo.upsertSongs(songs);
        insertWatch.stop();

        final totalCount = await repo.getSongCount();
        expect(totalCount, equals(5000));
        expect(dbFile.existsSync(), isTrue);

        final queryWatch = Stopwatch()..start();
        final page = await repo.searchSongsPage(
          query: 'Special Benchmark',
          limit: 50,
          offset: 0,
        );
        final byIds = await repo.getSongsByIds([
          'track_4999',
          'track_2500',
          'track_0000',
        ]);
        queryWatch.stop();

        expect(page.length, equals(50));
        expect(byIds.map((s) => s.id).toList(), [
          'track_4999',
          'track_2500',
          'track_0000',
        ]);
        expect(insertWatch.elapsedMilliseconds, lessThan(15000));
        expect(queryWatch.elapsedMilliseconds, lessThan(2000));
      } finally {
        await db?.close();
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
