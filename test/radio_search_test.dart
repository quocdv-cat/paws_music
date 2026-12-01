import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/app.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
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
import 'package:paws_music/screens/explore/explore_screen.dart';
import 'package:paws_music/screens/home/home_screen.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/radio/radio_screen.dart';
import 'package:paws_music/screens/search/search_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  Song createSampleSong(
    String id, {
    required String title,
    required String artist,
    String album = 'Midnight Album',
    String genre = 'Synthwave',
  }) {
    return Song(
      id: id,
      title: title,
      artist: artist,
      album: album,
      albumArtist: artist,
      genre: genre,
      year: 2025,
      trackNumber: 1,
      discNumber: 1,
      duration: 210000,
      filePath: '/storage/music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4200000,
      artworkPath: null,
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
          return {'id': 'test_radio_search_player'};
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

  Widget wrapScreen(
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
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.oledDarkTheme,
        home: child,
      ),
    );
  }

  group('RadioScreen Widget Tests', () {
    testWidgets(
      'renders Radio header, YTM mixes, and Live Internet Radio stations on narrow 360dp OLED screen',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(wrapScreen(const RadioScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Radio'), findsOneWidget);
        expect(find.text('YouTube Music Mixes'), findsOneWidget);
        expect(find.text('Focus & Lo-Fi'), findsOneWidget);
        expect(find.text('V-Pop Essentials'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Live Internet Radio'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Live Internet Radio'), findsOneWidget);
        expect(find.text('SomaFM: Groove Salad'), findsOneWidget);
        expect(find.text('LIVE'), findsWidgets);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'selecting a YTM mix updates state without network calls and validates/adds custom stream URL',
      (tester) async {
        await tester.pumpWidget(wrapScreen(const RadioScreen()));
        await tester.pumpAndSettle();

        // Tap a mood radio mix card (guarded by FLUTTER_TEST so zero network calls)
        await tester.tap(find.text('Focus & Lo-Fi'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Open custom stream dialog from header + button
        await tester.tap(find.byKey(const Key('radio_add_stream_button')));
        await tester.pumpAndSettle();

        expect(find.text('Add Custom Radio Stream'), findsOneWidget);

        // Submit empty/invalid fields to check validation
        await tester.tap(find.text('Add Station'));
        await tester.pumpAndSettle();
        expect(find.text('Please enter a station name'), findsOneWidget);
        expect(
          find.text('Enter a valid http:// or https:// stream URL'),
          findsOneWidget,
        );

        // Fill valid station details
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Station Name'),
          'Chillhop Radio',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Genre / Tag'),
          'Lo-Fi Beats',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Stream URL (http/https)'),
          'https://streams.fluxfm.de/Chillhop/mp3-320',
        );

        await tester.tap(find.text('Add Station'));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Chillhop Radio'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Chillhop Radio'), findsOneWidget);
        expect(find.text('CUSTOM'), findsOneWidget);

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getString(RadioScreen.customStationsPrefsKey),
          contains('Chillhop Radio'),
        );
      },
    );

    testWidgets(
      'highlights active streaming radio station from currentSongProvider',
      (tester) async {
        final activeStationSong = RadioScreen.builtInStations.first.toSong();

        await tester.pumpWidget(
          wrapScreen(
            const RadioScreen(),
            extraOverrides: [
              currentSongProvider
                  .overrideWith((ref) => Stream.value(activeStationSong)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
            ],
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        await tester.drag(
          find.byType(CustomScrollView),
          const Offset(0, -250),
        );
        await tester.pump();
        expect(
          find.text('Streaming • Ambient / Chillout'),
          findsOneWidget,
        );
      },
    );
  });

  group('SearchScreen Widget Tests', () {
    testWidgets(
      'renders Square header, pill search bar, 5 horizontal filter pills, and genres',
      (tester) async {
        await songRepo.upsertSongs([
          createSampleSong(
            's1',
            title: 'Neon Highway',
            artist: 'Kavinsky',
            album: 'OutRun',
            genre: 'Synthwave',
          ),
          createSampleSong(
            's2',
            title: 'Coffee Rain',
            artist: 'Lofi Girl',
            album: 'Study Tape',
            genre: 'Lo-Fi',
          ),
        ]);

        await tester.pumpWidget(wrapScreen(const SearchScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Search'), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);
        expect(find.text('All'), findsOneWidget);
        expect(find.text('Songs'), findsOneWidget);
        expect(find.text('YouTube Music'), findsOneWidget);
        expect(find.text('Artists'), findsOneWidget);
        expect(find.text('Albums'), findsOneWidget);
        expect(find.text('Browse Genres'), findsOneWidget);
        expect(find.text('Synthwave'), findsOneWidget);
        expect(find.text('Lo-Fi'), findsOneWidget);
      },
    );

    testWidgets(
      'filters local songs, artists, albums and supports recent search chips & YTM guard',
      (tester) async {
        await songRepo.upsertSongs([
          createSampleSong(
            's1',
            title: 'Neon Highway',
            artist: 'Kavinsky',
            album: 'OutRun',
            genre: 'Synthwave',
          ),
          createSampleSong(
            's2',
            title: 'Nightcall',
            artist: 'Kavinsky',
            album: 'OutRun',
            genre: 'Synthwave',
          ),
        ]);

        await tester.pumpWidget(wrapScreen(const SearchScreen()));
        await tester.pumpAndSettle();

        // Enter search query and wait past debounce (300ms)
        await tester.enterText(find.byType(TextField), 'Kavinsky');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(find.text('Neon Highway'), findsOneWidget);
        expect(find.text('Nightcall'), findsOneWidget);
        expect(find.text('OutRun'), findsOneWidget);

        // Filter to Artists only
        await tester.tap(find.text('Artists'));
        await tester.pumpAndSettle();
        expect(find.text('Kavinsky'), findsWidgets);
        expect(find.text('Neon Highway'), findsNothing);

        // Filter to Albums only
        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();
        expect(find.text('OutRun'), findsOneWidget);

        // Filter to YouTube Music (guarded so no network call in FLUTTER_TEST)
        await tester.tap(find.text('YouTube Music'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Clear search -> Recent Searches chip appears
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Recent Searches'), findsOneWidget);
        expect(find.text('Kavinsky'), findsOneWidget);
      },
    );

    testWidgets(
      'renders Vietnamese localization cleanly on 360dp narrow viewport',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await settingsRepo.setLanguage(AppLanguage.vi);

        await tester.pumpWidget(wrapScreen(const SearchScreen()));
        await tester.pumpAndSettle();

        expect(find.text('Tìm kiếm'), findsOneWidget);
        expect(find.text('Tất cả'), findsOneWidget);
        expect(find.text('Bài hát'), findsOneWidget);
        expect(find.text('Khám phá thể loại'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('5-Tab Floating Pill Navigation Tests', () {
    testWidgets(
      '5-tab Square nav bar renders with zero overflow on 360dp narrow viewport and switches tabs',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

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

        expect(find.byKey(const Key('floating_pill_nav_bar')), findsOneWidget);
        expect(find.text('Home'), findsOneWidget);
        expect(find.text('New'), findsOneWidget);
        expect(find.text('Radio'), findsOneWidget);
        expect(find.text('Library'), findsOneWidget);
        expect(find.text('Search'), findsOneWidget);
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Navigate to Radio tab
        await tester.tap(
          find.byKey(const ValueKey('nav_tab_${AppRoutes.radio}')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(RadioScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Navigate to Search tab
        await tester.tap(
          find.byKey(const ValueKey('nav_tab_${AppRoutes.search}')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SearchScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Navigate to Library tab
        await tester.tap(
          find.byKey(const ValueKey('nav_tab_${AppRoutes.library}')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(LibraryScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Navigate to New (Explore) tab
        await tester.tap(
          find.byKey(const ValueKey('nav_tab_${AppRoutes.explore}')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ExploreScreen), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Navigate back to Home tab
        await tester.tap(
          find.byKey(const ValueKey('nav_tab_${AppRoutes.home}')),
        );
        await tester.pumpAndSettle();
        expect(find.byType(HomeScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '5-tab Square nav bar fits Vietnamese labels on 360dp narrow viewport without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await settingsRepo.setLanguage(AppLanguage.vi);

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

        expect(find.text('Trang chủ'), findsOneWidget);
        expect(find.text('Mới'), findsOneWidget);
        expect(find.text('Radio'), findsOneWidget);
        expect(find.text('Thư viện'), findsOneWidget);
        expect(find.text('Tìm kiếm'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
