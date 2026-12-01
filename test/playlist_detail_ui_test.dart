import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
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
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyAudioPlayerService implements AudioPlayerService {
  final StreamController<PlayerStateModel> _controller =
      StreamController<PlayerStateModel>.broadcast();

  PlayerStateModel _state = const PlayerStateModel();
  List<Song>? lastPlayedQueue;
  int? lastStartIndex;
  final List<Song> addedNext = [];
  final List<Song> addedToQueue = [];

  @override
  Stream<PlayerStateModel> get stateStream => _controller.stream;

  @override
  PlayerStateModel get currentState => _state;

  void emitCurrentSong(Song? song, {bool isPlaying = true}) {
    _state = _state.copyWith(
      currentSong: song,
      clearCurrentSong: song == null,
      isPlaying: isPlaying,
    );
    _controller.add(_state);
  }

  @override
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    lastPlayedQueue = List<Song>.from(songs);
    lastStartIndex = startIndex;
  }

  @override
  Future<void> addNext(Song song) async {
    addedNext.add(song);
  }

  @override
  Future<void> addToQueue(Song song) async {
    addedToQueue.add(song);
  }

  @override
  void dispose() {
    _controller.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Song _makeSong({
  required String id,
  required String title,
  required String artist,
  required int durationMs,
  String? artworkPath,
  String? filePath,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: 'Test Album',
    albumArtist: artist,
    genre: 'Pop',
    year: 2024,
    trackNumber: 1,
    discNumber: 1,
    duration: durationMs,
    filePath: filePath ?? '/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 3200000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2025, 1, 1),
    lastPlayed: null,
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;
  late _SpyAudioPlayerService spyPlayer;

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
    spyPlayer = _SpyAudioPlayerService();
  });

  tearDown(() async {
    spyPlayer.dispose();
    await db.close();
  });

  Widget wrapWithScope(
    Widget child, {
    List<dynamic> extraOverrides = const [],
    ThemeData? theme,
  }) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        audioPlayerServiceProvider.overrideWithValue(spyPlayer),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.darkTheme,
        home: child,
      ),
    );
  }

  final sampleLocalSongs = [
    _makeSong(
      id: 's1',
      title: 'Zebra Sky',
      artist: 'Charlie',
      durationMs: 245000,
      artworkPath: '/tmp/nonexistent_art_1.jpg',
    ),
    _makeSong(
      id: 's2',
      title: 'Alpha Wave',
      artist: 'Binh',
      durationMs: 185000,
      artworkPath: '/tmp/nonexistent_art_2.jpg',
    ),
    _makeSong(
      id: 's3',
      title: 'Midnight Echo',
      artist: 'An',
      durationMs: 311000,
      artworkPath: '/tmp/nonexistent_art_3.jpg',
    ),
    _makeSong(
      id: 's4',
      title: 'Golden Hour',
      artist: 'Dung',
      durationMs: 150000,
      artworkPath: '/tmp/nonexistent_art_4.jpg',
    ),
  ];

  final sampleYtmSongs = [
    _makeSong(
      id: 'ytm_1',
      title: 'Ẩn Ý',
      artist: '1nG',
      durationMs: 311000,
      filePath: 'ytm://vid1',
    ),
    _makeSong(
      id: 'ytm_2',
      title: 'Ấn Nút Nhớ',
      artist: 'Sơn Tùng M-TP',
      durationMs: 245000,
      filePath: 'ytm://vid2',
    ),
    _makeSong(
      id: 'ytm_3',
      title: 'Hoa Vô Sắc',
      artist: 'ICM, Jack',
      durationMs: 210000,
      filePath: 'ytm://vid3',
    ),
  ];

  group('PlaylistDetailScreen (Local Playlist Hero UI)', () {
    testWidgets(
      'renders hero layout, plays/shuffles, filters via inline search, and cycles sort',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final playlistData = PlaylistWithSongs(
          id: 'pl_local_1',
          name: 'Night Drive',
          description: '',
          songs: sampleLocalSongs,
        );

        await tester.pumpWidget(
          wrapWithScope(
            const PlaylistDetailScreen(playlistId: 'pl_local_1'),
            extraOverrides: [
              playlistWithSongsProvider('pl_local_1')
                  .overrideWith((ref) async => playlistData),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Hero title, subtitle, action buttons, section header & tracks
        expect(find.text('Night Drive'), findsOneWidget);
        expect(find.text('Playlist'), findsOneWidget);
        expect(find.text('Play'), findsOneWidget);
        expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
        expect(find.byIcon(Icons.arrow_circle_down_outlined), findsOneWidget);
        expect(find.text('Songs'), findsOneWidget);
        expect(find.byIcon(Icons.swap_vert_rounded), findsOneWidget);
        expect(find.text('Zebra Sky'), findsOneWidget);
        expect(find.text('Charlie · 4:05'), findsOneWidget);
        expect(find.byIcon(Icons.arrow_downward_rounded), findsNWidgets(4));

        // Play all button
        await tester.tap(find.text('Play'));
        await tester.pump();
        expect(spyPlayer.lastPlayedQueue?.length, 4);
        expect(spyPlayer.lastStartIndex, 0);
        expect(spyPlayer.lastPlayedQueue?.first.id, 's1');

        // Shuffle button
        await tester.tap(find.byIcon(Icons.shuffle_rounded));
        await tester.pump();
        expect(spyPlayer.lastPlayedQueue?.length, 4);
        expect(
          spyPlayer.lastPlayedQueue?.map((s) => s.id).toSet(),
          {'s1', 's2', 's3', 's4'},
        );

        // Sort cycle: Default -> Title A–Z -> Artist A–Z -> Duration -> Default
        final sortBtn = find.byIcon(Icons.swap_vert_rounded);
        await tester.tap(sortBtn);
        await tester.pumpAndSettle();
        expect(find.text('Title A–Z'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Alpha Wave')).dy,
          lessThan(tester.getTopLeft(find.text('Zebra Sky')).dy),
        );

        await tester.tap(sortBtn);
        await tester.pumpAndSettle();
        expect(find.text('Artist A–Z'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Midnight Echo')).dy,
          lessThan(tester.getTopLeft(find.text('Zebra Sky')).dy),
        );

        await tester.tap(sortBtn);
        await tester.pumpAndSettle();
        expect(find.text('Duration'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Golden Hour')).dy,
          lessThan(tester.getTopLeft(find.text('Midnight Echo')).dy),
        );

        await tester.tap(sortBtn);
        await tester.pumpAndSettle();
        expect(find.text('Duration'), findsNothing);

        // Inline search filter
        await tester.tap(find.byIcon(Icons.search_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsOneWidget);

        await tester.enterText(find.byType(TextField), 'Midnight');
        await tester.pumpAndSettle();
        expect(find.text('Midnight Echo'), findsOneWidget);
        expect(find.text('Zebra Sky'), findsNothing);

        // Close inline search restores list
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Zebra Sky'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'renders optional MiniPlayer when track is playing and has zero overflow on 800x600 & light mode',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final playlistData = PlaylistWithSongs(
          id: 'pl_local_2',
          name: 'Compact Light Mix',
          description: 'Roadtrip',
          songs: sampleLocalSongs,
        );

        await tester.pumpWidget(
          wrapWithScope(
            const PlaylistDetailScreen(playlistId: 'pl_local_2'),
            theme: AppTheme.lightTheme,
            extraOverrides: [
              playlistWithSongsProvider('pl_local_2')
                  .overrideWith((ref) async => playlistData),
              currentSongProvider
                  .overrideWith((ref) => Stream.value(sampleLocalSongs.first)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Compact Light Mix'), findsOneWidget);
        expect(find.text('Roadtrip'), findsOneWidget);
        expect(find.byType(MiniPlayer), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('YtmPlaylistDetailScreen (YouTube Music Hero UI)', () {
    const ytmPlaylist = YtmPlaylistInfo(
      id: 'VL_kekekeke',
      browseId: 'VL_kekekeke',
      title: 'Kekekeke',
      subtitle: '',
      thumbnailUrl: null,
    );

    testWidgets(
      'renders YTM hero layout, inline search, sort cycle, More menu & zero overflow on narrow 360x780',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          wrapWithScope(
            const YtmPlaylistDetailScreen(playlist: ytmPlaylist),
            extraOverrides: [
              ytmPlaylistTracksProvider('VL_kekekeke')
                  .overrideWith((ref) async => sampleYtmSongs),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Kekekeke'), findsOneWidget);
        expect(find.text('Playlist'), findsOneWidget);
        expect(find.text('Play'), findsOneWidget);
        expect(find.text('Ẩn Ý'), findsOneWidget);
        expect(find.text('1nG · 5:11'), findsOneWidget);
        expect(find.text('Sơn Tùng M-TP · 4:05'), findsOneWidget);

        // Tap Play
        await tester.tap(find.text('Play'));
        await tester.pump();
        expect(spyPlayer.lastPlayedQueue?.length, 3);
        expect(spyPlayer.lastPlayedQueue?.first.title, 'Ẩn Ý');

        // Tap Search and filter
        await tester.tap(find.byIcon(Icons.search_rounded));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Jack');
        await tester.pumpAndSettle();
        expect(find.text('Hoa Vô Sắc'), findsOneWidget);
        expect(find.text('Ẩn Ý'), findsNothing);

        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        // Tap Sort button
        await tester.tap(find.byIcon(Icons.swap_vert_rounded));
        await tester.pumpAndSettle();
        expect(find.text('Title A–Z'), findsOneWidget);

        // Open More menu in top-right frosted pill
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(find.text('Play next'), findsOneWidget);
        expect(find.text('Add all to queue'), findsOneWidget);
        expect(find.text('Refresh'), findsOneWidget);

        await tester.tap(find.text('Add all to queue'));
        await tester.pumpAndSettle();
        expect(spyPlayer.addedToQueue.length, 3);

        // Open track actions sheet from track row trailing dots
        await tester.tap(find.byTooltip('Track options').first);
        await tester.pumpAndSettle();
        expect(find.text('Play Now'), findsOneWidget);
        expect(find.text('Play Next'), findsOneWidget);
        expect(find.text('Add to Queue'), findsOneWidget);
        expect(find.text('Download to Library'), findsOneWidget);
        await tester.tap(find.text('Play Next'));
        await tester.pumpAndSettle();
        expect(spyPlayer.addedNext.length, 1);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'navigates to full-screen YtmPlaylistDetailScreen and pops cleanly via frosted back button',
      (tester) async {
        tester.view.physicalSize = const Size(800, 600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          wrapWithScope(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const YtmPlaylistDetailScreen(
                            playlist: ytmPlaylist,
                          ),
                        ),
                      );
                    },
                    child: const Text('Open Kekekeke'),
                  ),
                ),
              ),
            ),
            extraOverrides: [
              ytmPlaylistTracksProvider('VL_kekekeke')
                  .overrideWith((ref) async => sampleYtmSongs),
            ],
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open Kekekeke'));
        await tester.pumpAndSettle();
        expect(find.byType(YtmPlaylistDetailScreen), findsOneWidget);
        expect(find.text('Kekekeke'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.chevron_left_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(YtmPlaylistDetailScreen), findsNothing);
        expect(find.text('Open Kekekeke'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
