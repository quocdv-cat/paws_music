import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../../models/song.dart';

/// Connection lifecycle of a [JamClient].
enum JamConnectionStatus { idle, connecting, connected, disconnected, error }

/// Role of a peer inside a Jam room.
enum JamRole { host, guest }

/// A track inside a Jam room. Only the video id travels over the relay; audio
/// is always streamed locally by each peer (never through the relay).
class JamTrack {
  const JamTrack({
    required this.videoId,
    required this.title,
    required this.artist,
    this.durationMs = 0,
    this.artworkUrl,
  });

  final String videoId;
  final String title;
  final String artist;
  final int durationMs;
  final String? artworkUrl;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'vid': videoId,
        'title': title,
        'artist': artist,
        'durMs': durationMs,
        if (artworkUrl != null) 'art': artworkUrl,
      };

  /// Builds a playable `ytm://<videoId>` [Song] for [AudioPlayerService].
  Song toSong() {
    return Song(
      id: 'ytm_$videoId',
      title: title,
      artist: artist,
      album: 'YouTube Music',
      albumArtist: artist,
      genre: 'YouTube Music',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: durationMs,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: artworkUrl,
      dateAdded: DateTime.fromMillisecondsSinceEpoch(0),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  /// Converts a local `ytm://` [Song] into a [JamTrack], or null for any other
  /// source (local files are never shared).
  static JamTrack? fromSong(Song song) {
    const prefix = 'ytm://';
    if (!song.filePath.startsWith(prefix)) return null;
    final vid = song.filePath.substring(prefix.length);
    if (!JamClient.isValidVideoId(vid)) return null;
    final art = song.artworkPath;
    return JamTrack(
      videoId: vid,
      title: song.title,
      artist: song.artist,
      durationMs: song.duration,
      artworkUrl: JamClient.sanitizeArtworkUrl(art),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is JamTrack &&
      other.videoId == videoId &&
      other.title == title &&
      other.artist == artist &&
      other.durationMs == durationMs &&
      other.artworkUrl == artworkUrl;

  @override
  int get hashCode =>
      Object.hash(videoId, title, artist, durationMs, artworkUrl);
}

/// Full room snapshot broadcast by the host.
class JamRoomState {
  const JamRoomState({
    required this.queue,
    required this.index,
    required this.vid,
    required this.posMs,
    required this.playing,
    required this.serverTimeMs,
  });

  final List<JamTrack> queue;
  final int index;
  final String vid;
  final int posMs;
  final bool playing;

  /// Relay (server) clock time at which [posMs] was captured.
  final int serverTimeMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        't': 'state',
        'queue': queue.map((t) => t.toJson()).toList(growable: false),
        'index': index,
        'vid': vid,
        'posMs': posMs,
        'playing': playing,
        'sentAtMs': serverTimeMs,
      };

  /// Parses and sanitizes an untrusted relay payload. Returns null when the
  /// state cannot be trusted (bad vid, empty queue, current vid not in queue).
  static JamRoomState? tryParse(Map<String, dynamic> raw) {
    final vid = raw['vid'];
    if (vid is! String || !JamClient.isValidVideoId(vid)) return null;
    final rawQueue = raw['queue'];
    if (rawQueue is! List) return null;
    final queue = <JamTrack>[];
    for (final item in rawQueue.take(JamClient.maxQueueLength)) {
      if (item is! Map) continue;
      final track = JamClient.sanitizePeerTrack(Map<String, dynamic>.from(item));
      if (track != null) queue.add(track);
    }
    var index = JamClient._asInt(raw['index']) ?? 0;
    if (index < 0 ||
        index >= queue.length ||
        queue[index].videoId != vid) {
      index = queue.indexWhere((t) => t.videoId == vid);
    }
    if (index < 0) return null;
    return JamRoomState(
      queue: List<JamTrack>.unmodifiable(queue),
      index: index,
      vid: vid,
      posMs: (JamClient._asInt(raw['posMs']) ?? 0).clamp(0, JamClient.maxPosMs),
      playing: raw['playing'] == true,
      serverTimeMs: JamClient._asInt(raw['sentAtMs']) ?? 0,
    );
  }
}

/// Lightweight position heartbeat broadcast by the host.
class JamTick {
  const JamTick({
    required this.vid,
    required this.posMs,
    required this.playing,
    required this.serverTimeMs,
  });

  final String vid;
  final int posMs;
  final bool playing;
  final int serverTimeMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        't': 'tick',
        'vid': vid,
        'posMs': posMs,
        'playing': playing,
        'sentAtMs': serverTimeMs,
      };

  static JamTick? tryParse(Map<String, dynamic> raw) {
    final vid = raw['vid'];
    if (vid is! String || !JamClient.isValidVideoId(vid)) return null;
    return JamTick(
      vid: vid,
      posMs: (JamClient._asInt(raw['posMs']) ?? 0).clamp(0, JamClient.maxPosMs),
      playing: raw['playing'] == true,
      serverTimeMs: JamClient._asInt(raw['sentAtMs']) ?? 0,
    );
  }
}

/// One NTP-style ping/pong measurement.
class JamClockSample {
  const JamClockSample({
    required this.clientSentMs,
    required this.clientReceivedMs,
    required this.serverMs,
  });

  final int clientSentMs;
  final int clientReceivedMs;
  final int serverMs;

  int get rttMs => clientReceivedMs - clientSentMs;

  /// `serverMs - (clientSentMs + rtt ~/ 2)`; add to client time to get server time.
  int get clockOffsetMs => serverMs - (clientSentMs + (rttMs ~/ 2));
}

/// Immutable snapshot of connection metadata (peer count, offset, ...).
class JamClientInfo {
  const JamClientInfo({
    this.peerId,
    this.role,
    this.roomCode,
    this.participants = 0,
    this.clockOffsetMs = 0,
    this.clockSynced = false,
    this.hostLeft = false,
  });

  final String? peerId;
  final JamRole? role;

  /// Canonical 6-character room code.
  final String? roomCode;
  final int participants;
  final int clockOffsetMs;
  final bool clockSynced;
  final bool hostLeft;

  JamClientInfo copyWith({
    String? peerId,
    JamRole? role,
    String? roomCode,
    int? participants,
    int? clockOffsetMs,
    bool? clockSynced,
    bool? hostLeft,
  }) {
    return JamClientInfo(
      peerId: peerId ?? this.peerId,
      role: role ?? this.role,
      roomCode: roomCode ?? this.roomCode,
      participants: participants ?? this.participants,
      clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
      clockSynced: clockSynced ?? this.clockSynced,
      hostLeft: hostLeft ?? this.hostLeft,
    );
  }
}

/// WebSocket client for the Jam relay (see `jam_relay/`). Uses `dart:io`
/// [WebSocket] directly. Only JSON control messages are exchanged.
class JamClient {
  JamClient({
    int Function()? clockMs,
    this.pingInterval = const Duration(milliseconds: 200),
    this.pingCount = 5,
    this.connectTimeout = const Duration(seconds: 10),
  }) : clockMs = clockMs ?? _systemClockMs;

  // ---------------------------------------------------------------------------
  // Room codes
  // ---------------------------------------------------------------------------

  /// 31 characters: no `0`, `O`, `1`, `I`, `L`.
  static const String roomCodeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  static const int roomCodeLength = 6;
  static const String roomPrefix = 'JM';

  static String generateRoomCode({bool withPrefix = true, Random? random}) {
    final rng = random ?? Random.secure();
    final buf = StringBuffer(withPrefix ? roomPrefix : '');
    for (var i = 0; i < roomCodeLength; i++) {
      buf.write(roomCodeAlphabet[rng.nextInt(roomCodeAlphabet.length)]);
    }
    return buf.toString();
  }

  /// Returns the canonical 6-char code or null if [raw] is not a valid code.
  static String? normalizeRoomCode(String raw) {
    var s = raw.replaceAll(RegExp(r'[\s-]+'), '').toUpperCase();
    if (s.length == roomCodeLength + roomPrefix.length &&
        s.startsWith(roomPrefix)) {
      s = s.substring(roomPrefix.length);
    }
    if (s.length != roomCodeLength) return null;
    for (final unit in s.split('')) {
      if (!roomCodeAlphabet.contains(unit)) return null;
    }
    return s;
  }

  static String formatRoomCode(String canonical) => '$roomPrefix$canonical';

  // ---------------------------------------------------------------------------
  // Untrusted peer data sanitization
  // ---------------------------------------------------------------------------

  static final RegExp validVideoIdRegex = RegExp(r'^[A-Za-z0-9_-]{11}$');
  static const List<String> allowedArtworkHosts = <String>[
    'ytimg.com',
    'googleusercontent.com',
    'ggpht.com',
  ];
  static const int maxQueueLength = 200;
  static const int maxTextLength = 200;
  static const int maxUrlLength = 512;
  static const int maxPosMs = 24 * 60 * 60 * 1000;

  static bool isValidVideoId(String? vid) =>
      vid != null && validVideoIdRegex.hasMatch(vid);

  /// Returns [rawUrl] only when it is an `https` URL on an allow-listed Google
  /// image host; otherwise null. Untrusted URLs are never passed through.
  static String? sanitizeArtworkUrl(String? rawUrl) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed.length > maxUrlLength) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    if (uri.scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty) return null;
    if (uri.hasPort && uri.port != 443) return null;
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return null;
    for (final allowed in allowedArtworkHosts) {
      if (host == allowed || host.endsWith('.$allowed')) return trimmed;
    }
    return null;
  }

  static String _cleanText(Object? v, String fallback) {
    if (v is! String) return fallback;
    final t = v.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').trim();
    if (t.isEmpty) return fallback;
    return t.length > maxTextLength ? t.substring(0, maxTextLength) : t;
  }

  static int? _asInt(Object? v) {
    if (v is int) return v;
    if (v is num && v.isFinite) return v.toInt();
    return null;
  }

  /// Validates an untrusted track map. Returns null if the video id is invalid.
  static JamTrack? sanitizePeerTrack(Map<String, dynamic> raw) {
    final vidRaw = raw['vid'] ?? raw['videoId'];
    if (vidRaw is! String || !isValidVideoId(vidRaw)) return null;
    final art = raw['art'] ?? raw['artworkUrl'];
    return JamTrack(
      videoId: vidRaw,
      title: _cleanText(raw['title'], 'Unknown title'),
      artist: _cleanText(raw['artist'], 'Unknown artist'),
      durationMs:
          (_asInt(raw['durMs'] ?? raw['durationMs']) ?? 0).clamp(0, maxPosMs),
      artworkUrl: sanitizeArtworkUrl(art is String ? art : null),
    );
  }

  // ---------------------------------------------------------------------------
  // Clock sync + drift (pure)
  // ---------------------------------------------------------------------------

  static const int driftCorrectionThresholdMs = 1200;

  /// Picks the offset of the minimum-RTT sample (least network jitter).
  static int? selectBestClockOffsetMs(List<JamClockSample> samples) {
    JamClockSample? best;
    for (final s in samples) {
      if (s.rttMs < 0) continue;
      if (best == null || s.rttMs < best.rttMs) best = s;
    }
    return best?.clockOffsetMs;
  }

  /// Where the host's playhead should be right now on this client.
  static int computeExpectedPositionMs({
    required int reportedPosMs,
    required int reportedServerTimeMs,
    required bool playing,
    required int nowClientMs,
    required int clockOffsetMs,
  }) {
    if (!playing) return reportedPosMs;
    final nowServerMs = nowClientMs + clockOffsetMs;
    final elapsed = nowServerMs - reportedServerTimeMs;
    return reportedPosMs + (elapsed < 0 ? 0 : elapsed);
  }

  /// Returns the position to seek to, or null when within [thresholdMs].
  static int? computeDriftSeekTargetMs({
    required int currentLocalPosMs,
    required int expectedPosMs,
    int thresholdMs = driftCorrectionThresholdMs,
  }) {
    if ((expectedPosMs - currentLocalPosMs).abs() > thresholdMs) {
      return expectedPosMs;
    }
    return null;
  }

  /// Builds `ws(s)://host/ws/<code>?role=...` from an http(s)/ws(s) base URL.
  static Uri? buildWebSocketUri(
    String relayBaseUrl,
    String canonicalCode,
    JamRole role,
  ) {
    final base = Uri.tryParse(relayBaseUrl.trim());
    if (base == null || base.host.isEmpty) return null;
    final String scheme;
    switch (base.scheme) {
      case 'ws':
      case 'http':
        scheme = 'ws';
      case 'wss':
      case 'https':
        scheme = 'wss';
      default:
        return null;
    }
    final basePath = base.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(
      scheme: scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '$basePath/ws/$canonicalCode',
      queryParameters: <String, String>{'role': role.name},
    );
  }

  // ---------------------------------------------------------------------------
  // Instance
  // ---------------------------------------------------------------------------

  static int _systemClockMs() => DateTime.now().millisecondsSinceEpoch;

  final int Function() clockMs;
  final Duration pingInterval;
  final int pingCount;
  final Duration connectTimeout;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _pingTimer;
  final List<JamClockSample> _samples = <JamClockSample>[];
  int _pingsSent = 0;
  int _pongsReceived = 0;
  Completer<void> _clockSynced = Completer<void>();
  bool _disposed = false;

  final _roomStateController = StreamController<JamRoomState>.broadcast();
  final _tickController = StreamController<JamTick>.broadcast();
  final _statusController = StreamController<JamConnectionStatus>.broadcast();
  final _infoController = StreamController<JamClientInfo>.broadcast();

  JamConnectionStatus _status = JamConnectionStatus.idle;
  JamClientInfo _info = const JamClientInfo();
  String? _lastError;
  JamRoomState? _lastRoomState;

  Stream<JamRoomState> get roomStateStream => _roomStateController.stream;
  Stream<JamTick> get tickStream => _tickController.stream;
  Stream<JamConnectionStatus> get statusStream => _statusController.stream;
  Stream<JamClientInfo> get infoStream => _infoController.stream;

  JamConnectionStatus get status => _status;
  JamClientInfo get info => _info;
  String? get lastError => _lastError;

  /// Most recent sanitized room state (welcome or broadcast), if any.
  JamRoomState? get lastRoomState => _lastRoomState;
  int get clockOffsetMs => _info.clockOffsetMs;
  List<JamClockSample> get clockSamples =>
      List<JamClockSample>.unmodifiable(_samples);

  /// Completes once all pong replies of the initial burst have arrived.
  Future<void> get clockSynced => _clockSynced.future;

  /// Current time on the relay's clock according to the measured offset.
  int get estimatedServerMs => clockMs() + clockOffsetMs;

  void _setStatus(JamConnectionStatus s) {
    _status = s;
    if (!_statusController.isClosed) _statusController.add(s);
  }

  void _setInfo(JamClientInfo i) {
    _info = i;
    if (!_infoController.isClosed) _infoController.add(i);
  }

  /// Connects to the relay. Completes when the socket is open; the `welcome`
  /// (and clock sync) arrive asynchronously via [infoStream] / [clockSynced].
  Future<void> connect({
    required String relayBaseUrl,
    required String roomCode,
    required JamRole role,
  }) async {
    if (_disposed) throw StateError('JamClient disposed');
    final canonical = normalizeRoomCode(roomCode);
    if (canonical == null) {
      _fail('Invalid room code');
      throw ArgumentError.value(roomCode, 'roomCode', 'Invalid room code');
    }
    final uri = buildWebSocketUri(relayBaseUrl, canonical, role);
    if (uri == null) {
      _fail('Invalid relay URL');
      throw ArgumentError.value(relayBaseUrl, 'relayBaseUrl', 'Invalid relay URL');
    }
    // Test-safety: never open real external sockets under `flutter test`.
    if (Platform.environment['FLUTTER_TEST'] == 'true' && !_isLoopback(uri.host)) {
      _fail('External sockets are disabled in tests');
      throw StateError('External WebSocket blocked in FLUTTER_TEST');
    }

    await _closeSocket();
    _samples.clear();
    _pingsSent = 0;
    _pongsReceived = 0;
    _clockSynced = Completer<void>();
    _lastRoomState = null;
    _lastError = null;
    _setInfo(JamClientInfo(roomCode: canonical, role: role));
    _setStatus(JamConnectionStatus.connecting);

    try {
      final socket = await WebSocket.connect(uri.toString())
          .timeout(connectTimeout);
      if (_disposed) {
        await socket.close();
        return;
      }
      _socket = socket;
      _socketSub = socket.listen(
        _onData,
        onError: (Object e) => _fail('WebSocket error'),
        onDone: _onDone,
        cancelOnError: true,
      );
      _setStatus(JamConnectionStatus.connected);
    } catch (e) {
      _fail('Could not connect to relay');
      rethrow;
    }
  }

  static bool _isLoopback(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost') return true;
    final addr = InternetAddress.tryParse(h);
    return addr != null && addr.isLoopback;
  }

  void _fail(String message) {
    _lastError = message;
    _setStatus(JamConnectionStatus.error);
  }

  void _onDone() {
    _pingTimer?.cancel();
    _pingTimer = null;
    if (!_disposed && _status != JamConnectionStatus.error) {
      _setStatus(JamConnectionStatus.disconnected);
    }
  }

  void _onData(dynamic data) {
    if (data is! String) return; // control messages are text only
    Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final msg = Map<String, dynamic>.from(decoded);
    switch (msg['t']) {
      case 'welcome':
        _onWelcome(msg);
      case 'pong':
        _onPong(msg);
      case 'state':
        if (_info.hostLeft) {
          _setInfo(_info.copyWith(hostLeft: false));
        }
        final s = JamRoomState.tryParse(msg);
        if (s != null) {
          _lastRoomState = s;
          _roomStateController.add(s);
        }
      case 'tick':
        final t = JamTick.tryParse(msg);
        if (t != null) _tickController.add(t);
      case 'peer_joined':
        final n = _asInt(msg['participants']);
        final isHostJoined = msg['role'] == 'host';
        if (n != null || (isHostJoined && _info.hostLeft)) {
          _setInfo(_info.copyWith(
            participants: n?.clamp(0, 1000),
            hostLeft: isHostJoined ? false : null,
          ));
        }
      case 'peer_left':
        final n = _asInt(msg['participants']);
        if (n != null) {
          _setInfo(_info.copyWith(participants: n.clamp(0, 1000)));
        }
      case 'host_left':
        _setInfo(_info.copyWith(hostLeft: true));
    }
  }

  void _onWelcome(Map<String, dynamic> msg) {
    final roleStr = msg['role'];
    final peerId = msg['peerId'];
    _setInfo(_info.copyWith(
      peerId: peerId is String ? _cleanText(peerId, '') : null,
      role: roleStr == 'host' ? JamRole.host : JamRole.guest,
      participants: (_asInt(msg['participants']) ?? 1).clamp(0, 1000),
      hostLeft: false,
    ));
    final stateRaw = msg['state'];
    if (stateRaw is Map) {
      final s = JamRoomState.tryParse(Map<String, dynamic>.from(stateRaw));
      if (s != null) {
        _lastRoomState = s;
        _roomStateController.add(s);
      }
    }
    _startPingBurst();
  }

  void _startPingBurst() {
    _pingTimer?.cancel();
    _samples.clear();
    _pingsSent = 0;
    _pongsReceived = 0;
    if (_clockSynced.isCompleted) _clockSynced = Completer<void>();
    if (pingCount <= 0) return;
    _sendPing();
    if (pingCount == 1) return;
    _pingTimer = Timer.periodic(pingInterval, (timer) {
      if (_pingsSent >= pingCount || _socket == null) {
        timer.cancel();
        return;
      }
      _sendPing();
      if (_pingsSent >= pingCount) timer.cancel();
    });
  }

  void _sendPing() {
    _pingsSent++;
    _send(<String, dynamic>{'t': 'ping', 'c': clockMs()});
  }

  void _onPong(Map<String, dynamic> msg) {
    final c = _asInt(msg['c']);
    final s = _asInt(msg['s']);
    if (c == null || s == null) return;
    _pongsReceived++;
    _samples.add(JamClockSample(
      clientSentMs: c,
      clientReceivedMs: clockMs(),
      serverMs: s,
    ));
    final best = selectBestClockOffsetMs(_samples);
    if (best != null) {
      _setInfo(_info.copyWith(clockOffsetMs: best, clockSynced: true));
    }
    if (_pongsReceived >= pingCount && !_clockSynced.isCompleted) {
      _clockSynced.complete();
    }
  }

  bool _send(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return false;
    socket.add(jsonEncode(payload));
    return true;
  }

  /// Host only: publishes the full room state.
  bool sendRoomState({
    required List<JamTrack> queue,
    required int index,
    required String vid,
    required int posMs,
    required bool playing,
  }) {
    if (!isValidVideoId(vid)) return false;
    return _send(<String, dynamic>{
      't': 'state',
      'queue': queue
          .take(maxQueueLength)
          .map((t) => t.toJson())
          .toList(growable: false),
      'index': index,
      'vid': vid,
      'posMs': posMs,
      'playing': playing,
      'sentAtMs': estimatedServerMs,
    });
  }

  /// Host only: publishes a position heartbeat.
  bool sendTick({
    required String vid,
    required int posMs,
    required bool playing,
  }) {
    if (!isValidVideoId(vid)) return false;
    return _send(<String, dynamic>{
      't': 'tick',
      'vid': vid,
      'posMs': posMs,
      'playing': playing,
      'sentAtMs': estimatedServerMs,
    });
  }

  Future<void> _closeSocket() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    final sub = _socketSub;
    final socket = _socket;
    _socketSub = null;
    _socket = null;
    await sub?.cancel();
    try {
      await socket?.close(WebSocketStatus.normalClosure, 'bye');
    } catch (_) {}
  }

  /// Closes the socket (keeps the client reusable).
  Future<void> disconnect() async {
    await _closeSocket();
    if (!_disposed && _status != JamConnectionStatus.idle) {
      _setStatus(JamConnectionStatus.disconnected);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await _closeSocket();
    await _roomStateController.close();
    await _tickController.close();
    await _statusController.close();
    await _infoController.close();
  }
}
