import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../core/constants/app_constants.dart';
import '../core/services/audio/audio_player_service.dart';
import '../core/services/connect/connect_crypto.dart';
import '../core/services/connect/connect_deep_link_service.dart';
import '../core/services/connect/connect_key_store.dart';
import '../core/services/connect/connect_lan_stream.dart';
import '../core/services/connect/connect_models.dart';
import '../core/services/connect/connect_playback_executor.dart';
import '../core/services/connect/connect_sync_engine.dart';
import '../core/services/connect/pawse_connect_client.dart';
import '../core/services/youtube/youtube_backend.dart';
import '../models/song.dart';
import '../repositories/settings_repository.dart';
import 'database_provider.dart';
import 'library_provider.dart';
import 'player_provider.dart';

/// Injectable secure keystore provider (override with [InMemoryYouTubeSecureStorage] in tests).
final connectKeyStoreProvider = Provider<ConnectKeyStore>(
  (ref) => ConnectKeyStore(),
);

/// Injectable [PawseConnectClient] factory (override in tests).
final connectClientFactoryProvider = Provider<PawseConnectClient Function()>(
  (ref) => () => PawseConnectClient(),
);

/// Injectable deep-link service provider (`com.example.paws_music/deep_link`).
final connectDeepLinkServiceProvider = Provider<ConnectDeepLinkService>((ref) {
  final service = ConnectDeepLinkService();
  ref.onDispose(() => unawaited(service.dispose()));
  return service;
});

/// Injectable local `127.0.0.1` LAN Direct Stream proxy provider.
final connectLanStreamProxyProvider = Provider<ConnectLanStreamProxy>((ref) {
  final proxy = ConnectLanStreamProxy();
  ref.onDispose(() => unawaited(proxy.dispose()));
  return proxy;
});

/// Injectable Android `NsdManager` mDNS discovery bridge provider.
final connectMdnsBridgeProvider = Provider<ConnectMdnsBridge>((ref) {
  final bridge = ConnectMdnsBridge();
  ref.onDispose(() => unawaited(bridge.dispose()));
  return bridge;
});

/// Injectable E2EE incremental Delta Sync engine backed by SQLite v4 + SharedPreferences.
final connectSyncEngineProvider = Provider<ConnectSyncEngine>((ref) {
  return ConnectSyncEngine(database: ref.watch(appDatabaseProvider));
});

/// Injectable YTM counterpart lookup for `localTrackPolicy == match_ytm_counterpart`.
final connectCounterpartResolverProvider = Provider<ConnectCounterpartLookup>(
  (ref) => _defaultResolveYtmCounterpart,
);

Future<Song?> _defaultResolveYtmCounterpart(ConnectTrack localTrack) async {
  final query = '${localTrack.title} ${localTrack.artist}'.trim();
  if (query.isEmpty) return null;
  try {
    final results = await YouTubeBackend.instance.searchTracks(query, limit: 5);
    if (results.isEmpty) return null;
    if (localTrack.durationMs > 0) {
      for (final song in results) {
        if ((song.duration - localTrack.durationMs).abs() <= 3000) return song;
      }
    }
    return results.first;
  } catch (_) {
    return null;
  }
}

/// Immutable UI-facing state of Pawse Connect v1.
class ConnectSessionState {
  const ConnectSessionState({
    this.status = ConnectConnectionStatus.idle,
    this.hubId,
    this.deviceId,
    this.relayOrigin,
    this.e2eeEnabled = true,
    this.epoch = 0,
    this.activeDeviceId,
    this.leaseExpiresAtMs,
    this.peers = const <ConnectPeer>[],
    this.clockOffsetMs = 0,
    this.remoteSnapshot,
    this.errorCode,
    this.errorMessage,
    this.isSyncing = false,
    this.lastSyncAtMs,
    this.lanFallbackReason,
    this.isLanStreaming = false,
    this.discoveredLanPeers = const <ConnectMdnsPeer>[],
  });

  final ConnectConnectionStatus status;
  final String? hubId;
  final String? deviceId;
  final String? relayOrigin;
  final bool e2eeEnabled;
  final int epoch;
  final String? activeDeviceId;
  final int? leaseExpiresAtMs;
  final List<ConnectPeer> peers;
  final int clockOffsetMs;
  final ConnectStateSnapshot? remoteSnapshot;
  final String? errorCode;
  final String? errorMessage;
  final bool isSyncing;
  final int? lastSyncAtMs;
  final ConnectLanFallbackReason? lanFallbackReason;
  final bool isLanStreaming;
  final List<ConnectMdnsPeer> discoveredLanPeers;

  bool get isPaired => hubId != null && hubId!.isNotEmpty;
  bool get isConnected => status == ConnectConnectionStatus.connected;
  bool get isActiveConnection =>
      status == ConnectConnectionStatus.connecting ||
      status == ConnectConnectionStatus.connected ||
      status == ConnectConnectionStatus.reconnecting;
  bool get isActiveDevice =>
      deviceId != null &&
      activeDeviceId != null &&
      deviceId == activeDeviceId;

  int get onlinePeerCount => peers.where((p) => p.online).length;
  bool get hasMultipleOnlineDevices => isConnected && onlinePeerCount > 1;

  String get shortHubId {
    final id = hubId;
    if (id == null || id.length < 10) return id ?? '';
    return '${id.substring(0, 4)}…${id.substring(id.length - 4)}';
  }

  ConnectPeer? get activePeer {
    final id = activeDeviceId;
    if (id == null) return null;
    for (final p in peers) {
      if (p.deviceId == id) return p;
    }
    return null;
  }

  ConnectSessionState copyWith({
    ConnectConnectionStatus? status,
    String? hubId,
    bool clearHub = false,
    String? deviceId,
    String? relayOrigin,
    bool? e2eeEnabled,
    int? epoch,
    String? activeDeviceId,
    bool clearActiveDevice = false,
    int? leaseExpiresAtMs,
    bool clearLease = false,
    List<ConnectPeer>? peers,
    int? clockOffsetMs,
    ConnectStateSnapshot? remoteSnapshot,
    bool clearRemoteSnapshot = false,
    String? errorCode,
    String? errorMessage,
    bool clearError = false,
    bool? isSyncing,
    int? lastSyncAtMs,
    ConnectLanFallbackReason? lanFallbackReason,
    bool clearLanFallback = false,
    bool? isLanStreaming,
    List<ConnectMdnsPeer>? discoveredLanPeers,
  }) {
    return ConnectSessionState(
      status: status ?? this.status,
      hubId: clearHub ? null : (hubId ?? this.hubId),
      deviceId: deviceId ?? this.deviceId,
      relayOrigin: clearHub ? null : (relayOrigin ?? this.relayOrigin),
      e2eeEnabled: e2eeEnabled ?? this.e2eeEnabled,
      epoch: epoch ?? this.epoch,
      activeDeviceId: clearActiveDevice
          ? null
          : (activeDeviceId ?? this.activeDeviceId),
      leaseExpiresAtMs:
          clearLease ? null : (leaseExpiresAtMs ?? this.leaseExpiresAtMs),
      peers: peers ?? this.peers,
      clockOffsetMs: clockOffsetMs ?? this.clockOffsetMs,
      remoteSnapshot: clearRemoteSnapshot
          ? null
          : (remoteSnapshot ?? this.remoteSnapshot),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isSyncing: isSyncing ?? this.isSyncing,
      lastSyncAtMs: lastSyncAtMs ?? this.lastSyncAtMs,
      lanFallbackReason: clearLanFallback
          ? null
          : (lanFallbackReason ?? this.lanFallbackReason),
      isLanStreaming: isLanStreaming ?? this.isLanStreaming,
      discoveredLanPeers: discoveredLanPeers ?? this.discoveredLanPeers,
    );
  }
}

final connectProvider =
    NotifierProvider<ConnectNotifier, ConnectSessionState>(ConnectNotifier.new);

class ConnectNotifier extends Notifier<ConnectSessionState> {
  static const Duration tickInterval = Duration(seconds: 5);
  static const Duration volumeDebounceDuration = Duration(milliseconds: 100);
  static const int seekJumpThresholdMs = 1500;
  static const Duration splitBrainFadeOutDuration = Duration(milliseconds: 120);
  static const Uuid _uuid = Uuid();

  final ConnectPlaybackExecutor _executor = ConnectPlaybackExecutor();
  final ConnectSyncReassembler _syncReassembler = ConnectSyncReassembler();

  PawseConnectClient? _client;
  ConnectHubCredentials? _credentials;
  ConnectDeviceIdentity? _identity;
  ConnectLanStreamProxy? _cachedLanProxy;
  ConnectMdnsBridge? _cachedMdnsBridge;
  bool _disposed = false;

  StreamSubscription<ConnectConnectionStatus>? _statusSub;
  StreamSubscription<ConnectClientInfo>? _infoSub;
  StreamSubscription<ConnectPresenceUpdate>? _presenceSub;
  StreamSubscription<ConnectStateSnapshot>? _snapshotSub;
  StreamSubscription<ConnectCommand>? _commandSub;
  StreamSubscription<ConnectSyncRequest>? _syncReqSub;
  StreamSubscription<ConnectSyncDelta>? _syncDeltaSub;
  StreamSubscription<ConnectTransferGranted>? _transferSub;
  StreamSubscription<ConnectErrorFrame>? _errorSub;
  StreamSubscription<PlayerStateModel>? _playerSub;
  StreamSubscription<List<ConnectMdnsPeer>>? _mdnsPeersSub;

  Timer? _tickTimer;
  Timer? _volumeDebounceTimer;

  int _localEpoch = 0;
  int _snapshotRevision = 0;
  String? _lastSentTrackId;
  String _lastSentQueueHash = '';
  bool _lastSentPlaying = false;
  String _lastSentRepeat = 'off';
  String _lastSentShuffle = 'off';
  double _lastSentVolume = -1.0;
  int _lastSentPosMs = 0;
  int _lastSentAtMs = 0;
  Future<void> _commandQueue = Future<void>.value();

  @override
  ConnectSessionState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      unawaited(_teardownClient());
    });
    return const ConnectSessionState();
  }

  AudioPlayerService get _audio => ref.read(audioPlayerServiceProvider);
  ConnectKeyStore get _keyStore => ref.read(connectKeyStoreProvider);

  ConnectLanStreamProxy _ensureLanProxy() {
    final existing = _cachedLanProxy;
    if (existing != null) return existing;
    final created = ref.read(connectLanStreamProxyProvider);
    _cachedLanProxy = created;
    return created;
  }

  ConnectMdnsBridge _ensureMdnsBridge() {
    final existing = _cachedMdnsBridge;
    if (existing != null) return existing;
    final created = ref.read(connectMdnsBridgeProvider);
    _cachedMdnsBridge = created;
    return created;
  }

  ConnectSyncEngine? _tryGetSyncEngine() {
    try {
      return ref.read(connectSyncEngineProvider);
    } catch (_) {
      return null;
    }
  }

  Future<void> loadSavedHub({
    bool autoConnect = false,
    String deviceName = 'Pawse Android',
  }) async {
    final identity = await _keyStore.getOrCreateDeviceIdentity();
    final creds = await _keyStore.readHubCredentials();
    _identity = identity;
    _credentials = creds;

    if (creds == null) {
      state = state.copyWith(deviceId: identity.deviceId, clearHub: true);
      return;
    }

    state = state.copyWith(
      hubId: creds.hubId,
      deviceId: identity.deviceId,
      relayOrigin: creds.relayOrigin,
      e2eeEnabled: creds.e2eeEnabled,
      clearError: true,
    );

    if (autoConnect) {
      await reconnectSavedHub(deviceName: deviceName);
    }
  }

  Future<bool> createHub({
    String? relayOrigin,
    bool e2eeEnabled = true,
    String deviceName = 'Pawse Android',
  }) async {
    final rawRelay = relayOrigin?.trim().isNotEmpty == true
        ? relayOrigin!.trim()
        : SettingsRepository.defaultJamRelayUrl;
    final validRelay = ConnectCrypto.validateRelayOrigin(rawRelay);
    if (validRelay == null) {
      state = state.copyWith(
        status: ConnectConnectionStatus.error,
        errorCode: 'INVALID_RELAY',
        errorMessage: 'Invalid relay URL',
      );
      return false;
    }

    final identity = await _keyStore.getOrCreateDeviceIdentity();
    final kMaster = ConnectCrypto.generateMasterSecret();
    final hubKeys = await ConnectCrypto.deriveHubKeys(kMaster);
    final creds = ConnectHubCredentials(
      hubId: hubKeys.hubId,
      kMaster: kMaster,
      relayOrigin: validRelay,
      e2eeEnabled: e2eeEnabled,
      pairedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    final client = ref.read(connectClientFactoryProvider)();
    try {
      await client.registerHubOnRelay(credentials: creds);
    } catch (_) {
      await client.dispose();
      state = state.copyWith(
        status: ConnectConnectionStatus.error,
        errorCode: 'RELAY_ERROR',
        errorMessage: 'Could not register Hub on relay',
      );
      return false;
    }

    await _keyStore.saveHubCredentials(creds);
    _identity = identity;
    _credentials = creds;
    return _connectWithClient(
      client: client,
      credentials: creds,
      identity: identity,
      deviceName: deviceName,
    );
  }

  Future<bool> pairFromUri(
    String rawUri, {
    String deviceName = 'Pawse Android',
    int? nowSec,
  }) async {
    final ConnectPairingUri parsed;
    try {
      parsed = await ConnectCrypto.parsePairingUri(rawUri, nowSec: nowSec);
    } on ConnectCryptoException catch (e) {
      state = state.copyWith(
        status: ConnectConnectionStatus.error,
        errorCode: e.code,
        errorMessage: e.message,
      );
      return false;
    }

    final identity = await _keyStore.getOrCreateDeviceIdentity();
    final creds = ConnectHubCredentials(
      hubId: parsed.hubId,
      kMaster: parsed.kMaster,
      relayOrigin: parsed.relayOrigin,
      e2eeEnabled: parsed.e2eeEnabled,
      pairedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _keyStore.saveHubCredentials(creds);
    _identity = identity;
    _credentials = creds;

    final client = ref.read(connectClientFactoryProvider)();
    return _connectWithClient(
      client: client,
      credentials: creds,
      identity: identity,
      deviceName: deviceName,
    );
  }

  Future<bool> reconnectSavedHub({String deviceName = 'Pawse Android'}) async {
    final identity = _identity ?? await _keyStore.getOrCreateDeviceIdentity();
    final creds = _credentials ?? await _keyStore.readHubCredentials();
    if (creds == null) return false;
    _identity = identity;
    _credentials = creds;
    final client = ref.read(connectClientFactoryProvider)();
    return _connectWithClient(
      client: client,
      credentials: creds,
      identity: identity,
      deviceName: deviceName,
    );
  }

  Future<String?> buildPairingUri({
    Duration ttl = const Duration(minutes: 5),
    int? nowSec,
  }) async {
    final creds = _credentials ?? await _keyStore.readHubCredentials();
    if (creds == null) return null;
    final currentSec =
        nowSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    return ConnectPairingUri(
      hubId: creds.hubId,
      kMaster: creds.kMaster,
      relayOrigin: creds.relayOrigin,
      e2eeEnabled: creds.e2eeEnabled,
      expiresAtSec: currentSec + ttl.inSeconds,
    ).encode();
  }

  Future<bool> _connectWithClient({
    required PawseConnectClient client,
    required ConnectHubCredentials credentials,
    required ConnectDeviceIdentity identity,
    required String deviceName,
  }) async {
    await _teardownClient();
    _client = client;
    _localEpoch = 0;

    state = state.copyWith(
      status: ConnectConnectionStatus.connecting,
      hubId: credentials.hubId,
      deviceId: identity.deviceId,
      relayOrigin: credentials.relayOrigin,
      e2eeEnabled: credentials.e2eeEnabled,
      clearError: true,
    );

    _statusSub = client.statusStream.listen(_onStatus);
    _infoSub = client.infoStream.listen(_onInfo);
    _presenceSub = client.presenceStream.listen(_onPresence);
    _snapshotSub = client.snapshotStream.listen(_onRemoteSnapshot);
    _commandSub = client.commandStream.listen((cmd) {
      _commandQueue = _commandQueue
          .then((_) => _handleRemoteCommand(cmd))
          .catchError((Object _) {});
    });
    _syncReqSub = client.syncRequestStream.listen(
      (req) => unawaited(_handleSyncRequest(req)),
    );
    _syncDeltaSub = client.syncDeltaStream.listen(
      (delta) => unawaited(_handleSyncDelta(delta)),
    );
    _transferSub = client.transferGrantedStream.listen(
      (granted) => unawaited(_handleTransferGranted(granted)),
    );
    _errorSub = client.errorStream.listen(_onErrorFrame);
    final mdnsBridge = _ensureMdnsBridge();
    _mdnsPeersSub = mdnsBridge.peersStream.listen((lanPeers) {
      if (_disposed || !ref.mounted) return;
      state = state.copyWith(discoveredLanPeers: lanPeers);
    });

    try {
      await client.connect(
        credentials: credentials,
        identity: identity,
        deviceInfo: ConnectDeviceInfo(
          name: deviceName,
          platform: 'android',
          appVersion: AppConstants.appVersion,
          headless: false,
        ),
      );
      await client.welcomed;
    } catch (_) {
      if (identical(_client, client)) {
        state = state.copyWith(
          status: ConnectConnectionStatus.error,
          errorCode: 'CONNECT_FAILED',
          errorMessage: client.lastError ?? 'Could not connect to relay',
        );
      }
      return false;
    }

    if (!identical(_client, client)) return false;

    _playerSub = _audio.stateStream.listen(_onLocalPlayerState);
    _tickTimer = Timer.periodic(tickInterval, (_) => _sendTickIfActive());
    unawaited(mdnsBridge.startDiscoveryForHub(credentials.hubId));

    if (state.isActiveDevice) {
      unawaited(publishSnapshotNow(force: true));
    }
    return true;
  }

  /// Requests an incremental E2EE `SYNC_DELTA` from peers (or a specific peer).
  Future<bool> requestLibrarySync({
    String? peerDeviceId,
    int? sinceMs,
    List<String> wantScopes = ConnectSyncRequest.defaultScopes,
  }) async {
    final client = _client;
    final creds = _credentials;
    if (client == null || creds == null || !state.isConnected) return false;

    final engine = _tryGetSyncEngine();
    final effectiveSince = sinceMs ??
        (engine == null
            ? 0
            : await engine.metadataStore.getPeerWatermarkMs(
                creds.hubId,
                peerDeviceId ?? 'hub',
              ));
    final req = ConnectSyncRequest(
      syncId: _uuid.v4(),
      sinceMs: effectiveSince,
      wantScopes: wantScopes,
    );
    state = state.copyWith(isSyncing: true);
    final sent = await client.sendSyncRequest(req, toDeviceId: peerDeviceId);
    if (!sent) {
      state = state.copyWith(isSyncing: false);
    }
    return sent;
  }

  Future<void> _handleSyncRequest(ConnectSyncRequest req) async {
    final client = _client;
    final identity = _identity;
    final engine = _tryGetSyncEngine();
    if (client == null || identity == null || engine == null) return;
    if (engine.isApplyingRemoteDelta) return;

    final chunks = await engine.buildOutboundDeltas(
      syncId: req.syncId,
      localDeviceId: identity.deviceId,
      sinceMs: req.sinceMs,
      wantScopes: req.wantScopes,
      maxChunkBytes: req.maxChunkBytes,
      nowMs: client.estimatedServerMs,
    );
    for (final chunk in chunks) {
      await client.sendSyncDelta(chunk, toDeviceId: req.fromDeviceId);
    }
  }

  Future<void> _handleSyncDelta(ConnectSyncDelta chunk) async {
    if (_disposed || !ref.mounted) return;
    final client = _client;
    final creds = _credentials;
    final identity = _identity;
    final engine = _tryGetSyncEngine();
    if (client == null || creds == null || identity == null || engine == null) {
      return;
    }

    final merged = _syncReassembler.addChunk(chunk, nowMs: client.clockMs());
    if (merged == null) return;

    state = state.copyWith(isSyncing: true);
    try {
      final report = await engine.applyDelta(
        merged,
        hubId: creds.hubId,
        localDeviceId: identity.deviceId,
        peerDeviceId: merged.fromDeviceId,
        nowMs: client.estimatedServerMs,
      );
      if (_disposed || !ref.mounted) return;
      state = state.copyWith(
        isSyncing: false,
        lastSyncAtMs: report.newWatermarkMs > 0
            ? report.newWatermarkMs
            : client.estimatedServerMs,
      );
      _invalidateSyncedLibraryProviders();
    } catch (_) {
      if (!_disposed && ref.mounted) {
        state = state.copyWith(isSyncing: false);
      }
    }
  }

  void _invalidateSyncedLibraryProviders() {
    try {
      ref.invalidate(favoriteSongsProvider);
      ref.invalidate(favoritesCountProvider);
      ref.invalidate(playlistsProvider);
      ref.invalidate(recentlyPlayedProvider);
      ref.invalidate(continueListeningProvider);
      ref.invalidate(homeScreenDataProvider);
    } catch (_) {}
  }

  void _onStatus(ConnectConnectionStatus next) {
    if (_disposed || !ref.mounted) return;
    state = state.copyWith(
      status: next,
      clearError: next == ConnectConnectionStatus.connected,
    );
  }

  void _onInfo(ConnectClientInfo info) {
    if (_disposed || !ref.mounted) return;
    final prevEpoch = _localEpoch;
    if (info.epoch > _localEpoch) _localEpoch = info.epoch;
    if (info.epoch > prevEpoch &&
        prevEpoch > 0 &&
        info.activeDeviceId != null &&
        info.activeDeviceId != state.deviceId &&
        _audio.currentState.isPlaying) {
      unawaited(_audio.fadeOutAndPause(duration: splitBrainFadeOutDuration));
    }
    state = state.copyWith(
      epoch: info.epoch,
      activeDeviceId: info.activeDeviceId,
      clearActiveDevice: info.activeDeviceId == null,
      leaseExpiresAtMs: info.leaseExpiresAtMs,
      clearLease: info.leaseExpiresAtMs == null,
      peers: info.peers,
      clockOffsetMs: info.clockOffsetMs,
    );
  }

  void _onPresence(ConnectPresenceUpdate presence) {
    if (_disposed || !ref.mounted) return;
    final prevCount = state.onlinePeerCount;
    state = state.copyWith(
      epoch: presence.epoch,
      activeDeviceId: presence.activeDeviceId,
      clearActiveDevice: presence.activeDeviceId == null,
      leaseExpiresAtMs: presence.leaseExpiresAtMs,
      clearLease: presence.leaseExpiresAtMs == null,
      peers: presence.peers,
    );
    if (state.isActiveDevice && state.onlinePeerCount > prevCount) {
      unawaited(publishSnapshotNow(force: true));
    }
  }

  void _onRemoteSnapshot(ConnectStateSnapshot snapshot) {
    if (_disposed || !ref.mounted) return;
    if (snapshot.activeDeviceId == state.deviceId) return;
    state = state.copyWith(remoteSnapshot: snapshot);
  }

  void _onErrorFrame(ConnectErrorFrame err) {
    if (_disposed || !ref.mounted) return;
    state = state.copyWith(
      errorCode: err.code,
      errorMessage: err.message,
      epoch: err.currentEpoch ?? state.epoch,
      activeDeviceId: err.activeDeviceId ?? state.activeDeviceId,
    );
  }

  void _onLocalPlayerState(PlayerStateModel playerState) {
    if (!state.isActiveDevice || !state.isConnected) return;

    final trackId = playerState.currentSong?.id;
    final repeat = ConnectPlaybackExecutor.repeatWire(playerState.repeatMode);
    final shuffle = playerState.shuffleMode == ShuffleMode.on ? 'on' : 'off';
    final tracks = _executor.windowedTracks(
      playerState.queue,
      playerState.currentIndex,
    );
    final queueHash = ConnectStateSnapshot.computeQueueHash(tracks.items);
    final now = _client?.clockMs() ?? DateTime.now().millisecondsSinceEpoch;
    final posMs = playerState.position.inMilliseconds;

    final structuralChanged = trackId != _lastSentTrackId ||
        queueHash != _lastSentQueueHash ||
        playerState.isPlaying != _lastSentPlaying ||
        repeat != _lastSentRepeat ||
        shuffle != _lastSentShuffle;

    var seekChanged = false;
    if (!structuralChanged && _lastSentAtMs > 0) {
      final expected = _lastSentPlaying
          ? _lastSentPosMs + (now - _lastSentAtMs)
          : _lastSentPosMs;
      seekChanged = (posMs - expected).abs() > seekJumpThresholdMs;
    }

    if (structuralChanged || seekChanged) {
      _volumeDebounceTimer?.cancel();
      _volumeDebounceTimer = null;
      unawaited(publishSnapshotNow(player: playerState, force: true));
      return;
    }

    if ((playerState.volume - _lastSentVolume).abs() > 0.005) {
      _volumeDebounceTimer?.cancel();
      _volumeDebounceTimer = Timer(volumeDebounceDuration, () {
        unawaited(publishSnapshotNow(force: true));
      });
    }
  }

  Future<void> publishSnapshotNow({
    PlayerStateModel? player,
    bool force = false,
    bool queueOmitted = false,
  }) async {
    final client = _client;
    if (client == null || !state.isActiveDevice || !state.isConnected) return;
    final playerState = player ?? _audio.currentState;
    final snap = _executor.buildSnapshot(
      playerState: playerState,
      revision: ++_snapshotRevision,
      activeDeviceId: state.deviceId ?? '',
      capturedServerMs: client.estimatedServerMs,
      queueOmitted: queueOmitted,
    );
    if (!await client.sendStateSnapshot(snap)) return;
    _lastSentTrackId = playerState.currentSong?.id;
    _lastSentQueueHash = snap.queueHash;
    _lastSentPlaying = snap.playbackState == ConnectPlaybackState.playing;
    _lastSentRepeat = snap.repeatMode;
    _lastSentShuffle = snap.shuffleMode;
    _lastSentVolume = snap.volume;
    _lastSentPosMs = snap.positionMs;
    _lastSentAtMs = client.clockMs();
  }

  void _sendTickIfActive() {
    if (!state.isActiveDevice || !state.isConnected) return;
    final s = _audio.currentState;
    if (!s.isPlaying || s.currentSong == null) return;
    unawaited(publishSnapshotNow(player: s, queueOmitted: true));
  }

  Future<void> _handleRemoteCommand(ConnectCommand cmd) async {
    final client = _client;
    if (client == null) return;

    Future<void> ack(String status, {String? reasonCode}) async {
      final sender = cmd.fromDeviceId;
      if (sender == null || sender.isEmpty) return;
      await client.sendCommandAck(
        toDeviceId: sender,
        ack: ConnectCommandAck(
          cmdId: cmd.cmdId,
          status: status,
          reasonCode: reasonCode,
          appliedEpoch: state.epoch,
          appliedRevision: _snapshotRevision,
        ),
      );
    }

    if (!state.isActiveDevice || cmd.expectedEpoch != state.epoch) {
      await ack('rejected', reasonCode: 'EPOCH_STALE');
      return;
    }

    try {
      final applied = await _executor.applyCommandAction(_audio, cmd);
      if (applied) {
        await ack('applied');
        await publishSnapshotNow(force: true);
      } else {
        await ack('rejected', reasonCode: 'TRACK_UNPLAYABLE');
      }
    } catch (_) {
      await ack('rejected', reasonCode: 'EXECUTION_FAILED');
    }
  }

  Future<bool> sendRemoteCommand(
    ConnectCommandAction action, {
    Map<String, dynamic> params = const <String, dynamic>{},
  }) async {
    final client = _client;
    if (client == null || !state.isConnected) return false;
    return client.sendCommand(action: action, params: params);
  }

  Future<bool> transferPlaybackTo(
    String targetDeviceId, {
    ConnectResumePolicy resumePolicy = ConnectResumePolicy.preserveState,
    ConnectLocalTrackPolicy? localTrackPolicy,
  }) async {
    final client = _client;
    if (client == null || !state.isConnected) return false;
    final snapshot = state.isActiveDevice
        ? _executor.buildSnapshot(
            playerState: _audio.currentState,
            revision: ++_snapshotRevision,
            activeDeviceId: state.deviceId ?? '',
            capturedServerMs: client.estimatedServerMs,
            queueOmitted: false,
          )
        : state.remoteSnapshot;
    final effectivePolicy = localTrackPolicy ??
        (snapshot?.lanStream != null
            ? ConnectLocalTrackPolicy.lanStream
            : ConnectLocalTrackPolicy.reject);
    return client.sendTransferTo(
      targetDeviceId: targetDeviceId,
      resumePolicy: resumePolicy,
      localTrackPolicy: effectivePolicy,
      handoffSnapshot: snapshot,
      lanStream: snapshot?.lanStream,
    );
  }

  static String _lanErrorCode(ConnectLanFallbackReason reason) {
    return switch (reason) {
      ConnectLanFallbackReason.timeout => 'LAN_STREAM_TIMEOUT',
      ConnectLanFallbackReason.invalidUrl ||
      ConnectLanFallbackReason.expired ||
      ConnectLanFallbackReason.invalidHmac ||
      ConnectLanFallbackReason.unauthorized =>
        'LAN_STREAM_REJECTED',
      ConnectLanFallbackReason.unreachable ||
      ConnectLanFallbackReason.unavailable =>
        'LAN_STREAM_UNREACHABLE',
    };
  }

  Future<void> _handleTransferGranted(ConnectTransferGranted granted) async {
    final prevEpoch = _localEpoch;
    if (granted.epoch > _localEpoch) _localEpoch = granted.epoch;

    state = state.copyWith(
      epoch: granted.epoch,
      activeDeviceId: granted.newActiveDeviceId,
      clearLease: true,
      clearError: true,
      clearLanFallback: true,
    );

    if (granted.newActiveDeviceId != state.deviceId) {
      _cachedLanProxy?.revokeAll();
      state = state.copyWith(isLanStreaming: false);
      if (granted.epoch > prevEpoch && _audio.currentState.isPlaying) {
        await _audio.fadeOutAndPause(duration: splitBrainFadeOutDuration);
      }
      return;
    }

    final snapshot = granted.carriedSnapshot ?? state.remoteSnapshot;
    if (snapshot == null) {
      await publishSnapshotNow(force: true);
      return;
    }

    final effectiveLan = granted.lanStream ?? snapshot.lanStream;
    ConnectLanFallbackReason? fallbackReason;
    var usedLanStream = false;

    Future<Song?> resolveLanStream(
      ConnectTrack localTrack,
      ConnectLanStreamDescriptor descriptor,
    ) async {
      final creds = _credentials;
      if (creds == null || !creds.e2eeEnabled) {
        fallbackReason = ConnectLanFallbackReason.invalidHmac;
        return null;
      }
      final kMac = await ConnectCrypto.deriveMacKey(creds.kMaster, creds.hubId);
      final result = await _ensureLanProxy().probeAndRegister(
        descriptor: descriptor,
        hubId: creds.hubId,
        kMac: kMac,
      );
      if (result.isSuccess && result.proxyUri != null) {
        usedLanStream = true;
        return ConnectLanStreamProxy.buildProxySong(
          trackId: localTrack.trackId,
          title: localTrack.title,
          artist: localTrack.artist,
          album: localTrack.album,
          durationMs: localTrack.durationMs,
          proxyUri: result.proxyUri!,
          localFileName: localTrack.localFileName,
          mimeType: result.mimeType ?? descriptor.mimeType,
          fileSizeBytes: result.contentLength ?? descriptor.fileSizeBytes,
        );
      }
      fallbackReason =
          result.fallbackReason ?? ConnectLanFallbackReason.unavailable;
      return null;
    }

    final resolved = await _executor.resolveHandoffQueue(
      snapshot: snapshot,
      policy: granted.localTrackPolicy,
      counterpartLookup: ref.read(connectCounterpartResolverProvider),
      lanStream: effectiveLan,
      lanStreamResolver: resolveLanStream,
    );
    if (resolved == null) {
      state = state.copyWith(
        isLanStreaming: false,
        lanFallbackReason: fallbackReason,
        errorCode: fallbackReason != null
            ? _lanErrorCode(fallbackReason!)
            : 'UNHANDOFFABLE_LOCAL_TRACK',
        errorMessage: fallbackReason != null
            ? 'LAN direct stream unavailable'
            : 'Local audio track cannot be transferred directly',
      );
      return;
    }

    state = state.copyWith(
      isLanStreaming: usedLanStream,
      lanFallbackReason: usedLanStream ? null : fallbackReason,
      clearLanFallback: usedLanStream || fallbackReason == null,
      errorCode: (!usedLanStream && fallbackReason != null)
          ? _lanErrorCode(fallbackReason!)
          : null,
      errorMessage: (!usedLanStream && fallbackReason != null)
          ? 'LAN direct stream unavailable'
          : null,
      clearError: usedLanStream || fallbackReason == null,
    );

    await _audio.setQueue(resolved.songs, startIndex: resolved.startIndex);

    final client = _client;
    final nowServerMs =
        client?.estimatedServerMs ?? DateTime.now().millisecondsSinceEpoch;
    final shouldAdvance =
        snapshot.playbackState == ConnectPlaybackState.playing &&
            snapshot.capturedServerMs > 0;
    final elapsedMs = shouldAdvance
        ? math.max(0, nowServerMs - snapshot.capturedServerMs)
        : 0;
    final targetPosMs = snapshot.positionMs + elapsedMs;
    if (targetPosMs > 0) {
      await _audio.seek(Duration(milliseconds: targetPosMs));
    }

    final shouldPlay = switch (granted.resumePolicy) {
      ConnectResumePolicy.forcePlay => true,
      ConnectResumePolicy.forcePause => false,
      ConnectResumePolicy.preserveState =>
        snapshot.playbackState == ConnectPlaybackState.playing,
    };
    if (shouldPlay) {
      await _audio.play();
    } else {
      await _audio.pause();
    }
    await publishSnapshotNow(force: true);
  }

  Future<void> disconnect() async {
    await _teardownClient();
    state = state.copyWith(
      status: ConnectConnectionStatus.disconnected,
      peers: const <ConnectPeer>[],
      discoveredLanPeers: const <ConnectMdnsPeer>[],
      isSyncing: false,
      isLanStreaming: false,
      clearActiveDevice: true,
      clearLease: true,
      clearRemoteSnapshot: true,
      clearLanFallback: true,
      clearError: true,
    );
  }

  Future<void> unpair() async {
    await _teardownClient();
    await _keyStore.clearHubCredentials();
    _credentials = null;
    state = ConnectSessionState(deviceId: state.deviceId);
  }

  Future<void> revokeAndUnpair() async {
    final client = _client;
    if (client != null && state.isConnected) {
      try {
        await client.sendRevokeHub();
      } catch (_) {}
    }
    await unpair();
  }

  Future<void> _teardownClient() async {
    _tickTimer?.cancel();
    _tickTimer = null;
    _volumeDebounceTimer?.cancel();
    _volumeDebounceTimer = null;
    _cachedLanProxy?.revokeAll();
    if (_cachedMdnsBridge != null) {
      unawaited(_cachedMdnsBridge!.stopDiscovery());
    }
    final subs = <StreamSubscription<dynamic>?>[
      _statusSub,
      _infoSub,
      _presenceSub,
      _snapshotSub,
      _commandSub,
      _syncReqSub,
      _syncDeltaSub,
      _transferSub,
      _errorSub,
      _playerSub,
      _mdnsPeersSub,
    ];
    _statusSub = _infoSub = _presenceSub = _snapshotSub = null;
    _commandSub = _syncReqSub = _syncDeltaSub = null;
    _transferSub = _errorSub = _playerSub = _mdnsPeersSub = null;
    for (final s in subs) {
      await s?.cancel();
    }
    final client = _client;
    _client = null;
    if (client != null) await client.dispose();
  }
}
