import 'dart:async';
import 'dart:ui';

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/services/spotify/spotify_sync_store.dart';
import 'package:paws_music/core/services/spotify/spotify_transfer_models.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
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
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLanguageNotifier extends AppLanguageNotifier {
  _FixedLanguageNotifier(this._lang);
  final AppLanguage _lang;

  @override
  Future<AppLanguage> build() async => _lang;
}

class _FixedAppearanceNotifier extends AppearanceSettingsNotifier {
  _FixedAppearanceNotifier(this._value);
  final AppearanceSettings _value;

  @override
  Future<AppearanceSettings> build() async => _value;
}

class _FixedFasterGlassNotifier extends FasterGlassNotifier {
  _FixedFasterGlassNotifier(this._value);
  final bool _value;

  @override
  Future<bool?> build() async => _value;
}

class _FixedYtmAccountNotifier extends YtmAccountNotifier {
  _FixedYtmAccountNotifier(this._session);
  final YouTubeAccountSession? _session;

  @override
  Future<YouTubeAccountSession?> build() async => _session;
}

class _SpyAudioPlayerService implements AudioPlayerService {
  final StreamController<PlayerStateModel> _controller =
      StreamController<PlayerStateModel>.broadcast();

  final PlayerStateModel _state = const PlayerStateModel();
  List<Song>? lastPlayedQueue;
  final List<Song> addedNext = <Song>[];
  final List<Song> addedToQueue = <Song>[];

  @override
  Stream<PlayerStateModel> get stateStream => _controller.stream;

  @override
  PlayerStateModel get currentState => _state;

  @override
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    lastPlayedQueue = List<Song>.from(songs);
  }

  @override
  Future<void> addNext(Song song) async => addedNext.add(song);

  @override
  Future<void> addToQueue(Song song) async => addedToQueue.add(song);

  @override
  void dispose() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _SpyYtmLibraryActions implements YtmLibraryActions {
  _SpyYtmLibraryActions({this.onDelete});

  final Future<void> Function(String playlistId)? onDelete;
  final List<String> deletedIds = <String>[];

  @override
  Future<void> deleteYtmPlaylist(String playlistId) async {
    deletedIds.add(playlistId);
    if (onDelete != null) {
      await onDelete!(playlistId);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Song _makeSong({
  required String id,
  required String title,
  required String artist,
  int durationMs = 210000,
  String? filePath,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: 'Test Album',
    albumArtist: artist,
    genre: 'Pop',
    year: 2025,
    trackNumber: 1,
    discNumber: 1,
    duration: durationMs,
    filePath: filePath ?? '/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 3200000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: null,
    playCount: 0,
    isFavorite: false,
  );
}

const YouTubeAccountSession _validSession = YouTubeAccountSession(
  cookie: 'SAPISID=test_sapisid_123456; __Secure-3PAPISID=test_3p_123456',
  accountName: 'PawsLab',
);

const YtmPlaylistInfo _ownedYtmPlaylist = YtmPlaylistInfo(
  id: 'PL_KEKEKEKE_423',
  browseId: 'VLPL_KEKEKEKE_423',
  title: 'Kekekeke',
  subtitle: 'PawsLab • 423 tracks',
  isEditable: true,
);

const YtmPlaylistInfo _likedMusicPlaylist = YtmPlaylistInfo(
  id: 'LM',
  browseId: 'VLLM',
  title: 'Liked Music',
  subtitle: 'Auto playlist',
  isEditable: true,
);

const YtmPlaylistInfo _lowGMixPlaylist = YtmPlaylistInfo(
  id: 'RDAMPL_LOW_G_MIX',
  browseId: 'VLRDAMPL_LOW_G_MIX',
  title: 'Low G',
  subtitle: 'Wxrdie, Low G, TeuYungBoy, and more',
  isEditable: true,
);

const YtmPlaylistInfo _readOnlyYtmPlaylist = YtmPlaylistInfo(
  id: 'PL_PUBLIC_READONLY',
  browseId: 'VLPL_PUBLIC_READONLY',
  title: 'Public Chill Mix',
  subtitle: 'Curated by Community',
  isEditable: false,
);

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

  final sampleLocalSongs = [
    _makeSong(id: 'loc_1', title: 'Midnight Drive', artist: 'Luna', durationMs: 240000),
    _makeSong(id: 'loc_2', title: 'Neon Rain', artist: 'Kairo', durationMs: 185000),
    _makeSong(id: 'loc_3', title: 'Glass Harbor', artist: 'Sora', durationMs: 200000),
  ];

  final sampleYtmSongs = [
    _makeSong(
      id: 'ytm_v1',
      title: 'An Y',
      artist: '1nG',
      durationMs: 311000,
      filePath: 'ytm://v1',
    ),
    _makeSong(
      id: 'ytm_v2',
      title: 'Simp Gai 808',
      artist: 'Low G',
      durationMs: 215000,
      filePath: 'ytm://v2',
    ),
    _makeSong(
      id: 'ytm_v3',
      title: 'Old School Flow',
      artist: 'Wxrdie',
      durationMs: 194000,
      filePath: 'ytm://v3',
    ),
  ];

  Future<void> pumpHarness(
    WidgetTester tester, {
    required Widget child,
    Size viewport = const Size(412, 915),
    double textScale = 1.0,
    AppLanguage language = AppLanguage.en,
    ThemeData? theme,
    AppearanceSettings appearance = const AppearanceSettings(
      useGlassEffect: true,
      glassBlur: 18.0,
      glassOpacity: 0.22,
      reduceMotion: false,
    ),
    DeviceTier deviceTier = DeviceTier.flagship,
    bool fasterGlass = false,
    YouTubeAccountSession? ytmSession = _validSession,
    List<dynamic> extraOverrides = const [],
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          songRepositoryProvider.overrideWithValue(songRepo),
          albumRepositoryProvider.overrideWithValue(albumRepo),
          artistRepositoryProvider.overrideWithValue(artistRepo),
          playlistRepositoryProvider.overrideWithValue(playlistRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          audioPlayerServiceProvider.overrideWithValue(spyPlayer),
          appLanguageProvider.overrideWith(() => _FixedLanguageNotifier(language)),
          appearanceSettingsProvider
              .overrideWith(() => _FixedAppearanceNotifier(appearance)),
          deviceTierProvider.overrideWith((ref) async => deviceTier),
          fasterGlassProvider
              .overrideWith(() => _FixedFasterGlassNotifier(fasterGlass)),
          ytmAccountProvider
              .overrideWith(() => _FixedYtmAccountNotifier(ytmSession)),
          currentSongProvider.overrideWith((ref) => Stream.value(null)),
          isPlayingProvider.overrideWith((ref) => Stream.value(false)),
          ...extraOverrides.cast(),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.darkTheme,
          builder: (context, inner) => MediaQuery(
            data: MediaQueryData(
              size: viewport,
              textScaler: TextScaler.linear(textScale),
              disableAnimations: appearance.reduceMotion,
            ),
            child: inner ?? const SizedBox.shrink(),
          ),
          home: child,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Hero tap -> Liquid Glass Playlist Info Dialog', () {
    testWidgets(
      'opens playlist_info_glass_dialog on YtmPlaylistDetailScreen with metadata, <=1 BackdropFilter, and owned Delete action',
      (tester) async {
        await pumpHarness(
          tester,
          child: const YtmPlaylistDetailScreen(playlist: _ownedYtmPlaylist),
          extraOverrides: [
            ytmPlaylistTracksProvider(_ownedYtmPlaylist.browseId)
                .overrideWith((ref) async => sampleYtmSongs),
          ],
        );

        await tester.tap(find.byKey(const ValueKey('playlist_header_info_tap')));
        await tester.pumpAndSettle();

        final dialogFinder =
            find.byKey(const ValueKey('playlist_info_glass_dialog'));
        expect(dialogFinder, findsOneWidget);
        expect(find.text('YouTube Music'), findsOneWidget);
        expect(find.text('3'), findsOneWidget);
        expect(find.text('12m'), findsOneWidget);
        expect(find.text('0 / 3'), findsOneWidget);
        expect(find.text('Editable'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('playlist_info_delete_action')),
          findsOneWidget,
        );

        // Phase 2.2 #9: max 1 BackdropFilter per modal and uses live glassBlur (18.0)
        final modalFilters = tester
            .widgetList<BackdropFilter>(
              find.descendant(
                of: dialogFinder,
                matching: find.byType(BackdropFilter),
              ),
            )
            .toList();
        expect(modalFilters.length, 1);
        expect(
          modalFilters.single.filter,
          ImageFilter.blur(sigmaX: 18.0, sigmaY: 18.0, tileMode: TileMode.clamp),
        );

        await tester.tap(find.byKey(const ValueKey('playlist_info_close_button')));
        await tester.pumpAndSettle();
        expect(dialogFinder, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'opens playlist_info_glass_dialog on PlaylistDetailScreen (Local) with downloaded ratio & quick actions',
      (tester) async {
        final localPlaylist = PlaylistWithSongs(
          id: 'pl_local_info',
          name: 'Late Night Synth',
          description: 'Atmospheric drive through neon streets',
          songs: sampleLocalSongs,
        );

        await pumpHarness(
          tester,
          child: const PlaylistDetailScreen(playlistId: 'pl_local_info'),
          extraOverrides: [
            playlistWithSongsProvider('pl_local_info')
                .overrideWith((ref) async => localPlaylist),
          ],
        );

        await tester.tap(find.byKey(const ValueKey('playlist_header_info_tap')));
        await tester.pumpAndSettle();

        final dialogFinder =
            find.byKey(const ValueKey('playlist_info_glass_dialog'));
        expect(dialogFinder, findsOneWidget);
        expect(find.text('Pawse Playlist'), findsOneWidget);
        expect(find.text('3 / 3'), findsOneWidget);
        expect(find.text('10m 25s'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('playlist_info_delete_action')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: dialogFinder,
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );

        // Quick action Play All closes dialog and starts playback
        await tester.tap(find.text('Play all'));
        await tester.pumpAndSettle();
        expect(dialogFinder, findsNothing);
        expect(spyPlayer.lastPlayedQueue?.length, 3);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Liquid Glass Options, Track Sheet, Rename, Edit & Delete Flows', () {
    testWidgets(
      'Local PlaylistDetailScreen: options dialog, track sheet, rename, edit, and delete with SpotifySyncStore & pin cleanup',
      (tester) async {
        await songRepo.upsertSongs(sampleLocalSongs);
        final plId = await playlistRepo.createPlaylist(
          name: 'Workout Mix',
          description: 'High BPM',
        );
        await playlistRepo.addSongToPlaylist(plId, 'loc_1');
        await playlistRepo.addSongToPlaylist(plId, 'loc_2');

        // Seed pin + Spotify sync record to verify post-delete cleanup
        const syncStore = SpotifySyncStore();
        await syncStore.upsert(
          SpotifySyncedPlaylist(
            localPlaylistId: plId,
            playlistName: 'Workout Mix',
            spotifyPlaylistId: 'sp_workout_1',
            canonicalUrl: 'https://open.spotify.com/playlist/sp_workout_1',
            destination: SpotifyTransferDestination.pawsLocal,
            lastSyncedAt: DateTime.utc(2026, 1, 1),
            entries: const [],
          ),
        );
        SharedPreferences.setMockInitialValues({
          PinnedPlaylistIdsNotifier.storageKey: [
            PinnedPlaylistIdsNotifier.localKey(plId),
          ],
          SpotifySyncStore.storageKey:
              (await SharedPreferences.getInstance())
                      .getString(SpotifySyncStore.storageKey) ??
                  '[]',
        });

        await pumpHarness(
          tester,
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => PlaylistDetailScreen(playlistId: plId),
                      ),
                    );
                  },
                  child: const Text('Open Local'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Local'));
        await tester.pumpAndSettle();

        // 1. Track options -> Liquid Glass bottom sheet
        await tester.tap(find.byTooltip('Track options').first);
        await tester.pumpAndSettle();
        final trackSheet =
            find.byKey(const ValueKey('playlist_track_actions_glass_sheet'));
        expect(trackSheet, findsOneWidget);
        expect(
          find.descendant(
            of: trackSheet,
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Play Next'));
        await tester.pumpAndSettle();
        expect(spyPlayer.addedNext.length, 1);

        // 2. Top-right More -> Liquid Glass options dialog -> Rename dialog
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        final optionsDialog =
            find.byKey(const ValueKey('playlist_options_glass_dialog'));
        expect(optionsDialog, findsOneWidget);
        expect(
          find.byKey(const ValueKey('playlist_option_info_action')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: optionsDialog,
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Rename'));
        await tester.pumpAndSettle();

        final renameDialog =
            find.byKey(const ValueKey('playlist_rename_glass_dialog'));
        expect(renameDialog, findsOneWidget);
        await tester.enterText(find.byType(TextFormField).first, 'Cardio Mix');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Cardio Mix'), findsOneWidget);

        // 3. Edit dialog
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('playlist_edit_glass_dialog')),
          findsOneWidget,
        );
        await tester.enterText(find.byType(TextFormField).last, 'Updated Desc');
        await tester.tap(find.text('Save'));
        await tester.pumpAndSettle();
        expect(find.text('Updated Desc'), findsOneWidget);

        // 4. Delete dialog -> shows Spotify sync note -> confirms -> cleans up & pops
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('local_playlist_delete_action')));
        await tester.pumpAndSettle();

        final deleteDialog =
            find.byKey(const ValueKey('playlist_delete_glass_dialog'));
        expect(deleteDialog, findsOneWidget);
        expect(
          find.text('Its Spotify Keep Synced link will also be removed.'),
          findsOneWidget,
        );
        await tester
            .tap(find.byKey(const ValueKey('playlist_delete_confirm_button')));
        await tester.pumpAndSettle();

        expect(find.byType(PlaylistDetailScreen), findsNothing);
        expect(find.text('Deleted playlist "Cardio Mix"'), findsOneWidget);
        expect(await playlistRepo.getPlaylistWithSongs(plId), isNull);
        expect(await syncStore.getByLocalPlaylistId(plId), isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList(PinnedPlaylistIdsNotifier.storageKey) ?? const [],
          isNot(contains(PinnedPlaylistIdsNotifier.localKey(plId))),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'YtmPlaylistDetailScreen delete locks double-tap while pending, shows friendly error on failure, and pops on success',
      (tester) async {
        var shouldFail = true;
        final pendingCompleter = Completer<void>();
        final spyActions = _SpyYtmLibraryActions(
          onDelete: (_) async {
            if (shouldFail) {
              throw Exception('network timeout');
            }
            await pendingCompleter.future;
          },
        );

        await pumpHarness(
          tester,
          child: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const YtmPlaylistDetailScreen(
                          playlist: _ownedYtmPlaylist,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open YTM'),
                ),
              ),
            ),
          ),
          extraOverrides: [
            ytmPlaylistTracksProvider(_ownedYtmPlaylist.browseId)
                .overrideWith((ref) async => sampleYtmSongs),
            ytmLibraryActionsProvider.overrideWithValue(spyActions),
          ],
        );

        await tester.tap(find.text('Open YTM'));
        await tester.pumpAndSettle();

        // Open More -> Delete
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ytm_playlist_delete_action')),
          findsOneWidget,
        );
        await tester
            .tap(find.byKey(const ValueKey('ytm_playlist_delete_action')));
        await tester.pumpAndSettle();

        final deleteDialog =
            find.byKey(const ValueKey('playlist_delete_glass_dialog'));
        expect(deleteDialog, findsOneWidget);

        // First attempt fails -> dialog stays open, unlocks, shows friendly error
        await tester
            .tap(find.byKey(const ValueKey('playlist_delete_confirm_button')));
        await tester.pumpAndSettle();
        expect(deleteDialog, findsOneWidget);
        expect(find.textContaining('Could not delete "Kekekeke"'), findsWidgets);

        // Second attempt holds pending -> confirm button locked against double tap
        shouldFail = false;
        await tester
            .tap(find.byKey(const ValueKey('playlist_delete_confirm_button')));
        await tester.pump();
        final confirmBtn = tester.widget<FilledButton>(
          find.byKey(const ValueKey('playlist_delete_confirm_button')),
        );
        expect(confirmBtn.onPressed, isNull);
        await tester.tap(
          find.byKey(const ValueKey('playlist_delete_confirm_button')),
          warnIfMissed: false,
        );
        await tester.pump();
        expect(spyActions.deletedIds.length, 2);

        // Complete delete -> dialog closes, screen pops, toast shown
        pendingCompleter.complete();
        await tester.pumpAndSettle();
        expect(find.byType(YtmPlaylistDetailScreen), findsNothing);
        expect(
          find.text('Deleted "Kekekeke" from YouTube Music'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Ownership & Safety Guard UI Hiding', () {
    final protectedCases = <({
      String name,
      YtmPlaylistInfo playlist,
      YouTubeAccountSession? session,
    })>[
      (name: 'Liked Music (LM/VLLM)', playlist: _likedMusicPlaylist, session: _validSession),
      (name: 'Low G Radio/Mix (RD*)', playlist: _lowGMixPlaylist, session: _validSession),
      (name: 'Read-only YTM playlist', playlist: _readOnlyYtmPlaylist, session: _validSession),
      (name: 'Logged-out user on editable playlist', playlist: _ownedYtmPlaylist, session: null),
    ];

    for (final tc in protectedCases) {
      testWidgets(
        'YtmPlaylistDetailScreen hides Delete in More menu & Info dialog for ${tc.name}',
        (tester) async {
          await pumpHarness(
            tester,
            child: YtmPlaylistDetailScreen(playlist: tc.playlist),
            ytmSession: tc.session,
            extraOverrides: [
              ytmPlaylistTracksProvider(tc.playlist.browseId)
                  .overrideWith((ref) async => sampleYtmSongs),
            ],
          );

          // Check More menu
          await tester.tap(find.byTooltip('More'));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('playlist_options_glass_dialog')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('ytm_playlist_delete_action')),
            findsNothing,
          );

          // Open Playlist Details from More menu
          await tester
              .tap(find.byKey(const ValueKey('playlist_option_info_action')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('playlist_info_glass_dialog')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('playlist_info_delete_action')),
            findsNothing,
          );
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'LibraryScreen long-press glass sheet shows Delete for local & owned YTM, hides for Liked Music / Low G / read-only',
      (tester) async {
        final localId = await playlistRepo.createPlaylist(name: 'My Local Pl');
        final spyActions = _SpyYtmLibraryActions();

        await pumpHarness(
          tester,
          child: const LibraryScreen(enableYtmInTests: true),
          ytmSession: _validSession,
          extraOverrides: [
            permissionsStatusProvider.overrideWith(
              (ref) async => {'audio': true, 'notification': true},
            ),
            ytmUserPlaylistsProvider.overrideWith(
              (ref) async => const [
                _ownedYtmPlaylist,
                _likedMusicPlaylist,
                _lowGMixPlaylist,
                _readOnlyYtmPlaylist,
              ],
            ),
            ytmLikedSongsProvider.overrideWith((ref) async => const <Song>[]),
            ytmPersonalizedHomeProvider
                .overrideWith((ref) async => const <Song>[]),
            ytmLibraryActionsProvider.overrideWithValue(spyActions),
          ],
        );

        // Switch to Playlists filter so all playlists are compactly listed
        await tester.tap(find.text('Playlists'));
        await tester.pumpAndSettle();

        // Protected: Liked Music -> no Delete action
        await tester.longPress(find.text('Liked Music'));
        await tester.pumpAndSettle();
        final sheetFinder =
            find.byKey(const ValueKey('library_playlist_actions_glass_sheet'));
        expect(sheetFinder, findsOneWidget);
        expect(
          find.byKey(const ValueKey('library_playlist_pin_action')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('library_playlist_delete_action')),
          findsNothing,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Protected: Low G -> no Delete action
        await tester.longPress(find.text('Low G'));
        await tester.pumpAndSettle();
        expect(sheetFinder, findsOneWidget);
        expect(
          find.byKey(const ValueKey('library_playlist_delete_action')),
          findsNothing,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Protected: Public Chill Mix (read-only) -> no Delete action
        await tester.scrollUntilVisible(
          find.text('Public Chill Mix'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.text('Public Chill Mix'));
        await tester.pumpAndSettle();
        expect(sheetFinder, findsOneWidget);
        expect(
          find.byKey(const ValueKey('library_playlist_delete_action')),
          findsNothing,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        // Owned YTM: Kekekeke -> HAS Delete action & calls deleteYtmPlaylist
        await tester.scrollUntilVisible(
          find.text('Kekekeke'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.text('Kekekeke'));
        await tester.pumpAndSettle();
        expect(sheetFinder, findsOneWidget);
        expect(
          find.descendant(
            of: sheetFinder,
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('library_playlist_delete_action')),
          findsOneWidget,
        );
        await tester
            .tap(find.byKey(const ValueKey('library_playlist_delete_action')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('playlist_delete_glass_dialog')),
          findsOneWidget,
        );
        await tester
            .tap(find.byKey(const ValueKey('playlist_delete_confirm_button')));
        await tester.pumpAndSettle();
        expect(spyActions.deletedIds, [_ownedYtmPlaylist.id]);

        // Local playlist -> HAS Delete action & deletes from DB
        await tester.scrollUntilVisible(
          find.text('My Local Pl'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.longPress(find.text('My Local Pl'));
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('library_playlist_delete_action')));
        await tester.pumpAndSettle();
        await tester
            .tap(find.byKey(const ValueKey('playlist_delete_confirm_button')));
        await tester.pumpAndSettle();
        expect(await playlistRepo.getPlaylistWithSongs(localId), isNull);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Phase 2.2 #9 Glass Modes, Theme Parity & Responsive Overflow Matrix', () {
    testWidgets(
      'Glass OFF and reduceMotion ON emit 0 BackdropFilter across Info, Options, Delete & Track modals',
      (tester) async {
        for (final mode in const [
          (
            label: 'Glass OFF',
            settings: AppearanceSettings(
              useGlassEffect: false,
              glassBlur: 20.0,
              reduceMotion: false,
            ),
          ),
          (
            label: 'reduceMotion ON',
            settings: AppearanceSettings(
              useGlassEffect: true,
              glassBlur: 20.0,
              reduceMotion: true,
            ),
          ),
        ]) {
          await pumpHarness(
            tester,
            child: const YtmPlaylistDetailScreen(playlist: _ownedYtmPlaylist),
            appearance: mode.settings,
            extraOverrides: [
              ytmPlaylistTracksProvider(_ownedYtmPlaylist.browseId)
                  .overrideWith((ref) async => sampleYtmSongs),
            ],
          );

          expect(find.byType(BackdropFilter), findsNothing, reason: mode.label);

          // Info dialog -> 0 BackdropFilter
          await tester
              .tap(find.byKey(const ValueKey('playlist_header_info_tap')));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('playlist_info_glass_dialog')),
            findsOneWidget,
          );
          expect(find.byType(BackdropFilter), findsNothing, reason: mode.label);
          await tester
              .tap(find.byKey(const ValueKey('playlist_info_close_button')));
          await tester.pumpAndSettle();

          // Options dialog -> Delete dialog -> 0 BackdropFilter
          await tester.tap(find.byTooltip('More'));
          await tester.pumpAndSettle();
          expect(find.byType(BackdropFilter), findsNothing, reason: mode.label);
          await tester
              .tap(find.byKey(const ValueKey('ytm_playlist_delete_action')));
          await tester.pumpAndSettle();
          expect(find.byType(BackdropFilter), findsNothing, reason: mode.label);
          await tester
              .tap(find.byKey(const ValueKey('playlist_delete_cancel_button')));
          await tester.pumpAndSettle();

          // Track actions sheet -> 0 BackdropFilter
          await tester.tap(find.byTooltip('Track options').first);
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('playlist_track_actions_glass_sheet')),
            findsOneWidget,
          );
          expect(find.byType(BackdropFilter), findsNothing, reason: mode.label);
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    final themeModes = <({String name, ThemeData theme})>[
      (name: 'Light', theme: AppTheme.lightTheme),
      (name: 'Dark', theme: AppTheme.darkTheme),
      (name: 'OLED', theme: AppTheme.oledDarkTheme),
    ];

    for (final lang in const [AppLanguage.en, AppLanguage.vi]) {
      for (final viewport in const [Size(360, 800), Size(412, 915)]) {
        for (final textScale in const [1.0, 1.3]) {
          for (final themeCase in themeModes) {
            testWidgets(
              'Zero overflow [${lang.name} | ${themeCase.name} | ${viewport.width.toInt()}x${viewport.height.toInt()} | ${textScale}x] across Info, Options & Delete modals',
              (tester) async {
                final strings = AppStrings.of(lang);
                await pumpHarness(
                  tester,
                  child: const YtmPlaylistDetailScreen(
                    playlist: _ownedYtmPlaylist,
                  ),
                  viewport: viewport,
                  textScale: textScale,
                  language: lang,
                  theme: themeCase.theme,
                  extraOverrides: [
                    ytmPlaylistTracksProvider(_ownedYtmPlaylist.browseId)
                        .overrideWith((ref) async => sampleYtmSongs),
                  ],
                );

                // 1. Info dialog
                await tester.tap(
                  find.byKey(const ValueKey('playlist_header_info_tap')),
                );
                await tester.pumpAndSettle();
                final infoDialog =
                    find.byKey(const ValueKey('playlist_info_glass_dialog'));
                expect(infoDialog, findsOneWidget);
                expect(
                  find.descendant(
                    of: infoDialog,
                    matching: find.byType(BackdropFilter),
                  ),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);
                await tester.tap(
                  find.byKey(const ValueKey('playlist_info_close_button')),
                );
                await tester.pumpAndSettle();

                // 2. Options dialog -> Delete dialog
                await tester.tap(find.byTooltip(strings.more));
                await tester.pumpAndSettle();
                final optionsDialog =
                    find.byKey(const ValueKey('playlist_options_glass_dialog'));
                expect(optionsDialog, findsOneWidget);
                expect(
                  find.descendant(
                    of: optionsDialog,
                    matching: find.byType(BackdropFilter),
                  ),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);

                await tester.tap(
                  find.byKey(const ValueKey('ytm_playlist_delete_action')),
                );
                await tester.pumpAndSettle();
                final deleteDialog =
                    find.byKey(const ValueKey('playlist_delete_glass_dialog'));
                expect(deleteDialog, findsOneWidget);
                expect(
                  find.descendant(
                    of: deleteDialog,
                    matching: find.byType(BackdropFilter),
                  ),
                  findsOneWidget,
                );
                expect(tester.takeException(), isNull);
                await tester.tap(
                  find.byKey(const ValueKey('playlist_delete_cancel_button')),
                );
                await tester.pumpAndSettle();
                expect(tester.takeException(), isNull);
              },
            );
          }
        }
      }
    }
  });
}
