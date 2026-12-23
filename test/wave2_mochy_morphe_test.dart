import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/discord/discord_rpc_service.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/services/lyrics/lyrics_romanizer.dart';
import 'package:paws_music/core/services/lyrics/lyrics_translation_service.dart';
import 'package:paws_music/core/services/music/smart_download_service.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart'
    show InMemoryYouTubeSecureStorage;
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/widgets/animated_artwork_canvas.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _makeSong({
  required String id,
  required String title,
  String artist = 'Artist',
  String filePath = '/music/test.mp3',
  int playCount = 0,
  bool isFavorite = false,
  DateTime? lastPlayed,
  int fileSize = 5 * 1024 * 1024,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: 'Album',
    albumArtist: artist,
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 180000,
    filePath: filePath,
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 192,
    sampleRate: 44100,
    fileSize: fileSize,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

class _FakeBrowseDelegate implements PawsMediaBrowseDelegate {
  _FakeBrowseDelegate({
    required this.recent,
    required this.favorites,
    required this.local,
    required this.playlists,
    required this.playlistSongs,
  });

  final List<Song> recent;
  final List<Song> favorites;
  final List<Song> local;
  final List<PawsBrowsePlaylist> playlists;
  final Map<String, List<Song>> playlistSongs;

  @override
  Future<List<Song>> getFavoriteSongs({int limit = 50}) async =>
      favorites.take(limit).toList();

  @override
  Future<List<Song>> getLocalSongs({int limit = 50}) async =>
      local.take(limit).toList();

  @override
  Future<List<PawsBrowsePlaylist>> getPlaylists() async => playlists;

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async =>
      playlistSongs[playlistId] ?? const [];

  @override
  Future<List<Song>> getRecentSongs({int limit = 25}) async =>
      recent.take(limit).toList();

  @override
  Future<Song?> getSongById(String songId) async {
    for (final s in [...recent, ...favorites, ...local]) {
      if (s.id == songId) return s;
    }
    return null;
  }

  @override
  Future<List<Song>> searchSongs(String query, {int limit = 25}) async {
    final q = query.toLowerCase();
    return local
        .where(
          (s) =>
              s.title.toLowerCase().contains(q) ||
              s.artist.toLowerCase().contains(q),
        )
        .take(limit)
        .toList();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LyricsRomanizer', () {
    test('romanizes Hangul, Hiragana, Katakana, and Cyrillic offline', () {
      expect(LyricsRomanizer.romanizeLine('사랑해'), 'saranghae');
      expect(LyricsRomanizer.romanizeLine('안녕하세요'), 'annyeonghaseyo');
      expect(LyricsRomanizer.romanizeLine('さくら'), 'sakura');
      expect(LyricsRomanizer.romanizeLine('ありがとう'), 'arigatou');
      expect(LyricsRomanizer.romanizeLine('カップ'), 'kappu');
      expect(LyricsRomanizer.romanizeLine('Привет'), 'Privet');
    });

    test('romanizeLines returns null for Latin-only lines', () {
      final result = LyricsRomanizer.romanizeLines(const [
        LyricLine(timestamp: Duration.zero, text: 'Hello world'),
        LyricLine(timestamp: Duration(seconds: 2), text: '사랑해'),
      ]);
      expect(result, hasLength(2));
      expect(result[0], isNull);
      expect(result[1], 'saranghae');
    });
  });

  group('LyricsTranslationService', () {
    test('translates batched lines, caches results, suppresses identical lines',
        () async {
      var httpCalls = 0;
      final client = MockClient((req) async {
        httpCalls++;
        expect(req.url.host, 'translate.googleapis.com');
        expect(req.url.queryParameters['tl'], 'vi');
        return http.Response(
          jsonEncode([
            [
              ['Xin chào thế giới\n', 'Hello world\n', null, null],
              ['Same text', 'Same text', null, null],
            ],
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = LyricsTranslationService(client: client);
      addTearDown(service.close);

      const lines = [
        LyricLine(timestamp: Duration.zero, text: 'Hello world'),
        LyricLine(timestamp: Duration(seconds: 2), text: 'Same text'),
      ];

      final res1 = await service.translateLines(
        songId: 's1',
        lines: lines,
        targetLang: 'vi',
      );
      final res2 = await service.translateLines(
        songId: 's1',
        lines: lines,
        targetLang: 'vi',
      );
      expect(httpCalls, 1);
      expect(res1, ['Xin chào thế giới', null]);
      expect(res2, res1);
    });

    test('fails silently on HTTP errors', () async {
      final client = MockClient((req) async => http.Response('error', 500));
      final service = LyricsTranslationService(client: client);
      addTearDown(service.close);

      final res = await service.translateLines(
        songId: 's_err',
        lines: const [LyricLine(timestamp: Duration.zero, text: 'Hello')],
        targetLang: 'vi',
      );
      expect(res, [null]);
    });
  });

  group('SmartDownloadScorer & SmartDownloadService', () {
    final now = DateTime(2026, 12, 22, 12);

    test('scores by playCount, favorites, recency and deduplicates by videoId',
        () {
      final songs = [
        _makeSong(
          id: 'a',
          title: 'Old Hit',
          filePath: 'ytm://vidA',
          playCount: 3,
          lastPlayed: now.subtract(const Duration(days: 60)),
        ),
        _makeSong(
          id: 'b',
          title: 'Recent Favorite',
          filePath: 'ytm://vidB',
          playCount: 4,
          isFavorite: true,
          lastPlayed: now.subtract(const Duration(hours: 2)),
        ),
        _makeSong(
          id: 'b_dup',
          title: 'Dup B',
          filePath: 'ytm://vidB',
          playCount: 1,
        ),
        _makeSong(
          id: 'local_only',
          title: 'Local',
          filePath: '/music/local.mp3',
          playCount: 99,
        ),
      ];

      final top = SmartDownloadScorer.selectTopCandidates(
        songs,
        now: now,
        maxTracks: 10,
      );
      expect(top, hasLength(2));
      expect(top[0].song.id, 'b');
      expect(top[1].song.id, 'a');
    });

    test('syncNow downloads missing top tracks and never evicts manual downloads',
        () async {
      SharedPreferences.setMockInitialValues({
        SmartDownloadService.keyManagedIds: ['local_ytm_old'],
      });

      final allSongs = <Song>[
        _makeSong(
          id: 'ytm_hot',
          title: 'Hot Track',
          filePath: 'ytm://hot',
          playCount: 10,
          isFavorite: true,
          lastPlayed: now,
        ),
        _makeSong(
          id: 'ytm_manual',
          title: 'Manual Track',
          filePath: 'ytm://manual',
          playCount: 1,
        ),
      ];
      final downloaded = <Song>[
        _makeSong(
          id: 'local_ytm_old',
          title: 'Old Managed',
          filePath: '/downloads/old.webm',
          fileSize: 10 * 1024 * 1024,
        ),
        _makeSong(
          id: 'local_ytm_manual',
          title: 'Manual Saved',
          filePath: '/downloads/manual.webm',
          fileSize: 10 * 1024 * 1024,
        ),
      ];
      final deletedIds = <String>[];
      final downloadedIds = <String>[];

      final service = SmartDownloadService(
        loadAllSongs: () async => allSongs,
        loadDownloadedSongs: () async => downloaded,
        downloadTrack: (song) async {
          downloadedIds.add(song.id);
          final saved = _makeSong(
            id: 'local_ytm_hot',
            title: song.title,
            filePath: '/downloads/hot.webm',
            fileSize: 8 * 1024 * 1024,
          );
          downloaded.add(saved);
          return saved;
        },
        deleteDownloadedTrack: (song) async {
          deletedIds.add(song.id);
          downloaded.removeWhere((s) => s.id == song.id);
        },
        clock: () => now,
      );

      final result = await service.syncNow(
        config: const SmartDownloadConfig(
          enabled: true,
          maxTracks: 1,
          maxQuotaMb: 64,
        ),
      );
      expect(deletedIds, ['local_ytm_old']);
      expect(downloadedIds, ['ytm_hot']);
      expect(result.evictedCount, 1);
      expect(result.downloadedCount, 1);
      expect(result.managedIds, {'local_ytm_hot'});
      expect(downloaded.any((s) => s.id == 'local_ytm_manual'), isTrue);
    });
  });

  group('AnimatedArtworkCanvas & AppearanceSettings', () {
    test('animatedArtwork defaults to false and persists via SettingsRepository',
        () async {
      SharedPreferences.setMockInitialValues({});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = SettingsRepository(
        database: db,
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
      );

      final initial = await repo.getAppearanceSettings();
      expect(initial.animatedArtwork, isFalse);

      await repo.saveAppearanceSettings(
        initial.copyWith(animatedArtwork: true),
      );
      final restored = await repo.getAppearanceSettings();
      expect(restored.animatedArtwork, isTrue);
    });

    testWidgets('renders AnimatedArtworkCanvas and MotionWrapper safely',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                AnimatedArtworkCanvas(
                  accentColor: Colors.teal,
                  backdropColor: Colors.black,
                  isPlaying: true,
                  enabled: true,
                ),
                AnimatedArtworkMotionWrapper(
                  isPlaying: true,
                  enabled: true,
                  child: SizedBox(width: 100, height: 100),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(AnimatedArtworkCanvas), findsOneWidget);
      expect(find.byType(AnimatedArtworkMotionWrapper), findsOneWidget);

      // Verify clean stop when paused / reduced motion.
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AnimatedArtworkCanvas(
              accentColor: Colors.teal,
              backdropColor: Colors.black,
              isPlaying: false,
              enabled: true,
              reduceMotion: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    });
  });

  group('Android Auto Browse Tree (PawsAudioHandler)', () {
    late JustAudioTestMock mock;
    late AudioPlayerService playerService;
    late PawsAudioHandler handler;

    setUpAll(() {
      SharedPreferences.setMockInitialValues({});
      mock = JustAudioTestMock()..install();
      playerService = AudioPlayerService.instance;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      YouTubeBackend.instance.streamResolverOverride = (
        videoId, {
        quality = StreamQuality.high,
      }) async =>
          const ResolvedAudioStream(
            url: 'https://example.com/audio.webm',
            format: 'WEBM',
            bitrateKbps: 160,
          );
      await playerService.clearQueue();
      final s1 = _makeSong(id: 's1', title: 'Alpha', filePath: 'ytm://vid1');
      final s2 = _makeSong(id: 's2', title: 'Beta', filePath: 'ytm://vid2');
      handler = PawsAudioHandler(
        playerService: playerService,
        browseDelegate: _FakeBrowseDelegate(
          recent: [s1],
          favorites: [s2],
          local: [s1, s2],
          playlists: const [
            PawsBrowsePlaylist(id: 'pl1', name: 'Road Trip', songCount: 2),
          ],
          playlistSongs: {
            'pl1': [s1, s2],
          },
        ),
      );
    });

    tearDown(() async {
      await handler.dispose();
      YouTubeBackend.instance.streamResolverOverride = null;
      await playerService.clearQueue();
    });

    test('getChildren exposes 4 root categories and nested playlist items',
        () async {
      final roots = await handler.getChildren(AudioService.browsableRootId);
      expect(roots.map((e) => e.id).toList(), [
        PawsAudioHandler.browseRootRecent,
        PawsAudioHandler.browseRootFavorites,
        PawsAudioHandler.browseRootPlaylists,
        PawsAudioHandler.browseRootLibrary,
      ]);
      expect(roots.every((e) => e.playable == false), isTrue);

      final playlists =
          await handler.getChildren(PawsAudioHandler.browseRootPlaylists);
      expect(playlists, hasLength(1));
      expect(playlists.first.id, '${PawsAudioHandler.browsePlaylistPrefix}pl1');

      final plItems = await handler.getChildren(playlists.first.id);
      expect(plItems, hasLength(2));
      expect(plItems[1].title, 'Beta');
    });

    test('playFromMediaId and playFromSearch load matching context queues',
        () async {
      await handler.playFromMediaId(
        '${PawsAudioHandler.browseTrackPrefix}playlist:pl1:s2',
      );
      expect(playerService.currentState.queue, hasLength(2));
      expect(playerService.currentState.currentSong?.id, 's2');

      final hits = await handler.search('alpha');
      expect(hits, hasLength(1));
      expect(hits.first.title, 'Alpha');

      await handler.playFromSearch('');
      expect(playerService.currentState.currentSong?.id, 's1');
      expect(mock, isNotNull);
    });
  });

  group('DiscordRpcService', () {
    test('builds valid Identify and Listening payloads and redacts token',
        () async {
      final storage = InMemoryYouTubeSecureStorage();
      SharedPreferences.setMockInitialValues({});
      final service = DiscordRpcService(secureStorage: storage);
      addTearDown(service.dispose);

      await service.saveToken('super-secret-discord-token');
      expect(await service.hasToken(), isTrue);
      expect(service.toString(), isNot(contains('super-secret')));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), isEmpty);

      final identify = DiscordRpcService.buildIdentifyPayload(
        token: 'tok',
      );
      expect(identify['op'], 2);
      expect(identify['d']['token'], 'tok');

      final now = DateTime.fromMillisecondsSinceEpoch(1000000);
      final song = _makeSong(id: 'd1', title: 'Song A', artist: 'Artist B');
      final playing = DiscordRpcService.buildListeningPresencePayload(
        song: song,
        isPlaying: true,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 3),
        now: now,
      );
      expect(playing['op'], 3);
      final activity = (playing['d']['activities'] as List).first as Map;
      expect(activity['type'], 2);
      expect(activity['details'], 'Song A');
      expect(activity['state'], 'Artist B');
      expect(activity['timestamps']['start'], 990000);
      expect(activity['timestamps']['end'], 1170000);

      final paused = DiscordRpcService.buildListeningPresencePayload(
        song: song,
        isPlaying: false,
        position: Duration.zero,
        duration: const Duration(minutes: 3),
        now: now,
      );
      expect((paused['d']['activities'] as List), isEmpty);
    });

    test('completes loopback Gateway v10 Hello -> Identify -> READY -> Presence',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final receivedOps = <int>[];
      final readyDone = Completer<void>();
      final presenceSeen = Completer<Map<String, dynamic>>();

      server.listen((req) async {
        final ws = await WebSocketTransformer.upgrade(req);
        ws.add(jsonEncode({
          'op': 10,
          'd': {'heartbeat_interval': 60000},
        }));
        ws.listen((raw) {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          final op = msg['op'] as int;
          receivedOps.add(op);
          if (op == 2) {
            ws.add(jsonEncode({'op': 0, 't': 'READY', 's': 1, 'd': {}}));
            if (!readyDone.isCompleted) readyDone.complete();
          } else if (op == 3 && !presenceSeen.isCompleted) {
            presenceSeen.complete(msg);
          }
        });
      });
      addTearDown(() => server.close(force: true));

      final storage = InMemoryYouTubeSecureStorage();
      await storage.write(DiscordRpcSecureKeys.userToken, 'tok-123');
      final service = DiscordRpcService(
        secureStorage: storage,
        isEnabled: () async => true,
        gatewayUri: Uri.parse('ws://127.0.0.1:${server.port}/'),
        webSocketConnector: (uri) => WebSocket.connect(uri.toString()),
      );
      addTearDown(service.dispose);

      await service.updatePlayback(
        song: _makeSong(id: 'gw1', title: 'Track One', artist: 'Band'),
        isPlaying: true,
        position: const Duration(seconds: 5),
        duration: const Duration(minutes: 2),
      );

      await readyDone.future.timeout(const Duration(seconds: 3));
      final presence =
          await presenceSeen.future.timeout(const Duration(seconds: 3));
      expect(receivedOps, containsAll([2, 3]));
      final activity = (presence['d']['activities'] as List).first as Map;
      expect(activity['details'], 'Track One');

      await service.clearAndDisconnect();
      expect(service.isConnected, isFalse);
    });
  });
}
