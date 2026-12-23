import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../../models/song.dart';
import '../youtube/youtube_auth_service.dart'
    show YouTubeSecureStorage, MethodChannelYouTubeSecureStorage;

/// SecureSessionStore keys for Discord Rich Presence credentials.
///
/// The Discord user token must ONLY ever be persisted in [YouTubeSecureStorage]
/// (`com.example.paws_music/secure_storage`), never SharedPreferences or logs.
class DiscordRpcSecureKeys {
  const DiscordRpcSecureKeys._();

  static const String userToken = 'discord_rpc_user_token';
}

/// Opt-in Discord Rich Presence client speaking Discord Gateway v10 over WebSocket.
class DiscordRpcService {
  DiscordRpcService({
    YouTubeSecureStorage? secureStorage,
    this.isEnabled,
    this.webSocketConnector,
    DateTime Function()? clock,
    Uri? gatewayUri,
  })  : _storage = secureStorage ?? MethodChannelYouTubeSecureStorage(),
        _clock = clock ?? DateTime.now,
        _gatewayUri = gatewayUri ?? defaultGatewayUri;

  static final Uri defaultGatewayUri =
      Uri.parse('wss://gateway.discord.gg/?v=10&encoding=json');
  static const String prefsEnabledKey = 'discord_rpc_enabled';

  final YouTubeSecureStorage _storage;
  final Future<bool> Function()? isEnabled;
  final Future<WebSocket> Function(Uri uri)? webSocketConnector;
  final DateTime Function() _clock;
  final Uri _gatewayUri;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _heartbeatTimer;
  int? _lastSequence;
  bool _isReady = false;
  bool _connecting = false;
  bool _disposed = false;
  String? _lastSignature;
  Map<String, dynamic>? _pendingPresencePayload;

  bool get isConnected => _socket != null && _isReady;

  @override
  String toString() => 'DiscordRpcService(connected: $isConnected)';

  Future<bool> hasToken() async {
    try {
      final token = (await _storage.read(DiscordRpcSecureKeys.userToken))?.trim();
      return token != null && token.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> saveToken(String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await clearToken();
      return;
    }
    await _storage.write(DiscordRpcSecureKeys.userToken, trimmed);
  }

  Future<void> clearToken() async {
    await _storage.delete(DiscordRpcSecureKeys.userToken);
    await clearAndDisconnect();
  }

  /// Builds Discord Gateway OP 2 (Identify) payload.
  static Map<String, dynamic> buildIdentifyPayload({required String token}) {
    return <String, dynamic>{
      'op': 2,
      'd': <String, dynamic>{
        'token': token,
        'properties': <String, dynamic>{
          'os': 'Android',
          'browser': 'Discord Android',
          'device': 'Pawse',
        },
        'intents': 0,
      },
    };
  }

  /// Builds Discord Gateway OP 3 (Presence Update) payload for Listening activity.
  static Map<String, dynamic> buildListeningPresencePayload({
    required Song? song,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required DateTime now,
  }) {
    if (song == null || !isPlaying) {
      return const <String, dynamic>{
        'op': 3,
        'd': <String, dynamic>{
          'since': 0,
          'activities': <Map<String, dynamic>>[],
          'status': 'online',
          'afk': false,
        },
      };
    }

    final startMs = now.millisecondsSinceEpoch - position.inMilliseconds;
    final timestamps = <String, int>{
      'start': startMs,
      if (duration > Duration.zero) 'end': startMs + duration.inMilliseconds,
    };

    return <String, dynamic>{
      'op': 3,
      'd': <String, dynamic>{
        'since': 0,
        'activities': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'Pawse',
            'type': 2, // Listening
            'details': song.title,
            'state': song.artist,
            'timestamps': timestamps,
          },
        ],
        'status': 'online',
        'afk': false,
      },
    };
  }

  Future<void> updatePlayback({
    required Song? song,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
  }) async {
    if (_disposed) return;

    final signature = '${song?.id ?? ''}|$isPlaying';
    if (signature == _lastSignature) return;
    _lastSignature = signature;

    // Keep FLUTTER_TEST inert unless a loopback connector is explicitly injected.
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        webSocketConnector == null) {
      return;
    }

    final enabled = isEnabled != null ? await isEnabled!() : false;
    if (!enabled) {
      await clearAndDisconnect();
      return;
    }

    final token = (await _storage.read(DiscordRpcSecureKeys.userToken))?.trim();
    if (token == null || token.isEmpty) {
      await clearAndDisconnect();
      return;
    }

    final payload = buildListeningPresencePayload(
      song: song,
      isPlaying: isPlaying,
      position: position,
      duration: duration,
      now: _clock(),
    );
    _pendingPresencePayload = payload;

    if (song == null || !isPlaying) {
      if (_isReady && _socket != null) {
        _sendJson(payload);
      }
      return;
    }

    if (_isReady && _socket != null) {
      _sendJson(payload);
      return;
    }

    await _connect(token);
  }

  Future<void> _connect(String token) async {
    if (_connecting || _socket != null || _disposed) return;
    _connecting = true;
    try {
      final connector =
          webSocketConnector ?? ((Uri uri) => WebSocket.connect(uri.toString()));
      final socket = await connector(_gatewayUri).timeout(
        const Duration(seconds: 10),
      );
      if (_disposed) {
        await socket.close();
        return;
      }
      _socket = socket;
      _socketSub = socket.listen(
        (raw) => _handleGatewayMessage(raw, token),
        onDone: () => _resetConnectionState(),
        onError: (_) => _resetConnectionState(),
        cancelOnError: true,
      );
    } catch (_) {
      _resetConnectionState();
    } finally {
      _connecting = false;
    }
  }

  void _handleGatewayMessage(dynamic raw, String token) {
    if (_disposed || raw is! String) return;
    Map<String, dynamic> packet;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      packet = decoded;
    } catch (_) {
      return;
    }

    final seq = packet['s'];
    if (seq is int) {
      _lastSequence = seq;
    }

    final op = packet['op'];
    switch (op) {
      case 10: // Hello
        final data = packet['d'];
        final intervalMs = data is Map<String, dynamic>
            ? (data['heartbeat_interval'] as num?)?.toInt() ?? 41250
            : 41250;
        _startHeartbeat(Duration(milliseconds: intervalMs.clamp(1000, 120000)));
        _sendJson(buildIdentifyPayload(token: token));
      case 1: // Heartbeat request
        _sendHeartbeat();
      case 0: // Dispatch
        final eventType = packet['t'];
        if (eventType == 'READY') {
          _isReady = true;
          final pending = _pendingPresencePayload;
          if (pending != null) {
            _sendJson(pending);
          }
        }
      case 7: // Reconnect
      case 9: // Invalid Session
        unawaited(_closeSocketOnly());
    }
  }

  void _startHeartbeat(Duration interval) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(interval, (_) => _sendHeartbeat());
  }

  void _sendHeartbeat() {
    _sendJson(<String, dynamic>{'op': 1, 'd': _lastSequence});
  }

  void _sendJson(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _closeSocketOnly() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    final sub = _socketSub;
    _socketSub = null;
    final socket = _socket;
    _socket = null;
    _isReady = false;
    _lastSequence = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await socket?.close();
    } catch (_) {}
  }

  void _resetConnectionState() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _socketSub = null;
    _socket = null;
    _isReady = false;
    _lastSequence = null;
  }

  Future<void> clearAndDisconnect() async {
    _lastSignature = null;
    if (_isReady && _socket != null) {
      _sendJson(
        buildListeningPresencePayload(
          song: null,
          isPlaying: false,
          position: Duration.zero,
          duration: Duration.zero,
          now: _clock(),
        ),
      );
    }
    _pendingPresencePayload = null;
    await _closeSocketOnly();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await clearAndDisconnect();
  }
}
