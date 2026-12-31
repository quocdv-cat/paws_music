import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/audio/native_audio_effects_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/audio/replay_gain_parser.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _localSong(
  int idx, {
  String? id,
  String? title,
  String? artist,
  int durationMs = 180000,
}) {
  final songId = id ?? 'p16_local_$idx';
  return Song(
    id: songId,
    title: title ?? 'Phase16 Local $idx',
    artist: artist ?? 'Artist $idx',
    album: 'Album $idx',
    albumArtist: artist ?? 'Artist $idx',
    genre: 'Indie',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: '/storage/emulated/0/Music/$songId.mp3',
    fileName: '$songId.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4500000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _ytmSong(int idx, {String? videoId, int durationMs = 180000}) {
  final vid = videoId ?? 'p16_vid_$idx';
  return Song(
    id: 'p16_ytm_$vid',
    title: 'Phase16 YTM $idx',
    artist: 'YTM Artist $idx',
    album: 'YTM Album $idx',
    albumArtist: 'YTM Artist $idx',
    genre: 'Pop',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: 'ytm://$vid',
    fileName: vid,
    format: 'OPUS',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 3800000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

/// Deterministic mock for `com.example.paws_music/audio_effects` that records
/// every loudness/EQ/effects platform invocation.
class _MockNativeEffectsChannel {
  final List<({String method, Map<String, dynamic> args})> calls = [];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.example.paws_music/audio_effects'),
          (call) async {
            final rawArgs = call.arguments;
            final args = rawArgs is Map
                ? rawArgs.map((k, v) => MapEntry(k.toString(), v))
                : <String, dynamic>{};
            calls.add((method: call.method, args: args));
            if (call.method == 'attachSession' ||
                call.method == 'setEffects' ||
                call.method == 'setEqualizer') {
              return <String, Object>{
                'hasProbedHardware': true,
                'equalizerSupported': true,
                'bassBoostSupported': true,
                'virtualizerSupported': true,
                'reverbSupported': true,
                'isHardwareSupported': true,
              };
            }
            return true;
          },
        );
  }

  void clear() => calls.clear();
}

class _FakeBrowseDelegate implements PawsMediaBrowseDelegate {
  _FakeBrowseDelegate({this.recent = const [], this.local = const []});

  final List<Song> recent;
  final List<Song> local;

  @override
  Future<List<Song>> getRecentSongs({int limit = 25}) async =>
      recent.take(limit).toList(growable: false);

  @override
  Future<List<Song>> getFavoriteSongs({int limit = 50}) async => const [];

  @override
  Future<List<Song>> getLocalSongs({int limit = 50}) async =>
      local.take(limit).toList(growable: false);

  @override
  Future<List<PawsBrowsePlaylist>> getPlaylists() async => const [];

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async => const [];

  @override
  Future<List<Song>> searchSongs(String query, {int limit = 25}) async {
    final lower = query.toLowerCase();
    return [
      ...recent,
      ...local,
    ].where((s) => s.title.toLowerCase().contains(lower)).take(limit).toList();
  }

  @override
  Future<Song?> getSongById(String songId) async {
    for (final s in [...recent, ...local]) {
      if (s.id == songId) return s;
    }
    return null;
  }
}

class _ThrowingBrowseDelegate implements PawsMediaBrowseDelegate {
  Never _boom(String op) => throw StateError('delegate boom: $op');

  @override
  Future<List<Song>> getRecentSongs({int limit = 25}) async =>
      _boom('getRecentSongs');

  @override
  Future<List<Song>> getFavoriteSongs({int limit = 50}) async =>
      _boom('getFavoriteSongs');

  @override
  Future<List<Song>> getLocalSongs({int limit = 50}) async =>
      _boom('getLocalSongs');

  @override
  Future<List<PawsBrowsePlaylist>> getPlaylists() async =>
      _boom('getPlaylists');

  @override
  Future<List<Song>> getPlaylistSongs(String playlistId) async =>
      _boom('getPlaylistSongs');

  @override
  Future<List<Song>> searchSongs(String query, {int limit = 25}) async =>
      _boom('searchSongs');

  @override
  Future<Song?> getSongById(String songId) async => _boom('getSongById');
}

class _ThrowingArtworkResolver extends NotificationArtworkResolver {
  _ThrowingArtworkResolver({required super.fallbackFileProvider});

  @override
  Future<ResolvedNotificationArtwork> resolve(Song song) async {
    throw StateError('artwork resolve boom for ${song.id}');
  }
}

/// Throwing `AudioPlayerService` fake used to verify M5 callback exception
/// isolation across every `PawsAudioHandler` override.
class _ThrowingAudioPlayerService implements AudioPlayerService {
  _ThrowingAudioPlayerService(PlayerStateModel initialState)
    : _stateSubject = BehaviorSubject<PlayerStateModel>.seeded(initialState);

  final BehaviorSubject<PlayerStateModel> _stateSubject;
  final BehaviorSubject<bool> _notifSubject = BehaviorSubject<bool>.seeded(
    true,
  );
  bool throwOnStateRead = false;

  void setState(PlayerStateModel state) => _stateSubject.add(state);

  @override
  Stream<PlayerStateModel> get stateStream => _stateSubject.stream;

  @override
  PlayerStateModel get currentState {
    if (throwOnStateRead) {
      throw StateError('currentState getter boom');
    }
    return _stateSubject.value;
  }

  @override
  Stream<bool> get enableNotificationStream => _notifSubject.stream;

  @override
  bool get enableNotification => _notifSubject.value;

  @override
  bool get hasNextTrack =>
      _stateSubject.value.currentIndex + 1 < _stateSubject.value.queue.length;

  Never _boom(String op) => throw StateError('service boom: $op');

  @override
  Future<void> play() async => _boom('play');

  @override
  Future<void> pause() async => _boom('pause');

  @override
  Future<void> stop() async => _boom('stop');

  @override
  Future<void> seek(Duration position) async => _boom('seek');

  @override
  Future<void> next() async => _boom('next');

  @override
  Future<void> previous() async => _boom('previous');

  @override
  Future<void> playIndex(int index) async => _boom('playIndex');

  @override
  Future<void> setRepeatMode(RepeatMode mode) async => _boom('setRepeatMode');

  @override
  Future<void> toggleShuffle() async => _boom('toggleShuffle');

  @override
  Future<void> setSpeed(double speed) async => _boom('setSpeed');

  @override
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async =>
      _boom('playQueue');

  @override
  Future<void> addToQueue(Song song) async => _boom('addToQueue');

  @override
  Future<void> addNext(Song song) async => _boom('addNext');

  @override
  Future<void> removeFromQueueAt(int index) async => _boom('removeFromQueueAt');

  Future<void> closeForTest() async {
    await _stateSubject.close();
    await _notifSubject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      _boom(invocation.memberName.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock(respectInitialIndex: true);
  final effectsMock = _MockNativeEffectsChannel();
  late AudioPlayerService player;
  late Directory tempDir;
  late File fallbackFile;
  late NotificationArtworkResolver resolver;
  late PawsAudioHandler handler;
  late DateTime fakeNow;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('paws_p16_reg_');
    fallbackFile = File(p.join(tempDir.path, 'fallback.png'));
    await fallbackFile.writeAsBytes(const [137, 80, 78, 71]);
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    effectsMock.install();
    YouTubeBackend.instance.streamResolverOverride =
        (videoId, {StreamQuality quality = StreamQuality.high}) async {
          return ResolvedAudioStream(
            url: 'https://example.com/audio/$videoId.m4a',
            format: 'M4A',
            bitrateKbps: 160,
            requiresProxy: false,
          );
        };
    player = AudioPlayerService.instance;
    await player.ensureInitialized();
  });

  tearDownAll(() async {
    YouTubeBackend.instance.streamResolverOverride = null;
    if (await tempDir.exists()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  setUp(() async {
    fakeNow = DateTime(2026, 12, 30, 12, 0, 0);
    SharedPreferences.setMockInitialValues({});
    justAudioMock.completeAllPendingPlays();
    justAudioMock.resetHooks();
    effectsMock.clear();
    YouTubeBackend.instance.streamResolverOverride =
        (videoId, {StreamQuality quality = StreamQuality.high}) async {
          return ResolvedAudioStream(
            url: 'https://example.com/audio/$videoId.m4a',
            format: 'M4A',
            bitrateKbps: 160,
            requiresProxy: false,
          );
        };

    player.resetDuckForTest();
    player.clearReplayGainCachesForTest();
    player.setCrossfadeConfig(const AudioCrossfadeConfig(enabled: false));
    await player.setReplayGainMode(ReplayGainMode.off);
    await player.setVolume(1.0);
    await player.applyEqualizerState(const EqualizerState());
    await player.applyAdvancedSettings(
      crossfadeSeconds: 0,
      gaplessPlayback: true,
      playbackSpeed: 1.0,
      pitch: 1.0,
    );
    await player.applyPlaybackSettings(
      enableNotification: true,
      autoPlay: false,
      rememberQueue: true,
      resumePlayback: true,
    );
    await player.setRepeatMode(RepeatMode.off);
    if (player.currentState.shuffleMode == ShuffleMode.on) {
      await player.toggleShuffle();
    }
    await player.setSmartQueueEnabled(false);
    await player.clearQueue();
    justAudioMock.clearCalls();
    effectsMock.clear();

    resolver = NotificationArtworkResolver(
      fallbackFileProvider: () async => fallbackFile,
      assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
    );
    handler = PawsAudioHandler(
      playerService: player,
      artworkResolver: resolver,
      clock: () => fakeNow,
    );
  });

  tearDown(() async {
    await PawsMediaSessionService.resetForTesting();
    final loadGate = justAudioMock.pendingLoadCompleter;
    justAudioMock.pendingLoadCompleter = null;
    if (loadGate != null && !loadGate.isCompleted) {
      loadGate.complete();
    }
    final seekGate = justAudioMock.pendingSeekCompleter;
    justAudioMock.pendingSeekCompleter = null;
    if (seekGate != null && !seekGate.isCompleted) {
      seekGate.complete();
    }
    justAudioMock.holdPlayUntilPaused = false;
    justAudioMock.completeAllPendingPlays();
    player.resetDuckForTest();
    player.setCrossfadeConfig(const AudioCrossfadeConfig(enabled: false));
    await player.clearQueue();
    await handler.dispose();
  });

  // ===========================================================================
  // M6: Hardware DSP Probe State (existing regression coverage)
  // ===========================================================================
  group('Phase 1.6 MediaSession regressions', () {
    test('M6 preserves an explicit pre-session hardware probe=false', () {
      final capabilities =
          AudioEffectsCapabilities.fromMap(const <String, Object>{
            'hasProbedHardware': false,
            'equalizerSupported': false,
            'bassBoostSupported': false,
            'virtualizerSupported': false,
            'reverbSupported': false,
            'isHardwareSupported': false,
          });

      expect(capabilities.hasProbedHardware, isFalse);
      expect(capabilities.isHardwareSupported, isFalse);
    });

    test('M6 retains legacy probed default when key is absent', () {
      final capabilities = AudioEffectsCapabilities.fromMap(
        const <String, Object>{'equalizerSupported': false},
      );

      expect(capabilities.hasProbedHardware, isTrue);
    });

    test('M6 respects explicit probed=true after session attach', () {
      final capabilities =
          AudioEffectsCapabilities.fromMap(const <String, Object>{
            'hasProbedHardware': true,
            'equalizerSupported': true,
            'isHardwareSupported': true,
          });

      expect(capabilities.hasProbedHardware, isTrue);
      expect(capabilities.equalizerSupported, isTrue);
    });
  });

  // ===========================================================================
  // Native PLAY Idempotency vs PLAY_PAUSE Toggle
  // ===========================================================================
  group('Native PLAY idempotency vs PLAY_PAUSE click()', () {
    test(
      'repeated AudioPlayerService.play() and PawsAudioHandler.play() while PLAYING stay PLAYING without toggling or re-invoking native play',
      () async {
        final songs = [_localSong(0), _localSong(1)];
        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue(songs, startIndex: 0);
        justAudioMock.clearCalls();

        final firstPlayHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!firstPlayHit.isCompleted) firstPlayHit.complete();
        };

        // Start playback (stays pending under Android holdPlayUntilPaused).
        final activePlayFuture = handler.play();
        await firstPlayHit.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.playing &&
                  st.processingState == AudioProcessingState.ready,
            )
            .timeout(const Duration(seconds: 2));

        expect(player.currentState.isPlaying, isTrue);
        expect(justAudioMock.callsFor('play'), hasLength(1));
        expect(justAudioMock.callsFor('pause'), isEmpty);

        // Repeated KEYCODE_MEDIA_PLAY dispatches to handler.play() and
        // AudioPlayerService.play() must remain strictly idempotent.
        await handler.play();
        await player.play();
        await handler.play();
        await pumpEventQueue();

        expect(player.currentState.isPlaying, isTrue);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(
          handler.playbackState.valueOrNull?.controls.map((c) => c.action),
          contains(MediaAction.pause),
        );
        expect(justAudioMock.callsFor('play'), hasLength(1));
        expect(justAudioMock.callsFor('pause'), isEmpty);

        // Clean shutdown resolves the held Android play() future.
        await handler.pause();
        await activePlayFuture.timeout(const Duration(seconds: 2));
        expect(player.currentState.isPlaying, isFalse);
      },
    );

    test(
      'PawsAudioHandler.click(MediaButton.media) toggles PAUSED <-> PLAYING while play() never toggles PLAYING -> PAUSED',
      () async {
        final songs = [_localSong(0), _localSong(1)];
        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue(songs, startIndex: 0);
        justAudioMock.clearCalls();

        var playCalls = 0;
        var playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          playCalls++;
          if (!playHit.isCompleted) playHit.complete();
        };

        // 1. click(media) while PAUSED -> PLAYING.
        final clickPlay1 = handler.click(MediaButton.media);
        await playHit.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => st.playing)
            .timeout(const Duration(seconds: 2));
        expect(player.currentState.isPlaying, isTrue);
        expect(playCalls, equals(1));

        // 2. Explicit play() while PLAYING -> stays PLAYING (idempotent).
        await handler.play();
        await pumpEventQueue();
        expect(player.currentState.isPlaying, isTrue);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(playCalls, equals(1));

        // 3. click(media) while PLAYING -> toggles to PAUSED.
        await handler.click(MediaButton.media);
        await clickPlay1.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => !st.playing)
            .timeout(const Duration(seconds: 2));
        expect(player.currentState.isPlaying, isFalse);

        // 4. click(media) while PAUSED -> toggles back to PLAYING.
        playHit = Completer<void>();
        final clickPlay2 = handler.click(MediaButton.media);
        await playHit.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => st.playing)
            .timeout(const Duration(seconds: 2));
        expect(player.currentState.isPlaying, isTrue);
        expect(playCalls, equals(2));

        await handler.pause();
        await clickPlay2.timeout(const Duration(seconds: 2));
      },
    );

    test(
      'PawsAudioHandler.play() with no active song is a safe no-op',
      () async {
        expect(player.currentState.currentSong, isNull);
        await handler.play();
        await pumpEventQueue();
        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );
  });

  // ===========================================================================
  // M2: Load/Play & Duplicate Restore Races
  // ===========================================================================
  group('M2 Load/play and duplicate restore races', () {
    test(
      '_loadIndex with holdPlayUntilPaused=true and _playRequestedWhileLoading clears _isLoadingSource and starts deferred play without hanging',
      () async {
        final songs = [_localSong(0), _localSong(1)];
        justAudioMock.holdPlayUntilPaused = true;

        final loadStarted = Completer<void>();
        final loadGate = Completer<void>();
        final playStarted = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadGate;
        justAudioMock.onLoadStarted = () {
          if (!loadStarted.isCompleted) loadStarted.complete();
        };
        justAudioMock.onPlayCalled = () {
          if (!playStarted.isCompleted) playStarted.complete();
        };

        final setQueueFuture = player.setQueue(songs, startIndex: 0);
        await loadStarted.future.timeout(const Duration(seconds: 2));
        expect(player.isLoadingSourceForTest, isTrue);

        // User taps Play while _loadIndex is still loading.
        await player.play();
        expect(player.playRequestedWhileLoadingForTest, isTrue);

        // Release load gate: setQueue/_loadIndex MUST complete promptly even
        // though holdPlayUntilPaused keeps native play() open.
        loadGate.complete();
        await setQueueFuture.timeout(const Duration(seconds: 2));
        await playStarted.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => st.playing)
            .timeout(const Duration(seconds: 2));

        expect(player.isLoadingSourceForTest, isFalse);
        expect(player.playRequestedWhileLoadingForTest, isFalse);
        expect(player.currentState.isPlaying, isTrue);
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(justAudioMock.callsFor('play'), hasLength(1));
      },
    );

    test(
      'pause() during _loadIndex cancels pending _playRequestedWhileLoading cleanly',
      () async {
        final songs = [_localSong(0)];
        justAudioMock.holdPlayUntilPaused = true;

        final loadStarted = Completer<void>();
        final loadGate = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadGate;
        justAudioMock.onLoadStarted = () {
          if (!loadStarted.isCompleted) loadStarted.complete();
        };

        final setQueueFuture = player.setQueue(songs, startIndex: 0);
        await loadStarted.future.timeout(const Duration(seconds: 2));

        await player.play();
        expect(player.playRequestedWhileLoadingForTest, isTrue);

        // Explicit pause before load finishes must cancel deferred play.
        await player.pause();
        expect(player.playRequestedWhileLoadingForTest, isFalse);

        loadGate.complete();
        await setQueueFuture.timeout(const Duration(seconds: 2));
        await pumpEventQueue();

        expect(player.isLoadingSourceForTest, isFalse);
        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );

    test(
      'rapid overlapping playIndex/next/playQueue switches settle on latest track without stale playback',
      () async {
        final initialSongs = List.generate(4, (i) => _localSong(i));
        await player.setQueue(initialSongs, startIndex: 0);
        justAudioMock.clearCalls();

        final firstLoadStarted = Completer<void>();
        final firstLoadGate = Completer<void>();
        var loadAttempt = 0;
        justAudioMock.onLoadStarted = () {
          loadAttempt++;
          if (loadAttempt == 1 && !firstLoadStarted.isCompleted) {
            firstLoadStarted.complete();
          }
        };
        justAudioMock.pendingLoadCompleter = firstLoadGate;

        // Launch overlapping switches while first load is blocked.
        final f1 = player.playIndex(1);
        await firstLoadStarted.future.timeout(const Duration(seconds: 2));

        final f2 = player.next();
        final replacement = [
          _localSong(10, id: 'final_0', title: 'Final Zero'),
          _localSong(11, id: 'final_1', title: 'Final One'),
        ];
        final f3 = player.playQueueForced(replacement, startIndex: 1);

        // Release gate for all loads and settle.
        justAudioMock.pendingLoadCompleter = null;
        firstLoadGate.complete();
        await Future.wait([f1, f2, f3]).timeout(const Duration(seconds: 2));

        final mediaItem = await handler.mediaItem.stream
            .firstWhere((item) => item?.id == 'final_1')
            .timeout(const Duration(seconds: 2));
        expect(player.currentState.currentIndex, equals(1));
        expect(player.currentState.currentSong?.id, equals('final_1'));
        expect(player.currentState.isPlaying, isTrue);
        expect(mediaItem?.title, equals('Final One'));
        expect(handler.playbackState.valueOrNull?.queueIndex, equals(1));
        // Only the winning final switch should have issued play().
        expect(justAudioMock.callsFor('play'), hasLength(1));
      },
    );

    test(
      'duplicate idle play() with _pendingRestorePositionMs > 0 loads once, seeks before play, and blocks duplicates during load and seek',
      () async {
        final ytm = _ytmSong(0, videoId: 'idle_restore_0', durationMs: 180000);
        await player.loadQueuePaused([ytm], startIndex: 0);
        // Set pending restore position while idle.
        await player.seek(const Duration(seconds: 45));
        expect(player.pendingRestorePositionMsForTest, equals(45000));
        expect(player.currentState.processingState, ProcessingState.idle);
        justAudioMock.clearCalls();

        final loadStarted = Completer<void>();
        final loadGate = Completer<void>();
        final seekStarted = Completer<Duration>();
        final seekGate = Completer<void>();
        final callOrder = <String>[];

        justAudioMock.pendingLoadCompleter = loadGate;
        justAudioMock.onLoadStarted = () {
          callOrder.add('load');
          if (!loadStarted.isCompleted) loadStarted.complete();
        };
        justAudioMock.pendingSeekCompleter = seekGate;
        justAudioMock.onSeekStarted = (pos) {
          callOrder.add('seek:${pos.inSeconds}s');
          if (!seekStarted.isCompleted) seekStarted.complete(pos);
        };
        justAudioMock.onPlayCalled = () => callOrder.add('play');

        // 1. Primary idle play() begins restoring.
        final play1 = player.play();
        await loadStarted.future.timeout(const Duration(seconds: 2));
        expect(player.idleRestoreLoadInFlightForTest, isTrue);

        // 2. Duplicate play() during load MUST be ignored and MUST NOT set
        //    _playRequestedWhileLoading (which would start at 0:00).
        await player.play();
        expect(player.playRequestedWhileLoadingForTest, isFalse);

        // 3. Unblock load -> enters restore seek(45s) while still guarded.
        justAudioMock.pendingLoadCompleter = null;
        loadGate.complete();
        final soughtPos = await seekStarted.future.timeout(
          const Duration(seconds: 2),
        );
        expect(soughtPos, equals(const Duration(seconds: 45)));
        expect(player.idleRestoreLoadInFlightForTest, isTrue);
        expect(justAudioMock.callsFor('play'), isEmpty);

        // 4. Duplicate play() arriving mid-seek MUST ALSO be ignored so
        //    playback NEVER starts at 0:00 before restore seek completes.
        await player.play();
        expect(justAudioMock.callsFor('play'), isEmpty);

        // 5. Unblock seek -> single play() starts at 45s.
        justAudioMock.pendingSeekCompleter = null;
        seekGate.complete();
        await play1.timeout(const Duration(seconds: 2));

        expect(player.idleRestoreLoadInFlightForTest, isFalse);
        expect(player.currentState.isPlaying, isTrue);
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(45000, 500),
        );
        expect(callOrder, equals(['load', 'seek:45s', 'play']));
      },
    );

    test(
      'failed idle restore preserves _pendingRestorePositionMs for a subsequent play() retry',
      () async {
        final ytm = _ytmSong(1, videoId: 'idle_retry_1', durationMs: 180000);
        await player.loadQueuePaused([ytm], startIndex: 0);
        await player.seek(const Duration(seconds: 52));
        expect(player.pendingRestorePositionMsForTest, equals(52000));

        // First attempt fails (offline stream resolution).
        var shouldFail = true;
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {StreamQuality quality = StreamQuality.high}) async {
              if (shouldFail) {
                throw StateError('Simulated offline failure');
              }
              return ResolvedAudioStream(
                url: 'https://example.com/audio/$videoId.m4a',
                format: 'M4A',
                bitrateKbps: 160,
                requiresProxy: false,
              );
            };

        await player.play();
        expect(player.currentState.isPlaying, isFalse);
        expect(player.currentState.processingState, ProcessingState.idle);
        expect(player.pendingRestorePositionMsForTest, equals(52000));

        // Second attempt succeeds and seeks to preserved 52s before play.
        shouldFail = false;
        justAudioMock.clearCalls();
        await player.play();

        expect(player.currentState.isPlaying, isTrue);
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(52000, 500),
        );
        expect(justAudioMock.callsFor('seek'), hasLength(1));
        expect(
          (justAudioMock.callsFor('seek').single.args as Map)['position'],
          equals(const Duration(seconds: 52).inMicroseconds),
        );
        expect(justAudioMock.callsFor('play'), hasLength(1));
      },
    );
  });

  // ===========================================================================
  // M3: AudioSession Interruptions & becomingNoisy
  // ===========================================================================
  group('M3 AudioSession interruptions and becomingNoisy', () {
    test(
      'permanent focus loss (unknown) pauses playback and NEVER auto-resumes on unknown-end or pause-end',
      () async {
        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue([_localSong(0)], startIndex: 0);

        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));
        justAudioMock.clearCalls();

        // Permanent AUDIOFOCUS_LOSS -> AudioInterruptionEvent(true, unknown).
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.unknown),
        );
        await playFuture.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => !s.isPlaying)
            .timeout(const Duration(seconds: 2));

        expect(player.currentState.isPlaying, isFalse);
        expect(player.wasPlayingBeforeInterruptionForTest, isFalse);
        expect(justAudioMock.callsFor('pause'), hasLength(1));

        // Neither unknown-end nor a later AUDIOFOCUS_GAIN (mapped to pause-end
        // by audio_session on Android) may auto-resume after permanent loss.
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.unknown),
        );
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();

        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );

    test(
      'transient interruption (pause begin -> end) pauses and resumes playback',
      () async {
        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue([_localSong(0)], startIndex: 0);

        var playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final initialPlay = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));

        // Transient pause begins.
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await initialPlay.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => !s.isPlaying)
            .timeout(const Duration(seconds: 2));

        expect(player.currentState.isPlaying, isFalse);
        expect(player.wasPlayingBeforeInterruptionForTest, isTrue);

        // Transient pause ends -> auto-resumes cleanly.
        playHit = Completer<void>();
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await playHit.future.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));

        expect(player.currentState.isPlaying, isTrue);
        expect(player.wasPlayingBeforeInterruptionForTest, isFalse);
      },
    );

    test(
      'transient duck (duck begin -> end) smoothly ducks to 0.25 and smoothly restores to 1.0',
      () async {
        await player.setQueue([_localSong(0)], startIndex: 0);
        await player.play();
        justAudioMock.clearCalls();

        // Duck begin -> starts smooth cosine ramp toward 0.25.
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.duck),
        );
        expect(player.isDuckingForTest, isTrue);
        expect(player.hasActiveDuckTimerForTest, isTrue);
        expect(player.duckEnvelopeForTest, greaterThan(0.9));

        await player.waitForDuckRampForTest().timeout(
          const Duration(seconds: 2),
        );
        final downVolumes = justAudioMock
            .callsFor('setVolume')
            .map((c) => (c.args as Map)['volume'] as double)
            .toList();
        expect(downVolumes.length, greaterThan(2));
        expect(
          downVolumes.any(
            (v) => v < 0.99 && v > AudioPlayerService.duckedEnvelopeTarget,
          ),
          isTrue,
          reason: 'Duck ramp must emit intermediate volume steps',
        );
        for (var i = 1; i < downVolumes.length; i++) {
          expect(downVolumes[i], lessThanOrEqualTo(downVolumes[i - 1] + 0.001));
        }
        expect(
          player.duckEnvelopeForTest,
          closeTo(AudioPlayerService.duckedEnvelopeTarget, 0.001),
        );
        expect(
          player.currentAppliedVolumeForTest,
          closeTo(AudioPlayerService.duckedEnvelopeTarget, 0.001),
        );

        // Duck end -> smoothly restores back to 1.0.
        justAudioMock.clearCalls();
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.duck),
        );
        expect(player.isDuckingForTest, isFalse);
        expect(player.hasActiveDuckTimerForTest, isTrue);

        await player.waitForDuckRampForTest().timeout(
          const Duration(seconds: 2),
        );
        final upVolumes = justAudioMock
            .callsFor('setVolume')
            .map((c) => (c.args as Map)['volume'] as double)
            .toList();
        expect(upVolumes.length, greaterThan(2));
        expect(
          upVolumes.any(
            (v) => v > AudioPlayerService.duckedEnvelopeTarget && v < 0.99,
          ),
          isTrue,
          reason: 'Duck restore must emit intermediate volume steps',
        );
        for (var i = 1; i < upVolumes.length; i++) {
          expect(upVolumes[i], greaterThanOrEqualTo(upVolumes[i - 1] - 0.001));
        }
        expect(player.duckEnvelopeForTest, closeTo(1.0, 0.001));
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.001));
        expect(player.hasActiveDuckTimerForTest, isFalse);
      },
    );

    test(
      'manual pause() BEFORE transient interruption does NOT auto-resume on interruption end',
      () async {
        await player.setQueue([_localSong(0)], startIndex: 0);
        await player.play();
        await player.pause();
        justAudioMock.clearCalls();

        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        expect(player.wasPlayingBeforeInterruptionForTest, isFalse);

        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();

        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );

    test(
      'manual pause() DURING transient interruption clears auto-resume and stays paused on interruption end',
      () async {
        await player.setQueue([_localSong(0)], startIndex: 0);
        await player.play();
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));

        // Transient interruption pauses active playback.
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await player.stateStream
            .firstWhere((s) => !s.isPlaying)
            .timeout(const Duration(seconds: 2));
        expect(player.wasPlayingBeforeInterruptionForTest, isTrue);

        // User explicitly presses pause during the interruption.
        await player.pause();
        expect(player.wasPlayingBeforeInterruptionForTest, isFalse);
        justAudioMock.clearCalls();

        // Interruption ends -> MUST NOT auto-resume.
        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();

        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );

    test(
      'becomingNoisy pauses cleanly without auto-resume and cancels pending transient resume',
      () async {
        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue([_localSong(0)], startIndex: 0);

        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));

        // Headphones disconnected while playing -> clean pause.
        await player.handleBecomingNoisyForTest();
        await playFuture.timeout(const Duration(seconds: 2));
        expect(player.currentState.isPlaying, isFalse);
        expect(player.wasPlayingBeforeInterruptionForTest, isFalse);

        // Even if becomingNoisy occurs during a transient interruption, ending
        // that interruption must NOT blast audio over the speaker.
        justAudioMock.holdPlayUntilPaused = false;
        await player.play();
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));

        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await player.stateStream
            .firstWhere((s) => !s.isPlaying)
            .timeout(const Duration(seconds: 2));
        expect(player.wasPlayingBeforeInterruptionForTest, isTrue);

        await player.handleBecomingNoisyForTest();
        expect(player.wasPlayingBeforeInterruptionForTest, isFalse);
        justAudioMock.clearCalls();

        player.handleAudioInterruptionForTest(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();
        expect(player.currentState.isPlaying, isFalse);
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );
  });

  // ===========================================================================
  // M4: MediaSession Sync Across Queue Mutations (incl. holdPlayUntilPaused)
  // ===========================================================================
  group('M4 MediaSession sync across queue mutations during active playback', () {
    test(
      'addToQueue and addNext keep queue, mediaItem, queueIndex, and skipToNext controls synced under holdPlayUntilPaused=true',
      () async {
        final songA = _localSong(0, id: 'm4_a', title: 'Track A');
        final songB = _localSong(1, id: 'm4_b', title: 'Track B');
        final songC = _localSong(2, id: 'm4_c', title: 'Track C');

        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue([songA], startIndex: 0);

        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));

        final singleState = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.playing &&
                  !st.controls.any((c) => c.action == MediaAction.skipToNext),
            )
            .timeout(const Duration(seconds: 2));
        expect(handler.queue.value.map((m) => m.id).toList(), equals(['m4_a']));
        expect(handler.mediaItem.valueOrNull?.id, equals('m4_a'));
        expect(singleState.queueIndex, equals(0));
        expect(singleState.androidCompactActionIndices, equals([0, 1]));

        // addToQueue(B) while actively playing -> adds skipToNext control.
        await player.addToQueue(songB);
        final afterAddToQueue = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.playing &&
                  st.controls.any((c) => c.action == MediaAction.skipToNext),
            )
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['m4_a', 'm4_b']),
        );
        expect(handler.mediaItem.valueOrNull?.id, equals('m4_a'));
        expect(afterAddToQueue.queueIndex, equals(0));
        expect(afterAddToQueue.androidCompactActionIndices, equals([0, 1, 2]));

        // addNext(C) -> inserts immediately after active track A.
        await player.addNext(songC);
        await handler.queue.stream
            .firstWhere((q) => q.length == 3)
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['m4_a', 'm4_c', 'm4_b']),
        );
        expect(handler.mediaItem.valueOrNull?.id, equals('m4_a'));
        expect(handler.playbackState.valueOrNull?.queueIndex, equals(0));
        expect(handler.playbackState.valueOrNull?.playing, isTrue);

        await player.pause();
        await playFuture.timeout(const Duration(seconds: 2));
      },
    );

    test(
      'removeFromQueueAt (before active, active track itself, last track, and final track) keeps MediaSession synced under holdPlayUntilPaused=true',
      () async {
        final songs = [
          _localSong(0, id: 'rem_a', title: 'Remove A'),
          _localSong(1, id: 'rem_b', title: 'Remove B'),
          _localSong(2, id: 'rem_c', title: 'Remove C'),
          _localSong(3, id: 'rem_d', title: 'Remove D'),
        ];

        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue(songs, startIndex: 1); // Active = rem_b (idx 1)

        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => st.playing && st.queueIndex == 1)
            .timeout(const Duration(seconds: 2));

        // 1. Remove track BEFORE active (rem_a at 0) -> active stays rem_b, queueIndex -> 0.
        await player.removeFromQueueAt(0);
        await handler.playbackState.stream
            .firstWhere((st) => st.playing && st.queueIndex == 0)
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['rem_b', 'rem_c', 'rem_d']),
        );
        expect(handler.mediaItem.valueOrNull?.id, equals('rem_b'));
        expect(handler.playbackState.valueOrNull?.queueIndex, equals(0));
        expect(
          handler.playbackState.valueOrNull?.controls.map((c) => c.action),
          contains(MediaAction.skipToNext),
        );

        // 2. Remove ACTIVE track itself (rem_b at 0) -> advances to rem_c, keeps playing.
        await player.removeFromQueueAt(0);
        await handler.mediaItem.stream
            .firstWhere((item) => item?.id == 'rem_c')
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['rem_c', 'rem_d']),
        );
        expect(handler.playbackState.valueOrNull?.queueIndex, equals(0));
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(
          handler.playbackState.valueOrNull?.controls.map((c) => c.action),
          contains(MediaAction.skipToNext),
        );

        // 3. Remove LAST track (rem_d at 1) -> drops skipToNext control.
        await player.removeFromQueueAt(1);
        final singleRemaining = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.playing &&
                  !st.controls.any((c) => c.action == MediaAction.skipToNext),
            )
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['rem_c']),
        );
        expect(handler.mediaItem.valueOrNull?.id, equals('rem_c'));
        expect(singleRemaining.queueIndex, equals(0));
        expect(singleRemaining.androidCompactActionIndices, equals([0, 1]));

        // 4. Remove FINAL remaining track (rem_c at 0) -> clears MediaSession cleanly.
        await player.removeFromQueueAt(0);
        await playFuture.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  !st.playing &&
                  st.processingState == AudioProcessingState.idle,
            )
            .timeout(const Duration(seconds: 2));
        expect(handler.queue.value, isEmpty);
        expect(handler.mediaItem.valueOrNull, isNull);
        expect(handler.playbackState.valueOrNull?.controls, isEmpty);
      },
    );

    test(
      'removeFromQueueAt on last track when it is the active track clamps currentIndex and syncs MediaSession cleanly',
      () async {
        final songs = [
          _localSong(0, id: 'last_a', title: 'Last A'),
          _localSong(1, id: 'last_b', title: 'Last B'),
        ];

        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue(songs, startIndex: 1); // Active = last_b (idx 1)

        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => st.playing && st.queueIndex == 1)
            .timeout(const Duration(seconds: 2));

        // Capture every emitted PlayerStateModel to verify currentIndex is
        // never out of bounds during the removal.
        final observedStates = <PlayerStateModel>[];
        final sub = player.stateStream.listen(observedStates.add);
        addTearDown(sub.cancel);

        await player.removeFromQueueAt(1);
        await handler.mediaItem.stream
            .firstWhere((item) => item?.id == 'last_a')
            .timeout(const Duration(seconds: 2));

        for (final st in observedStates) {
          if (st.queue.isNotEmpty) {
            expect(st.currentIndex, inInclusiveRange(0, st.queue.length - 1));
          }
        }
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['last_a']),
        );
        expect(handler.playbackState.valueOrNull?.queueIndex, equals(0));
        expect(handler.playbackState.valueOrNull?.playing, isTrue);
        expect(
          handler.playbackState.valueOrNull?.controls.map((c) => c.action),
          isNot(contains(MediaAction.skipToNext)),
        );

        await player.pause();
        await playFuture.timeout(const Duration(seconds: 2));
      },
    );

    test(
      'reorderQueue (moving active track and adjacent track) and clearQueue keep MediaSession synced under holdPlayUntilPaused=true',
      () async {
        final songs = [
          _localSong(0, id: 'ord_a', title: 'Order A'),
          _localSong(1, id: 'ord_b', title: 'Order B'),
          _localSong(2, id: 'ord_c', title: 'Order C'),
        ];

        justAudioMock.holdPlayUntilPaused = true;
        await player.setQueue(songs, startIndex: 0);

        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere((st) => st.playing && st.queueIndex == 0)
            .timeout(const Duration(seconds: 2));

        // 1. Move ACTIVE track (ord_a: 0 -> 2) -> becomes last item, drops skipToNext.
        await player.reorderQueue(0, 2);
        final movedActive = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.playing &&
                  st.queueIndex == 2 &&
                  !st.controls.any((c) => c.action == MediaAction.skipToNext),
            )
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['ord_b', 'ord_c', 'ord_a']),
        );
        expect(handler.mediaItem.valueOrNull?.id, equals('ord_a'));
        expect(movedActive.queueIndex, equals(2));

        // 2. Move ADJACENT track (ord_b: 0 -> 2) past active -> active ord_a shifts to idx 1 and regains skipToNext.
        await player.reorderQueue(0, 2);
        final movedAdjacent = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.playing &&
                  st.queueIndex == 1 &&
                  st.controls.any((c) => c.action == MediaAction.skipToNext),
            )
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['ord_c', 'ord_a', 'ord_b']),
        );
        expect(handler.mediaItem.valueOrNull?.id, equals('ord_a'));
        expect(movedAdjacent.queueIndex, equals(1));

        // 3. clearQueue() while actively playing -> clears MediaSession & unblocks playFuture.
        await player.clearQueue();
        await playFuture.timeout(const Duration(seconds: 2));
        await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  !st.playing &&
                  st.processingState == AudioProcessingState.idle,
            )
            .timeout(const Duration(seconds: 2));
        expect(handler.queue.value, isEmpty);
        expect(handler.mediaItem.valueOrNull, isNull);
        expect(handler.playbackState.valueOrNull?.controls, isEmpty);
      },
    );
  });

  // ===========================================================================
  // M5: Callback Exception Isolation
  // ===========================================================================
  group('M5 Callback exception isolation in PawsAudioHandler', () {
    test(
      'every playback, seek, queue, lifecycle, and customAction override catches service/delegate/resolver errors without throwing',
      () async {
        final song0 = _localSong(0, id: 'm5_0', title: 'Faulty Track 0');
        final song1 = _localSong(1, id: 'm5_1', title: 'Faulty Track 1');
        final throwingService = _ThrowingAudioPlayerService(
          PlayerStateModel(
            currentSong: song0,
            queue: [song0, song1],
            currentIndex: 0,
            isPlaying: false,
            position: const Duration(seconds: 30),
            duration: const Duration(minutes: 3),
            processingState: ProcessingState.ready,
          ),
        );
        final throwingResolver = _ThrowingArtworkResolver(
          fallbackFileProvider: () async =>
              File(p.join(tempDir.path, 'throwing_fallback.png')),
        );
        final isolatedHandler = PawsAudioHandler(
          playerService: throwingService,
          artworkResolver: throwingResolver,
          browseDelegate: _ThrowingBrowseDelegate(),
          clock: () => fakeNow,
        );
        addTearDown(() async {
          await isolatedHandler.dispose();
          await throwingService.closeForTest();
        });

        // Allow unawaited artwork resolve error to settle cleanly.
        await pumpEventQueue();

        const sampleItem = MediaItem(id: 'm5_1', title: 'Faulty Track 1');

        // All command overrides must isolate service exceptions.
        await expectLater(isolatedHandler.play(), completes);
        await expectLater(isolatedHandler.pause(), completes);
        await expectLater(isolatedHandler.stop(), completes);
        await expectLater(
          isolatedHandler.seek(const Duration(seconds: 45)),
          completes,
        );
        await expectLater(isolatedHandler.skipToNext(), completes);
        await expectLater(isolatedHandler.skipToPrevious(), completes);
        await expectLater(isolatedHandler.fastForward(), completes);
        await expectLater(isolatedHandler.rewind(), completes);
        await expectLater(isolatedHandler.seekForward(true), completes);
        await expectLater(isolatedHandler.seekBackward(true), completes);
        await expectLater(isolatedHandler.skipToQueueItem(1), completes);
        await expectLater(
          isolatedHandler.setRepeatMode(AudioServiceRepeatMode.all),
          completes,
        );
        await expectLater(
          isolatedHandler.setShuffleMode(AudioServiceShuffleMode.all),
          completes,
        );
        await expectLater(isolatedHandler.setSpeed(1.25), completes);
        await expectLater(isolatedHandler.click(MediaButton.media), completes);
        await expectLater(isolatedHandler.click(MediaButton.next), completes);
        await expectLater(
          isolatedHandler.click(MediaButton.previous),
          completes,
        );
        await expectLater(
          isolatedHandler.customAction('unknown_action', const {'k': 'v'}),
          completes,
        );
        await expectLater(isolatedHandler.onTaskRemoved(), completes);
        await expectLater(isolatedHandler.onNotificationDeleted(), completes);
        await expectLater(
          isolatedHandler.playFromMediaId('paws_track:library:m5_0'),
          completes,
        );
        await expectLater(isolatedHandler.playFromSearch('faulty'), completes);
        await expectLater(isolatedHandler.playMediaItem(sampleItem), completes);
        await expectLater(isolatedHandler.addQueueItem(sampleItem), completes);
        await expectLater(
          isolatedHandler.addQueueItems(const [sampleItem]),
          completes,
        );
        await expectLater(
          isolatedHandler.insertQueueItem(0, sampleItem),
          completes,
        );
        await expectLater(
          isolatedHandler.updateQueue(const [sampleItem]),
          completes,
        );
        await expectLater(
          isolatedHandler.updateMediaItem(sampleItem),
          completes,
        );
        await expectLater(
          isolatedHandler.removeQueueItem(sampleItem),
          completes,
        );
        await expectLater(isolatedHandler.removeQueueItemAt(0), completes);

        // Even if currentState itself throws synchronously, fastForward,
        // rewind, click, onTaskRemoved, getMediaItem, playMediaItem, etc. stay safe.
        throwingService.throwOnStateRead = true;
        await expectLater(isolatedHandler.play(), completes);
        await expectLater(isolatedHandler.fastForward(), completes);
        await expectLater(isolatedHandler.rewind(), completes);
        await expectLater(isolatedHandler.click(MediaButton.media), completes);
        await expectLater(isolatedHandler.onTaskRemoved(), completes);
        await expectLater(
          isolatedHandler.getMediaItem('m5_0'),
          completion(isNull),
        );
        await expectLater(isolatedHandler.playMediaItem(sampleItem), completes);
        await expectLater(
          isolatedHandler.removeQueueItem(sampleItem),
          completes,
        );
        await expectLater(isolatedHandler.removeQueueItemAt(0), completes);
      },
    );

    test(
      'browse and search overrides (getChildren, getMediaItem, search) return safe defaults on delegate failure',
      () async {
        final isolatedHandler = PawsAudioHandler(
          playerService: player,
          artworkResolver: resolver,
          browseDelegate: _ThrowingBrowseDelegate(),
          clock: () => fakeNow,
        );
        addTearDown(isolatedHandler.dispose);

        expect(
          await isolatedHandler.getChildren(AudioService.recentRootId),
          isEmpty,
        );
        expect(
          await isolatedHandler.getChildren(PawsAudioHandler.browseRootRecent),
          isEmpty,
        );
        expect(
          await isolatedHandler.getChildren(
            PawsAudioHandler.browseRootFavorites,
          ),
          isEmpty,
        );
        expect(
          await isolatedHandler.getChildren(
            PawsAudioHandler.browseRootPlaylists,
          ),
          isEmpty,
        );
        expect(
          await isolatedHandler.getChildren(PawsAudioHandler.browseRootLibrary),
          isEmpty,
        );
        expect(
          await isolatedHandler.getChildren(
            '${PawsAudioHandler.browsePlaylistPrefix}pl_1',
          ),
          isEmpty,
        );
        expect(await isolatedHandler.search('test query'), isEmpty);
        expect(await isolatedHandler.getMediaItem('missing_song'), isNull);
      },
    );

    test(
      'queue and media-item callbacks delegate cleanly without fixed-length list UnsupportedError',
      () async {
        final s0 = _localSong(0, id: 'qh_0', title: 'Queue Zero');
        final s1 = _localSong(1, id: 'qh_1', title: 'Queue One');
        final s2 = _localSong(2, id: 'qh_2', title: 'Queue Two');

        handler.setBrowseDelegate(_FakeBrowseDelegate(local: [s0, s1, s2]));
        await player.setQueue([s0, s1], startIndex: 0);
        await handler.queue.stream
            .firstWhere((q) => q.length == 2)
            .timeout(const Duration(seconds: 2));

        // getMediaItem resolves both queued and delegate songs cleanly.
        final foundQueued = await handler.getMediaItem('qh_1');
        expect(foundQueued?.title, equals('Queue One'));
        final foundDelegate = await handler.getMediaItem(
          '${PawsAudioHandler.browseTrackPrefix}library:qh_2',
        );
        expect(foundDelegate?.title, equals('Queue Two'));

        // addQueueItem delegates to AudioPlayerService without throwing on
        // the fixed-length queue.value list.
        await handler.addQueueItem(
          const MediaItem(id: 'qh_2', title: 'Queue Two'),
        );
        await handler.queue.stream
            .firstWhere((q) => q.length == 3)
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['qh_0', 'qh_1', 'qh_2']),
        );

        // playMediaItem jumps directly to queued track.
        await handler.playMediaItem(
          const MediaItem(id: 'qh_2', title: 'Queue Two'),
        );
        expect(player.currentState.currentIndex, equals(2));

        // removeQueueItemAt & removeQueueItem delegate safely.
        await handler.removeQueueItemAt(1); // removes qh_1
        await handler.queue.stream
            .firstWhere((q) => q.length == 2)
            .timeout(const Duration(seconds: 2));
        expect(
          handler.queue.value.map((m) => m.id).toList(),
          equals(['qh_0', 'qh_2']),
        );

        await handler.removeQueueItem(
          const MediaItem(id: 'qh_0', title: 'Queue Zero'),
        );
        await handler.queue.stream
            .firstWhere((q) => q.length == 1)
            .timeout(const Duration(seconds: 2));
        expect(handler.queue.value.map((m) => m.id).toList(), equals(['qh_2']));
      },
    );
  });

  // ===========================================================================
  // M7: Combined Gain/Headroom, Crossfade & Seek Clamping
  // ===========================================================================
  group('M7 Combined gain/headroom, crossfade cleanup, and seek clamping', () {
    test(
      'combines ReplayGain (+6 dB, +9 dB, -6 dB), EQ/Bass headroom (-6 dB, -3 dB), ducking, and crossfade without premature clamping',
      () async {
        final songPos6 = _localSong(0, id: 'rg_pos6');
        final songPos9 = _localSong(1, id: 'rg_pos9');
        final songNeg6 = _localSong(2, id: 'rg_neg6');

        // peak=0.4 -> peak cap is +7.96 dB so +6 dB is unclipped (linear ~1.9953)
        player.setReplayGainCacheForTest(
          songPos6.filePath,
          const ReplayGainData(trackGainDb: 6.0, trackPeak: 0.4),
        );
        // peak=0.2 -> peak cap is +13.98 dB so +9 dB is unclipped (linear ~2.8184)
        player.setReplayGainCacheForTest(
          songPos9.filePath,
          const ReplayGainData(trackGainDb: 9.0, trackPeak: 0.2),
        );
        player.setReplayGainCacheForTest(
          songNeg6.filePath,
          const ReplayGainData(trackGainDb: -6.0, trackPeak: 0.9),
        );

        await player.setReplayGainMode(ReplayGainMode.track);
        await player.setVolume(1.0);

        // Case 1: ReplayGain +6 dB + EQ headroom -6 dB -> exact cancellation
        // (rawCombined == 1.0 -> player volume == 1.0, LoudnessEnhancer == 0 dB).
        await player.applyEqualizerState(
          const EqualizerState(
            enabled: true,
            bands: [6.0, 0.0, 0.0, 0.0, 0.0],
            bassBoost: 0.0,
          ),
        );
        expect(player.activeDspHeadroomDbForTest, closeTo(-6.0, 0.01));

        await player.setQueue([songPos6, songPos9, songNeg6], startIndex: 0);
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.005));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(0.0, 0.01));

        // Plus ducking (0.25) on top of +6 dB RG + -6 dB EQ -> exact 0.25 volume, 0 dB loudness.
        await player.rampDuckEnvelopeForTest(
          target: AudioPlayerService.duckedEnvelopeTarget,
          duration: Duration.zero,
        );
        expect(player.currentAppliedVolumeForTest, closeTo(0.25, 0.005));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(0.0, 0.01));

        // Reset ducking to 1.0.
        await player.rampDuckEnvelopeForTest(
          target: 1.0,
          duration: Duration.zero,
        );

        // Case 2: ReplayGain +6 dB (clamped to ReplayGainParser.maxGainDb = 6 dB)
        // + BassBoost 0.5 (-3 dB headroom) -> net +3 dB
        // (rawCombined = 10^(3/20) ≈ 1.4125 -> player volume == 1.0, LoudnessEnhancer == +3.0 dB).
        await player.applyEqualizerState(
          const EqualizerState(
            enabled: true,
            bands: [0.0, 0.0, 0.0, 0.0, 0.0],
            bassBoost: 0.5, // 0.5 * 6.0 dB = 3.0 dB -> -3.0 dB headroom
          ),
        );
        expect(player.activeDspHeadroomDbForTest, closeTo(-3.0, 0.01));

        await player.playIndex(1);
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.005));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(3.0, 0.05));

        // Verify native channel received matching setLoudnessGain(+3.0 dB).
        final loudnessCalls = effectsMock.calls
            .where((c) => c.method == 'setLoudnessGain')
            .toList();
        expect(loudnessCalls, isNotEmpty);
        expect(loudnessCalls.last.args['enabled'], isTrue);
        expect(
          loudnessCalls.last.args['targetGainDb'] as double,
          closeTo(3.0, 0.05),
        );

        // Ducking (0.25) scales BOTH player volume (1.4125 * 0.25 ≈ 0.3531)
        // AND LoudnessEnhancer gain (3.0 * 0.25 = 0.75 dB).
        await player.rampDuckEnvelopeForTest(
          target: AudioPlayerService.duckedEnvelopeTarget,
          duration: Duration.zero,
        );
        expect(player.currentAppliedVolumeForTest, closeTo(0.3531, 0.01));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(0.75, 0.05));

        // Case 3: Negative ReplayGain (-6 dB) + EQ headroom (-6 dB) -> -12 dB
        // linear (~0.2512), and with ducking (0.25) -> ~0.0628; LoudnessEnhancer == 0 dB.
        await player.rampDuckEnvelopeForTest(
          target: 1.0,
          duration: Duration.zero,
        );
        await player.applyEqualizerState(
          const EqualizerState(enabled: true, bands: [6.0, 0.0, 0.0, 0.0, 0.0]),
        );
        await player.playIndex(2);
        expect(player.currentAppliedVolumeForTest, closeTo(0.2512, 0.005));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(0.0, 0.01));

        await player.rampDuckEnvelopeForTest(
          target: AudioPlayerService.duckedEnvelopeTarget,
          duration: Duration.zero,
        );
        expect(player.currentAppliedVolumeForTest, closeTo(0.0628, 0.005));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(0.0, 0.01));

        // Case 4: Crossfade envelope (0.0 while paused pending fade-in) clamps
        // BOTH volume and LoudnessEnhancer to 0.0, then restores cleanly on play.
        await player.rampDuckEnvelopeForTest(
          target: 1.0,
          duration: Duration.zero,
        );
        await player.pause();
        await player.applyEqualizerState(const EqualizerState());
        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 20),
            fadeInDuration: Duration(milliseconds: 20),
            steps: 2,
          ),
        );
        await player.setQueue([songPos6], startIndex: 0);
        expect(player.hasPendingFadeInForTest, isTrue);
        expect(player.crossfadeEnvelopeForTest, equals(0.0));
        expect(player.currentAppliedVolumeForTest, equals(0.0));
        expect(player.lastLoudnessEnhancerDbForTest, equals(0.0));

        await player.play();
        await player.waitForCrossfadeForTest().timeout(
          const Duration(seconds: 2),
        );
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.01));
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.01));
        expect(player.lastLoudnessEnhancerDbForTest, closeTo(6.0, 0.05));
      },
    );

    test(
      'crossfade cleanup under holdPlayUntilPaused=true handles early completion and manual track switch without lingering timers or clobbered envelope',
      () async {
        final songs = List.generate(
          3,
          (i) => _localSong(i, id: 'xf_$i', durationMs: 10000),
        );
        justAudioMock.defaultLoadDuration = const Duration(seconds: 10);
        justAudioMock.holdPlayUntilPaused = true;
        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 400),
            fadeInDuration: Duration(milliseconds: 40),
            steps: 4,
          ),
        );

        await player.setQueue(songs, startIndex: 0);
        final playHit = Completer<void>();
        justAudioMock.onPlayCalled = () {
          if (!playHit.isCompleted) playHit.complete();
        };
        final playFuture = player.play();
        await playHit.future.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere((s) => s.isPlaying)
            .timeout(const Duration(seconds: 2));

        // Finish initial fade-in cleanly.
        await player.waitForCrossfadeForTest().timeout(
          const Duration(seconds: 2),
        );
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.01));

        // Trigger end-of-track crossfade near 9.7s of 10.0s track.
        final playerId = justAudioMock.lastInitializedPlayerId!;
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 3,
          updatePositionMicros: const Duration(
            milliseconds: 9700,
          ).inMicroseconds,
          durationMicros: const Duration(seconds: 10).inMicroseconds,
          currentIndex: 0,
        );
        await pumpEventQueue();
        expect(player.isEndOfTrackCrossfading, isTrue);
        expect(player.isCrossfadeTimerActiveForTest, isTrue);

        // Emit early ProcessingState.completed mid-fade-out -> wakes handoff to
        // track 1 (no double skip), runs fade-in to 1.0, and cleans up timer.
        final track1Loaded = Completer<void>();
        justAudioMock.onLoadStarted = () {
          if (!track1Loaded.isCompleted) track1Loaded.complete();
        };
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 4, // completed (also resolves playFuture)
          updatePositionMicros: const Duration(seconds: 10).inMicroseconds,
          durationMicros: const Duration(seconds: 10).inMicroseconds,
          currentIndex: 0,
        );
        await playFuture.timeout(const Duration(seconds: 2));
        await track1Loaded.future.timeout(const Duration(seconds: 2));
        await player.stateStream
            .firstWhere(
              (s) =>
                  s.currentSong?.id == 'xf_1' &&
                  s.isPlaying &&
                  !s.isTransitioningTrack &&
                  !player.isLoadingSourceForTest,
            )
            .timeout(const Duration(seconds: 2));
        await player.waitForCrossfadeForTest().timeout(
          const Duration(seconds: 2),
        );

        expect(player.currentState.currentIndex, equals(1));
        expect(player.currentState.currentSong?.id, equals('xf_1'));
        expect(player.isEndOfTrackCrossfading, isFalse);
        expect(player.isCrossfadeTimerActiveForTest, isFalse);
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.01));
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.01));

        // Trigger another crossfade on track 1, then interrupt with manual pause():
        // timer must cancel and envelope must restore cleanly to 1.0.
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 3,
          updatePositionMicros: const Duration(
            milliseconds: 9700,
          ).inMicroseconds,
          durationMicros: const Duration(seconds: 10).inMicroseconds,
          currentIndex: justAudioMock.currentIndexFor(playerId),
        );
        await pumpEventQueue();
        expect(player.isEndOfTrackCrossfading, isTrue);

        await player.pause();
        expect(player.isEndOfTrackCrossfading, isFalse);
        expect(player.isCrossfadeTimerActiveForTest, isFalse);
        expect(player.hasPendingFadeInForTest, isFalse);
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.01));
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.01));
      },
    );

    test(
      'seek() clamps negative and beyond-duration targets in both ready and idle states and updates pending restore position',
      () async {
        final local = _localSong(0, id: 'seek_local', durationMs: 120000);
        justAudioMock.defaultLoadDuration = const Duration(seconds: 120);
        await player.setQueue([local], startIndex: 0);

        // Ready state clamping: < 0 -> 0, > duration -> duration, in-range exact.
        await player.seek(const Duration(seconds: -15));
        expect(player.currentState.position, equals(Duration.zero));

        await player.seek(const Duration(seconds: 999));
        expect(
          player.currentState.position,
          equals(const Duration(seconds: 120)),
        );

        await handler.seek(const Duration(seconds: -30));
        expect(player.currentState.position, equals(Duration.zero));
        expect(
          handler.playbackState.valueOrNull?.updatePosition,
          equals(Duration.zero),
        );

        await handler.seek(const Duration(seconds: 500));
        expect(
          player.currentState.position,
          equals(const Duration(seconds: 120)),
        );
        expect(
          handler.playbackState.valueOrNull?.updatePosition,
          equals(const Duration(seconds: 120)),
        );

        // Idle state clamping (paused offline YTM track): updates
        // _pendingRestorePositionMs and restores on subsequent play().
        final ytm = _ytmSong(1, videoId: 'seek_idle', durationMs: 120000);
        await player.loadQueuePaused([ytm], startIndex: 0);
        expect(player.currentState.processingState, ProcessingState.idle);

        await player.seek(const Duration(seconds: -10));
        expect(player.pendingRestorePositionMsForTest, equals(0));
        expect(player.currentState.position, equals(Duration.zero));

        await player.seek(const Duration(seconds: 500));
        expect(player.pendingRestorePositionMsForTest, equals(120000));
        expect(
          player.currentState.position,
          equals(const Duration(seconds: 120)),
        );

        await player.seek(const Duration(seconds: 65));
        expect(player.pendingRestorePositionMsForTest, equals(65000));
        expect(
          player.currentState.position,
          equals(const Duration(seconds: 65)),
        );

        // Play after idle seek restores 65s cleanly.
        justAudioMock.clearCalls();
        await player.play();
        expect(player.currentState.isPlaying, isTrue);
        expect(
          (justAudioMock.callsFor('seek').single.args as Map)['position'],
          equals(const Duration(seconds: 65).inMicroseconds),
        );
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(65000, 500),
        );
      },
    );

    test(
      'seek() falls back to song/state duration when player reports zero duration',
      () async {
        final ytm = _ytmSong(2, videoId: 'seek_zero_dur', durationMs: 90000);
        justAudioMock.defaultLoadDuration = Duration.zero;
        await player.loadQueuePaused([ytm], startIndex: 0);

        await player.seek(const Duration(seconds: 300));
        expect(
          player.currentState.position,
          equals(const Duration(seconds: 90)),
        );
        expect(player.pendingRestorePositionMsForTest, equals(90000));
      },
    );
  });

  // ===========================================================================
  // M8: MediaSession Init Idempotency & attachBrowseDelegate
  // ===========================================================================
  group('M8 PawsMediaSessionService init idempotency and browse delegate', () {
    test(
      'concurrent Future.wait([init(), init(), init()]) invokes initializer strictly once and returns identical handler',
      () async {
        await PawsMediaSessionService.resetForTesting();

        var initCalls = 0;
        final gate = Completer<PawsAudioHandler>();
        PawsMediaSessionService.initForTesting = () {
          initCalls++;
          return gate.future;
        };

        final futures = Future.wait([
          PawsMediaSessionService.init(
            playerService: player,
            artworkResolver: resolver,
          ),
          PawsMediaSessionService.init(
            playerService: player,
            artworkResolver: resolver,
          ),
          PawsMediaSessionService.init(
            playerService: player,
            artworkResolver: resolver,
          ),
        ]);

        expect(initCalls, equals(1));
        expect(PawsMediaSessionService.isInitialized, isFalse);

        final createdHandler = PawsAudioHandler(
          playerService: player,
          artworkResolver: resolver,
          clock: () => fakeNow,
        );
        gate.complete(createdHandler);
        await futures;

        expect(initCalls, equals(1));
        expect(PawsMediaSessionService.isInitialized, isTrue);
        expect(
          identical(PawsMediaSessionService.handler, createdHandler),
          isTrue,
        );

        // Subsequent post-init calls remain strict no-ops.
        await PawsMediaSessionService.init(
          playerService: player,
          artworkResolver: resolver,
        );
        expect(initCalls, equals(1));
        expect(
          identical(PawsMediaSessionService.handler, createdHandler),
          isTrue,
        );
      },
    );

    test(
      'attachBrowseDelegate works before, during, and after PawsMediaSessionService.init()',
      () async {
        final preSong = _localSong(0, id: 'm8_pre', title: 'Pre-Init Song');
        final midSong = _localSong(1, id: 'm8_mid', title: 'Mid-Init Song');
        final postSong = _localSong(2, id: 'm8_post', title: 'Post-Init Song');

        // 1. Attach BEFORE init().
        await PawsMediaSessionService.resetForTesting();
        PawsMediaSessionService.attachBrowseDelegate(
          _FakeBrowseDelegate(recent: [preSong]),
        );
        PawsMediaSessionService.initForTesting = () async => PawsAudioHandler(
          playerService: player,
          artworkResolver: resolver,
          clock: () => fakeNow,
        );
        await PawsMediaSessionService.init();
        final preChildren = await PawsMediaSessionService.handler!.getChildren(
          PawsAudioHandler.browseRootRecent,
        );
        expect(preChildren.map((m) => m.title).toList(), ['Pre-Init Song']);

        // 2. Attach AFTER init() replaces delegate live on existing handler.
        PawsMediaSessionService.attachBrowseDelegate(
          _FakeBrowseDelegate(recent: [postSong]),
        );
        final postChildren = await PawsMediaSessionService.handler!.getChildren(
          PawsAudioHandler.browseRootRecent,
        );
        expect(postChildren.map((m) => m.title).toList(), ['Post-Init Song']);

        // 3. Attach DURING in-flight init() applies as soon as init completes.
        await PawsMediaSessionService.resetForTesting();
        final gate = Completer<PawsAudioHandler>();
        PawsMediaSessionService.initForTesting = () => gate.future;
        final initFuture = PawsMediaSessionService.init();

        PawsMediaSessionService.attachBrowseDelegate(
          _FakeBrowseDelegate(recent: [midSong]),
        );
        gate.complete(
          PawsAudioHandler(
            playerService: player,
            artworkResolver: resolver,
            clock: () => fakeNow,
          ),
        );
        await initFuture;

        final midChildren = await PawsMediaSessionService.handler!.getChildren(
          PawsAudioHandler.browseRootRecent,
        );
        expect(midChildren.map((m) => m.title).toList(), ['Mid-Init Song']);
      },
    );

    test(
      'failed init() clears in-flight future so a subsequent retry initializes cleanly',
      () async {
        await PawsMediaSessionService.resetForTesting();

        var attempts = 0;
        PawsMediaSessionService.initForTesting = () async {
          attempts++;
          if (attempts == 1) {
            throw StateError('Transient AudioService init error');
          }
          return PawsAudioHandler(
            playerService: player,
            artworkResolver: resolver,
            clock: () => fakeNow,
          );
        };

        await expectLater(
          PawsMediaSessionService.init(),
          throwsA(isA<StateError>()),
        );
        expect(PawsMediaSessionService.isInitialized, isFalse);
        expect(PawsMediaSessionService.handler, isNull);

        await PawsMediaSessionService.init();
        expect(attempts, equals(2));
        expect(PawsMediaSessionService.isInitialized, isTrue);
        expect(PawsMediaSessionService.handler, isNotNull);
      },
    );
  });
}
