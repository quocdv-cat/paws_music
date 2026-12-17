import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/media/artwork_disk_cache.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeLocalSong(
  int idx, {
  String? artworkPath,
  String? title,
  String? artist,
  String? album,
  int durationMs = 180000,
}) {
  return Song(
    id: 'mn_local_$idx',
    title: title ?? 'Local Track $idx',
    artist: artist ?? 'Local Artist $idx',
    album: album ?? 'Local Album $idx',
    albumArtist: artist ?? 'Local Artist $idx',
    genre: 'Indie',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: '/storage/emulated/0/Music/track_$idx.mp3',
    fileName: 'track_$idx.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 5000000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _makeYtmSong(
  int idx, {
  String? artworkPath,
  String? videoId,
}) {
  final vid = videoId ?? 'ytm_vid_$idx';
  return Song(
    id: 'mn_ytm_$vid',
    title: 'Online Track $idx',
    artist: 'Online Artist $idx',
    album: 'Online Album $idx',
    albumArtist: 'Online Artist $idx',
    genre: 'Pop',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: 210000,
    filePath: 'ytm://$vid',
    fileName: vid,
    format: 'OPUS',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 4000000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _MediaJustAudioMock {
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final List<String> playerIds = [];
  int currentPlayerIndex = 0;
  Completer<void>? pendingLoadCompleter;
  bool emitLoadingOnLoad = false;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          playerIds.add(playerId);
          _registerPlayer(playerId);
          return null;
        }
        return {};
      },
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    );
  }

  void _registerPlayer(String playerId) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MethodChannel('com.ryanheise.just_audio.methods.$playerId'),
      (call) async {
        switch (call.method) {
          case 'load':
            final args = call.arguments as Map<dynamic, dynamic>?;
            currentPlayerIndex = (args?['initialIndex'] as int?) ?? 0;
            if (emitLoadingOnLoad) {
              emitPlaybackEvent(
                playerId,
                processingStateIndex: 1, // ProcessingState.loading
                currentIndex: currentPlayerIndex,
              );
            }
            final loadGate = pendingLoadCompleter;
            if (loadGate != null) {
              await loadGate.future;
            }
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              durationMicros: const Duration(minutes: 3).inMicroseconds,
              currentIndex: currentPlayerIndex,
            );
            return {'duration': const Duration(minutes: 3).inMicroseconds};
          case 'play':
            _dataSinks[playerId]?.success({'playing': true});
            return {};
          case 'pause':
            _dataSinks[playerId]?.success({'playing': false});
            return {};
          case 'stop':
            _dataSinks[playerId]?.success({'playing': false});
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 0,
              updatePositionMicros: 0,
              currentIndex: currentPlayerIndex,
            );
            return {};
          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            final idx = (args?['index'] as int?) ?? currentPlayerIndex;
            currentPlayerIndex = idx;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: const Duration(minutes: 3).inMicroseconds,
              currentIndex: idx,
            );
            return {};
          default:
            return {};
        }
      },
    );

    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.events.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _eventSinks[playerId] = events,
        onCancel: (_) => _eventSinks.remove(playerId),
      ),
    );
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.data.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _dataSinks[playerId] = events,
        onCancel: (_) => _dataSinks.remove(playerId),
      ),
    );
  }

  void emitPosition(Duration pos) {
    if (playerIds.isEmpty) return;
    emitPlaybackEvent(
      playerIds.last,
      processingStateIndex: 3,
      updatePositionMicros: pos.inMicroseconds,
      durationMicros: const Duration(minutes: 3).inMicroseconds,
      currentIndex: currentPlayerIndex,
    );
  }

  void emitPlaybackEvent(
    String playerId, {
    required int processingStateIndex,
    int updatePositionMicros = 0,
    int bufferedPositionMicros = 30000000,
    int? durationMicros,
    int? currentIndex,
  }) {
    _eventSinks[playerId]?.success({
      'processingState': processingStateIndex,
      'updatePosition': updatePositionMicros,
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'bufferedPosition': bufferedPositionMicros,
      'duration': durationMicros,
      'currentIndex': currentIndex,
    });
  }
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
  Duration poll = const Duration(milliseconds: 10),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(reason ?? 'Timed out waiting for async test condition after $timeout');
    }
    await pumpEventQueue(times: 5);
    if (predicate()) break;
    await Future<void>.delayed(poll);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockJustAudio = _MediaJustAudioMock();
  late Directory tempDir;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    mockJustAudio.install();
    YouTubeBackend.instance.streamResolverOverride = (
      videoId, {
      StreamQuality quality = StreamQuality.high,
    }) async {
      return ResolvedAudioStream(
        url: 'https://example.com/audio/$videoId.m4a',
        format: 'M4A',
        bitrateKbps: 160,
        requiresProxy: false,
      );
    };
  });

  tearDownAll(() {
    YouTubeBackend.instance.streamResolverOverride = null;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('paws_media_notif_test_');
    SharedPreferences.setMockInitialValues({});
    await AudioPlayerService.instance.ensureInitialized();
    await AudioPlayerService.instance.applyPlaybackSettings(
      enableNotification: true,
      autoPlay: false,
      rememberQueue: false,
    );
    await AudioPlayerService.instance.clearQueue();
    await AudioPlayerService.instance.setRepeatMode(RepeatMode.off);
    if (AudioPlayerService.instance.currentState.shuffleMode == ShuffleMode.on) {
      await AudioPlayerService.instance.toggleShuffle();
    }
    await AudioPlayerService.instance.setSmartQueueEnabled(false);
    await AudioPlayerService.instance.setSpeed(1.0);
  });

  tearDown(() async {
    await AudioPlayerService.instance.clearQueue();
    if (await tempDir.exists()) {
      for (var attempt = 0; attempt < 5; attempt++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } on FileSystemException {
          if (attempt == 4) break;
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      }
    }
  });

  group('NotificationArtworkResolver', () {
    test('materializes bundled fallback PNG once when artworkPath is missing or invalid', () async {
      var assetLoads = 0;
      final fallbackFile = File(p.join(tempDir.path, 'fallback.png'));
      final resolver = NotificationArtworkResolver(
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async {
          assetLoads++;
          return Uint8List.fromList([137, 80, 78, 71, 1, 2, 3, 4]);
        },
      );

      final missingArtSong = _makeLocalSong(1, artworkPath: null);
      final first = await resolver.resolve(missingArtSong);
      expect(first.isFallback, isTrue);
      expect(first.artUri, equals(Uri.file(fallbackFile.path)));
      expect(await fallbackFile.exists(), isTrue);
      expect(assetLoads, equals(1));

      // Second call uses materialized fallback without reloading asset bytes.
      final blankArtSong = _makeLocalSong(2, artworkPath: '   ');
      final second = await resolver.resolve(blankArtSong);
      expect(second.isFallback, isTrue);
      expect(second.artUri, equals(Uri.file(fallbackFile.path)));
      expect(assetLoads, equals(1));

      // Sync fallback lookup also hits cached URI immediately.
      final sync = resolver.resolveCachedSync(_makeLocalSong(3));
      expect(sync?.isFallback, isTrue);
      expect(sync?.artUri, equals(Uri.file(fallbackFile.path)));
    });

    test('reuses ArtworkDiskCache for network URLs and falls back on HTTP failure', () async {
      var httpCalls = 0;
      final client = MockClient((request) async {
        httpCalls++;
        if (request.url.path.contains('ok')) {
          return http.Response.bytes([1, 2, 3, 4, 5], 200);
        }
        return http.Response('Not Found', 404);
      });
      final diskCache = ArtworkDiskCache(
        cacheDirProvider: () async => Directory(p.join(tempDir.path, 'net_cache')),
        httpClient: client,
      );
      addTearDown(diskCache.waitForPendingIo);
      final fallbackFile = File(p.join(tempDir.path, 'fallback.png'));
      final resolver = NotificationArtworkResolver(
        artworkDiskCache: diskCache,
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async => Uint8List.fromList([9, 9, 9]),
      );

      const okUrl = 'https://example.com/ok.jpg';
      final song = _makeYtmSong(1, artworkPath: okUrl);

      final resolved = await resolver.resolve(song);
      expect(resolved.isFallback, isFalse);
      expect(resolved.artUri?.scheme, equals('file'));
      expect(await File(resolved.artUri!.toFilePath()).exists(), isTrue);
      expect(httpCalls, equals(1));

      // Sync lookup sees in-memory cache immediately on repeated track visits.
      final sync = resolver.resolveCachedSync(song);
      expect(sync?.artUri, equals(resolved.artUri));
      expect(sync?.isFallback, isFalse);

      // Async second resolve does not trigger another HTTP call.
      final second = await resolver.resolve(song);
      expect(second.artUri, equals(resolved.artUri));
      expect(httpCalls, equals(1));

      // Failed network artwork cleanly returns bundled fallback.
      final broken = await resolver.resolve(
        _makeYtmSong(2, artworkPath: 'https://example.com/missing.jpg'),
      );
      expect(broken.isFallback, isTrue);
      expect(broken.artUri, equals(Uri.file(fallbackFile.path)));
    });

    test('validates Android content:// URIs with caching & invalidation', () async {
      var probeCalls = 0;
      var allowUri = true;
      final fallbackFile = File(p.join(tempDir.path, 'fallback.png'));
      final resolver = NotificationArtworkResolver(
        contentUriChecker: (uri) async {
          probeCalls++;
          return allowUri && uri.endsWith('/100');
        },
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async => Uint8List.fromList([7, 7, 7]),
      );

      const goodContentUri = 'content://media/external/audio/albumart/100';
      const badContentUri = 'content://media/external/audio/albumart/999';

      final good = await resolver.resolve(_makeLocalSong(1, artworkPath: goodContentUri));
      expect(good.isFallback, isFalse);
      expect(good.artUri, equals(Uri.parse(goodContentUri)));
      expect(good.extras['loadThumbnailUri'], equals(goodContentUri));
      expect(probeCalls, equals(1));

      // Cached positive probe avoids hitting ContentResolver again.
      final cachedSync = resolver.resolveCachedSync(_makeLocalSong(1, artworkPath: goodContentUri));
      expect(cachedSync?.artUri, equals(Uri.parse(goodContentUri)));

      // Unreadable content:// URI returns bundled fallback instead of blank art.
      final bad = await resolver.resolve(_makeLocalSong(2, artworkPath: badContentUri));
      expect(bad.isFallback, isTrue);
      expect(bad.artUri, equals(Uri.file(fallbackFile.path)));
      expect(probeCalls, equals(2));

      // Invalidation allows re-probing after user grants access or edits art.
      allowUri = false;
      resolver.invalidate(goodContentUri);
      final afterInvalidate =
          await resolver.resolve(_makeLocalSong(1, artworkPath: goodContentUri));
      expect(afterInvalidate.isFallback, isTrue);
      expect(probeCalls, equals(3));
    });

    test('validates local file:// and raw file paths', () async {
      final coverFile = File(p.join(tempDir.path, 'album_cover.jpg'));
      await coverFile.writeAsBytes([10, 20, 30, 40]);
      final emptyFile = File(p.join(tempDir.path, 'empty.jpg'));
      await emptyFile.create();
      final fallbackFile = File(p.join(tempDir.path, 'fallback.png'));

      final resolver = NotificationArtworkResolver(
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async => Uint8List.fromList([8, 8, 8]),
      );

      final rawRes = await resolver.resolve(_makeLocalSong(1, artworkPath: coverFile.path));
      expect(rawRes.isFallback, isFalse);
      expect(rawRes.artUri, equals(Uri.file(coverFile.path)));

      final fileUriRes = await resolver.resolve(
        _makeLocalSong(2, artworkPath: Uri.file(coverFile.path).toString()),
      );
      expect(fileUriRes.isFallback, isFalse);
      expect(fileUriRes.artUri, equals(Uri.file(coverFile.path)));

      final zeroByteRes =
          await resolver.resolve(_makeLocalSong(3, artworkPath: emptyFile.path));
      expect(zeroByteRes.isFallback, isTrue);
      expect(zeroByteRes.artUri, equals(Uri.file(fallbackFile.path)));
    });

    test('extracts and caches resized file:// artwork for content:// audio URIs and falls back when absent', () async {
      var extractCalls = 0;
      var hasEmbeddedArt = true;
      final extractedFile = File(p.join(tempDir.path, 'extracted_art.jpg'));
      await extractedFile.writeAsBytes([10, 20, 30, 40, 50]);
      final fallbackFile = File(p.join(tempDir.path, 'fallback.png'));

      final resolver = NotificationArtworkResolver(
        contentArtworkFileExtractor: (uri, {int maxSizePx = 512}) async {
          extractCalls++;
          expect(maxSizePx, equals(512));
          return hasEmbeddedArt ? extractedFile.path : null;
        },
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async => Uint8List.fromList([7, 8, 9]),
      );

      const contentAudioUri = 'content://media/external/audio/media/42';
      final song = _makeLocalSong(42, artworkPath: contentAudioUri);

      final first = await resolver.resolve(song);
      expect(first.isFallback, isFalse);
      expect(first.artUri, equals(Uri.file(extractedFile.path)));
      expect(first.artUri?.scheme, equals('file'));
      expect(extractCalls, equals(1));

      // Repeated resolve & sync resolve reuse LRU file:// URI without hitting platform channel.
      final sync = resolver.resolveCachedSync(song);
      expect(sync?.isFallback, isFalse);
      expect(sync?.artUri, equals(Uri.file(extractedFile.path)));
      final second = await resolver.resolve(song);
      expect(second.artUri, equals(Uri.file(extractedFile.path)));
      expect(extractCalls, equals(1));

      // After invalidation + missing embedded art, falls back to bundled Pawse PNG.
      hasEmbeddedArt = false;
      resolver.invalidate(contentAudioUri);
      final missing = await resolver.resolve(song);
      expect(missing.isFallback, isTrue);
      expect(missing.artUri, equals(Uri.file(fallbackFile.path)));
      expect(extractCalls, equals(2));
    });
  });

  group('PawsAudioHandler & Bidirectional Sync', () {
    late ArtworkDiskCache diskCache;
    late NotificationArtworkResolver resolver;
    late PawsAudioHandler handler;
    late File fallbackFile;
    late File localCoverFile;
    late Completer<void> slowNetworkGate;

    setUp(() async {
      slowNetworkGate = Completer<void>();
      fallbackFile = File(p.join(tempDir.path, 'fallback.png'));
      localCoverFile = File(p.join(tempDir.path, 'local_cover.png'));
      await localCoverFile.writeAsBytes([1, 2, 3, 4]);

      final client = MockClient((request) async {
        if (request.url.path.contains('slow')) {
          await slowNetworkGate.future;
        }
        return http.Response.bytes([4, 5, 6, 7], 200);
      });
      diskCache = ArtworkDiskCache(
        cacheDirProvider: () async => Directory(p.join(tempDir.path, 'art_cache')),
        httpClient: client,
      );
      resolver = NotificationArtworkResolver(
        artworkDiskCache: diskCache,
        contentUriChecker: (uri) async => !uri.contains('broken'),
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async => Uint8List.fromList([11, 22, 33]),
      );
      handler = PawsAudioHandler(
        playerService: AudioPlayerService.instance,
        artworkResolver: resolver,
      );
    });

    tearDown(() async {
      if (!slowNetworkGate.isCompleted) {
        slowNetworkGate.complete();
      }
      await handler.dispose();
      await diskCache.waitForPendingIo();
    });

    test('syncs metadata & playbackState on Play, Pause, Next, Previous, and source switch', () async {
      final songs = [
        _makeLocalSong(0, artworkPath: localCoverFile.path),
        _makeYtmSong(1, artworkPath: 'https://example.com/art1.jpg'),
        _makeLocalSong(2, artworkPath: null),
      ];

      await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
      await _waitUntil(
        () =>
            handler.mediaItem.valueOrNull?.id == songs[0].id &&
            handler.mediaItem.valueOrNull?.artUri ==
                Uri.file(localCoverFile.path) &&
            handler.queue.value.length == 3,
        reason: 'Initial queue & local cover artUri should sync',
      );

      expect(handler.mediaItem.valueOrNull?.id, equals(songs[0].id));
      expect(handler.mediaItem.valueOrNull?.title, equals('Local Track 0'));
      expect(handler.mediaItem.valueOrNull?.artist, equals('Local Artist 0'));
      expect(handler.mediaItem.valueOrNull?.album, equals('Local Album 0'));
      expect(handler.mediaItem.valueOrNull?.artUri, equals(Uri.file(localCoverFile.path)));
      expect(handler.queue.value, hasLength(3));

      // Notification Play -> Engine Play
      await handler.play();
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.isPlaying &&
            handler.playbackState.valueOrNull?.playing == true &&
            handler.playbackState.valueOrNull?.processingState ==
                AudioProcessingState.ready,
        reason: 'Play should propagate to player & MediaSession',
      );
      expect(AudioPlayerService.instance.currentState.isPlaying, isTrue);
      expect(handler.playbackState.valueOrNull?.playing, isTrue);
      expect(handler.playbackState.valueOrNull?.processingState, equals(AudioProcessingState.ready));
      expect(
        handler.playbackState.valueOrNull?.controls.map((c) => c.action),
        containsAll([
          MediaAction.skipToPrevious,
          MediaAction.pause,
          MediaAction.skipToNext,
          MediaAction.stop,
        ]),
      );

      // Notification Pause -> Engine Pause
      await handler.pause();
      await _waitUntil(
        () =>
            !AudioPlayerService.instance.currentState.isPlaying &&
            handler.playbackState.valueOrNull?.playing == false,
        reason: 'Pause should propagate to player & MediaSession',
      );
      expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
      expect(handler.playbackState.valueOrNull?.playing, isFalse);
      expect(
        handler.playbackState.valueOrNull?.controls.map((c) => c.action),
        contains(MediaAction.play),
      );

      // Notification Next switches Local -> YouTube Music cleanly
      await handler.skipToNext();
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.currentIndex == 1 &&
            handler.mediaItem.valueOrNull?.id == songs[1].id &&
            handler.mediaItem.valueOrNull?.artUri?.scheme == 'file',
        reason: 'Next track YTM metadata & cached file artUri should resolve',
      );
      expect(AudioPlayerService.instance.currentState.currentIndex, equals(1));
      expect(handler.mediaItem.valueOrNull?.id, equals(songs[1].id));
      expect(handler.mediaItem.valueOrNull?.title, equals('Online Track 1'));
      expect(handler.mediaItem.valueOrNull?.artist, equals('Online Artist 1'));
      expect(handler.mediaItem.valueOrNull?.artUri?.scheme, equals('file'));

      // Notification Previous switches back cleanly
      await handler.skipToPrevious();
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.currentIndex == 0 &&
            handler.mediaItem.valueOrNull?.id == songs[0].id,
        reason: 'Previous track should restore index 0',
      );
      expect(AudioPlayerService.instance.currentState.currentIndex, equals(0));
      expect(handler.mediaItem.valueOrNull?.id, equals(songs[0].id));
    });

    test('prevents stale async network artwork from overwriting newer track metadata', () async {
      final slowYtm = _makeYtmSong(
        10,
        artworkPath: 'https://example.com/slow_cover.jpg',
        videoId: 'slow10',
      );
      final fastLocal = _makeLocalSong(11, artworkPath: localCoverFile.path);

      await AudioPlayerService.instance.setQueue([slowYtm, fastLocal], startIndex: 0);
      await _waitUntil(
        () => handler.mediaItem.valueOrNull?.title == 'Online Track 10',
        reason: 'Slow track metadata should publish immediately',
      );
      expect(handler.mediaItem.valueOrNull?.title, equals('Online Track 10'));
      // Slow cover still pending -> old track didn't leak & artUri is not set yet.
      expect(handler.mediaItem.valueOrNull?.artUri, isNull);

      // Immediately switch to track 11 before track 10's art fetch completes.
      await AudioPlayerService.instance.playIndex(1);
      await _waitUntil(
        () =>
            handler.mediaItem.valueOrNull?.id == fastLocal.id &&
            handler.mediaItem.valueOrNull?.artUri ==
                Uri.file(localCoverFile.path),
        reason: 'Fast local cover should publish immediately',
      );
      expect(handler.mediaItem.valueOrNull?.id, equals(fastLocal.id));
      expect(handler.mediaItem.valueOrNull?.artUri, equals(Uri.file(localCoverFile.path)));

      // Now unblock slow cover fetch from track 10; track 11's artwork must remain untouched.
      slowNetworkGate.complete();
      await diskCache.waitForPendingIo();
      await pumpEventQueue(times: 20);
      expect(handler.mediaItem.valueOrNull?.id, equals(fastLocal.id));
      expect(handler.mediaItem.valueOrNull?.title, equals('Local Track 11'));
      expect(handler.mediaItem.valueOrNull?.artUri, equals(Uri.file(localCoverFile.path)));
    });

    test('handles Seek, FastForward, Rewind, RepeatMode, ShuffleMode, SetSpeed, SkipToQueueItem', () async {
      final songs = List.generate(4, (i) => _makeLocalSong(i));
      await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
      await handler.play();
      await _waitUntil(() => handler.playbackState.valueOrNull?.playing == true);

      // Seek + FF + Rewind
      await handler.seek(const Duration(seconds: 40));
      await _waitUntil(
        () =>
            (handler.playbackState.valueOrNull?.updatePosition.inMilliseconds ??
                0) >=
            39500,
      );
      expect(
        AudioPlayerService.instance.currentState.position.inMilliseconds,
        closeTo(40000, 500),
      );
      expect(
        handler.playbackState.valueOrNull?.updatePosition.inMilliseconds,
        closeTo(40000, 500),
      );

      await handler.fastForward();
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.position.inMilliseconds >=
            49500,
      );
      expect(
        AudioPlayerService.instance.currentState.position.inMilliseconds,
        closeTo(50000, 500),
      );

      await handler.rewind();
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.position.inMilliseconds <=
            40500,
      );
      expect(
        AudioPlayerService.instance.currentState.position.inMilliseconds,
        closeTo(40000, 500),
      );

      // RepeatMode & ShuffleMode & Speed
      await handler.setRepeatMode(AudioServiceRepeatMode.one);
      await _waitUntil(
        () =>
            handler.playbackState.valueOrNull?.repeatMode ==
            AudioServiceRepeatMode.one,
      );
      expect(AudioPlayerService.instance.currentState.repeatMode, equals(RepeatMode.one));
      expect(handler.playbackState.valueOrNull?.repeatMode, equals(AudioServiceRepeatMode.one));

      await handler.setShuffleMode(AudioServiceShuffleMode.all);
      await _waitUntil(
        () =>
            handler.playbackState.valueOrNull?.shuffleMode ==
            AudioServiceShuffleMode.all,
      );
      expect(AudioPlayerService.instance.currentState.shuffleMode, equals(ShuffleMode.on));
      expect(handler.playbackState.valueOrNull?.shuffleMode, equals(AudioServiceShuffleMode.all));

      await handler.setSpeed(1.5);
      await _waitUntil(() => handler.playbackState.valueOrNull?.speed == 1.5);
      expect(AudioPlayerService.instance.currentState.speed, equals(1.5));
      expect(handler.playbackState.valueOrNull?.speed, equals(1.5));

      // SkipToQueueItem
      await handler.skipToQueueItem(2);
      await _waitUntil(
        () =>
            AudioPlayerService.instance.currentState.currentIndex == 2 &&
            handler.mediaItem.valueOrNull?.id == songs[2].id,
      );
      expect(AudioPlayerService.instance.currentState.currentIndex, equals(2));
      expect(handler.mediaItem.valueOrNull?.id, equals(songs[2].id));
    });

    test('supports Bluetooth headset click() and Stop -> Play recovery without disposing engine', () async {
      final songs = [_makeLocalSong(0), _makeLocalSong(1)];
      await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
      await _waitUntil(() => handler.mediaItem.valueOrNull?.id == songs[0].id);

      // Bluetooth single click toggles paused -> playing
      await handler.click(MediaButton.media);
      await _waitUntil(() => AudioPlayerService.instance.currentState.isPlaying);
      expect(AudioPlayerService.instance.currentState.isPlaying, isTrue);

      // Bluetooth single click toggles playing -> paused
      await handler.click(MediaButton.media);
      await _waitUntil(() => !AudioPlayerService.instance.currentState.isPlaying);
      expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);

      // Bluetooth next & previous
      await handler.click(MediaButton.next);
      await _waitUntil(
        () => AudioPlayerService.instance.currentState.currentIndex == 1,
      );
      expect(AudioPlayerService.instance.currentState.currentIndex, equals(1));

      await handler.click(MediaButton.previous);
      await _waitUntil(
        () => AudioPlayerService.instance.currentState.currentIndex == 0,
      );
      expect(AudioPlayerService.instance.currentState.currentIndex, equals(0));

      // Stop transitions MediaSession to idle cleanly without losing currentSong
      await handler.stop();
      await _waitUntil(
        () =>
            handler.playbackState.valueOrNull?.processingState ==
            AudioProcessingState.idle,
      );
      expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
      expect(AudioPlayerService.instance.currentState.processingState, equals(ProcessingState.idle));
      expect(handler.playbackState.valueOrNull?.processingState, equals(AudioProcessingState.idle));

      // Subsequent Play restarts playback & restores active MediaSession notification
      await handler.play();
      await _waitUntil(
        () =>
            handler.playbackState.valueOrNull?.playing == true &&
            handler.playbackState.valueOrNull?.processingState ==
                AudioProcessingState.ready,
      );
      expect(AudioPlayerService.instance.currentState.isPlaying, isTrue);
      expect(handler.playbackState.valueOrNull?.playing, isTrue);
      expect(handler.playbackState.valueOrNull?.processingState, equals(AudioProcessingState.ready));
    });

    test('handles onTaskRemoved and onNotificationDeleted lifecycle accurately', () async {
      final songs = [_makeLocalSong(0), _makeLocalSong(1)];
      await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
      await handler.play();
      await _waitUntil(() => AudioPlayerService.instance.currentState.isPlaying);

      // Task removed while playing MUST keep background playback running.
      await handler.onTaskRemoved();
      expect(AudioPlayerService.instance.currentState.isPlaying, isTrue);

      // Task removed while paused cleanly shuts down idle MediaSession.
      await handler.pause();
      await _waitUntil(() => !AudioPlayerService.instance.currentState.isPlaying);
      await handler.onTaskRemoved();
      await _waitUntil(
        () =>
            handler.playbackState.valueOrNull?.processingState ==
            AudioProcessingState.idle,
      );
      expect(AudioPlayerService.instance.currentState.processingState, equals(ProcessingState.idle));
      expect(handler.playbackState.valueOrNull?.processingState, equals(AudioProcessingState.idle));

      // Swipe notification away triggers clean stop.
      await handler.play();
      await _waitUntil(() => AudioPlayerService.instance.currentState.isPlaying);
      await handler.onNotificationDeleted();
      await _waitUntil(
        () =>
            !AudioPlayerService.instance.currentState.isPlaying &&
            handler.playbackState.valueOrNull?.processingState ==
                AudioProcessingState.idle,
      );
      expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
      expect(handler.playbackState.valueOrNull?.processingState, equals(AudioProcessingState.idle));
    });

    test('updates live notification metadata via AudioPlayerService.updateSongMetadata', () async {
      final original = _makeLocalSong(0, title: 'Old Title', artist: 'Old Artist');
      await AudioPlayerService.instance.setQueue([original], startIndex: 0);
      await handler.mediaItem.stream
          .firstWhere((item) => item?.title == 'Old Title')
          .timeout(const Duration(seconds: 1));
      expect(handler.mediaItem.valueOrNull?.title, equals('Old Title'));

      final updated = original.copyWith(
        title: 'Edited Title',
        artist: 'Edited Artist',
        album: 'Edited Album',
        artworkPath: localCoverFile.path,
      );
      AudioPlayerService.instance.updateSongMetadata(updated);
      await handler.mediaItem.stream
          .firstWhere(
            (item) =>
                item?.title == 'Edited Title' &&
                item?.artist == 'Edited Artist' &&
                item?.album == 'Edited Album' &&
                item?.artUri == Uri.file(localCoverFile.path),
          )
          .timeout(const Duration(seconds: 1));

      expect(handler.mediaItem.valueOrNull?.title, equals('Edited Title'));
      expect(handler.mediaItem.valueOrNull?.artist, equals('Edited Artist'));
      expect(handler.mediaItem.valueOrNull?.album, equals('Edited Album'));
      expect(handler.mediaItem.valueOrNull?.artUri, equals(Uri.file(localCoverFile.path)));
    });

    test('respects enableNotification toggle for paused hiding and playing redaction', () async {
      final song = _makeLocalSong(
        0,
        title: 'Private Track',
        artist: 'Private Artist',
        artworkPath: localCoverFile.path,
      );
      await AudioPlayerService.instance.setQueue([song], startIndex: 0);
      await handler.play();
      await _waitUntil(
        () =>
            handler.mediaItem.valueOrNull?.title == 'Private Track' &&
            handler.playbackState.valueOrNull?.playing == true,
      );
      expect(handler.mediaItem.valueOrNull?.title, equals('Private Track'));

      // Disable notifications while playing -> redacts metadata/artwork
      await AudioPlayerService.instance.applyPlaybackSettings(enableNotification: false);
      await _waitUntil(
        () => handler.mediaItem.valueOrNull?.title == 'Pawse',
      );
      expect(handler.mediaItem.valueOrNull?.title, equals('Pawse'));
      expect(handler.mediaItem.valueOrNull?.artist, isNull);
      expect(handler.mediaItem.valueOrNull?.artUri, isNull);

      // Pause while disabled -> hides notification (idle)
      await handler.pause();
      await _waitUntil(
        () =>
            handler.playbackState.valueOrNull?.processingState ==
            AudioProcessingState.idle,
      );
      expect(handler.playbackState.valueOrNull?.processingState, equals(AudioProcessingState.idle));

      // Re-enable -> restores full metadata & artwork
      await AudioPlayerService.instance.applyPlaybackSettings(enableNotification: true);
      await _waitUntil(
        () =>
            handler.mediaItem.valueOrNull?.title == 'Private Track' &&
            handler.mediaItem.valueOrNull?.artUri ==
                Uri.file(localCoverFile.path),
      );
      expect(handler.mediaItem.valueOrNull?.title, equals('Private Track'));
      expect(handler.mediaItem.valueOrNull?.artist, equals('Private Artist'));
      expect(handler.mediaItem.valueOrNull?.artUri, equals(Uri.file(localCoverFile.path)));
    });

    test('bounds MediaSession queue to 50 items and maps skipToQueueItem accurately', () async {
      final largeQueue = List.generate(75, (i) => _makeLocalSong(i));
      await AudioPlayerService.instance.setQueue(largeQueue, startIndex: 60);
      await _waitUntil(() => handler.queue.value.length == 50);

      expect(handler.queue.value, hasLength(50));
      final windowIdx = handler.playbackState.valueOrNull?.queueIndex;
      expect(windowIdx, isNotNull);
      expect(handler.queue.value[windowIdx!].id, equals('mn_local_60'));

      // Skipping via bounded window index jumps to the true index in AudioPlayerService
      final firstTargetId = handler.queue.value.first.id;
      await handler.skipToQueueItem(0);
      await _waitUntil(
        () => AudioPlayerService.instance.currentState.currentSong?.id == firstTargetId,
      );
      expect(
        AudioPlayerService.instance.currentState.currentSong?.id,
        equals(firstTargetId),
      );
    });

    test('throttles 5Hz continuous position ticks without suppressing manual seek jumps', () async {
      final emissions = <PlaybackState>[];
      final sub = handler.playbackState.listen(emissions.add);
      addTearDown(sub.cancel);

      final songs = [_makeLocalSong(0)];
      await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
      await handler.play();
      await _waitUntil(() => handler.playbackState.valueOrNull?.playing == true);

      final baselineCount = emissions.length;

      // Simulate rapid 200ms position updates (<1200ms delta, <5s elapsed)
      for (var ms = 200; ms <= 800; ms += 200) {
        mockJustAudio.emitPosition(Duration(milliseconds: ms));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await pumpEventQueue(times: 5);
      expect(emissions.length, equals(baselineCount));

      // Simulate manual seek jump (>=1200ms) -> must broadcast immediately
      mockJustAudio.emitPosition(const Duration(seconds: 25));
      await _waitUntil(() => emissions.length > baselineCount);
      expect(emissions.length, greaterThan(baselineCount));
      expect(
        emissions.last.updatePosition.inMilliseconds,
        closeTo(25000, 500),
      );
    });

    test(
      'keeps playing: true across completed -> loading -> playing on auto-advance (hasNext, RepeatMode.all, RepeatMode.one)',
      () async {
        final origResolver = YouTubeBackend.instance.streamResolverOverride;
        final resolveGate = Completer<void>();
        final loadGate = Completer<void>();
        addTearDown(() {
          YouTubeBackend.instance.streamResolverOverride = origResolver;
          mockJustAudio.emitLoadingOnLoad = false;
          mockJustAudio.pendingLoadCompleter = null;
          if (!resolveGate.isCompleted) resolveGate.complete();
          if (!loadGate.isCompleted) loadGate.complete();
        });

        YouTubeBackend.instance.streamResolverOverride = (
          videoId, {
          StreamQuality quality = StreamQuality.high,
        }) async {
          await resolveGate.future;
          return ResolvedAudioStream(
            url: 'https://example.com/audio/$videoId.m4a',
            format: 'M4A',
            bitrateKbps: 160,
            requiresProxy: false,
          );
        };

        final songs = [
          _makeLocalSong(0),
          _makeYtmSong(1, videoId: 'bg_next_1'),
        ];
        await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
        await handler.play();
        await _waitUntil(() => handler.playbackState.valueOrNull?.playing == true);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);

        final emissions = <PlaybackState>[];
        final sub = handler.playbackState.listen(emissions.add);
        addTearDown(sub.cancel);
        emissions.clear();

        mockJustAudio.emitLoadingOnLoad = true;
        mockJustAudio.pendingLoadCompleter = loadGate;

        // Track 0 completes -> auto-advances to online ytm:// Track 1.
        mockJustAudio.emitPlaybackEvent(
          mockJustAudio.playerIds.last,
          processingStateIndex: 4, // ProcessingState.completed
          currentIndex: 0,
        );
        await _waitUntil(
          () =>
              AudioPlayerService.instance.isTransitioningTrack &&
              handler.playbackState.valueOrNull?.processingState ==
                  AudioProcessingState.buffering,
          reason: 'Transition should keep playing + buffering while resolving',
        );

        // While ytm:// stream is resolving, foreground state must stay playing + buffering.
        expect(AudioPlayerService.instance.isTransitioningTrack, isTrue);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(
          handler.playbackState.valueOrNull?.processingState,
          equals(AudioProcessingState.buffering),
        );

        // Unblock stream resolution -> enters player loading state.
        resolveGate.complete();
        await _waitUntil(
          () =>
              handler.playbackState.valueOrNull?.processingState ==
                  AudioProcessingState.loading ||
              handler.playbackState.valueOrNull?.processingState ==
                  AudioProcessingState.buffering,
        );
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(
          handler.playbackState.valueOrNull?.processingState,
          anyOf(AudioProcessingState.loading, AudioProcessingState.buffering),
        );

        // Unblock load -> enters ready + playing.
        loadGate.complete();
        await _waitUntil(
          () =>
              AudioPlayerService.instance.currentState.currentIndex == 1 &&
              !AudioPlayerService.instance.isTransitioningTrack &&
              handler.playbackState.valueOrNull?.processingState ==
                  AudioProcessingState.ready,
          reason: 'Loaded next track should clear transition guard & become ready',
        );

        expect(AudioPlayerService.instance.currentState.currentIndex, equals(1));
        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(
          handler.playbackState.valueOrNull?.processingState,
          equals(AudioProcessingState.ready),
        );
        expect(
          emissions.any((s) => !s.playing),
          isFalse,
          reason: 'Must never drop playing to false during auto-advance',
        );
        expect(
          emissions.any(
            (s) => s.processingState == AudioProcessingState.completed,
          ),
          isFalse,
          reason: 'Must not broadcast completed when auto-advancing',
        );

        // RepeatMode.one completion also keeps playing: true without drop.
        mockJustAudio.emitLoadingOnLoad = false;
        mockJustAudio.pendingLoadCompleter = null;
        await AudioPlayerService.instance.setRepeatMode(RepeatMode.one);
        await _waitUntil(
          () =>
              handler.playbackState.valueOrNull?.repeatMode ==
              AudioServiceRepeatMode.one,
        );
        emissions.clear();

        mockJustAudio.emitPlaybackEvent(
          mockJustAudio.playerIds.last,
          processingStateIndex: 4, // ProcessingState.completed
          currentIndex: mockJustAudio.currentPlayerIndex,
        );
        await _waitUntil(
          () =>
              !AudioPlayerService.instance.isTransitioningTrack &&
              handler.playbackState.valueOrNull?.playing == true &&
              handler.playbackState.valueOrNull?.processingState ==
                  AudioProcessingState.ready,
        );
        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(emissions.any((s) => !s.playing), isFalse);

        // RepeatMode.all at last track wraps to index 0 while keeping playing: true.
        await AudioPlayerService.instance.setRepeatMode(RepeatMode.all);
        await _waitUntil(
          () =>
              handler.playbackState.valueOrNull?.repeatMode ==
              AudioServiceRepeatMode.all,
        );
        emissions.clear();

        mockJustAudio.emitPlaybackEvent(
          mockJustAudio.playerIds.last,
          processingStateIndex: 4, // ProcessingState.completed
          currentIndex: mockJustAudio.currentPlayerIndex,
        );
        await _waitUntil(
          () =>
              AudioPlayerService.instance.currentState.currentIndex == 0 &&
              !AudioPlayerService.instance.isTransitioningTrack &&
              handler.playbackState.valueOrNull?.playing == true,
          reason: 'RepeatMode.all should wrap to index 0 and clear transition guard',
        );
        expect(AudioPlayerService.instance.currentState.currentIndex, equals(0));
        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(emissions.any((s) => !s.playing), isFalse);
      },
    );

    test(
      'emits playing: false and AudioProcessingState.completed at end of queue with RepeatMode.off',
      () async {
        final songs = [_makeLocalSong(0)];
        await AudioPlayerService.instance.setRepeatMode(RepeatMode.off);
        await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
        await handler.play();
        await _waitUntil(() => handler.playbackState.valueOrNull?.playing == true);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);

        mockJustAudio.emitPlaybackEvent(
          mockJustAudio.playerIds.last,
          processingStateIndex: 4, // ProcessingState.completed
          currentIndex: 0,
        );
        await _waitUntil(
          () =>
              !AudioPlayerService.instance.isTransitioningTrack &&
              handler.playbackState.valueOrNull?.processingState ==
                  AudioProcessingState.completed,
        );

        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
        expect(handler.playbackState.valueOrNull?.playing, isFalse);
        expect(
          handler.playbackState.valueOrNull?.processingState,
          equals(AudioProcessingState.completed),
        );
      },
    );

    test(
      'explicit pause() emits playing: false and clears transition guard mid-transition',
      () async {
        final origResolver = YouTubeBackend.instance.streamResolverOverride;
        final resolveGate = Completer<void>();
        addTearDown(() {
          YouTubeBackend.instance.streamResolverOverride = origResolver;
          if (!resolveGate.isCompleted) resolveGate.complete();
        });

        YouTubeBackend.instance.streamResolverOverride = (
          videoId, {
          StreamQuality quality = StreamQuality.high,
        }) async {
          await resolveGate.future;
          return ResolvedAudioStream(
            url: 'https://example.com/audio/$videoId.m4a',
            format: 'M4A',
            bitrateKbps: 160,
            requiresProxy: false,
          );
        };

        final songs = [
          _makeLocalSong(0),
          _makeYtmSong(1, videoId: 'bg_pause_1'),
        ];
        await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
        await handler.play();
        await _waitUntil(() => handler.playbackState.valueOrNull?.playing == true);

        mockJustAudio.emitPlaybackEvent(
          mockJustAudio.playerIds.last,
          processingStateIndex: 4, // ProcessingState.completed
          currentIndex: 0,
        );
        await _waitUntil(
          () =>
              AudioPlayerService.instance.isTransitioningTrack &&
              handler.playbackState.valueOrNull?.playing == true,
        );
        expect(AudioPlayerService.instance.isTransitioningTrack, isTrue);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);

        // User explicitly pauses while next track is still resolving.
        await handler.pause();
        await _waitUntil(
          () =>
              !AudioPlayerService.instance.isTransitioningTrack &&
              !AudioPlayerService.instance.currentState.isPlaying &&
              handler.playbackState.valueOrNull?.playing == false,
        );

        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
        expect(handler.playbackState.valueOrNull?.playing, isFalse);

        // Even after the pending resolution completes, playback must stay paused.
        resolveGate.complete();
        await pumpEventQueue(times: 20);
        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
        expect(handler.playbackState.valueOrNull?.playing, isFalse);
      },
    );

    test(
      'failed next-track load clears transition guard and emits playing: false',
      () async {
        final origResolver = YouTubeBackend.instance.streamResolverOverride;
        addTearDown(() {
          YouTubeBackend.instance.streamResolverOverride = origResolver;
        });

        YouTubeBackend.instance.streamResolverOverride = (
          videoId, {
          StreamQuality quality = StreamQuality.high,
        }) async {
          throw StateError('Simulated stream resolution failure');
        };

        final songs = [
          _makeLocalSong(0),
          _makeYtmSong(1, videoId: 'bg_fail_1'),
        ];
        await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
        await handler.play();
        await _waitUntil(() => handler.playbackState.valueOrNull?.playing == true);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);

        mockJustAudio.emitPlaybackEvent(
          mockJustAudio.playerIds.last,
          processingStateIndex: 4, // ProcessingState.completed
          currentIndex: 0,
        );
        await _waitUntil(
          () =>
              !AudioPlayerService.instance.isTransitioningTrack &&
              AudioPlayerService.instance.currentState.lastError != null &&
              handler.playbackState.valueOrNull?.playing == false,
        );

        expect(AudioPlayerService.instance.isTransitioningTrack, isFalse);
        expect(AudioPlayerService.instance.currentState.isPlaying, isFalse);
        expect(AudioPlayerService.instance.currentState.lastError, isNotNull);
        expect(handler.playbackState.valueOrNull?.playing, isFalse);
      },
    );
  });
}
