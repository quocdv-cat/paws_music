import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/lyrics/lrclib_service.dart';
import 'package:paws_music/core/services/metadata/song_credits_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeSong({
  required String id,
  required String title,
  required String artist,
  String album = 'Test Album',
  String albumArtist = 'Album Artist',
  int duration = 180000,
  String filePath = 'ytm://test123',
  String fileName = 'test123.webm',
  String format = 'YTM',
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: albumArtist,
    genre: 'Pop',
    year: 2025,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: filePath,
    fileName: fileName,
    format: format,
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: null,
    playCount: 0,
    isFavorite: false,
  );
}

Uint8List _buildId3v23Tag(List<(String id, List<int> payload)> frames) {
  final frameBytes = <int>[];
  for (final (id, payload) in frames) {
    final len = payload.length;
    frameBytes.addAll(ascii.encode(id));
    frameBytes.addAll([
      (len >> 24) & 0xFF,
      (len >> 16) & 0xFF,
      (len >> 8) & 0xFF,
      len & 0xFF,
    ]);
    frameBytes.addAll([0, 0]);
    frameBytes.addAll(payload);
  }
  final tagSize = frameBytes.length;
  final hdr = [
    0x49, 0x44, 0x33, // "ID3"
    3, 0, // v2.3.0
    0, // flags
    (tagSize >> 21) & 0x7F,
    (tagSize >> 14) & 0x7F,
    (tagSize >> 7) & 0x7F,
    tagSize & 0x7F,
  ];
  return Uint8List.fromList([...hdr, ...frameBytes, 0xFF, 0xFB]);
}

Uint8List _id3TextPayload(String text) {
  return Uint8List.fromList([0x03, ...utf8.encode(text)]);
}

Uint8List _buildFlacWithVorbisComments(List<String> comments) {
  final vc = <int>[];
  final vendor = utf8.encode('PawsTest');
  void writeU32LE(int v) {
    vc.addAll([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  }

  writeU32LE(vendor.length);
  vc.addAll(vendor);
  writeU32LE(comments.length);
  for (final c in comments) {
    final bytes = utf8.encode(c);
    writeU32LE(bytes.length);
    vc.addAll(bytes);
  }
  final blockLen = vc.length;
  return Uint8List.fromList([
    0x66, 0x4C, 0x61, 0x43, // "fLaC"
    0x80 | 4, // last block + VORBIS_COMMENT (4)
    (blockLen >> 16) & 0xFF,
    (blockLen >> 8) & 0xFF,
    blockLen & 0xFF,
    ...vc,
  ]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('paws_auto_lyrics_credits_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Auto-Fetch Lyrics', () {
    test('LyricsRepository auto-fetches from LrcLib when missing, caches locally, and deduplicates requests', () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        if (request.url.path == '/api/get') {
          return http.Response(
            jsonEncode({
              'syncedLyrics': '[00:01.00] Line one\n[00:05.00] Line two',
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final repo = LyricsRepository(
        lrcLibService: LrcLibService(client: client),
        autoFetchByDefault: true,
        lyricsDirProvider: () async => Directory(p.join(tempDir.path, 'lyrics')),
      );
      addTearDown(repo.close);

      final song = _makeSong(
        id: 'ytm_sugar',
        title: 'Maroon 5 - Sugar (Official Audio) | Skyline Beats',
        artist: 'Skyline Beats',
      );

      // Concurrent callers share one HTTP lookup
      final results = await Future.wait([
        repo.getLyricsForSong(song),
        repo.getLyricsForSong(song),
      ]);

      expect(httpCalls, 1);
      expect(results[0], isNotNull);
      expect(results[0]!.isSynced, isTrue);
      expect(results[0]!.lines.first.text, 'Line one');

      // Cached on disk -> second lookup makes 0 network calls
      final cachedAgain = await repo.getLyricsForSong(song);
      expect(cachedAgain, isNotNull);
      expect(httpCalls, 1);
    });

    test('negative cache suppresses repeated lookups for missing tracks until refreshFromLrcLib', () async {
      var httpCalls = 0;
      var returnLyrics = false;
      final client = MockClient((request) async {
        httpCalls++;
        if (returnLyrics && request.url.path == '/api/get') {
          return http.Response(
            jsonEncode({'plainLyrics': 'Found after retry'}),
            200,
          );
        }
        if (request.url.path == '/api/get') {
          return http.Response('{}', 404);
        }
        return http.Response('[]', 200);
      });

      final repo = LyricsRepository(
        lrcLibService: LrcLibService(client: client),
        autoFetchByDefault: true,
        lyricsDirProvider: () async => Directory(p.join(tempDir.path, 'lyrics')),
      );
      addTearDown(repo.close);

      final song = _makeSong(
        id: 'missing_track',
        title: 'Unknown Track',
        artist: 'Unknown Indie',
      );

      expect(await repo.getLyricsForSong(song), isNull);
      final callsAfterFirstAttempt = httpCalls;
      expect(callsAfterFirstAttempt, greaterThan(0));

      // Repeat call hits negative cache without extra network requests
      expect(await repo.getLyricsForSong(song), isNull);
      expect(httpCalls, callsAfterFirstAttempt);

      // Explicit refresh clears negative cache
      returnLyrics = true;
      final refreshed = await repo.refreshFromLrcLib(song);
      expect(refreshed, isNotNull);
      expect(refreshed!.lines.single.text, 'Found after retry');
    });

    test('LrcLibService falls back to split Artist - Title when YouTube uploader is channel name', () async {
      final queried = <Uri>[];
      final client = MockClient((request) async {
        queried.add(request.url);
        if (request.url.path == '/api/get' &&
            request.url.queryParameters['artist_name'] == 'Maroon 5' &&
            request.url.queryParameters['track_name'] == 'Sugar') {
          return http.Response(
            jsonEncode({'syncedLyrics': '[00:02.00] Sugar yes please'}),
            200,
          );
        }
        if (request.url.path == '/api/get') {
          return http.Response('{}', 404);
        }
        return http.Response('[]', 200);
      });

      final service = LrcLibService(client: client);
      addTearDown(service.close);

      final lyrics = await service.fetchLyrics(
        title: 'Maroon 5 - Sugar (Official Audio) | Random Uploader',
        artist: 'Random Uploader',
      );

      expect(lyrics, '[00:02.00] Sugar yes please');
      expect(
        queried.any(
          (u) =>
              u.queryParameters['artist_name'] == 'Maroon 5' &&
              u.queryParameters['track_name'] == 'Sugar',
        ),
        isTrue,
      );
    });
  });

  group('SongCreditsService Accuracy & Sources', () {
    test('extracts exact producer credits from title/filename and never fabricates writers', () async {
      final svc = SongCreditsService(enableOnlineLookup: false);
      addTearDown(svc.close);

      final song = _makeSong(
        id: 'local_1',
        title: 'DAOBUOCHONGKONG1999 prod. GAZ',
        artist: 'Unknown Artist',
        albumArtist: 'Some Random Album Artist',
        filePath: '',
        fileName: 'DAOBUOCHONGKONG1999 prod. GAZ.mp3',
        format: 'MP3',
      );

      final credits = await svc.resolveCredits(song);
      expect(credits.artists, isEmpty);
      expect(credits.songwriters, isEmpty);
      expect(credits.producers, ['GAZ']);
      expect(credits.dataProvider, '311synd.');
    });

    test('parses ID3v2 TCOM, TEXT, TIPL producer, and TPE1 from local MP3 bytes', () async {
      final mp3File = File(p.join(tempDir.path, 'tagged.mp3'));
      await mp3File.writeAsBytes(
        _buildId3v23Tag([
          ('TPE1', _id3TextPayload('Sơn Tùng M-TP')),
          ('TCOM', _id3TextPayload('Nguyễn Thanh Tùng')),
          ('TEXT', _id3TextPayload('Nguyễn Thanh Tùng')),
          (
            'TIPL',
            _id3TextPayload('producer\u0000Onionn\u0000engineer\u0000Someone'),
          ),
        ]),
      );

      final svc = SongCreditsService(enableOnlineLookup: false);
      addTearDown(svc.close);

      final song = _makeSong(
        id: 'mp3_tag',
        title: 'Chạy Ngay Đi',
        artist: 'Sơn Tùng M-TP',
        filePath: mp3File.path,
        fileName: 'tagged.mp3',
        format: 'MP3',
      );

      final credits = await svc.resolveCredits(song);
      expect(credits.artists, ['Sơn Tùng M-TP']);
      expect(credits.songwriters, ['Nguyễn Thanh Tùng']);
      expect(credits.producers, ['Onionn']);
      expect(credits.dataProvider, '311synd.');
    });

    test('parses FLAC VorbisComment COMPOSER and PRODUCER tags cleanly', () async {
      final flacFile = File(p.join(tempDir.path, 'tagged.flac'));
      await flacFile.writeAsBytes(
        _buildFlacWithVorbisComments([
          'ARTIST=RPT MCK',
          'COMPOSER=Nghiêm Vũ Hoàng Long',
          'PRODUCER=2pillz',
        ]),
      );

      final svc = SongCreditsService(enableOnlineLookup: false);
      addTearDown(svc.close);

      final song = _makeSong(
        id: 'flac_tag',
        title: 'Anh Đã Ổn Hơn',
        artist: 'RPT MCK',
        filePath: flacFile.path,
        fileName: 'tagged.flac',
        format: 'FLAC',
      );

      final credits = await svc.resolveCredits(song);
      expect(credits.artists, ['RPT MCK']);
      expect(credits.songwriters, ['Nghiêm Vũ Hoàng Long']);
      expect(credits.producers, ['2pillz']);
      expect(credits.dataProvider, '311synd.');
    });

    test('resolves YouTube description credits and MusicBrainz recording/work relations', () async {
      final mbClient = MockClient((request) async {
        if (request.url.host == 'musicbrainz.org' &&
            request.url.path == '/ws/2/recording/') {
          return http.Response(
            jsonEncode({
              'recordings': [
                {
                  'id': 'rec-123',
                  'score': 100,
                  'title': 'Sugar',
                  'length': 235000,
                  'artist-credit': [
                    {'name': 'Maroon 5'},
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (request.url.host == 'musicbrainz.org' &&
            request.url.path == '/ws/2/recording/rec-123') {
          return http.Response(
            jsonEncode({
              'relations': [
                {
                  'type': 'producer',
                  'artist': {'name': 'Ammo'},
                },
                {
                  'type': 'performance',
                  'work': {
                    'relations': [
                      {
                        'type': 'composer',
                        'artist': {'name': 'Adam Levine'},
                      },
                      {
                        'type': 'lyricist',
                        'artist': {'name': 'Lukasz Gottwald'},
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final svcWithDesc = SongCreditsService(
        client: mbClient,
        enableOnlineLookup: true,
        ytmDescriptionFetcher: (_) async => '''
Provided to YouTube by Universal Music Group

Sugar · Maroon 5

Composer: Adam Levine, Mike Posner
Producer: Ammo, Cirkut
''',
      );
      addTearDown(svcWithDesc.close);

      final ytmSong = _makeSong(
        id: 'ytm_sugar_1',
        title: 'Maroon 5 - Sugar (Official Audio) | Skyline Beats',
        artist: 'Skyline Beats',
        duration: 235000,
        filePath: 'ytm://09R8_2nJtjg',
      );

      final descCredits = await svcWithDesc.resolveCredits(ytmSong);
      expect(descCredits.artists, contains('Maroon 5'));
      expect(descCredits.songwriters, ['Adam Levine', 'Mike Posner']);
      expect(descCredits.producers, ['Ammo', 'Cirkut']);
      expect(descCredits.dataProvider, '311synd.');

      // MusicBrainz fallback when description has no credit lines
      final svcMbOnly = SongCreditsService(
        client: mbClient,
        enableOnlineLookup: true,
        ytmDescriptionFetcher: (_) async => 'Subscribe for more music!',
      );
      addTearDown(svcMbOnly.close);

      final mbCredits = await svcMbOnly.resolveCredits(
        _makeSong(
          id: 'ytm_sugar_mb',
          title: 'Maroon 5 - Sugar (Official Audio)',
          artist: 'Skyline Beats',
          duration: 235000,
          filePath: 'ytm://mbOnly123',
        ),
      );
      expect(mbCredits.artists, contains('Maroon 5'));
      expect(mbCredits.songwriters, ['Adam Levine', 'Lukasz Gottwald']);
      expect(mbCredits.producers, ['Ammo']);
      expect(mbCredits.dataProvider, '311synd.');
    });

    test('retries once on MusicBrainz 503, prefers studio recording, and ignores medley work links', () async {
      var studioDetailAttempts = 0;
      var liveRecordingRequested = false;

      final client = MockClient((request) async {
        if (request.url.host == 'musicbrainz.org' &&
            request.url.path == '/ws/2/recording/') {
          return http.Response(
            jsonEncode({
              'recordings': [
                {
                  'id': 'rec-live-video',
                  'score': 100,
                  'title': 'Hello',
                  'disambiguation': 'live',
                  'video': true,
                  'length': 295000,
                  'artist-credit': [
                    {'name': 'Adele'},
                  ],
                },
                {
                  'id': 'rec-studio',
                  'score': 100,
                  'title': 'Hello',
                  'disambiguation': '',
                  'video': false,
                  'length': 295493,
                  'artist-credit': [
                    {'name': 'Adele'},
                  ],
                },
              ],
            }),
            200,
          );
        }
        if (request.url.path == '/ws/2/recording/rec-live-video') {
          liveRecordingRequested = true;
          return http.Response('{}', 200);
        }
        if (request.url.path == '/ws/2/recording/rec-studio') {
          studioDetailAttempts++;
          if (studioDetailAttempts == 1) {
            return http.Response('rate limited', 503);
          }
          return http.Response(
            jsonEncode({
              'relations': [
                {
                  'type': 'producer',
                  'artist': {'name': 'Greg Kurstin'},
                },
                {
                  'type': 'performance',
                  'work': {
                    'relations': [
                      {
                        'type': 'writer',
                        'artist': {'name': 'Adele'},
                      },
                      {
                        'type': 'writer',
                        'artist': {'name': 'Greg Kurstin'},
                      },
                    ],
                  },
                },
                {
                  'type': 'medley',
                  'work': {
                    'relations': [
                      {
                        'type': 'writer',
                        'artist': {'name': 'Unrelated Medley Writer'},
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final svc = SongCreditsService(
        client: client,
        enableOnlineLookup: true,
        musicBrainzRequestInterval: Duration.zero,
      );
      addTearDown(svc.close);

      final credits = await svc.lookupMusicBrainzCredits(
        title: 'Hello',
        artist: 'Adele',
        durationMs: 295000,
      );

      expect(liveRecordingRequested, isFalse);
      expect(studioDetailAttempts, 2);
      expect(credits.songwriters, ['Adele', 'Greg Kurstin']);
      expect(credits.producers, ['Greg Kurstin']);
    });
  });
}
