import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_song_counterparts.dart';
import 'package:paws_music/models/song.dart';

class _FakeAuthBridge implements YouTubeAuthBridge {
  @override
  Future<void> clearCookies() async {}

  @override
  Future<Map<String, String>?> startWebViewLogin() async => null;
}

http.Response _jsonResponse(Object body, [int statusCode = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    statusCode,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

Song _ytmSong({
  required String videoId,
  required String title,
  required String artist,
  String album = 'YouTube Music',
  int durationMs = 210000,
}) {
  return Song(
    id: 'ytm_$videoId',
    title: title,
    artist: artist,
    album: album,
    albumArtist: artist,
    genre: 'YouTube Music',
    year: 2026,
    trackNumber: 0,
    discNumber: 0,
    duration: durationMs,
    filePath: 'ytm://$videoId',
    fileName: '$videoId.webm',
    format: 'YTM',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: 'https://lh3.googleusercontent.com/$videoId',
    dateAdded: DateTime(2026, 12, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Map<String, dynamic> _responsiveTrack({
  required String videoId,
  required String title,
  required String artist,
  String durationText = '3:30',
  String? setVideoId,
  String? musicVideoType,
  bool typeInOverlay = false,
  int thumbWidth = 120,
  int thumbHeight = 120,
  String? menuMusicVideoType,
}) {
  final watchConfig = musicVideoType != null
      ? {
          'watchEndpointMusicSupportedConfigs': {
            'watchEndpointMusicConfig': {
              'musicVideoType': musicVideoType,
            },
          },
        }
      : const <String, dynamic>{};

  return {
    'musicResponsiveListItemRenderer': {
      'playlistItemData': {
        'videoId': videoId,
        'playlistSetVideoId': ?setVideoId,
      },
      if (musicVideoType != null && !typeInOverlay)
        'navigationEndpoint': {
          'watchEndpoint': {
            'videoId': videoId,
            ...watchConfig,
          },
        },
      if (musicVideoType != null && typeInOverlay)
        'overlay': {
          'musicItemThumbnailOverlayRenderer': {
            'content': {
              'musicPlayButtonRenderer': {
                'playNavigationEndpoint': {
                  'watchEndpoint': {
                    'videoId': videoId,
                    ...watchConfig,
                  },
                },
              },
            },
          },
        },
      'thumbnail': {
        'musicThumbnailRenderer': {
          'thumbnail': {
            'thumbnails': [
              {
                'url': 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
                'width': thumbWidth,
                'height': thumbHeight,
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
                {'text': durationText},
              ],
            },
          },
        },
      ],
      if (menuMusicVideoType != null)
        'menu': {
          'menuRenderer': {
            'items': [
              {
                'menuNavigationItemRenderer': {
                  'navigationEndpoint': {
                    'watchEndpoint': {
                      'videoId': 'other_vid',
                      'watchEndpointMusicSupportedConfigs': {
                        'watchEndpointMusicConfig': {
                          'musicVideoType': menuMusicVideoType,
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
  };
}

void main() {
  group('Part 4A — Music Video detection in InnerTube playlist parser', () {
    test(
      'detects OMV, UGC, and wide 16:9 thumbnails while excluding square ATV tracks',
      () {
        final payload = {
          'contents': {
            'items': [
              _responsiveTrack(
                videoId: 'vid_omv',
                title: 'Blinding Lights (Official Music Video)',
                artist: 'The Weeknd',
                musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
                thumbWidth: 120,
                thumbHeight: 120,
              ),
              _responsiveTrack(
                videoId: 'vid_ugc',
                title: 'Starboy [Official MV]',
                artist: 'The Weeknd',
                musicVideoType: 'MUSIC_VIDEO_TYPE_UGC',
                typeInOverlay: true,
                thumbWidth: 120,
                thumbHeight: 120,
              ),
              _responsiveTrack(
                videoId: 'vid_wide',
                title: 'Save Your Tears (4K)',
                artist: 'The Weeknd',
                thumbWidth: 320,
                thumbHeight: 180,
              ),
              _responsiveTrack(
                videoId: 'vid_atv',
                title: 'After Hours',
                artist: 'The Weeknd',
                musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
                thumbWidth: 120,
                thumbHeight: 120,
                menuMusicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
              ),
              _responsiveTrack(
                videoId: 'vid_plain_sq',
                title: 'In Your Eyes',
                artist: 'The Weeknd',
                thumbWidth: 226,
                thumbHeight: 226,
                menuMusicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
              ),
            ],
          },
        };

        final page = YouTubeInnerTubeService.parsePlaylistTracksPage(payload);
        expect(page.tracks, hasLength(5));
        expect(
          page.musicVideoIds,
          equals({'vid_omv', 'vid_ugc', 'vid_wide'}),
        );
        expect(page.musicVideoTypes['vid_omv'], 'MUSIC_VIDEO_TYPE_OMV');
        expect(page.musicVideoTypes['vid_ugc'], 'MUSIC_VIDEO_TYPE_UGC');
        expect(page.musicVideoTypes['vid_atv'], 'MUSIC_VIDEO_TYPE_ATV');
        expect(page.musicVideoIds.contains('vid_atv'), isFalse);
        expect(page.musicVideoIds.contains('vid_plain_sq'), isFalse);
      },
    );
  });

  group('Part 4A — YouTubeSongCounterpartsService matching engine', () {
    test(
      'strips MV suffixes and matches title + artist + duration <= 15s (boundary inclusive)',
      () {
        final mv = _ytmSong(
          videoId: 'mv_blinding',
          title: 'Blinding Lights (Official Music Video) [4K] ft. Guest',
          artist: 'TheWeekndVEVO',
          durationMs: 215000, // 3:35
        );
        final studio = _ytmSong(
          videoId: 'atv_blinding',
          title: 'Blinding Lights',
          artist: 'The Weeknd',
          album: 'After Hours',
          durationMs: 200000, // 3:20 -> exactly 15s delta (allowed)
        );
        final wrongCandidate = _ytmSong(
          videoId: 'atv_other',
          title: 'Blinding Lights (Remix)',
          artist: 'The Weeknd',
          durationMs: 205000,
        );

        final match = YouTubeSongCounterpartsService.findBestStudioAudioMatch(
          mv,
          [wrongCandidate, studio],
        );
        expect(match, isNotNull);
        expect(match!.id, 'ytm_atv_blinding');
        expect(
          YouTubeSongCounterpartsService.computeMatchScore(mv, studio),
          greaterThan(0.8),
        );
      },
    );

    test('strips (Official Video), (MV), [Official MV], (Lyric Video)', () {
      expect(
        YouTubeSongCounterpartsService.normalizeTitle(
          'Havana (Official Video)',
        ),
        'havana',
      );
      expect(
        YouTubeSongCounterpartsService.normalizeTitle(
          'Dynamite [Official MV] (4K)',
        ),
        'dynamite',
      );
      expect(
        YouTubeSongCounterpartsService.normalizeTitle(
          'Levitating (Lyric Video) (feat. DaBaby)',
        ),
        'levitating',
      );
      expect(
        YouTubeSongCounterpartsService.normalizeTitle('Kill Bill (MV)'),
        'kill bill',
      );
    });

    test('rejects > 15s duration mismatch', () {
      final mv = _ytmSong(
        videoId: 'mv_long_intro',
        title: 'Thriller (Official Video)',
        artist: 'Michael Jackson',
        durationMs: 376000,
      );
      final studio = _ytmSong(
        videoId: 'atv_thriller',
        title: 'Thriller',
        artist: 'Michael Jackson',
        durationMs: 360000, // 16s delta -> rejected
      );

      expect(
        YouTubeSongCounterpartsService.computeMatchScore(mv, studio),
        0.0,
      );
      expect(
        YouTubeSongCounterpartsService.findBestStudioAudioMatch(mv, [studio]),
        isNull,
      );
    });

    test('rejects wrong artist and wrong title', () {
      final mv = _ytmSong(
        videoId: 'mv_1',
        title: 'Hello (Official Music Video)',
        artist: 'Adele',
        durationMs: 295000,
      );
      final wrongArtist = _ytmSong(
        videoId: 'atv_wrong_artist',
        title: 'Hello',
        artist: 'Lionel Richie',
        durationMs: 295000,
      );
      final wrongTitle = _ytmSong(
        videoId: 'atv_wrong_title',
        title: 'Someone Like You',
        artist: 'Adele',
        durationMs: 295000,
      );
      final sameVideoId = _ytmSong(
        videoId: 'mv_1',
        title: 'Hello',
        artist: 'Adele',
        durationMs: 295000,
      );

      expect(
        YouTubeSongCounterpartsService.findBestStudioAudioMatch(
          mv,
          [wrongArtist, wrongTitle, sameVideoId],
        ),
        isNull,
      );
    });
  });

  group('Part 4A — Counterparts resolution, download skip & disk cache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_counterparts_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'skips locallyDownloadedVideoIds and leaves non-MV tracks untouched',
      () async {
        final service = YouTubeSongCounterpartsService(
          cacheDirectoryProvider: () async => tempDir,
        );
        final mvDownloaded = _ytmSong(
          videoId: 'mv_dl',
          title: 'Bad Guy (Official Video)',
          artist: 'Billie Eilish',
          durationMs: 194000,
        );
        final mvOnline = _ytmSong(
          videoId: 'mv_online',
          title: 'Happier Than Ever (Official Music Video)',
          artist: 'Billie Eilish',
          durationMs: 298000,
        );
        final studioOnline = _ytmSong(
          videoId: 'atv_online',
          title: 'Happier Than Ever',
          artist: 'Billie Eilish',
          album: 'Happier Than Ever',
          durationMs: 298000,
        );

        final queries = <String>[];
        final resolved = await service.resolvePlaylistCounterparts(
          playlistId: 'VLLM',
          tracks: [mvDownloaded, mvOnline],
          musicVideoIds: {'mv_dl', 'mv_online'},
          locallyDownloadedVideoIds: {'mv_dl'},
          searchSongs: (q) async {
            queries.add(q);
            return [studioOnline];
          },
        );

        expect(queries, hasLength(1));
        expect(resolved.map((s) => s.id).toList(), [
          'ytm_mv_dl', // preserved because locally downloaded!
          'ytm_atv_online', // swapped to studio counterpart!
        ]);
        expect(
          service.originalVideoIdFor('LM', 'ytm_atv_online'),
          'mv_online',
        );
        expect(service.originalVideoIdFor('LM', 'mv_dl'), isNull);
      },
    );

    test(
      'persists hits and misses to JSON disk cache so second service instance makes 0 searches',
      () async {
        final mvHit = _ytmSong(
          videoId: 'mv_hit',
          title: 'Levitating (Official Music Video)',
          artist: 'Dua Lipa',
          durationMs: 204000,
        );
        final mvMiss = _ytmSong(
          videoId: 'mv_miss',
          title: 'Rare Live Concert Footage (MV)',
          artist: 'Indie Band',
          durationMs: 240000,
        );
        final studioHit = _ytmSong(
          videoId: 'atv_hit',
          title: 'Levitating',
          artist: 'Dua Lipa',
          album: 'Future Nostalgia',
          durationMs: 203000,
        );

        var searchCalls = 0;
        final service1 = YouTubeSongCounterpartsService(
          cacheDirectoryProvider: () async => tempDir,
        );
        final first = await service1.resolvePlaylistCounterparts(
          playlistId: 'PL_CACHE',
          tracks: [mvHit, mvMiss],
          musicVideoIds: {'mv_hit', 'mv_miss'},
          locallyDownloadedVideoIds: const {},
          searchSongs: (q) async {
            searchCalls++;
            if (q.contains('levitating')) return [studioHit];
            return const [];
          },
        );
        expect(searchCalls, 2);
        expect(first.map((s) => s.id).toList(), ['ytm_atv_hit', 'ytm_mv_miss']);

        final cacheFile = File(
          '${tempDir.path}${Platform.pathSeparator}${YouTubeSongCounterpartsService.cacheFileName}',
        );
        expect(await cacheFile.exists(), isTrue);

        // Brand-new service instance reads disk cache -> 0 search calls!
        final service2 = YouTubeSongCounterpartsService(
          cacheDirectoryProvider: () async => tempDir,
        );
        final second = await service2.resolvePlaylistCounterparts(
          playlistId: 'PL_CACHE',
          tracks: [mvHit, mvMiss],
          musicVideoIds: {'mv_hit', 'mv_miss'},
          locallyDownloadedVideoIds: const {},
          searchSongs: (_) async {
            searchCalls++;
            return const [];
          },
        );
        expect(searchCalls, 2);
        expect(second.map((s) => s.id).toList(), ['ytm_atv_hit', 'ytm_mv_miss']);
        expect(
          service2.originalVideoIdFor('PL_CACHE', 'atv_hit'),
          'mv_hit',
        );

        await service2.clearCache();
        expect(await cacheFile.exists(), isFalse);
        expect(service2.cachedEntryCountForTest, 0);
      },
    );
  });

  group('Part 4A — YouTubeBackend integration & reverse mapping', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_backend_cp_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'swaps MV in personal playlist via FILTER_SONG search, hits disk cache on 2nd load, and maps remove/move back to original videoId & setVideoId',
      () async {
        const session = YouTubeAccountSession(
          cookie: 'SAPISID=sapi_cp; SID=sid_cp',
          visitorData: 'VD_CP',
        );

        var searchCalls = 0;
        final searchBodies = <Map<String, dynamic>>[];
        final editPayloads = <Map<String, dynamic>>[];

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (req.url.path.endsWith('/browse')) {
              return _jsonResponse({
                'contents': {
                  'items': [
                    _responsiveTrack(
                      videoId: 'mv_track_1',
                      title: 'As It Was (Official Video)',
                      artist: 'Harry Styles',
                      durationText: '2:47',
                      setVideoId: 'SET_ORIG_1',
                      musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
                      thumbWidth: 320,
                      thumbHeight: 180,
                    ),
                    _responsiveTrack(
                      videoId: 'atv_track_2',
                      title: 'Watermelon Sugar',
                      artist: 'Harry Styles',
                      durationText: '2:54',
                      setVideoId: 'SET_ORIG_2',
                      musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
                      thumbWidth: 120,
                      thumbHeight: 120,
                    ),
                  ],
                },
              });
            }
            if (req.url.path.endsWith('/search')) {
              searchCalls++;
              searchBodies.add(body);
              return _jsonResponse({
                'contents': {
                  'items': [
                    _responsiveTrack(
                      videoId: 'studio_track_1',
                      title: 'As It Was',
                      artist: 'Harry Styles',
                      durationText: '2:47',
                      musicVideoType: 'MUSIC_VIDEO_TYPE_ATV',
                      thumbWidth: 120,
                      thumbHeight: 120,
                    ),
                  ],
                },
              });
            }
            if (req.url.path.endsWith('/browse/edit_playlist')) {
              editPayloads.add(body);
              return _jsonResponse({'status': 'STATUS_SUCCEEDED'});
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(innerTube.close);

        final authSvc = YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        );
        await authSvc.saveSession(session);
        final musicSvc = YouTubeMusicService.forTesting();
        addTearDown(musicSvc.dispose);

        final counterparts1 = YouTubeSongCounterpartsService(
          cacheDirectoryProvider: () async => tempDir,
        );
        final backend1 = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          counterpartsService: counterparts1,
          connectivityChecker: () async => true,
        );

        // 1. Default preferStudioAudio=false preserves raw MV tracks (0 search calls).
        final rawTracks = await backend1.getPublicOrAuthPlaylistTracks(
          session: session,
          browseId: 'VLPL_PERSONAL',
        );
        expect(rawTracks.map((s) => s.id).toList(), [
          'ytm_mv_track_1',
          'ytm_atv_track_2',
        ]);
        expect(searchCalls, 0);

        // 2. preferStudioAudio=true swaps MV to studio song via FILTER_SONG search.
        final swappedTracks = await backend1.getPublicOrAuthPlaylistTracks(
          session: session,
          browseId: 'VLPL_PERSONAL',
          preferStudioAudio: true,
          forceRefresh: true,
        );
        expect(searchCalls, 1);
        expect(
          searchBodies.single['params'],
          'EgWKAQIIAWoMEAMQBBAJEAoQBRAV',
        );
        expect(swappedTracks.map((s) => s.id).toList(), [
          'ytm_studio_track_1',
          'ytm_atv_track_2',
        ]);

        // 3. Reverse mapping: getSetVideoId + moveTrackInPlaylist + removeTrackFromPlaylist
        //    all resolve swapped counterpart ID back to original videoId & setVideoId!
        expect(
          backend1.getSetVideoId('VLPL_PERSONAL', 'ytm_studio_track_1'),
          'SET_ORIG_1',
        );
        expect(
          backend1.getSetVideoId('PL_PERSONAL', 'studio_track_1'),
          'SET_ORIG_1',
        );
        expect(
          backend1.resolveOriginalVideoId('VLPL_PERSONAL', 'ytm_studio_track_1'),
          'mv_track_1',
        );

        await backend1.moveTrackInPlaylist(
          'VLPL_PERSONAL',
          'ytm_studio_track_1',
          'ytm_atv_track_2',
          session: session,
        );
        expect(editPayloads, hasLength(1));
        expect(editPayloads.last['playlistId'], 'PL_PERSONAL');
        expect(editPayloads.last['actions'], [
          {
            'action': 'ACTION_MOVE_VIDEO_BEFORE',
            'setVideoId': 'SET_ORIG_1',
            'movedVideoIdSuccessor': 'SET_ORIG_2',
          },
        ]);

        // Re-fetch after move (which invalidated playlist stamp cache) ->
        // disk cache serves the counterpart with 0 extra search HTTP calls!
        final backend2 = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          counterpartsService: YouTubeSongCounterpartsService(
            cacheDirectoryProvider: () async => tempDir,
          ),
          connectivityChecker: () async => true,
        );
        final swappedAgain = await backend2.getPlaylistTracks(
          session,
          'VLPL_PERSONAL',
          preferStudioAudio: true,
        );
        expect(searchCalls, 1); // 0 extra searches!
        expect(swappedAgain.first.id, 'ytm_studio_track_1');

        await backend2.removeTrackFromPlaylist(
          'VLPL_PERSONAL',
          'ytm_studio_track_1',
          session: session,
        );
        expect(editPayloads, hasLength(2));
        expect(editPayloads.last['playlistId'], 'PL_PERSONAL');
        expect(editPayloads.last['actions'], [
          {
            'action': 'ACTION_REMOVE_VIDEO',
            'removedVideoId': 'mv_track_1',
            'setVideoId': 'SET_ORIG_1',
          },
        ]);
      },
    );

    test(
      'does not swap non-personal public playlists even when preferStudioAudio=true',
      () async {
        var searchCalls = 0;
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/browse')) {
              return _jsonResponse({
                'contents': {
                  'items': [
                    _responsiveTrack(
                      videoId: 'mv_pub_1',
                      title: 'Public Hit (Official Music Video)',
                      artist: 'Pop Star',
                      musicVideoType: 'MUSIC_VIDEO_TYPE_OMV',
                    ),
                  ],
                },
              });
            }
            if (req.url.path.endsWith('/search')) {
              searchCalls++;
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(innerTube.close);

        final musicSvc = YouTubeMusicService.forTesting();
        addTearDown(musicSvc.dispose);
        final backend = YouTubeBackend(
          authService: YouTubeAuthService(
            bridge: _FakeAuthBridge(),
            secureStorage: InMemoryYouTubeSecureStorage(),
          ),
          innerTubeService: innerTube,
          musicService: musicSvc,
          counterpartsService: YouTubeSongCounterpartsService(
            cacheDirectoryProvider: () async => tempDir,
          ),
          connectivityChecker: () async => true,
        );

        final tracks = await backend.getPublicOrAuthPlaylistTracks(
          browseId: 'RDCLAK5uy_public_chart',
          preferStudioAudio: true,
        );
        expect(tracks.map((s) => s.id).toList(), ['ytm_mv_pub_1']);
        expect(searchCalls, 0);
      },
    );
  });
}
