import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/explore/explore_screen.dart';
import 'package:paws_music/screens/home/home_screen.dart';
import 'package:paws_music/screens/radio/radio_screen.dart';
import 'package:paws_music/widgets/ytm_feed_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _jsonResponse(Object body, [int statusCode = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    statusCode,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

Map<String, dynamic> _carouselShelfJson({
  required String title,
  required String videoId,
  required String songTitle,
  String artist = 'Test Artist',
  String? strapline,
}) {
  return {
    'musicCarouselShelfRenderer': {
      'header': {
        'musicCarouselShelfBasicHeaderRenderer': {
          'title': {
            'runs': [
              {'text': title},
            ],
          },
          if (strapline != null)
            'strapline': {
              'runs': [
                {'text': strapline},
              ],
            },
        },
      },
      'numItemsPerColumn': '4',
      'contents': [
        {
          'musicResponsiveListItemRenderer': {
            'playlistItemData': {'videoId': videoId},
            'flexColumns': [
              {
                'musicResponsiveListItemFlexColumnRenderer': {
                  'text': {
                    'runs': [
                      {'text': songTitle},
                    ],
                  },
                },
              },
              {
                'musicResponsiveListItemFlexColumnRenderer': {
                  'text': {
                    'runs': [
                      {'text': artist},
                      {'text': ' • '},
                      {'text': '3:15'},
                    ],
                  },
                },
              },
            ],
          },
        },
      ],
    },
  };
}

Map<String, dynamic> _moodButtonJson({
  required String title,
  required String browseId,
  String? params,
  bool useNavigationEndpoint = false,
}) {
  final endpoint = {
    'browseEndpoint': {
      'browseId': browseId,
      'params': ?params,
    },
  };
  return {
    'musicNavigationButtonRenderer': {
      'buttonText': {
        'runs': [
          {'text': title},
        ],
      },
      if (useNavigationEndpoint)
        'navigationEndpoint': endpoint
      else
        'clickCommand': endpoint,
    },
  };
}

Song _sampleSong(String id, {String title = 'Track', String artist = 'Artist'}) {
  return Song(
    id: 'ytm_$id',
    title: title,
    artist: artist,
    album: 'Test Album',
    albumArtist: artist,
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 210000,
    filePath: 'ytm://$id',
    fileName: '$id.webm',
    format: 'YTM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: null,
    dateAdded: DateTime(2026, 12, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => null;
}

class _FakeSearchBackend extends YouTubeBackend {
  final List<String> searchedQueries = [];
  int homeFeedCalls = 0;

  @override
  Future<List<Song>> searchTracks(
    String query, {
    int limit = 20,
    bool forceRefresh = false,
  }) async {
    searchedQueries.add(query);
    return [_sampleSong('search_${searchedQueries.length}', title: 'Hit: $query')];
  }

  @override
  Future<List<Song>> getHomeFeed({
    YouTubeAccountSession? session,
    String category = 'Top Hits',
    bool forceRefresh = false,
  }) async {
    homeFeedCalls++;
    return const [];
  }
}

class _CountingNewFeedNotifier extends YtmNewFeedNotifier {
  _CountingNewFeedNotifier(this._state);

  final YtmHomeFeedState _state;
  int buildCount = 0;

  @override
  Future<YtmHomeFeedState> build() async {
    buildCount++;
    return _state;
  }

  @override
  Future<void> loadMore() async {}
}

class _CountingRadioFeedNotifier extends YtmRadioFeedNotifier {
  _CountingRadioFeedNotifier(this._state);

  final YtmRadioFeedState _state;
  int buildCount = 0;

  @override
  Future<YtmRadioFeedState> build() async {
    buildCount++;
    return _state;
  }

  @override
  Future<void> loadMore() async {}
}

class _CountingNewReleasesTracker {
  int count = 0;
}

class _FakeHomeFeedNotifier extends YtmHomeFeedNotifier {
  _FakeHomeFeedNotifier(this._state);

  final YtmHomeFeedState _state;

  @override
  Future<YtmHomeFeedState> build() async => _state;

  @override
  Future<void> loadMore() async {}
}

class _InMemoryAuthService extends YouTubeAuthService {
  _InMemoryAuthService(this._session) : super(bridge: _FakeAuthBridge());

  YouTubeAccountSession? _session;

  @override
  Future<YouTubeAccountSession?> loadSession() async => _session;

  @override
  Future<void> saveSession(YouTubeAccountSession session) async {
    _session = session;
  }

  @override
  Future<void> clearSession() async {
    _session = null;
  }

  @override
  Future<void> signOut() async {
    _session = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_stage1_player'};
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
  });

  group('Stage 1 — Search provider isolation', () {
    test(
      'ytmSearchResultsProvider returns empty on blank query and never rebuilds New/Radio feeds',
      () async {
        final backend = _FakeSearchBackend();
        final newNotifier = _CountingNewFeedNotifier(const YtmHomeFeedState());
        final radioNotifier =
            _CountingRadioFeedNotifier(const YtmRadioFeedState());

        final container = ProviderContainer(
          overrides: [
            youtubeBackendProvider.overrideWithValue(backend),
            ytmNewFeedProvider.overrideWith(() => newNotifier),
            ytmRadioFeedProvider.overrideWith(() => radioNotifier),
          ],
        );
        addTearDown(container.dispose);

        await container.read(ytmNewFeedProvider.future);
        await container.read(ytmRadioFeedProvider.future);
        expect(newNotifier.buildCount, 1);
        expect(radioNotifier.buildCount, 1);

        final emptyResults = await container.read(ytmSearchResultsProvider.future);
        expect(emptyResults, isEmpty);
        expect(backend.searchedQueries, isEmpty);

        container.read(ytmSearchQueryProvider.notifier).setQuery('lo-fi beats');
        final results = await container.read(ytmSearchResultsProvider.future);
        expect(results, hasLength(1));
        expect(results.first.title, 'Hit: lo-fi beats');
        expect(backend.searchedQueries, ['lo-fi beats']);

        // New & Radio feeds remain completely untouched.
        expect(newNotifier.buildCount, 1);
        expect(radioNotifier.buildCount, 1);
      },
    );
  });

  group('Stage 1 — InnerTube New & Radio browse endpoints', () {
    test(
      'getNewFeedPage merges FEmusic_new_releases and FEmusic_charts in parallel, deduplicates by normalized title, and survives single endpoint failure',
      () async {
        final seenCalls = <String>[];
        final client = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final browseId = body['browseId'] as String? ?? '';
          seenCalls.add(browseId);
          if (browseId == 'FEmusic_new_releases') {
            return _jsonResponse({
              'contents': [
                _carouselShelfJson(
                  title: 'New Releases',
                  videoId: 'nr1',
                  songTitle: 'Fresh Single',
                ),
                _carouselShelfJson(
                  title: 'Top Charts',
                  videoId: 'tc_dup',
                  songTitle: 'Duplicate Chart Song',
                ),
              ],
            });
          }
          if (browseId == 'FEmusic_charts') {
            return _jsonResponse({
              'contents': [
                _carouselShelfJson(
                  title: '  top charts ',
                  videoId: 'tc1',
                  songTitle: 'Chart Number One',
                ),
                _carouselShelfJson(
                  title: 'Trending Videos',
                  videoId: 'tv1',
                  songTitle: 'Trending MV',
                ),
              ],
            });
          }
          return _jsonResponse({}, 404);
        });

        final backend = YouTubeBackend(
          innerTubeService: YouTubeInnerTubeService(client: client),
        );
        final page = await backend.getNewFeedPage(
          hl: 'en',
          gl: 'US',
          forceRefresh: true,
        );

        expect(seenCalls.toSet(), {'FEmusic_new_releases', 'FEmusic_charts'});
        expect(page.shelves.map((s) => s.title).toList(), [
          'New Releases',
          'Top Charts',
          'Trending Videos',
        ]);

        // Single endpoint failure resilience
        final partialClient = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final browseId = body['browseId'] as String? ?? '';
          if (browseId == 'FEmusic_new_releases') {
            return _jsonResponse({'error': 'boom'}, 500);
          }
          return _jsonResponse({
            'contents': [
              _carouselShelfJson(
                title: 'Global Charts',
                videoId: 'gc1',
                songTitle: 'Surviving Hit',
              ),
            ],
          });
        });

        final partialBackend = YouTubeBackend(
          innerTubeService: YouTubeInnerTubeService(client: partialClient),
        );
        final partialPage = await partialBackend.getNewFeedPage(
          hl: 'en',
          gl: 'US',
          forceRefresh: true,
        );
        expect(partialPage.shelves, hasLength(1));
        expect(partialPage.shelves.first.title, 'Global Charts');
      },
    );

    test(
      'getNewFeedPage falls back to gl=US while keeping hl=vi when VN returns empty',
      () async {
        final seenLocales = <({String browseId, String hl, String gl})>[];
        final client = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ctx = body['context']?['client'] as Map<String, dynamic>;
          final browseId = body['browseId'] as String? ?? '';
          final hl = ctx['hl'] as String;
          final gl = ctx['gl'] as String;
          seenLocales.add((browseId: browseId, hl: hl, gl: gl));

          if (gl == 'VN') {
            return _jsonResponse({'contents': const []});
          }
          return _jsonResponse({
            'contents': [
              if (browseId == 'FEmusic_new_releases')
                _carouselShelfJson(
                  title: 'Phát hành mới',
                  videoId: 'us_vi_1',
                  songTitle: 'US Fallback Song',
                ),
            ],
          });
        });

        final backend = YouTubeBackend(
          innerTubeService: YouTubeInnerTubeService(client: client),
        );
        final page = await backend.getNewFeedPage(
          hl: 'vi',
          gl: 'VN',
          forceRefresh: true,
        );

        expect(page.shelves, hasLength(1));
        expect(page.shelves.first.title, 'Phát hành mới');
        expect(backend.activeRegionFallbackGlForTest, 'US');
        expect(
          seenLocales.any((c) => c.gl == 'VN' && c.hl == 'vi'),
          isTrue,
        );
        expect(
          seenLocales.any((c) => c.gl == 'US' && c.hl == 'vi'),
          isTrue,
        );
      },
    );

    test(
      'parseMoodsAndGenres parses musicNavigationButtonRenderer with groupTitle, deduplicates, and ignores invalid entries',
      () {
        final payload = {
          'contents': [
            {
              'gridRenderer': {
                'header': {
                  'gridHeaderRenderer': {
                    'title': {
                      'runs': [
                        {'text': 'Moods & moments'},
                      ],
                    },
                  },
                },
                'items': [
                  _moodButtonJson(
                    title: 'Focus',
                    browseId: 'FEmusic_moods_and_genres_category',
                    params: 'ggMPOg1uX1p1',
                  ),
                  // Duplicate params should be ignored
                  _moodButtonJson(
                    title: 'Focus Dup',
                    browseId: 'FEmusic_moods_and_genres_category',
                    params: 'ggMPOg1uX1p1',
                  ),
                  // Missing browseId should be ignored
                  {
                    'musicNavigationButtonRenderer': {
                      'buttonText': {
                        'runs': [
                          {'text': 'Broken'},
                        ],
                      },
                      'clickCommand': {'browseEndpoint': {}},
                    },
                  },
                ],
              },
            },
            // Outside gridRenderer using navigationEndpoint fallback
            _moodButtonJson(
              title: 'Workout',
              browseId: 'FEmusic_moods_and_genres_category',
              params: 'ggMPOg1uX2p2',
              useNavigationEndpoint: true,
            ),
          ],
        };

        final categories = YouTubeInnerTubeService.parseMoodsAndGenres(payload);
        expect(categories, hasLength(2));
        expect(categories[0].title, 'Focus');
        expect(categories[0].groupTitle, 'Moods & moments');
        expect(categories[0].params, 'ggMPOg1uX1p1');
        expect(categories[1].title, 'Workout');
        expect(categories[1].groupTitle, isNull);
        expect(categories[1].params, 'ggMPOg1uX2p2');
      },
    );

    test(
      'getRadioMoodsAndShelves caps initial category batch at 6, deduplicates shelves, and falls back to US keeping hl',
      () async {
        final categoryBrowseCalls = <String>[];
        final client = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final ctx = body['context']?['client'] as Map<String, dynamic>;
          final browseId = body['browseId'] as String? ?? '';
          final params = body['params'] as String?;
          final gl = ctx['gl'] as String;

          if (browseId == 'FEmusic_moods_and_genres') {
            if (gl == 'VN') {
              return _jsonResponse({'contents': const []});
            }
            return _jsonResponse({
              'contents': [
                {
                  'gridRenderer': {
                    'items': [
                      for (var i = 1; i <= 8; i++)
                        _moodButtonJson(
                          title: 'Mood $i',
                          browseId: 'FEmusic_moods_and_genres_category',
                          params: 'p_$i',
                        ),
                    ],
                  },
                },
              ],
            });
          }

          if (browseId == 'FEmusic_moods_and_genres_category') {
            categoryBrowseCalls.add('$params@$gl');
            if (params == 'p_2') {
              return _jsonResponse({'error': 'fail'}, 500);
            }
            return _jsonResponse({
              'contents': [
                _carouselShelfJson(
                  title: params == 'p_3' ? 'Shelf p_1' : 'Shelf $params',
                  videoId: 'vid_$params',
                  songTitle: 'Song $params',
                ),
              ],
            });
          }
          return _jsonResponse({}, 404);
        });

        final backend = YouTubeBackend(
          innerTubeService: YouTubeInnerTubeService(client: client),
        );
        final page = await backend.getRadioMoodsAndShelves(
          hl: 'vi',
          gl: 'VN',
          forceRefresh: true,
        );

        expect(page.categories, hasLength(8));
        expect(categoryBrowseCalls, hasLength(6));
        expect(categoryBrowseCalls.every((c) => c.endsWith('@US')), isTrue);
        // p_2 failed, p_3 duplicated p_1's shelf title -> 4 unique shelves.
        expect(page.shelves.map((s) => s.title).toList(), [
          'Shelf p_1',
          'Shelf p_4',
          'Shelf p_5',
          'Shelf p_6',
        ]);
      },
    );
  });

  group('Stage 1 — Account invalidation refreshes New & Radio providers', () {
    test('signOut invalidates ytmNewFeedProvider, ytmRadioFeedProvider, ytmNewReleasesProvider, ytmMusicVideosProvider', () async {
      final newNotifier = _CountingNewFeedNotifier(const YtmHomeFeedState());
      final radioNotifier =
          _CountingRadioFeedNotifier(const YtmRadioFeedState());
      final newReleasesTracker = _CountingNewReleasesTracker();
      final musicVideosTracker = _CountingNewReleasesTracker();
      final authService = _InMemoryAuthService(
        const YouTubeAccountSession(
          cookie: 'SAPISID=sapi_1; SID=sid_1',
          accountName: 'Pawse Listener',
        ),
      );
      final backend = YouTubeBackend(authService: authService);

      final container = ProviderContainer(
        overrides: [
          youtubeBackendProvider.overrideWithValue(backend),
          ytmNewFeedProvider.overrideWith(() => newNotifier),
          ytmRadioFeedProvider.overrideWith(() => radioNotifier),
          ytmNewReleasesProvider.overrideWith((ref) async {
            newReleasesTracker.count++;
            return const [];
          }),
          ytmMusicVideosProvider.overrideWith((ref) async {
            musicVideosTracker.count++;
            return const [];
          }),
        ],
      );
      addTearDown(container.dispose);

      // Keep providers actively watched via listeners so invalidation rebuilds them.
      final subNew = container.listen(ytmNewFeedProvider, (_, _) {});
      final subRadio = container.listen(ytmRadioFeedProvider, (_, _) {});
      final subRel = container.listen(ytmNewReleasesProvider, (_, _) {});
      final subVid = container.listen(ytmMusicVideosProvider, (_, _) {});
      addTearDown(() {
        subNew.close();
        subRadio.close();
        subRel.close();
        subVid.close();
      });

      await container.read(ytmAccountProvider.future);
      await container.read(ytmNewFeedProvider.future);
      await container.read(ytmRadioFeedProvider.future);
      await container.read(ytmNewReleasesProvider.future);
      await container.read(ytmMusicVideosProvider.future);

      expect(newNotifier.buildCount, 1);
      expect(radioNotifier.buildCount, 1);
      expect(newReleasesTracker.count, 1);
      expect(musicVideosTracker.count, 1);

      await container.read(ytmAccountProvider.notifier).signOut();
      await container.read(ytmNewFeedProvider.future);
      await container.read(ytmRadioFeedProvider.future);
      await container.read(ytmNewReleasesProvider.future);
      await container.read(ytmMusicVideosProvider.future);

      expect(newNotifier.buildCount, 2);
      expect(radioNotifier.buildCount, 2);
      expect(newReleasesTracker.count, 2);
      expect(musicVideosTracker.count, 2);
    });
  });

  group('Stage 1 — Widget smoke tests (EN/VI, textScaler 1.5, themes, quick sheet)', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late AlbumRepository albumRepo;
    late ArtistRepository artistRepo;
    late PlaylistRepository playlistRepo;
    late SettingsRepository settingsRepo;

    setUp(() {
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
      required AppLanguage language,
      required ThemeData theme,
      double textScale = 1.5,
      List<dynamic> extraOverrides = const [],
    }) {
      return ProviderScope(
        key: ValueKey('${child.runtimeType}_${language.name}_${theme.brightness}'),
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          songRepositoryProvider.overrideWithValue(songRepo),
          albumRepositoryProvider.overrideWithValue(albumRepo),
          artistRepositoryProvider.overrideWithValue(artistRepo),
          playlistRepositoryProvider.overrideWithValue(playlistRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          appStringsProvider.overrideWithValue(AppStrings.of(language)),
          ...extraOverrides.cast(),
        ],
        child: MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 780),
              textScaler: TextScaler.linear(textScale),
            ),
            child: child,
          ),
        ),
      );
    }

    final sampleSong = _sampleSong('sm1', title: 'Very Long Song Title For Overflow Check', artist: 'Very Long Artist Name');
    final sampleShelf = YtmHomeShelf(
      id: 'shelf_1',
      title: 'Quick Picks & Releases',
      strapline: 'FRESHLY UPDATED',
      layout: YtmHomeShelfLayout.quickPicksColumns,
      numItemsPerColumn: 4,
      items: [
        YtmHomeItem(
          id: sampleSong.id,
          title: sampleSong.title,
          subtitle: sampleSong.artist,
          type: YtmHomeItemType.song,
          song: sampleSong,
        ),
      ],
    );
    final carouselShelf = YtmHomeShelf(
      id: 'shelf_2',
      title: 'Top Charts Worldwide',
      layout: YtmHomeShelfLayout.cardCarousel,
      items: [
        YtmHomeItem(
          id: 'pl_1',
          title: 'Global Top 100 Playlist Title',
          subtitle: 'YouTube Charts',
          type: YtmHomeItemType.playlist,
          browseId: 'VLRDCLAK',
          playlist: const YtmPlaylistInfo(
            id: 'RDCLAK',
            browseId: 'VLRDCLAK',
            title: 'Global Top 100 Playlist Title',
            subtitle: 'YouTube Charts',
          ),
        ),
      ],
    );

    for (final lang in AppLanguage.values) {
      testWidgets(
        'Home, New, Radio render cleanly in ${lang.name.toUpperCase()} at textScaler 1.5 with zero overflow',
        (tester) async {
          tester.view.physicalSize = const Size(360, 780);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final homeState = YtmHomeFeedState(
            chips: const [
              YtmHomeChip(title: 'Energize', params: 'p1', isSelected: true),
              YtmHomeChip(title: 'Relax', params: 'p2'),
            ],
            shelves: [sampleShelf, carouselShelf],
          );
          final radioState = YtmRadioFeedState(
            categories: const [
              YtmMoodCategory(
                title: 'Focus',
                browseId: 'FEmusic_moods_and_genres_category',
                params: 'p_focus',
              ),
              YtmMoodCategory(
                title: 'Workout',
                browseId: 'FEmusic_moods_and_genres_category',
                params: 'p_workout',
              ),
            ],
            shelves: [sampleShelf, carouselShelf],
          );

          await tester.pumpWidget(
            wrapScreen(
              const HomeScreen(),
              language: lang,
              theme: AppTheme.darkTheme,
              extraOverrides: [
                ytmHomeFeedProvider.overrideWith(
                  () => _FakeHomeFeedNotifier(homeState),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          // HomeScreen must respect Dark theme surfaceBase (#0A0A0D), not forced black.
          final homeScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
          expect(homeScaffold.backgroundColor, AppTheme.darkBackground);

          await tester.pumpWidget(
            wrapScreen(
              const ExploreScreen(),
              language: lang,
              theme: AppTheme.oledDarkTheme,
              extraOverrides: [
                ytmNewFeedProvider.overrideWith(
                  () => _CountingNewFeedNotifier(homeState),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Quick Picks & Releases'), findsOneWidget);
          expect(find.text('Top Charts Worldwide'), findsOneWidget);
          final newScaffold = tester.widget<Scaffold>(find.byType(Scaffold));
          expect(newScaffold.backgroundColor, AppTheme.oledBackground);

          await tester.pumpWidget(
            wrapScreen(
              const RadioScreen(),
              language: lang,
              theme: AppTheme.darkTheme,
              extraOverrides: [
                ytmRadioFeedProvider.overrideWith(
                  () => _CountingRadioFeedNotifier(radioState),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.text('Focus'), findsOneWidget);
          expect(find.text('Workout'), findsOneWidget);
          expect(find.byKey(const Key('radio_add_stream_button')), findsOneWidget);
        },
      );
    }

    testWidgets('YtmAccountQuickSheet Library button navigates to AppRoutes.library', (
      tester,
    ) async {
      String? navigatedRoute;
      final router = GoRouter(
        initialLocation: AppRoutes.home,
        routes: [
          GoRoute(
            path: AppRoutes.home,
            builder: (ctx, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showYtmAccountQuickSheet(
                    ctx,
                    session: const YouTubeAccountSession(
                      cookie: 'SAPISID=abc',
                      accountName: 'Test User',
                      accountHandle: '@testuser',
                    ),
                    strings: const AppStrings.en(),
                  ),
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: AppRoutes.library,
            builder: (_, _) {
              navigatedRoute = AppRoutes.library;
              return const Scaffold(body: Text('Library Destination'));
            },
          ),
          GoRoute(
            path: AppRoutes.explore,
            builder: (_, _) {
              navigatedRoute = AppRoutes.explore;
              return const Scaffold(body: Text('Explore Destination'));
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('YTM Library'));
      await tester.pumpAndSettle();

      expect(navigatedRoute, AppRoutes.library);
      expect(find.text('Library Destination'), findsOneWidget);
    });
  });
}
