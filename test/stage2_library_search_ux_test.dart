import 'dart:async';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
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
import 'package:paws_music/repositories/search_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:paws_music/screens/search/search_screen.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyAudioPlayerService implements AudioPlayerService {
  final StreamController<PlayerStateModel> _controller =
      StreamController<PlayerStateModel>.broadcast();

  final PlayerStateModel _state = const PlayerStateModel();
  final List<Song> addedNext = [];
  final List<Song> addedToQueue = [];
  List<Song>? lastPlayedQueue;

  @override
  Stream<PlayerStateModel> get stateStream => _controller.stream;

  @override
  PlayerStateModel get currentState => _state;

  @override
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    lastPlayedQueue = List<Song>.from(songs);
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
  String album = 'Test Album',
  String genre = 'Pop',
  int durationMs = 200000,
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
    duration: durationMs,
    filePath: '/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 3200000,
    artworkPath: null,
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
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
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
    TextScaler textScaler = TextScaler.noScaling,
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
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    );
  }

  group('Pinned playlists persistence & ordering', () {
    test('togglePin, reorder, and persistence in SharedPreferences', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(await container.read(pinnedPlaylistIdsProvider.future), isEmpty);

      final k1 = PinnedPlaylistIdsNotifier.localKey('p1');
      final k2 = PinnedPlaylistIdsNotifier.ytmKey('y1');
      final k3 = PinnedPlaylistIdsNotifier.localKey('p2');

      await container.read(pinnedPlaylistIdsProvider.notifier).togglePin(k1);
      await container.read(pinnedPlaylistIdsProvider.notifier).togglePin(k2);
      await container.read(pinnedPlaylistIdsProvider.notifier).togglePin(k3);
      expect(
        container.read(pinnedPlaylistIdsProvider).value,
        [k1, k2, k3],
      );

      // Move index 2 -> 0 (p2 moves to front)
      await container.read(pinnedPlaylistIdsProvider.notifier).reorder(2, 0);
      expect(
        container.read(pinnedPlaylistIdsProvider).value,
        [k3, k1, k2],
      );

      // Move index 0 -> 2 (final index, as supplied by ReorderableListView.onReorderItem)
      await container.read(pinnedPlaylistIdsProvider.notifier).reorder(0, 2);
      expect(
        container.read(pinnedPlaylistIdsProvider).value,
        [k1, k2, k3],
      );

      // Move index 2 -> 0 again to verify persisted order
      await container.read(pinnedPlaylistIdsProvider.notifier).reorder(2, 0);
      expect(
        container.read(pinnedPlaylistIdsProvider).value,
        [k3, k1, k2],
      );

      // Verify persisted order matches
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(PinnedPlaylistIdsNotifier.storageKey),
        [k3, k1, k2],
      );

      // Unpin middle item
      await container.read(pinnedPlaylistIdsProvider.notifier).togglePin(k1);
      expect(
        prefs.getStringList(PinnedPlaylistIdsNotifier.storageKey),
        [k3, k2],
      );
    });

    testWidgets(
      'LibraryScreen shows pinned playlists first with pin icon and long-press pin sheet',
      (tester) async {
        final p1 = await playlistRepo.createPlaylist(name: 'Alpha Mix');
        final p2 = await playlistRepo.createPlaylist(name: 'Zeta Focus');

        SharedPreferences.setMockInitialValues({
          PinnedPlaylistIdsNotifier.storageKey: [
            PinnedPlaylistIdsNotifier.localKey(p2),
          ],
        });

        await tester.pumpWidget(
          wrapWithScope(
            const LibraryScreen(),
            extraOverrides: [
              permissionsStatusProvider.overrideWith(
                (ref) async => {'audio': true, 'notification': true},
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Pinned playlist appears before Local files & unpinned playlist
        expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
        final zetaPos = tester.getTopLeft(find.text('Zeta Focus'));
        final localFilesPos = tester.getTopLeft(find.text('Local files'));
        expect(zetaPos.dy, lessThanOrEqualTo(localFilesPos.dy));
        expect(zetaPos.dx, lessThan(localFilesPos.dx));

        // Long-press opens quick actions sheet with Unpin & Reorder pinned
        await tester.scrollUntilVisible(
          find.text('Zeta Focus'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.text('Zeta Focus'));
        await tester.pumpAndSettle();
        expect(find.text('Unpin'), findsOneWidget);
        expect(find.text('Reorder pinned'), findsOneWidget);

        // Unpin removes pin icon
        await tester.tap(find.byKey(const ValueKey('library_playlist_pin_action')));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.push_pin_rounded), findsNothing);

        // Re-pin Alpha Mix via long-press
        await tester.scrollUntilVisible(
          find.text('Alpha Mix'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.text('Alpha Mix'));
        await tester.pumpAndSettle();
        expect(find.text('Pin'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('library_playlist_pin_action')));
        await tester.pumpAndSettle();
        expect(
          containerPinnedIds(tester, p1),
          isTrue,
        );
      },
    );
  });

  group('Library Songs multi-select', () {
    testWidgets(
      'long-press enters multi-select mode with >=48dp action bar buttons',
      (tester) async {
        final s1 = _makeSong(id: 'ms1', title: 'First Track', artist: 'Art A');
        final s2 = _makeSong(id: 'ms2', title: 'Second Track', artist: 'Art B');
        await songRepo.upsertSongs([s1, s2]);

        await tester.pumpWidget(
          wrapWithScope(
            const LibraryScreen(),
            extraOverrides: [
              permissionsStatusProvider.overrideWith(
                (ref) async => {'audio': true, 'notification': true},
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Songs filter
        await tester.tap(find.text('Songs'));
        await tester.pumpAndSettle();

        expect(find.text('First Track'), findsOneWidget);
        expect(find.text('Second Track'), findsOneWidget);

        // Long-press First Track to enter multi-select
        await tester.longPress(find.text('First Track'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('library_multiselect_bar')), findsOneWidget);
        expect(find.text('1 selected'), findsOneWidget);

        // Tap Second Track to toggle selection
        await tester.tap(find.text('Second Track'));
        await tester.pumpAndSettle();
        expect(find.text('2 selected'), findsOneWidget);

        // Verify >=48dp touch targets on action buttons
        for (final key in const [
          ValueKey('library_multiselect_clear_btn'),
          ValueKey('library_multiselect_play_next_btn'),
          ValueKey('library_multiselect_queue_btn'),
          ValueKey('library_multiselect_playlist_btn'),
        ]) {
          final size = tester.getSize(find.byKey(key));
          expect(size.height, greaterThanOrEqualTo(48.0));
        }

        // Tap Add to Queue -> calls spyPlayer and exits selection mode
        await tester.tap(find.byKey(const ValueKey('library_multiselect_queue_btn')));
        await tester.pumpAndSettle();

        expect(spyPlayer.addedToQueue.map((s) => s.id).toSet(), {'ms1', 'ms2'});
        expect(find.byKey(const ValueKey('library_multiselect_bar')), findsNothing);
      },
    );
  });

  group('PlaylistDetail Undo SnackBar', () {
    testWidgets(
      'removing a song shows floating Undo SnackBar that restores the song',
      (tester) async {
        final s1 = _makeSong(id: 'u1', title: 'Track One', artist: 'A1');
        final s2 = _makeSong(id: 'u2', title: 'Track Two', artist: 'A2');
        await songRepo.upsertSongs([s1, s2]);
        final plId = await playlistRepo.createPlaylist(name: 'Undo Mix');
        await playlistRepo.addSongToPlaylist(plId, 'u1');
        await playlistRepo.addSongToPlaylist(plId, 'u2');

        await tester.pumpWidget(
          wrapWithScope(PlaylistDetailScreen(playlistId: plId)),
        );
        await tester.pumpAndSettle();

        expect(find.text('Track One'), findsOneWidget);
        expect(find.text('Track Two'), findsOneWidget);

        // Open Track One menu -> Remove from playlist
        final moreButtons = find.byIcon(Icons.more_horiz_rounded);
        await tester.tap(moreButtons.first);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Remove from playlist'));
        await tester.pumpAndSettle();

        // Song removed, floating Undo SnackBar visible
        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.behavior, SnackBarBehavior.floating);
        expect(find.text('Undo'), findsOneWidget);

        final afterRemove = await playlistRepo.getPlaylistWithSongs(plId);
        expect(afterRemove!.songs.map((s) => s.id).toList(), ['u2']);

        // Tap Undo -> restores Track One at original index 0
        await tester.tap(find.text('Undo'));
        await tester.pumpAndSettle();

        final afterUndo = await playlistRepo.getPlaylistWithSongs(plId);
        expect(afterUndo!.songs.map((s) => s.id).toList(), ['u1', 'u2']);
        expect(find.text('Track One'), findsOneWidget);
      },
    );
  });

  group('SearchScreen UX upgrades', () {
    testWidgets(
      'shows Top Result card prioritizing Artist, retains results during reload, and switches to YTM on empty',
      (tester) async {
        final s1 = _makeSong(
          id: 'sr1',
          title: 'Kavinsky Theme',
          artist: 'Kavinsky',
          album: 'OutRun',
          genre: 'Synthwave',
        );
        await songRepo.upsertSongs([s1]);

        final completer = Completer<SearchResult>();
        var callCount = 0;

        await tester.pumpWidget(
          wrapWithScope(
            const SearchScreen(),
            extraOverrides: [
              searchResultsProvider.overrideWith((ref) async {
                final q = ref.watch(searchQueryProvider);
                if (q.trim().isEmpty) return const SearchResult();
                callCount++;
                if (q == 'zzz_none') {
                  return const SearchResult();
                }
                if (callCount == 2) {
                  return completer.future;
                }
                return ref.read(searchRepositoryProvider).searchAll(q);
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Query Kavinsky -> Top Result card is Artist 'Kavinsky'
        await tester.enterText(find.byType(TextField), 'Kavinsky');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('search_top_result_card')),
          findsOneWidget,
        );
        expect(find.text('Top Result'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('search_top_result_card')),
            matching: find.text('Kavinsky'),
          ),
          findsOneWidget,
        );
        expect(find.text('Kavinsky Theme'), findsOneWidget);

        // Trigger second query that stays loading -> previous results retained + progress bar shown
        await tester.enterText(find.byType(TextField), 'OutRun');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('search_loading_indicator')),
          findsOneWidget,
        );
        expect(find.text('Kavinsky Theme'), findsOneWidget);

        completer.complete(
          await songRepo.searchSongs('OutRun').then(
                (songs) => SearchResult(songs: songs),
              ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('search_loading_indicator')),
          findsNothing,
        );

        // Empty local results -> one-tap Search on YouTube Music button
        await tester.enterText(find.byType(TextField), 'zzz_none');
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        final cta = find.byKey(const ValueKey('search_ytm_cta_button'));
        expect(cta, findsOneWidget);
        expect(find.text('Search on YouTube Music'), findsOneWidget);
        expect(tester.getSize(cta).height, greaterThanOrEqualTo(48.0));

        await tester.tap(cta);
        await tester.pumpAndSettle();
        final container = ProviderScope.containerOf(
          tester.element(find.byType(SearchScreen)),
        );
        expect(container.read(ytmSearchQueryProvider), 'zzz_none');
      },
    );
  });

  group('SettingsScreen balanced Bento & Stage 2 toggles', () {
    testWidgets(
      'renders 4 even 2-column Bento rows, full-width App Update banner, and zero overflow at 1.5x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          wrapWithScope(
            const SettingsScreen(),
            textScaler: const TextScaler.linear(1.5),
          ),
        );
        await tester.pumpAndSettle();

        // Verify all 8 Bento tiles appear in 4 even 2-column rows (no orphan SizedBox.shrink)
        final observedPairLabels = <String>{};
        void recordVisibleRows() {
          final rows = tester.widgetList<Row>(
            find.descendant(
              of: find.byType(IntrinsicHeight),
              matching: find.byType(Row),
            ),
          );
          for (final row in rows) {
            final expandedChildren =
                row.children.whereType<Expanded>().toList();
            if (expandedChildren.length == 2) {
              expect(expandedChildren[0].child, isNot(isA<SizedBox>()));
              expect(expandedChildren[1].child, isNot(isA<SizedBox>()));
            }
          }
          for (final label in const [
            'Playback',
            'Equalizer',
            'Glass',
            'Downloads, storage',
            'App',
            'Scrobbling',
            'Listen Together',
            'About',
          ]) {
            if (find.text(label).evaluate().isNotEmpty) {
              observedPairLabels.add(label);
            }
          }
        }

        recordVisibleRows();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_update_banner')),
          200,
        );
        await tester.pumpAndSettle();
        recordVisibleRows();
        expect(find.text('App Update'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Scroll back up to capture middle rows if viewport is short
        await tester.scrollUntilVisible(find.text('Glass'), -200);
        await tester.pumpAndSettle();
        recordVisibleRows();
        expect(observedPairLabels, hasLength(8));

        // Verify banner spans nearly the full viewport width (360 - 32 padding = 328)
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('settings_update_banner')),
          200,
        );
        await tester.pumpAndSettle();
        final bannerSize = tester.getSize(
          find.byKey(const ValueKey('settings_update_banner')),
        );
        expect(bannerSize.width, greaterThanOrEqualTo(320));
      },
    );

    testWidgets(
      'Faster Glass and Live Lyrics in Notification toggles persist to SharedPreferences',
      (tester) async {
        await tester.pumpWidget(wrapWithScope(const SettingsScreen()));
        await tester.pumpAndSettle();

        // Glass -> Faster Glass (defaults to auto=true on midRange test tier)
        await tester.tap(find.text('Glass'));
        await tester.pumpAndSettle();
        final glassSwitch = find.byKey(const ValueKey('settings_faster_glass_switch'));
        await tester.scrollUntilVisible(glassSwitch, 200);
        await tester.tap(glassSwitch);
        await tester.pumpAndSettle();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('faster_glass_mode'), isFalse);
        await tester.tap(glassSwitch);
        await tester.pumpAndSettle();
        expect(prefs.getBool('faster_glass_mode'), isTrue);

        // Back -> Playback -> Live Lyrics in Notification
        await tester.tap(find.byIcon(Icons.arrow_back_rounded));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Playback'));
        await tester.pumpAndSettle();
        final liveLyricsSwitch = find.byKey(
          const ValueKey('settings_live_lyrics_notification_switch'),
        );
        await tester.scrollUntilVisible(liveLyricsSwitch, 200);
        await tester.tap(liveLyricsSwitch);
        await tester.pumpAndSettle();
        expect(prefs.getBool('live_lyrics_in_notification'), isTrue);
      },
    );
  });
}

bool containerPinnedIds(WidgetTester tester, String localPlaylistId) {
  final container = ProviderScope.containerOf(
    tester.element(find.byType(LibraryScreen)),
  );
  final ids = container.read(pinnedPlaylistIdsProvider).asData?.value ?? [];
  return ids.contains(PinnedPlaylistIdsNotifier.localKey(localPlaylistId));
}
