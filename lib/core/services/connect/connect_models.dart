import 'dart:convert';

import 'package:crypto/crypto.dart' as dart_crypto;

import '../../../models/song.dart';
import '../jam/jam_client.dart';
import 'connect_crypto.dart';
import 'connect_lan_stream.dart';

export 'connect_lan_stream.dart' show ConnectLanStreamDescriptor;

/// Lifecycle states of a [PawseConnectClient].
enum ConnectConnectionStatus {
  idle,
  connecting,
  connected,
  reconnecting,
  disconnected,
  error,
}

enum ConnectPeerRole {
  active('active'),
  standby('standby'),
  offlineGrace('offline_grace');

  const ConnectPeerRole(this.wire);
  final String wire;

  static ConnectPeerRole fromWire(Object? raw) {
    return switch (raw) {
      'active' => ConnectPeerRole.active,
      'offline_grace' => ConnectPeerRole.offlineGrace,
      _ => ConnectPeerRole.standby,
    };
  }
}

enum ConnectPlaybackState {
  playing('playing'),
  paused('paused'),
  buffering('buffering'),
  idle('idle'),
  error('error');

  const ConnectPlaybackState(this.wire);
  final String wire;

  static ConnectPlaybackState fromWire(Object? raw) {
    return switch (raw) {
      'playing' => ConnectPlaybackState.playing,
      'paused' => ConnectPlaybackState.paused,
      'buffering' => ConnectPlaybackState.buffering,
      'error' => ConnectPlaybackState.error,
      _ => ConnectPlaybackState.idle,
    };
  }
}

/// All 10 remote-control command actions in Pawse Connect v1.
enum ConnectCommandAction {
  play('PLAY'),
  pause('PAUSE'),
  seek('SEEK'),
  next('NEXT'),
  prev('PREV'),
  setVolume('SET_VOLUME'),
  setQueue('SET_QUEUE'),
  addToQueue('ADD_TO_QUEUE'),
  setRepeat('SET_REPEAT'),
  setShuffle('SET_SHUFFLE');

  const ConnectCommandAction(this.wire);
  final String wire;

  static ConnectCommandAction? fromWire(Object? raw) {
    if (raw is! String) return null;
    for (final a in values) {
      if (a.wire == raw) return a;
    }
    return null;
  }
}

enum ConnectResumePolicy {
  preserveState('preserve_state'),
  forcePlay('force_play'),
  forcePause('force_pause');

  const ConnectResumePolicy(this.wire);
  final String wire;

  static ConnectResumePolicy fromWire(Object? raw) {
    return switch (raw) {
      'force_play' => ConnectResumePolicy.forcePlay,
      'force_pause' => ConnectResumePolicy.forcePause,
      _ => ConnectResumePolicy.preserveState,
    };
  }
}

enum ConnectLocalTrackPolicy {
  reject('reject'),
  skipToNextYtm('skip_to_next_ytm'),
  matchYtmCounterpart('match_ytm_counterpart'),
  lanStream('lan_stream');

  const ConnectLocalTrackPolicy(this.wire);
  final String wire;

  static ConnectLocalTrackPolicy fromWire(Object? raw) {
    return switch (raw) {
      'skip_to_next_ytm' => ConnectLocalTrackPolicy.skipToNextYtm,
      'match_ytm_counterpart' => ConnectLocalTrackPolicy.matchYtmCounterpart,
      'lan_stream' => ConnectLocalTrackPolicy.lanStream,
      _ => ConnectLocalTrackPolicy.reject,
    };
  }
}

class ConnectCapabilities {
  const ConnectCapabilities({
    this.canPlayYtm = true,
    this.canPlayLocal = true,
    this.supportsE2ee = true,
    this.supportsVolumeControl = true,
    this.maxBitrateKbps = 256,
  });

  final bool canPlayYtm;
  final bool canPlayLocal;
  final bool supportsE2ee;
  final bool supportsVolumeControl;
  final int maxBitrateKbps;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'canPlayYtm': canPlayYtm,
        'canPlayLocal': canPlayLocal,
        'supportsE2ee': supportsE2ee,
        'supportsVolumeControl': supportsVolumeControl,
        'maxBitrateKbps': maxBitrateKbps,
      };

  static ConnectCapabilities fromJson(Object? raw) {
    if (raw is! Map) return const ConnectCapabilities();
    return ConnectCapabilities(
      canPlayYtm: raw['canPlayYtm'] != false,
      canPlayLocal: raw['canPlayLocal'] == true,
      supportsE2ee: raw['supportsE2ee'] != false,
      supportsVolumeControl: raw['supportsVolumeControl'] != false,
      maxBitrateKbps: (_asInt(raw['maxBitrateKbps']) ?? 256).clamp(32, 1024),
    );
  }
}

class ConnectDeviceInfo {
  const ConnectDeviceInfo({
    required this.name,
    required this.platform,
    required this.appVersion,
    this.headless = false,
    this.capabilities = const ConnectCapabilities(),
  });

  final String name;
  final String platform;
  final String appVersion;
  final bool headless;
  final ConnectCapabilities capabilities;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'platform': platform,
        'appVersion': appVersion,
        'headless': headless,
        'capabilities': capabilities.toJson(),
      };
}

class ConnectPeer {
  const ConnectPeer({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.role,
    required this.online,
    this.headless = false,
    this.appVersion = '0.0.0',
    this.capabilities = const ConnectCapabilities(),
    this.lastSeenMs = 0,
  });

  final String deviceId;
  final String name;
  final String platform;
  final ConnectPeerRole role;
  final bool online;
  final bool headless;
  final String appVersion;
  final ConnectCapabilities capabilities;
  final int lastSeenMs;

  static ConnectPeer? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['deviceId'];
    if (id is! String || !ConnectCrypto.isValidDeviceId(id)) return null;
    return ConnectPeer(
      deviceId: id,
      name: _cleanText(raw['name'], 'Pawse Device', 80),
      platform: _cleanText(raw['platform'], 'unknown', 32).toLowerCase(),
      role: ConnectPeerRole.fromWire(raw['role']),
      online: raw['online'] == true,
      headless: raw['headless'] == true,
      appVersion: _cleanText(raw['appVersion'], '0.0.0', 32),
      capabilities: ConnectCapabilities.fromJson(raw['capabilities']),
      lastSeenMs: _asInt(raw['lastSeenMs']) ?? 0,
    );
  }
}

/// Wire track model supporting both `ytm` (handoffable) and `local`
/// (remote-controllable, never leaking raw OS filesystem paths).
class ConnectTrack {
  const ConnectTrack({
    required this.trackId,
    required this.source,
    this.videoId,
    required this.title,
    required this.artist,
    this.album,
    this.durationMs = 0,
    this.artworkUrl,
    required this.handoffable,
    this.localFileName,
    this.localSizeBytes,
  });

  static const int maxQueueItems = 200;

  final String trackId;
  final String source; // "ytm" | "local"
  final String? videoId;
  final String title;
  final String artist;
  final String? album;
  final int durationMs;
  final String? artworkUrl;
  final bool handoffable;
  final String? localFileName;
  final int? localSizeBytes;

  bool get isYtm => source == 'ytm' && JamClient.isValidVideoId(videoId);
  bool get isLocal => source == 'local';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'trackId': trackId,
        'source': source,
        'videoId': videoId,
        'title': title,
        'artist': artist,
        if (album != null && album!.isNotEmpty) 'album': album,
        'durationMs': durationMs,
        'artworkUrl': artworkUrl,
        'handoffable': handoffable,
        if (isLocal && localFileName != null)
          'localMatchHint': <String, dynamic>{
            'fileName': localFileName,
            if (localSizeBytes != null && localSizeBytes! > 0)
              'sizeBytes': localSizeBytes,
          },
      };

  static ConnectTrack fromSong(Song song) {
    const prefix = 'ytm://';
    if (song.filePath.startsWith(prefix)) {
      final vid = song.filePath.substring(prefix.length).trim();
      if (JamClient.isValidVideoId(vid)) {
        return ConnectTrack(
          trackId: 'ytm_$vid',
          source: 'ytm',
          videoId: vid,
          title: _cleanText(song.title, 'Unknown title', 200),
          artist: _cleanText(song.artist, 'Unknown artist', 200),
          album: _cleanText(song.album, '', 200),
          durationMs: song.duration.clamp(0, JamClient.maxPosMs),
          artworkUrl: JamClient.sanitizeArtworkUrl(song.artworkPath),
          handoffable: true,
        );
      }
    }
    return ConnectTrack(
      trackId: _cleanText(song.id, 'local_track', 128),
      source: 'local',
      videoId: null,
      title: _cleanText(song.title, 'Unknown title', 200),
      artist: _cleanText(song.artist, 'Unknown artist', 200),
      album: _cleanText(song.album, '', 200),
      durationMs: song.duration.clamp(0, JamClient.maxPosMs),
      artworkUrl: null,
      handoffable: false,
      localFileName: _cleanText(song.fileName, '', 200),
      localSizeBytes: song.fileSize > 0 ? song.fileSize : null,
    );
  }

  /// Converts a `ytm` [ConnectTrack] back to a playable `ytm://<videoId>` [Song].
  Song? toYtmSong() {
    if (!isYtm || videoId == null) return null;
    final vid = videoId!;
    return Song(
      id: 'ytm_$vid',
      title: title,
      artist: artist,
      album: (album != null && album!.isNotEmpty) ? album! : 'YouTube Music',
      albumArtist: artist,
      genre: 'YouTube Music',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: durationMs,
      filePath: 'ytm://$vid',
      fileName: '$vid.webm',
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

  static ConnectTrack? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final source = raw['source'] == 'local' ? 'local' : 'ytm';
    final rawVid = raw['videoId'] ?? raw['vid'];
    if (source == 'ytm') {
      if (rawVid is! String || !JamClient.isValidVideoId(rawVid)) return null;
      return ConnectTrack(
        trackId: _cleanText(raw['trackId'], 'ytm_$rawVid', 128),
        source: 'ytm',
        videoId: rawVid,
        title: _cleanText(raw['title'], 'Unknown title', 200),
        artist: _cleanText(raw['artist'], 'Unknown artist', 200),
        album: raw['album'] is String ? _cleanText(raw['album'], '', 200) : null,
        durationMs: (_asInt(raw['durationMs'] ?? raw['durMs']) ?? 0)
            .clamp(0, JamClient.maxPosMs),
        artworkUrl: JamClient.sanitizeArtworkUrl(
          (raw['artworkUrl'] ?? raw['art']) is String
              ? (raw['artworkUrl'] ?? raw['art']) as String
              : null,
        ),
        handoffable: true,
      );
    }

    String? fileName;
    int? sizeBytes;
    final hint = raw['localMatchHint'];
    if (hint is Map) {
      if (hint['fileName'] is String) {
        fileName = _cleanText(hint['fileName'], '', 200);
      }
      sizeBytes = _asInt(hint['sizeBytes']);
    }
    return ConnectTrack(
      trackId: _cleanText(raw['trackId'], 'local_track', 128),
      source: 'local',
      videoId: null,
      title: _cleanText(raw['title'], 'Unknown title', 200),
      artist: _cleanText(raw['artist'], 'Unknown artist', 200),
      album: raw['album'] is String ? _cleanText(raw['album'], '', 200) : null,
      durationMs: (_asInt(raw['durationMs']) ?? 0).clamp(0, JamClient.maxPosMs),
      artworkUrl: null,
      handoffable: false,
      localFileName: fileName,
      localSizeBytes: sizeBytes,
    );
  }
}

class ConnectStateSnapshot {
  const ConnectStateSnapshot({
    required this.revision,
    required this.activeDeviceId,
    required this.playbackState,
    required this.positionMs,
    required this.capturedServerMs,
    this.playbackRate = 1.0,
    this.volume = 1.0,
    this.muted = false,
    this.repeatMode = 'off',
    this.shuffleMode = 'off',
    this.currentIndex = 0,
    required this.queueHash,
    this.queueOmitted = false,
    this.queueTotalCount,
    this.queueWindowOffset = 0,
    this.currentTrack,
    this.queue = const <ConnectTrack>[],
    this.lanStream,
  });

  final int revision;
  final String activeDeviceId;
  final ConnectPlaybackState playbackState;
  final int positionMs;
  final int capturedServerMs;
  final double playbackRate;
  final double volume;
  final bool muted;
  final String repeatMode; // "off" | "all" | "one"
  final String shuffleMode; // "off" | "on"
  final int currentIndex;
  final String queueHash;
  final bool queueOmitted;
  final int? queueTotalCount;
  final int queueWindowOffset;
  final ConnectTrack? currentTrack;
  final List<ConnectTrack> queue;
  final ConnectLanStreamDescriptor? lanStream;

  static String computeQueueHash(List<ConnectTrack> queue) {
    final key = queue
        .map((t) => '${t.source}:${t.videoId ?? t.trackId}')
        .join(',');
    return 'sha256:${dart_crypto.sha256.convert(utf8.encode(key))}';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'revision': revision,
        'activeDeviceId': activeDeviceId,
        'playbackState': playbackState.wire,
        'positionMs': positionMs,
        'capturedServerMs': capturedServerMs,
        'playbackRate': playbackRate,
        'volume': volume,
        'muted': muted,
        'repeatMode': repeatMode,
        'shuffleMode': shuffleMode,
        'currentIndex': currentIndex,
        'queueHash': queueHash,
        'queueOmitted': queueOmitted,
        'queueTotalCount': ?queueTotalCount,
        if (queueWindowOffset > 0) 'queueWindowOffset': queueWindowOffset,
        'currentTrack': currentTrack?.toJson(),
        if (!queueOmitted)
          'queue': queue
              .take(ConnectTrack.maxQueueItems)
              .map((t) => t.toJson())
              .toList(growable: false),
        if (lanStream != null) 'lanStream': lanStream!.toJson(),
      };

  static ConnectStateSnapshot? tryParse(Map<String, dynamic> raw) {
    final activeId = raw['activeDeviceId'];
    if (activeId is! String || !ConnectCrypto.isValidDeviceId(activeId)) {
      return null;
    }
    final queueOmitted = raw['queueOmitted'] == true;
    final parsedQueue = <ConnectTrack>[];
    if (!queueOmitted && raw['queue'] is List) {
      for (final item in (raw['queue'] as List).take(ConnectTrack.maxQueueItems)) {
        final t = ConnectTrack.tryParse(item);
        if (t != null) parsedQueue.add(t);
      }
    }
    final currentTrack = ConnectTrack.tryParse(raw['currentTrack']);
    final rateRaw = raw['playbackRate'];
    final rate = (rateRaw is num && rateRaw.isFinite)
        ? rateRaw.toDouble().clamp(0.25, 3.0)
        : 1.0;
    final volRaw = raw['volume'];
    final vol = (volRaw is num && volRaw.isFinite)
        ? volRaw.toDouble().clamp(0.0, 1.0)
        : 1.0;
    final repeat = switch (raw['repeatMode']) {
      'all' => 'all',
      'one' => 'one',
      _ => 'off',
    };
    final shuffle = raw['shuffleMode'] == 'on' ? 'on' : 'off';

    return ConnectStateSnapshot(
      revision: (_asInt(raw['revision']) ?? 0).clamp(0, 1 << 30),
      activeDeviceId: activeId,
      playbackState: ConnectPlaybackState.fromWire(raw['playbackState']),
      positionMs: (_asInt(raw['positionMs']) ?? 0).clamp(0, JamClient.maxPosMs),
      capturedServerMs: _asInt(raw['capturedServerMs']) ?? 0,
      playbackRate: rate,
      volume: vol,
      muted: raw['muted'] == true,
      repeatMode: repeat,
      shuffleMode: shuffle,
      currentIndex: (_asInt(raw['currentIndex']) ?? 0).clamp(0, 100000),
      queueHash: _cleanText(raw['queueHash'], '', 96),
      queueOmitted: queueOmitted,
      queueTotalCount: _asInt(raw['queueTotalCount']),
      queueWindowOffset: (_asInt(raw['queueWindowOffset']) ?? 0).clamp(0, 100000),
      currentTrack: currentTrack,
      queue: List<ConnectTrack>.unmodifiable(parsedQueue),
      lanStream: ConnectLanStreamDescriptor.tryParse(raw['lanStream']),
    );
  }
}

class ConnectCommand {
  const ConnectCommand({
    required this.cmdId,
    required this.expectedEpoch,
    required this.action,
    this.params = const <String, dynamic>{},
    this.fromDeviceId,
  });

  final String cmdId;
  final int expectedEpoch;
  final ConnectCommandAction action;
  final Map<String, dynamic> params;
  final String? fromDeviceId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cmdId': cmdId,
        'expectedEpoch': expectedEpoch,
        'action': action.wire,
        'params': params,
      };

  static ConnectCommand? tryParse(
    Map<String, dynamic> raw, {
    String? fromDeviceId,
  }) {
    final cmdId = raw['cmdId'];
    final epoch = _asInt(raw['expectedEpoch']);
    final action = ConnectCommandAction.fromWire(raw['action']);
    if (cmdId is! String || cmdId.trim().isEmpty || epoch == null || action == null) {
      return null;
    }
    final paramsRaw = raw['params'];
    final params = paramsRaw is Map
        ? Map<String, dynamic>.from(paramsRaw)
        : const <String, dynamic>{};
    return ConnectCommand(
      cmdId: cmdId.trim(),
      expectedEpoch: epoch,
      action: action,
      params: params,
      fromDeviceId: fromDeviceId,
    );
  }
}

class ConnectCommandAck {
  const ConnectCommandAck({
    required this.cmdId,
    required this.status,
    this.reasonCode,
    required this.appliedEpoch,
    required this.appliedRevision,
  });

  final String cmdId;
  final String status; // "applied" | "rejected" | "partial"
  final String? reasonCode;
  final int appliedEpoch;
  final int appliedRevision;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cmdId': cmdId,
        'status': status,
        'reasonCode': reasonCode,
        'appliedEpoch': appliedEpoch,
        'appliedRevision': appliedRevision,
      };

  static ConnectCommandAck? tryParse(Map<String, dynamic> raw) {
    final cmdId = raw['cmdId'];
    final status = raw['status'];
    if (cmdId is! String || status is! String) return null;
    return ConnectCommandAck(
      cmdId: cmdId,
      status: status,
      reasonCode: raw['reasonCode'] is String ? raw['reasonCode'] as String : null,
      appliedEpoch: _asInt(raw['appliedEpoch']) ?? 0,
      appliedRevision: _asInt(raw['appliedRevision']) ?? 0,
    );
  }
}

class ConnectTransferPayload {
  const ConnectTransferPayload({
    required this.transferId,
    required this.targetDeviceId,
    required this.expectedEpoch,
    this.resumePolicy = ConnectResumePolicy.preserveState,
    this.localTrackPolicy = ConnectLocalTrackPolicy.reject,
    this.handoffSnapshot,
    this.lanStream,
  });

  final String transferId;
  final String targetDeviceId;
  final int expectedEpoch;
  final ConnectResumePolicy resumePolicy;
  final ConnectLocalTrackPolicy localTrackPolicy;
  final ConnectStateSnapshot? handoffSnapshot;
  final ConnectLanStreamDescriptor? lanStream;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'transferId': transferId,
        'targetDeviceId': targetDeviceId,
        'expectedEpoch': expectedEpoch,
        'resumePolicy': resumePolicy.wire,
        'localTrackPolicy': localTrackPolicy.wire,
        if (handoffSnapshot != null)
          'handoffSnapshot': handoffSnapshot!.toJson(),
        if (lanStream != null) 'lanStream': lanStream!.toJson(),
      };

  static ConnectTransferPayload? tryParse(Map<String, dynamic> raw) {
    final transferId = raw['transferId'];
    final targetId = raw['targetDeviceId'];
    final expectedEpoch = _asInt(raw['expectedEpoch']);
    if (transferId is! String ||
        targetId is! String ||
        expectedEpoch == null) {
      return null;
    }
    ConnectStateSnapshot? snapshot;
    if (raw['handoffSnapshot'] is Map) {
      snapshot = ConnectStateSnapshot.tryParse(
        Map<String, dynamic>.from(raw['handoffSnapshot'] as Map),
      );
    }
    return ConnectTransferPayload(
      transferId: transferId,
      targetDeviceId: targetId,
      expectedEpoch: expectedEpoch,
      resumePolicy: ConnectResumePolicy.fromWire(raw['resumePolicy']),
      localTrackPolicy: ConnectLocalTrackPolicy.fromWire(raw['localTrackPolicy']),
      handoffSnapshot: snapshot,
      lanStream: ConnectLanStreamDescriptor.tryParse(raw['lanStream']),
    );
  }
}

class ConnectTransferGranted {
  const ConnectTransferGranted({
    required this.transferId,
    required this.previousActiveDeviceId,
    required this.newActiveDeviceId,
    required this.epoch,
    required this.serverMs,
    this.resumePolicy = ConnectResumePolicy.preserveState,
    this.localTrackPolicy = ConnectLocalTrackPolicy.reject,
    this.carriedSnapshot,
    this.lanStream,
  });

  final String transferId;
  final String? previousActiveDeviceId;
  final String newActiveDeviceId;
  final int epoch;
  final int serverMs;
  final ConnectResumePolicy resumePolicy;
  final ConnectLocalTrackPolicy localTrackPolicy;
  final ConnectStateSnapshot? carriedSnapshot;
  final ConnectLanStreamDescriptor? lanStream;
}

class ConnectErrorFrame {
  const ConnectErrorFrame({
    required this.code,
    required this.message,
    this.refId,
    this.retryable = false,
    this.retryAfterMs = 0,
    this.currentEpoch,
    this.activeDeviceId,
  });

  final String code;
  final String message;
  final String? refId;
  final bool retryable;
  final int retryAfterMs;
  final int? currentEpoch;
  final String? activeDeviceId;

  static ConnectErrorFrame? tryParse(Map<String, dynamic> raw) {
    final code = raw['code'];
    if (code is! String || code.isEmpty) return null;
    return ConnectErrorFrame(
      code: code,
      message: _cleanText(raw['message'], code, 200),
      refId: raw['refId'] is String ? raw['refId'] as String : null,
      retryable: raw['retryable'] == true,
      retryAfterMs: (_asInt(raw['retryAfterMs']) ?? 0).clamp(0, 60000),
      currentEpoch: _asInt(raw['currentEpoch']),
      activeDeviceId:
          raw['activeDeviceId'] is String ? raw['activeDeviceId'] as String : null,
    );
  }
}

/// NTP 4-timestamp clock offset sample (`t1`, `t2`, `t3`, `t4`).
class ConnectClockSample {
  const ConnectClockSample({
    required this.t1ClientSentMs,
    required this.t2ServerRecvMs,
    required this.t3ServerSendMs,
    required this.t4ClientRecvMs,
  });

  final int t1ClientSentMs;
  final int t2ServerRecvMs;
  final int t3ServerSendMs;
  final int t4ClientRecvMs;

  int get rttMs =>
      (t4ClientRecvMs - t1ClientSentMs) - (t3ServerSendMs - t2ServerRecvMs);

  /// Add to client epoch ms to estimate server epoch ms.
  int get clockOffsetMs =>
      ((t2ServerRecvMs - t1ClientSentMs) + (t3ServerSendMs - t4ClientRecvMs)) ~/
      2;

  /// Picks min-RTT offset from an initial burst (least network jitter).
  static int? selectMinRttOffsetMs(List<ConnectClockSample> samples) {
    ConnectClockSample? best;
    for (final s in samples) {
      if (s.rttMs < 0) continue;
      if (best == null || s.rttMs < best.rttMs) best = s;
    }
    return best?.clockOffsetMs;
  }

  /// Sliding median offset over the last [windowSize] valid samples.
  static int? selectSlidingMedianOffsetMs(
    List<ConnectClockSample> samples, {
    int windowSize = 5,
  }) {
    final valid = samples.where((s) => s.rttMs >= 0).toList(growable: false);
    if (valid.isEmpty) return null;
    final start = valid.length > windowSize ? valid.length - windowSize : 0;
    final offsets = valid
        .sublist(start)
        .map((s) => s.clockOffsetMs)
        .toList(growable: false)
      ..sort();
    return offsets[offsets.length ~/ 2];
  }
}

class ConnectPresenceUpdate {
  const ConnectPresenceUpdate({
    required this.epoch,
    required this.activeDeviceId,
    required this.leaseExpiresAtMs,
    required this.peers,
  });

  final int epoch;
  final String? activeDeviceId;
  final int? leaseExpiresAtMs;
  final List<ConnectPeer> peers;
}

String _cleanText(Object? v, String fallback, int maxLen) {
  if (v is! String) return fallback;
  final t = v.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').trim();
  if (t.isEmpty) return fallback;
  return t.length > maxLen ? t.substring(0, maxLen) : t;
}

int? _asInt(Object? v) {
  if (v is int) return v;
  if (v is num && v.isFinite) return v.toInt();
  return null;
}
