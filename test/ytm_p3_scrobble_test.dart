import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/playback_tracker.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/scrobble/scrobble_service.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _song(String id, {int duration = 180000}) => Song(
      id: id,
      title: 'Title $id',
      artist: 'Artist $id',
      album: 'Album $id',
      albumArtist: 'Artist $id',
      genre: 'Pop',
      year: 2025,
      trackNumber: 1,
      discNumber: 1,
      duration: duration,
      filePath: '/music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 1000,
      artworkPath: null,
      dateAdded: DateTime(2026, 12, 1),
      playCount: 0,
      isFavorite: false,
    );

class _RecordingScrobbleService extends ScrobbleService {
  _RecordingScrobbleService() : super(secureStorage: InMemoryYouTubeSecureStorage());

  final List<String> nowPlaying = [];
  final List<String> scrobbles = [];

  @override
  Future<void> onTrackStarted(Song song) async {
    nowPlaying.add(song.id);
  }

  @override
  Future<void> onTrackScrobbleEligible(
    Song song, {
    required DateTime listenedAt,
  }) async {
    scrobbles.add(song.id);
  }
}

class _ThrowingScrobbleService extends ScrobbleService {
  _ThrowingScrobbleService()
      : super(secureStorage: InMemoryYouTubeSecureStorage());

  @override
  Future<void> onTrackStarted(Song song) => throw StateError('boom');

  @override
  Future<void> onTrackScrobbleEligible(
    Song song, {
    required DateTime listenedAt,
  }) =>
      throw StateError('boom');
}

class _SpyStorage extends InMemoryYouTubeSecureStorage {
  final Map<String, String> written = {};

  @override
  Future<void> write(String key, String value) async {
    written[key] = value;
    await super.write(key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final justAudioMock = JustAudioTestMock();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    AudioPlayerService.instance;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });

  group('eligibility rule', () {
    test('tracks shorter than 30s never scrobble', () {
      expect(
        ScrobbleService.isEligibleForScrobble(
            durationMs: 29999, listenedMs: 29999),
        isFalse,
      );
      expect(
        ScrobbleService.shouldScrobble(durationMs: 10000, listenedMs: 10000),
        isFalse,
      );
    });

    test('40s track scrobbles at 20s (50%)', () {
      expect(ScrobbleService.computeScrobbleThresholdMs(40000), 20000);
      expect(
        ScrobbleService.isEligibleForScrobble(
            durationMs: 40000, listenedMs: 19999),
        isFalse,
      );
      expect(
        ScrobbleService.isEligibleForScrobble(
            durationMs: 40000, listenedMs: 20000),
        isTrue,
      );
    });

    test('10 minute track scrobbles at 240s (4 minute cap), not 300s', () {
      expect(ScrobbleService.computeScrobbleThresholdMs(600000), 240000);
      expect(
        ScrobbleService.isEligibleForScrobble(
            durationMs: 600000, listenedMs: 239999),
        isFalse,
      );
      expect(
        ScrobbleService.isEligibleForScrobble(
            durationMs: 600000, listenedMs: 240000),
        isTrue,
      );
    });
  });

  group('PlaybackTracker scrobble integration', () {
    late AppDatabase db;
    late HistoryRepository historyRepo;
    late PlaybackPositionRepository positionRepo;
    late StreamController<PlayerStateModel> controller;
    var fakeNow = DateTime(2026, 12, 5, 10);

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      historyRepo = HistoryRepository(db);
      positionRepo = PlaybackPositionRepository(db);
      controller = StreamController<PlayerStateModel>.broadcast();
      fakeNow = DateTime(2026, 12, 5, 10);
    });

    tearDown(() async {
      await controller.close();
      await db.close();
    });

    PlaybackTracker makeTracker(ScrobbleService? service) {
      final tracker = PlaybackTracker(
        playerService: AudioPlayerService.instance,
        historyRepository: historyRepo,
        playbackPositionRepository: positionRepo,
        database: db,
        scrobbleService: service,
        stateStreamOverride: controller.stream,
        clock: () => fakeNow,
      );
      tracker.start();
      addTearDown(tracker.dispose);
      return tracker;
    }

    Future<void> emit(Song song, int posSec, {required bool playing}) async {
      controller.add(PlayerStateModel(
        currentSong: song,
        isPlaying: playing,
        position: Duration(seconds: posSec),
        duration: Duration(milliseconds: song.duration),
      ));
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }

    test('fires Now Playing on start and scrobbles exactly once at 50%, '
        'ignoring pauses and seeks', () async {
      final service = _RecordingScrobbleService();
      makeTracker(service);
      final song = _song('s1', duration: 40000); // threshold = 20s

      await emit(song, 0, playing: true);
      expect(service.nowPlaying, ['s1']);
      expect(service.scrobbles, isEmpty);

      // Play 10s.
      fakeNow = fakeNow.add(const Duration(seconds: 10));
      await emit(song, 10, playing: true);
      expect(service.scrobbles, isEmpty);

      // Pause 5 minutes; must not count.
      fakeNow = fakeNow.add(const Duration(minutes: 5));
      await emit(song, 10, playing: false);
      expect(service.scrobbles, isEmpty);

      // Resume.
      fakeNow = fakeNow.add(const Duration(seconds: 1));
      await emit(song, 10, playing: true);

      // Seek jump forward to 35s: not counted as listening.
      fakeNow = fakeNow.add(const Duration(seconds: 1));
      await emit(song, 35, playing: true);
      expect(service.scrobbles, isEmpty);

      // Play 9 more seconds => listened 19s -> not yet.
      fakeNow = fakeNow.add(const Duration(seconds: 9));
      await emit(song, 38, playing: true); // +3s
      expect(service.scrobbles, isEmpty);

      // Continue until >= 20s listened total.
      fakeNow = fakeNow.add(const Duration(seconds: 1));
      await emit(song, 39, playing: true);
      fakeNow = fakeNow.add(const Duration(seconds: 1));
      await emit(song, 39, playing: true);
      // Listened so far: 10 + 3 + 1 = 14s; need 6 more via a second pass.
      expect(service.scrobbles, isEmpty);

      // Seek back to 0 and listen continuously in 1s steps.
      fakeNow = fakeNow.add(const Duration(seconds: 1));
      await emit(song, 0, playing: true);
      for (var i = 1; i <= 7; i++) {
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await emit(song, i, playing: true);
      }
      expect(service.scrobbles, ['s1']);

      // More listening never re-scrobbles.
      for (var i = 8; i <= 12; i++) {
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await emit(song, i, playing: true);
      }
      expect(service.scrobbles, ['s1']);
      expect(service.nowPlaying, ['s1']);
    });

    test('short (<30s) tracks never scrobble; song change resets session',
        () async {
      final service = _RecordingScrobbleService();
      makeTracker(service);
      final short = _song('short', duration: 20000);
      await emit(short, 0, playing: true);
      for (var i = 1; i <= 20; i++) {
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await emit(short, i, playing: true);
      }
      expect(service.scrobbles, isEmpty);

      final next = _song('next', duration: 40000);
      await emit(next, 0, playing: true);
      expect(service.nowPlaying, ['short', 'next']);
      for (var i = 1; i <= 20; i++) {
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await emit(next, i, playing: true);
      }
      expect(service.scrobbles, ['next']);
    });

    test('scrobble service exceptions never break the tracker', () async {
      final tracker = makeTracker(_ThrowingScrobbleService());
      final song = _song('boom', duration: 40000);
      await emit(song, 0, playing: true);
      for (var i = 1; i <= 25; i++) {
        fakeNow = fakeNow.add(const Duration(seconds: 1));
        await emit(song, i, playing: true);
      }
      expect(tracker.currentListenedMs, greaterThanOrEqualTo(20000));
    });
  });

  group('Last.fm & ListenBrainz HTTP', () {
    late Directory tmp;
    late _SpyStorage storage;
    late File queueFile;
    late AppDatabase db;

    SettingsRepository makeSettingsRepo() => SettingsRepository(
          database: db,
          albumRepository: AlbumRepository(db),
          artistRepository: ArtistRepository(db),
          playlistRepository: PlaylistRepository(db),
        );

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('scrobble_test_');
      queueFile = File('${tmp.path}/scrobble_queue.json');
      storage = _SpyStorage();
      db = AppDatabase.forTesting(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    ScrobbleService makeService(
      http.Client client, {
      YouTubeSecureStorage? store,
    }) =>
        ScrobbleService(
          secureStorage: store ?? storage,
          httpClient: client,
          queueFileResolver: () async => queueFile,
        );

    Future<void> configureBoth(ScrobbleService s) async {
      await s.saveLastFmCredentials(
        apiKey: 'KEY123',
        apiSecret: 'SECRET456',
        sessionKey: 'SK789',
        username: 'alice',
      );
      await s.saveListenBrainzToken('LBTOKEN-abc');
    }

    test('api_sig is md5 of sorted k+v (excluding format) + secret', () {
      final params = {
        'method': 'track.scrobble',
        'artist': 'Cher',
        'track': 'Believe',
        'timestamp': '1700000000',
        'api_key': 'K',
        'sk': 'S',
        'format': 'json',
      };
      final expected = md5
          .convert(utf8.encode(
            'api_keyK'
            'artistCher'
            'methodtrack.scrobble'
            'skS'
            'timestamp1700000000'
            'trackBelieve'
            'SECRET',
          ))
          .toString();
      expect(ScrobbleService.computeLastFmSignature(params, 'SECRET'),
          expected);
    });

    test('Last.fm updateNowPlaying + scrobble requests and ListenBrainz '
        'payloads are well formed', () async {
      final requests = <http.Request>[];
      final client = MockClient((req) async {
        requests.add(req);
        return http.Response('{}', 200);
      });
      final service = makeService(client);
      await configureBoth(service);

      final song = _song('x', duration: 200000);
      await service.onTrackStarted(song);
      expect(requests.length, 2);

      final lfmNow =
          requests.firstWhere((r) => r.url.host == 'ws.audioscrobbler.com');
      expect(lfmNow.method, 'POST');
      expect(lfmNow.url.toString(), 'https://ws.audioscrobbler.com/2.0/');
      final f = lfmNow.bodyFields;
      expect(f['method'], 'track.updateNowPlaying');
      expect(f['artist'], 'Artist x');
      expect(f['track'], 'Title x');
      expect(f['album'], 'Album x');
      expect(f['duration'], '200');
      expect(f['api_key'], 'KEY123');
      expect(f['sk'], 'SK789');
      expect(f['format'], 'json');
      expect(f.containsKey('timestamp'), isFalse);
      expect(
        f['api_sig'],
        ScrobbleService.computeLastFmSignature(f, 'SECRET456'),
      );

      final lbNow =
          requests.firstWhere((r) => r.url.host == 'api.listenbrainz.org');
      expect(lbNow.url.toString(),
          'https://api.listenbrainz.org/1/submit-listens');
      expect(lbNow.headers['Authorization'], 'Token LBTOKEN-abc');
      expect(lbNow.headers['Content-Type'], contains('application/json'));
      final nowJson = jsonDecode(lbNow.body) as Map<String, dynamic>;
      expect(nowJson['listen_type'], 'playing_now');
      final nowMeta = ((nowJson['payload'] as List).first
          as Map<String, dynamic>)['track_metadata'] as Map<String, dynamic>;
      expect(nowMeta['artist_name'], 'Artist x');
      expect(nowMeta['track_name'], 'Title x');
      expect(nowMeta['release_name'], 'Album x');
      expect(((nowJson['payload'] as List).first as Map)
          .containsKey('listened_at'), isFalse);

      requests.clear();
      await service.onTrackScrobbleEligible(
        song,
        listenedAt: DateTime.fromMillisecondsSinceEpoch(1700000000 * 1000),
      );
      final lfmScrobble =
          requests.firstWhere((r) => r.url.host == 'ws.audioscrobbler.com');
      final sf = lfmScrobble.bodyFields;
      expect(sf['method'], 'track.scrobble');
      expect(sf['timestamp'], '1700000000');
      expect(sf['artist'], 'Artist x');
      expect(sf['track'], 'Title x');
      expect(sf['album'], 'Album x');
      expect(sf['duration'], '200');
      expect(sf['sk'], 'SK789');
      expect(sf['format'], 'json');
      expect(sf['api_sig'],
          ScrobbleService.computeLastFmSignature(sf, 'SECRET456'));

      final lbSingle =
          requests.firstWhere((r) => r.url.host == 'api.listenbrainz.org');
      expect(lbSingle.headers['Authorization'], 'Token LBTOKEN-abc');
      final singleJson = jsonDecode(lbSingle.body) as Map<String, dynamic>;
      expect(singleJson['listen_type'], 'single');
      final entry =
          (singleJson['payload'] as List).first as Map<String, dynamic>;
      expect(entry['listened_at'], 1700000000);
      expect((entry['track_metadata'] as Map)['artist_name'], 'Artist x');
      expect(await service.pendingCount(), 0);
    });

    test('disabled targets and missing credentials are skipped', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response('{}', 200);
      });
      final service = ScrobbleService(
        secureStorage: storage,
        httpClient: client,
        queueFileResolver: () async => queueFile,
        isLastFmEnabled: () async => false,
        isListenBrainzEnabled: () async => true,
      );
      await configureBoth(service);
      await service.onTrackStarted(_song('y'));
      expect(calls, 1); // only ListenBrainz
    });

    test('offline failure persists to JSON queue, survives recreation and '
        'flushes when network recovers', () async {
      var online = false;
      final seen = <http.Request>[];
      final client = MockClient((req) async {
        if (!online) throw const SocketException('offline');
        seen.add(req);
        return http.Response('{}', 200);
      });
      final service = makeService(client);
      await configureBoth(service);

      await service.submitScrobble(
        artist: 'A',
        track: 'T',
        album: 'Al',
        durationSec: 200,
        listenedAtUnix: 1700000000,
      );
      expect(await service.pendingCount(), 2); // lastfm + listenbrainz
      expect(queueFile.existsSync(), isTrue);
      final raw = queueFile.readAsStringSync();
      expect(raw, isNot(contains('SECRET456')));
      expect(raw, isNot(contains('SK789')));
      expect(raw, isNot(contains('LBTOKEN-abc')));

      // Recreated service reads the same on-disk queue.
      final recreated = makeService(client);
      final pending = await recreated.pendingScrobbles();
      expect(pending.map((p) => p.target).toSet(), {'lastfm', 'listenbrainz'});
      expect(pending.first.listenedAtUnix, 1700000000);

      // Still offline: flush keeps entries and bumps retryCount.
      expect(await recreated.flushOfflineQueue(), 0);
      final afterFail = await recreated.pendingScrobbles();
      expect(afterFail.length, 2);
      expect(afterFail.every((p) => p.retryCount == 1), isTrue);

      online = true;
      expect(await recreated.flushOfflineQueue(), 2);
      expect(await recreated.pendingCount(), 0);
      expect(seen.length, 2);
      expect(seen.any((r) => r.bodyFields['timestamp'] == '1700000000'),
          isTrue);
    });

    test('5xx / 429 are queued; 400 and 401 are dropped as permanent',
        () async {
      var status = 503;
      final client = MockClient((req) async => http.Response('{}', status));
      final service = makeService(client);
      await service.saveListenBrainzToken('LB');

      await service.submitScrobble(
          artist: 'A', track: 'T', listenedAtUnix: 1700000000);
      expect(await service.pendingCount(), 1);

      status = 429;
      expect(await service.flushOfflineQueue(), 0);
      expect(await service.pendingCount(), 1);

      status = 401;
      expect(await service.flushOfflineQueue(), 0);
      expect(await service.pendingCount(), 0); // permanently rejected

      status = 400;
      await service.submitScrobble(
          artist: 'A', track: 'T', listenedAtUnix: 1700000001);
      expect(await service.pendingCount(), 0);
    });

    test('queue is capped at 500 entries', () async {
      final client = MockClient((req) async => http.Response('', 500));
      final service = makeService(client);
      await service.saveListenBrainzToken('LB');
      for (var i = 0; i < 505; i++) {
        await service.submitScrobble(
            artist: 'A', track: 'T$i', listenedAtUnix: 1700000000 + i);
      }
      final pending = await service.pendingScrobbles();
      expect(pending.length, ScrobbleService.maxQueueEntries);
      expect(pending.last.track, 'T504');
    });

    test('secrets go ONLY to SecureSessionStore, never SharedPreferences',
        () async {
      SharedPreferences.setMockInitialValues({});
      final client = MockClient((req) async => http.Response('{}', 200));
      final service = makeService(client);
      await configureBoth(service);

      expect(storage.written[ScrobbleSecureKeys.lastFmApiKey], 'KEY123');
      expect(storage.written[ScrobbleSecureKeys.lastFmApiSecret], 'SECRET456');
      expect(storage.written[ScrobbleSecureKeys.lastFmSessionKey], 'SK789');
      expect(storage.written[ScrobbleSecureKeys.listenBrainzToken],
          'LBTOKEN-abc');
      expect(ScrobbleSecureKeys.lastFmApiKey, 'scrobble_lastfm_api_key');
      expect(ScrobbleSecureKeys.lastFmApiSecret, 'scrobble_lastfm_api_secret');
      expect(ScrobbleSecureKeys.lastFmSessionKey,
          'scrobble_lastfm_session_key');
      expect(ScrobbleSecureKeys.listenBrainzToken,
          'scrobble_listenbrainz_token');

      // Non-secret flags via SettingsRepository only.
      final repo = makeSettingsRepo();
      await repo.setLastFmEnabled(true);
      await repo.setLastFmUsername('alice');
      await repo.setListenBrainzEnabled(true);
      expect(await repo.getLastFmEnabled(), isTrue);
      expect(await repo.getLastFmUsername(), 'alice');
      expect(await repo.getListenBrainzEnabled(), isTrue);

      final prefs = await SharedPreferences.getInstance();
      final dump = prefs
          .getKeys()
          .map((k) => '$k=${prefs.get(k)}')
          .join('\n');
      for (final secret in ['KEY123', 'SECRET456', 'SK789', 'LBTOKEN-abc']) {
        expect(dump, isNot(contains(secret)));
      }
      for (final k in prefs.getKeys()) {
        expect(k, isNot(contains('token')));
        expect(k, isNot(contains('secret')));
        expect(k, isNot(contains('api_key')));
        expect(k, isNot(contains('session_key')));
      }
      expect(ScrobbleCredentials(apiSecret: 'SECRET456').toString(),
          isNot(contains('SECRET456')));

      // Clearing removes from secure storage.
      await service.clearLastFmCredentials();
      await service.clearListenBrainzToken();
      final creds = await service.loadCredentials();
      expect(creds.hasLastFm, isFalse);
      expect(creds.hasListenBrainz, isFalse);
    });

    test('defaults: scrobble flags off, studio audio on', () async {
      SharedPreferences.setMockInitialValues({});
      final repo = makeSettingsRepo();
      expect(await repo.getLastFmEnabled(), isFalse);
      expect(await repo.getListenBrainzEnabled(), isFalse);
      expect(await repo.getLastFmUsername(), isNull);
      expect(await repo.getYtmPreferStudioAudio(), isTrue);
    });
  });

  test('default ScrobbleService is inert under FLUTTER_TEST', () async {
    final service = ScrobbleService(secureStorage: InMemoryYouTubeSecureStorage());
    await service.onTrackStarted(_song('inert'));
    await service.onTrackScrobbleEligible(_song('inert'),
        listenedAt: DateTime.now());
    expect(await service.flushOfflineQueue(), 0);
    expect(await service.pendingCount(), 0);
  });
}
