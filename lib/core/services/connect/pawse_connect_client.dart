import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'connect_client_state.dart';
import 'connect_crypto.dart';
import 'connect_key_store.dart';
import 'connect_models.dart';
import 'connect_sync_models.dart';

export 'connect_client_state.dart'
    show ConnectClientInfo, ConnectReplayGuard, ConnectTransportUtils;

/// Pawse Connect v1 WebSocket client (`dart:io` [WebSocket] + `http`).
class PawseConnectClient {
  PawseConnectClient({
    int Function()? clockMs,
    http.Client? httpClient,
    Random? random,
    this.initialPingCount = 5,
    this.initialPingInterval = const Duration(milliseconds: 200),
    this.periodicPingInterval = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 10),
    this.autoReconnect = true,
  })  : clockMs = clockMs ?? _systemClockMs,
        _ownsHttpClient = httpClient == null,
        _httpClient = httpClient ?? http.Client(),
        _random = random ?? Random.secure();

  static const Uuid _uuid = Uuid();
  static int _systemClockMs() => DateTime.now().millisecondsSinceEpoch;

  final int Function() clockMs;
  final bool _ownsHttpClient;
  final http.Client _httpClient;
  final Random _random;
  final int initialPingCount;
  final Duration initialPingInterval;
  final Duration periodicPingInterval;
  final Duration connectTimeout;
  final bool autoReconnect;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _socketSub;
  Timer? _initialPingTimer;
  Timer? _periodicPingTimer;
  Timer? _reconnectTimer;

  ConnectHubCredentials? _credentials;
  ConnectDeviceIdentity? _identity;
  DerivedHubKeys? _hubKeys;
  ConnectDeviceInfo? _deviceInfo;

  bool _manualDisconnect = false;
  bool _disposed = false;
  int _reconnectAttempt = 0;
  int _outboundSeq = 0;
  int _pingSeq = 0;
  int _initialPingsSent = 0;
  int _initialPongsReceived = 0;
  Future<void> _inboundQueue = Future<void>.value();
  Future<void> _outboundQueue = Future<void>.value();

  final List<ConnectClockSample> _clockSamples = <ConnectClockSample>[];
  final ConnectReplayGuard _replayGuard = ConnectReplayGuard();

  ConnectConnectionStatus _status = ConnectConnectionStatus.idle;
  ConnectClientInfo _info = const ConnectClientInfo();
  String? _lastError;
  Completer<void> _welcomeCompleter = Completer<void>();

  final _statusController =
      StreamController<ConnectConnectionStatus>.broadcast();
  final _infoController = StreamController<ConnectClientInfo>.broadcast();
  final _presenceController =
      StreamController<ConnectPresenceUpdate>.broadcast();
  final _snapshotController =
      StreamController<ConnectStateSnapshot>.broadcast();
  final _commandController = StreamController<ConnectCommand>.broadcast();
  final _commandAckController = StreamController<ConnectCommandAck>.broadcast();
  final _syncRequestController =
      StreamController<ConnectSyncRequest>.broadcast();
  final _syncDeltaController = StreamController<ConnectSyncDelta>.broadcast();
  final _transferGrantedController =
      StreamController<ConnectTransferGranted>.broadcast();
  final _errorController = StreamController<ConnectErrorFrame>.broadcast();

  Stream<ConnectConnectionStatus> get statusStream => _statusController.stream;
  Stream<ConnectClientInfo> get infoStream => _infoController.stream;
  Stream<ConnectPresenceUpdate> get presenceStream =>
      _presenceController.stream;
  Stream<ConnectStateSnapshot> get snapshotStream => _snapshotController.stream;
  Stream<ConnectCommand> get commandStream => _commandController.stream;
  Stream<ConnectCommandAck> get commandAckStream =>
      _commandAckController.stream;
  Stream<ConnectSyncRequest> get syncRequestStream =>
      _syncRequestController.stream;
  Stream<ConnectSyncDelta> get syncDeltaStream => _syncDeltaController.stream;
  Stream<ConnectTransferGranted> get transferGrantedStream =>
      _transferGrantedController.stream;
  Stream<ConnectErrorFrame> get errorStream => _errorController.stream;

  ConnectConnectionStatus get status => _status;
  ConnectClientInfo get info => _info;
  String? get lastError => _lastError;
  int get estimatedServerMs => clockMs() + _info.clockOffsetMs;
  Future<void> get welcomed => _welcomeCompleter.future;

  static Uri? buildHttpUri(String relayOrigin, String suffixPath) =>
      ConnectTransportUtils.buildHttpUri(relayOrigin, suffixPath);

  static Uri? buildWebSocketUri(String relayOrigin, String hubId) =>
      ConnectTransportUtils.buildWebSocketUri(relayOrigin, hubId);

  static Duration computeBackoffDelay(int attempt, {double jitterFactor = 0.0}) =>
      ConnectTransportUtils.computeBackoffDelay(
        attempt,
        jitterFactor: jitterFactor,
      );

  /// Registers a self-certifying Hub on the relay (`POST /connect/v1/hubs`).
  Future<void> registerHubOnRelay({
    required ConnectHubCredentials credentials,
  }) async {
    final uri = buildHttpUri(credentials.relayOrigin, '/connect/v1/hubs');
    if (uri == null) {
      throw ArgumentError.value(
        credentials.relayOrigin,
        'relayOrigin',
        'Invalid relay origin',
      );
    }
    ConnectTransportUtils.enforceTestNetworkGuard(uri);

    final hubKeys = await ConnectCrypto.deriveHubKeys(credentials.kMaster);
    if (hubKeys.hubId != credentials.hubId) {
      throw const ConnectCryptoException(
        'HUB_ID_MISMATCH',
        'Hub credentials hubId does not match derived pk_hub',
      );
    }
    final ts = clockMs();
    final proofSig = await ConnectCrypto.signCreateHubProof(
      hubKeyPair: hubKeys.keyPair,
      hubId: hubKeys.hubId,
      ts: ts,
    );

    final resp = await _httpClient
        .post(
          uri,
          headers: const <String, String>{
            'content-type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(<String, dynamic>{
            'hubId': hubKeys.hubId,
            'pkHub': hubKeys.pkHubB64,
            'ts': ts,
            'proofSig': proofSig,
          }),
        )
        .timeout(connectTimeout);

    if (resp.statusCode != 200 && resp.statusCode != 201) {
      throw HttpException(
        'Failed to create Pawse Connect hub (HTTP ${resp.statusCode})',
        uri: uri,
      );
    }
  }

  /// Connects to the Hub WebSocket and completes `CHALLENGE -> HELLO -> WELCOME`.
  Future<void> connect({
    required ConnectHubCredentials credentials,
    required ConnectDeviceIdentity identity,
    required ConnectDeviceInfo deviceInfo,
  }) async {
    if (_disposed) throw StateError('PawseConnectClient disposed');
    final wsUri = buildWebSocketUri(credentials.relayOrigin, credentials.hubId);
    if (wsUri == null) throw ArgumentError('Invalid relayOrigin or hubId');
    ConnectTransportUtils.enforceTestNetworkGuard(wsUri);

    _manualDisconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempt = 0;

    _credentials = credentials;
    _identity = identity;
    _deviceInfo = deviceInfo;
    _hubKeys = await ConnectCrypto.deriveHubKeys(credentials.kMaster);
    if (_hubKeys!.hubId != credentials.hubId) {
      throw const ConnectCryptoException(
        'HUB_ID_MISMATCH',
        'Credentials hubId mismatch',
      );
    }

    _setInfo(
      ConnectClientInfo(hubId: credentials.hubId, deviceId: identity.deviceId),
    );
    await _openSocket(wsUri, isReconnect: false);
  }

  Future<void> _openSocket(Uri wsUri, {required bool isReconnect}) async {
    await _closeSocketOnly();
    _outboundSeq = 0;
    _lastError = null;
    _welcomeCompleter = Completer<void>();
    _setStatus(
      isReconnect
          ? ConnectConnectionStatus.reconnecting
          : ConnectConnectionStatus.connecting,
    );

    try {
      final socket =
          await WebSocket.connect(wsUri.toString()).timeout(connectTimeout);
      if (_disposed || _manualDisconnect) {
        await socket.close();
        return;
      }
      _socket = socket;
      _socketSub = socket.listen(
        (dynamic data) {
          _inboundQueue = _inboundQueue
              .then((_) => _onRawFrame(data))
              .catchError((Object _) {});
        },
        onError: (Object _) => _onSocketDropped('WebSocket stream error'),
        onDone: () => _onSocketDropped('Disconnected from relay'),
        cancelOnError: true,
      );
    } catch (_) {
      _lastError = 'Could not connect to Pawse Connect relay';
      if (isReconnect && autoReconnect && !_manualDisconnect && !_disposed) {
        _scheduleReconnect();
      } else {
        _setStatus(ConnectConnectionStatus.error);
        if (!_welcomeCompleter.isCompleted) {
          _welcomeCompleter.completeError(StateError(_lastError!));
        }
        rethrow;
      }
    }
  }

  void _onSocketDropped(String reason) {
    _stopPingTimers();
    _socketSub = null;
    _socket = null;
    if (_disposed || _manualDisconnect) return;
    _lastError = reason;
    if (autoReconnect && _credentials != null) {
      _setStatus(ConnectConnectionStatus.reconnecting);
      _scheduleReconnect();
    } else {
      _setStatus(ConnectConnectionStatus.disconnected);
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _manualDisconnect || _credentials == null) return;
    _reconnectTimer?.cancel();
    final delay = computeBackoffDelay(
      _reconnectAttempt++,
      jitterFactor: _random.nextDouble(),
    );
    _reconnectTimer = Timer(delay, () {
      final creds = _credentials;
      if (_disposed || _manualDisconnect || creds == null) return;
      final uri = buildWebSocketUri(creds.relayOrigin, creds.hubId);
      if (uri != null) unawaited(_openSocket(uri, isReconnect: true));
    });
  }

  Future<void> _onRawFrame(dynamic data) async {
    if (_disposed || data is! String) return;
    Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final msg = Map<String, dynamic>.from(decoded);
    final type = msg['type'];
    if (type is! String) return;

    switch (type) {
      case 'CHALLENGE':
        await _handleChallenge(msg);
      case 'WELCOME':
        await _handleWelcome(msg);
      case 'PONG':
        _handlePong(msg);
      case 'PRESENCE':
        _handlePresence(msg);
      case 'TRANSFER_GRANTED':
        await _handleTransferGranted(msg);
      case 'ERROR':
        _handleError(msg);
      case 'STATE_SNAPSHOT':
      case 'STATE_TICK':
      case 'COMMAND':
      case 'COMMAND_ACK':
      case 'SYNC_REQUEST':
      case 'SYNC_DELTA':
        await _handlePeerEnvelope(msg);
    }
  }

  Future<void> _handleChallenge(Map<String, dynamic> msg) async {
    final creds = _credentials;
    final id = _identity;
    final hubKeys = _hubKeys;
    final devInfo = _deviceInfo;
    final nonce = msg['nonce'];
    if (creds == null ||
        id == null ||
        hubKeys == null ||
        devInfo == null ||
        nonce is! String ||
        nonce.isEmpty) {
      return;
    }

    final serverMs =
        msg['serverMs'] is num ? (msg['serverMs'] as num).toInt() : null;
    if (serverMs != null && !_info.clockSynced) {
      _setInfo(_info.copyWith(clockOffsetMs: serverMs - clockMs()));
    }

    final frame = await ConnectEnvelopeCodec.buildHelloFrame(
      id: _uuid.v4(),
      credentials: creds,
      identity: id,
      hubKeys: hubKeys,
      deviceInfo: devInfo,
      nonce: nonce,
      ts: estimatedServerMs,
    );
    _sendRaw(frame);
  }

  Future<void> _handleWelcome(Map<String, dynamic> msg) async {
    final sessionId = msg['sessionId'];
    if (sessionId is! String || sessionId.isEmpty) return;
    final epoch = msg['epoch'] is num ? (msg['epoch'] as num).toInt() : 0;
    final activeDeviceId = msg['activeDeviceId'] is String
        ? msg['activeDeviceId'] as String
        : null;
    final leaseMs = msg['leaseExpiresAtMs'] is num
        ? (msg['leaseExpiresAtMs'] as num).toInt()
        : null;
    final peers = ConnectTransportUtils.parsePeers(msg['peers']);

    _outboundSeq = 0;
    _reconnectAttempt = 0;
    _setInfo(
      _info.copyWith(
        sessionId: sessionId,
        epoch: epoch,
        activeDeviceId: activeDeviceId,
        clearActiveDevice: activeDeviceId == null,
        leaseExpiresAtMs: leaseMs,
        clearLease: leaseMs == null,
        peers: peers,
      ),
    );
    _setStatus(ConnectConnectionStatus.connected);
    if (!_welcomeCompleter.isCompleted) _welcomeCompleter.complete();

    _presenceController.add(
      ConnectPresenceUpdate(
        epoch: epoch,
        activeDeviceId: activeDeviceId,
        leaseExpiresAtMs: leaseMs,
        peers: peers,
      ),
    );

    final latestEnv = msg['latestSnapshotEnvelope'];
    if (latestEnv is Map) {
      final opened = await _openPeerEnvelope(
        Map<String, dynamic>.from(latestEnv),
        skipReplayCheck: true,
      );
      if (opened != null) {
        final snap = ConnectStateSnapshot.tryParse(opened);
        if (snap != null) _snapshotController.add(snap);
      }
    }
    _startClockSync();
  }

  void _startClockSync() {
    _stopPingTimers();
    _clockSamples.clear();
    _initialPingsSent = 0;
    _initialPongsReceived = 0;
    if (initialPingCount > 0) {
      _sendPing();
      if (initialPingCount > 1) {
        _initialPingTimer = Timer.periodic(initialPingInterval, (timer) {
          if (_initialPingsSent >= initialPingCount || _socket == null) {
            timer.cancel();
            return;
          }
          _sendPing();
          if (_initialPingsSent >= initialPingCount) timer.cancel();
        });
      }
    }
    _periodicPingTimer = Timer.periodic(periodicPingInterval, (_) {
      if (_socket != null) _sendPing();
    });
  }

  void _stopPingTimers() {
    _initialPingTimer?.cancel();
    _initialPingTimer = null;
    _periodicPingTimer?.cancel();
    _periodicPingTimer = null;
  }

  void _sendPing() {
    _initialPingsSent++;
    _pingSeq++;
    _sendRaw(<String, dynamic>{
      'v': ConnectCrypto.protocolVersion,
      'type': 'PING',
      'seq': _pingSeq,
      't1': clockMs(),
    });
  }

  void _handlePong(Map<String, dynamic> msg) {
    final t1 = msg['t1'] is num ? (msg['t1'] as num).toInt() : null;
    final t2 = msg['t2'] is num ? (msg['t2'] as num).toInt() : null;
    final t3 = msg['t3'] is num ? (msg['t3'] as num).toInt() : null;
    if (t1 == null || t2 == null || t3 == null) return;
    _clockSamples.add(
      ConnectClockSample(
        t1ClientSentMs: t1,
        t2ServerRecvMs: t2,
        t3ServerSendMs: t3,
        t4ClientRecvMs: clockMs(),
      ),
    );
    if (_clockSamples.length > 20) {
      _clockSamples.removeRange(0, _clockSamples.length - 20);
    }
    _initialPongsReceived++;
    final offset = _initialPongsReceived <= initialPingCount
        ? ConnectClockSample.selectMinRttOffsetMs(_clockSamples)
        : ConnectClockSample.selectSlidingMedianOffsetMs(_clockSamples);
    if (offset != null) {
      _setInfo(_info.copyWith(clockOffsetMs: offset, clockSynced: true));
    }
  }

  void _handlePresence(Map<String, dynamic> msg) {
    final epoch =
        msg['epoch'] is num ? (msg['epoch'] as num).toInt() : _info.epoch;
    final activeId = msg['activeDeviceId'] is String
        ? msg['activeDeviceId'] as String
        : null;
    final leaseMs = msg['leaseExpiresAtMs'] is num
        ? (msg['leaseExpiresAtMs'] as num).toInt()
        : null;
    final peers = ConnectTransportUtils.parsePeers(msg['peers']);
    _setInfo(
      _info.copyWith(
        epoch: epoch,
        activeDeviceId: activeId,
        clearActiveDevice: activeId == null,
        leaseExpiresAtMs: leaseMs,
        clearLease: leaseMs == null,
        peers: peers,
      ),
    );
    _presenceController.add(
      ConnectPresenceUpdate(
        epoch: epoch,
        activeDeviceId: activeId,
        leaseExpiresAtMs: leaseMs,
        peers: peers,
      ),
    );
  }

  Future<void> _handleTransferGranted(Map<String, dynamic> msg) async {
    final transferId =
        msg['transferId'] is String ? msg['transferId'] as String : '';
    final newActiveId = msg['newActiveDeviceId'] is String
        ? msg['newActiveDeviceId'] as String
        : '';
    if (newActiveId.isEmpty) return;
    final prevActiveId = msg['previousActiveDeviceId'] is String
        ? msg['previousActiveDeviceId'] as String
        : null;
    final epoch =
        msg['epoch'] is num ? (msg['epoch'] as num).toInt() : _info.epoch;
    final serverMs = msg['serverMs'] is num
        ? (msg['serverMs'] as num).toInt()
        : estimatedServerMs;

    _setInfo(
      _info.copyWith(epoch: epoch, activeDeviceId: newActiveId, clearLease: true),
    );

    ConnectStateSnapshot? carriedSnapshot;
    ConnectLanStreamDescriptor? lanStream;
    var resumePolicy = ConnectResumePolicy.preserveState;
    var localPolicy = ConnectLocalTrackPolicy.reject;

    if (msg['transferEnvelope'] is Map) {
      final decoded = await _openPeerEnvelope(
        Map<String, dynamic>.from(msg['transferEnvelope'] as Map),
        skipReplayCheck: true,
      );
      final transfer =
          decoded != null ? ConnectTransferPayload.tryParse(decoded) : null;
      if (transfer != null) {
        resumePolicy = transfer.resumePolicy;
        localPolicy = transfer.localTrackPolicy;
        carriedSnapshot = transfer.handoffSnapshot;
        lanStream = transfer.lanStream;
      }
    }

    if (carriedSnapshot == null && msg['carriedSnapshotEnvelope'] is Map) {
      final decodedSnap = await _openPeerEnvelope(
        Map<String, dynamic>.from(msg['carriedSnapshotEnvelope'] as Map),
        skipReplayCheck: true,
      );
      if (decodedSnap != null) {
        carriedSnapshot = ConnectStateSnapshot.tryParse(decodedSnap);
      }
    }
    lanStream ??= carriedSnapshot?.lanStream;

    _transferGrantedController.add(
      ConnectTransferGranted(
        transferId: transferId,
        previousActiveDeviceId: prevActiveId,
        newActiveDeviceId: newActiveId,
        epoch: epoch,
        serverMs: serverMs,
        resumePolicy: resumePolicy,
        localTrackPolicy: localPolicy,
        carriedSnapshot: carriedSnapshot,
        lanStream: lanStream,
      ),
    );
  }

  void _handleError(Map<String, dynamic> msg) {
    final err = ConnectErrorFrame.tryParse(msg);
    if (err == null) return;
    _lastError = err.message;
    if (err.currentEpoch != null) {
      _setInfo(
        _info.copyWith(
          epoch: err.currentEpoch,
          activeDeviceId: err.activeDeviceId,
          clearActiveDevice: err.activeDeviceId == null,
        ),
      );
    }
    _errorController.add(err);
  }

  Future<void> _handlePeerEnvelope(Map<String, dynamic> msg) async {
    final type = msg['type'] as String;
    final from = msg['from'] is String ? msg['from'] as String : null;
    final body = await _openPeerEnvelope(msg, skipReplayCheck: false);
    if (body == null) return;

    switch (type) {
      case 'STATE_SNAPSHOT':
      case 'STATE_TICK':
        final snap = ConnectStateSnapshot.tryParse(body);
        if (snap != null) _snapshotController.add(snap);
      case 'COMMAND':
        final cmd = ConnectCommand.tryParse(body, fromDeviceId: from);
        if (cmd != null && _replayGuard.recordCmdIdIfNew(cmd.cmdId, clockMs())) {
          _commandController.add(cmd);
        }
      case 'COMMAND_ACK':
        final syncType = body['pawseSyncType'];
        if (syncType == ConnectSyncRequest.wireType) {
          final req = ConnectSyncRequest.tryParse(body, fromDeviceId: from);
          if (req != null) _syncRequestController.add(req);
        } else if (syncType == ConnectSyncDelta.wireType) {
          final delta = ConnectSyncDelta.tryParse(body, fromDeviceId: from);
          if (delta != null) _syncDeltaController.add(delta);
        } else {
          final ack = ConnectCommandAck.tryParse(body);
          if (ack != null) _commandAckController.add(ack);
        }
      case 'SYNC_REQUEST':
        final req = ConnectSyncRequest.tryParse(body, fromDeviceId: from);
        if (req != null) _syncRequestController.add(req);
      case 'SYNC_DELTA':
        final delta = ConnectSyncDelta.tryParse(body, fromDeviceId: from);
        if (delta != null) _syncDeltaController.add(delta);
    }
  }

  Future<Map<String, dynamic>?> _openPeerEnvelope(
    Map<String, dynamic> msg, {
    required bool skipReplayCheck,
  }) async {
    final creds = _credentials;
    if (creds == null) return null;
    final result = await ConnectEnvelopeCodec.openFrame(
      credentials: creds,
      replayGuard: _replayGuard,
      msg: msg,
      skipReplayCheck: skipReplayCheck,
    );
    if (result.error != null) _errorController.add(result.error!);
    return result.body;
  }

  Future<bool> _sendSealedEnvelope({
    required String type,
    required Map<String, dynamic> bodyPayload,
    String? id,
    String? to,
    int? epochOverride,
    Map<String, dynamic>? extraTopLevel,
  }) {
    final completer = Completer<bool>();
    _outboundQueue = _outboundQueue.then((_) async {
      try {
        final creds = _credentials;
        final identity = _identity;
        final sessionId = _info.sessionId;
        if (_socket == null ||
            _socket!.readyState != WebSocket.open ||
            creds == null ||
            identity == null ||
            sessionId == null ||
            sessionId.isEmpty) {
          completer.complete(false);
          return;
        }
        final frame = await ConnectEnvelopeCodec.sealFrame(
          credentials: creds,
          identity: identity,
          sessionId: sessionId,
          type: type,
          msgId: id ?? _uuid.v4(),
          epoch: epochOverride ?? _info.epoch,
          seq: ++_outboundSeq,
          ts: estimatedServerMs,
          bodyPayload: bodyPayload,
          to: to,
          extraTopLevel: extraTopLevel,
        );
        completer.complete(_sendRaw(frame));
      } catch (_) {
        if (!completer.isCompleted) completer.complete(false);
      }
    });
    return completer.future;
  }

  Future<bool> sendStateSnapshot(ConnectStateSnapshot snapshot) {
    return _sendSealedEnvelope(
      type: 'STATE_SNAPSHOT',
      bodyPayload: snapshot.toJson(),
      extraTopLevel: snapshot.queueOmitted
          ? const <String, dynamic>{'queueOmitted': true}
          : null,
    );
  }

  Future<bool> sendCommand({
    required ConnectCommandAction action,
    Map<String, dynamic> params = const <String, dynamic>{},
    String? targetDeviceId,
    String? cmdId,
  }) {
    final effectiveCmdId = cmdId ?? _uuid.v4();
    return _sendSealedEnvelope(
      type: 'COMMAND',
      id: effectiveCmdId,
      to: targetDeviceId ?? _info.activeDeviceId,
      bodyPayload: ConnectCommand(
        cmdId: effectiveCmdId,
        expectedEpoch: _info.epoch,
        action: action,
        params: params,
      ).toJson(),
    );
  }

  Future<bool> sendCommandAck({
    required String toDeviceId,
    required ConnectCommandAck ack,
  }) {
    return _sendSealedEnvelope(
      type: 'COMMAND_ACK',
      to: toDeviceId,
      bodyPayload: ack.toJson(),
    );
  }

  /// Sends an E2EE `SYNC_REQUEST` carried inside outer `COMMAND_ACK`
  /// (100% compatible with already-deployed Cloudflare `ConnectHub` DO).
  Future<bool> sendSyncRequest(
    ConnectSyncRequest request, {
    String? toDeviceId,
  }) {
    return _sendSealedEnvelope(
      type: 'COMMAND_ACK',
      to: toDeviceId,
      bodyPayload: request.toJson(),
    );
  }

  /// Sends an E2EE `SYNC_DELTA` chunk carried inside outer `COMMAND_ACK`
  /// (100% compatible with already-deployed Cloudflare `ConnectHub` DO).
  Future<bool> sendSyncDelta(
    ConnectSyncDelta delta, {
    String? toDeviceId,
  }) {
    return _sendSealedEnvelope(
      type: 'COMMAND_ACK',
      to: toDeviceId,
      bodyPayload: delta.toJson(),
    );
  }

  Future<bool> sendTransferTo({
    required String targetDeviceId,
    ConnectResumePolicy resumePolicy = ConnectResumePolicy.preserveState,
    ConnectLocalTrackPolicy localTrackPolicy = ConnectLocalTrackPolicy.reject,
    ConnectStateSnapshot? handoffSnapshot,
    ConnectLanStreamDescriptor? lanStream,
    int? expectedEpochOverride,
  }) {
    final transferId = _uuid.v4();
    final expectedEpoch = expectedEpochOverride ?? _info.epoch;
    return _sendSealedEnvelope(
      type: 'TRANSFER_TO',
      id: transferId,
      to: targetDeviceId,
      epochOverride: expectedEpoch,
      bodyPayload: ConnectTransferPayload(
        transferId: transferId,
        targetDeviceId: targetDeviceId,
        expectedEpoch: expectedEpoch,
        resumePolicy: resumePolicy,
        localTrackPolicy: localTrackPolicy,
        handoffSnapshot: handoffSnapshot,
        lanStream: lanStream,
      ).toJson(),
    );
  }

  Future<bool> sendRevokeHub({String reason = 'user_revoked'}) async {
    final creds = _credentials;
    final hubKeys = _hubKeys;
    if (creds == null || hubKeys == null) return false;
    final msgId = _uuid.v4();
    final ts = estimatedServerMs;
    final hubRevokeSig = await ConnectCrypto.signRevokeHub(
      hubKeyPair: hubKeys.keyPair,
      hubId: creds.hubId,
      msgId: msgId,
      ts: ts,
    );
    return _sendSealedEnvelope(
      type: 'REVOKE_HUB',
      id: msgId,
      bodyPayload: <String, dynamic>{'reason': reason},
      extraTopLevel: <String, dynamic>{'hubRevokeSig': hubRevokeSig},
    );
  }

  bool _sendRaw(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return false;
    socket.add(jsonEncode(payload));
    return true;
  }

  void _setStatus(ConnectConnectionStatus s) {
    _status = s;
    if (!_statusController.isClosed) _statusController.add(s);
  }

  void _setInfo(ConnectClientInfo next) {
    _info = next;
    if (!_infoController.isClosed) _infoController.add(next);
  }

  Future<void> _closeSocketOnly() async {
    _stopPingTimers();
    final sub = _socketSub;
    final socket = _socket;
    _socketSub = null;
    _socket = null;
    await sub?.cancel();
    try {
      await socket?.close(WebSocketStatus.normalClosure, 'bye');
    } catch (_) {}
  }

  Future<void> disconnect() async {
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocketOnly();
    if (!_disposed && _status != ConnectConnectionStatus.idle) {
      _setStatus(ConnectConnectionStatus.disconnected);
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    await _closeSocketOnly();
    if (_ownsHttpClient) _httpClient.close();
    await _statusController.close();
    await _infoController.close();
    await _presenceController.close();
    await _snapshotController.close();
    await _commandController.close();
    await _commandAckController.close();
    await _syncRequestController.close();
    await _syncDeltaController.close();
    await _transferGrantedController.close();
    await _errorController.close();
  }
}
