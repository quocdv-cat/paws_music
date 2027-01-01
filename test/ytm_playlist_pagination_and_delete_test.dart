import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/spotify/spotify_transfer_models.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/spotify_transfer_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => null;
}

http.Response _jsonResponse(Object data, [int statusCode = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(data)),
    statusCode,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

Map<String, dynamic> _responsiveTrack(
  String videoId,
  String title, {
  String artist = 'Test Artist',
  String duration = '3:20',
  String? setVideoId,
}) {
  return {
    'musicResponsiveListItemRenderer': {
      'playlistItemData': {
        'videoId': videoId,
        'playlistSetVideoId': ?setVideoId,
      },
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {
                'url': 'https://lh3.googleusercontent.com/$videoId',
                'width': 226,
                'height': 226,
              },
            ],
          },
        },
      },
      'flexColumns': [
        {
          'musicResponsiveListItemFlexColumnRenderer': {
            'text': {
              'runs': [
                {'text': title},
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
                {'text': duration},
              ],
            },
          },
        },
      ],
    },
  };
}

Map<String, dynamic> _continuationItem(
  String token, {
  bool viaCommandExecutor = false,
}) {
  if (viaCommandExecutor) {
    return {
      'continuationItemRenderer': {
        'continuationEndpoint': {
          'commandExecutorCommand': {
            'commands': [
              {'clickTrackingParams': 'CAAQ'},
              {
                'continuationCommand': {'token': token},
              },
            ],
          },
        },
      },
    };
  }
  return {
    'continuationItemRenderer': {
      'continuationEndpoint': {
        'continuationCommand': {'token': token},
      },
    },
  };
}

Map<String, dynamic> _panelVideo(
  String videoId,
  String title, {
  String artist = 'Low G',
  String length = '3:05',
  bool wrapped = false,
}) {
  final inner = {
    'videoId': videoId,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'longBylineText': {
      'runs': [
        {'text': artist},
        {'text': ' • '},
        {'text': '3:05'},
      ],
    },
    'lengthText': {
      'runs': [
        {'text': length},
      ],
    },
    'thumbnail': {
      'thumbnails': [
        {'url': 'https://lh3.googleusercontent.com/mix_$videoId'},
      ],
    },
  };
  if (wrapped) {
    return {
      'playlistPanelVideoWrapperRenderer': {
        'primaryRenderer': {'playlistPanelVideoRenderer': inner},
      },
    };
  }
  return {'playlistPanelVideoRenderer': inner};
}

void main() {
  const validSession = YouTubeAccountSession(
    cookie: 'SAPISID=sapi_123; __Secure-3PAPISID=3p_123',
    visitorData: 'VD_TEST',
    dataSyncId: '123||',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Item 1A — Shelf-scoped YTM >400-track pagination & Suggestions guard', () {
    test(
      'paginates all 423 tracks across 5 pages while ignoring outer footer token, Suggestions shelf, and Related carousel',
      () async {
        final requestedBodies = <Map<String, dynamic>>[];
        final requestedQueries = <Map<String, String>>[];

        List<Map<String, dynamic>> makeTracks(int start, int count) {
          return List.generate(count, (i) {
            final num = start + i;
            final padded = num.toString().padLeft(3, '0');
            return _responsiveTrack(
              'vid_$padded',
              'Real Track $padded',
              setVideoId: 'SET_$padded',
            );
          });
        }

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            requestedBodies.add(body);
            requestedQueries.add(req.url.queryParameters);

            if (body['browseId'] == 'VLPL_KEKEKEKE') {
              return _jsonResponse({
                'header': {
                  'musicResponsiveHeaderRenderer': {
                    'secondSubtitle': {
                      'runs': [
                        {'text': '423 tracks'},
                      ],
                    },
                  },
                },
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'secondaryContents': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicPlaylistShelfRenderer': {
                              'contents': [
                                ...makeTracks(1, 100),
                                _continuationItem('tok_real_page_2'),
                              ],
                            },
                          },
                          // Sibling Suggestions shelf that MUST be ignored!
                          {
                            'musicShelfRenderer': {
                              'title': {
                                'runs': [
                                  {'text': 'Suggestions'},
                                ],
                              },
                              'contents': [
                                for (var s = 1; s <= 7; s++)
                                  _responsiveTrack('sugg_$s', 'Suggested $s'),
                              ],
                            },
                          },
                          // Related playlists carousel with two-row cards that MUST be ignored!
                          {
                            'musicCarouselShelfRenderer': {
                              'contents': [
                                {
                                  'musicTwoRowItemRenderer': {
                                    'title': {
                                      'runs': [
                                        {'text': 'Related Hit'},
                                      ],
                                    },
                                    'navigationEndpoint': {
                                      'watchEndpoint': {'videoId': 'rel_vid_1'},
                                    },
                                  },
                                },
                              ],
                            },
                          },
                        ],
                        // Outer sectionListRenderer footer trap token!
                        'continuations': [
                          {
                            'nextContinuationData': {
                              'continuation': 'tok_suggestions_footer_trap',
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              });
            }

            switch (body['continuation']) {
              case 'tok_real_page_2':
                return _jsonResponse({
                  'onResponseReceivedActions': [
                    {
                      'appendContinuationItemsAction': {
                        'continuationItems': [
                          ...makeTracks(101, 100),
                          _continuationItem(
                            'tok_real_page_3',
                            viaCommandExecutor: true,
                          ),
                        ],
                      },
                    },
                  ],
                });
              case 'tok_real_page_3':
                return _jsonResponse({
                  'onResponseReceivedActions': [
                    {
                      'appendContinuationItemsAction': {
                        'continuationItems': [
                          ...makeTracks(201, 100),
                          _continuationItem('tok_real_page_4'),
                        ],
                      },
                    },
                  ],
                });
              case 'tok_real_page_4':
                return _jsonResponse({
                  'continuationContents': {
                    'musicPlaylistShelfContinuation': {
                      'contents': [
                        ...makeTracks(301, 100),
                        _continuationItem('tok_real_page_5'),
                      ],
                    },
                  },
                });
              case 'tok_real_page_5':
                return _jsonResponse({
                  'onResponseReceivedActions': [
                    {
                      'appendContinuationItemsAction': {
                        'continuationItems': makeTracks(401, 23),
                      },
                    },
                  ],
                });
              default:
                fail('Unexpected request body: $body');
            }
          }),
        );
        addTearDown(innerTube.close);

        final result = await innerTube.fetchPlaylistTracksWithStamp(
          validSession,
          'VLPL_KEKEKEKE',
          playlistTitle: 'Kekekeke',
        );

        expect(result.tracks.length, 423);
        expect(result.isComplete, isTrue);
        expect(result.tracks.first.id, 'ytm_vid_001');
        expect(result.tracks.last.id, 'ytm_vid_423');
        expect(result.tracks.any((s) => s.id.contains('sugg_')), isFalse);
        expect(result.tracks.any((s) => s.id.contains('rel_')), isFalse);
        expect(result.setVideoIds['vid_001'], 'SET_001');
        expect(result.setVideoIds['vid_423'], 'SET_423');

        // Footer trap token was never followed.
        expect(
          requestedBodies.any(
            (b) => b['continuation'] == 'tok_suggestions_footer_trap',
          ),
          isFalse,
        );
        expect(requestedBodies.length, 5);

        // Continuation requests use clean POST body without legacy ctoken/type query params.
        for (var i = 1; i < requestedQueries.length; i++) {
          expect(requestedQueries[i].containsKey('ctoken'), isFalse);
          expect(requestedQueries[i].containsKey('continuation'), isFalse);
          expect(requestedQueries[i].containsKey('type'), isFalse);
        }
      },
    );

    test(
      'sectionListContinuation returns empty tracks/token, primary musicShelfRenderer ignores 2nd shelf, and HomeFeed extractContinuationToken remains intact',
      () {
        final footerResponse = {
          'continuationContents': {
            'sectionListContinuation': {
              'contents': [
                {
                  'musicShelfRenderer': {
                    'contents': [
                      _responsiveTrack('sugg_a', 'Suggested A'),
                      _responsiveTrack('sugg_b', 'Suggested B'),
                    ],
                  },
                },
                {
                  'musicCarouselShelfRenderer': {
                    'contents': [
                      {
                        'musicTwoRowItemRenderer': {
                          'title': {
                            'runs': [
                              {'text': 'Related'},
                            ],
                          },
                          'navigationEndpoint': {
                            'watchEndpoint': {'videoId': 'rel_1'},
                          },
                        },
                      },
                    ],
                  },
                },
              ],
              'continuations': [
                {
                  'nextContinuationData': {'continuation': 'footer_next'},
                },
              ],
            },
          },
        };

        final footerPage =
            YouTubeInnerTubeService.parsePlaylistTracksPage(footerResponse);
        expect(footerPage.tracks, isEmpty);
        expect(footerPage.continuationToken, isNull);

        // Album / Liked Songs layout with primary musicShelfRenderer + 2nd Suggestions shelf.
        final albumResponse = {
          'contents': {
            'singleColumnBrowseResultsRenderer': {
              'tabs': [
                {
                  'tabRenderer': {
                    'content': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicShelfRenderer': {
                              'contents': [
                                _responsiveTrack('alb_1', 'Album Track 1'),
                                _responsiveTrack('alb_2', 'Album Track 2'),
                              ],
                              'continuations': [
                                {
                                  'nextContinuationData': {
                                    'continuation': 'local_shelf_tok',
                                  },
                                },
                              ],
                            },
                          },
                          {
                            'musicShelfRenderer': {
                              'contents': [
                                _responsiveTrack('sugg_2nd', 'Leak Candidate'),
                              ],
                            },
                          },
                        ],
                        'continuations': [
                          {
                            'nextContinuationData': {
                              'continuation': 'outer_section_trap',
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              ],
            },
          },
        };

        final albumPage =
            YouTubeInnerTubeService.parsePlaylistTracksPage(albumResponse);
        expect(
          albumPage.tracks.map((s) => s.id).toList(),
          ['ytm_alb_1', 'ytm_alb_2'],
        );
        expect(albumPage.continuationToken, 'local_shelf_tok');

        // HomeFeed still relies on untouched extractContinuationToken.
        final homePage = YouTubeInnerTubeService.parseHomeFeedPage({
          'contents': {
            'singleColumnBrowseResultsRenderer': {
              'tabs': [
                {
                  'tabRenderer': {
                    'content': {
                      'sectionListRenderer': {
                        'contents': const [],
                        'continuations': [
                          {
                            'nextContinuationData': {
                              'continuation': 'home_feed_cont_token',
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              ],
            },
          },
        });
        expect(homePage.continuationToken, 'home_feed_cont_token');
      },
    );
  });

  group('Item 1B — Low G RD* Mix /next fallback & thumbnail fallback', () {
    test(
      'falls back to /youtubei/v1/next for RD* mixes when /browse yields 0 tracks and caps radio pages at 2',
      () async {
        final nextCalls = <Map<String, dynamic>>[];

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (req.url.path.endsWith('/browse')) {
              return _jsonResponse({
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'secondaryContents': {
                      'sectionListRenderer': {'contents': const []},
                    },
                  },
                },
              });
            }
            if (req.url.path.endsWith('/next')) {
              nextCalls.add(body);
              if (body['playlistId'] == 'RDAMPL_LOW_G') {
                return _jsonResponse({
                  'contents': {
                    'singleColumnMusicWatchNextResultsRenderer': {
                      'tabbedRenderer': {
                        'watchNextTabbedResultsRenderer': {
                          'tabs': [
                            {
                              'tabRenderer': {
                                'content': {
                                  'musicQueueRenderer': {
                                    'content': {
                                      'playlistPanelRenderer': {
                                        'contents': [
                                          for (var i = 1; i <= 30; i++)
                                            _panelVideo(
                                              'lowg_$i',
                                              'Low G Track $i',
                                              wrapped: i.isEven,
                                            ),
                                        ],
                                        'continuations': [
                                          {
                                            'nextRadioContinuationData': {
                                              'continuation': 'radio_p2',
                                            },
                                          },
                                        ],
                                      },
                                    },
                                  },
                                },
                              },
                            },
                          ],
                        },
                      },
                    },
                  },
                });
              }
              if (body['continuation'] == 'radio_p2') {
                return _jsonResponse({
                  'continuationContents': {
                    'playlistPanelContinuation': {
                      'contents': [
                        for (var i = 31; i <= 49; i++)
                          _panelVideo('lowg_$i', 'Low G Track $i'),
                      ],
                      // Infinite radio continuation token that MUST NOT be fetched (cap = 2)!
                      'continuations': [
                        {
                          'nextRadioContinuationData': {
                            'continuation': 'radio_p3_infinite',
                          },
                        },
                      ],
                    },
                  },
                });
              }
              fail('Radio loop exceeded maxRadioPages=2: $body');
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(innerTube.close);

        // 1. fetchPlaylistTracksWithStamp (signed-in)
        final stamped = await innerTube.fetchPlaylistTracksWithStamp(
          validSession,
          'VLRDAMPL_LOW_G',
          playlistTitle: 'Low G',
        );
        expect(stamped.tracks.length, 49);
        expect(stamped.isComplete, isTrue);
        expect(stamped.tracks.first.album, 'Low G');
        expect(nextCalls.length, 2);
        expect(nextCalls[0]['playlistId'], 'RDAMPL_LOW_G');
        expect(nextCalls[0]['enablePersistentPlaylistPanel'], isTrue);
        expect(nextCalls[0]['isAudioOnly'], isTrue);
        expect(nextCalls[1]['continuation'], 'radio_p2');

        // 2. getPublicPlaylistTracks (anonymous _postPublic path)
        nextCalls.clear();
        final publicMix = await innerTube.getPublicPlaylistTracks(
          'RDAMPL_LOW_G',
          playlistTitle: 'Low G',
        );
        expect(publicMix.length, 49);
        expect(nextCalls.length, 2);

        // 3. getPlaylistTracks (authenticated paginated helper)
        nextCalls.clear();
        final authMix = await innerTube.getPlaylistTracks(
          validSession,
          'VLRDAMPL_LOW_G',
          playlistTitle: 'Low G',
        );
        expect(authMix.length, 49);
        expect(nextCalls.length, 2);
      },
    );

    test(
      'triggers /next fallback when non-RD /browse payload contains watchPlaylistEndpoint.playlistId',
      () async {
        String? capturedNextPlaylistId;
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (req.url.path.endsWith('/browse')) {
              return _jsonResponse({
                'header': {
                  'musicResponsiveHeaderRenderer': {
                    'buttons': [
                      {
                        'musicPlayButtonRenderer': {
                          'playNavigationEndpoint': {
                            'watchPlaylistEndpoint': {
                              'playlistId': 'RDEM_WATCH_MIX',
                            },
                          },
                        },
                      },
                    ],
                  },
                },
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'secondaryContents': {
                      'sectionListRenderer': {'contents': const []},
                    },
                  },
                },
              });
            }
            if (req.url.path.endsWith('/next')) {
              capturedNextPlaylistId = body['playlistId'] as String?;
              return _jsonResponse({
                'contents': {
                  'playlistPanelRenderer': {
                    'contents': [
                      _panelVideo('mix_1', 'Mix Song 1'),
                      _panelVideo('mix_2', 'Mix Song 2'),
                    ],
                  },
                },
              });
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(innerTube.close);

        final res = await innerTube.fetchPlaylistTracksWithStamp(
          null,
          'VLPL_MIX_WRAPPER',
        );
        expect(capturedNextPlaylistId, 'RDEM_WATCH_MIX');
        expect(res.tracks.map((s) => s.id).toList(), ['ytm_mix_1', 'ytm_mix_2']);
      },
    );

    test(
      'parsePlaylistsFromBrowse extracts thumbnail from musicAnimatedThumbnailRenderer and direct thumbnail fallback',
      () {
        final playlists = YouTubeInnerTubeService.parsePlaylistsFromBrowse({
          'contents': {
            'items': [
              {
                'musicTwoRowItemRenderer': {
                  'title': {
                    'runs': [
                      {'text': 'Low G'},
                    ],
                  },
                  'subtitle': {
                    'runs': [
                      {'text': 'Wxrdie, Low G, and more'},
                    ],
                  },
                  'navigationEndpoint': {
                    'browseEndpoint': {'browseId': 'VLRDAMPL_LOWG'},
                  },
                  'thumbnailRenderer': {
                    'musicAnimatedThumbnailRenderer': {
                      'backupRenderer': {
                        'musicThumbnailRenderer': {
                          'thumbnail': {
                            'thumbnails': [
                              {'url': 'https://lh3.googleusercontent.com/lowg_backup'},
                            ],
                          },
                        },
                      },
                    },
                  },
                },
              },
              {
                'musicTwoRowItemRenderer': {
                  'title': {
                    'runs': [
                      {'text': 'Direct Thumb Mix'},
                    ],
                  },
                  'navigationEndpoint': {
                    'browseEndpoint': {'browseId': 'VLPL_DIRECT'},
                  },
                  'thumbnail': {
                    'thumbnails': [
                      {'url': 'https://lh3.googleusercontent.com/direct_thumb'},
                    ],
                  },
                },
              },
            ],
          },
        });

        expect(playlists.length, 2);
        expect(
          playlists[0].thumbnailUrl,
          'https://lh3.googleusercontent.com/lowg_backup',
        );
        expect(playlists[0].isEditable, isFalse);
        expect(
          playlists[1].thumbnailUrl,
          'https://lh3.googleusercontent.com/direct_thumb',
        );
      },
    );
  });

  group('Item 1C — PlaylistStampCache v2, isComplete, forceRefresh & multi-page getLikedSongs', () {
    test(
      'computePlaylistStamp uses v2 prefix, rejects incomplete/truncated stamp cache, and forceRefresh bypasses stamp cache',
      () async {
        final v2Stamp = YouTubeInnerTubeService.computePlaylistStamp(
          songCountText: '200 songs',
          trackKeys: const ['k1', 'k2'],
          pageItemCount: 2,
        );
        expect(v2Stamp, isNotEmpty);
        expect(
          v2Stamp,
          isNot(
            equals(
              YouTubeInnerTubeService.computePlaylistStamp(
                songCountText: '200 songs',
                trackKeys: const ['k1', 'k3'],
                pageItemCount: 2,
              ),
            ),
          ),
        );

        var page1Calls = 0;
        var page2Calls = 0;
        var page2TrackId = 'vid_p2_v1';

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (body['browseId'] == 'VLPL_CACHE_TEST') {
              page1Calls++;
              return _jsonResponse({
                'header': {
                  'musicResponsiveHeaderRenderer': {
                    'secondSubtitle': {
                      'runs': [
                        {'text': '2 songs'},
                      ],
                    },
                  },
                },
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'secondaryContents': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicPlaylistShelfRenderer': {
                              'contents': [
                                _responsiveTrack(
                                  'vid_p1',
                                  'Page 1 Song',
                                  setVideoId: 'SET_1',
                                ),
                                _continuationItem('tok_cache_p2'),
                              ],
                            },
                          },
                        ],
                      },
                    },
                  },
                },
              });
            }
            if (body['continuation'] == 'tok_cache_p2') {
              page2Calls++;
              return _jsonResponse({
                'onResponseReceivedActions': [
                  {
                    'appendContinuationItemsAction': {
                      'continuationItems': [
                        _responsiveTrack(
                          page2TrackId,
                          'Page 2 Song',
                          setVideoId: 'SET_2',
                        ),
                      ],
                    },
                  },
                ],
              });
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(innerTube.close);

        // Truncated fetch (maxPages: 1) sets isComplete = false.
        final truncated = await innerTube.fetchPlaylistTracksWithStamp(
          validSession,
          'VLPL_CACHE_TEST',
          maxPages: 1,
        );
        expect(truncated.tracks.length, 1);
        expect(truncated.isComplete, isFalse);

        // Passing truncated cachedTracks (length == page1.tracks.length while continuationToken != null)
        // MUST reject the stamp cache hit and paginate page 2!
        final recovered = await innerTube.fetchPlaylistTracksWithStamp(
          validSession,
          'VLPL_CACHE_TEST',
          cachedStamp: truncated.stamp,
          cachedTracks: truncated.tracks,
          cachedIsComplete: true,
        );
        expect(recovered.stampMatched, isFalse);
        expect(recovered.isComplete, isTrue);
        expect(recovered.tracks.length, 2);

        // Now verify YouTubeBackend.getPublicOrAuthPlaylistTracks forceRefresh bypasses stamp cache.
        page1Calls = 0;
        page2Calls = 0;
        final authSvc = YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        );
        await authSvc.saveSession(validSession);
        final musicSvc = YouTubeMusicService.forTesting();
        addTearDown(musicSvc.dispose);
        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );

        final first = await backend.getPublicOrAuthPlaylistTracks(
          session: validSession,
          browseId: 'VLPL_CACHE_TEST',
        );
        expect(first.map((s) => s.id).toList(), ['ytm_vid_p1', 'ytm_vid_p2_v1']);
        expect(page1Calls, 1);
        expect(page2Calls, 1);

        // Mutate page 2 while page 1 & songCountText stay identical.
        page2TrackId = 'vid_p2_v2';
        final refreshed = await backend.getPublicOrAuthPlaylistTracks(
          session: validSession,
          browseId: 'VLPL_CACHE_TEST',
          forceRefresh: true,
        );
        expect(
          refreshed.map((s) => s.id).toList(),
          ['ytm_vid_p1', 'ytm_vid_p2_v2'],
        );
        expect(page1Calls, 2);
        expect(page2Calls, 2);
      },
    );

    test(
      'getLikedSongs paginates across multiple shelf-scoped pages, falls back to VLLM, and breaks on consecutiveZeroNewTracks >= 2',
      () async {
        final browseIds = <String>[];
        var emptyZeroCalls = 0;

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final browseId = body['browseId'] as String?;
            if (browseId != null) browseIds.add(browseId);

            if (browseId == 'FEmusic_liked_videos') {
              // Empty primary triggers VLLM fallback cleanly.
              return _jsonResponse({
                'contents': {
                  'singleColumnBrowseResultsRenderer': {
                    'tabs': [
                      {
                        'tabRenderer': {
                          'content': {
                            'sectionListRenderer': {'contents': const []},
                          },
                        },
                      },
                    ],
                  },
                },
              });
            }
            if (browseId == 'VLLM') {
              return _jsonResponse({
                'contents': {
                  'singleColumnBrowseResultsRenderer': {
                    'tabs': [
                      {
                        'tabRenderer': {
                          'content': {
                            'sectionListRenderer': {
                              'contents': [
                                {
                                  'musicPlaylistShelfRenderer': {
                                    'contents': [
                                      for (var i = 1; i <= 100; i++)
                                        _responsiveTrack('lk_$i', 'Liked $i'),
                                      _continuationItem('lk_tok_2'),
                                    ],
                                  },
                                },
                              ],
                              'continuations': [
                                {
                                  'nextContinuationData': {
                                    'continuation': 'lk_footer_trap',
                                  },
                                },
                              ],
                            },
                          },
                        },
                      },
                    ],
                  },
                },
              });
            }
            if (body['continuation'] == 'lk_tok_2') {
              return _jsonResponse({
                'onResponseReceivedActions': [
                  {
                    'appendContinuationItemsAction': {
                      'continuationItems': [
                        for (var i = 101; i <= 150; i++)
                          _responsiveTrack('lk_$i', 'Liked $i'),
                        _continuationItem('lk_zero_1'),
                      ],
                    },
                  },
                ],
              });
            }
            // Consecutive pages yielding 0 new tracks must stop at 2!
            if (body['continuation'] == 'lk_zero_1') {
              emptyZeroCalls++;
              return _jsonResponse({
                'onResponseReceivedActions': [
                  {
                    'appendContinuationItemsAction': {
                      'continuationItems': [
                        _responsiveTrack('lk_1', 'Duplicate 1'),
                        _continuationItem('lk_zero_2'),
                      ],
                    },
                  },
                ],
              });
            }
            if (body['continuation'] == 'lk_zero_2') {
              emptyZeroCalls++;
              return _jsonResponse({
                'onResponseReceivedActions': [
                  {
                    'appendContinuationItemsAction': {
                      'continuationItems': [
                        _responsiveTrack('lk_2', 'Duplicate 2'),
                        _continuationItem('lk_zero_3_never_called'),
                      ],
                    },
                  },
                ],
              });
            }
            fail('Unexpected continuation: $body');
          }),
        );
        addTearDown(innerTube.close);

        final liked = await innerTube.getLikedSongs(validSession);
        expect(browseIds, ['FEmusic_liked_videos', 'VLLM']);
        expect(liked.length, 150);
        expect(emptyZeroCalls, 2);
      },
    );
  });

  group('Item 2 — 2-layer Delete Safety Guard, unpin & post-delete cleanup', () {
    test('isProtectedSystemPlaylistId and canDeleteYtmPlaylist enforce strict safety rules', () {
      const protectedIds = [
        '',
        '   ',
        'VL',
        'vl',
        'LM',
        'VLLM',
        'vllm',
        'lm',
        'SE',
        'VLSE',
        'LL',
        'VLLL',
        'WL',
        'VLWL',
        'FEmusic_liked_videos',
        'VLFEmusic_home',
        'RDAMPL_LOWG',
        'VLRDAMPL_LOWG',
        'rdclak5uy_abc',
        'MPREb_12345',
        'VLMPREb_12345',
        'OLAK5uy_abc123',
        'vlolak5uy_abc123',
      ];
      for (final id in protectedIds) {
        expect(
          YouTubeInnerTubeService.isProtectedSystemPlaylistId(id),
          isTrue,
          reason: 'Expected protected: "$id"',
        );
      }

      const allowedIds = [
        'PL1',
        'VLPL_CREATED_99',
        'PLtJCksbabIPyfutcI3Kx9mg6h87p2DXzE',
        'VLPL_USER_OWNED',
      ];
      for (final id in allowedIds) {
        expect(
          YouTubeInnerTubeService.isProtectedSystemPlaylistId(id),
          isFalse,
          reason: 'Expected deletable user playlist ID: "$id"',
        );
      }

      const userOwned = YtmPlaylistInfo(
        id: 'PL_USER_1',
        browseId: 'VLPL_USER_1',
        title: 'My Playlist',
        subtitle: '10 tracks',
        isEditable: true,
      );
      const readOnly = YtmPlaylistInfo(
        id: 'PL_OTHER_1',
        browseId: 'VLPL_OTHER_1',
        title: 'Saved Playlist',
        subtitle: '10 tracks',
        isEditable: false,
      );
      const likedMusic = YtmPlaylistInfo(
        id: 'LM',
        browseId: 'VLLM',
        title: 'Liked Music',
        subtitle: 'Auto playlist',
        isEditable: true, // Even if misflagged editable, guard blocks it!
      );
      const lowGMix = YtmPlaylistInfo(
        id: 'RDAMPL_LOWG',
        browseId: 'VLRDAMPL_LOWG',
        title: 'Low G',
        subtitle: 'Mix',
        isEditable: true,
      );

      expect(
        YouTubeInnerTubeService.canDeleteYtmPlaylist(userOwned, validSession),
        isTrue,
      );
      expect(
        YouTubeInnerTubeService.canDeleteYtmPlaylist(userOwned, null),
        isFalse,
      );
      expect(
        YouTubeInnerTubeService.canDeleteYtmPlaylist(
          userOwned,
          const YouTubeAccountSession(cookie: ''),
        ),
        isFalse,
      );
      expect(
        YouTubeInnerTubeService.canDeleteYtmPlaylist(readOnly, validSession),
        isFalse,
      );
      expect(
        YouTubeInnerTubeService.canDeleteYtmPlaylist(likedMusic, validSession),
        isFalse,
      );
      expect(
        YouTubeInnerTubeService.canDeleteYtmPlaylist(lowGMix, validSession),
        isFalse,
      );
    });

    test('deletePlaylist rejects protected system IDs before making any HTTP request', () async {
      var httpCallCount = 0;
      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          httpCallCount++;
          return _jsonResponse({'status': 'STATUS_SUCCEEDED'});
        }),
      );
      addTearDown(innerTube.close);

      for (final id in const [
        '',
        'VL',
        'LM',
        'VLLM',
        'SE',
        'VLSE',
        'LL',
        'WL',
        'FEmusic_liked_videos',
        'RDAMPL_LOWG',
        'VLRD_MIX',
        'MPREb_123',
        'OLAK5uy_999',
      ]) {
        await expectLater(
          innerTube.deletePlaylist(validSession, id),
          throwsA(isA<YouTubeInnerTubeException>()),
          reason: 'deletePlaylist must reject "$id"',
        );
      }
      expect(httpCallCount, 0);

      // Regular user playlists still succeed cleanly.
      await innerTube.deletePlaylist(validSession, 'VLPL_CREATED_99');
      await innerTube.deletePlaylist(validSession, 'PL1');
      expect(httpCallCount, 2);
    });

    test('PinnedPlaylistIdsNotifier.unpin removes pinned ID and no-ops safely when unpinned', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(pinnedPlaylistIdsProvider.notifier);
      await notifier.togglePin(PinnedPlaylistIdsNotifier.ytmKey('PL_KEEP'));
      await notifier.togglePin(PinnedPlaylistIdsNotifier.ytmKey('PL_DEL'));
      expect(
        await container.read(pinnedPlaylistIdsProvider.future),
        ['ytm:PL_KEEP', 'ytm:PL_DEL'],
      );

      // No-op for unknown ID.
      await notifier.unpin('ytm:PL_NOT_PINNED');
      expect(
        await container.read(pinnedPlaylistIdsProvider.future),
        ['ytm:PL_KEEP', 'ytm:PL_DEL'],
      );

      // Removes target ID and persists.
      await notifier.unpin(PinnedPlaylistIdsNotifier.ytmKey('PL_DEL'));
      expect(
        await container.read(pinnedPlaylistIdsProvider.future),
        ['ytm:PL_KEEP'],
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getStringList(PinnedPlaylistIdsNotifier.storageKey),
        ['ytm:PL_KEEP'],
      );
    });

    test(
      'YtmLibraryActions.deleteYtmPlaylist deletes on YTM, cleans SpotifySyncStore + pins, and invalidates providers',
      () async {
        final deleteBodies = <Map<String, dynamic>>[];
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (req.url.path.endsWith('/playlist/delete')) {
              deleteBodies.add(body);
              return _jsonResponse({'status': 'STATUS_SUCCEEDED'});
            }
            return _jsonResponse({});
          }),
        );
        addTearDown(innerTube.close);

        final authSvc = YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        );
        await authSvc.saveSession(validSession);
        final musicSvc = YouTubeMusicService.forTesting();
        addTearDown(musicSvc.dispose);
        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );

        final container = ProviderContainer(
          overrides: [
            youtubeBackendProvider.overrideWithValue(backend),
            ytmAccountProvider.overrideWith(
              () => _SignedInYtmAccountNotifier(validSession),
            ),
          ],
        );
        addTearDown(container.dispose);

        // Wait for session state.
        await container.read(ytmAccountProvider.future);

        // Seed SpotifySyncStore records under both rawId and VL$rawId plus pinned keys.
        final store = container.read(spotifySyncStoreProvider);
        await store.upsert(
          SpotifySyncedPlaylist(
            localPlaylistId: 'PL_CLEAN_1',
            spotifyPlaylistId: 'sp_clean_1',
            canonicalUrl: 'https://open.spotify.com/playlist/0vvXsWCC9xrXsKd4FyS8kM',
            playlistName: 'Synced Raw',
            destination: SpotifyTransferDestination.ytmPrivate,
            lastSyncedAt: DateTime.utc(2027, 1, 1),
          ),
        );
        await store.upsert(
          SpotifySyncedPlaylist(
            localPlaylistId: 'VLPL_CLEAN_1',
            spotifyPlaylistId: 'sp_clean_2',
            canonicalUrl: 'https://open.spotify.com/playlist/0vvXsWCC9xrXsKd4FyS8kM',
            playlistName: 'Synced VL',
            destination: SpotifyTransferDestination.ytmPrivate,
            lastSyncedAt: DateTime.utc(2027, 1, 1),
          ),
        );

        final pinNotifier = container.read(pinnedPlaylistIdsProvider.notifier);
        await pinNotifier.togglePin(PinnedPlaylistIdsNotifier.ytmKey('PL_CLEAN_1'));
        await pinNotifier.togglePin(PinnedPlaylistIdsNotifier.ytmKey('VLPL_CLEAN_1'));
        await pinNotifier.togglePin(PinnedPlaylistIdsNotifier.ytmKey('PL_OTHER'));

        // Warm sync providers before deletion so we can verify invalidation.
        expect(
          await container.read(spotifySyncRecordProvider('PL_CLEAN_1').future),
          isNotNull,
        );
        expect(
          await container.read(spotifySyncRecordProvider('VLPL_CLEAN_1').future),
          isNotNull,
        );

        await container
            .read(ytmLibraryActionsProvider)
            .deleteYtmPlaylist('VLPL_CLEAN_1');

        expect(deleteBodies, hasLength(1));
        expect(deleteBodies.single['playlistId'], 'PL_CLEAN_1');

        // Both sync records removed and providers refreshed.
        expect(await store.getByLocalPlaylistId('PL_CLEAN_1'), isNull);
        expect(await store.getByLocalPlaylistId('VLPL_CLEAN_1'), isNull);
        expect(
          await container.read(spotifySyncRecordProvider('PL_CLEAN_1').future),
          isNull,
        );
        expect(
          await container.read(spotifySyncRecordProvider('VLPL_CLEAN_1').future),
          isNull,
        );
        expect(
          await container.read(spotifySyncedPlaylistsProvider.future),
          isEmpty,
        );

        // Both pin keys removed while unrelated pin preserved.
        expect(
          await container.read(pinnedPlaylistIdsProvider.future),
          ['ytm:PL_OTHER'],
        );
      },
    );
  });
}

class _SignedInYtmAccountNotifier extends YtmAccountNotifier {
  _SignedInYtmAccountNotifier(this._session);
  final YouTubeAccountSession _session;

  @override
  Future<YouTubeAccountSession?> build() async => _session;
}
