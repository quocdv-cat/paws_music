import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/audio/audio_player_service.dart';
import '../core/services/jam/jam_client.dart';
import '../models/song.dart';
import 'player_provider.dart';

enum JamStatus { idle, connecting, connected, error }

class JamSessionState {
  const JamSessionState({
    this.status = JamStatus.idle,
    this.role,
    this.roomCode,
    this.participantCount = 0,
    this.clockOffsetMs = 0,
    this.hostLeft = false,
    this.errorMessage,
    this.relayUrl,
  });

  final JamStatus status;
  final JamRole? role;

  /// Canonical 6-character room code (see [displayRoomCode] for `JM` form).
  final String? roomCode;
  final int participantCount;
  final int clockOffsetMs;
  final bool hostLeft;
  final String? errorMessage;
  final String? relayUrl;

  bool get isActive =>
      status == JamStatus.connecting || status == JamStatus.connected;

  String? get displayRoomCode =>
      roomCode == null ? null : JamClient.formatRoomCode(roomCode!);

  JamSessionState copyWith({
    JamStatus? status,
    JamRole? role,
    String? roomCode,
    int? participantCount,
    int? clockOffsetMs,
    bool? hostLeft,
    String? errorMessage,
    String? relayUrl,
    bool clearError = false,
  }) {
    return JamSessionState(
      status: status ?? this.status,
      role: role ?? this.role,
      roomCode: roomCode ?? this.roomCode,
      participantCount: participantCount ?? this.participantCount,
      clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
      hostLeft: hostLeft ?? this.hostLeft,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      relayUrl: relayUrl ?? this.relayUrl,
    );
  }
}

/// Creates the [JamClient] used by [JamNotifier] (override in tests).
final jamClientFactoryProvider = Provider<JamClient Function()>(
  (ref) => () => JamClient(),
);

final jamProvider =
    NotifierProvider<JamNotifier, JamSessionState>(JamNotifier.new);

class JamNotifier extends Notifier<JamSessionState> {
  static const Duration tickInterval = Duration(seconds: 3);

  /// Host re-publishes the full state if the playhead jumped by more than this
  /// relative to where playback should be (i.e. the host seeked).
  static const int hostSeekResyncMs = 2000;

  JamClient? _client;
  StreamSubscription<JamClientInfo>? _infoSub;
  StreamSubscription<JamConnectionStatus>? _statusSub;
  StreamSubscription<JamRoomState>? _roomSub;
  StreamSubscription<JamTick>? _tickSub;
  StreamSubscription<PlayerStateModel>? _playerSub;
  Timer? _tickTimer;

  // Host bookkeeping
  String? _lastSentVid;
  String _lastSentQueueKey = '';
  bool _lastSentPlaying = false;
  int _lastSentPosMs = 0;
  int _lastSentAtMs = 0;
  int _lastParticipants = 0;

  // Guest bookkeeping
  JamRoomState? _guestState;
  bool _applyingState = false;

  @override
  JamSessionState build() {
    ref.onDispose(() {
      unawaited(_teardown());
    });
    return const JamSessionState();
  }

  AudioPlayerService get _audio => ref.read(audioPlayerServiceProvider);

  /// Starts hosting. Generates a room code when [roomCode] is null.
  Future<void> hostRoom({
    required String relayBaseUrl,
    String? roomCode,
  }) async {
    final code = roomCode == null
        ? JamClient.normalizeRoomCode(JamClient.generateRoomCode())
        : JamClient.normalizeRoomCode(roomCode);
    if (code == null) {
      state = JamSessionState(
        status: JamStatus.error,
        errorMessage: 'Invalid room code',
        relayUrl: relayBaseUrl,
      );
      return;
    }
    await _start(relayBaseUrl, code, JamRole.host);
  }

  /// Joins an existing room as a guest.
  Future<void> joinRoom({
    required String relayBaseUrl,
    required String roomCode,
  }) async {
    final code = JamClient.normalizeRoomCode(roomCode);
    if (code == null) {
      state = JamSessionState(
        status: JamStatus.error,
        errorMessage: 'Invalid room code',
        relayUrl: relayBaseUrl,
      );
      return;
    }
    await _start(relayBaseUrl, code, JamRole.guest);
  }

  Future<void> _start(String relayBaseUrl, String code, JamRole role) async {
    await _teardown();
    final client = ref.read(jamClientFactoryProvider)();
    _client = client;
    _guestState = null;
    _lastParticipants = 0;
    state = JamSessionState(
      status: JamStatus.connecting,
      role: role,
      roomCode: code,
      relayUrl: relayBaseUrl,
    );

    _statusSub = client.statusStream.listen(_onClientStatus);
    _infoSub = client.infoStream.listen(_onClientInfo);
    if (role == JamRole.guest) {
      _roomSub = client.roomStateStream.listen((s) => unawaited(_applyRoomState(s)));
      _tickSub = client.tickStream.listen((t) => unawaited(_applyTick(t)));
    }

    try {
      await client.connect(
        relayBaseUrl: relayBaseUrl,
        roomCode: code,
        role: role,
      );
    } catch (_) {
      if (identical(_client, client)) {
        state = state.copyWith(
          status: JamStatus.error,
          errorMessage: client.lastError ?? 'Could not connect to relay',
        );
      }
      return;
    }
    if (!identical(_client, client)) return;
    if (client.status == JamConnectionStatus.connected) {
      state = state.copyWith(status: JamStatus.connected, clearError: true);
    }

    if (role == JamRole.host) {
      _playerSub = _audio.stateStream.listen(_onHostPlayerState);
      _tickTimer = Timer.periodic(tickInterval, (_) => _sendHostTick());
      _publishHostState(force: true);
    }
  }

  void _onClientStatus(JamConnectionStatus s) {
    switch (s) {
      case JamConnectionStatus.connected:
        state = state.copyWith(status: JamStatus.connected, clearError: true);
      case JamConnectionStatus.error:
        state = state.copyWith(
          status: JamStatus.error,
          errorMessage: _client?.lastError ?? 'Connection error',
        );
      case JamConnectionStatus.disconnected:
        if (state.status != JamStatus.error) {
          state = state.copyWith(
            status: JamStatus.idle,
            errorMessage: 'Disconnected from relay',
          );
        }
      case JamConnectionStatus.connecting:
      case JamConnectionStatus.idle:
        break;
    }
  }

  void _onClientInfo(JamClientInfo info) {
    final hostReturned = state.hostLeft && !info.hostLeft;
    final shouldClearHostLeftError = !info.hostLeft &&
        (hostReturned || state.errorMessage == 'Host left the Jam');
    state = state.copyWith(
      participantCount: info.participants,
      clockOffsetMs: info.clockOffsetMs,
      hostLeft: info.hostLeft,
      errorMessage: (info.hostLeft && state.role == JamRole.guest)
          ? 'Host left the Jam'
          : null,
      clearError: shouldClearHostLeftError,
    );
    if (state.role == JamRole.host && info.participants > _lastParticipants) {
      // A new peer joined: refresh the relay's stored snapshot right away.
      _publishHostState(force: true);
    }
    _lastParticipants = info.participants;
  }

  // ---------------------------------------------------------------------------
  // Host
  // ---------------------------------------------------------------------------

  List<JamTrack> _hostQueue(PlayerStateModel s) {
    final out = <JamTrack>[];
    for (final song in s.queue) {
      final t = JamTrack.fromSong(song);
      if (t != null) out.add(t);
    }
    return out;
  }

  String _queueKey(List<JamTrack> q) => q.map((t) => t.videoId).join(',');

  void _onHostPlayerState(PlayerStateModel s) => _publishHostState(player: s);

  void _publishHostState({PlayerStateModel? player, bool force = false}) {
    final client = _client;
    if (client == null || state.role != JamRole.host) return;
    final s = player ?? _audio.currentState;
    final current = s.currentSong;
    if (current == null) return;
    final track = JamTrack.fromSong(current);
    if (track == null) return; // only valid ytm:// tracks are shared

    final queue = _hostQueue(s);
    final idx = queue.indexWhere((t) => t.videoId == track.videoId);
    if (idx < 0) return;
    final key = _queueKey(queue);
    final posMs = s.position.inMilliseconds;
    final now = client.clockMs();

    var changed = force ||
        track.videoId != _lastSentVid ||
        key != _lastSentQueueKey ||
        s.isPlaying != _lastSentPlaying;
    if (!changed) {
      final expected = _lastSentPlaying
          ? _lastSentPosMs + (now - _lastSentAtMs)
          : _lastSentPosMs;
      changed = (posMs - expected).abs() > hostSeekResyncMs;
    }
    if (!changed) return;

    final ok = client.sendRoomState(
      queue: queue,
      index: idx,
      vid: track.videoId,
      posMs: posMs,
      playing: s.isPlaying,
    );
    if (!ok) return;
    _lastSentVid = track.videoId;
    _lastSentQueueKey = key;
    _lastSentPlaying = s.isPlaying;
    _lastSentPosMs = posMs;
    _lastSentAtMs = now;
  }

  void _sendHostTick() {
    final client = _client;
    if (client == null || state.role != JamRole.host) return;
    final s = _audio.currentState;
    if (!s.isPlaying) return;
    final song = s.currentSong;
    final track = song == null ? null : JamTrack.fromSong(song);
    if (track == null) return;
    final posMs = s.position.inMilliseconds;
    if (client.sendTick(vid: track.videoId, posMs: posMs, playing: true)) {
      _lastSentPosMs = posMs;
      _lastSentAtMs = client.clockMs();
    }
  }

  // ---------------------------------------------------------------------------
  // Guest
  // ---------------------------------------------------------------------------

  Future<void> _applyRoomState(JamRoomState room) async {
    final client = _client;
    if (client == null || state.role != JamRole.guest) return;
    if (_applyingState) {
      _guestState = room; // coalesce: latest wins after the current apply
      return;
    }
    _applyingState = true;
    try {
      var next = room;
      while (true) {
        _guestState = next;
        await _applyRoomStateOnce(client, next);
        final latest = _guestState;
        if (latest == null || identical(latest, next)) break;
        next = latest;
      }
    } finally {
      _applyingState = false;
    }
  }

  Future<void> _applyRoomStateOnce(JamClient client, JamRoomState room) async {
    final audio = _audio;
    final local = audio.currentState;
    final localKey = local.queue
        .map((s) => s.filePath.startsWith('ytm://')
            ? s.filePath.substring('ytm://'.length)
            : '')
        .join(',');
    final remoteKey = _queueKey(room.queue);
    final localVid = _vidOf(local.currentSong);

    final expected = JamClient.computeExpectedPositionMs(
      reportedPosMs: room.posMs,
      reportedServerTimeMs: room.serverTimeMs,
      playing: room.playing,
      nowClientMs: client.clockMs(),
      clockOffsetMs: client.clockOffsetMs,
    );

    if (localVid != room.vid || localKey != remoteKey) {
      final songs = room.queue.map((t) => t.toSong()).toList(growable: false);
      await audio.playQueue(songs, startIndex: room.index);
      if (expected > JamClient.driftCorrectionThresholdMs) {
        await audio.seek(Duration(milliseconds: expected));
      }
      if (!room.playing) await audio.pause();
      return;
    }

    if (room.playing && !local.isPlaying) {
      await audio.play();
    } else if (!room.playing && local.isPlaying) {
      await audio.pause();
    }
    await _correctDrift(audio.currentState, expected);
  }

  Future<void> _applyTick(JamTick tick) async {
    final client = _client;
    if (client == null || state.role != JamRole.guest) return;
    if (_applyingState) return;
    final audio = _audio;
    final local = audio.currentState;
    if (_vidOf(local.currentSong) != tick.vid) return; // wait for RoomState

    if (tick.playing && !local.isPlaying) {
      await audio.play();
    } else if (!tick.playing && local.isPlaying) {
      await audio.pause();
    }
    final expected = JamClient.computeExpectedPositionMs(
      reportedPosMs: tick.posMs,
      reportedServerTimeMs: tick.serverTimeMs,
      playing: tick.playing,
      nowClientMs: client.clockMs(),
      clockOffsetMs: client.clockOffsetMs,
    );
    await _correctDrift(audio.currentState, expected);
  }

  Future<void> _correctDrift(PlayerStateModel local, int expectedMs) async {
    final target = JamClient.computeDriftSeekTargetMs(
      currentLocalPosMs: local.position.inMilliseconds,
      expectedPosMs: expectedMs,
    );
    if (target != null) {
      await _audio.seek(Duration(milliseconds: target));
    }
  }

  static String? _vidOf(Song? song) {
    if (song == null || !song.filePath.startsWith('ytm://')) return null;
    return song.filePath.substring('ytm://'.length);
  }

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  /// Leaves the room, closes the WebSocket and cancels all subscriptions.
  Future<void> leaveRoom() async {
    await _teardown();
    state = const JamSessionState();
  }

  Future<void> _teardown() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    final subs = <StreamSubscription<dynamic>?>[
      _infoSub,
      _statusSub,
      _roomSub,
      _tickSub,
      _playerSub,
    ];
    _infoSub = _statusSub = _roomSub = _tickSub = null;
    _playerSub = null;
    for (final s in subs) {
      await s?.cancel();
    }
    final client = _client;
    _client = null;
    _guestState = null;
    _applyingState = false;
    _lastSentVid = null;
    _lastSentQueueKey = '';
    _lastSentPlaying = false;
    if (client != null) await client.dispose();
  }
}
