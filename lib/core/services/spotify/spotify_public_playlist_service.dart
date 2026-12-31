import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'spotify_public_playlist_parser.dart';
import 'spotify_transfer_models.dart';

export 'spotify_public_playlist_parser.dart'
    show SharedPrefsSpotifyHashCache, SpotifyHashCache;

class _AnonymousSession {
  const _AnonymousSession({
    required this.accessToken,
    required this.clientToken,
    required this.clientVersion,
    required this.fetchPlaylistHash,
    required this.expiresAtMs,
  });

  final String accessToken;
  final String clientToken;
  final String clientVersion;
  final String fetchPlaylistHash;
  final int expiresAtMs;

  bool isFresh(DateTime now) =>
      now.millisecondsSinceEpoch + 30000 < expiresAtMs;
}

class _BootstrapInfo {
  const _BootstrapInfo({
    required this.deviceId,
    required this.clientVersion,
    required this.bundleUrl,
  });

  final String deviceId;
  final String clientVersion;
  final String bundleUrl;
}

/// Fetches **public** Spotify playlists with ZERO user authentication (no OAuth,
/// no `sp_dc` cookie) using Spotify's anonymous web-player bootstrap +
/// Pathfinder GraphQL persisted query (`fetchPlaylist`), with degraded fallback
/// to the public `/embed/playlist/<id>` page (`__NEXT_DATA__`, 100-track cap).
class SpotifyPublicPlaylistService {
  SpotifyPublicPlaylistService({
    http.Client? client,
    DateTime Function()? nowFn,
    Future<void> Function(Duration)? delayFn,
    SpotifyHashCache? hashCache,
    this.requestTimeout = const Duration(seconds: 20),
    this.auxTimeout = const Duration(seconds: 5),
    this.maxRetries = 3,
  })  : _ownsClient = client == null,
        _client = client ?? http.Client(),
        _nowFn = nowFn ?? DateTime.now,
        _delayFn = delayFn ?? Future<void>.delayed,
        _hashCache = hashCache ?? const SharedPrefsSpotifyHashCache();

  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36';

  static const String _openSpotifyUrl = 'https://open.spotify.com';
  static const String _serverTimeUrl =
      'https://open.spotify.com/api/server-time';
  static const String _tokenBaseUrl = 'https://open.spotify.com/api/token';
  static const String _clientTokenUrl =
      'https://clienttoken.spotify.com/v1/clienttoken';
  static const String _pathfinderUrl =
      'https://api-partner.spotify.com/pathfinder/v1/query';
  static const String _secretDictUrl =
      'https://code.thetadev.de/ThetaDev/spotify-secrets/raw/branch/main/secrets/secretDict.json';

  /// Fallback TOTP secret (v61) used if `secretDict.json` cannot be reached.
  static const int fallbackTotpVersion = 61;
  static const List<int> fallbackTotpSecret = <int>[
    44, 55, 47, 42, 70, 40, 34, 114, 76, 74, 50, 111, 120,
    97, 75, 76, 94, 102, 43, 69, 49, 120, 118, 80, 64, 78,
  ];

  static final RegExp _spTCookiePattern = RegExp(r'(?:^|[,;\s])sp_t=([^;,\s]+)');
  static final RegExp _appServerConfigPattern = RegExp(
    r'<script[^>]*id="appServerConfig"[^>]*>([^<]+)</script>',
    caseSensitive: false,
  );
  static final RegExp _webPlayerBundlePattern = RegExp(
    r'''src="(https://[^"]*web-player/web-player[^"]*\.js)"''',
    caseSensitive: false,
  );
  static final RegExp _fetchPlaylistHashPattern = RegExp(
    r'''"fetchPlaylist"\s*,\s*"query"\s*,\s*"([0-9a-fA-F]{64})"''',
  );

  final bool _ownsClient;
  final http.Client _client;
  final DateTime Function() _nowFn;
  final Future<void> Function(Duration) _delayFn;
  final SpotifyHashCache _hashCache;
  final Duration requestTimeout;
  final Duration auxTimeout;
  final int maxRetries;

  _AnonymousSession? _cachedSession;
  Future<_AnonymousSession>? _inflightSession;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Strict URL/URI parser & SSRF guard delegating to
  /// [SpotifyPublicPlaylistParser.parsePlaylistUrl].
  static SpotifyPlaylistLink parsePlaylistUrl(String input) =>
      SpotifyPublicPlaylistParser.parsePlaylistUrl(input);

  /// Generates Spotify's 6-digit RFC 6238 SHA-1 TOTP code.
  /// Reference vector: `fallbackTotpSecret` at `1699999980` -> `"371599"`.
  @visibleForTesting
  static String generateTotp(List<int> secretBytes, int unixSeconds) =>
      SpotifyPublicPlaylistParser.generateTotp(secretBytes, unixSeconds);

  /// Fast Stage-1 preview via Pathfinder `offset=0, limit=1` (~8 KB), with
  /// degraded fallback to `/embed/playlist/<id>` if Pathfinder fails.
  Future<SpotifyPublicPlaylist> fetchPreview(
    String url, {
    bool Function()? isCancelled,
  }) async {
    final link = parsePlaylistUrl(url);
    _checkCancelled(isCancelled);

    try {
      final page = await _fetchPathfinderPage(
        link,
        offset: 0,
        limit: 1,
        isCancelled: isCancelled,
      );
      if (page.totalCount <= 0) {
        throw const SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.emptyPlaylist,
          'Playlist has no tracks.',
        );
      }
      return page;
    } on SpotifyPublicPlaylistException catch (e) {
      if (_isNonFallbackError(e.code)) rethrow;
      return _fetchEmbedFallback(link, isCancelled: isCancelled);
    } catch (_) {
      return _fetchEmbedFallback(link, isCancelled: isCancelled);
    }
  }

  /// Fetches ALL tracks of a public Spotify playlist via paginated Pathfinder
  /// GraphQL (`pageSize` up to 343) with bounded concurrent page fetching, or
  /// falls back to `/embed/playlist/<id>` (`usedEmbedFallback: true`) ONLY when
  /// Pathfinder fails.
  Future<SpotifyPublicPlaylist> fetchFullPlaylist(
    String url, {
    int pageSize = 343,
    int maxConcurrency = 3,
    void Function(int fetched, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final link = parsePlaylistUrl(url);
    _checkCancelled(isCancelled);

    final effectivePageSize = pageSize.clamp(1, 343);
    final effectiveConcurrency = maxConcurrency.clamp(1, 6);

    try {
      final firstPage = await _fetchPathfinderPage(
        link,
        offset: 0,
        limit: effectivePageSize,
        isCancelled: isCancelled,
      );

      final totalCount = math.max(firstPage.totalCount, firstPage.tracks.length);
      if (totalCount == 0 && firstPage.tracks.isEmpty) {
        throw const SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.emptyPlaylist,
          'Playlist contains no tracks.',
        );
      }

      onProgress?.call(firstPage.tracks.length, totalCount);

      final remainingOffsets = <int>[
        for (var off = effectivePageSize;
            off < totalCount;
            off += effectivePageSize)
          off,
      ];

      final pageByOffset = <int, SpotifyPublicPlaylist>{0: firstPage};
      var fetchedSoFar = firstPage.tracks.length;

      if (remainingOffsets.isNotEmpty) {
        var cursor = 0;
        final workerCount = math.min(effectiveConcurrency, remainingOffsets.length);
        Future<void> worker() async {
          while (true) {
            _checkCancelled(isCancelled);
            if (cursor >= remainingOffsets.length) return;
            final offset = remainingOffsets[cursor++];
            final page = await _fetchPathfinderPage(
              link,
              offset: offset,
              limit: effectivePageSize,
              isCancelled: isCancelled,
            );
            pageByOffset[offset] = page;
            fetchedSoFar += page.tracks.length;
            onProgress?.call(math.min(fetchedSoFar, totalCount), totalCount);
          }
        }
        await Future.wait([for (var w = 0; w < workerCount; w++) worker()]);
      }

      final sortedOffsets = pageByOffset.keys.toList()..sort();
      final allTracks = <SpotifyTrack>[];
      var skipped = 0;
      for (final off in sortedOffsets) {
        final page = pageByOffset[off]!;
        allTracks.addAll(page.tracks);
        skipped += page.skippedNonTrackCount;
      }

      if (allTracks.isEmpty) {
        throw const SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.emptyPlaylist,
          'Playlist contains no playable music tracks.',
        );
      }

      return firstPage.copyWith(
        totalCount: totalCount,
        tracks: List<SpotifyTrack>.unmodifiable(allTracks),
        skippedNonTrackCount: skipped,
        usedEmbedFallback: false,
      );
    } on SpotifyPublicPlaylistException catch (e) {
      if (_isNonFallbackError(e.code)) rethrow;
      return _runEmbedFallbackWithProgress(link, onProgress, isCancelled);
    } catch (_) {
      return _runEmbedFallbackWithProgress(link, onProgress, isCancelled);
    }
  }

  Future<SpotifyPublicPlaylist> _runEmbedFallbackWithProgress(
    SpotifyPlaylistLink link,
    void Function(int fetched, int total)? onProgress,
    bool Function()? isCancelled,
  ) async {
    final fallback = await _fetchEmbedFallback(link, isCancelled: isCancelled);
    onProgress?.call(fallback.tracks.length, fallback.totalCount);
    return fallback;
  }

  bool _isNonFallbackError(SpotifyFetchErrorCode code) =>
      code == SpotifyFetchErrorCode.invalidUrl ||
      code == SpotifyFetchErrorCode.unsupportedResource ||
      code == SpotifyFetchErrorCode.privateOrNotFound ||
      code == SpotifyFetchErrorCode.emptyPlaylist ||
      code == SpotifyFetchErrorCode.cancelled;

  void _checkCancelled(bool Function()? isCancelled) {
    if (isCancelled != null && isCancelled()) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.cancelled,
        'Operation cancelled.',
      );
    }
  }

  Future<_AnonymousSession> _ensureSession({
    bool forceRefresh = false,
    bool Function()? isCancelled,
  }) async {
    _checkCancelled(isCancelled);
    if (!forceRefresh &&
        _cachedSession != null &&
        _cachedSession!.isFresh(_nowFn())) {
      return _cachedSession!;
    }
    if (!forceRefresh && _inflightSession != null) {
      return _inflightSession!;
    }

    final future = _createAnonymousSession(isCancelled: isCancelled);
    _inflightSession = future;
    try {
      final created = await future;
      _cachedSession = created;
      return created;
    } finally {
      if (identical(_inflightSession, future)) {
        _inflightSession = null;
      }
    }
  }

  Future<_AnonymousSession> _createAnonymousSession({
    bool Function()? isCancelled,
  }) async {
    final bootstrap = await _bootstrapWebPlayer(isCancelled: isCancelled);
    _checkCancelled(isCancelled);

    final auxResults = await Future.wait<dynamic>([
      _fetchTotpSecret(),
      _fetchServerTimeSeconds(),
      _resolveFetchPlaylistHash(bootstrap.bundleUrl, isCancelled: isCancelled),
    ]);
    _checkCancelled(isCancelled);

    final secretPair = auxResults[0] as ({int version, List<int> bytes});
    final serverUnixSec = auxResults[1] as int;
    final hash = auxResults[2] as String;

    final totp = generateTotp(secretPair.bytes, serverUnixSec);
    final tokenUri = Uri.parse(_tokenBaseUrl).replace(
      queryParameters: {
        'reason': 'init',
        'productType': 'web-player',
        'totp': totp,
        'totpServer': totp,
        'totpVer': secretPair.version.toString(),
      },
    );

    final tokenResponse = await _sendWithRetry(
      () => _client.get(
        tokenUri,
        headers: {
          'User-Agent': userAgent,
          'Accept': 'application/json',
          // Strictly anonymous sp_t device cookie ONLY — NEVER sp_dc.
          'Cookie': 'sp_t=${bootstrap.deviceId}',
        },
      ),
      isCancelled: isCancelled,
    );

    final tokenJson = SpotifyPublicPlaylistParser.decodeJsonMap(
      tokenResponse.bodyBytes,
    );
    final accessToken = (tokenJson['accessToken'] as String? ?? '').trim();
    final clientId = (tokenJson['clientId'] as String? ?? '').trim();
    final expiresAtMs =
        (tokenJson['accessTokenExpirationTimestampMs'] as num?)?.toInt() ??
            (_nowFn().millisecondsSinceEpoch + 30 * 60 * 1000);
    if (accessToken.isEmpty || clientId.isEmpty) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.unexpected,
        'Anonymous token response missing accessToken or clientId.',
      );
    }

    final clientTokenBody = jsonEncode({
      'client_data': {
        'client_version': bootstrap.clientVersion,
        'client_id': clientId,
        'js_sdk_data': {
          'device_brand': 'unknown',
          'device_model': 'unknown',
          'os': 'windows',
          'os_version': 'NT 10.0',
          'device_id': bootstrap.deviceId,
          'device_type': 'computer',
        },
      },
    });

    final clientTokenResponse = await _sendWithRetry(
      () => _client.post(
        Uri.parse(_clientTokenUrl),
        headers: const {
          'User-Agent': userAgent,
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
        body: clientTokenBody,
      ),
      isCancelled: isCancelled,
    );

    final ctJson = SpotifyPublicPlaylistParser.decodeJsonMap(
      clientTokenResponse.bodyBytes,
    );
    final responseType = ctJson['response_type'] as String? ?? '';
    final grantedToken =
        (ctJson['granted_token']?['token'] as String? ?? '').trim();
    if (responseType != 'RESPONSE_GRANTED_TOKEN_RESPONSE' ||
        grantedToken.isEmpty) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.unexpected,
        'Spotify client token was not granted.',
      );
    }

    return _AnonymousSession(
      accessToken: accessToken,
      clientToken: grantedToken,
      clientVersion: bootstrap.clientVersion,
      fetchPlaylistHash: hash,
      expiresAtMs: expiresAtMs,
    );
  }

  Future<_BootstrapInfo> _bootstrapWebPlayer({
    bool Function()? isCancelled,
  }) async {
    final response = await _sendWithRetry(
      () => _client.get(
        Uri.parse(_openSpotifyUrl),
        headers: const {'User-Agent': userAgent},
      ),
      isCancelled: isCancelled,
    );

    final setCookie = response.headers['set-cookie'] ?? '';
    final deviceId =
        (_spTCookiePattern.firstMatch(setCookie)?.group(1) ?? '').trim();

    final html = utf8.decode(response.bodyBytes, allowMalformed: true);
    final configMatch = _appServerConfigPattern.firstMatch(html);
    String clientVersion = '';
    if (configMatch != null) {
      try {
        final decodedBytes = base64Decode(configMatch.group(1)!.trim());
        final cfg = jsonDecode(utf8.decode(decodedBytes));
        if (cfg is Map<String, dynamic>) {
          clientVersion = (cfg['clientVersion'] as String? ?? '').trim();
        }
      } catch (_) {
        // Handled below if empty.
      }
    }

    final bundleUrl =
        (_webPlayerBundlePattern.firstMatch(html)?.group(1) ?? '').trim();

    if (deviceId.isEmpty || clientVersion.isEmpty || bundleUrl.isEmpty) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.unexpected,
        'Failed to bootstrap Spotify web-player metadata.',
      );
    }

    return _BootstrapInfo(
      deviceId: deviceId,
      clientVersion: clientVersion,
      bundleUrl: bundleUrl,
    );
  }

  Future<({int version, List<int> bytes})> _fetchTotpSecret() async {
    try {
      final response = await _client
          .get(
            Uri.parse(_secretDictUrl),
            headers: const {'User-Agent': userAgent},
          )
          .timeout(auxTimeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic> && decoded.isNotEmpty) {
          int? bestVer;
          List<int>? bestBytes;
          for (final entry in decoded.entries) {
            final ver = int.tryParse(entry.key);
            if (ver == null || entry.value is! List) continue;
            final nums = (entry.value as List)
                .whereType<num>()
                .map((n) => n.toInt())
                .toList(growable: false);
            if (nums.isEmpty) continue;
            if (bestVer == null || ver > bestVer) {
              bestVer = ver;
              bestBytes = nums;
            }
          }
          if (bestVer != null && bestBytes != null) {
            return (version: bestVer, bytes: bestBytes);
          }
        }
      }
    } catch (_) {
      // Safe fallback to built-in v61 secret.
    }
    return (version: fallbackTotpVersion, bytes: fallbackTotpSecret);
  }

  Future<int> _fetchServerTimeSeconds() async {
    try {
      final response = await _client
          .get(
            Uri.parse(_serverTimeUrl),
            headers: const {'User-Agent': userAgent},
          )
          .timeout(auxTimeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          final serverTime = (decoded['serverTime'] as num?)?.toInt();
          if (serverTime != null && serverTime > 0) return serverTime;
        }
      }
    } catch (_) {
      // Safe fallback to local UTC clock.
    }
    return _nowFn().toUtc().millisecondsSinceEpoch ~/ 1000;
  }

  Future<String> _resolveFetchPlaylistHash(
    String bundleUrl, {
    bool Function()? isCancelled,
  }) async {
    final cached = await _hashCache.readHash(bundleUrl);
    if (cached != null && cached.length == 64) {
      return cached;
    }

    final bundleResp = await _sendWithRetry(
      () => _client.get(
        Uri.parse(bundleUrl),
        headers: const {'User-Agent': userAgent},
      ),
      isCancelled: isCancelled,
    );
    final js = utf8.decode(bundleResp.bodyBytes, allowMalformed: true);
    final direct = _fetchPlaylistHashPattern.firstMatch(js);
    if (direct != null) {
      final hash = direct.group(1)!;
      await _hashCache.writeHash(bundleUrl, hash);
      return hash;
    }

    final chunkUrls = SpotifyPublicPlaylistParser.extractWebpackChunkUrls(js);
    if (chunkUrls.isNotEmpty) {
      String? foundHash;
      var cursor = 0;

      Future<void> scanWorker() async {
        while (foundHash == null) {
          _checkCancelled(isCancelled);
          if (cursor >= chunkUrls.length) return;
          final chunkUrl = chunkUrls[cursor++];
          try {
            final resp = await _client
                .get(
                  Uri.parse(chunkUrl),
                  headers: const {'User-Agent': userAgent},
                )
                .timeout(requestTimeout);
            if (resp.statusCode == 200) {
              final chunkJs = utf8.decode(resp.bodyBytes, allowMalformed: true);
              final m = _fetchPlaylistHashPattern.firstMatch(chunkJs);
              if (m != null) {
                foundHash = m.group(1)!;
                return;
              }
            }
          } catch (_) {
            // Continue scanning remaining chunks.
          }
        }
      }

      await Future.wait([
        for (var i = 0; i < math.min(4, chunkUrls.length); i++) scanWorker(),
      ]);

      if (foundHash != null) {
        await _hashCache.writeHash(bundleUrl, foundHash!);
        return foundHash!;
      }
    }

    throw const SpotifyPublicPlaylistException(
      SpotifyFetchErrorCode.unexpected,
      'Could not extract fetchPlaylist persisted query hash from Spotify bundle.',
    );
  }

  Future<SpotifyPublicPlaylist> _fetchPathfinderPage(
    SpotifyPlaylistLink link, {
    required int offset,
    required int limit,
    bool Function()? isCancelled,
    bool retriedAuth = false,
  }) async {
    final session = await _ensureSession(
      forceRefresh: retriedAuth,
      isCancelled: isCancelled,
    );
    _checkCancelled(isCancelled);

    final uri = Uri.parse(_pathfinderUrl).replace(
      queryParameters: {
        'operationName': 'fetchPlaylist',
        'variables': jsonEncode({
          'uri': link.uri,
          'offset': offset,
          'limit': limit,
          'enableWatchFeedEntrypoint': false,
        }),
        'extensions': jsonEncode({
          'persistedQuery': {
            'version': 1,
            'sha256Hash': session.fetchPlaylistHash,
          },
        }),
      },
    );

    final response = await _sendWithRetry(
      () => _client.post(
        uri,
        headers: {
          'Authorization': 'Bearer ${session.accessToken}',
          'Client-Token': session.clientToken,
          'Spotify-App-Version': session.clientVersion,
          'Accept-Language': 'en',
          'User-Agent': userAgent,
          'Content-Length': '0',
        },
      ),
      isCancelled: isCancelled,
      allowNotFoundStatus: true,
      allowUnauthorizedStatus: !retriedAuth,
    );

    if (response.statusCode == 401 && !retriedAuth) {
      _cachedSession = null;
      return _fetchPathfinderPage(
        link,
        offset: offset,
        limit: limit,
        isCancelled: isCancelled,
        retriedAuth: true,
      );
    }

    if (response.statusCode == 403 || response.statusCode == 404) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.privateOrNotFound,
        'Playlist is private or does not exist.',
      );
    }

    final decoded = SpotifyPublicPlaylistParser.decodeJsonMap(
      response.bodyBytes,
    );
    return SpotifyPublicPlaylistParser.parsePathfinderResponse(link, decoded);
  }

  Future<SpotifyPublicPlaylist> _fetchEmbedFallback(
    SpotifyPlaylistLink link, {
    bool Function()? isCancelled,
  }) async {
    _checkCancelled(isCancelled);
    final embedUri =
        Uri.parse('https://open.spotify.com/embed/playlist/${link.playlistId}');
    final response = await _sendWithRetry(
      () => _client.get(embedUri, headers: const {'User-Agent': userAgent}),
      isCancelled: isCancelled,
      allowNotFoundStatus: true,
    );
    if (response.statusCode == 403 || response.statusCode == 404) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.privateOrNotFound,
        'Playlist is private or does not exist.',
      );
    }
    return SpotifyPublicPlaylistParser.parseEmbedHtml(
      link,
      utf8.decode(response.bodyBytes, allowMalformed: true),
    );
  }

  Future<http.Response> _sendWithRetry(
    Future<http.Response> Function() requestFn, {
    bool Function()? isCancelled,
    bool allowNotFoundStatus = false,
    bool allowUnauthorizedStatus = false,
  }) async {
    for (var attempt = 1; attempt <= maxRetries; attempt++) {
      _checkCancelled(isCancelled);
      http.Response response;
      try {
        response = await requestFn().timeout(requestTimeout);
      } on TimeoutException {
        if (attempt < maxRetries) {
          await _delayFn(Duration(milliseconds: 500 * attempt));
          continue;
        }
        throw const SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.timeout,
          'Spotify request timed out.',
        );
      } on Object catch (e) {
        if (e is SocketException || e is http.ClientException) {
          if (attempt < maxRetries) {
            await _delayFn(Duration(milliseconds: 500 * attempt));
            continue;
          }
          throw SpotifyPublicPlaylistException(
            SpotifyFetchErrorCode.networkError,
            e.toString(),
          );
        }
        rethrow;
      }

      if (response.statusCode == 429) {
        if (attempt < maxRetries) {
          await _delayFn(
            _parseRetryAfter(
              response.headers['retry-after'],
              fallback: Duration(milliseconds: 500 * attempt),
            ),
          );
          continue;
        }
        throw const SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.rateLimited,
          'Spotify rate limit exceeded (HTTP 429).',
        );
      }

      if (response.statusCode >= 500 && response.statusCode < 600) {
        if (attempt < maxRetries) {
          await _delayFn(Duration(milliseconds: 500 * attempt));
          continue;
        }
        throw SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.networkError,
          'Spotify server error (HTTP ${response.statusCode}).',
        );
      }

      if ((allowNotFoundStatus &&
              (response.statusCode == 403 || response.statusCode == 404)) ||
          (allowUnauthorizedStatus && response.statusCode == 401)) {
        return response;
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.unexpected,
          'Unexpected Spotify HTTP status ${response.statusCode}.',
        );
      }
      return response;
    }

    throw const SpotifyPublicPlaylistException(
      SpotifyFetchErrorCode.networkError,
      'Spotify request failed after retries.',
    );
  }

  Duration _parseRetryAfter(String? header, {required Duration fallback}) {
    if (header == null || header.trim().isEmpty) return fallback;
    final seconds = int.tryParse(header.trim());
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds.clamp(0, 10));
    }
    return fallback;
  }
}
