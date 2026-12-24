import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/home/home_screen.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/playlists/playlists_screen.dart';
import 'package:paws_music/screens/search/search_screen.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/widgets/animated_play_pause_button.dart';
import 'package:paws_music/widgets/artwork_image.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  Song createSampleSong(String id, {String? title, String? artist, String? album, String? filePath}) {
    return Song(
      id: id,
      title: title ?? 'Song $id',
      artist: artist ?? 'Artist $id',
      album: album ?? 'Album $id',
      albumArtist: artist ?? 'Artist $id',
      genre: 'Pop',
      year: 2024,
      trackNumber: 1,
      discNumber: 1,
      duration: 180000,
      filePath: filePath ?? '/music/song_$id.mp3',
      fileName: 'song_$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: null,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
      if (call.method == 'init') {
        return {'id': 'test_player'};
      }
      return {};
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (call) async {
      return null;
    });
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

  Widget createTestWidget(Widget child, {List<dynamic> extraOverrides = const []}) {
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
        home: Material(child: child),
      ),
    );
  }

  group('Widget Tests - Home Screen', () {
    testWidgets('Renders HomeScreen without crashing', (tester) async {
      await tester.pumpWidget(createTestWidget(const HomeScreen()));
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('Renders real-time YTM mood chips, quick picks, and strapline carousels cleanly', (tester) async {
      final sampleYtmSong = createSampleSong('ytm_sample_1', title: 'SUPERCAR')
          .copyWith(artist: 'Sơn Tùng M-TP', filePath: 'ytm://abc123def45');
      final feedState = YtmHomeFeedState(
        chips: const [
          YtmHomeChip(title: 'Nạp năng lượng', params: 'p1'),
          YtmHomeChip(title: 'Thư giãn', params: 'p2'),
        ],
        shelves: [
          YtmHomeShelf(
            id: 'quick_picks_0',
            title: 'Tuyển tập bài hát',
            layout: YtmHomeShelfLayout.quickPicksColumns,
            numItemsPerColumn: 4,
            items: [
              YtmHomeItem(
                id: sampleYtmSong.id,
                title: sampleYtmSong.title,
                subtitle: sampleYtmSong.artist,
                type: YtmHomeItemType.song,
                song: sampleYtmSong,
              ),
            ],
          ),
          const YtmHomeShelf(
            id: 'hits_1',
            title: "Today's Hits",
            strapline: 'TOP TUNES RIGHT NOW',
            layout: YtmHomeShelfLayout.cardCarousel,
            items: [
              YtmHomeItem(
                id: 'VLRDCLAK123',
                title: 'K-HITLIST',
                subtitle: 'IVE',
                browseId: 'VLRDCLAK123',
                type: YtmHomeItemType.playlist,
                playlist: YtmPlaylistInfo(
                  id: 'RDCLAK123',
                  browseId: 'VLRDCLAK123',
                  title: 'K-HITLIST',
                  subtitle: 'IVE',
                ),
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        createTestWidget(
          const HomeScreen(),
          extraOverrides: [
            ytmHomeFeedProvider.overrideWith(
              () => _FakeHomeFeedNotifier(feedState),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Nạp năng lượng'), findsOneWidget);
      expect(find.text('Thư giãn'), findsOneWidget);
      expect(find.text('Tuyển tập bài hát'), findsOneWidget);
      expect(find.text('SUPERCAR'), findsOneWidget);
      expect(find.text('TOP TUNES RIGHT NOW'), findsOneWidget);
      expect(find.text("Today's Hits"), findsOneWidget);
      expect(find.text('K-HITLIST'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Widget Tests - Library Screen', () {
    testWidgets('Renders LibraryScreen with filter chips and collection cards', (tester) async {
      await tester.pumpWidget(createTestWidget(const LibraryScreen()));
      await tester.pumpAndSettle();

      expect(find.text('LIBRARY'), findsOneWidget);
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Playlists'), findsOneWidget);
      expect(find.text('Artists'), findsOneWidget);
      expect(find.text('Albums'), findsOneWidget);
      expect(find.text('Songs'), findsOneWidget);
      expect(find.text('Local files'), findsOneWidget);
      expect(find.text('Downloaded songs'), findsOneWidget);

      // Tap Albums filter
      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
    });

    testWidgets('revoked media access labels cached rows and hides stale device list', (tester) async {
      final song = createSampleSong('cached_local_1', title: 'Cached Local Track');
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(createTestWidget(
        const LibraryScreen(),
        extraOverrides: [
          permissionsStatusProvider.overrideWith((ref) async => {
                'audio': false,
                'storage': false,
                'notification': true,
              }),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text('1 saved · access off'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Local files'));
      await tester.pumpAndSettle();

      expect(find.text('MediaStore access is off'), findsOneWidget);
      expect(find.textContaining('1 song saved.'), findsOneWidget);
      expect(find.text('Cached Local Track'), findsNothing);
      expect(await songRepo.getSongById(song.id), isNotNull);
    });

    testWidgets('granted media access shows the local device song list', (tester) async {
      final song = createSampleSong('granted_local_1', title: 'Accessible Local Track');
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(createTestWidget(
        const LibraryScreen(),
        extraOverrides: [
          permissionsStatusProvider.overrideWith((ref) async => {
                'audio': true,
                'storage': true,
                'notification': true,
              }),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text('1 song'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Local files'));
      await tester.pumpAndSettle();

      expect(find.text('Accessible Local Track'), findsOneWidget);
    });

    testWidgets('permission status is localized in Vietnamese', (tester) async {
      final song = createSampleSong('vi_cached_local_1', title: 'Bài đã lưu');
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(createTestWidget(
        const LibraryScreen(),
        extraOverrides: [
          appStringsProvider.overrideWithValue(AppStrings.of(AppLanguage.vi)),
          permissionsStatusProvider.overrideWith((ref) async => {
                'audio': false,
                'storage': false,
                'notification': true,
              }),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text('1 bài đã lưu · quyền truy cập đã tắt'), findsOneWidget);
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tệp trên máy'));
      await tester.pumpAndSettle();

      expect(find.text('Đã tắt quyền truy cập MediaStore'), findsOneWidget);
      expect(find.text('Cấp quyền và quét lại'), findsOneWidget);
      expect(find.text('Bài đã lưu'), findsNothing);
      expect(await songRepo.getSongById(song.id), isNotNull);
    });

    testWidgets('permission status refreshes when app resumes', (tester) async {
      await songRepo.upsertSongs([createSampleSong('resume_local_1')]);
      var permissionGranted = false;

      await tester.pumpWidget(createTestWidget(
        const LibraryScreen(),
        extraOverrides: [
          permissionsStatusProvider.overrideWith((ref) async => {
                'audio': permissionGranted,
                'storage': permissionGranted,
                'notification': true,
              }),
        ],
      ));
      await tester.pumpAndSettle();
      expect(find.text('1 saved · access off'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      permissionGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.text('1 song'), findsOneWidget);
    });

    testWidgets('downloaded tracks remain visible when media access is revoked', (tester) async {
      final song = createSampleSong(
        'downloaded_local_1',
        title: 'App Downloaded Track',
        filePath: '/data/user/0/com.example.paws_music/files/downloads/track.mp3',
      );
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(createTestWidget(
        const LibraryScreen(),
        extraOverrides: [
          permissionsStatusProvider.overrideWith((ref) async => {
                'audio': false,
                'storage': false,
                'notification': true,
              }),
        ],
      ));
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Downloaded songs'));
      await tester.pumpAndSettle();

      expect(find.text('App Downloaded Track'), findsOneWidget);
    });
  });

  group('Widget Tests - MiniPlayer', () {
    testWidgets('MiniPlayer displays song details when currentSong is present', (tester) async {
      final song = createSampleSong('mini_1', title: 'Mini Song', artist: 'Mini Artist');

      await tester.pumpWidget(
        createTestWidget(
          const MiniPlayer(),
          extraOverrides: [
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(true)),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Mini Song'), findsOneWidget);
      expect(find.text('Mini Artist'), findsOneWidget);
      expect(find.byType(AnimatedPlayPauseButton), findsOneWidget);
    });
  });

  group('Widget Tests - Full Player Screen', () {
    testWidgets('Renders PlayerScreen controls and progress bar', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final song = createSampleSong('full_1', title: 'Epic Song', artist: 'Rock Star');

      await tester.pumpWidget(
        createTestWidget(
          const PlayerScreen(),
          extraOverrides: [
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(false)),
            playbackProgressProvider.overrideWith((ref) => Stream.value((
              position: const Duration(seconds: 30),
              duration: const Duration(minutes: 3),
            ))),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Epic Song'), findsWidgets);
      expect(find.text('Rock Star'), findsWidgets);
      expect(find.byType(PlayerProgressBar), findsOneWidget);
      expect(find.byType(Slider), findsOneWidget);
    });
  });

  group('Widget Tests - Playlists Screen', () {
    testWidgets('Renders PlaylistsScreen with title and create action', (tester) async {
      await tester.pumpWidget(createTestWidget(const PlaylistsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Playlists'), findsWidgets);
      expect(find.byType(PlaylistsScreen), findsOneWidget);
    });
  });

  group('Widget Tests - Search Screen', () {
    testWidgets('Renders SearchScreen with TextField and hint', (tester) async {
      await tester.pumpWidget(createTestWidget(const SearchScreen()));
      await tester.pumpAndSettle();

      expect(find.byType(TextField), findsOneWidget);
    });
  });

  group('Widget Tests - Settings Screen', () {
    testWidgets('Renders SettingsScreen with Bento Grid configuration cards', (tester) async {
      await tester.pumpWidget(createTestWidget(const SettingsScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Playback'), findsOneWidget);
      expect(find.text('Equalizer'), findsOneWidget);
      expect(find.text('Glass'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('App Update'), 200);
      expect(find.text('App Update'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Playback'), -200);
      await tester.tap(find.text('Playback'));
      await tester.pumpAndSettle();
      expect(find.text('Resume Playback'), findsOneWidget);
    });
  });

  group('Widget Tests - ArtworkImage', () {
    testWidgets('Handles infinite width and height without crashing', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 180,
                height: 180,
                child: ArtworkImage(
                  artworkPath: 'https://example.com/cover.jpg',
                  width: double.infinity,
                  height: double.infinity,
                  borderRadius: BorderRadius.circular(24),
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });
}

class _FakeHomeFeedNotifier extends YtmHomeFeedNotifier {
  _FakeHomeFeedNotifier(this._fixedState);

  final YtmHomeFeedState _fixedState;

  @override
  Future<YtmHomeFeedState> build() async => _fixedState;

  @override
  Future<void> loadMore() async {}
}
