import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/spotify/spotify_public_playlist_service.dart';
import 'package:paws_music/core/services/spotify/spotify_track_matcher.dart';
import 'package:paws_music/core/services/spotify/spotify_transfer_models.dart';
import 'package:paws_music/core/services/spotify/spotify_transfer_service.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/spotify_transfer_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _InMemoryHashCache implements SpotifyHashCache {
  final Map<String, String> _map = {};

  @override
  Future<String?> readHash(String bundleUrl) async => _map[bundleUrl];

  @override
  Future<void> writeHash(String bundleUrl, String sha256Hash) async {
    _map[bundleUrl] = sha256Hash;
  }
}

const _samplePlaylistId = '0vvXsWCC9xrXsKd4FyS8kM';
const _sampleHash =
    '5c94045b048151be305a86df3e5c339309cbe07082e2f7975dbf14b055b06e6b';
const _sampleBundleUrl =
    'https://open.spotifycdn.com/cdn/build/web-player/web-player.8f01dab7.js';

String _buildBootstrapHtml() {
  final cfg = base64Encode(
    utf8.encode(jsonEncode({'clientVersion': '1.3.17.1053.g3871686bc9cc'})),
  );
  return '<html><head>'
      '<script id="appServerConfig" type="text/plain">$cfg</script>'
      '<script src="$_sampleBundleUrl"></script>'
      '</head><body></body></html>';
}

Map<String, dynamic> _pathfinderTrackItem({
  required String id,
  required String title,
  required List<String> artists,
  String album = 'Album Name',
  int durationMs = 200000,
  String? artworkUrl = 'https://i.scdn.co/image/300',
  bool isLocal = false,
}) {
  if (isLocal) {
    return {
      'itemV2': {
        'data': {
          '__typename': 'LocalTrack',
          'uri': 'spotify:local:artist:album:$title:200',
          'name': title,
          'artistName': artists.join(', '),
          'duration': {'totalMilliseconds': durationMs},
        },
      },
    };
  }
  return {
    'itemV2': {
      'data': {
        '__typename': 'Track',
        'uri': 'spotify:track:$id',
        'name': title,
        'artists': {
          'items': [
            for (final a in artists)
              {
                'profile': {'name': a},
              },
          ],
        },
        'albumOfTrack': {
          'name': album,
          'coverArt': {
            'sources': [
              if (artworkUrl != null) {'url': artworkUrl, 'width': 300},
              {'url': 'https://i.scdn.co/image/64', 'width': 64},
            ],
          },
        },
        'trackDuration': {'totalMilliseconds': durationMs},
      },
    },
  };
}

Map<String, dynamic> _pathfinderPlaylistResponse({
  required String name,
  required String owner,
  required int totalCount,
  required List<Map<String, dynamic>> items,
  String coverUrl = 'https://image-cdn-ak.spotifycdn.com/image/cover',
}) {
  return {
    'data': {
      'playlistV2': {
        '__typename': 'Playlist',
        'name': name,
        'ownerV2': {
          'data': {'name': owner},
        },
        'images': {
          'items': [
            {
              'sources': [
                {'url': coverUrl, 'width': null, 'height': null},
              ],
            },
          ],
        },
        'content': {
          'totalCount': totalCount,
          'items': items,
        },
      },
    },
  };
}

http.Response _jsonResponse(Object data, [int statusCode = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(data)),
    statusCode,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );
}

Map<String, dynamic> _ytmSearchResponse(List<Map<String, dynamic>> renderers) {
  return {
    'contents': {
      'tabbedSearchResultsRenderer': {
        'tabs': [
          {
            'tabRenderer': {
              'content': {
                'sectionListRenderer': {
                  'contents': [
                    {
                      'musicShelfRenderer': {
                        'contents': [
                          for (final r in renderers)
                            {'musicResponsiveListItemRenderer': r},
                        ],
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
}

Map<String, dynamic> _ytmResponsiveItem({
  required String videoId,
  required String title,
  required List<String> artists,
  String album = 'Studio Album',
  String duration = '3:20',
  bool isVideo = false,
  String artworkUrl = 'https://lh3.googleusercontent.com/thumb',
}) {
  final videoType = isVideo
      ? YouTubeInnerTubeService.musicVideoTypeOmv
      : YouTubeInnerTubeService.musicVideoTypeAtv;
  final runs = <Map<String, dynamic>>[
    {'text': isVideo ? 'Video' : 'Song'},
    {'text': ' \u2022 '},
  ];
  for (var i = 0; i < artists.length; i++) {
    if (i > 0) runs.add({'text': ', '});
    runs.add({
      'text': artists[i],
      'navigationEndpoint': {
        'browseEndpoint': {'browseId': 'UCartist$i'},
      },
    });
  }
  runs.add({'text': ' \u2022 '});
  runs.add({
    'text': album,
    'navigationEndpoint': {
      'browseEndpoint': {'browseId': 'MPREb_album_$videoId'},
    },
  });
  runs.add({'text': ' \u2022 '});
  runs.add({'text': duration});

  return {
    'playlistItemData': {'videoId': videoId},
    'overlay': {
      'musicItemThumbnailOverlayRenderer': {
        'content': {
          'musicPlayButtonRenderer': {
            'playNavigationEndpoint': {
              'watchEndpoint': {
                'videoId': videoId,
                'watchEndpointMusicSupportedConfigs': {
                  'watchEndpointMusicConfig': {'musicVideoType': videoType},
                },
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
              'url': artworkUrl,
              'width': isVideo ? 320 : 226,
              'height': isVideo ? 180 : 226,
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
          'text': {'runs': runs},
        },
      },
    ],
  };
}

YtmMatchCandidate _candidate({
  required String videoId,
  required String title,
  required List<String> artists,
  String album = 'Album',
  int durationMs = 200000,
  bool isMusicVideo = false,
}) {
  final song = Song(
    id: 'ytm_$videoId',
    title: title,
    artist: artists.join(', '),
    album: album,
    albumArtist: artists.join(', '),
    genre: 'YouTube Music',
    year: 0,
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
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
  return YtmMatchCandidate(
    song: song,
    videoId: videoId,
    title: title,
    artists: artists,
    album: album,
    durationMs: durationMs,
    artworkUrl: song.artworkPath,
    isMusicVideo: isMusicVideo,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SpotifyPublicPlaylistService.parsePlaylistUrl & SSRF guard', () {
    test('accepts all supported public Spotify playlist URLs and URIs', () {
      const validInputs = [
        'https://open.spotify.com/playlist/$_samplePlaylistId',
        'https://open.spotify.com/playlist/$_samplePlaylistId?si=abc123#frag',
        'https://open.spotify.com/playlist/$_samplePlaylistId/',
        'https://www.open.spotify.com/playlist/$_samplePlaylistId',
        'https://m.open.spotify.com/playlist/$_samplePlaylistId',
        'https://play.spotify.com/playlist/$_samplePlaylistId',
        'https://open.spotify.com/intl-vi/playlist/$_samplePlaylistId?si=xyz',
        'https://open.spotify.com/embed/playlist/$_samplePlaylistId',
        'https://open.spotify.com/user/spotify/playlist/$_samplePlaylistId',
        'spotify:playlist:$_samplePlaylistId',
      ];

      for (final input in validInputs) {
        final link = SpotifyPublicPlaylistService.parsePlaylistUrl(input);
        expect(link.playlistId, _samplePlaylistId, reason: 'input: $input');
        expect(
          link.canonicalUrl,
          'https://open.spotify.com/playlist/$_samplePlaylistId',
        );
      }
    });

    test('rejects insecure schemes, private/localhost hosts, and non-Spotify domains', () {
      const invalidInputs = [
        '',
        '   ',
        'http://open.spotify.com/playlist/$_samplePlaylistId',
        'https://127.0.0.1/playlist/$_samplePlaylistId',
        'https://localhost/playlist/$_samplePlaylistId',
        'https://10.0.0.1/playlist/$_samplePlaylistId',
        'https://192.168.1.5/playlist/$_samplePlaylistId',
        'https://[::1]/playlist/$_samplePlaylistId',
        'javascript:alert(1)',
        'file:///etc/passwd',
        'https://evil.example.com/playlist/$_samplePlaylistId',
        'https://open.spotify.com/playlist/shortid',
      ];

      for (final input in invalidInputs) {
        expect(
          () => SpotifyPublicPlaylistService.parsePlaylistUrl(input),
          throwsA(
            isA<SpotifyPublicPlaylistException>().having(
              (e) => e.code,
              'code',
              SpotifyFetchErrorCode.invalidUrl,
            ),
          ),
          reason: 'Should reject as invalidUrl: $input',
        );
      }
    });

    test('rejects non-playlist Spotify resources with unsupportedResource', () {
      const unsupportedInputs = [
        'https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT',
        'https://open.spotify.com/album/4yP0hdKOZPNshxUOjY0cZj',
        'https://open.spotify.com/artist/1Xyo4u8uXC1ZmMpatF05PJ',
        'https://open.spotify.com/collection/tracks',
        'spotify:track:4cOdK2wGLETKBW3PvgPWqT',
      ];

      for (final input in unsupportedInputs) {
        expect(
          () => SpotifyPublicPlaylistService.parsePlaylistUrl(input),
          throwsA(
            isA<SpotifyPublicPlaylistException>().having(
              (e) => e.code,
              'code',
              SpotifyFetchErrorCode.unsupportedResource,
            ),
          ),
          reason: 'Should reject as unsupportedResource: $input',
        );
      }
    });
  });

  group('Spotify TOTP RFC 6238 vector', () {
    test('fallback secret v61 at 1699999980 produces exact 371599', () {
      final code = SpotifyPublicPlaylistService.generateTotp(
        SpotifyPublicPlaylistService.fallbackTotpSecret,
        1699999980,
      );
      expect(code, '371599');
      expect(
        SpotifyPublicPlaylistService.generateTotp(
          SpotifyPublicPlaylistService.fallbackTotpSecret,
          1700000009,
        ),
        '371599',
      );
    });
  });

  group('SpotifyPublicPlaylistService Pathfinder + Pagination + Fallback + Retries', () {
    test('fast preview + 250-track paginated fetch across multiple pages with no sp_dc cookie', () async {
      final all250 = List.generate(
        250,
        (i) => _pathfinderTrackItem(
          id: 'track${i.toString().padLeft(17, '0')}',
          title: 'Track ${i + 1}',
          artists: ['Artist ${i + 1}'],
          album: 'Album ${i + 1}',
          durationMs: 180000 + i * 1000,
        ),
      );

      final pathfinderOffsets = <int>[];
      var tokenCookieHeader = '';

      final mockClient = MockClient((req) async {
        final url = req.url.toString();
        if (url == 'https://open.spotify.com') {
          return http.Response(
            _buildBootstrapHtml(),
            200,
            headers: {
              'set-cookie': 'sp_t=anon-device-uuid-1234; Path=/; Secure',
            },
          );
        }
        if (url.contains('secretDict.json')) {
          return http.Response(
            jsonEncode({'61': SpotifyPublicPlaylistService.fallbackTotpSecret}),
            200,
          );
        }
        if (url.contains('/api/server-time')) {
          return http.Response(jsonEncode({'serverTime': 1699999980}), 200);
        }
        if (url == _sampleBundleUrl) {
          return http.Response(
            'var x = ["fetchPlaylist","query","$_sampleHash"];',
            200,
          );
        }
        if (url.startsWith('https://open.spotify.com/api/token')) {
          tokenCookieHeader = req.headers['Cookie'] ?? '';
          expect(req.url.queryParameters['totp'], '371599');
          return http.Response(
            jsonEncode({
              'accessToken': 'anon_access_token',
              'clientId': 'anon_client_id',
              'accessTokenExpirationTimestampMs':
                  DateTime(2026, 12, 31, 12).millisecondsSinceEpoch,
              'isAnonymous': true,
            }),
            200,
          );
        }
        if (url == 'https://clienttoken.spotify.com/v1/clienttoken') {
          return http.Response(
            jsonEncode({
              'response_type': 'RESPONSE_GRANTED_TOKEN_RESPONSE',
              'granted_token': {'token': 'granted_client_token'},
            }),
            200,
          );
        }
        if (url.startsWith('https://api-partner.spotify.com/pathfinder/v1/query')) {
          final vars = jsonDecode(req.url.queryParameters['variables']!)
              as Map<String, dynamic>;
          final offset = (vars['offset'] as num).toInt();
          final limit = (vars['limit'] as num).toInt();
          pathfinderOffsets.add(offset);
          final end = (offset + limit).clamp(0, all250.length);
          final slice = offset < all250.length
              ? all250.sublist(offset, end)
              : <Map<String, dynamic>>[];
          return http.Response(
            jsonEncode(
              _pathfinderPlaylistResponse(
                name: 'Mega 250 Mix',
                owner: 'Curator',
                totalCount: 250,
                items: slice,
              ),
            ),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final service = SpotifyPublicPlaylistService(
        client: mockClient,
        nowFn: () => DateTime(2026, 12, 31, 10),
        delayFn: (_) async {},
        hashCache: _InMemoryHashCache(),
      );

      final preview = await service.fetchPreview(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
      );
      expect(preview.name, 'Mega 250 Mix');
      expect(preview.owner, 'Curator');
      expect(preview.totalCount, 250);
      expect(preview.tracks.length, 1);
      expect(preview.usedEmbedFallback, isFalse);
      expect(tokenCookieHeader, 'sp_t=anon-device-uuid-1234');
      expect(tokenCookieHeader.contains('sp_dc'), isFalse);

      pathfinderOffsets.clear();
      final progressUpdates = <(int, int)>[];
      final full = await service.fetchFullPlaylist(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
        pageSize: 100,
        maxConcurrency: 3,
        onProgress: (fetched, total) => progressUpdates.add((fetched, total)),
      );

      expect(full.tracks.length, 250);
      expect(full.totalCount, 250);
      expect(full.usedEmbedFallback, isFalse);
      expect(pathfinderOffsets..sort(), [0, 100, 200]);
      expect(full.tracks.first.title, 'Track 1');
      expect(full.tracks.last.title, 'Track 250');
      expect(full.tracks[100].title, 'Track 101');
      expect(progressUpdates.last, (250, 250));
    });

    test('falls back to embed __NEXT_DATA__ only when Pathfinder fails', () async {
      final embedJson = {
        'props': {
          'pageProps': {
            'state': {
              'data': {
                'entity': {
                  'name': 'Embed Mix',
                  'subtitle': 'Spotify',
                  'coverArt': {
                    'sources': [
                      {'url': 'https://img/embed.jpg', 'width': 300},
                    ],
                  },
                  'trackList': [
                    {
                      'uri': 'spotify:track:1111111111111111111111',
                      'title': 'Fallback Song',
                      'subtitle': 'Artist A,\u00A0Artist B',
                      'duration': 210000,
                    },
                  ],
                },
              },
            },
          },
        },
      };

      final mockClient = MockClient((req) async {
        final url = req.url.toString();
        if (url == 'https://open.spotify.com') {
          return http.Response('Service Unavailable', 503);
        }
        if (url == 'https://open.spotify.com/embed/playlist/$_samplePlaylistId') {
          return http.Response.bytes(
            utf8.encode(
              '<html><script id="__NEXT_DATA__">${jsonEncode(embedJson)}</script></html>',
            ),
            200,
            headers: {'content-type': 'text/html; charset=utf-8'},
          );
        }
        return http.Response('Unexpected $url', 500);
      });

      final service = SpotifyPublicPlaylistService(
        client: mockClient,
        delayFn: (_) async {},
        hashCache: _InMemoryHashCache(),
      );

      final result = await service.fetchFullPlaylist(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
      );
      expect(result.usedEmbedFallback, isTrue);
      expect(result.name, 'Embed Mix');
      expect(result.tracks.length, 1);
      expect(result.tracks.first.artists, ['Artist A', 'Artist B']);
    });

    test('detects NotFound / private playlist without falling back to embed', () async {
      var embedCalled = false;
      final mockClient = MockClient((req) async {
        final url = req.url.toString();
        if (url == 'https://open.spotify.com') {
          return http.Response(
            _buildBootstrapHtml(),
            200,
            headers: {'set-cookie': 'sp_t=dev1; Path=/'},
          );
        }
        if (url.contains('secretDict.json')) {
          return http.Response('{}', 500);
        }
        if (url.contains('/api/server-time')) {
          return http.Response(jsonEncode({'serverTime': 1699999980}), 200);
        }
        if (url == _sampleBundleUrl) {
          return http.Response(
            '"fetchPlaylist","query","$_sampleHash"',
            200,
          );
        }
        if (url.startsWith('https://open.spotify.com/api/token')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'tok',
              'clientId': 'cid',
              'accessTokenExpirationTimestampMs':
                  DateTime(2026, 12, 31, 12).millisecondsSinceEpoch,
            }),
            200,
          );
        }
        if (url == 'https://clienttoken.spotify.com/v1/clienttoken') {
          return http.Response(
            jsonEncode({
              'response_type': 'RESPONSE_GRANTED_TOKEN_RESPONSE',
              'granted_token': {'token': 'ctok'},
            }),
            200,
          );
        }
        if (url.startsWith('https://api-partner.spotify.com/pathfinder/v1/query')) {
          return http.Response(
            jsonEncode({
              'data': {
                'playlistV2': {
                  '__typename': 'NotFound',
                  'message': 'Object not found',
                },
              },
            }),
            200,
          );
        }
        if (url.contains('/embed/playlist/')) {
          embedCalled = true;
        }
        return http.Response('404', 404);
      });

      final service = SpotifyPublicPlaylistService(
        client: mockClient,
        nowFn: () => DateTime(2026, 12, 31, 10),
        delayFn: (_) async {},
        hashCache: _InMemoryHashCache(),
      );

      await expectLater(
        service.fetchPreview('https://open.spotify.com/playlist/$_samplePlaylistId'),
        throwsA(
          isA<SpotifyPublicPlaylistException>().having(
            (e) => e.code,
            'code',
            SpotifyFetchErrorCode.privateOrNotFound,
          ),
        ),
      );
      expect(embedCalled, isFalse);
    });

    test('retries HTTP 429 honoring Retry-After header', () async {
      var pathfinderAttempts = 0;
      final recordedDelays = <Duration>[];

      final mockClient = MockClient((req) async {
        final url = req.url.toString();
        if (url == 'https://open.spotify.com') {
          return http.Response(
            _buildBootstrapHtml(),
            200,
            headers: {'set-cookie': 'sp_t=dev1; Path=/'},
          );
        }
        if (url.contains('secretDict.json')) {
          return http.Response(
            jsonEncode({'61': SpotifyPublicPlaylistService.fallbackTotpSecret}),
            200,
          );
        }
        if (url.contains('/api/server-time')) {
          return http.Response(jsonEncode({'serverTime': 1699999980}), 200);
        }
        if (url == _sampleBundleUrl) {
          return http.Response('"fetchPlaylist","query","$_sampleHash"', 200);
        }
        if (url.startsWith('https://open.spotify.com/api/token')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'tok',
              'clientId': 'cid',
              'accessTokenExpirationTimestampMs':
                  DateTime(2026, 12, 31, 12).millisecondsSinceEpoch,
            }),
            200,
          );
        }
        if (url == 'https://clienttoken.spotify.com/v1/clienttoken') {
          return http.Response(
            jsonEncode({
              'response_type': 'RESPONSE_GRANTED_TOKEN_RESPONSE',
              'granted_token': {'token': 'ctok'},
            }),
            200,
          );
        }
        if (url.startsWith('https://api-partner.spotify.com/pathfinder/v1/query')) {
          pathfinderAttempts++;
          if (pathfinderAttempts == 1) {
            return http.Response(
              'Too Many Requests',
              429,
              headers: {'retry-after': '2'},
            );
          }
          return http.Response(
            jsonEncode(
              _pathfinderPlaylistResponse(
                name: 'Recovered Playlist',
                owner: 'Tester',
                totalCount: 1,
                items: [
                  _pathfinderTrackItem(
                    id: '1111111111111111111111',
                    title: 'Song One',
                    artists: ['Singer'],
                  ),
                ],
              ),
            ),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final service = SpotifyPublicPlaylistService(
        client: mockClient,
        nowFn: () => DateTime(2026, 12, 31, 10),
        delayFn: (d) async => recordedDelays.add(d),
        hashCache: _InMemoryHashCache(),
      );

      final preview = await service.fetchPreview(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
      );
      expect(preview.name, 'Recovered Playlist');
      expect(pathfinderAttempts, 2);
      expect(recordedDelays, [const Duration(seconds: 2)]);
    });
  });

  group('SpotifyTrackMatcher scoring, variant guard, and deduplication', () {
    test('exact match with Vietnamese diacritics, feat., and small duration delta -> matched', () {
      const spTrack = SpotifyTrack(
        spotifyId: 'sp_vn_1',
        uri: 'spotify:track:sp_vn_1',
        title: 'Chúng Ta Của Hiện Tại (feat. Hải Tú)',
        artists: ['Sơn Tùng M-TP'],
        durationMs: 301000,
      );

      final hits = [
        _candidate(
          videoId: 'vid_vn_song',
          title: 'Chung Ta Cua Hien Tai',
          artists: ['Son Tung M-TP'],
          durationMs: 303000,
          isMusicVideo: false,
        ),
        _candidate(
          videoId: 'vid_vn_mv',
          title: 'Chúng Ta Của Hiện Tại (Official MV)',
          artists: ['Sơn Tùng M-TP'],
          durationMs: 301000,
          isMusicVideo: true,
        ),
      ];

      final outcome = SpotifyTrackMatcher.rankAndClassify(spTrack, hits);
      expect(outcome.status, SpotifyMatchStatus.matched);
      expect(outcome.selectedCandidateIndex, 0);
      expect(outcome.candidates.first.videoId, 'vid_vn_song');
      expect(outcome.candidates.first.isMusicVideo, isFalse);
    });

    test('lofi / remix / live / cover / karaoke / speed up mismatch -> needsReview', () {
      const spTrack = SpotifyTrack(
        spotifyId: 'sp_orig',
        uri: 'spotify:track:sp_orig',
        title: 'Blinding Lights',
        artists: ['The Weeknd'],
        durationMs: 200000,
      );

      const variantTitles = [
        'Blinding Lights (Lofi Remix)',
        'Blinding Lights (Live at SoFi)',
        'Blinding Lights (Acoustic Cover)',
        'Blinding Lights (Karaoke Version)',
        'Blinding Lights (Sped Up)',
        'Blinding Lights (Speed Up)',
        'Blinding Lights (Slowed + Reverb)',
      ];

      for (final ytTitle in variantTitles) {
        final outcome = SpotifyTrackMatcher.rankAndClassify(
          spTrack,
          [
            _candidate(
              videoId: 'vid_${ytTitle.hashCode}',
              title: ytTitle,
              artists: ['The Weeknd'],
              durationMs: 200000,
              isMusicVideo: false,
            ),
          ],
        );
        expect(
          outcome.status,
          SpotifyMatchStatus.needsReview,
          reason: 'Variant "$ytTitle" must trigger needsReview',
        );
      }
    });

    test('wrong artist -> needsReview; empty hits -> notFound', () {
      const spTrack = SpotifyTrack(
        spotifyId: 'sp_1',
        uri: 'spotify:track:sp_1',
        title: 'Yellow',
        artists: ['Coldplay'],
        durationMs: 266000,
      );

      final wrongArtist = SpotifyTrackMatcher.rankAndClassify(
        spTrack,
        [
          _candidate(
            videoId: 'vid_wrong',
            title: 'Yellow',
            artists: ['Completely Different Band'],
            durationMs: 266000,
          ),
        ],
      );
      expect(wrongArtist.status, SpotifyMatchStatus.needsReview);

      final noHits = SpotifyTrackMatcher.rankAndClassify(spTrack, const []);
      expect(noHits.status, SpotifyMatchStatus.notFound);
      expect(noHits.selectedCandidateIndex, isNull);
    });

    test('deduplicates Spotify tracks by ID / fallback key and YTM candidates by videoId', () {
      const rawTracks = [
        SpotifyTrack(
          spotifyId: 'id1',
          uri: 'spotify:track:id1',
          title: 'Track A',
          artists: ['Artist 1'],
        ),
        SpotifyTrack(
          spotifyId: 'id1',
          uri: 'spotify:track:id1',
          title: 'Track A',
          artists: ['Artist 1'],
        ),
        SpotifyTrack(
          spotifyId: '',
          uri: 'spotify:local:::1',
          title: 'Local Song',
          artists: ['The Band'],
          isLocal: true,
        ),
        SpotifyTrack(
          spotifyId: '',
          uri: 'spotify:local:::2',
          title: 'local song!',
          artists: ['Band'],
          isLocal: true,
        ),
      ];

      final spDedup = SpotifyTrackMatcher.deduplicateSpotifyTracks(rawTracks);
      expect(spDedup.uniqueTracks.length, 2);
      expect(spDedup.duplicatesRemoved, 2);

      final c1 = SpotifyMatchCandidate(
        song: _candidate(videoId: 'yt_dup', title: 'A', artists: ['X']).song,
        videoId: 'yt_dup',
        title: 'A',
        artists: const ['X'],
        isMusicVideo: false,
        score: 10,
      );
      final c2 = c1.copyWith(title: 'A (Duplicate Copy)');
      final c3 = c1.copyWith(videoId: 'yt_unique');

      final ytDedup = SpotifyTrackMatcher.deduplicateByVideoId([c1, c2, c3]);
      expect(ytDedup.unique.map((c) => c.videoId).toList(), ['yt_dup', 'yt_unique']);
      expect(ytDedup.duplicateCount, 1);
    });

    test('preserves Japanese kana voicing marks during normalization', () {
      final a = SpotifyTrackMatcher.normalize('は\u3099'); // ば decomposed
      final b = SpotifyTrackMatcher.normalize('は');
      expect(a, isNot(b));
    });
  });

  group('Riverpod background lifecycle, WAL SQLite DB, Stage 3 Review, and Keep Synced', () {
    late Directory tempDir;
    late AppDatabase db;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_spotify_test_');
      final dbFile = File(p.join(tempDir.path, 'spotify_import.sqlite'));
      db = AppDatabase.forTesting(NativeDatabase(dbFile));
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    ProviderContainer createContainer({
      required MockClient spotifyHttp,
      required MockClient ytmHttp,
    }) {
      final spotifySvc = SpotifyPublicPlaylistService(
        client: spotifyHttp,
        nowFn: () => DateTime(2026, 12, 31, 10),
        delayFn: (_) async {},
        hashCache: _InMemoryHashCache(),
      );
      final innerTubeSvc = YouTubeInnerTubeService(
        client: ytmHttp,
        delayFn: (_) async {},
        allowLiveClientConfigFetch: false,
      );
      return ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          spotifyPublicPlaylistServiceProvider.overrideWithValue(spotifySvc),
          youtubeInnerTubeServiceProvider.overrideWithValue(innerTubeSvc),
          ytmAccountProvider.overrideWith(
            () => _SignedOutYtmAccountNotifier(),
          ),
        ],
      );
    }

    MockClient buildSpotifyMock(List<Map<String, dynamic>> Function() trackProvider) {
      return MockClient((req) async {
        final url = req.url.toString();
        if (url == 'https://open.spotify.com') {
          return http.Response(
            _buildBootstrapHtml(),
            200,
            headers: {'set-cookie': 'sp_t=dev-test; Path=/'},
          );
        }
        if (url.contains('secretDict.json')) {
          return http.Response(
            jsonEncode({'61': SpotifyPublicPlaylistService.fallbackTotpSecret}),
            200,
          );
        }
        if (url.contains('/api/server-time')) {
          return http.Response(jsonEncode({'serverTime': 1699999980}), 200);
        }
        if (url == _sampleBundleUrl) {
          return http.Response('"fetchPlaylist","query","$_sampleHash"', 200);
        }
        if (url.startsWith('https://open.spotify.com/api/token')) {
          return http.Response(
            jsonEncode({
              'accessToken': 'anon_tok',
              'clientId': 'anon_cid',
              'accessTokenExpirationTimestampMs':
                  DateTime(2026, 12, 31, 12).millisecondsSinceEpoch,
            }),
            200,
          );
        }
        if (url == 'https://clienttoken.spotify.com/v1/clienttoken') {
          return http.Response(
            jsonEncode({
              'response_type': 'RESPONSE_GRANTED_TOKEN_RESPONSE',
              'granted_token': {'token': 'ctok'},
            }),
            200,
          );
        }
        if (url.startsWith('https://api-partner.spotify.com/pathfinder/v1/query')) {
          final items = trackProvider();
          return http.Response(
            jsonEncode(
              _pathfinderPlaylistResponse(
                name: 'Road Trip',
                owner: 'Alice',
                totalCount: items.length,
                items: items,
              ),
            ),
            200,
          );
        }
        return http.Response('404', 404);
      });
    }

    test('full 4-stage transfer -> WAL DB playable ytm:// tracks -> Keep synced appends only new tracks', () async {
      // Verify real temp SQLite DB is running in WAL mode.
      final journalRow =
          await db.customSelect('PRAGMA journal_mode;').getSingle();
      expect(journalRow.read<String>('journal_mode').toLowerCase(), 'wal');

      var currentSpotifyTracks = [
        _pathfinderTrackItem(
          id: 'sp11111111111111111111',
          title: 'Starboy',
          artists: ['The Weeknd'],
          durationMs: 230000,
        ),
        // Duplicate of Starboy in Spotify playlist
        _pathfinderTrackItem(
          id: 'sp11111111111111111111',
          title: 'Starboy',
          artists: ['The Weeknd'],
          durationMs: 230000,
        ),
        // Suspicious track (only remix hit returned initially -> needsReview)
        _pathfinderTrackItem(
          id: 'sp22222222222222222222',
          title: 'Midnight City',
          artists: ['M83'],
          durationMs: 243000,
        ),
        // Another suspicious track we will skip in review
        _pathfinderTrackItem(
          id: 'sp33333333333333333333',
          title: 'Rare Demo',
          artists: ['Indie Artist'],
          durationMs: 190000,
        ),
        // Not found track
        _pathfinderTrackItem(
          id: 'sp44444444444444444444',
          title: 'Ghost Track Zero Hits',
          artists: ['Nobody'],
          durationMs: 150000,
        ),
      ];

      final ytmSearchQueries = <String>[];
      final ytmMock = MockClient((req) async {
        final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        final query = (body['query'] as String? ?? '').toLowerCase();
        ytmSearchQueries.add(query);

        if (query.contains('starboy')) {
          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'yt_starboy',
                title: 'Starboy',
                artists: ['The Weeknd'],
                duration: '3:50',
              ),
            ]),
          );
        }
        if (query.contains('midnight city')) {
          if (query.contains('manual original')) {
            return _jsonResponse(
              _ytmSearchResponse([
                _ytmResponsiveItem(
                  videoId: 'yt_midnight_orig',
                  title: 'Midnight City',
                  artists: ['M83'],
                  duration: '4:03',
                ),
              ]),
            );
          }
          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'yt_midnight_remix',
                title: 'Midnight City (Lofi Remix)',
                artists: ['M83'],
                duration: '4:03',
              ),
              _ytmResponsiveItem(
                videoId: 'yt_midnight_live',
                title: 'Midnight City (Live)',
                artists: ['M83'],
                duration: '4:10',
              ),
            ]),
          );
        }
        if (query.contains('rare demo')) {
          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'yt_rare_cover',
                title: 'Rare Demo (Acoustic Cover)',
                artists: ['Indie Artist'],
                duration: '3:10',
              ),
            ]),
          );
        }
        if (query.contains('brand new hit')) {
          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'yt_brand_new',
                title: 'Brand New Hit',
                artists: ['New Singer'],
                duration: '3:20',
              ),
            ]),
          );
        }
        return _jsonResponse(_ytmSearchResponse(const []));
      });

      final container = createContainer(
        spotifyHttp: buildSpotifyMock(() => currentSpotifyTracks),
        ytmHttp: ytmMock,
      );
      addTearDown(container.dispose);

      // Attach and detach listener to verify background state persists cleanly.
      final sub = container.listen(spotifyTransferProvider, (_, _) {});
      final notifier = container.read(spotifyTransferProvider.notifier);

      await notifier.loadPreview(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
        defaultNameTemplate: '{name} từ Spotify',
      );
      expect(container.read(spotifyTransferProvider).preview?.name, 'Road Trip');
      expect(
        container.read(spotifyTransferProvider).targetPlaylistName,
        'Road Trip từ Spotify',
      );

      notifier.setKeepSynced(true);
      sub.close(); // Simulates popping screen while transfer starts/runs.

      await notifier.startTransfer();

      final afterSearch = container.read(spotifyTransferProvider);
      expect(afterSearch.stage, SpotifyTransferStage.running);
      expect(afterSearch.duplicatesRemoved, 1);
      expect(afterSearch.totalTracks, 4);
      expect(afterSearch.matchedCount, 1);
      expect(afterSearch.needsReviewCount, 2);
      expect(afterSearch.notFoundCount, 1);

      // Stage 3: Review suspicious tracks.
      notifier.openReview();
      expect(container.read(spotifyTransferProvider).stage, SpotifyTransferStage.review);
      expect(
        container.read(spotifyTransferProvider).currentReviewItem?.spotifyTrack.title,
        'Midnight City',
      );

      // Test selecting candidate #1, then performing manual search and confirming.
      notifier.selectCandidate(1);
      expect(
        container.read(spotifyTransferProvider).currentReviewItem?.selectedCandidate?.videoId,
        'yt_midnight_live',
      );
      await notifier.manualSearch('Midnight City manual original');
      expect(
        container.read(spotifyTransferProvider).currentReviewItem?.selectedCandidate?.videoId,
        'yt_midnight_orig',
      );
      await notifier.confirmCurrent();

      // Now on 2nd suspicious track ("Rare Demo") -> skip it (last item auto-creates playlist!).
      expect(
        container.read(spotifyTransferProvider).currentReviewItem?.spotifyTrack.title,
        'Rare Demo',
      );
      await notifier.skipCurrent();

      final afterSummary = container.read(spotifyTransferProvider);
      expect(afterSummary.stage, SpotifyTransferStage.summary);
      expect(afterSummary.summary, isNotNull);
      final summary = afterSummary.summary!;
      expect(summary.addedCount, 2); // Starboy + Midnight City
      expect(summary.duplicatesCount, 1);
      expect(summary.skippedInReviewCount, 1);
      expect(summary.notFoundCount, 1);
      expect(summary.synced, isTrue);

      // Verify real WAL SQLite persistence and playable ytm:// URIs.
      final playlistRepo = container.read(
        spotifyTransferServiceProvider,
      ).playlistRepository;
      final savedPlaylist =
          await playlistRepo.getPlaylistWithSongs(summary.createdPlaylistId);
      expect(savedPlaylist, isNotNull);
      expect(savedPlaylist!.name, 'Road Trip từ Spotify');
      expect(savedPlaylist.songs.length, 2);
      expect(savedPlaylist.songs[0].id, 'ytm_yt_starboy');
      expect(savedPlaylist.songs[0].filePath, 'ytm://yt_starboy');
      expect(savedPlaylist.songs[0].format, 'YTM');
      expect(savedPlaylist.songs[1].id, 'ytm_yt_midnight_orig');
      expect(savedPlaylist.songs[1].filePath, 'ytm://yt_midnight_orig');

      // Verify Keep Synced record persisted and incremental sync appends ONLY new track.
      final syncRecord = await container.read(
        spotifySyncRecordProvider(summary.createdPlaylistId).future,
      );
      expect(syncRecord, isNotNull);

      ytmSearchQueries.clear();
      currentSpotifyTracks = [
        ...currentSpotifyTracks,
        _pathfinderTrackItem(
          id: 'sp55555555555555555555',
          title: 'Brand New Hit',
          artists: ['New Singer'],
          durationMs: 200000,
        ),
      ];

      final syncResult = await notifier.syncNow(summary.createdPlaylistId);
      expect(syncResult.isSuccess, isTrue);
      expect(syncResult.addedCount, 1);
      expect(syncResult.alreadyUpToDate, isFalse);
      // Previously seen tracks were NOT re-searched.
      expect(ytmSearchQueries.any((q) => q.contains('starboy')), isFalse);
      expect(ytmSearchQueries.any((q) => q.contains('brand new hit')), isTrue);

      final updatedPlaylist =
          await playlistRepo.getPlaylistWithSongs(summary.createdPlaylistId);
      expect(updatedPlaylist!.songs.length, 3);
      expect(updatedPlaylist.songs.last.id, 'ytm_yt_brand_new');

      // Second sync with no changes -> alreadyUpToDate & zero duplicates.
      final secondSync = await notifier.syncNow(summary.createdPlaylistId);
      expect(secondSync.isSuccess, isTrue);
      expect(secondSync.addedCount, 0);
      expect(secondSync.alreadyUpToDate, isTrue);
      final finalPlaylist =
          await playlistRepo.getPlaylistWithSongs(summary.createdPlaylistId);
      expect(finalPlaylist!.songs.length, 3);
    });

    test('Pause -> Resume and Cancel mid-flight work cleanly', () async {
      final firstHitStarted = Completer<void>();
      final releaseFirstHit = Completer<void>();
      var ytmCalls = 0;

      final tracks = List.generate(
        6,
        (i) => _pathfinderTrackItem(
          id: 'sp_pause_${i.toString().padLeft(13, '0')}',
          title: 'Song $i',
          artists: ['Singer $i'],
          durationMs: 200000,
        ),
      );

      final ytmMock = MockClient((req) async {
        ytmCalls++;
        if (ytmCalls == 1 && !firstHitStarted.isCompleted) {
          firstHitStarted.complete();
          await releaseFirstHit.future;
        }
        final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        final q = body['query'] as String;
        final numMatch = RegExp(r'Song (\d+)').firstMatch(q);
        final idx = numMatch?.group(1) ?? '0';
        return _jsonResponse(
          _ytmSearchResponse([
            _ytmResponsiveItem(
              videoId: 'vid_p_$idx',
              title: 'Song $idx',
              artists: ['Singer $idx'],
              duration: '3:20',
            ),
          ]),
        );
      });

      final container = createContainer(
        spotifyHttp: buildSpotifyMock(() => tracks),
        ytmHttp: ytmMock,
      );
      addTearDown(container.dispose);

      final notifier = container.read(spotifyTransferProvider.notifier);
      notifier.setInputUrl('https://open.spotify.com/playlist/$_samplePlaylistId');

      final transferFuture = notifier.startTransfer();
      await firstHitStarted.future;

      notifier.pause();
      expect(container.read(spotifyTransferProvider).isPaused, isTrue);

      releaseFirstHit.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // While paused, transfer must not finish.
      expect(container.read(spotifyTransferProvider).isPaused, isTrue);

      notifier.resume();
      expect(container.read(spotifyTransferProvider).isPaused, isFalse);

      await transferFuture;
      expect(container.read(spotifyTransferProvider).completedCount, 6);
      expect(container.read(spotifyTransferProvider).matchedCount, 6);

      // Now test Cancel mid-flight on a fresh transfer.
      final cancelStarted = Completer<void>();
      final neverFinish = Completer<void>();
      final cancelContainer = createContainer(
        spotifyHttp: buildSpotifyMock(() => tracks),
        ytmHttp: MockClient((req) async {
          if (!cancelStarted.isCompleted) cancelStarted.complete();
          await neverFinish.future;
          return http.Response('{}', 200);
        }),
      );
      addTearDown(() {
        if (!neverFinish.isCompleted) neverFinish.complete();
        cancelContainer.dispose();
      });

      final cancelNotifier = cancelContainer.read(spotifyTransferProvider.notifier);
      cancelNotifier.setInputUrl(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
      );

      final cancelFuture = cancelNotifier.startTransfer();
      await cancelStarted.future;

      cancelNotifier.cancel();
      expect(
        cancelContainer.read(spotifyTransferProvider).stage,
        SpotifyTransferStage.input,
      );
      expect(cancelContainer.read(spotifyTransferProvider).items, isEmpty);

      neverFinish.complete();
      await cancelFuture;
      expect(
        cancelContainer.read(spotifyTransferProvider).stage,
        SpotifyTransferStage.input,
      );
    });

    test('Stage 3 keepRestAndCreate accepts remaining items and creates playlist', () async {
      final tracks = [
        _pathfinderTrackItem(
          id: 'sp_kr_1111111111111111',
          title: 'Song One',
          artists: ['Artist A'],
          durationMs: 200000,
        ),
        _pathfinderTrackItem(
          id: 'sp_kr_2222222222222222',
          title: 'Song Two',
          artists: ['Artist B'],
          durationMs: 200000,
        ),
      ];

      final ytmMock = MockClient((req) async {
        final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        final q = (body['query'] as String).toLowerCase();
        if (q.contains('song one')) {
          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'vid_kr_1',
                title: 'Song One (Live)',
                artists: ['Artist A'],
                duration: '3:20',
              ),
            ]),
          );
        }
        return _jsonResponse(
          _ytmSearchResponse([
            _ytmResponsiveItem(
              videoId: 'vid_kr_2',
              title: 'Song Two (Remix)',
              artists: ['Artist B'],
              duration: '3:20',
            ),
          ]),
        );
      });

      final container = createContainer(
        spotifyHttp: buildSpotifyMock(() => tracks),
        ytmHttp: ytmMock,
      );
      addTearDown(container.dispose);

      final notifier = container.read(spotifyTransferProvider.notifier);
      notifier.setInputUrl('https://open.spotify.com/playlist/$_samplePlaylistId');
      await notifier.startTransfer();

      expect(container.read(spotifyTransferProvider).needsReviewCount, 2);
      notifier.openReview();
      await notifier.keepRestAndCreate();

      final st = container.read(spotifyTransferProvider);
      expect(st.stage, SpotifyTransferStage.summary);
      expect(st.summary?.addedCount, 2);
      expect(st.summary?.skippedInReviewCount, 0);
    });

    test('isSearchFinished stays false during Pass 2 and blocks openReview until Pass 2 finishes', () async {
      final pass2Started = Completer<void>();
      final releasePass2 = Completer<void>();
      var searchCalls = 0;

      final tracks = [
        _pathfinderTrackItem(
          id: 'sp_p2_1111111111111111',
          title: 'Echoes',
          artists: ['Band X'],
          durationMs: 200000,
        ),
      ];

      final ytmMock = MockClient((req) async {
        final body = jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
        final params = body['params'] as String? ?? '';
        searchCalls++;
        // Pass 1 calls Songs-only (`EgWKAQIIAW...`); Pass 2 also calls Videos (`EgWKAQIQAW...`).
        if (params.startsWith('EgWKAQIQ')) {
          if (!pass2Started.isCompleted) pass2Started.complete();
          await releasePass2.future;
          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'vid_echoes_mv',
                title: 'Echoes',
                artists: ['Band X'],
                duration: '3:20',
                isVideo: true,
              ),
            ]),
          );
        }
        return _jsonResponse(
          _ytmSearchResponse([
            _ytmResponsiveItem(
              videoId: 'vid_echoes_live',
              title: 'Echoes (Live)',
              artists: ['Band X'],
              duration: '3:20',
            ),
          ]),
        );
      });

      final container = createContainer(
        spotifyHttp: buildSpotifyMock(() => tracks),
        ytmHttp: ytmMock,
      );
      addTearDown(() {
        if (!releasePass2.isCompleted) releasePass2.complete();
        container.dispose();
      });

      final notifier = container.read(spotifyTransferProvider.notifier);
      notifier.setInputUrl('https://open.spotify.com/playlist/$_samplePlaylistId');

      final future = notifier.startTransfer();
      await pass2Started.future;

      final midPass2 = container.read(spotifyTransferProvider);
      expect(searchCalls, greaterThanOrEqualTo(2));
      expect(midPass2.completedCount, 1);
      expect(midPass2.currentStep, SpotifyTransferStep.searchYtm);
      expect(midPass2.isSearchFinished, isFalse);

      // Attempting to enter Stage 3 while Pass 2 is in flight must be ignored.
      notifier.openReview();
      expect(
        container.read(spotifyTransferProvider).stage,
        SpotifyTransferStage.running,
      );

      releasePass2.complete();
      await future;

      final done = container.read(spotifyTransferProvider);
      expect(done.isSearchFinished, isTrue);
      expect(done.currentStep, SpotifyTransferStep.reviewSuspicious);
      expect(done.items.single.candidates.length, 2);

      notifier.openReview();
      expect(
        container.read(spotifyTransferProvider).stage,
        SpotifyTransferStage.review,
      );
    });

    test('setInputUrl empty clears preview, targetPlaylistName, and cancels in-flight preview', () async {
      final tracks = [
        _pathfinderTrackItem(
          id: 'sp_clr_111111111111111',
          title: 'Clear Test Song',
          artists: ['Artist C'],
        ),
      ];

      final container = createContainer(
        spotifyHttp: buildSpotifyMock(() => tracks),
        ytmHttp: MockClient((_) async => _jsonResponse(_ytmSearchResponse(const []))),
      );
      addTearDown(container.dispose);

      final notifier = container.read(spotifyTransferProvider.notifier);
      await notifier.loadPreview(
        'https://open.spotify.com/playlist/$_samplePlaylistId',
        defaultNameTemplate: '{name} from Spotify',
      );
      expect(container.read(spotifyTransferProvider).preview, isNotNull);
      expect(
        container.read(spotifyTransferProvider).targetPlaylistName,
        'Road Trip from Spotify',
      );

      notifier.setInputUrl('');
      final cleared = container.read(spotifyTransferProvider);
      expect(cleared.inputUrl, '');
      expect(cleared.preview, isNull);
      expect(cleared.isLoadingPreview, isFalse);
      expect(cleared.previewErrorCode, isNull);
      expect(cleared.targetPlaylistName, '');
      expect(cleared.usedEmbedFallback, isFalse);
    });

    test(
      'QA-V210-P2-01: searchSpotifyCandidates throws YtmRateLimitException on 429/503/RESOURCE_EXHAUSTED while genuine HTTP 200 empty returns []',
      () async {
        final svc429 = YouTubeInnerTubeService(
          client: MockClient(
            (_) async => http.Response(
              'Too Many Requests',
              429,
              headers: const {'retry-after': '4'},
            ),
          ),
          delayFn: (_) async {},
          allowLiveClientConfigFetch: false,
        );
        addTearDown(svc429.close);

        await expectLater(
          svc429.searchSpotifyCandidates('Starboy The Weeknd'),
          throwsA(
            isA<YtmRateLimitException>()
                .having((e) => e.statusCode, 'statusCode', 429)
                .having((e) => e.retryAfter, 'retryAfter', const Duration(seconds: 4)),
          ),
        );

        final svc503 = YouTubeInnerTubeService(
          client: MockClient((_) async => http.Response('Service Unavailable', 503)),
          delayFn: (_) async {},
          allowLiveClientConfigFetch: false,
        );
        addTearDown(svc503.close);

        await expectLater(
          svc503.searchSpotifyCandidates('Starboy The Weeknd'),
          throwsA(
            isA<YtmRateLimitException>()
                .having((e) => e.statusCode, 'statusCode', 503),
          ),
        );

        final svcPayload = YouTubeInnerTubeService(
          client: MockClient(
            (_) async => _jsonResponse({
              'error': {
                'code': 429,
                'status': 'RESOURCE_EXHAUSTED',
                'message': 'Quota exceeded / TOO_MANY_REQUESTS',
              },
            }),
          ),
          delayFn: (_) async {},
          allowLiveClientConfigFetch: false,
        );
        addTearDown(svcPayload.close);

        await expectLater(
          svcPayload.searchSpotifyCandidates('Starboy The Weeknd'),
          throwsA(isA<YtmRateLimitException>()),
        );

        final svcEmpty200 = YouTubeInnerTubeService(
          client: MockClient(
            (_) async => _jsonResponse(_ytmSearchResponse(const [])),
          ),
          delayFn: (_) async {},
          allowLiveClientConfigFetch: false,
        );
        addTearDown(svcEmpty200.close);

        final emptyResult =
            await svcEmpty200.searchSpotifyCandidates('Nonexistent Track 9999');
        expect(emptyResult, isEmpty);
      },
    );

    test(
      'QA-V210-P2-01: consecutive HTTP 429 keeps throttled tracks pending (never notFound), auto-pauses with rateLimitedNotice, and Resume completes cleanly',
      () async {
        final tracks = List.generate(
          6,
          (i) => _pathfinderTrackItem(
            id: 'sp_rl_${i.toString().padLeft(16, '0')}',
            title: 'RateTrack $i',
            artists: ['Artist $i'],
            durationMs: 200000,
          ),
        );

        var throttleActive = false;
        var matchedBeforeThrottle = 0;
        final recordedDelays = <Duration>[];

        final ytmMock = MockClient((req) async {
          final body =
              jsonDecode(utf8.decode(req.bodyBytes)) as Map<String, dynamic>;
          final q = body['query'] as String;
          final numMatch = RegExp(r'RateTrack (\d+)').firstMatch(q);
          final idx = int.tryParse(numMatch?.group(1) ?? '') ?? 0;

          if (throttleActive) {
            return http.Response(
              'Too Many Requests',
              429,
              headers: const {'retry-after': '2'},
            );
          }

          // First 2 tracks succeed normally, then simulate YTM 429 throttle storm!
          if (idx < 2 && matchedBeforeThrottle < 2) {
            matchedBeforeThrottle++;
            if (matchedBeforeThrottle >= 2) {
              throttleActive = true;
            }
            return _jsonResponse(
              _ytmSearchResponse([
                _ytmResponsiveItem(
                  videoId: 'vid_rl_$idx',
                  title: 'RateTrack $idx',
                  artists: ['Artist $idx'],
                  duration: '3:20',
                ),
              ]),
            );
          }

          if (throttleActive) {
            return http.Response(
              'Too Many Requests',
              429,
              headers: const {'retry-after': '2'},
            );
          }

          return _jsonResponse(
            _ytmSearchResponse([
              _ytmResponsiveItem(
                videoId: 'vid_rl_$idx',
                title: 'RateTrack $idx',
                artists: ['Artist $idx'],
                duration: '3:20',
              ),
            ]),
          );
        });

        final spotifySvc = SpotifyPublicPlaylistService(
          client: buildSpotifyMock(() => tracks),
          nowFn: () => DateTime(2026, 12, 31, 10),
          delayFn: (_) async {},
          hashCache: _InMemoryHashCache(),
        );
        final innerTubeSvc = YouTubeInnerTubeService(
          client: ytmMock,
          delayFn: (_) async {},
          allowLiveClientConfigFetch: false,
        );
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            spotifyPublicPlaylistServiceProvider.overrideWithValue(spotifySvc),
            youtubeInnerTubeServiceProvider.overrideWithValue(innerTubeSvc),
            spotifyTransferServiceProvider.overrideWith((ref) {
              return SpotifyTransferService(
                spotifyService: ref.watch(spotifyPublicPlaylistServiceProvider),
                innerTubeService: ref.watch(youtubeInnerTubeServiceProvider),
                songRepository: ref.watch(songRepositoryProvider),
                playlistRepository: ref.watch(playlistRepositoryProvider),
                syncStore: ref.watch(spotifySyncStoreProvider),
                delayFn: (d) async => recordedDelays.add(d),
                pass1Concurrency: 2,
                pass2Concurrency: 2,
              );
            }),
            ytmAccountProvider.overrideWith(
              () => _SignedOutYtmAccountNotifier(),
            ),
          ],
        );
        addTearDown(container.dispose);

        final pausedCompleter = Completer<void>();
        final sub = container.listen(spotifyTransferProvider, (_, next) {
          if (next.isPaused &&
              next.rateLimitedNotice &&
              !pausedCompleter.isCompleted) {
            pausedCompleter.complete();
          }
        });
        addTearDown(sub.close);

        final notifier = container.read(spotifyTransferProvider.notifier);
        notifier.setInputUrl(
          'https://open.spotify.com/playlist/$_samplePlaylistId',
        );

        final transferFuture = notifier.startTransfer();
        await pausedCompleter.future.timeout(const Duration(seconds: 5));

        // Let in-flight workers settle into paused state.
        await Future<void>.delayed(const Duration(milliseconds: 30));

        final pausedState = container.read(spotifyTransferProvider);
        expect(pausedState.isPaused, isTrue);
        expect(pausedState.rateLimitedNotice, isTrue);
        // Critical QA-V210-P2-01 invariant: throttled tracks are NEVER marked notFound!
        expect(pausedState.notFoundCount, 0);
        expect(pausedState.matchedCount, greaterThanOrEqualTo(2));
        expect(
          pausedState.items
              .where((i) => i.status == SpotifyMatchStatus.pending)
              .length,
          greaterThan(0),
        );
        expect(recordedDelays, isNotEmpty);

        // Lift throttle and tap Resume -> notice clears and all 6 tracks finish cleanly!
        throttleActive = false;
        notifier.resume();
        expect(container.read(spotifyTransferProvider).isPaused, isFalse);
        expect(
          container.read(spotifyTransferProvider).rateLimitedNotice,
          isFalse,
        );

        await transferFuture;

        final done = container.read(spotifyTransferProvider);
        expect(done.isPaused, isFalse);
        expect(done.rateLimitedNotice, isFalse);
        expect(done.completedCount, 6);
        expect(done.matchedCount, 6);
        expect(done.notFoundCount, 0);
      },
    );

    test(
      'QA-V210-P2-01: genuine HTTP 200 empty search result still classifies track as notFound without rateLimitedNotice',
      () async {
        final tracks = [
          _pathfinderTrackItem(
            id: 'sp_nf_0000000000000001',
            title: 'Genuinely Missing Song',
            artists: ['Nobody At All'],
            durationMs: 180000,
          ),
        ];

        final container = createContainer(
          spotifyHttp: buildSpotifyMock(() => tracks),
          ytmHttp: MockClient(
            (_) async => _jsonResponse(_ytmSearchResponse(const [])),
          ),
        );
        addTearDown(container.dispose);

        final notifier = container.read(spotifyTransferProvider.notifier);
        notifier.setInputUrl(
          'https://open.spotify.com/playlist/$_samplePlaylistId',
        );
        await notifier.startTransfer();

        final st = container.read(spotifyTransferProvider);
        expect(st.rateLimitedNotice, isFalse);
        expect(st.isPaused, isFalse);
        expect(st.notFoundCount, 1);
        expect(st.items.single.status, SpotifyMatchStatus.notFound);
      },
    );
  });
}

class _SignedOutYtmAccountNotifier extends YtmAccountNotifier {
  @override
  Future<Null> build() async => null;
}
