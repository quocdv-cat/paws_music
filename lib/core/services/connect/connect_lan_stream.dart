import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../../../models/song.dart';
import 'connect_crypto.dart';

/// E2EE-carried LAN Direct Stream descriptor matching Desktop Rust byte-for-byte.
///
/// Carried optionally inside `ConnectStateSnapshot` and `ConnectTransferPayload`.
/// Never exposes raw OS filesystem paths.
class ConnectLanStreamDescriptor {
  const ConnectLanStreamDescriptor({
    required this.lanUrl,
    required this.trackToken,
    required this.trackId,
    required this.sessionNonce,
    required this.sourceDeviceId,
    required this.expMs,
    required this.hmacToken,
    required this.mimeType,
    required this.fileSizeBytes,
  });

  final String lanUrl;
  final String trackToken;
  final String trackId;
  final String sessionNonce;
  final String sourceDeviceId;
  final int expMs;
  final String hmacToken;
  final String mimeType;
  final int fileSizeBytes;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'lanUrl': lanUrl,
        'trackToken': trackToken,
        'trackId': trackId,
        'sessionNonce': sessionNonce,
        'sourceDeviceId': sourceDeviceId,
        'expMs': expMs,
        'hmacToken': hmacToken,
        'mimeType': mimeType,
        'fileSizeBytes': fileSizeBytes,
      };

  static ConnectLanStreamDescriptor? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final lanUrl = raw['lanUrl'];
    final trackToken = raw['trackToken'];
    final trackId = raw['trackId'];
    final sessionNonce = raw['sessionNonce'];
    final sourceDeviceId = raw['sourceDeviceId'];
    final expMs = _parseInt(raw['expMs']);
    final hmacToken = raw['hmacToken'];
    final mimeType = raw['mimeType'];
    final fileSizeBytes = _parseInt(raw['fileSizeBytes']) ?? 0;

    if (lanUrl is! String ||
        trackToken is! String ||
        trackId is! String ||
        sessionNonce is! String ||
        sourceDeviceId is! String ||
        expMs == null ||
        hmacToken is! String ||
        mimeType is! String) {
      return null;
    }
    if (lanUrl.trim().isEmpty ||
        trackToken.trim().isEmpty ||
        trackId.trim().isEmpty ||
        sessionNonce.trim().isEmpty ||
        !ConnectCrypto.isValidDeviceId(sourceDeviceId) ||
        expMs <= 0 ||
        hmacToken.trim().isEmpty ||
        fileSizeBytes < 0) {
      return null;
    }
    return ConnectLanStreamDescriptor(
      lanUrl: lanUrl.trim(),
      trackToken: trackToken.trim(),
      trackId: trackId.trim(),
      sessionNonce: sessionNonce.trim(),
      sourceDeviceId: sourceDeviceId.trim(),
      expMs: expMs,
      hmacToken: hmacToken.trim(),
      mimeType: mimeType.trim().isEmpty ? 'application/octet-stream' : mimeType.trim(),
      fileSizeBytes: fileSizeBytes,
    );
  }

  /// Never leaks `hmacToken` into logs or crash dumps.
  @override
  String toString() =>
      'ConnectLanStreamDescriptor(trackId=$trackId, source=$sourceDeviceId, expMs=$expMs, <redacted>)';
}

/// Classification of why a LAN Direct Stream attempt fell back.
enum ConnectLanFallbackReason {
  invalidUrl,
  expired,
  invalidHmac,
  timeout,
  unreachable,
  unauthorized,
  unavailable,
}

/// Result of validating, probing, and registering a LAN stream on the local
/// `127.0.0.1` loopback proxy.
class ConnectLanStreamResult {
  const ConnectLanStreamResult.success({
    required this.proxyUri,
    required this.proxyToken,
    this.mimeType,
    this.contentLength,
  }) : fallbackReason = null;

  const ConnectLanStreamResult.failure({
    required this.fallbackReason,
  })  : proxyUri = null,
        proxyToken = null,
        mimeType = null,
        contentLength = null;

  final Uri? proxyUri;
  final String? proxyToken;
  final ConnectLanFallbackReason? fallbackReason;
  final String? mimeType;
  final int? contentLength;

  bool get isSuccess => proxyUri != null && fallbackReason == null;
}

/// Strict RFC1918 + loopback IPv4 and path validator blocking SSRF, public WAN
/// leaks, CGNAT, link-local, userinfo, and DNS rebinding.
class ConnectLanStreamGuard {
  const ConnectLanStreamGuard._();

  static final RegExp _controlCharsRe = RegExp(r'[\u0000-\u001F\u007F\s]');
  static final RegExp _strictIpv4Re =
      RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$');
  static final RegExp _streamPathRe =
      RegExp(r'^/stream/[A-Za-z0-9_-]{16,64}$');
  static final RegExp _rawAuthorityRe = RegExp(r'^http://([^/?#]+)', caseSensitive: false);

  /// Returns `true` ONLY for literal dotted-quad IPv4 addresses inside RFC1918
  /// (`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`) or loopback (`127.0.0.0/8`).
  static bool isAllowedLanIpv4String(String host) {
    final m = _strictIpv4Re.firstMatch(host);
    if (m == null) return false;
    final octets = <int>[];
    for (var i = 1; i <= 4; i++) {
      final part = m.group(i)!;
      // Reject ambiguous leading zeros (e.g. "010.0.0.1").
      if (part.length > 1 && part.startsWith('0')) return false;
      final v = int.tryParse(part);
      if (v == null || v < 0 || v > 255) return false;
      octets.add(v);
    }
    final a = octets[0];
    final b = octets[1];
    if (a == 10) return true; // 10.0.0.0/8
    if (a == 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
    if (a == 192 && b == 168) return true; // 192.168.0.0/16
    if (a == 127) return true; // 127.0.0.0/8
    return false;
  }

  /// Validates an inbound/outbound LAN stream URL strictly:
  /// - scheme `http`
  /// - literal IPv4 ONLY in RFC1918 or `127.0.0.0/8` (no hostnames/IPv6/CGNAT/link-local/public IPs)
  /// - no userinfo, no query, no fragment
  /// - valid explicit port `1..65535`
  /// - path matching `^/stream/[A-Za-z0-9_-]{16,64}$`
  static bool isAllowedLanUrl(String url) {
    if (url.isEmpty || url.length > 512 || _controlCharsRe.hasMatch(url)) {
      return false;
    }
    final rawAuthMatch = _rawAuthorityRe.firstMatch(url);
    if (rawAuthMatch == null) return false;
    final rawAuthority = rawAuthMatch.group(1)!;
    if (rawAuthority.contains('@') ||
        rawAuthority.contains('[') ||
        rawAuthority.contains(']')) {
      return false;
    }

    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'http' ||
        !uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.hasPort ||
        uri.port < 1 ||
        uri.port > 65535) {
      return false;
    }
    if (!isAllowedLanIpv4String(uri.host)) return false;
    // Ensure raw authority matches exact `<ipv4>:<port>` (no canonicalization tricks).
    if (rawAuthority != '${uri.host}:${uri.port}') return false;
    return _streamPathRe.hasMatch(uri.path);
  }
}

class _RegisteredLanEntry {
  const _RegisteredLanEntry({
    required this.descriptor,
    required this.hubId,
    required this.mimeType,
    required this.contentLength,
  });

  final ConnectLanStreamDescriptor descriptor;
  final String hubId;
  final String mimeType;
  final int? contentLength;
}

/// Local loopback HTTP proxy (`127.0.0.1:0`) bridging verified LAN Direct Stream
/// URLs to `just_audio` / ExoPlayer without weakening Android's
/// `network_security_config.xml` (which permits cleartext ONLY on loopback).
class ConnectLanStreamProxy {
  ConnectLanStreamProxy({
    this.probeTimeout = defaultProbeTimeout,
    this.upstreamConnectTimeout = defaultProbeTimeout,
    this.maxRegisteredStreams = 16,
    int Function()? clockMs,
  }) : _clockMs = clockMs ?? _systemClockMs;

  static const Duration defaultProbeTimeout = Duration(milliseconds: 1500);
  static const String headerLanToken = 'X-Pawse-Lan-Token';
  static const String headerLanNonce = 'X-Pawse-Lan-Nonce';
  static const String headerLanExp = 'X-Pawse-Lan-Exp';
  static const String headerHubId = 'X-Pawse-Hub-Id';

  static int _systemClockMs() => DateTime.now().millisecondsSinceEpoch;

  final Duration probeTimeout;
  final Duration upstreamConnectTimeout;
  final int maxRegisteredStreams;
  final int Function() _clockMs;

  final Map<String, _RegisteredLanEntry> _entries =
      <String, _RegisteredLanEntry>{};
  HttpServer? _server;
  Future<void>? _startFuture;
  HttpClient? _client;
  bool _disposed = false;

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  int get registeredCount => _entries.length;

  /// Validates [descriptor] (RFC1918/loopback guard, expiry, constant-time HMAC),
  /// probes the upstream LAN server with a strict `1.5s` timeout, and registers
  /// a loopback proxy route `http://127.0.0.1:<port>/lan/<proxyToken>`.
  Future<ConnectLanStreamResult> probeAndRegister({
    required ConnectLanStreamDescriptor descriptor,
    required String hubId,
    required Uint8List kMac,
  }) async {
    if (_disposed) {
      return const ConnectLanStreamResult.failure(
        fallbackReason: ConnectLanFallbackReason.unavailable,
      );
    }
    if (!ConnectLanStreamGuard.isAllowedLanUrl(descriptor.lanUrl)) {
      return const ConnectLanStreamResult.failure(
        fallbackReason: ConnectLanFallbackReason.invalidUrl,
      );
    }
    if (_clockMs() > descriptor.expMs) {
      return const ConnectLanStreamResult.failure(
        fallbackReason: ConnectLanFallbackReason.expired,
      );
    }
    final validMac = await ConnectCrypto.verifyLanStreamHmacToken(
      kMac: kMac,
      hubId: hubId,
      sessionNonce: descriptor.sessionNonce,
      trackId: descriptor.trackId,
      expMs: descriptor.expMs,
      providedToken: descriptor.hmacToken,
    );
    if (!validMac) {
      return const ConnectLanStreamResult.failure(
        fallbackReason: ConnectLanFallbackReason.invalidHmac,
      );
    }

    final probe = await _probeUpstream(descriptor: descriptor, hubId: hubId);
    if (probe.failure != null) {
      return ConnectLanStreamResult.failure(fallbackReason: probe.failure!);
    }

    await ensureStarted();
    if (_disposed || _server == null) {
      return const ConnectLanStreamResult.failure(
        fallbackReason: ConnectLanFallbackReason.unavailable,
      );
    }

    final proxyToken = ConnectCrypto.base64UrlNoPadEncode(
      ConnectCrypto.randomBytes(16),
    );
    _entries[proxyToken] = _RegisteredLanEntry(
      descriptor: descriptor,
      hubId: hubId,
      mimeType: probe.mimeType ?? descriptor.mimeType,
      contentLength: probe.contentLength ??
          (descriptor.fileSizeBytes > 0 ? descriptor.fileSizeBytes : null),
    );
    while (_entries.length > maxRegisteredStreams) {
      _entries.remove(_entries.keys.first);
    }

    return ConnectLanStreamResult.success(
      proxyUri: Uri.http('127.0.0.1:${_server!.port}', '/lan/$proxyToken'),
      proxyToken: proxyToken,
      mimeType: _entries[proxyToken]!.mimeType,
      contentLength: _entries[proxyToken]!.contentLength,
    );
  }

  Future<({ConnectLanFallbackReason? failure, String? mimeType, int? contentLength})>
      _probeUpstream({
    required ConnectLanStreamDescriptor descriptor,
    required String hubId,
  }) async {
    final client = _ensureClient();
    HttpClientRequest? req;
    try {
      final uri = Uri.parse(descriptor.lanUrl);
      final response = await () async {
        req = await client.openUrl('HEAD', uri);
        _applyLanAuthHeaders(req!, descriptor, hubId);
        return req!.close();
      }()
          .timeout(probeTimeout);

      await response.drain<void>().timeout(probeTimeout);

      if (response.statusCode == HttpStatus.ok ||
          response.statusCode == HttpStatus.partialContent) {
        final ct = response.headers.value(HttpHeaders.contentTypeHeader);
        final clHeader = response.headers.value(HttpHeaders.contentLengthHeader);
        final parsedLen = clHeader != null ? int.tryParse(clHeader) : null;
        return (
          failure: null,
          mimeType: (ct != null && ct.trim().isNotEmpty) ? ct.trim() : null,
          contentLength: (parsedLen != null && parsedLen > 0) ? parsedLen : null,
        );
      }
      if (response.statusCode == HttpStatus.unauthorized ||
          response.statusCode == HttpStatus.forbidden) {
        return (
          failure: ConnectLanFallbackReason.unauthorized,
          mimeType: null,
          contentLength: null,
        );
      }
      return (
        failure: ConnectLanFallbackReason.unavailable,
        mimeType: null,
        contentLength: null,
      );
    } on TimeoutException {
      try {
        req?.abort();
      } catch (_) {}
      return (
        failure: ConnectLanFallbackReason.timeout,
        mimeType: null,
        contentLength: null,
      );
    } on SocketException {
      return (
        failure: ConnectLanFallbackReason.unreachable,
        mimeType: null,
        contentLength: null,
      );
    } on HttpException {
      return (
        failure: ConnectLanFallbackReason.unreachable,
        mimeType: null,
        contentLength: null,
      );
    } catch (_) {
      try {
        req?.abort();
      } catch (_) {}
      return (
        failure: ConnectLanFallbackReason.unreachable,
        mimeType: null,
        contentLength: null,
      );
    }
  }

  /// Builds a playable loopback [Song] backed by [proxyUri] for [AudioPlayerService].
  static Song buildProxySong({
    required String trackId,
    required String title,
    required String artist,
    String? album,
    required int durationMs,
    required Uri proxyUri,
    String? localFileName,
    String? mimeType,
    int? fileSizeBytes,
  }) {
    final format = _formatFromMime(mimeType);
    return Song(
      id: 'lan_$trackId',
      title: title,
      artist: artist,
      album: (album != null && album.isNotEmpty) ? album : 'Pawse Connect LAN',
      albumArtist: artist,
      genre: 'LAN Stream',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: durationMs,
      filePath: proxyUri.toString(),
      fileName: localFileName ?? '$trackId.audio',
      format: format,
      bitrate: 0,
      sampleRate: 48000,
      fileSize: fileSizeBytes ?? 0,
      artworkPath: null,
      dateAdded: DateTime.fromMillisecondsSinceEpoch(0),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  static String _formatFromMime(String? mime) {
    final lower = (mime ?? '').toLowerCase();
    if (lower.contains('flac')) return 'FLAC';
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'MP3';
    if (lower.contains('opus')) return 'OPUS';
    if (lower.contains('ogg')) return 'OGG';
    if (lower.contains('mp4') || lower.contains('aac') || lower.contains('m4a')) {
      return 'M4A';
    }
    if (lower.contains('wav')) return 'WAV';
    return 'LAN';
  }

  Future<void> ensureStarted() {
    if (_server != null) return Future<void>.value();
    return _startFuture ??= _start().catchError((Object e) {
      _startFuture = null;
      throw e;
    });
  }

  Future<void> _start() async {
    _ensureClient();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_disposed) {
      await server.close(force: true);
      return;
    }
    _server = server;
    unawaited(server.forEach(_handleLocalRequest));
  }

  HttpClient _ensureClient() {
    return _client ??= HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = upstreamConnectTimeout;
  }

  void _applyLanAuthHeaders(
    HttpClientRequest req,
    ConnectLanStreamDescriptor descriptor,
    String hubId,
  ) {
    req.headers.set(headerLanToken, descriptor.hmacToken);
    req.headers.set(headerLanNonce, descriptor.sessionNonce);
    req.headers.set(headerLanExp, '${descriptor.expMs}');
    req.headers.set(headerHubId, hubId);
  }

  _RegisteredLanEntry? _lookupEntryConstantTime(String providedToken) {
    final providedBytes = providedToken.codeUnits;
    _RegisteredLanEntry? matched;
    for (final entry in _entries.entries) {
      if (ConnectCrypto.constantTimeBytesEqual(
        providedBytes,
        entry.key.codeUnits,
      )) {
        matched = entry.value;
      }
    }
    return matched;
  }

  Future<void> _handleLocalRequest(HttpRequest request) async {
    final response = request.response;
    HttpClientRequest? upstreamReq;
    try {
      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }
      final path = request.uri.path;
      if (!path.startsWith('/lan/')) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final proxyToken = path.substring('/lan/'.length);
      if (proxyToken.isEmpty) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final entry = _lookupEntryConstantTime(proxyToken);
      if (entry == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      if (_clockMs() > entry.descriptor.expMs) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }
      if (!ConnectLanStreamGuard.isAllowedLanUrl(entry.descriptor.lanUrl)) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }

      final client = _ensureClient();
      final upstreamUri = Uri.parse(entry.descriptor.lanUrl);
      final upstreamRes = await () async {
        upstreamReq = await client.openUrl(request.method, upstreamUri);
        _applyLanAuthHeaders(upstreamReq!, entry.descriptor, entry.hubId);
        final range = request.headers.value(HttpHeaders.rangeHeader);
        if (range != null && range.trim().isNotEmpty) {
          upstreamReq!.headers.set(HttpHeaders.rangeHeader, range.trim());
        }
        return upstreamReq!.close();
      }()
          .timeout(probeTimeout);

      response.statusCode = upstreamRes.statusCode;
      response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      final ct = upstreamRes.headers.value(HttpHeaders.contentTypeHeader) ??
          entry.mimeType;
      response.headers.set(HttpHeaders.contentTypeHeader, ct);
      final cl = upstreamRes.headers.value(HttpHeaders.contentLengthHeader);
      if (cl != null) {
        response.headers.set(HttpHeaders.contentLengthHeader, cl);
      }
      final cr = upstreamRes.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null) {
        response.headers.set(HttpHeaders.contentRangeHeader, cr);
      }

      if (request.method == 'HEAD') {
        await upstreamRes.drain<void>();
        await response.close();
        return;
      }

      await upstreamRes.pipe(response);
    } on TimeoutException {
      try {
        upstreamReq?.abort();
      } catch (_) {}
      await _sendErrorSafely(response, HttpStatus.gatewayTimeout);
    } on SocketException {
      await _sendErrorSafely(response, HttpStatus.badGateway);
    } on HttpException {
      await _sendErrorSafely(response, HttpStatus.badGateway);
    } catch (_) {
      await _sendErrorSafely(response, HttpStatus.badGateway);
    }
  }

  Future<void> _sendErrorSafely(HttpResponse response, int statusCode) async {
    try {
      response.statusCode = statusCode;
    } catch (_) {}
    try {
      await response.close();
    } catch (_) {}
  }

  void revoke(String proxyToken) {
    _entries.remove(proxyToken);
  }

  void revokeAll() {
    _entries.clear();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _entries.clear();
    final server = _server;
    _server = null;
    if (server != null) {
      try {
        await server.close(force: true);
      } catch (_) {}
    }
    final client = _client;
    _client = null;
    client?.close(force: true);
  }
}

/// Discovered LAN peer from Android's `NsdManager` (`_pawse-connect._tcp.`).
class ConnectMdnsPeer {
  const ConnectMdnsPeer({
    required this.deviceId,
    required this.host,
    required this.port,
    required this.platform,
    this.headless = false,
    this.appVersion = '0.0.0',
    this.hubHash = '',
  });

  final String deviceId;
  final String host;
  final int port;
  final String platform;
  final bool headless;
  final String appVersion;
  final String hubHash;

  static ConnectMdnsPeer? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final did = (raw['deviceId'] ?? raw['did'])?.toString().trim();
    final host = (raw['host'] ?? raw['ip'])?.toString().trim();
    final port = _parseInt(raw['port']);
    if (did == null ||
        !ConnectCrypto.isValidDeviceId(did) ||
        host == null ||
        !ConnectLanStreamGuard.isAllowedLanIpv4String(host) ||
        port == null ||
        port < 1 ||
        port > 65535) {
      return null;
    }
    final hlRaw = raw['headless'] ?? raw['hl'];
    final headless = hlRaw == true || hlRaw == '1' || hlRaw == 1;
    final plat =
        ((raw['platform'] ?? raw['plat'])?.toString().trim().toLowerCase() ??
            'unknown');
    final ver = ((raw['appVersion'] ?? raw['ver'])?.toString().trim() ?? '0.0.0');
    final hh = ((raw['hubHash'] ?? raw['hh'])?.toString().trim() ?? '');
    return ConnectMdnsPeer(
      deviceId: did,
      host: host,
      port: port,
      platform: plat.isEmpty ? 'unknown' : plat,
      headless: headless,
      appVersion: ver.isEmpty ? '0.0.0' : ver,
      hubHash: hh,
    );
  }
}

/// Dart MethodChannel bridge for native Android `NsdManager` mDNS discovery
/// (`com.example.paws_music/connect_mdns`).
class ConnectMdnsBridge {
  ConnectMdnsBridge({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.example.paws_music/connect_mdns';

  final MethodChannel _channel;
  final Map<String, ConnectMdnsPeer> _peers = <String, ConnectMdnsPeer>{};
  final StreamController<List<ConnectMdnsPeer>> _peersController =
      StreamController<List<ConnectMdnsPeer>>.broadcast();

  String? _activeHubHash;
  bool _handlerInstalled = false;
  bool _disposed = false;

  Stream<List<ConnectMdnsPeer>> get peersStream => _peersController.stream;
  List<ConnectMdnsPeer> get peers =>
      List<ConnectMdnsPeer>.unmodifiable(_peers.values);

  Future<void> startDiscoveryForHub(String hubId) async {
    if (_disposed || !ConnectCrypto.isValidHubId(hubId)) return;
    final hubHash = ConnectCrypto.computeMdnsHubHash(hubId);
    _activeHubHash = hubHash;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('startDiscovery', <String, dynamic>{
        'hubHash': hubHash,
      });
    } on MissingPluginException {
      // Optional native bridge unavailable in tests / non-Android hosts.
    } on PlatformException {
      // Never block Connect session on mDNS failure.
    } catch (_) {}
  }

  Future<void> stopDiscovery() async {
    _activeHubHash = null;
    _peers.clear();
    if (!_disposed && !_peersController.isClosed) {
      _peersController.add(const <ConnectMdnsPeer>[]);
    }
    try {
      await _channel.invokeMethod<void>('stopDiscovery');
    } catch (_) {}
  }

  void _ensureHandler() {
    if (_handlerInstalled) return;
    try {
      _channel.setMethodCallHandler((MethodCall call) async {
        if (_disposed) return null;
        if (call.method == 'onPeerFound') {
          final peer = ConnectMdnsPeer.tryParse(call.arguments);
          if (peer != null) {
            if (_activeHubHash != null &&
                peer.hubHash.isNotEmpty &&
                peer.hubHash != _activeHubHash) {
              return null;
            }
            _peers[peer.deviceId] = peer;
            if (!_peersController.isClosed) {
              _peersController.add(peers);
            }
          }
        } else if (call.method == 'onPeerLost') {
          final arg = call.arguments;
          final deviceId = arg is String
              ? arg
              : (arg is Map
                  ? (arg['deviceId'] ?? arg['did'])?.toString()
                  : null);
          if (deviceId != null && _peers.remove(deviceId) != null) {
            if (!_peersController.isClosed) {
              _peersController.add(peers);
            }
          }
        }
        return null;
      });
      _handlerInstalled = true;
    } catch (_) {
      // Safe no-op in pure Dart tests without WidgetsFlutterBinding.
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    await stopDiscovery();
    _disposed = true;
    try {
      _channel.setMethodCallHandler(null);
    } catch (_) {}
    await _peersController.close();
  }
}

int? _parseInt(Object? raw) {
  if (raw is int) return raw;
  if (raw is num && raw.isFinite) return raw.toInt();
  return null;
}
