import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/lyrics/lrclib_service.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Enhanced LRC & Delay Offset Tests', () {
    test('parses word-by-word <mm:ss.xx> timings and resolves active word', () {
      const enhancedLrc = '''
[00:10.00]<00:10.00>Hello <00:10.50>world <00:11.20>today
[00:15.00]Plain synced line
''';
      final parsed = LrcParser.parse(enhancedLrc);
      expect(parsed.isSynced, isTrue);
      expect(parsed.lines.length, 2);

      final firstLine = parsed.lines[0];
      expect(firstLine.text, 'Hello world today');
      expect(firstLine.hasWordTimings, isTrue);
      expect(firstLine.words.length, 3);
      expect(firstLine.findActiveWordIndex(const Duration(seconds: 10, milliseconds: 100)), 0);
      expect(firstLine.findActiveWordIndex(const Duration(seconds: 10, milliseconds: 600)), 1);
      expect(firstLine.findActiveWordIndex(const Duration(seconds: 11, milliseconds: 500)), 2);

      // Bluetooth delay offset +500ms shifts playback backwards by 500ms
      expect(
        parsed.findActiveLineIndex(
          const Duration(seconds: 10, milliseconds: 200),
          extraOffsetMs: 500,
        ),
        -1,
      );
      expect(
        parsed.findActiveLineIndex(
          const Duration(seconds: 10, milliseconds: 600),
          extraOffsetMs: 500,
        ),
        0,
      );
    });
  });

  group('LrcLibService Tests', () {
    test('fetches exact synced lyrics from /api/get', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.path, '/api/get');
        return http.Response(
          jsonEncode({
            'syncedLyrics': '[00:01.00]Test line',
            'plainLyrics': 'Test line',
          }),
          200,
        );
      });

      final service = LrcLibService(client: mockClient);
      final lyrics = await service.fetchLyrics(
        title: 'Test Track (Official Audio)',
        artist: 'Test Artist',
        durationSeconds: 180,
      );
      expect(lyrics, '[00:01.00]Test line');
    });

    test('falls back to /api/search when /api/get returns 404', () async {
      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        expect(request.url.path, '/api/search');
        return http.Response(
          jsonEncode([
            {'plainLyrics': 'Plain only'},
            {'syncedLyrics': '[00:05.00]Synced fallback'},
          ]),
          200,
        );
      });

      final service = LrcLibService(client: mockClient);
      final lyrics = await service.fetchLyrics(
        title: 'Fallback Song',
        artist: 'Some Artist',
      );
      expect(lyrics, '[00:05.00]Synced fallback');
    });
  });

  group('AppearanceSettings & Localization Tests', () {
    late AppDatabase db;
    late SettingsRepository settingsRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      settingsRepo = SettingsRepository(
        database: db,
        songRepository: SongRepository(db),
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('persists OLED pure black and Liquid Glass settings', () async {
      final initial = await settingsRepo.getAppearanceSettings();
      expect(initial.usePureBlack, isFalse);
      expect(initial.useGlassEffect, isTrue);
      expect(initial.glassBlur, 16.0);

      await settingsRepo.saveAppearanceSettings(
        const AppearanceSettings(
          usePureBlack: true,
          useGlassEffect: true,
          glassBlur: 24.0,
          glassOpacity: 0.30,
        ),
      );

      final reloaded = await settingsRepo.getAppearanceSettings();
      expect(reloaded.usePureBlack, isTrue);
      expect(reloaded.glassBlur, 24.0);
      expect(reloaded.glassOpacity, 0.30);
    });

    test('persists language preference and maps AppStrings', () async {
      expect(await settingsRepo.getLanguage(), AppLanguage.en);
      await settingsRepo.setLanguage(AppLanguage.vi);
      expect(await settingsRepo.getLanguage(), AppLanguage.vi);

      expect(AppStrings.of(AppLanguage.en).settingsTitle, 'Settings');
      expect(AppStrings.of(AppLanguage.vi).settingsTitle, 'Cài đặt');
    });
  });

  group('YouTube Music Auth, InnerTube & Remote Song Tests', () {
    test('extractSapisid extracts SAPISID or __Secure-3PAPISID fallback', () {
      expect(
        YouTubeAuthService.extractSapisid('PREF=f4=400; SAPISID=abc_123/xyz; SID=foo'),
        'abc_123/xyz',
      );
      expect(
        YouTubeAuthService.extractSapisid('__Secure-3PAPISID=fallback_456; HSID=bar'),
        'fallback_456',
      );
      expect(
        YouTubeAuthService.extractSapisid('PREF=f4=400; VISITOR_INFO1_LIVE=xyz'),
        isNull,
      );
    });

    test('buildSapisidHash computes standard SAPISIDHASH authorization header', () {
      const sapisid = 'test_sapisid_value';
      const ts = 1700000000;
      final expectedDigest = sha1
          .convert(utf8.encode('$ts $sapisid https://music.youtube.com'))
          .toString();

      expect(
        YouTubeAuthService.buildSapisidHash(sapisid, timestampSeconds: ts),
        'SAPISIDHASH ${ts}_$expectedDigest',
      );
    });

    test('buildAuthHeaders sets SAPISIDHASH, Origin, VisitorId, and normalized PageId', () {
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=my_sapisid; SID=sid123',
        visitorData: 'visitor_abc',
        dataSyncId: '1049582012345||0',
      );
      final headers = YouTubeAuthService.buildAuthHeaders(
        session,
        timestampSeconds: 1700000000,
      );

      expect(headers['Authorization'], startsWith('SAPISIDHASH 1700000000_'));
      expect(headers['Cookie'], session.cookie);
      expect(headers['Origin'], 'https://music.youtube.com');
      expect(headers['X-Origin'], 'https://music.youtube.com');
      expect(headers['X-Goog-Visitor-Id'], 'visitor_abc');
      expect(headers['X-Goog-PageId'], '1049582012345');
    });

    test('YouTubeAuthService persists WebView login and clears session on signOut', () async {
      SharedPreferences.setMockInitialValues({});
      final fakeBridge = _FakeYouTubeAuthBridge(
        loginResult: {
          'cookie': 'SAPISID=bridge_sapisid; SID=ok',
          'visitorData': 'v_123',
          'dataSyncId': 'page_99||1',
        },
      );
      final authService = YouTubeAuthService(bridge: fakeBridge);

      final signedIn = await authService.signInWithWebView();
      expect(signedIn, isNotNull);
      expect(signedIn!.isValid, isTrue);
      expect(signedIn.visitorData, 'v_123');

      final loaded = await authService.loadSession();
      expect(loaded, isNotNull);
      expect(loaded!.cookie, 'SAPISID=bridge_sapisid; SID=ok');

      await authService.signOut();
      expect(fakeBridge.cookiesCleared, isTrue);
      expect(await authService.loadSession(), isNull);
    });

    test('YouTubeInnerTubeService parses account info, liked songs, playlists & playlist tracks', () async {
      const session = YouTubeAccountSession(
        cookie: 'SAPISID=valid_sapisid; SID=ok',
        visitorData: 'visitor_1',
      );

      final mockClient = MockClient((request) async {
        http.Response jsonOk(Object data) => http.Response.bytes(
              utf8.encode(jsonEncode(data)),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );

        final auth = request.headers['Authorization'] ?? '';
        expect(auth, startsWith('SAPISIDHASH '));
        final payload = jsonDecode(request.body) as Map<String, dynamic>;
        expect(payload['context']['client']['clientName'], 'WEB_REMIX');

        if (request.url.path.endsWith('/account/account_menu')) {
          return jsonOk({
              'actions': [
                {
                  'openPopupAction': {
                    'popup': {
                      'multiPageMenuRenderer': {
                        'header': {
                          'activeAccountHeaderRenderer': {
                            'accountName': {
                              'runs': [
                                {'text': 'Quoc Listener'},
                              ],
                            },
                            'channelHandle': {
                              'runs': [
                                {'text': '@quocmusic'},
                              ],
                            },
                            'accountPhoto': {
                              'thumbnails': [
                                {'url': 'https://yt3.ggpht.com/avatar.jpg'},
                              ],
                            },
                          },
                        },
                      },
                    },
                  },
                },
              ],
            });
        }

        final browseId = payload['browseId'] as String?;
        if (browseId == 'FEmusic_liked_videos' || browseId == 'VLPL123') {
          return jsonOk({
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
                                    {
                                      'musicResponsiveListItemRenderer': {
                                        'playlistItemData': {
                                          'videoId': 'dQw4w9WgXcQ',
                                        },
                                        'thumbnail': {
                                          'musicThumbnailRenderer': {
                                            'thumbnail': {
                                              'thumbnails': [
                                                {
                                                  'url':
                                                      'https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg',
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
                                                  {'text': 'Never Gonna Give You Up'},
                                                ],
                                              },
                                            },
                                          },
                                          {
                                            'musicResponsiveListItemFlexColumnRenderer': {
                                              'text': {
                                                'runs': [
                                                  {'text': 'Rick Astley'},
                                                  {'text': ' • '},
                                                  {
                                                    'text': 'Whenever You Need Somebody',
                                                    'navigationEndpoint': {
                                                      'browseEndpoint': {
                                                        'browseId': 'MPREb_123',
                                                      },
                                                    },
                                                  },
                                                  {'text': ' • '},
                                                  {'text': '3:33'},
                                                ],
                                              },
                                            },
                                          },
                                        ],
                                      },
                                    },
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
            });
        }

        if (browseId == 'FEmusic_liked_playlists') {
          return jsonOk({
              'contents': {
                'singleColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'gridRenderer': {
                                  'items': [
                                    {
                                      'musicTwoRowItemRenderer': {
                                        'title': {
                                          'runs': [
                                            {'text': 'Late Night Chill'},
                                          ],
                                        },
                                        'subtitle': {
                                          'runs': [
                                            {'text': 'Playlist • 24 songs'},
                                          ],
                                        },
                                        'thumbnailRenderer': {
                                          'musicThumbnailRenderer': {
                                            'thumbnail': {
                                              'thumbnails': [
                                                {
                                                  'url': 'https://i.ytimg.com/pl_cover.jpg',
                                                },
                                              ],
                                            },
                                          },
                                        },
                                        'navigationEndpoint': {
                                          'browseEndpoint': {
                                            'browseId': 'VLPL123',
                                            'browseEndpointContextSupportedConfigs': {
                                              'browseEndpointContextMusicConfig': {
                                                'pageType': 'MUSIC_PAGE_TYPE_PLAYLIST',
                                              },
                                            },
                                          },
                                        },
                                      },
                                    },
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
            });
        }

        if (browseId == 'FEmusic_home') {
          return jsonOk({
            'contents': {
              'singleColumnBrowseResultsRenderer': {
                'tabs': [
                  {
                    'tabRenderer': {
                      'content': {
                        'sectionListRenderer': {
                          'contents': [
                            {
                              'musicCarouselShelfRenderer': {
                                'contents': [
                                  {
                                    'musicTwoRowItemRenderer': {
                                      'title': {
                                        'runs': [
                                          {'text': 'Nàng Thơ'},
                                        ],
                                      },
                                      'subtitle': {
                                        'runs': [
                                          {'text': 'Song'},
                                          {'text': ' • '},
                                          {'text': 'Hoàng Dũng'},
                                        ],
                                      },
                                      'navigationEndpoint': {
                                        'watchEndpoint': {
                                          'videoId': 'homeVid01',
                                        },
                                      },
                                    },
                                  },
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
          });
        }

        return jsonOk({});
      });

      final innerTube = YouTubeInnerTubeService(client: mockClient);

      final profile = await innerTube.getAccountInfo(session);
      expect(profile, isNotNull);
      expect(profile!.name, 'Quoc Listener');
      expect(profile.handle, '@quocmusic');
      expect(profile.avatarUrl, 'https://yt3.ggpht.com/avatar.jpg');

      final liked = await innerTube.getLikedSongs(session);
      expect(liked.length, 1);
      expect(liked.first.title, 'Never Gonna Give You Up');
      expect(liked.first.artist, 'Rick Astley');
      expect(liked.first.album, 'Whenever You Need Somebody');
      expect(liked.first.duration, 213000);
      expect(liked.first.filePath, 'ytm://dQw4w9WgXcQ');

      final playlists = await innerTube.getUserPlaylists(session);
      expect(playlists.length, 1);
      expect(playlists.first.id, 'PL123');
      expect(playlists.first.browseId, 'VLPL123');
      expect(playlists.first.title, 'Late Night Chill');

      final playlistTracks = await innerTube.getPlaylistTracks(session, 'PL123');
      expect(playlistTracks.length, 1);
      expect(playlistTracks.first.filePath, 'ytm://dQw4w9WgXcQ');

      final homeTracks = await innerTube.getPersonalizedHome(session);
      expect(homeTracks.length, 1);
      expect(homeTracks.first.title, 'Nàng Thơ');
      expect(homeTracks.first.artist, 'Hoàng Dũng');
      expect(homeTracks.first.filePath, 'ytm://homeVid01');
    });

    test('YouTubeBackend caches streams, supports forceRefresh & prefetches next track', () async {
      var resolveCount = 0;
      var homeRequestCount = 0;

      const session = YouTubeAccountSession(
        cookie: 'SAPISID=backend_sapisid; SID=ok',
        visitorData: 'vis_backend',
      );

      final mockClient = MockClient((request) async {
        homeRequestCount++;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'contents': {
                'singleColumnBrowseResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'sectionListRenderer': {
                            'contents': [
                              {
                                'musicCarouselShelfRenderer': {
                                  'contents': [
                                    {
                                      'musicTwoRowItemRenderer': {
                                        'title': {
                                          'runs': [
                                            {'text': 'Personalized Hit #$homeRequestCount'},
                                          ],
                                        },
                                        'subtitle': {
                                          'runs': [
                                            {'text': 'Artist'},
                                          ],
                                        },
                                        'navigationEndpoint': {
                                          'watchEndpoint': {
                                            'videoId': 'vid_$homeRequestCount',
                                          },
                                        },
                                      },
                                    },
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
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final backend = YouTubeBackend(
        innerTubeService: YouTubeInnerTubeService(client: mockClient),
        streamResolverOverride: (videoId, {quality = StreamQuality.high}) async {
          resolveCount++;
          return ResolvedAudioStream(
            url: 'https://stream.example.com/$videoId?n=$resolveCount',
            format: 'OPUS',
            bitrateKbps: 160,
          );
        },
      );

      final first = await backend.resolveStream('abc123');
      final second = await backend.resolveStream('abc123');
      expect(resolveCount, 1);
      expect(first.url, second.url);

      final refreshed = await backend.resolveStream('abc123', forceRefresh: true);
      expect(resolveCount, 2);
      expect(refreshed.url, isNot(first.url));

      final nextSong = Song(
        id: 'ytm_next99',
        title: 'Next',
        artist: 'Artist',
        album: 'YTM',
        albumArtist: 'Artist',
        genre: 'Pop',
        year: 2026,
        trackNumber: 0,
        discNumber: 0,
        duration: 180000,
        filePath: 'ytm://next99',
        fileName: 'next99.webm',
        format: 'YTM',
        bitrate: 160,
        sampleRate: 48000,
        fileSize: 0,
        artworkPath: null,
        dateAdded: DateTime.now(),
        playCount: 0,
        isFavorite: false,
      );

      await backend.prefetchStream(nextSong);
      expect(resolveCount, 3);
      await backend.resolveStream('next99');
      expect(resolveCount, 3); // Served from prefetched cache

      final feed1 = await backend.getHomeFeed(session: session, category: 'For You');
      final feed2 = await backend.getHomeFeed(session: session, category: 'For You');
      expect(homeRequestCount, 1);
      expect(feed1.first.title, feed2.first.title);

      backend.invalidateUserCache();
      final feed3 = await backend.getHomeFeed(session: session, category: 'For You');
      expect(homeRequestCount, 2);
      expect(feed3.first.title, 'Personalized Hit #2');
    });

    test('YouTubeMusicService helpers parse ytm:// paths', () {
      expect(YouTubeMusicService.extractVideoId('ytm://dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
      expect(YouTubeMusicService.extractVideoId('/music/local.mp3'), isNull);
    });

    test('YouTubeStreamProxy translates unbounded and ranged GETs into bounded chunks', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final payload = List<int>.generate(1500, (i) => i % 251);
        const maxAllowedChunk = 256;
        var rejectNextUpstream = false;

        final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        upstream.listen((HttpRequest req) async {
          if (rejectNextUpstream) {
            rejectNextUpstream = false;
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }

          final range = req.headers.value(HttpHeaders.rangeHeader);
          if (range == null || !range.startsWith('bytes=')) {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }

          final parts = range.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]);
          if (end - start + 1 > maxAllowedChunk) {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }

          final safeEnd = end >= payload.length ? payload.length - 1 : end;
          final slice = payload.sublist(start, safeEnd + 1);
          req.response.statusCode = HttpStatus.partialContent;
          req.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$safeEnd/${payload.length}',
          );
          req.response.headers.set(HttpHeaders.contentLengthHeader, '${slice.length}');
          req.response.add(slice);
          await req.response.close();
        });

        final proxy = YouTubeStreamProxy(chunkSizeBytes: maxAllowedChunk);
        final client = HttpClient();
        try {
          final uri = await proxy.registerStream(
            key: 'vid123',
            stream: ResolvedAudioStream(
              url: 'http://127.0.0.1:${upstream.port}/videoplayback',
              format: 'MP4',
              bitrateKbps: 128,
              headers: const {'User-Agent': 'TestPlayer/1.0'},
              contentLength: payload.length,
              mimeType: 'audio/mp4',
            ),
          );

          // 1. Unbounded GET from ExoPlayer -> 200 OK with full payload via bounded chunks
          final fullReq = await client.getUrl(uri);
          final fullRes = await fullReq.close();
          expect(fullRes.statusCode, HttpStatus.ok);
          expect(fullRes.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
          expect(fullRes.headers.contentType?.mimeType, 'audio/mp4');
          final fullBytes = await fullRes.expand((chunk) => chunk).toList();
          expect(fullBytes, payload);

          // 2. Seek Range GET -> 206 Partial Content with exact slice
          final rangeReq = await client.getUrl(uri);
          rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=500-999');
          final rangeRes = await rangeReq.close();
          expect(rangeRes.statusCode, HttpStatus.partialContent);
          expect(
            rangeRes.headers.value(HttpHeaders.contentRangeHeader),
            'bytes 500-999/1500',
          );
          final rangeBytes = await rangeRes.expand((chunk) => chunk).toList();
          expect(rangeBytes, payload.sublist(500, 1000));

          // 3. Upstream 403 surfaces cleanly as 502 Bad Gateway before headers commit
          rejectNextUpstream = true;
          final errReq = await client.getUrl(uri);
          final errRes = await errReq.close();
          expect(errRes.statusCode, HttpStatus.badGateway);
          await errRes.drain<void>();
        } finally {
          client.close(force: true);
          await proxy.close();
          await upstream.close(force: true);
        }
      }, _RealHttpOverrides());
    });

    test('YouTubeMusicService resolves direct VISIONOS stream with visitorData and caches result', () async {
      var visitorCalls = 0;
      var playerCalls = 0;

      final service = YouTubeMusicService.forTesting(
        httpClient: MockClient((request) async {
          if (request.url.path.contains('/youtubei/v1/visitor_id')) {
            visitorCalls++;
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'VISITOR_TOKEN_123'},
              }),
              200,
            );
          }
          if (request.url.path.contains('/youtubei/v1/player')) {
            playerCalls++;
            expect(request.headers['X-Goog-Visitor-Id'], 'VISITOR_TOKEN_123');
            final payload = jsonDecode(request.body) as Map<String, dynamic>;
            final clientCtx =
                (payload['context'] as Map<String, dynamic>)['client']
                    as Map<String, dynamic>;
            expect(clientCtx['clientName'], 'VISIONOS');
            expect(clientCtx['visitorData'], 'VISITOR_TOKEN_123');
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'itag': 139,
                      'mimeType': 'audio/mp4; codecs="mp4a.40.5"',
                      'bitrate': 50307,
                      'contentLength': '533020',
                      'url': 'https://rr8.googlevideo.com/videoplayback?itag=139',
                    },
                    {
                      'itag': 251,
                      'mimeType': 'audio/webm; codecs="opus"',
                      'bitrate': 140639,
                      'contentLength': '1494223',
                      'url': 'https://rr8.googlevideo.com/videoplayback?itag=251',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('Not found', 404);
        }),
      );

      final resolved = await service.resolveAudioStream(
        'J7TXbQZJcYk',
        quality: StreamQuality.high,
      );
      expect(resolved.url, 'https://rr8.googlevideo.com/videoplayback?itag=251');
      expect(resolved.format, 'WEBM');
      expect(resolved.mimeType, 'audio/webm');
      expect(resolved.bitrateKbps, 141);
      expect(resolved.contentLength, 1494223);
      expect(resolved.requiresProxy, isFalse);

      // Cached stream hit avoids duplicate network requests
      final cached = await service.resolveAudioStream(
        'J7TXbQZJcYk',
        quality: StreamQuality.high,
      );
      expect(cached.url, resolved.url);
      expect(visitorCalls, 1);
      expect(playerCalls, 1);
    });

    test('SongRepository.removeMissingSongs preserves ytm:// and https:// songs', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = SongRepository(db);

      await repo.upsertSongs([
        Song(
          id: 'ytm_1',
          title: 'Online Track',
          artist: 'Artist',
          album: 'YouTube Music',
          albumArtist: 'Artist',
          genre: 'Pop',
          year: 2026,
          trackNumber: 0,
          discNumber: 0,
          duration: 180000,
          filePath: 'ytm://abc123',
          fileName: 'abc123.webm',
          format: 'YTM',
          bitrate: 160,
          sampleRate: 48000,
          fileSize: 0,
          artworkPath: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
          dateAdded: DateTime.now(),
          playCount: 0,
          isFavorite: false,
        ),
        Song(
          id: 'missing_local',
          title: 'Gone File',
          artist: 'Artist',
          album: 'Local',
          albumArtist: 'Artist',
          genre: 'Pop',
          year: 2026,
          trackNumber: 0,
          discNumber: 0,
          duration: 180000,
          filePath: '/nonexistent/path/gone.mp3',
          fileName: 'gone.mp3',
          format: 'MP3',
          bitrate: 320,
          sampleRate: 44100,
          fileSize: 1000,
          artworkPath: null,
          dateAdded: DateTime.now(),
          playCount: 0,
          isFavorite: false,
        ),
      ]);

      final removedCount = await repo.removeMissingSongs();
      expect(removedCount, 1);

      final remaining = await repo.getAllSongs();
      expect(remaining.length, 1);
      expect(remaining.first.id, 'ytm_1');

      await db.close();
    });
  });
}

class _FakeYouTubeAuthBridge implements YouTubeAuthBridge {
  _FakeYouTubeAuthBridge({this.loginResult});

  final Map<String, String>? loginResult;
  bool cookiesCleared = false;

  @override
  Future<Map<String, String>?> startWebViewLogin() async => loginResult;

  @override
  Future<void> clearCookies() async {
    cookiesCleared = true;
  }
}

class _RealHttpOverrides extends HttpOverrides {}
