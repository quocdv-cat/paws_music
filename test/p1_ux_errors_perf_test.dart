import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:paws_music/screens/search/search_screen.dart';
import 'package:paws_music/screens/song_details/song_details_screen.dart';
import 'package:paws_music/widgets/animated_play_pause_button.dart';
import 'package:paws_music/widgets/empty_state_view.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyAudioPlayerService implements AudioPlayerService {
  _SpyAudioPlayerService([PlayerStateModel initial = const PlayerStateModel()])
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  void emitState(PlayerStateModel next) {
    _subject.add(next);
  }

  @override
  Future<void> play() async {
    _subject.add(_subject.value.copyWith(isPlaying: true));
  }

  @override
  Future<void> pause() async {
    _subject.add(_subject.value.copyWith(isPlaying: false));
  }

  @override
  Future<void> toggleShuffle() async {
    final next = _subject.value.shuffleMode == ShuffleMode.on
        ? ShuffleMode.off
        : ShuffleMode.on;
    _subject.add(_subject.value.copyWith(shuffleMode: next));
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    _subject.add(_subject.value.copyWith(repeatMode: mode));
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

class _FixedAppearanceSettingsNotifier extends AppearanceSettingsNotifier {
  _FixedAppearanceSettingsNotifier(this._settings);

  final AppearanceSettings _settings;

  @override
  Future<AppearanceSettings> build() async => _settings;
}

class _FakeLyricsRepository extends LyricsRepository {
  @override
  Future<int> getLyricsDelayMs() async => 0;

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
  String filePath = '/music/track.flac',
  String format = 'FLAC',
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: artist,
    genre: 'Electronic',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 215000,
    filePath: filePath,
    fileName: '$id.flac',
    format: format,
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4200000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_p1_ux_errors_perf'};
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
  });

  tearDown(() {
    SleepTimerService.instance.cancel();
  });

  group('P1 #19: AppShell global error SnackBar & YTM auth-expired banner', () {
    testWidgets(
      'AppShell shows floating SnackBar on lastError when not on PlayerScreen and avoids duplicate when PlayerScreen is on top',
      (tester) async {
        final spyPlayer = _SpyAudioPlayerService();
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async {
          spyPlayer.dispose();
          await db.close();
        });

        final router = GoRouter(
          initialLocation: AppRoutes.home,
          routes: [
            ShellRoute(
              builder: (_, _, child) => AppShell(child: child),
              routes: [
                GoRoute(
                  path: AppRoutes.home,
                  builder: (_, _) => const SizedBox.expand(),
                ),
              ],
            ),
            GoRoute(
              path: AppRoutes.player,
              builder: (_, _) => const PlayerScreen(),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
              lyricsRepositoryProvider.overrideWithValue(_FakeLyricsRepository()),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        // Emit playback error while on Home inside AppShell
        spyPlayer.emitState(
          const PlayerStateModel(lastError: 'Stream unavailable'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text('Stream unavailable'), findsOneWidget);
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.behavior, SnackBarBehavior.floating);

        // Emit same error again (e.g., position tick) -> still only 1 SnackBar
        spyPlayer.emitState(
          const PlayerStateModel(
            lastError: 'Stream unavailable',
            position: Duration(seconds: 1),
          ),
        );
        await tester.pump();
        expect(find.byType(SnackBar), findsOneWidget);

        // Clear snackbar, push PlayerScreen, emit new error -> only PlayerScreen shows its SnackBar (no duplicate!)
        ScaffoldMessenger.of(
          tester.element(find.byType(AppShell)),
        ).clearSnackBars();
        await tester.pump();

        router.push(AppRoutes.player);
        await tester.pumpAndSettle();
        expect(find.byType(PlayerScreen), findsOneWidget);

        spyPlayer.emitState(
          const PlayerStateModel(lastError: 'Decoder failed'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text('Playback error: Decoder failed'), findsOneWidget);
        expect(find.text('Decoder failed'), findsNothing);
      },
    );

    testWidgets(
      'AppShell displays dismissible bilingual YTM auth-expired banner and navigates to Settings on Sign in',
      (tester) async {
        final spyPlayer = _SpyAudioPlayerService();
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async {
          spyPlayer.dispose();
          await db.close();
        });

        final router = GoRouter(
          initialLocation: AppRoutes.home,
          routes: [
            ShellRoute(
              builder: (_, _, child) => AppShell(child: child),
              routes: [
                GoRoute(
                  path: AppRoutes.home,
                  builder: (_, _) => const SizedBox.expand(),
                ),
              ],
            ),
            GoRoute(
              path: AppRoutes.settings,
              builder: (_, _) => const Scaffold(
                body: Center(child: Text('Settings Target')),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('ytm_auth_expired_banner')), findsNothing);

        final container = ProviderScope.containerOf(
          tester.element(find.byType(AppShell)),
        );
        container.read(ytmAuthExpiredProvider.notifier).setExpired(true);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('ytm_auth_expired_banner')), findsOneWidget);
        expect(find.text('Sign in'), findsOneWidget);

        // Dismiss via close icon clears ytmAuthExpiredProvider
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(container.read(ytmAuthExpiredProvider), isFalse);
        expect(find.byKey(const Key('ytm_auth_expired_banner')), findsNothing);

        // Re-show and tap Sign in -> navigates to AppRoutes.settings
        container.read(ytmAuthExpiredProvider.notifier).setExpired(true);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign in'));
        await tester.pumpAndSettle();
        expect(find.text('Settings Target'), findsOneWidget);
      },
    );
  });

  group('P1 #19: EmptyStateView Reduce Motion', () {
    testWidgets(
      'disables slide/fade tween when AppearanceSettings.reduceMotion is true and works without ProviderScope',
      (tester) async {
        // With ProviderScope and reduceMotion: true
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appearanceSettingsProvider.overrideWith(
                () => _FixedAppearanceSettingsNotifier(
                  const AppearanceSettings(reduceMotion: true),
                ),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: EmptyStateView.library(),
              ),
            ),
          ),
        );
        await tester.pump();

        final tweenBuilder = tester.widget<TweenAnimationBuilder<double>>(
          find.byType(TweenAnimationBuilder<double>),
        );
        expect(tweenBuilder.duration, Duration.zero);
        expect(tweenBuilder.tween.begin, 1.0);
        expect(tweenBuilder.tween.end, 1.0);

        final opacityWidget = tester.widget<Opacity>(find.byType(Opacity));
        expect(opacityWidget.opacity, 1.0);

        // Also works safely without a ProviderScope ancestor
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: Scaffold(
                body: EmptyStateView.favorites(),
              ),
            ),
          ),
        );
        await tester.pump();

        final noScopeTween = tester.widget<TweenAnimationBuilder<double>>(
          find.byType(TweenAnimationBuilder<double>),
        );
        expect(noScopeTween.duration, Duration.zero);
        expect(noScopeTween.tween.begin, 1.0);
      },
    );
  });

  group('P1 #23: PlayerScreen Rebuild Isolation', () {
    testWidgets(
      'toggling play/pause, shuffle, and repeat does NOT rebuild ShaderMask/artwork backdrop',
      (tester) async {
        final song = _makeSong('iso_1');
        final spyPlayer = _SpyAudioPlayerService(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            currentIndex: 0,
            isPlaying: false,
            shuffleMode: ShuffleMode.off,
            repeatMode: RepeatMode.off,
          ),
        );
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(() async {
          spyPlayer.dispose();
          await db.close();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
              lyricsRepositoryProvider.overrideWithValue(_FakeLyricsRepository()),
            ],
            child: const MaterialApp(
              home: PlayerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final initialShaderMask =
            tester.widget<ShaderMask>(find.byType(ShaderMask));
        expect(
          tester
              .widget<AnimatedPlayPauseButton>(
                find.byType(AnimatedPlayPauseButton),
              )
              .isPlaying,
          isFalse,
        );

        // Toggle play/pause
        spyPlayer.emitState(spyPlayer.currentState.copyWith(isPlaying: true));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(
          tester
              .widget<AnimatedPlayPauseButton>(
                find.byType(AnimatedPlayPauseButton),
              )
              .isPlaying,
          isTrue,
        );
        expect(
          identical(
            initialShaderMask,
            tester.widget<ShaderMask>(find.byType(ShaderMask)),
          ),
          isTrue,
        );

        // Toggle shuffle and repeat
        spyPlayer.emitState(
          spyPlayer.currentState.copyWith(
            shuffleMode: ShuffleMode.on,
            repeatMode: RepeatMode.one,
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byIcon(Icons.repeat_one_rounded), findsOneWidget);
        expect(
          identical(
            initialShaderMask,
            tester.widget<ShaderMask>(find.byType(ShaderMask)),
          ),
          isTrue,
        );
      },
    );
  });

  group('Audit Polish: L-03, M-05, L-05', () {
    test(
      'L-03: YouTubeInnerTubeService does NOT prepend VL for MPREb_, OLAK5uy_, FEmusic_, or VL browseIds',
      () async {
        final requestedBrowseIds = <String>[];
        const session = YouTubeAccountSession(
          cookie: 'SAPISID=test; SID=test',
          visitorData: 'vis',
        );

        final mockClient = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requestedBrowseIds.add(body['browseId'] as String);
          return http.Response.bytes(
            utf8.encode(jsonEncode(<String, dynamic>{})),
            200,
          );
        });

        final service = YouTubeInnerTubeService(client: mockClient);

        await service.getPlaylistTracks(session, 'MPREb_album123');
        await service.getPlaylistTracks(session, 'OLAK5uy_album456');
        await service.getPlaylistTracks(session, 'FEmusic_liked_videos');
        await service.getPlaylistTracks(session, 'VLPL789');
        await service.getPlaylistTracks(session, 'PL789');

        expect(requestedBrowseIds, [
          'MPREb_album123',
          'OLAK5uy_album456',
          'FEmusic_liked_videos',
          'VLPL789',
          'VLPL789',
        ]);
      },
    );

    testWidgets(
      'L-03: SearchScreen keeps _searchController synchronized with ytmSearchQueryProvider on YTM tab',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final songRepo = SongRepository(db);
        final albumRepo = AlbumRepository(db);
        final artistRepo = ArtistRepository(db);
        final playlistRepo = PlaylistRepository(db);
        final settingsRepo = SettingsRepository(
          database: db,
          songRepository: songRepo,
          albumRepository: albumRepo,
          artistRepository: artistRepo,
          playlistRepository: playlistRepo,
        );
        addTearDown(() async {
          await db.close();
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
            child: const MaterialApp(home: SearchScreen()),
          ),
        );
        await tester.pumpAndSettle();

        final container = ProviderScope.containerOf(
          tester.element(find.byType(SearchScreen)),
        );
        container.read(ytmSearchQueryProvider.notifier).setQuery('Lofi Beats');

        await tester.tap(find.text('YouTube Music'));
        await tester.pumpAndSettle();

        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.controller?.text, 'Lofi Beats');
        expect(container.read(searchQueryProvider), 'Lofi Beats');

        // Clearing via clear icon clears both searchQueryProvider and ytmSearchQueryProvider
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        expect(textField.controller?.text, isEmpty);
        expect(container.read(searchQueryProvider), isEmpty);
        expect(container.read(ytmSearchQueryProvider), isEmpty);
      },
    );

    testWidgets(
      'M-05: SongDetailsScreen labels content:// as local MediaStore instead of Online stream',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final songRepo = SongRepository(db);
        addTearDown(() async {
          await db.close();
        });

        await songRepo.upsertSongs([
          _makeSong(
            'content_1',
            title: 'Local MediaStore Track',
            filePath: 'content://media/external/audio/media/42',
          ),
        ]);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
            ],
            child: const MaterialApp(
              home: SongDetailsScreen(songId: 'content_1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Online stream'), findsNothing);
        expect(find.text('Local (MediaStore)'), findsOneWidget);
      },
    );

    testWidgets(
      'L-05: PlaylistDetailScreen keeps MiniPlayer mounted across empty->song transitions',
      (tester) async {
        final song = _makeSong('pl_s1', title: 'Playlist Song');
        final spyPlayer = _SpyAudioPlayerService();
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final songRepo = SongRepository(db);
        final playlistRepo = PlaylistRepository(db);
        await songRepo.upsertSongs([song]);
        final playlistId = await playlistRepo.createPlaylist(name: 'Chill Mix');
        await playlistRepo.addSongToPlaylist(playlistId, song.id);
        addTearDown(() async {
          spyPlayer.dispose();
          await db.close();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              playlistRepositoryProvider.overrideWithValue(playlistRepo),
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
            ],
            child: MaterialApp(
              home: PlaylistDetailScreen(playlistId: playlistId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // MiniPlayer is mounted even when currentSong is null so AnimatedSwitcher can animate appear/disappear
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(
          find.byKey(const ValueKey('mini_player_empty')),
          findsOneWidget,
        );

        spyPlayer.emitState(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            currentIndex: 0,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('mini_player_active')),
          findsOneWidget,
        );
      },
    );
  });
}
