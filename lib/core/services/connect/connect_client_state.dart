import 'dart:collection';
import 'dart:io';

import 'connect_crypto.dart';
import 'connect_key_store.dart';
import 'connect_models.dart';

/// Immutable live connection metadata for [PawseConnectClient].
class ConnectClientInfo {
  const ConnectClientInfo({
    this.hubId,
    this.deviceId,
    this.sessionId,
    this.epoch = 0,
    this.activeDeviceId,
    this.leaseExpiresAtMs,
    this.peers = const <ConnectPeer>[],
    this.clockOffsetMs = 0,
    this.clockSynced = false,
  });

  final String? hubId;
  final String? deviceId;
  final String? sessionId;
  final int epoch;
  final String? activeDeviceId;
  final int? leaseExpiresAtMs;
  final List<ConnectPeer> peers;
  final int clockOffsetMs;
  final bool clockSynced;

  ConnectClientInfo copyWith({
    String? hubId,
    String? deviceId,
    String? sessionId,
    int? epoch,
    String? activeDeviceId,
    bool clearActiveDevice = false,
    int? leaseExpiresAtMs,
    bool clearLease = false,
    List<ConnectPeer>? peers,
    int? clockOffsetMs,
    bool? clockSynced,
  }) {
    return ConnectClientInfo(
      hubId: hubId ?? this.hubId,
      deviceId: deviceId ?? this.deviceId,
      sessionId: sessionId ?? this.sessionId,
      epoch: epoch ?? this.epoch,
      activeDeviceId:
          clearActiveDevice ? null : (activeDeviceId ?? this.activeDeviceId),
      leaseExpiresAtMs:
          clearLease ? null : (leaseExpiresAtMs ?? this.leaseExpiresAtMs),
      peers: peers ?? this.peers,
      clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
      clockSynced: clockSynced ?? this.clockSynced,
    );
  }
}

/// Pure transport helpers: URI builders, reconnect backoff, and FLUTTER_TEST guard.
class ConnectTransportUtils {
  const ConnectTransportUtils._();

  static const List<int> reconnectBackoffMs = <int>[
    500,
    1000,
    2000,
    4000,
    8000,
    16000,
  ];

  static bool isLoopbackHost(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost') return true;
    final addr = InternetAddress.tryParse(h);
    return addr != null && addr.isLoopback;
  }

  static void enforceTestNetworkGuard(Uri uri) {
    if (Platform.environment['FLUTTER_TEST'] == 'true' &&
        !isLoopbackHost(uri.host)) {
      throw StateError(
        'External Pawse Connect network calls are blocked in FLUTTER_TEST',
      );
    }
  }

  static Uri? buildHttpUri(String relayOrigin, String suffixPath) {
    final valid = ConnectCrypto.validateRelayOrigin(relayOrigin);
    if (valid == null) return null;
    final base = Uri.parse(valid);
    final scheme = switch (base.scheme.toLowerCase()) {
      'ws' || 'http' => 'http',
      'wss' || 'https' => 'https',
      _ => null,
    };
    if (scheme == null) return null;
    final basePath = base.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(
      scheme: scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '$basePath$suffixPath',
    );
  }

  static Uri? buildWebSocketUri(String relayOrigin, String hubId) {
    if (!ConnectCrypto.isValidHubId(hubId)) return null;
    final valid = ConnectCrypto.validateRelayOrigin(relayOrigin);
    if (valid == null) return null;
    final base = Uri.parse(valid);
    final scheme = switch (base.scheme.toLowerCase()) {
      'ws' || 'http' => 'ws',
      'wss' || 'https' => 'wss',
      _ => null,
    };
    if (scheme == null) return null;
    final basePath = base.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(
      scheme: scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '$basePath/connect/v1/hubs/$hubId/ws',
    );
  }

  static Duration computeBackoffDelay(int attempt, {double jitterFactor = 0.0}) {
    final idx = attempt.clamp(0, reconnectBackoffMs.length - 1);
    final baseMs = reconnectBackoffMs[idx];
    final extraMs = (baseMs * 0.25 * jitterFactor.clamp(0.0, 1.0)).round();
    return Duration(milliseconds: baseMs + extraMs);
  }

  static List<ConnectPeer> parsePeers(Object? raw) {
    if (raw is! List) return const <ConnectPeer>[];
    final out = <ConnectPeer>[];
    for (final item in raw) {
      final p = ConnectPeer.tryParse(item);
      if (p != null) out.add(p);
    }
    return List<ConnectPeer>.unmodifiable(out);
  }
}

/// Session-scoped sequence replay tracker + LRU 64 `cmdId` dedupe cache (60s TTL).
class ConnectReplayGuard {
  ConnectReplayGuard({
    this.maxTrackedSessions = 64,
    this.maxTrackedCmdIds = 64,
    this.cmdDedupeTtlMs = 60 * 1000,
  });

  final int maxTrackedSessions;
  final int maxTrackedCmdIds;
  final int cmdDedupeTtlMs;

  final LinkedHashMap<String, int> _lastSeqBySession =
      LinkedHashMap<String, int>();
  final LinkedHashMap<String, int> _seenCmdIds = LinkedHashMap<String, int>();

  bool isReplayedSeq(String sessionId, int seq) {
    final lastSeq = _lastSeqBySession[sessionId] ?? 0;
    return seq <= lastSeq;
  }

  void recordAcceptedSeq(String sessionId, int seq) {
    _lastSeqBySession.remove(sessionId);
    _lastSeqBySession[sessionId] = seq;
    while (_lastSeqBySession.length > maxTrackedSessions) {
      _lastSeqBySession.remove(_lastSeqBySession.keys.first);
    }
  }

  /// Returns `true` when [cmdId] has NOT been seen within [cmdDedupeTtlMs].
  bool recordCmdIdIfNew(String cmdId, int nowMs) {
    _seenCmdIds.removeWhere((_, seenAt) => nowMs - seenAt > cmdDedupeTtlMs);
    if (_seenCmdIds.containsKey(cmdId)) return false;
    _seenCmdIds[cmdId] = nowMs;
    while (_seenCmdIds.length > maxTrackedCmdIds) {
      _seenCmdIds.remove(_seenCmdIds.keys.first);
    }
    return true;
  }
}

/// Wire frame codec for Pawse Connect v1 handshake and authenticated envelopes.
class ConnectEnvelopeCodec {
  const ConnectEnvelopeCodec._();

  static Future<Map<String, dynamic>> buildHelloFrame({
    required String id,
    required ConnectHubCredentials credentials,
    required ConnectDeviceIdentity identity,
    required DerivedHubKeys hubKeys,
    required ConnectDeviceInfo deviceInfo,
    required String nonce,
    required int ts,
  }) async {
    final certIssuedAtMs = credentials.pairedAtMs > 0 ? credentials.pairedAtMs : ts;
    final deviceCert = await ConnectCrypto.signDeviceCert(
      hubKeyPair: hubKeys.keyPair,
      hubId: credentials.hubId,
      deviceId: identity.deviceId,
      pkDevB64: identity.pkDevB64,
      certIssuedAtMs: certIssuedAtMs,
    );
    final signed = await ConnectCrypto.signHello(
      hubKeyPair: hubKeys.keyPair,
      deviceKeyPair: identity.keyPair,
      hubId: credentials.hubId,
      deviceId: identity.deviceId,
      nonce: nonce,
      ts: ts,
    );
    return <String, dynamic>{
      'v': ConnectCrypto.protocolVersion,
      'type': 'HELLO',
      'id': id,
      'hubId': credentials.hubId,
      'from': identity.deviceId,
      'ts': ts,
      'nonce': nonce,
      'pkDev': identity.pkDevB64,
      'deviceCert': deviceCert,
      'certIssuedAtMs': certIssuedAtMs,
      'hubProof': signed.hubProof,
      'sig': signed.sig,
      'device': deviceInfo.toJson(),
    };
  }

  static Future<Map<String, dynamic>> sealFrame({
    required ConnectHubCredentials credentials,
    required ConnectDeviceIdentity identity,
    required String sessionId,
    required String type,
    required String msgId,
    required int epoch,
    required int seq,
    required int ts,
    required Map<String, dynamic> bodyPayload,
    String? to,
    Map<String, dynamic>? extraTopLevel,
  }) async {
    final sealed = await ConnectCrypto.sealEnvelope(
      kMaster: credentials.kMaster,
      deviceKeyPair: identity.keyPair,
      sessionId: sessionId,
      type: type,
      id: msgId,
      hubId: credentials.hubId,
      from: identity.deviceId,
      to: to,
      epoch: epoch,
      seq: seq,
      ts: ts,
      e2eeEnabled: credentials.e2eeEnabled,
      bodyPayload: bodyPayload,
    );
    return <String, dynamic>{
      'v': ConnectCrypto.protocolVersion,
      'type': type,
      'id': msgId,
      'hubId': credentials.hubId,
      'from': identity.deviceId,
      if (to != null && to.isNotEmpty) 'to': to,
      'sessionId': sessionId,
      'epoch': epoch,
      'seq': seq,
      'ts': ts,
      'enc': sealed.enc,
      'iv': ?sealed.iv,
      'body': sealed.body,
      'mac': sealed.mac,
      'sig': sealed.sig,
      ...?extraTopLevel,
    };
  }

  static Future<({Map<String, dynamic>? body, ConnectErrorFrame? error})>
      openFrame({
    required ConnectHubCredentials credentials,
    required ConnectReplayGuard replayGuard,
    required Map<String, dynamic> msg,
    required bool skipReplayCheck,
  }) async {
    final sessionId = msg['sessionId'];
    final type = msg['type'];
    final id = msg['id'];
    final hubId = msg['hubId'];
    final from = msg['from'];
    final to = msg['to'] is String ? msg['to'] as String : null;
    final epoch = msg['epoch'] is num ? (msg['epoch'] as num).toInt() : null;
    final seq = msg['seq'] is num ? (msg['seq'] as num).toInt() : null;
    final ts = msg['ts'] is num ? (msg['ts'] as num).toInt() : null;
    final enc = msg['enc'];
    final iv = msg['iv'] is String ? msg['iv'] as String : null;
    final body = msg['body'];
    final mac = msg['mac'];
    final sig = msg['sig'] is String ? msg['sig'] as String : null;

    if (sessionId is! String ||
        type is! String ||
        id is! String ||
        hubId != credentials.hubId ||
        from is! String ||
        epoch == null ||
        seq == null ||
        ts == null ||
        enc is! String ||
        body is! String ||
        mac is! String) {
      return (body: null, error: null);
    }

    if (!skipReplayCheck && replayGuard.isReplayedSeq(sessionId, seq)) {
      return (
        body: null,
        error: const ConnectErrorFrame(
          code: 'REPLAY_DETECTED',
          message: 'Dropped replayed peer frame',
        ),
      );
    }

    try {
      final opened = await ConnectCrypto.openEnvelope(
        kMaster: credentials.kMaster,
        sessionId: sessionId,
        type: type,
        id: id,
        hubId: hubId,
        from: from,
        to: to,
        epoch: epoch,
        seq: seq,
        ts: ts,
        enc: enc,
        iv: iv,
        body: body,
        mac: mac,
        sig: sig,
      );
      if (!skipReplayCheck) replayGuard.recordAcceptedSeq(sessionId, seq);
      return (body: opened, error: null);
    } on ConnectCryptoException catch (e) {
      return (
        body: null,
        error: ConnectErrorFrame(code: e.code, message: e.message, refId: id),
      );
    }
  }
}
