import 'dart:convert';
import 'dart:math';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:paws_music/app.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_watchtime_reporter.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/screens/playlists/playlist_detail_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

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

Song _ytmSong(String videoId, {String? title, String artist = 'YTM Artist'}) =>
    Song(
      id: 'ytm_$videoId',
      title: title ?? 'YTM $videoId',
      artist: artist,
      album: 'YouTube Music',
      albumArtist: artist,
      genre: 'YouTube Music',
      year: 2026,
      trackNumber: 0,
      discNumber: 0,
      duration: 240000,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: null,
      dateAdded: DateTime(2026, 12, 1),
      playCount: 0,
      isFavorite: false,
    );

Song _localSong(String id) => Song(
      id: id,
      title: 'Local $id',
      artist: 'Local Artist',
      album: 'Local Album',
      albumArtist: 'Local Artist',
      genre: 'Indie',
      year: 2026,
      trackNumber: 1,
      discNumber: 1,
      duration: 180000,
      filePath: '/storage/emulated/0/Music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: null,
      dateAdded: DateTime(2026, 12, 1),
      playCount: 0,
      isFavorite: false,
    );

Map<String, dynamic> _responsivePlaylistTrack(
  String videoId,
  String title, {
  String artist = 'Artist',
  String? setVideoId,
  bool setVideoIdInMenu = false,
}) {
  return {
    'musicResponsiveListItemRenderer': {
      'playlistItemData': {
        'videoId': videoId,
        if (setVideoId != null && !setVideoIdInMenu)
          'playlistSetVideoId': setVideoId,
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
                {'text': '3:30'},
              ],
            },
          },
        },
      ],
      if (setVideoId != null && setVideoIdInMenu)
        'menu': {
          'menuRenderer': {
            'items': [
              {
                'menuServiceItemRenderer': {
                  'serviceEndpoint': {
                    'playlistEditEndpoint': {
                      'actions': [
                        {
                          'action': 'ACTION_REMOVE_VIDEO',
                          'removedVideoId': videoId,
                          'setVideoId': setVideoId,
                        },
                      ],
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

Map<String, dynamic> _playerResponseWithTracking({
  String playbackUrl =
      'https://s.youtube.com/api/stats/playback?docid=abc&ei=ei_1',
  String watchtimeUrl =
      'https://s.youtube.com/api/stats/watchtime?docid=abc&ei=ei_1',
  List<int> scheduled = const [10, 20, 30],
  int defaultInterval = 40,
}) {
  return {
    'playbackTracking': {
      'videostatsPlaybackUrl': {'baseUrl': playbackUrl},
      'videostatsWatchtimeUrl': {'baseUrl': watchtimeUrl},
      'videostatsScheduledFlushWalltimeSeconds': scheduled,
      'videostatsDefaultFlushIntervalSeconds': defaultInterval,
    },
  };
}

Map<String, dynamic> _accountMenuResponse({
  required String name,
  String? handle,
  String? avatarUrl,
}) {
  return {
    'actions': [
      {
        'openPopupAction': {
          'popup': {
            'multiPageMenuRenderer': {
              'header': {
                'activeAccountHeaderRenderer': {
                  'accountName': {
                    'runs': [
                      {'text': name},
                    ],
                  },
                  if (handle != null)
                    'channelHandle': {
                      'runs': [
                        {'text': handle},
                      ],
                    },
                  if (avatarUrl != null)
                    'accountPhoto': {
                      'thumbnails': [
                        {'url': avatarUrl},
                      ],
                    },
                },
              },
            },
          },
        },
      },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock(respectInitialIndex: true);

  setUpAll(() {
    justAudioMock.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.example.paws_music/audio_effects'),
      (call) async => {'isHardwareSupported': true},
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.clearCalls();
  });

  group('Batch 2 P1 — YouTubeWatchtimeReporter', () {
    test('generateCpn produces 16-char tokens restricted to A-Za-z0-9-_', () {
      final validPattern = RegExp(r'^[A-Za-z0-9\-_]{16}$');
      final rng = Random(42);
      final generated = <String>{};
      for (var i = 0; i < 50; i++) {
        final cpn = YouTubeWatchtimeReporter.generateCpn(rng);
        expect(cpn.length, 16);
        expect(validPattern.hasMatch(cpn), isTrue, reason: 'Invalid CPN: $cpn');
        generated.add(cpn);
      }
      expect(generated.length, 50);

      // Deterministic with fixed seed
      expect(
        YouTubeWatchtimeReporter.generateCpn(Random(1234)),
        YouTubeWatchtimeReporter.generateCpn(Random(1234)),
      );
    });

    test(
      'initial POST /youtubei/v1/player (WEB_REMIX + optional signatureTimestamp) -> GET videostatsPlaybackUrl with ver=2, c=WEB_REMIX, cpn & auth headers',
      () async {
        const session = YouTubeAccountSession(
          cookie:
              'SAPISID=sapi_wt; __Secure-1PAPISID=sapi1p; __Secure-3PAPISID=sapi3p; SID=sid_wt',
          visitorData: 'VD_WT_1',
          authUser: '1',
        );
        final requests = <http.Request>[];
        var clock = DateTime.utc(2026, 12, 17, 10, 0, 0);

        final client = MockClient((req) async {
          requests.add(req);
          if (req.method == 'POST' && req.url.path.contains('/youtubei/v1/player')) {
            return http.Response(
              jsonEncode(_playerResponseWithTracking()),
              200,
            );
          }
          if (req.method == 'GET' && req.url.path.contains('/api/stats/')) {
            return http.Response('', 204);
          }
          return http.Response('{}', 404);
        });

        final reporter = YouTubeWatchtimeReporter(
          client: client,
          sessionProvider: () async => session,
          sessionEpochProvider: () => 1,
          signatureTimestampProvider: () => 20123,
          clock: () => clock,
          random: Random(7),
          allowInTest: true,
        );

        reporter.onPlaybackState(
          song: _ytmSong('vid_start_1'),
          position: Duration.zero,
          isPlaying: true,
          isCompleted: false,
        );
        await reporter.waitForPendingRequests();

        expect(requests, hasLength(2));

        // 1. POST /youtubei/v1/player
        final playerReq = requests[0];
        expect(playerReq.method, 'POST');
        expect(
          playerReq.url.toString(),
          'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
        );
        expect(playerReq.headers['Cookie'], session.cookie);
        expect(playerReq.headers['Authorization'], startsWith('SAPISIDHASH '));
        expect(playerReq.headers['Origin'], 'https://music.youtube.com');
        expect(playerReq.headers['Referer'], 'https://music.youtube.com/');

        final playerBody = jsonDecode(playerReq.body) as Map<String, dynamic>;
        expect(playerBody['videoId'], 'vid_start_1');
        expect(playerBody['context']?['client']?['clientName'], 'WEB_REMIX');
        expect(playerBody['context']?['client']?['visitorData'], 'VD_WT_1');
        expect(
          playerBody['playbackContext']?['contentPlaybackContext']
              ?['signatureTimestamp'],
          20123,
        );

        // 2. GET videostatsPlaybackUrl
        final playbackReq = requests[1];
        expect(playbackReq.method, 'GET');
        expect(playbackReq.url.path, '/api/stats/playback');
        expect(playbackReq.url.queryParameters['docid'], 'abc');
        expect(playbackReq.url.queryParameters['ver'], '2');
        expect(playbackReq.url.queryParameters['c'], 'WEB_REMIX');
        final cpn = playbackReq.url.queryParameters['cpn'];
        expect(cpn, isNotNull);
        expect(RegExp(r'^[A-Za-z0-9\-_]{16}$').hasMatch(cpn!), isTrue);
        expect(playbackReq.headers['Cookie'], session.cookie);
        expect(playbackReq.headers['Authorization'], startsWith('SAPISIDHASH '));
        expect(playbackReq.headers['Origin'], 'https://music.youtube.com');
        expect(playbackReq.headers['Referer'], 'https://music.youtube.com/');

        // Also verify optional signatureTimestamp omitted when null
        final noStsRequests = <http.Request>[];
        final noStsReporter = YouTubeWatchtimeReporter(
          client: MockClient((req) async {
            noStsRequests.add(req);
            if (req.method == 'POST') {
              return http.Response(
                jsonEncode(_playerResponseWithTracking()),
                200,
              );
            }
            return http.Response('', 204);
          }),
          sessionProvider: () async => session,
          signatureTimestampProvider: () => null,
          allowInTest: true,
        );
        noStsReporter.onTrackChanged(_ytmSong('vid_no_sts'));
        await noStsReporter.waitForPendingRequests();
        final noStsBody =
            jsonDecode(noStsRequests.first.body) as Map<String, dynamic>;
        expect(noStsBody.containsKey('playbackContext'), isFalse);

        reporter.dispose();
        noStsReporter.dispose();
        await reporter.waitForPendingRequests();
        await noStsReporter.waitForPendingRequests();
      },
    );

    test(
      'flushes watchtime at 10s, 20s, 30s, then every 40s (70s, 110s) with cmt, st, et, rt, state=playing',
      () async {
        const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_sched');
        final watchtimeReqs = <http.Request>[];
        var clock = DateTime.utc(2026, 12, 17, 10, 0, 0);

        final reporter = YouTubeWatchtimeReporter(
          client: MockClient((req) async {
            if (req.url.path.contains('/api/stats/watchtime')) {
              watchtimeReqs.add(req);
            }
            return http.Response('', 204);
          }),
          fetchTracking: (videoId, {signatureTimestamp}) async =>
              YouTubePlaybackTracking.fromPlayerResponse(
            _playerResponseWithTracking(),
          ),
          sessionProvider: () async => session,
          sessionEpochProvider: () => 1,
          clock: () => clock,
          random: Random(99),
          allowInTest: true,
        );

        final song = _ytmSong('vid_milestones');
        reporter.onPlaybackState(
          song: song,
          position: Duration.zero,
          isPlaying: true,
          isCompleted: false,
        );

        final flushTriggersAtSec = <int>[];
        for (var sec = 1; sec <= 115; sec++) {
          clock = clock.add(const Duration(seconds: 1));
          final beforeCount = watchtimeReqs.length;
          reporter.onPlaybackState(
            song: song,
            position: Duration(seconds: sec),
            isPlaying: true,
            isCompleted: false,
          );
          await reporter.waitForPendingRequests();
          if (watchtimeReqs.length > beforeCount) {
            flushTriggersAtSec.add(sec);
          }
        }

        expect(flushTriggersAtSec, [10, 20, 30, 70, 110]);
        expect(watchtimeReqs, hasLength(5));

        final expectedRanges = [
          (st: '0.0', et: '10.0', cmt: '10.0', rt: '10.0'),
          (st: '10.0', et: '20.0', cmt: '20.0', rt: '20.0'),
          (st: '20.0', et: '30.0', cmt: '30.0', rt: '30.0'),
          (st: '30.0', et: '70.0', cmt: '70.0', rt: '70.0'),
          (st: '70.0', et: '110.0', cmt: '110.0', rt: '110.0'),
        ];

        final firstCpn = watchtimeReqs.first.url.queryParameters['cpn'];
        for (var i = 0; i < expectedRanges.length; i++) {
          final qp = watchtimeReqs[i].url.queryParameters;
          expect(qp['ver'], '2');
          expect(qp['c'], 'WEB_REMIX');
          expect(qp['cpn'], firstCpn);
          expect(qp['st'], expectedRanges[i].st);
          expect(qp['et'], expectedRanges[i].et);
          expect(qp['cmt'], expectedRanges[i].cmt);
          expect(qp['rt'], expectedRanges[i].rt);
          expect(qp['state'], 'playing');
          expect(qp.containsKey('final'), isFalse);
        }

        reporter.dispose();
        await reporter.waitForPendingRequests();
      },
    );

    test('excludes paused duration from watchtime segments', () async {
      const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_pause');
      final watchtimeReqs = <http.Request>[];
      var clock = DateTime.utc(2026, 12, 17, 10, 0, 0);

      final reporter = YouTubeWatchtimeReporter(
        client: MockClient((req) async {
          if (req.url.path.contains('/api/stats/watchtime')) {
            watchtimeReqs.add(req);
          }
          return http.Response('', 204);
        }),
        fetchTracking: (_, {signatureTimestamp}) async =>
            YouTubePlaybackTracking.fromPlayerResponse(
          _playerResponseWithTracking(),
        ),
        sessionProvider: () async => session,
        clock: () => clock,
        allowInTest: true,
      );

      final song = _ytmSong('vid_pause');
      reporter.onPlaybackState(
        song: song,
        position: Duration.zero,
        isPlaying: true,
        isCompleted: false,
      );

      // Play 0..6s
      for (var sec = 1; sec <= 6; sec++) {
        clock = clock.add(const Duration(seconds: 1));
        reporter.onPlaybackState(
          song: song,
          position: Duration(seconds: sec),
          isPlaying: true,
          isCompleted: false,
        );
      }
      await reporter.waitForPendingRequests();
      expect(watchtimeReqs, isEmpty);

      // Pause for 30s wall-clock time at position 6s -> MUST NOT flush or count
      reporter.onPlaybackState(
        song: song,
        position: const Duration(seconds: 6),
        isPlaying: false,
        isCompleted: false,
      );
      clock = clock.add(const Duration(seconds: 30));
      reporter.onPlaybackState(
        song: song,
        position: const Duration(seconds: 6),
        isPlaying: false,
        isCompleted: false,
      );
      await reporter.waitForPendingRequests();
      expect(watchtimeReqs, isEmpty);

      // Resume at 6s and play 6..9s (total listened = 9s -> still no flush)
      reporter.onPlaybackState(
        song: song,
        position: const Duration(seconds: 6),
        isPlaying: true,
        isCompleted: false,
      );
      for (var sec = 7; sec <= 9; sec++) {
        clock = clock.add(const Duration(seconds: 1));
        reporter.onPlaybackState(
          song: song,
          position: Duration(seconds: sec),
          isPlaying: true,
          isCompleted: false,
        );
      }
      await reporter.waitForPendingRequests();
      expect(watchtimeReqs, isEmpty);

      // Play to 10s -> reaches 10s actual listened time -> flushes
      clock = clock.add(const Duration(seconds: 1));
      reporter.onPlaybackState(
        song: song,
        position: const Duration(seconds: 10),
        isPlaying: true,
        isCompleted: false,
      );
      await reporter.waitForPendingRequests();

      expect(watchtimeReqs, hasLength(1));
      final qp = watchtimeReqs.single.url.queryParameters;
      expect(qp['st'], '0.0,6.0');
      expect(qp['et'], '6.0,10.0');
      expect(qp['cmt'], '10.0');
      expect(qp['rt'], '40.0'); // 6s + 30s pause + 4s real wall time
      expect(qp['state'], 'playing');

      reporter.dispose();
      await reporter.waitForPendingRequests();
    });

    test(
      'seeking backward (now < at) or jumping forward > 5s splits segment without counting skipped seconds',
      () async {
        const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_seek');
        final watchtimeReqs = <http.Request>[];
        var clock = DateTime.utc(2026, 12, 17, 10, 0, 0);

        final reporter = YouTubeWatchtimeReporter(
          client: MockClient((req) async {
            if (req.url.path.contains('/api/stats/watchtime')) {
              watchtimeReqs.add(req);
            }
            return http.Response('', 204);
          }),
          fetchTracking: (_, {signatureTimestamp}) async =>
              YouTubePlaybackTracking.fromPlayerResponse(
            _playerResponseWithTracking(),
          ),
          sessionProvider: () async => session,
          clock: () => clock,
          allowInTest: true,
        );

        final song = _ytmSong('vid_seek');
        reporter.onTrackChanged(song, position: Duration.zero, isPlaying: true);

        // Segment 1: 0s -> 4s (4s listened)
        for (var sec = 1; sec <= 4; sec++) {
          clock = clock.add(const Duration(seconds: 1));
          reporter.onPositionTick(Duration(seconds: sec));
        }

        // Jump forward +21s (> 5s threshold) to 25s: skipped 21s must NOT trigger flush
        clock = clock.add(const Duration(seconds: 1));
        reporter.onPositionTick(const Duration(seconds: 25));
        await reporter.waitForPendingRequests();
        expect(watchtimeReqs, isEmpty);

        // Segment 2: 25s -> 28s (3s listened, cumulative = 7s)
        for (var sec = 26; sec <= 28; sec++) {
          clock = clock.add(const Duration(seconds: 1));
          reporter.onPositionTick(Duration(seconds: sec));
        }
        await reporter.waitForPendingRequests();
        expect(watchtimeReqs, isEmpty);

        // Seek backward to 12s (now < at)
        clock = clock.add(const Duration(seconds: 1));
        reporter.onPositionTick(const Duration(seconds: 12));
        await reporter.waitForPendingRequests();
        expect(watchtimeReqs, isEmpty);

        // Segment 3: 12s -> 15s (3s listened, cumulative = 10s -> triggers first flush!)
        for (var sec = 13; sec <= 15; sec++) {
          clock = clock.add(const Duration(seconds: 1));
          reporter.onPositionTick(Duration(seconds: sec));
        }
        await reporter.waitForPendingRequests();

        expect(watchtimeReqs, hasLength(1));
        final qp = watchtimeReqs.single.url.queryParameters;
        expect(qp['st'], '0.0,25.0,12.0');
        expect(qp['et'], '4.0,28.0,15.0');
        expect(qp['cmt'], '15.0');
        expect(qp['state'], 'playing');

        reporter.dispose();
        await reporter.waitForPendingRequests();
      },
    );

    test(
      'track switch, stop, and completion each send final packet with state=paused and final=1',
      () async {
        const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_final');
        final watchtimeReqs = <http.Request>[];
        var clock = DateTime.utc(2026, 12, 17, 10, 0, 0);

        final reporter = YouTubeWatchtimeReporter(
          client: MockClient((req) async {
            if (req.url.path.contains('/api/stats/watchtime')) {
              watchtimeReqs.add(req);
            }
            return http.Response('', 204);
          }),
          fetchTracking: (videoId, {signatureTimestamp}) async =>
              YouTubePlaybackTracking.fromPlayerResponse(
            _playerResponseWithTracking(
              playbackUrl:
                  'https://s.youtube.com/api/stats/playback?docid=$videoId',
              watchtimeUrl:
                  'https://s.youtube.com/api/stats/watchtime?docid=$videoId',
            ),
          ),
          sessionProvider: () async => session,
          clock: () => clock,
          allowInTest: true,
        );

        // 1. Track switch sends final packet for track A
        final songA = _ytmSong('vid_A');
        final songB = _ytmSong('vid_B');
        final songC = _ytmSong('vid_C');

        reporter.onPlaybackState(
          song: songA,
          position: Duration.zero,
          isPlaying: true,
          isCompleted: false,
        );
        clock = clock.add(const Duration(seconds: 4));
        reporter.onPlaybackState(
          song: songA,
          position: const Duration(seconds: 4),
          isPlaying: true,
          isCompleted: false,
        );
        // Switch to song B
        clock = clock.add(const Duration(seconds: 1));
        reporter.onPlaybackState(
          song: songB,
          position: Duration.zero,
          isPlaying: true,
          isCompleted: false,
        );
        await reporter.waitForPendingRequests();

        expect(watchtimeReqs, hasLength(1));
        expect(watchtimeReqs[0].url.queryParameters['docid'], 'vid_A');
        expect(watchtimeReqs[0].url.queryParameters['state'], 'paused');
        expect(watchtimeReqs[0].url.queryParameters['final'], '1');
        expect(watchtimeReqs[0].url.queryParameters['st'], '0.0');
        expect(watchtimeReqs[0].url.queryParameters['et'], '4.0');

        // 2. Stop sends final packet for track B
        clock = clock.add(const Duration(seconds: 3));
        reporter.onPositionTick(const Duration(seconds: 3));
        reporter.onStopped(position: const Duration(seconds: 3));
        await reporter.waitForPendingRequests();

        expect(watchtimeReqs, hasLength(2));
        expect(watchtimeReqs[1].url.queryParameters['docid'], 'vid_B');
        expect(watchtimeReqs[1].url.queryParameters['state'], 'paused');
        expect(watchtimeReqs[1].url.queryParameters['final'], '1');
        expect(watchtimeReqs[1].url.queryParameters['st'], '0.0');
        expect(watchtimeReqs[1].url.queryParameters['et'], '3.0');

        // 3. Completion sends final packet for track C
        reporter.onPlaybackState(
          song: songC,
          position: Duration.zero,
          isPlaying: true,
          isCompleted: false,
        );
        clock = clock.add(const Duration(seconds: 5));
        reporter.onPlaybackState(
          song: songC,
          position: const Duration(seconds: 5),
          isPlaying: true,
          isCompleted: false,
        );
        clock = clock.add(const Duration(seconds: 2));
        reporter.onPlaybackState(
          song: songC,
          position: const Duration(seconds: 7),
          isPlaying: false,
          isCompleted: true,
        );
        await reporter.waitForPendingRequests();

        expect(watchtimeReqs, hasLength(3));
        expect(watchtimeReqs[2].url.queryParameters['docid'], 'vid_C');
        expect(watchtimeReqs[2].url.queryParameters['state'], 'paused');
        expect(watchtimeReqs[2].url.queryParameters['final'], '1');
        expect(watchtimeReqs[2].url.queryParameters['st'], '0.0');
        expect(watchtimeReqs[2].url.queryParameters['et'], '7.0');

        // Switching to a local song should not report local track
        reporter.onTrackChanged(_localSong('loc_1'));
        await reporter.waitForPendingRequests();
        expect(watchtimeReqs, hasLength(3));

        reporter.dispose();
        await reporter.waitForPendingRequests();
      },
    );

    test(
      'changing sessionEpoch mid-track immediately cancels reporting and sends zero further packets',
      () async {
        const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_epoch');
        var epoch = 1;
        final playbackReqs = <http.Request>[];
        final watchtimeReqs = <http.Request>[];
        var clock = DateTime.utc(2026, 12, 17, 10, 0, 0);

        final reporter = YouTubeWatchtimeReporter(
          client: MockClient((req) async {
            if (req.url.path.contains('/api/stats/playback')) {
              playbackReqs.add(req);
            } else if (req.url.path.contains('/api/stats/watchtime')) {
              watchtimeReqs.add(req);
            }
            return http.Response('', 204);
          }),
          fetchTracking: (_, {signatureTimestamp}) async =>
              YouTubePlaybackTracking.fromPlayerResponse(
            _playerResponseWithTracking(),
          ),
          sessionProvider: () async => session,
          sessionEpochProvider: () => epoch,
          clock: () => clock,
          allowInTest: true,
        );

        final song = _ytmSong('vid_epoch');
        reporter.onTrackChanged(song, position: Duration.zero, isPlaying: true);
        await reporter.waitForPendingRequests();
        expect(playbackReqs, hasLength(1));

        // Listen 5s under epoch 1
        for (var sec = 1; sec <= 5; sec++) {
          clock = clock.add(const Duration(seconds: 1));
          reporter.onPositionTick(Duration(seconds: sec));
        }

        // Session epoch changes mid-track (e.g., sign-out or switchChannel)
        epoch = 2;

        // Continue ticking past 10s, 20s, then complete and stop -> ZERO watchtime packets!
        for (var sec = 6; sec <= 25; sec++) {
          clock = clock.add(const Duration(seconds: 1));
          reporter.onPositionTick(Duration(seconds: sec));
        }
        reporter.onPlaybackState(
          song: song,
          position: const Duration(seconds: 26),
          isPlaying: false,
          isCompleted: true,
        );
        reporter.onStopped(position: const Duration(seconds: 26));
        reporter.dispose();
        await reporter.waitForPendingRequests();

        expect(watchtimeReqs, isEmpty);
      },
    );
  });

  group('Batch 2 P1 — InnerTube Library Mutations & Playlist Stamp', () {
    const session = YouTubeAccountSession(
      cookie: 'SAPISID=sapi_mut; SID=sid_mut',
      visitorData: 'VD_MUT',
    );

    test(
      'setLikeStatus hits like/like, like/removelike, and like/dislike with {"target": {"videoId": ...}}',
      () async {
        final captured = <({String path, Map<String, dynamic> body})>[];
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            captured.add((
              path: req.url.path,
              body: jsonDecode(req.body) as Map<String, dynamic>,
            ));
            return http.Response(jsonEncode({'status': 'STATUS_SUCCEEDED'}), 200);
          }),
        );
        addTearDown(innerTube.close);

        await innerTube.setLikeStatus(session, 'vid_like_1', YtmLikeStatus.like);
        await innerTube.setLikeStatus(
          session,
          'vid_like_1',
          YtmLikeStatus.indifferent,
        );
        await innerTube.setLikeStatus(
          session,
          'vid_like_1',
          YtmLikeStatus.dislike,
        );

        expect(captured, hasLength(3));
        expect(captured[0].path, endsWith('/youtubei/v1/like/like'));
        expect(captured[0].body['target'], {'videoId': 'vid_like_1'});

        expect(captured[1].path, endsWith('/youtubei/v1/like/removelike'));
        expect(captured[1].body['target'], {'videoId': 'vid_like_1'});

        expect(captured[2].path, endsWith('/youtubei/v1/like/dislike'));
        expect(captured[2].body['target'], {'videoId': 'vid_like_1'});
      },
    );

    test(
      'playlist/create strips < and > from title and returns created playlistId; playlist/delete sends normalized playlistId',
      () async {
        final captured = <({String path, Map<String, dynamic> body})>[];
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            captured.add((path: req.url.path, body: body));
            if (req.url.path.endsWith('/playlist/create')) {
              return http.Response(
                jsonEncode({
                  'status': 'STATUS_SUCCEEDED',
                  'playlistId': 'PL_CREATED_99',
                }),
                200,
              );
            }
            return http.Response(jsonEncode({'status': 'STATUS_SUCCEEDED'}), 200);
          }),
        );
        addTearDown(innerTube.close);

        final createdId = await innerTube.createPlaylist(
          session,
          ' <Chill> & <Lo-Fi> ',
          description: 'Late night mix',
          privacyStatus: 'UNLISTED',
          videoIds: ['vid_1', 'vid_2'],
        );
        expect(createdId, 'PL_CREATED_99');

        await innerTube.deletePlaylist(session, 'VLPL_CREATED_99');

        expect(captured, hasLength(2));
        expect(captured[0].path, endsWith('/youtubei/v1/playlist/create'));
        expect(captured[0].body['title'], 'Chill & Lo-Fi');
        expect(captured[0].body['description'], 'Late night mix');
        expect(captured[0].body['privacyStatus'], 'UNLISTED');
        expect(captured[0].body['videoIds'], ['vid_1', 'vid_2']);

        expect(captured[1].path, endsWith('/youtubei/v1/playlist/delete'));
        expect(captured[1].body['playlistId'], 'PL_CREATED_99');
      },
    );

    test(
      'browse/edit_playlist handles ACTION_ADD_VIDEO + DEDUPE_OPTION_SKIP with >200 chunking, ACTION_REMOVE_VIDEO, and ACTION_MOVE_VIDEO_BEFORE',
      () async {
        final captured = <({String path, Map<String, dynamic> body})>[];
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            captured.add((path: req.url.path, body: body));
            return http.Response(jsonEncode({'status': 'STATUS_SUCCEEDED'}), 200);
          }),
        );
        addTearDown(innerTube.close);

        // 1. Add 450 tracks -> must chunk into 3 requests (200, 200, 50)
        final manyVideos = List<String>.generate(450, (i) => 'vid_$i');
        await innerTube.addTracksToPlaylist(session, 'VLPL_BULK', manyVideos);

        expect(captured, hasLength(3));
        final batchSizes = captured
            .map((c) => (c.body['actions'] as List<dynamic>).length)
            .toList();
        expect(batchSizes, [200, 200, 50]);

        for (final req in captured) {
          expect(req.path, endsWith('/youtubei/v1/browse/edit_playlist'));
          expect(req.body['playlistId'], 'PL_BULK');
        }
        final firstAction =
            (captured[0].body['actions'] as List<dynamic>).first
                as Map<String, dynamic>;
        expect(firstAction, {
          'action': 'ACTION_ADD_VIDEO',
          'addedVideoId': 'vid_0',
          'dedupeOption': 'DEDUPE_OPTION_SKIP',
        });
        final lastAction =
            (captured[2].body['actions'] as List<dynamic>).last
                as Map<String, dynamic>;
        expect(lastAction['addedVideoId'], 'vid_449');

        // 2. Remove video with setVideoId
        captured.clear();
        await innerTube.removeTrackFromPlaylist(
          session,
          'VLPL_BULK',
          'vid_10',
          'SET_VID_10',
        );
        expect(captured, hasLength(1));
        expect(captured.single.path, endsWith('/youtubei/v1/browse/edit_playlist'));
        expect(captured.single.body['playlistId'], 'PL_BULK');
        expect(captured.single.body['actions'], [
          {
            'action': 'ACTION_REMOVE_VIDEO',
            'removedVideoId': 'vid_10',
            'setVideoId': 'SET_VID_10',
          },
        ]);

        // 3. Move video before successor AND move to end (successor == null)
        captured.clear();
        await innerTube.moveTrackInPlaylist(
          session,
          'VLPL_BULK',
          'SET_VID_5',
          'SET_VID_1',
        );
        await innerTube.moveTrackInPlaylist(
          session,
          'PL_BULK',
          'SET_VID_5',
          null,
        );
        expect(captured, hasLength(2));
        expect(captured[0].body['actions'], [
          {
            'action': 'ACTION_MOVE_VIDEO_BEFORE',
            'setVideoId': 'SET_VID_5',
            'movedVideoIdSuccessor': 'SET_VID_1',
          },
        ]);
        expect(captured[1].body['actions'], [
          {
            'action': 'ACTION_MOVE_VIDEO_BEFORE',
            'setVideoId': 'SET_VID_5',
          },
        ]);
      },
    );

    test(
      'all write mutations throw YouTubeInnerTubeException when status lacks SUCCEEDED',
      () async {
        final innerTube = YouTubeInnerTubeService(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({'status': 'STATUS_FAILED'}),
              200,
            ),
          ),
        );
        addTearDown(innerTube.close);

        await expectLater(
          innerTube.setLikeStatus(session, 'v1', YtmLikeStatus.like),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        await expectLater(
          innerTube.createPlaylist(session, 'Test'),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        await expectLater(
          innerTube.deletePlaylist(session, 'PL1'),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        await expectLater(
          innerTube.addTracksToPlaylist(session, 'PL1', ['v1']),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        await expectLater(
          innerTube.removeTrackFromPlaylist(session, 'PL1', 'v1', 'SET1'),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        await expectLater(
          innerTube.moveTrackInPlaylist(session, 'PL1', 'SET1', 'SET2'),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
      },
    );

    test(
      'Playlist Stamp caches page-1 stamp + setVideoId map, hits cache on page 1 only when unchanged, and re-paginates when stamp changes',
      () async {
        var page1Calls = 0;
        var page2Calls = 0;
        var version = 1;
        Map<String, dynamic>? lastRemovePayload;

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (req.url.path.endsWith('/browse/edit_playlist')) {
              lastRemovePayload = body;
              return http.Response(
                jsonEncode({'status': 'STATUS_SUCCEEDED'}),
                200,
              );
            }
            if (body['browseId'] == 'VLPL_STAMP') {
              page1Calls++;
              if (version == 1) {
                return _jsonResponse(
                  {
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
                      'items': [
                        _responsivePlaylistTrack(
                          'vid_p1',
                          'Page 1 Song',
                          setVideoId: 'SET_P1_V1',
                        ),
                      ],
                    },
                    'continuationContents': {
                      'musicShelfContinuation': {
                        'continuations': [
                          {
                            'nextContinuationData': {
                              'continuation': 'tok_stamp_p2_v1',
                            },
                          },
                        ],
                      },
                    },
                  },
                );
              } else {
                // Version 2: header song count and first track changed -> new stamp!
                return _jsonResponse(
                  {
                    'header': {
                      'musicResponsiveHeaderRenderer': {
                        'secondSubtitle': {
                          'runs': [
                            {'text': '3 songs'},
                          ],
                        },
                      },
                    },
                    'contents': {
                      'items': [
                        _responsivePlaylistTrack(
                          'vid_p1_new',
                          'New Page 1 Song',
                          setVideoId: 'SET_P1_V2',
                        ),
                      ],
                    },
                    'continuationContents': {
                      'musicShelfContinuation': {
                        'continuations': [
                          {
                            'nextContinuationData': {
                              'continuation': 'tok_stamp_p2_v2',
                            },
                          },
                        ],
                      },
                    },
                  },
                );
              }
            }

            if (body['continuation'] == 'tok_stamp_p2_v1') {
              page2Calls++;
              return _jsonResponse(
                {
                  'continuationContents': {
                    'items': [
                      _responsivePlaylistTrack(
                        'vid_p2',
                        'Page 2 Song',
                        setVideoId: 'SET_P2_V1',
                        setVideoIdInMenu: true,
                      ),
                    ],
                  },
                },
              );
            }
            if (body['continuation'] == 'tok_stamp_p2_v2') {
              page2Calls++;
              return _jsonResponse(
                {
                  'continuationContents': {
                    'items': [
                      _responsivePlaylistTrack(
                        'vid_p2',
                        'Page 2 Song',
                        setVideoId: 'SET_P2_V2',
                      ),
                      _responsivePlaylistTrack(
                        'vid_p3',
                        'Page 3 Song',
                        setVideoId: 'SET_P3_V2',
                      ),
                    ],
                  },
                },
              );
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

        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );

        // Fetch #1: paginates page 1 + page 2, caches stamp & setVideoId map
        final tracks1 = await backend.getPlaylistTracks(session, 'VLPL_STAMP');
        expect(page1Calls, 1);
        expect(page2Calls, 1);
        expect(tracks1.map((s) => s.id).toList(), ['ytm_vid_p1', 'ytm_vid_p2']);
        expect(backend.getSetVideoId('VLPL_STAMP', 'vid_p1'), 'SET_P1_V1');
        expect(backend.getSetVideoId('PL_STAMP', 'vid_p2'), 'SET_P2_V1');

        // Fetch #2: stamp matches -> requests ONLY page 1 (page2Calls stays 1) and returns full 2-track list
        final tracks2 = await backend.getPlaylistTracks(
          session,
          'VLPL_STAMP',
          forceRefresh: true,
        );
        expect(page1Calls, 2);
        expect(page2Calls, 1);
        expect(tracks2.map((s) => s.id).toList(), ['ytm_vid_p1', 'ytm_vid_p2']);
        expect(backend.getSetVideoId('PL_STAMP', 'vid_p2'), 'SET_P2_V1');

        // Fetch #3: playlist changed -> stamp differs -> re-paginates page 1 + page 2
        version = 2;
        final tracks3 = await backend.getPlaylistTracks(
          session,
          'VLPL_STAMP',
          forceRefresh: true,
        );
        expect(page1Calls, 3);
        expect(page2Calls, 2);
        expect(
          tracks3.map((s) => s.id).toList(),
          ['ytm_vid_p1_new', 'ytm_vid_p2', 'ytm_vid_p3'],
        );
        expect(backend.getSetVideoId('PL_STAMP', 'vid_p1_new'), 'SET_P1_V2');
        expect(backend.getSetVideoId('PL_STAMP', 'vid_p3'), 'SET_P3_V2');

        // Verify backend.removeTrackFromPlaylist auto-resolves cached setVideoId when omitted
        await backend.removeTrackFromPlaylist(
          'VLPL_STAMP',
          'ytm://vid_p3',
          session: session,
        );
        expect(lastRemovePayload?['playlistId'], 'PL_STAMP');
        expect(lastRemovePayload?['actions'], [
          {
            'action': 'ACTION_REMOVE_VIDEO',
            'removedVideoId': 'vid_p3',
            'setVideoId': 'SET_P3_V2',
          },
        ]);
      },
    );
  });

  group('Batch 2 P1 — History, Brand Channels & switchChannel Rollback', () {
    const personalSession = YouTubeAccountSession(
      cookie: 'SAPISID=sapi_ch; SID=sid_ch',
      visitorData: 'VD_CH',
      dataSyncId: '900111222||',
      accountName: 'Personal User',
      accountHandle: '@personal',
    );

    test('getHistory parses FEmusic_history into YtmHistorySection groups', () async {
      String? requestedBrowseId;
      final innerTube = YouTubeInnerTubeService(
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          requestedBrowseId = body['browseId'] as String?;
          return _jsonResponse(
            {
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
                                  'title': {
                                    'runs': [
                                      {'text': 'Today'},
                                    ],
                                  },
                                  'contents': [
                                    _responsivePlaylistTrack(
                                      'hist_1',
                                      'Morning Jazz',
                                      artist: 'Miles',
                                    ),
                                    _responsivePlaylistTrack(
                                      'hist_2',
                                      'Coffee Beats',
                                      artist: 'Nujabes',
                                    ),
                                  ],
                                },
                              },
                              {
                                'musicShelfRenderer': {
                                  'title': {
                                    'runs': [
                                      {'text': 'Yesterday'},
                                    ],
                                  },
                                  'contents': [
                                    _responsivePlaylistTrack(
                                      'hist_3',
                                      'Night Drive',
                                      artist: 'Kavinsky',
                                    ),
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
            },
          );
        }),
      );
      addTearDown(innerTube.close);

      final sections = await innerTube.getHistory(personalSession);
      expect(requestedBrowseId, 'FEmusic_history');
      expect(sections, hasLength(2));
      expect(sections[0].title, 'Today');
      expect(
        sections[0].tracks.map((s) => s.id).toList(),
        ['ytm_hist_1', 'ytm_hist_2'],
      );
      expect(sections[0].tracks.first.artist, 'Miles');
      expect(sections[1].title, 'Yesterday');
      expect(sections[1].tracks.map((s) => s.id).toList(), ['ytm_hist_3']);
    });

    test(
      'getAccountChannels parses Personal and Brand accounts from account/accounts_list',
      () async {
        String? requestedPath;
        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            requestedPath = req.url.path;
            return http.Response(
              jsonEncode({
                'actions': [
                  {
                    'getMultiPageMenuAction': {
                      'menu': {
                        'multiPageMenuRenderer': {
                          'sections': [
                            {
                              'accountSectionListRenderer': {
                                'contents': [
                                  {
                                    'accountItemSectionRenderer': {
                                      'contents': [
                                        {
                                          'accountItemRenderer': {
                                            'accountName': {
                                              'simpleText': 'Personal User',
                                            },
                                            'channelHandle': {
                                              'simpleText': '@personal',
                                            },
                                            'accountPhoto': {
                                              'thumbnails': [
                                                {'url': 'https://img/p.jpg'},
                                              ],
                                            },
                                            'isSelected': true,
                                            'serviceEndpoint': {
                                              'selectActiveIdentityEndpoint': {
                                                'supportedTokens': [
                                                  {
                                                    'datasyncIdToken': {
                                                      'datasyncIdToken':
                                                          '900111222||',
                                                    },
                                                  },
                                                ],
                                              },
                                            },
                                          },
                                        },
                                        {
                                          'accountItemRenderer': {
                                            'accountName': {
                                              'runs': [
                                                {'text': 'Paws Studio Brand'},
                                              ],
                                            },
                                            'channelHandle': {
                                              'runs': [
                                                {'text': '@pawsstudio'},
                                              ],
                                            },
                                            'accountPhoto': {
                                              'thumbnails': [
                                                {'url': 'https://img/b.jpg'},
                                              ],
                                            },
                                            'isSelected': false,
                                            'serviceEndpoint': {
                                              'selectActiveIdentityEndpoint': {
                                                'supportedTokens': [
                                                  {
                                                    'pageIdToken': {
                                                      'pageId': '1084756192',
                                                    },
                                                  },
                                                  {
                                                    'datasyncIdToken': {
                                                      'datasyncIdToken':
                                                          '1084756192||900111222',
                                                    },
                                                  },
                                                ],
                                              },
                                            },
                                          },
                                        },
                                        {
                                          'accountItemRenderer': {
                                            'accountName': {
                                              'simpleText': 'Disabled Channel',
                                            },
                                            'isDisabled': true,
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
              }),
              200,
            );
          }),
        );
        addTearDown(innerTube.close);

        final channels = await innerTube.getAccountChannels(personalSession);
        expect(requestedPath, endsWith('/youtubei/v1/account/accounts_list'));
        expect(channels, hasLength(2));

        expect(channels[0].name, 'Personal User');
        expect(channels[0].handle, '@personal');
        expect(channels[0].avatarUrl, 'https://img/p.jpg');
        expect(channels[0].pageId, isNull);
        expect(channels[0].dataSyncId, '900111222||');
        expect(channels[0].isSelected, isTrue);

        expect(channels[1].name, 'Paws Studio Brand');
        expect(channels[1].handle, '@pawsstudio');
        expect(channels[1].avatarUrl, 'https://img/b.jpg');
        expect(channels[1].pageId, '1084756192');
        expect(channels[1].dataSyncId, '1084756192||900111222');
        expect(channels[1].isSelected, isFalse);
      },
    );

    test(
      'switchChannel updates pageId/dataSyncId, bumps sessionEpoch & invalidates caches on success; rolls back cleanly WITHOUT bumping sessionEpoch on failure',
      () async {
        var shouldFailAccountInfo = true;
        var likedBrowseCalls = 0;
        String? lastPageIdHeader;

        final secureStore = InMemoryYouTubeSecureStorage();
        final authSvc = YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: secureStore,
        );
        await authSvc.saveSession(personalSession);

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/account/account_menu')) {
              lastPageIdHeader = req.headers['X-Goog-PageId'];
              if (shouldFailAccountInfo) {
                return http.Response('{"error":"server failure"}', 500);
              }
              return http.Response(
                jsonEncode(
                  _accountMenuResponse(
                    name: 'Paws Studio Verified',
                    handle: '@pawsstudio',
                    avatarUrl: 'https://img/brand_verified.jpg',
                  ),
                ),
                200,
              );
            }
            if (req.url.path.endsWith('/browse')) {
              likedBrowseCalls++;
              return _jsonResponse(
                {
                  'contents': {
                    'items': [
                      _responsivePlaylistTrack(
                        'liked_$likedBrowseCalls',
                        'Liked Track $likedBrowseCalls',
                      ),
                    ],
                  },
                },
              );
            }
            return http.Response('{}', 200);
          }),
          delayFn: (_) async {},
        );
        addTearDown(innerTube.close);

        final musicSvc = YouTubeMusicService.forTesting();
        addTearDown(musicSvc.dispose);

        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );

        final epochsSeen = <int>[];
        final epochSub = backend.sessionEpochStream.listen(epochsSeen.add);
        addTearDown(epochSub.cancel);

        final updatedSessions = <YouTubeAccountSession>[];
        final sessionSub =
            backend.sessionUpdatedStream.listen(updatedSessions.add);
        addTearDown(sessionSub.cancel);

        // Prime user liked cache before switching
        await backend.getLikedSongs(personalSession);
        expect(likedBrowseCalls, 1);

        final initialEpoch = backend.sessionEpoch;
        const brandChannel = YtmAccountChannel(
          name: 'Paws Studio Brand',
          handle: '@pawsstudio',
          avatarUrl: 'https://img/b.jpg',
          pageId: '1084756192',
          dataSyncId: '1084756192||900111222',
        );

        // 1. Failure path: getAccountInfo fails -> rollback, sessionEpoch unchanged!
        await expectLater(
          backend.switchChannel(brandChannel),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        expect(lastPageIdHeader, '1084756192');
        expect(backend.sessionEpoch, initialEpoch);
        expect(epochsSeen, isEmpty);
        expect(updatedSessions, isEmpty);

        final afterFailCurrent = await backend.currentSession();
        expect(afterFailCurrent?.pageId, isNull);
        expect(afterFailCurrent?.dataSyncId, '900111222||');
        expect(afterFailCurrent?.accountName, 'Personal User');

        final afterFailPersisted = await authSvc.loadSession();
        expect(afterFailPersisted?.pageId, isNull);
        expect(afterFailPersisted?.dataSyncId, '900111222||');

        // Cache was NOT invalidated on failed switch
        await backend.getLikedSongs(personalSession);
        expect(likedBrowseCalls, 1);

        // 2. Success path: getAccountInfo succeeds -> persists, bumps sessionEpoch, invalidates caches
        shouldFailAccountInfo = false;
        final switched = await backend.switchChannel(brandChannel);
        await Future<void>.delayed(Duration.zero);

        expect(switched.pageId, '1084756192');
        expect(switched.dataSyncId, '1084756192||900111222');
        expect(switched.accountName, 'Paws Studio Verified');
        expect(switched.accountHandle, '@pawsstudio');
        expect(switched.avatarUrl, 'https://img/brand_verified.jpg');
        expect(backend.sessionEpoch, initialEpoch + 1);
        expect(epochsSeen, [initialEpoch + 1]);
        expect(updatedSessions, hasLength(1));
        expect(updatedSessions.single.pageId, '1084756192');

        final persistedAfterSwitch = await authSvc.loadSession();
        expect(persistedAfterSwitch?.pageId, '1084756192');
        expect(persistedAfterSwitch?.dataSyncId, '1084756192||900111222');

        // User cache was invalidated -> next getLikedSongs hits network again
        await backend.getLikedSongs(switched);
        expect(likedBrowseCalls, 2);
      },
    );
  });

  group('Batch 2 P1 — ServerQueue Parser, 60s Handoff Guard & Integration Hooks',
      () {
    test(
      'parseServerQueue & getServerQueue parse unwrapped + wrapped renderers, selectedIndex, and watchedAt',
      () async {
        const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_q');
        Map<String, dynamic>? capturedBody;

        final payload = {
          'contents': {
            'singleColumnMusicWatchNextResultsRenderer': {
              'tabbedRenderer': {
                'watchNextTabbedResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'musicQueueRenderer': {
                            'lastWatchTimestamp': {'seconds': '1766000000'},
                            'content': {
                              'playlistPanelRenderer': {
                                'contents': [
                                  // Unwrapped entry
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'q_vid_0',
                                      'title': {
                                        'runs': [
                                          {'text': 'Unwrapped Track'},
                                        ],
                                      },
                                      'longBylineText': {
                                        'runs': [
                                          {'text': 'Artist Zero'},
                                          {'text': ' • '},
                                          {
                                            'text': 'Album Zero',
                                            'navigationEndpoint': {
                                              'browseEndpoint': {
                                                'browseId': 'MPREb_album0',
                                              },
                                            },
                                          },
                                        ],
                                      },
                                      'lengthText': {
                                        'runs': [
                                          {'text': '3:20'},
                                        ],
                                      },
                                      'selected': false,
                                    },
                                  },
                                  // Wrapped primaryRenderer entry (selected!)
                                  {
                                    'playlistPanelVideoWrapperRenderer': {
                                      'primaryRenderer': {
                                        'playlistPanelVideoRenderer': {
                                          'videoId': 'q_vid_1',
                                          'title': {
                                            'runs': [
                                              {'text': 'Wrapped Selected Track'},
                                            ],
                                          },
                                          'shortBylineText': {
                                            'runs': [
                                              {'text': 'Artist One'},
                                            ],
                                          },
                                          'lengthText': {
                                            'runs': [
                                              {'text': '4:15'},
                                            ],
                                          },
                                          'selected': true,
                                        },
                                      },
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
        };

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/youtubei/v1/next')) {
              capturedBody = jsonDecode(req.body) as Map<String, dynamic>;
              return _jsonResponse(payload);
            }
            return http.Response('{}', 404);
          }),
        );
        addTearDown(innerTube.close);

        final queue = await innerTube.getServerQueue(session);
        expect(capturedBody?['watchNextType'], 'WATCH_NEXT_TYPE_GET_QUEUE');
        expect(capturedBody?['enablePersistentPlaylistPanel'], isTrue);
        expect(capturedBody?['isAudioOnly'], isTrue);

        expect(queue, isNotNull);
        expect(queue!.tracks, hasLength(2));
        expect(queue.tracks[0].id, 'ytm_q_vid_0');
        expect(queue.tracks[0].title, 'Unwrapped Track');
        expect(queue.tracks[0].artist, 'Artist Zero');
        expect(queue.tracks[0].album, 'Album Zero');
        expect(queue.tracks[0].duration, 200000);

        expect(queue.tracks[1].id, 'ytm_q_vid_1');
        expect(queue.tracks[1].title, 'Wrapped Selected Track');
        expect(queue.tracks[1].artist, 'Artist One');
        expect(queue.tracks[1].duration, 255000);

        expect(queue.selectedIndex, 1);
        expect(
          queue.watchedAt,
          DateTime.fromMillisecondsSinceEpoch(1766000000 * 1000, isUtc: true),
        );

        // Also check integer lastWatchTimestamp.seconds and default selectedIndex = 0
        final intTsQueue = YouTubeInnerTubeService.parseServerQueue({
          'musicQueueRenderer': {
            'lastWatchTimestamp': {'seconds': 1766000500},
            'content': {
              'playlistPanelRenderer': {
                'contents': [
                  {
                    'playlistPanelVideoRenderer': {
                      'videoId': 'q_only',
                      'title': {'simpleText': 'Only Track'},
                    },
                  },
                ],
              },
            },
          },
        });
        expect(intTsQueue?.selectedIndex, 0);
        expect(
          intTsQueue?.watchedAt,
          DateTime.fromMillisecondsSinceEpoch(1766000500 * 1000, isUtc: true),
        );
      },
    );

    test(
      'ServerQueueHandoffGuard enforces 60s anti-self-pull, idle state, 60s cooldown, and distinct track checks',
      () {
        const validSession = YouTubeAccountSession(cookie: 'SAPISID=sapi_ok');
        final now = DateTime.utc(2026, 12, 17, 15, 0, 0);
        final localLastPlayed = now.subtract(const Duration(minutes: 5));
        final otherSong = _ytmSong('remote_track');
        final currentSong = _ytmSong('local_track');

        YtmServerQueue queueAt(DateTime watchedAt, {Song? selected}) {
          return YtmServerQueue(
            tracks: [selected ?? otherSong],
            selectedIndex: 0,
            watchedAt: watchedAt,
          );
        }

        const idleState = PlayerStateModel(
          currentSong: null,
          isPlaying: false,
          processingState: ProcessingState.idle,
        );

        // 1. Valid: idle + > 60s newer + cooldown >= 60s + different track -> ACCEPTS
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: validSession,
            handoffEnabled: true,
            playerState: PlayerStateModel(
              currentSong: currentSong,
              isPlaying: false,
              processingState: ProcessingState.ready,
            ),
            serverQueue: queueAt(
              localLastPlayed.add(const Duration(seconds: 61)),
            ),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: now.subtract(const Duration(seconds: 60)),
            now: now,
          ),
          isTrue,
        );

        // 2. Rejects when watchedAt is <= 60s newer than local playback (exact 60s boundary & older)
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: validSession,
            handoffEnabled: true,
            playerState: idleState,
            serverQueue: queueAt(
              localLastPlayed.add(const Duration(seconds: 60)),
            ),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: null,
            now: now,
          ),
          isFalse,
        );
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: validSession,
            handoffEnabled: true,
            playerState: idleState,
            serverQueue: queueAt(
              localLastPlayed.subtract(const Duration(seconds: 10)),
            ),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: null,
            now: now,
          ),
          isFalse,
        );

        // 3. Rejects when player is playing, buffering, loading, or transitioning
        for (final busyState in [
          const PlayerStateModel(
            isPlaying: true,
            processingState: ProcessingState.ready,
          ),
          const PlayerStateModel(
            isPlaying: false,
            processingState: ProcessingState.buffering,
          ),
          const PlayerStateModel(
            isPlaying: false,
            processingState: ProcessingState.loading,
          ),
          const PlayerStateModel(
            isPlaying: false,
            processingState: ProcessingState.idle,
            isTransitioningTrack: true,
          ),
        ]) {
          expect(
            ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
              session: validSession,
              handoffEnabled: true,
              playerState: busyState,
              serverQueue: queueAt(now),
              lastLocalPlaybackAt: localLastPlayed,
              lastCheckedAt: null,
              now: now,
            ),
            isFalse,
          );
        }

        // 4. Rejects when cooldown < 60s
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: validSession,
            handoffEnabled: true,
            playerState: idleState,
            serverQueue: queueAt(now),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: now.subtract(const Duration(seconds: 59)),
            now: now,
          ),
          isFalse,
        );

        // 5. Rejects when selected track equals currentSong
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: validSession,
            handoffEnabled: true,
            playerState: PlayerStateModel(
              currentSong: currentSong,
              isPlaying: false,
              processingState: ProcessingState.ready,
            ),
            serverQueue: queueAt(now, selected: _ytmSong('local_track')),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: null,
            now: now,
          ),
          isFalse,
        );

        // 6. Rejects when unsigned or handoff disabled
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: null,
            handoffEnabled: true,
            playerState: idleState,
            serverQueue: queueAt(now),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: null,
            now: now,
          ),
          isFalse,
        );
        expect(
          ServerQueueHandoffGuard.shouldOfferServerQueueHandoff(
            session: validSession,
            handoffEnabled: false,
            playerState: idleState,
            serverQueue: queueAt(now),
            lastLocalPlaybackAt: localLastPlayed,
            lastCheckedAt: null,
            now: now,
          ),
          isFalse,
        );
      },
    );

    test(
      'AudioPlayerService.loadQueuePaused loads queue at startIndex paused without auto-play & SettingsRepository persists sync flags',
      () async {
        final player = AudioPlayerService.instance;
        await player.ensureInitialized();
        await player.clearQueue();
        justAudioMock.clearCalls();

        final q = [_localSong('h1'), _localSong('h2'), _localSong('h3')];
        await player.loadQueuePaused(q, startIndex: 1);

        expect(player.currentState.queue.map((s) => s.id).toList(), [
          'h1',
          'h2',
          'h3',
        ]);
        expect(player.currentState.currentIndex, 1);
        expect(player.currentState.currentSong?.id, 'h2');
        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);

        await player.clearQueue();

        // SettingsRepository & sync providers defaults & persistence
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final container = ProviderContainer(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
        );
        addTearDown(() async {
          container.dispose();
          await db.close();
        });

        final repo = container.read(settingsRepositoryProvider);
        expect(await container.read(ytmSyncHistoryProvider.future), isTrue);
        expect(
          await container.read(ytmServerQueueHandoffProvider.future),
          isTrue,
        );
        expect(await repo.getYtmLastLocalPlaybackAt(), isNull);

        await container.read(ytmSyncHistoryProvider.notifier).setEnabled(false);
        await container
            .read(ytmServerQueueHandoffProvider.notifier)
            .setEnabled(false);
        final ts = DateTime.utc(2026, 12, 17, 16, 30, 0);
        await repo.setYtmLastLocalPlaybackAt(ts);

        expect(await repo.getYtmSyncHistory(), isFalse);
        expect(await repo.getYtmServerQueueHandoff(), isFalse);
        expect(await repo.getYtmLastLocalPlaybackAt(), ts);
      },
    );

    test(
      'ytmLikedStatusProvider performs optimistic toggle with rollback on mutation failure',
      () async {
        const session = YouTubeAccountSession(cookie: 'SAPISID=sapi_opt');
        var failNext = true;

        final authSvc = YouTubeAuthService(
          bridge: _FakeAuthBridge(),
          secureStorage: InMemoryYouTubeSecureStorage(),
        );
        await authSvc.saveSession(session);

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            if (req.url.path.endsWith('/like/like') ||
                req.url.path.endsWith('/like/removelike')) {
              if (failNext) {
                return http.Response(
                  jsonEncode({'status': 'STATUS_FAILED'}),
                  200,
                );
              }
              return http.Response(
                jsonEncode({'status': 'STATUS_SUCCEEDED'}),
                200,
              );
            }
            return http.Response(jsonEncode({'contents': {}}), 200);
          }),
        );
        addTearDown(innerTube.close);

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
          ],
        );
        addTearDown(container.dispose);

        await container.read(ytmAccountProvider.future);
        final track = _ytmSong('opt_vid');

        expect(
          container.read(ytmLikedStatusProvider.notifier).isSongLiked(track),
          isFalse,
        );

        // Failure -> rolls back cleanly to unliked
        await expectLater(
          container.read(ytmLikedStatusProvider.notifier).toggleLike(track),
          throwsA(isA<YouTubeInnerTubeException>()),
        );
        expect(
          container.read(ytmLikedStatusProvider.notifier).isSongLiked(track),
          isFalse,
        );

        // Success -> stays liked
        failNext = false;
        final liked =
            await container.read(ytmLikedStatusProvider.notifier).toggleLike(track);
        expect(liked, isTrue);
        expect(
          container.read(ytmLikedStatusProvider.notifier).isSongLiked(track),
          isTrue,
        );
      },
    );

    test('YouTubeWatchtimeReporter uses clientVersionProvider when fetching tracking directly', () async {
      Map<String, dynamic>? capturedPlayerBody;
      final reporter = YouTubeWatchtimeReporter(
        client: MockClient((req) async {
          if (req.url.path.contains('/youtubei/v1/player')) {
            capturedPlayerBody = jsonDecode(req.body) as Map<String, dynamic>;
            return _jsonResponse({
              'playbackTracking': {
                'videostatsPlaybackUrl': {
                  'baseUrl': 'https://s.youtube.com/api/stats/playback?docid=cv',
                },
                'videostatsWatchtimeUrl': {
                  'baseUrl': 'https://s.youtube.com/api/stats/watchtime?docid=cv',
                },
              },
            });
          }
          return http.Response('', 204);
        }),
        sessionProvider: () async => const YouTubeAccountSession(
          cookie: 'SAPISID=sapi_cv; __Secure-3PAPISID=3p_cv',
          visitorData: 'VD_CV',
          dataSyncId: '123||',
        ),
        clientVersionProvider: () async => '1.20990202.00.00',
        random: Random(1),
      );
      addTearDown(reporter.dispose);

      reporter.onPlaybackState(
        song: _ytmSong('cv_vid'),
        position: Duration.zero,
        isPlaying: true,
        isCompleted: false,
      );
      await reporter.waitForPendingRequests();

      expect(capturedPlayerBody, isNotNull);
      expect(
        capturedPlayerBody!['context']['client']['clientVersion'],
        '1.20990202.00.00',
      );
    });

    testWidgets(
      'YtmPlaylistDetailScreen reorder invokes moveTrackInYtmPlaylist and rolls back on failure',
      (tester) async {
        const session = YouTubeAccountSession(
          cookie: 'SAPISID=sapi_reord; __Secure-3PAPISID=3p_reord',
          visitorData: 'VD_REORD',
          dataSyncId: '123||',
        );
        final recordedEditActions = <Map<String, dynamic>>[];
        var failEdit = false;

        final innerTube = YouTubeInnerTubeService(
          client: MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (req.url.path.contains('/youtubei/v1/browse/edit_playlist')) {
              final actions = (body['actions'] as List<dynamic>)
                  .cast<Map<String, dynamic>>();
              recordedEditActions.addAll(actions);
              if (failEdit) {
                return _jsonResponse({'status': 'STATUS_FAILED'});
              }
              return _jsonResponse({'status': 'STATUS_SUCCEEDED'});
            }
            if (req.url.path.contains('/youtubei/v1/browse')) {
              return _jsonResponse({
                'contents': {
                  'twoColumnBrowseResultsRenderer': {
                    'secondaryContents': {
                      'sectionListRenderer': {
                        'contents': [
                          {
                            'musicPlaylistShelfRenderer': {
                              'contents': [
                                _responsivePlaylistTrack(
                                  'r_vid_1',
                                  'Track One',
                                  setVideoId: 'SET_1',
                                ),
                                _responsivePlaylistTrack(
                                  'r_vid_2',
                                  'Track Two',
                                  setVideoId: 'SET_2',
                                ),
                                _responsivePlaylistTrack(
                                  'r_vid_3',
                                  'Track Three',
                                  setVideoId: 'SET_3',
                                ),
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
        final backend = YouTubeBackend(
          authService: authSvc,
          innerTubeService: innerTube,
          musicService: musicSvc,
          connectivityChecker: () async => true,
        );

        const playlist = YtmPlaylistInfo(
          id: 'PL_EDIT_1',
          browseId: 'VLPL_EDIT_1',
          title: 'Editable Mix',
          subtitle: '3 songs',
          isEditable: true,
        );

        tester.view.physicalSize = const Size(800, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              youtubeBackendProvider.overrideWithValue(backend),
              ytmPreferStudioAudioProvider.overrideWith(
                () => _StaticPreferStudioNotifier(false),
              ),
            ],
            child: const MaterialApp(
              home: YtmPlaylistDetailScreen(playlist: playlist),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Track One'), findsOneWidget);
        expect(find.text('Track Two'), findsOneWidget);
        expect(find.text('Track Three'), findsOneWidget);
        expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(3));

        // Ensure first track's more button is visible and tap "Move down"
        final moreButtons = find.byTooltip('Track options');
        await tester.ensureVisible(moreButtons.first);
        await tester.tap(moreButtons.first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Move down'));
        await tester.pumpAndSettle();

        expect(recordedEditActions, hasLength(1));
        expect(recordedEditActions.single['action'], 'ACTION_MOVE_VIDEO_BEFORE');
        expect(recordedEditActions.single['setVideoId'], 'SET_1');
        expect(recordedEditActions.single['movedVideoIdSuccessor'], 'SET_3');

        // Failure case -> shows SnackBar and rolls back order
        failEdit = true;
        await tester.ensureVisible(find.byTooltip('Track options').first);
        await tester.tap(find.byTooltip('Track options').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Move down'));
        await tester.pumpAndSettle();

        expect(find.textContaining('Failed to reorder'), findsOneWidget);
        final y1 = tester.getTopLeft(find.text('Track One')).dy;
        final y2 = tester.getTopLeft(find.text('Track Two')).dy;
        expect(y1, lessThan(y2));
      },
    );
  });
}

class _StaticPreferStudioNotifier extends YtmPreferStudioAudioNotifier {
  _StaticPreferStudioNotifier(this._value);
  final bool _value;

  @override
  Future<bool> build() async => _value;
}
