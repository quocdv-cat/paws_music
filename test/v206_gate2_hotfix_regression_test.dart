import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _localTrack(
  int idx, {
  String? id,
  String? filePath,
  String? title,
}) {
  final songId = id ?? 'gate2_local_$idx';
  return Song(
    id: songId,
    title: title ?? 'Gate2 Local $idx',
    artist: 'Artist $idx',
    album: 'Album $idx',
    albumArtist: 'Artist $idx',
    genre: 'Electronic',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: 180000,
    filePath: filePath ?? '/storage/emulated/0/Music/$songId.mp3',
    fileName: '$songId.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4200000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _contentUriTrack(int idx, {String? id}) {
  final songId = id ?? 'gate2_content_$idx';
  return _localTrack(
    idx,
    id: songId,
    filePath: 'content://media/external/audio/media/${1000 + idx}',
    title: 'Gate2 Content $idx',
  );
}

Song _ytmTrack(int idx, {String? videoId}) {
  final vid = videoId ?? 'gate2_vid_$idx';
  return Song(
    id: 'ytm_$vid',
    title: 'Gate2 YTM $idx',
    artist: 'YTM Artist $idx',
    album: 'YouTube Music Playlist',
    albumArtist: 'YTM Artist $idx',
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
    fileSize: 3600000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _Gate2JustAudioMock {
  Duration defaultLoadDuration = const Duration(minutes: 3);
  bool Function(String uri)? shouldFailLoadUri;
  bool emitEventChannelErrorOnLoadFailure = false;
  final List<String> loadedUris = [];
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final Map<String, int> _currentIndices = {};
  String? lastInitializedPlayerId;

  void resetHooks() {
    shouldFailLoadUri = null;
    emitEventChannelErrorOnLoadFailure = false;
    loadedUris.clear();
  }

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          lastInitializedPlayerId = playerId;
          _currentIndices[playerId] = 0;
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

  String _extractActiveUri(Map<dynamic, dynamic>? args) {
    final msg = args?['audioSource'] ?? args?['audioSourceMessage'];
    final initialIdx = (args?['initialIndex'] as int?) ?? 0;
    if (msg is Map) {
      if (msg['type'] == 'concatenating') {
        final children =
            (msg['children'] ?? msg['audioSources']) as List<dynamic>?;
        if (children != null &&
            initialIdx >= 0 &&
            initialIdx < children.length) {
          final active = children[initialIdx];
          if (active is Map && active['uri'] is String) {
            return active['uri'] as String;
          }
        }
      }
      if (msg['uri'] is String) {
        return msg['uri'] as String;
      }
    }
    return '';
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
            final initialIdx = (args?['initialIndex'] as int?) ?? 0;
            final activeUri = _extractActiveUri(args);
            loadedUris.add(activeUri);
            if (shouldFailLoadUri?.call(activeUri) == true) {
              if (emitEventChannelErrorOnLoadFailure) {
                emitPlaybackError(
                  playerId,
                  errorCode: 2005,
                  message:
                      'Source error: FileNotFoundException ENOENT ($activeUri)',
                  currentIndex: initialIdx,
                );
              }
              throw PlatformException(
                code: '0',
                message: 'Source error: FileNotFoundException ENOENT ($activeUri)',
              );
            }
            _currentIndices[playerId] = initialIdx;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3, // ready
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: initialIdx,
            );
            return {'duration': defaultLoadDuration.inMicroseconds};

          case 'play':
            emitDataEvent(playerId, playing: true);
            return {};

          case 'pause':
            emitDataEvent(playerId, playing: false);
            return {};

          case 'stop':
            emitDataEvent(playerId, playing: false);
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 0, // idle
              updatePositionMicros: 0,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: 0,
            );
            return {};

          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            final targetIdx =
                (args?['index'] as int?) ?? (_currentIndices[playerId] ?? 0);
            _currentIndices[playerId] = targetIdx;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: targetIdx,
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

  void emitPlaybackEvent(
    String playerId, {
    int processingStateIndex = 3,
    int updatePositionMicros = 0,
    int bufferedPositionMicros = 0,
    int? durationMicros,
    int? currentIndex,
  }) {
    _eventSinks[playerId]?.success({
      'processingState': processingStateIndex,
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'updatePosition': updatePositionMicros,
      'bufferedPosition': bufferedPositionMicros,
      'duration': durationMicros,
      'icyMetadata': null,
      'currentIndex': currentIndex,
      'androidAudioSessionId': 1,
    });
  }

  void emitPlaybackError(
    String playerId, {
    int errorCode = 2005,
    String message = 'Source error: FileNotFoundException ENOENT',
    int? currentIndex,
  }) {
    // Matches just_audio 0.10.x Android ExoPlayer runtime error delivery:
    // PlaybackEventMessage with processingState=idle + errorCode + errorMessage
    // routed into AudioPlayer.errorStream as PlayerException.
    emitDataEvent(playerId, playing: false);
    _eventSinks[playerId]?.success({
      'processingState': 0, // idle
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'updatePosition': 0,
      'bufferedPosition': 0,
      'duration': null,
      'icyMetadata': null,
      'currentIndex': currentIndex ?? _currentIndices[playerId],
      'androidAudioSessionId': 1,
      'errorCode': errorCode,
      'errorMessage': message,
    });
  }

  void emitDataEvent(String playerId, {required bool playing}) {
    _dataSinks[playerId]?.success({
      'playing': playing,
      'volume': 1.0,
      'speed': 1.0,
      'pitch': 1.0,
      'loopMode': 0,
      'shuffleMode': 0,
      'skipSilenceEnabled': false,
    });
  }
}

class _FakeNativeMediaSessionBridge implements PawsNativeMediaSessionBridge {
  int installCalls = 0;
  int clearMetadataCalls = 0;
  bool installResult = true;
  bool clearResult = true;

  @override
  Future<bool> installIdempotentMediaKeyCallback() async {
    installCalls++;
    return installResult;
  }

  @override
  Future<bool> clearMediaMetadata() async {
    clearMetadataCalls++;
    return clearResult;
  }
}

Future<void> _pumpMicrotasks([int rounds = 10]) async {
  for (var i = 0; i < rounds; i++) {
    await Future<void>.value();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final audioMock = _Gate2JustAudioMock();
  late AudioPlayerService service;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    audioMock.install();
    service = AudioPlayerService.instance;
    await service.ensureInitialized();
  });

  setUp(() async {
    audioMock.resetHooks();
    service.localFileExistsOverride = null;
    YouTubeBackend.instance.streamResolverOverride = null;
    await service.setRepeatMode(RepeatMode.off);
    if (service.currentState.shuffleMode == ShuffleMode.on) {
      await service.toggleShuffle();
    }
    await service.clearQueue();
    await PawsMediaSessionService.resetForTesting();
  });

  tearDown(() async {
    service.localFileExistsOverride = null;
    YouTubeBackend.instance.streamResolverOverride = null;
    await PawsMediaSessionService.resetForTesting();
  });

  group('Gate 2 Hotfix #6 — Missing Local File Bounded Auto-Skip', () {
    test(
      'skips a deleted local file between two valid tracks and keeps PLAYING',
      () async {
        final valid0 = _localTrack(0, id: 'valid_0');
        final missing1 = _localTrack(1, id: 'missing_1');
        final valid2 = _localTrack(2, id: 'valid_2');

        service.localFileExistsOverride = (path) => !path.contains('missing_');

        await service.playQueueForced([valid0, missing1, valid2], startIndex: 0);
        await _pumpMicrotasks();

        expect(service.currentState.currentSong?.id, 'valid_0');
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);

        // Advance from valid_0 -> missing_1; must auto-skip missing_1 and play valid_2!
        await service.next();
        await _pumpMicrotasks();

        expect(service.currentState.currentSong?.id, 'valid_2');
        expect(service.currentState.currentIndex, 2);
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.processingState, ProcessingState.ready);
        expect(service.currentState.lastError, isNull);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);
      },
    );

    test(
      'skips multiple consecutive missing local files under cap (up to maxConsecutiveMissingSkips)',
      () async {
        final songs = <Song>[
          _localTrack(0, id: 'valid_start'),
          _localTrack(1, id: 'missing_1'),
          _localTrack(2, id: 'missing_2'),
          _localTrack(3, id: 'missing_3'),
          _localTrack(4, id: 'missing_4'),
          _localTrack(5, id: 'missing_5'),
          _localTrack(6, id: 'valid_target'),
        ];

        service.localFileExistsOverride = (path) => !path.contains('missing_');

        await service.playQueueForced(songs, startIndex: 0);
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, 'valid_start');
        expect(service.currentState.isPlaying, isTrue);

        // Stepping to missing_1 skips 5 consecutive missing tracks and lands on valid_target.
        await service.next();
        await _pumpMicrotasks();

        expect(service.currentState.currentSong?.id, 'valid_target');
        expect(service.currentState.currentIndex, 6);
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);
      },
    );

    test(
      'stops cleanly without infinite loop when all tracks are missing (RepeatMode.off & RepeatMode.all)',
      () async {
        final allMissing = <Song>[
          _localTrack(0, id: 'missing_a'),
          _localTrack(1, id: 'missing_b'),
          _localTrack(2, id: 'missing_c'),
        ];
        service.localFileExistsOverride = (_) => false;

        // RepeatMode.off
        await service.setRepeatMode(RepeatMode.off);
        await service.playQueueForced(allMissing, startIndex: 0);
        await _pumpMicrotasks();

        expect(service.currentState.isPlaying, isFalse);
        expect(service.currentState.processingState, ProcessingState.idle);
        expect(service.currentState.lastError, isNotNull);
        expect(service.currentState.currentIndex, 2);

        // RepeatMode.all must STILL terminate without wrapping forever!
        await service.clearQueue();
        await service.setRepeatMode(RepeatMode.all);
        await service.playQueueForced(allMissing, startIndex: 0);
        await _pumpMicrotasks();

        expect(service.currentState.isPlaying, isFalse);
        expect(service.currentState.processingState, ProcessingState.idle);
        expect(service.currentState.lastError, isNotNull);
        expect(
          service.consecutiveLocalLoadErrorsForTest,
          lessThanOrEqualTo(AudioPlayerService.maxConsecutiveMissingSkips),
        );
      },
    );

    test(
      'halts cleanly once consecutive missing tracks exceed maxConsecutiveMissingSkips',
      () async {
        // 7 missing tracks in a row followed by a valid track at index 7:
        // cap = 5 skips (checks indices 0..5 -> 6 failed tracks) and stops cleanly.
        final songs = <Song>[
          for (var i = 0; i < 7; i++) _localTrack(i, id: 'missing_$i'),
          _localTrack(7, id: 'valid_beyond_cap'),
        ];
        service.localFileExistsOverride = (path) => !path.contains('missing_');

        await service.playQueueForced(songs, startIndex: 0);
        await _pumpMicrotasks();

        expect(service.currentState.isPlaying, isFalse);
        expect(service.currentState.processingState, ProcessingState.idle);
        expect(service.currentState.lastError, isNotNull);
        expect(
          service.consecutiveLocalLoadErrorsForTest,
          AudioPlayerService.maxConsecutiveMissingSkips,
        );
        expect(service.currentState.currentIndex, 5);
      },
    );

    test(
      'resets consecutive skip counter after a valid track loads so a later missing burst also skips cleanly',
      () async {
        final songs = <Song>[
          _localTrack(0, id: 'missing_burst1_a'),
          _localTrack(1, id: 'missing_burst1_b'),
          _localTrack(2, id: 'missing_burst1_c'),
          _localTrack(3, id: 'valid_middle'),
          _localTrack(4, id: 'missing_burst2_a'),
          _localTrack(5, id: 'missing_burst2_b'),
          _localTrack(6, id: 'missing_burst2_c'),
          _localTrack(7, id: 'valid_end'),
        ];
        service.localFileExistsOverride = (path) => !path.contains('missing_');

        // Burst 1: 3 skips -> lands on valid_middle and resets counter to 0.
        await service.playQueueForced(songs, startIndex: 0);
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, 'valid_middle');
        expect(service.currentState.isPlaying, isTrue);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);

        // Burst 2: another 3 skips (total 6 across session > cap 5, but counter reset!) -> lands on valid_end!
        await service.next();
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, 'valid_end');
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);
      },
    );

    test(
      'respects RepeatMode.all wrap-around when missing track is at the tail of the queue',
      () async {
        final songs = <Song>[
          _localTrack(0, id: 'valid_head'),
          _localTrack(1, id: 'valid_mid'),
          _localTrack(2, id: 'missing_tail'),
        ];
        service.localFileExistsOverride = (path) => !path.contains('missing_');

        await service.setRepeatMode(RepeatMode.all);
        await service.playQueueForced(songs, startIndex: 1);
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, 'valid_mid');

        // Next moves to missing_tail (idx 2) -> skips & wraps to valid_head (idx 0)!
        await service.next();
        await _pumpMicrotasks();

        expect(service.currentState.currentSong?.id, 'valid_head');
        expect(service.currentState.currentIndex, 0);
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);
      },
    );

    test(
      'respects ShuffleMode.on order when auto-skipping missing local tracks',
      () async {
        final songs = <Song>[
          _localTrack(0, id: 'valid_anchor'),
          _localTrack(1, id: 'missing_s1'),
          _localTrack(2, id: 'missing_s2'),
          _localTrack(3, id: 'valid_survivor'),
        ];
        service.localFileExistsOverride = (path) => !path.contains('missing_');

        await service.setRepeatMode(RepeatMode.all);
        await service.playQueueForced(songs, startIndex: 0);
        await _pumpMicrotasks();
        await service.toggleShuffle();
        await _pumpMicrotasks();
        expect(service.currentState.shuffleMode, ShuffleMode.on);
        expect(service.currentState.currentSong?.id, 'valid_anchor');

        // Stepping forward in shuffled order must skip any missing tracks and land on valid_survivor.
        await service.next();
        await _pumpMicrotasks();

        expect(service.currentState.currentSong?.id, 'valid_survivor');
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);
      },
    );

    test(
      'handles reactive ExoPlayer ENOENT on content:// URI during load AND mid-playback stream error',
      () async {
        final c0 = _contentUriTrack(0, id: 'content_ok_0');
        final c1 = _contentUriTrack(1, id: 'content_deleted_1');
        final c2 = _contentUriTrack(2, id: 'content_ok_2');

        // 1. Load-time PlayerException on content:// URI (cannot be checked via File.existsSync).
        audioMock.shouldFailLoadUri = (uri) => uri.contains('/1001');

        await service.playQueueForced([c0, c1, c2], startIndex: 0);
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, 'content_ok_0');

        await service.next();
        await _pumpMicrotasks();

        expect(service.currentState.currentSong?.id, 'content_ok_2');
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);

        // 2. Simulate exact 60-minute soak failure: ExoPlayer advances into
        // deleted slot 1 (content_deleted_1) inside the gapless window and emits
        // PlaybackEvent(idle, errorCode=2005, currentIndex=1) -> errorStream!
        audioMock.shouldFailLoadUri = null;
        await service.playQueueForced([c0, c1, c2], startIndex: 0);
        await _pumpMicrotasks();
        expect(service.currentState.isPlaying, isTrue);

        final skippedFuture = service.stateStream
            .firstWhere(
              (s) => s.currentSong?.id == 'content_ok_2' && s.isPlaying,
            )
            .timeout(const Duration(seconds: 2));
        final pid = audioMock.lastInitializedPlayerId!;
        audioMock.emitPlaybackError(
          pid,
          errorCode: 2005,
          message: 'Source error: FileNotFoundException ENOENT',
          currentIndex: 1, // failed window slot -> c1 (content_deleted_1)
        );
        await skippedFuture;

        // Must have auto-skipped past failed slot 1 (c1) directly to c2 and resumed PLAYING!
        expect(service.currentState.currentSong?.id, 'content_ok_2');
        expect(service.currentState.currentIndex, 2);
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.processingState, ProcessingState.ready);
        expect(service.currentState.lastError, isNull);
        expect(service.autoSkipInFlightForTest, isFalse);
      },
    );

    test(
      'prevents double-skip past valid next track when both _loadIndex AND errorStream report the same missing track',
      () async {
        final c0 = _contentUriTrack(0, id: 'nodup_ok_0');
        final c1 = _contentUriTrack(1, id: 'nodup_missing_1');
        final c2 = _contentUriTrack(2, id: 'nodup_ok_2');
        final c3 = _contentUriTrack(3, id: 'nodup_ok_3');

        // Order 1: Android emits PlaybackEvent(errorCode=2005) concurrently
        // while load() is in flight and rejecting for c1.
        audioMock.shouldFailLoadUri = (uri) => uri.contains('/1001');
        audioMock.emitEventChannelErrorOnLoadFailure = true;

        await service.playQueueForced([c0, c1, c2, c3], startIndex: 0);
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, 'nodup_ok_0');

        await service.next();
        await _pumpMicrotasks(20);

        // Must land strictly on c2 (NEVER double-skip to c3)!
        expect(service.currentState.currentSong?.id, 'nodup_ok_2');
        expect(service.currentState.currentIndex, 2);
        expect(service.currentState.isPlaying, isTrue);
        expect(service.currentState.lastError, isNull);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);

        // Order 2: Stale delayed errorStream event from already-skipped c1
        // arrives AFTER c2 is loaded and actively playing!
        final pid = audioMock.lastInitializedPlayerId!;
        audioMock.emitPlaybackError(
          pid,
          errorCode: 2005,
          message: 'Source error: FileNotFoundException ENOENT (/1001)',
          currentIndex: 1, // slot of already-skipped c1
        );
        // Restore playing=true immediately if mock's emitPlaybackError sent data event,
        // or verify c2 was NOT skipped to c3!
        await _pumpMicrotasks(20);
        expect(service.currentState.currentSong?.id, 'nodup_ok_2');
        expect(service.currentState.currentIndex, 2);
        expect(service.consecutiveLocalLoadErrorsForTest, 0);
      },
    );

    test(
      'preserves YTM expired-stream recovery without misrouting to local missing-file auto-skip',
      () async {
        var resolveCalls = 0;
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {StreamQuality quality = StreamQuality.high}) async {
              resolveCalls++;
              return ResolvedAudioStream(
                url: 'https://example.invalid/stream/$videoId/$resolveCalls',
                format: 'OPUS',
                bitrateKbps: 160,
                headers: const {},
                requiresProxy: false,
              );
            };

        final ytm0 = _ytmTrack(0, videoId: 'ytm_recover_0');
        final local1 = _localTrack(1, id: 'local_after_ytm');

        await service.playQueueForced([ytm0, local1], startIndex: 0);
        await _pumpMicrotasks();
        expect(service.currentState.currentSong?.id, ytm0.id);
        expect(resolveCalls, 1);

        // Stream error on ytm:// must trigger YTM force-refresh recovery, NOT skip to local_after_ytm.
        service.handlePlaybackStreamErrorForTest('Source error: HTTP 403');
        await _pumpMicrotasks(25);

        expect(resolveCalls, greaterThanOrEqualTo(2));
        expect(service.currentState.currentSong?.id, ytm0.id);
      },
    );
  });

  group('Gate 2 Hotfix #1 & #11 — Native Bridge, Idempotent Play/Pause & Metadata Clear', () {
    test(
      'PawsMediaSessionService.init installs native idempotent callback and PawsAudioHandler play/pause are idempotent',
      () async {
        final fakeBridge = _FakeNativeMediaSessionBridge();
        PawsMediaSessionService.nativeBridgeForTesting = fakeBridge;

        final song = _localTrack(0, id: 'idem_0');
        await service.playQueueForced([song], startIndex: 0);
        await _pumpMicrotasks();

        late PawsAudioHandler handler;
        PawsMediaSessionService.initForTesting = () async {
          handler = PawsAudioHandler(
            playerService: service,
            artworkResolver: NotificationArtworkResolver.instance,
            nativeBridge: fakeBridge,
          );
          return handler;
        };

        await PawsMediaSessionService.init(playerService: service);
        await _pumpMicrotasks();

        expect(fakeBridge.installCalls, greaterThanOrEqualTo(1));
        expect(service.currentState.isPlaying, isTrue);

        // Explicit play() while PLAYING stays PLAYING.
        await handler.play();
        await handler.play();
        await _pumpMicrotasks();
        expect(service.currentState.isPlaying, isTrue);

        // Explicit pause() transitions to PAUSED and repeated pause() stays PAUSED.
        await handler.pause();
        await _pumpMicrotasks();
        expect(service.currentState.isPlaying, isFalse);
        await handler.pause();
        await _pumpMicrotasks();
        expect(service.currentState.isPlaying, isFalse);

        // MediaButton.media click() toggles PAUSED -> PLAYING -> PAUSED.
        await handler.click(MediaButton.media);
        await _pumpMicrotasks();
        expect(service.currentState.isPlaying, isTrue);
        await handler.click(MediaButton.media);
        await _pumpMicrotasks();
        expect(service.currentState.isPlaying, isFalse);
      },
    );

    test(
      'YTM sign-out and clearQueue clear Dart mediaItem AND invoke native clearMediaMetadata()',
      () async {
        final fakeBridge = _FakeNativeMediaSessionBridge();
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {StreamQuality quality = StreamQuality.high}) async =>
                ResolvedAudioStream(
                  url: 'https://example.invalid/stream/$videoId',
                  format: 'OPUS',
                  bitrateKbps: 160,
                  headers: const {},
                  requiresProxy: false,
                );

        final handler = PawsAudioHandler(
          playerService: service,
          artworkResolver: NotificationArtworkResolver.instance,
          nativeBridge: fakeBridge,
        );
        addTearDown(handler.dispose);

        // 1. Play a YTM-only queue -> metadata is published.
        final ytm0 = _ytmTrack(0, videoId: 'signout_vid_0');
        final ytm1 = _ytmTrack(1, videoId: 'signout_vid_1');
        await service.playQueueForced([ytm0, ytm1], startIndex: 0);
        await _pumpMicrotasks();

        expect(handler.mediaItem.valueOrNull?.id, ytm0.id);
        expect(handler.queue.value.length, 2);
        expect(fakeBridge.clearMetadataCalls, 0);

        // Sign out -> stops playback, strips all ytm://, sets mediaItem=null, AND calls native clearMediaMetadata!
        await service.stopAndStripYouTubeTracksOnSignOut();
        await _pumpMicrotasks();

        expect(service.currentState.queue, isEmpty);
        expect(handler.queue.value, isEmpty);
        expect(handler.mediaItem.valueOrNull, isNull);
        expect(
          handler.playbackState.value.processingState,
          AudioProcessingState.idle,
        );
        expect(fakeBridge.clearMetadataCalls, 1);

        // 2. Load a local queue then call clearQueue() -> clears Dart mediaItem & calls native clearMediaMetadata again!
        final local0 = _localTrack(0, id: 'clear_local_0');
        await service.playQueueForced([local0], startIndex: 0);
        await _pumpMicrotasks();
        expect(handler.mediaItem.valueOrNull?.id, local0.id);

        await service.clearQueue();
        await _pumpMicrotasks();

        expect(handler.mediaItem.valueOrNull, isNull);
        expect(handler.queue.value, isEmpty);
        expect(fakeBridge.clearMetadataCalls, 2);
      },
    );

    test(
      'YTM sign-out on mixed queue replaces stale YTM mediaItem with remaining local track',
      () async {
        final fakeBridge = _FakeNativeMediaSessionBridge();
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {StreamQuality quality = StreamQuality.high}) async =>
                ResolvedAudioStream(
                  url: 'https://example.invalid/stream/$videoId',
                  format: 'OPUS',
                  bitrateKbps: 160,
                  headers: const {},
                  requiresProxy: false,
                );

        final handler = PawsAudioHandler(
          playerService: service,
          artworkResolver: NotificationArtworkResolver.instance,
          nativeBridge: fakeBridge,
        );
        addTearDown(handler.dispose);

        final ytm0 = _ytmTrack(0, videoId: 'mixed_ytm_0');
        final local1 = _localTrack(1, id: 'mixed_local_1', title: 'Local Survivor');
        await service.playQueueForced([ytm0, local1], startIndex: 0);
        await _pumpMicrotasks();
        expect(handler.mediaItem.valueOrNull?.id, ytm0.id);

        await service.stopAndStripYouTubeTracksOnSignOut();
        await _pumpMicrotasks();

        expect(service.currentState.queue.length, 1);
        expect(service.currentState.isPlaying, isFalse);
        expect(handler.mediaItem.valueOrNull?.id, local1.id);
        expect(handler.mediaItem.valueOrNull?.title, 'Local Survivor');
        expect(fakeBridge.clearMetadataCalls, 0);
      },
    );
  });
}
