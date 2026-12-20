import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../models/song.dart';
import 'youtube_auth_service.dart';
import 'youtube_backend.dart';
import 'youtube_challenge_solver.dart';
import 'youtube_innertube_service.dart';
import 'youtube_music_service.dart';

/// Parsed `playbackTracking` metadata from YouTube Music `/youtubei/v1/player`.
class YouTubePlaybackTracking {
  const YouTubePlaybackTracking({
    required this.playbackUrl,
    required this.watchtimeUrl,
    this.scheduledFlushWalltimeSeconds = defaultScheduledFlushWalltimeSeconds,
    this.defaultFlushIntervalSeconds = defaultFlushIntervalSec,
  });

  static const List<int> defaultScheduledFlushWalltimeSeconds = [10, 20, 30];
  static const int defaultFlushIntervalSec = 40;

  final String playbackUrl;
  final String watchtimeUrl;
  final List<int> scheduledFlushWalltimeSeconds;
  final int defaultFlushIntervalSeconds;

  static YouTubePlaybackTracking? fromPlayerResponse(
    Map<String, dynamic> json,
  ) {
    final dynamic rawTracking = json['playbackTracking'] ??
        (json.containsKey('videostatsPlaybackUrl') ? json : null);
    if (rawTracking is! Map<String, dynamic>) return null;

    final playbackUrl =
        (rawTracking['videostatsPlaybackUrl']?['baseUrl'] as String?)?.trim();
    final watchtimeUrl =
        (rawTracking['videostatsWatchtimeUrl']?['baseUrl'] as String?)?.trim();
    if (playbackUrl == null ||
        playbackUrl.isEmpty ||
        watchtimeUrl == null ||
        watchtimeUrl.isEmpty) {
      return null;
    }

    final parsedScheduled = <int>[];
    final rawScheduled = rawTracking['videostatsScheduledFlushWalltimeSeconds'];
    if (rawScheduled is List) {
      for (final item in rawScheduled) {
        final value = _parsePositiveInt(item);
        if (value != null) {
          parsedScheduled.add(value);
        }
      }
    }

    final parsedInterval = _parsePositiveInt(
      rawTracking['videostatsDefaultFlushIntervalSeconds'],
    );

    return YouTubePlaybackTracking(
      playbackUrl: playbackUrl,
      watchtimeUrl: watchtimeUrl,
      scheduledFlushWalltimeSeconds: parsedScheduled.isNotEmpty
          ? List<int>.unmodifiable(parsedScheduled)
          : defaultScheduledFlushWalltimeSeconds,
      defaultFlushIntervalSeconds: parsedInterval ?? defaultFlushIntervalSec,
    );
  }

  static int? _parsePositiveInt(dynamic raw) {
    int? parsed;
    if (raw is num) {
      parsed = raw.toInt();
    } else if (raw is String) {
      parsed = int.tryParse(raw.trim());
    }
    if (parsed == null || parsed <= 0) return null;
    return parsed;
  }
}

class _WatchSegment {
  const _WatchSegment(this.st, this.et);

  final double st;
  final double et;
}

class _WatchtimeFlushPayload {
  const _WatchtimeFlushPayload({
    required this.segments,
    required this.cmtSec,
    required this.rtSec,
    required this.isFinal,
  });

  final List<_WatchSegment> segments;
  final double cmtSec;
  final double rtSec;
  final bool isFinal;
}

class _TrackWatchSession {
  _TrackWatchSession({
    required this.videoId,
    required this.cpn,
    required this.sessionEpoch,
    required this.startedAt,
  });

  final String videoId;
  final String cpn;
  final int sessionEpoch;
  final DateTime startedAt;

  YouTubePlaybackTracking? tracking;
  YouTubeAccountSession? session;
  bool trackingRequested = false;
  bool playbackReported = false;
  bool finalSent = false;
  bool aborted = false;

  double? openSegStartSec;
  double? openSegEndSec;
  final List<_WatchSegment> pendingSegments = <_WatchSegment>[];
  double totalListenedSec = 0.0;
  double lastPositionSec = 0.0;
  int flushIndex = 0;
}

/// Reports real YouTube Music watch history (`videostatsPlaybackUrl`) and
/// continuous playback watchtime (`videostatsWatchtimeUrl`) for `ytm://` tracks.
///
/// All network calls are strictly fail-safe (never throw into the audio
/// pipeline) and skip live HTTP calls in `FLUTTER_TEST` unless an explicit mock
/// `client`, `fetchTracking` hook, or `allowInTest: true` is provided.
class YouTubeWatchtimeReporter {
  YouTubeWatchtimeReporter({
    http.Client? client,
    Future<YouTubePlaybackTracking?> Function(
      String videoId, {
      int? signatureTimestamp,
    })? fetchTracking,
    this.sessionProvider,
    this.sessionEpochProvider,
    this.isEnabledProvider,
    this.signatureTimestampProvider,
    this.clientVersionProvider,
    this.challengeSolver,
    DateTime Function()? clock,
    Random? random,
    bool? allowInTest,
  })  : _ownsClient = client == null,
        _client = client ?? http.Client(),
        _fetchTracking = fetchTracking,
        _clock = clock ?? DateTime.now,
        _random = random ?? Random.secure(),
        _allowInTest = allowInTest ??
            (Platform.environment.containsKey('FLUTTER_TEST')
                ? (client != null || fetchTracking != null)
                : true);

  /// Convenience wiring backed by [YouTubeBackend].
  factory YouTubeWatchtimeReporter.fromBackend(
    YouTubeBackend backend, {
    http.Client? client,
    bool Function()? isEnabledProvider,
    FutureOr<int?> Function()? signatureTimestampProvider,
    Future<String> Function()? clientVersionProvider,
    YouTubeChallengeSolver? challengeSolver,
    DateTime Function()? clock,
    Random? random,
    bool? allowInTest,
  }) {
    final effectiveAllowInTest = allowInTest ??
        (Platform.environment.containsKey('FLUTTER_TEST')
            ? (client != null)
            : true);
    return YouTubeWatchtimeReporter(
      client: client,
      fetchTracking: (videoId, {int? signatureTimestamp}) =>
          backend.fetchPlaybackTracking(
        videoId,
        signatureTimestamp: signatureTimestamp,
        allowInTest: effectiveAllowInTest,
      ),
      sessionProvider: backend.currentSession,
      sessionEpochProvider: () => backend.sessionEpoch,
      isEnabledProvider: isEnabledProvider,
      signatureTimestampProvider: signatureTimestampProvider ??
          (challengeSolver == null ? backend.resolveSignatureTimestamp : null),
      clientVersionProvider:
          clientVersionProvider ?? backend.resolveWebRemixClientVersion,
      challengeSolver: challengeSolver,
      clock: clock,
      random: random,
      allowInTest: effectiveAllowInTest,
    );
  }

  static const String _cpnCharset =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
  static const int _cpnLength = 16;
  static const double _seekJumpThresholdSec = 5.0;
  static const String _playerEndpointUrl =
      'https://music.youtube.com/youtubei/v1/player?prettyPrint=false';

  final bool _ownsClient;
  final http.Client _client;
  final Future<YouTubePlaybackTracking?> Function(
    String videoId, {
    int? signatureTimestamp,
  })? _fetchTracking;
  final Future<YouTubeAccountSession?> Function()? sessionProvider;
  final int Function()? sessionEpochProvider;
  final bool Function()? isEnabledProvider;
  final FutureOr<int?> Function()? signatureTimestampProvider;
  final Future<String> Function()? clientVersionProvider;
  final YouTubeChallengeSolver? challengeSolver;
  final DateTime Function() _clock;
  final Random _random;
  final bool _allowInTest;

  int? _cachedSolverSts;
  _TrackWatchSession? _activeSession;
  Song? _currentSong;
  Duration _lastKnownPosition = Duration.zero;
  bool _disposed = false;
  Future<void> _pendingChain = Future<void>.value();

  /// Generates a 16-character YouTube Client Playback Nonce (`cpn`) using
  /// `[A-Za-z0-9-_]`.
  static String generateCpn([Random? random]) {
    final rng = random ?? Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < _cpnLength; i++) {
      buffer.write(_cpnCharset[rng.nextInt(_cpnCharset.length)]);
    }
    return buffer.toString();
  }

  /// Waits for all queued asynchronous tracking/watchtime HTTP calls to finish.
  @visibleForTesting
  Future<void> waitForPendingRequests() => _pendingChain;

  void _enqueue(Future<void> Function() task) {
    _pendingChain = _pendingChain.then((_) async {
      try {
        await task();
      } catch (_) {
        // Strictly fail-safe: watchtime reporting must never disrupt playback.
      }
    });
  }

  bool get _isEnabled => isEnabledProvider?.call() ?? true;

  int _currentEpoch() => sessionEpochProvider?.call() ?? 0;

  bool _hasEpochChanged(_TrackWatchSession session) =>
      session.sessionEpoch != _currentEpoch();

  double _nextMilestoneSec(_TrackWatchSession session) {
    final scheduled = session.tracking?.scheduledFlushWalltimeSeconds ??
        YouTubePlaybackTracking.defaultScheduledFlushWalltimeSeconds;
    final interval = session.tracking?.defaultFlushIntervalSeconds ??
        YouTubePlaybackTracking.defaultFlushIntervalSec;
    if (session.flushIndex < scheduled.length) {
      return scheduled[session.flushIndex].toDouble();
    }
    final lastScheduled = scheduled.isNotEmpty ? scheduled.last : 0;
    final extraSteps = session.flushIndex - scheduled.length + 1;
    return (lastScheduled + extraSteps * interval).toDouble();
  }

  static double _durationToSec(Duration position) {
    final ms = position.inMilliseconds;
    if (ms <= 0) return 0.0;
    return ms / 1000.0;
  }

  static String _formatSeconds(double seconds) {
    final clamped = seconds < 0 ? 0.0 : seconds;
    final fixed = clamped.toStringAsFixed(3);
    if (fixed.endsWith('000')) {
      return clamped.toStringAsFixed(1);
    }
    return fixed.replaceFirst(RegExp(r'0+$'), '');
  }

  void _closeOpenSegment(_TrackWatchSession session) {
    final start = session.openSegStartSec;
    final end = session.openSegEndSec;
    if (start != null && end != null && end > start) {
      session.pendingSegments.add(_WatchSegment(start, end));
    }
    session.openSegStartSec = null;
    session.openSegEndSec = null;
  }

  void _abortActiveSession() {
    final active = _activeSession;
    if (active != null) {
      active.aborted = true;
      active.openSegStartSec = null;
      active.openSegEndSec = null;
      active.pendingSegments.clear();
    }
  }

  /// Processes a playback state update for watch history & watchtime reporting.
  void onPlaybackState({
    required Song? song,
    required Duration position,
    required bool isPlaying,
    required bool isCompleted,
  }) {
    if (_disposed || !_allowInTest) return;

    final active = _activeSession;
    if (active != null && !active.aborted && _hasEpochChanged(active)) {
      _abortActiveSession();
    }

    if (!_isEnabled) {
      if (_activeSession != null && !_activeSession!.aborted) {
        _abortActiveSession();
      }
      _activeSession = null;
      _currentSong = song;
      _lastKnownPosition = position;
      return;
    }

    _currentSong = song;
    _lastKnownPosition = position;

    if (song == null || !YouTubeMusicService.isYouTubeSong(song)) {
      _finalizeAndClearActiveSession();
      return;
    }

    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null || videoId.isEmpty) {
      _finalizeAndClearActiveSession();
      return;
    }

    final posSec = _durationToSec(position);
    var session = _activeSession;

    // Track switch: finalize previous track (unless already aborted) and reset.
    if (session != null && session.videoId != videoId) {
      _finalizeAndClearActiveSession();
      session = null;
    }

    // If the active session for this same track was aborted by a sessionEpoch
    // change mid-track, do not send any further packets or restart it.
    if (session != null && session.aborted) {
      return;
    }

    // Do not start tracking a newly loaded track while paused before playback
    // actually begins (e.g., loadQueuePaused handoff).
    if (session == null) {
      if (!isPlaying && !isCompleted) {
        return;
      }
      session = _TrackWatchSession(
        videoId: videoId,
        cpn: generateCpn(_random),
        sessionEpoch: _currentEpoch(),
        startedAt: _clock(),
      );
      session.lastPositionSec = posSec;
      session.trackingRequested = true;
      if (isPlaying && !isCompleted) {
        session.openSegStartSec = posSec;
        session.openSegEndSec = posSec;
      }
      _activeSession = session;
      final captured = session;
      _enqueue(() => _startTrackSession(captured));

      if (isCompleted) {
        _finalizeSession(captured, posSec);
      }
      return;
    }

    // Re-check epoch on ongoing session before mutating/flushing.
    if (_hasEpochChanged(session)) {
      _abortActiveSession();
      return;
    }

    if (session.finalSent) {
      return;
    }

    if (isCompleted) {
      if (session.openSegStartSec != null && session.openSegEndSec != null) {
        final delta = posSec - session.openSegEndSec!;
        if (delta > 0 && delta <= _seekJumpThresholdSec) {
          session.openSegEndSec = posSec;
          session.totalListenedSec += delta;
        }
      }
      session.lastPositionSec = posSec;
      _finalizeSession(session, posSec);
      return;
    }

    if (!isPlaying) {
      // Pause: close any open segment and ignore paused duration.
      _closeOpenSegment(session);
      session.lastPositionSec = posSec;
      return;
    }

    // Playing: update or split segment cleanly on seeks.
    if (session.openSegStartSec == null || session.openSegEndSec == null) {
      session.openSegStartSec = posSec;
      session.openSegEndSec = posSec;
      session.lastPositionSec = posSec;
      return;
    }

    final prevEnd = session.openSegEndSec!;
    final delta = posSec - prevEnd;
    if (delta < 0 || delta > _seekJumpThresholdSec) {
      // Backward seek or forward jump > 5s: close previous segment and start
      // fresh without counting skipped seconds toward watched time.
      _closeOpenSegment(session);
      session.openSegStartSec = posSec;
      session.openSegEndSec = posSec;
      session.lastPositionSec = posSec;
      return;
    }

    if (delta > 0) {
      session.openSegEndSec = posSec;
      session.totalListenedSec += delta;
    }
    session.lastPositionSec = posSec;

    // Check scheduled milestones: 10s, 20s, 30s, then every 40s (70s, 110s, ...).
    final nextMilestone = _nextMilestoneSec(session);
    if (session.totalListenedSec >= nextMilestone) {
      _flushPlayingSegments(session, posSec);
    }
  }

  /// Convenience fine-grained hook when the active track changes.
  void onTrackChanged(
    Song? song, {
    Duration position = Duration.zero,
    bool isPlaying = true,
  }) {
    onPlaybackState(
      song: song,
      position: position,
      isPlaying: isPlaying,
      isCompleted: false,
    );
  }

  /// Convenience fine-grained hook for playback position updates.
  void onPositionTick(Duration position, {bool isPlaying = true}) {
    onPlaybackState(
      song: _currentSong,
      position: position,
      isPlaying: isPlaying,
      isCompleted: false,
    );
  }

  /// Convenience fine-grained hook when playback is paused.
  void onPaused({Duration? position}) {
    onPlaybackState(
      song: _currentSong,
      position: position ?? _lastKnownPosition,
      isPlaying: false,
      isCompleted: false,
    );
  }

  /// Convenience fine-grained hook when playback stops completely.
  void onStopped({Duration? position}) {
    if (_disposed || !_allowInTest) return;
    final active = _activeSession;
    if (active != null && !active.aborted) {
      if (_hasEpochChanged(active)) {
        _abortActiveSession();
      } else {
        final posSec = position != null
            ? _durationToSec(position)
            : active.lastPositionSec;
        _finalizeSession(active, posSec);
      }
    }
    _activeSession = null;
    _currentSong = null;
    _lastKnownPosition = Duration.zero;
  }

  /// Immediately aborts any in-flight reporting if the session epoch changed.
  void onSessionEpochChanged() {
    _cachedSolverSts = null;
    _abortActiveSession();
  }

  /// Flushes any final watchtime packet (if epoch unchanged) and releases
  /// owned HTTP resources.
  void dispose() {
    if (_disposed) return;
    final active = _activeSession;
    if (active != null && !active.aborted && _allowInTest) {
      if (_hasEpochChanged(active)) {
        _abortActiveSession();
      } else {
        _finalizeSession(active, active.lastPositionSec);
      }
    }
    _activeSession = null;
    _currentSong = null;
    _disposed = true;
    if (_ownsClient) {
      _pendingChain.whenComplete(_client.close);
    }
  }

  void _flushPlayingSegments(_TrackWatchSession session, double posSec) {
    _closeOpenSegment(session);
    final segments = List<_WatchSegment>.unmodifiable(session.pendingSegments);
    session.pendingSegments.clear();
    // Re-open continuous segment starting from current playback position.
    session.openSegStartSec = posSec;
    session.openSegEndSec = posSec;

    while (session.totalListenedSec >= _nextMilestoneSec(session)) {
      session.flushIndex++;
    }

    if (segments.isEmpty) return;
    final rtSec = max(
      0.0,
      _clock().difference(session.startedAt).inMilliseconds / 1000.0,
    );
    final payload = _WatchtimeFlushPayload(
      segments: segments,
      cmtSec: posSec,
      rtSec: rtSec,
      isFinal: false,
    );
    _enqueue(() => _sendWatchtimePacket(session, payload));
  }

  void _finalizeAndClearActiveSession() {
    final active = _activeSession;
    if (active == null) return;
    if (active.aborted || _hasEpochChanged(active)) {
      active.aborted = true;
      _activeSession = null;
      return;
    }
    _finalizeSession(active, active.lastPositionSec);
    _activeSession = null;
  }

  void _finalizeSession(_TrackWatchSession session, double posSec) {
    if (session.aborted || session.finalSent || !session.trackingRequested) {
      return;
    }
    if (_hasEpochChanged(session)) {
      session.aborted = true;
      return;
    }
    session.finalSent = true;
    _closeOpenSegment(session);

    final segments = session.pendingSegments.isNotEmpty
        ? List<_WatchSegment>.unmodifiable(session.pendingSegments)
        : <_WatchSegment>[_WatchSegment(posSec, posSec)];
    session.pendingSegments.clear();

    final rtSec = max(
      0.0,
      _clock().difference(session.startedAt).inMilliseconds / 1000.0,
    );
    final payload = _WatchtimeFlushPayload(
      segments: segments,
      cmtSec: posSec,
      rtSec: rtSec,
      isFinal: true,
    );
    _enqueue(() => _sendWatchtimePacket(session, payload));
  }

  Map<String, String> _buildGetHeaders(YouTubeAccountSession session) {
    final headers = YouTubeAuthService.buildAuthHeaders(session);
    headers.remove('Content-Type');
    return headers;
  }

  Future<String> _resolveClientVersion() async {
    final provider = clientVersionProvider;
    if (provider != null) {
      try {
        final v = (await provider()).trim();
        if (v.isNotEmpty) return v;
      } catch (_) {}
    }
    return YouTubeInnerTubeService.fallbackClientVersion;
  }

  Future<YouTubePlaybackTracking?> _fetchPlaybackTrackingViaClient(
    YouTubeAccountSession session,
    String videoId, {
    int? signatureTimestamp,
  }) async {
    final clientVersion = await _resolveClientVersion();
    final headers = YouTubeAuthService.buildAuthHeaders(session);
    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': clientVersion,
          'hl': 'en',
          'gl': 'US',
          if (session.visitorData.trim().isNotEmpty)
            'visitorData': session.visitorData.trim(),
        },
        'user': {
          'lockedSafetyMode': false,
        },
      },
      'videoId': videoId,
      if (signatureTimestamp != null)
        'playbackContext': {
          'contentPlaybackContext': {
            'signatureTimestamp': signatureTimestamp,
          },
        },
    };

    final response = await _client
        .post(
          Uri.parse(_playerEndpointUrl),
          headers: headers,
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return null;
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) return null;
    return YouTubePlaybackTracking.fromPlayerResponse(decoded);
  }

  Future<int?> _resolveSignatureTimestamp() async {
    final provider = signatureTimestampProvider;
    if (provider != null) {
      try {
        final value = await provider();
        return (value != null && value > 0) ? value : null;
      } catch (_) {
        return null;
      }
    }

    final solver = challengeSolver;
    if (solver == null) return null;
    if (_cachedSolverSts != null) return _cachedSolverSts;

    try {
      if (!await solver.isSupported()) return null;
      final prepared = await solver.preparePlayer();
      if (prepared != null && prepared.signatureTimestamp > 0) {
        _cachedSolverSts = prepared.signatureTimestamp;
        return _cachedSolverSts;
      }
    } catch (_) {
      // Strictly fail-safe: solver failure must never block watchtime reporting.
    }
    return null;
  }

  Future<void> _startTrackSession(_TrackWatchSession trackSession) async {
    if (trackSession.aborted || _hasEpochChanged(trackSession)) {
      trackSession.aborted = true;
      return;
    }

    final session = await sessionProvider?.call();
    if (session == null || !session.isValid) {
      trackSession.aborted = true;
      return;
    }
    if (trackSession.aborted || _hasEpochChanged(trackSession)) {
      trackSession.aborted = true;
      return;
    }

    final sts = await _resolveSignatureTimestamp();
    if (trackSession.aborted || _hasEpochChanged(trackSession)) {
      trackSession.aborted = true;
      return;
    }

    final fetchFn = _fetchTracking;
    final tracking = fetchFn != null
        ? await fetchFn(trackSession.videoId, signatureTimestamp: sts)
        : await _fetchPlaybackTrackingViaClient(
            session,
            trackSession.videoId,
            signatureTimestamp: sts,
          );

    if (tracking == null ||
        trackSession.aborted ||
        _hasEpochChanged(trackSession)) {
      if (_hasEpochChanged(trackSession)) {
        trackSession.aborted = true;
      }
      return;
    }

    trackSession.session = session;
    trackSession.tracking = tracking;

    final baseUri = Uri.parse(tracking.playbackUrl);
    final mergedParams = <String, String>{
      ...baseUri.queryParameters,
      'ver': '2',
      'c': 'WEB_REMIX',
      'cpn': trackSession.cpn,
    };
    final playbackUri = baseUri.replace(queryParameters: mergedParams);

    await _client
        .get(playbackUri, headers: _buildGetHeaders(session))
        .timeout(const Duration(seconds: 15));
    trackSession.playbackReported = true;
  }

  Future<void> _sendWatchtimePacket(
    _TrackWatchSession trackSession,
    _WatchtimeFlushPayload payload,
  ) async {
    if (trackSession.aborted || _hasEpochChanged(trackSession)) {
      trackSession.aborted = true;
      return;
    }

    final tracking = trackSession.tracking;
    final session = trackSession.session;
    if (tracking == null || session == null || !session.isValid) {
      return;
    }

    final st = payload.segments.map((s) => _formatSeconds(s.st)).join(',');
    final et = payload.segments.map((s) => _formatSeconds(s.et)).join(',');

    final baseUri = Uri.parse(tracking.watchtimeUrl);
    final mergedParams = <String, String>{
      ...baseUri.queryParameters,
      'ver': '2',
      'c': 'WEB_REMIX',
      'cpn': trackSession.cpn,
      'cmt': _formatSeconds(payload.cmtSec),
      'st': st,
      'et': et,
      'rt': _formatSeconds(payload.rtSec),
      'state': payload.isFinal ? 'paused' : 'playing',
      if (payload.isFinal) 'final': '1',
    };
    final watchtimeUri = baseUri.replace(queryParameters: mergedParams);

    await _client
        .get(watchtimeUri, headers: _buildGetHeaders(session))
        .timeout(const Duration(seconds: 15));
  }
}
