import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../../models/song.dart';
import 'youtube_auth_service.dart';

enum StreamQuality { low, medium, high }

enum YouTubePlayabilityError {
  unplayable,
  loginRequired,
  ageRestricted,
  liveStreamOffline,
  rateLimited,
  timeout,
  transientHttp,
  noPlayableStream,
}

class YouTubeStreamException implements Exception {
  const YouTubeStreamException({
    required this.type,
    required this.message,
    this.playabilityStatus,
    this.reason,
    this.statusCode,
    this.retryAfter,
  });

  final YouTubePlayabilityError type;
  final String message;
  final String? playabilityStatus;
  final String? reason;
  final int? statusCode;
  final Duration? retryAfter;

  bool get isFailFast => switch (type) {
        YouTubePlayabilityError.unplayable ||
        YouTubePlayabilityError.loginRequired ||
        YouTubePlayabilityError.ageRestricted ||
        YouTubePlayabilityError.liveStreamOffline ||
        YouTubePlayabilityError.rateLimited =>
          true,
        YouTubePlayabilityError.timeout ||
        YouTubePlayabilityError.transientHttp ||
        YouTubePlayabilityError.noPlayableStream =>
          false,
      };

  @override
  String toString() => message;
}

class ResolvedAudioStream {
  const ResolvedAudioStream({
    required this.url,
    required this.format,
    required this.bitrateKbps,
    this.headers = const {},
    this.contentLength = 0,
    this.mimeType = 'audio/mp4',
    this.requiresProxy = false,
    this.loudnessDb,
  });

  final String url;
  final String format;
  final int bitrateKbps;
  final Map<String, String> headers;
  final int contentLength;
  final String mimeType;
  final bool requiresProxy;
  final double? loudnessDb;
}

class _CachedStreamEntry {
  _CachedStreamEntry(this.stream, this.expiresAt);

  final ResolvedAudioStream stream;
  final DateTime expiresAt;
}

class _CachedSongListEntry {
  _CachedSongListEntry(this.songs, this.expiresAt);

  final List<Song> songs;
  final DateTime expiresAt;

  bool get isValid => DateTime.now().isBefore(expiresAt);
}

typedef FallbackManifestFetcher = Future<StreamManifest> Function(
  String videoId,
  List<YoutubeApiClient> clients,
);

class YouTubeMusicService {
  YouTubeMusicService._internal()
      : _ownsProbeClient = true,
        _probeClient = http.Client(),
        localeNameProvider = null,
        _delayFn = _defaultDelay,
        _jitterFn = _defaultJitter,
        _fallbackClientTimeout = defaultFallbackClientTimeout,
        fallbackManifestFetcher = null;

  @visibleForTesting
  YouTubeMusicService.forTesting({
    http.Client? httpClient,
    this.localeNameProvider,
    Future<void> Function(Duration)? delayFn,
    double Function()? jitterFn,
    Duration? fallbackClientTimeout,
    this.fallbackManifestFetcher,
  })  : _ownsProbeClient = httpClient == null,
        _probeClient = httpClient ?? http.Client(),
        _delayFn = delayFn ?? _defaultDelay,
        _jitterFn = jitterFn ?? _defaultJitter,
        _fallbackClientTimeout =
            fallbackClientTimeout ?? defaultFallbackClientTimeout;

  static final YouTubeMusicService instance = YouTubeMusicService._internal();
  static final Random _rng = Random();

  static Future<void> _defaultDelay(Duration d) => Future<void>.delayed(d);
  static double _defaultJitter() => _rng.nextDouble();

  static const int _maxStreamCacheEntries = 64;
  static const int _maxQuickPicksCacheEntries = 24;
  static const Duration streamCacheTtl = Duration(minutes: 15);
  static const Duration defaultFallbackClientTimeout = Duration(seconds: 10);
  static const Duration maxBackoffDelay = Duration(seconds: 15);
  static const String _youtubeOrigin = 'https://www.youtube.com';

  static const String _visionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';

  YoutubeExplode? _ytClient;
  YoutubeExplode get _yt => _ytClient ??= YoutubeExplode();
  final bool _ownsProbeClient;
  final http.Client _probeClient;
  @visibleForTesting
  final String Function()? localeNameProvider;
  final Future<void> Function(Duration) _delayFn;
  final double Function() _jitterFn;
  final Duration _fallbackClientTimeout;
  @visibleForTesting
  final FallbackManifestFetcher? fallbackManifestFetcher;
  String? _visitorData;
  DateTime? _visitorDataExpiresAt;

  final Map<String, _CachedStreamEntry> _streamCache = {};
  final Map<String, _CachedSongListEntry> _quickPicksCache = {};

  static const Map<String, String> quickPickQueries = {
    'Top Hits': 'Top Music Hits official audio',
    'Workout': 'workout gym upbeat energy music mix',
    'Relax': 'chill relaxing acoustic music playlist',
    'Energize': 'feel good upbeat pop hits music',
    'Party': 'dance party hits remix official audio',
    'Focus': 'lofi focus study instrumental beats',
    'V-Pop': 'V-Pop nhạc trẻ hay nhất official audio',
    'Lo-Fi Chill': 'lofi chill beats to relax study',
    'Acoustic': 'acoustic ballad chill music',
    'EDM': 'electronic dance music mix',
  };

  static bool isYouTubeSong(Song song) => song.filePath.startsWith('ytm://');

  static String? extractVideoId(String filePath) {
    if (!filePath.startsWith('ytm://')) return null;
    final id = filePath.substring(6).trim();
    return id.isEmpty ? null : id;
  }

  /// Extracts `playerConfig.audioConfig.loudnessDb` (or `perceptualLoudnessDb`)
  /// from an InnerTube `/player` JSON response when present.
  static double? extractLoudnessDb(Map<String, dynamic> playerJson) {
    final playerConfig = playerJson['playerConfig'];
    if (playerConfig is! Map<String, dynamic>) return null;
    final audioConfig = playerConfig['audioConfig'];
    if (audioConfig is! Map<String, dynamic>) return null;
    final raw = audioConfig['loudnessDb'] ?? audioConfig['perceptualLoudnessDb'];
    if (raw is num && raw.isFinite) {
      return raw.toDouble();
    }
    return null;
  }

  static Song videoToSong(Video video) {
    final cleanAuthor = video.author.replaceAll(' - Topic', '').trim();
    return Song(
      id: 'ytm_${video.id.value}',
      title: video.title,
      artist: cleanAuthor.isEmpty ? 'YouTube Music' : cleanAuthor,
      album: 'YouTube Music',
      albumArtist: cleanAuthor.isEmpty ? 'YouTube Music' : cleanAuthor,
      genre: 'YouTube Music',
      year: video.uploadDate?.year ?? 0,
      trackNumber: 0,
      discNumber: 0,
      duration: video.duration?.inMilliseconds ?? 0,
      filePath: 'ytm://${video.id.value}',
      fileName: '${video.id.value}.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: video.thumbnails.highResUrl,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  Future<List<Song>> searchTracks(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final searchList = await _yt.search.search(trimmed);
    final results = <Song>[];
    for (final video in searchList) {
      if (video.isLive) continue;
      results.add(videoToSong(video));
      if (results.length >= limit) break;
    }
    return results;
  }

  void _cacheStream(String key, ResolvedAudioStream stream) {
    final now = DateTime.now();
    _streamCache.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
    _streamCache.remove(key);
    _streamCache[key] = _CachedStreamEntry(
      stream,
      now.add(streamCacheTtl),
    );
    while (_streamCache.length > _maxStreamCacheEntries) {
      _streamCache.remove(_streamCache.keys.first);
    }
  }

  void invalidateStreamCache([String? videoId]) {
    if (videoId == null) {
      _streamCache.clear();
      return;
    }
    _streamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
  }

  void clearCaches() {
    _visitorData = null;
    _visitorDataExpiresAt = null;
    _streamCache.clear();
    _quickPicksCache.clear();
  }

  Future<List<Song>> getQuickPicks(String category) async {
    final cached = _quickPicksCache[category];
    if (cached != null && cached.isValid) {
      // Refresh LRU position
      _quickPicksCache.remove(category);
      _quickPicksCache[category] = cached;
      return cached.songs;
    }
    final query = quickPickQueries[category] ?? '$category music';
    final songs = await searchTracks(query, limit: 15);
    _quickPicksCache.removeWhere((_, entry) => !entry.isValid);
    _quickPicksCache.remove(category);
    _quickPicksCache[category] = _CachedSongListEntry(
      songs,
      DateTime.now().add(const Duration(minutes: 15)),
    );
    while (_quickPicksCache.length > _maxQuickPicksCacheEntries) {
      _quickPicksCache.remove(_quickPicksCache.keys.first);
    }
    return songs;
  }

  Future<List<Song>> getRelatedSongs(String videoId, {int limit = 15}) async {
    final video = await _yt.videos.get(videoId);
    final related = await _yt.videos.getRelatedVideos(video);
    if (related == null) return const [];

    final results = <Song>[];
    for (final v in related) {
      if (v.isLive) continue;
      results.add(videoToSong(v));
      if (results.length >= limit) break;
    }
    return results;
  }

  /// Normalizes a locale tag (e.g. `vi_VN`, `en-GB`) to InnerTube `(hl, gl)`.
  static ({String hl, String gl}) resolveLocale({
    String? localeName,
    String? hlOverride,
    String? glOverride,
  }) {
    final raw = (localeName ?? Platform.localeName).trim();
    var hl = 'en';
    var gl = 'US';

    if (raw.isNotEmpty) {
      final clean = raw.split('.').first;
      final parts = clean
          .split(RegExp(r'[-_]'))
          .where((part) => part.isNotEmpty)
          .toList(growable: false);
      if (parts.isNotEmpty && RegExp(r'^[a-zA-Z]{2,3}$').hasMatch(parts[0])) {
        hl = parts[0].toLowerCase();
      }
      if (parts.length >= 2) {
        final regionCandidate = parts.last;
        if (RegExp(r'^[a-zA-Z]{2}$').hasMatch(regionCandidate)) {
          gl = regionCandidate.toUpperCase();
        }
      }
    }

    if (hlOverride != null && RegExp(r'^[a-zA-Z]{2,3}$').hasMatch(hlOverride.trim())) {
      hl = hlOverride.trim().toLowerCase();
    }
    if (glOverride != null && RegExp(r'^[a-zA-Z]{2}$').hasMatch(glOverride.trim())) {
      gl = glOverride.trim().toUpperCase();
    }
    return (hl: hl, gl: gl);
  }

  static Duration? parseRetryAfter(String? rawHeader) {
    if (rawHeader == null) return null;
    final trimmed = rawHeader.trim();
    if (trimmed.isEmpty) return null;
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      if (seconds <= 0) return Duration.zero;
      final clamped = Duration(seconds: seconds);
      return clamped > maxBackoffDelay ? maxBackoffDelay : clamped;
    }
    try {
      final parsedDate = HttpDate.parse(trimmed).toUtc();
      final diff = parsedDate.difference(DateTime.now().toUtc());
      if (diff <= Duration.zero) return Duration.zero;
      return diff > maxBackoffDelay ? maxBackoffDelay : diff;
    } catch (_) {
      return null;
    }
  }

  Future<ResolvedAudioStream> resolveAudioStream(
    String videoId, {
    StreamQuality quality = StreamQuality.high,
    bool forceRefresh = false,
    YouTubeAccountSession? session,
    String? hl,
    String? gl,
  }) async {
    final activeSession =
        (session != null && session.isValid) ? session : null;
    final locale = resolveLocale(
      localeName: localeNameProvider?.call(),
      hlOverride: hl,
      glOverride: gl,
    );
    final authScope = activeSession != null ? 'auth' : 'anon';
    final cacheKey =
        '${videoId}_${quality.name}_${authScope}_${locale.hl}_${locale.gl}';
    if (forceRefresh) {
      _streamCache.remove(cacheKey);
    } else {
      final cached = _streamCache[cacheKey];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        _streamCache.remove(cacheKey);
        _streamCache[cacheKey] = cached;
        return cached.stream;
      }
    }

    final skipProbe = Platform.environment.containsKey('FLUTTER_TEST');

    if (activeSession != null) {
      try {
        final authedResolved = await _resolveViaVisionOs(
          videoId,
          quality,
          skipProbe: skipProbe,
          session: activeSession,
          hl: locale.hl,
          gl: locale.gl,
        );
        if (authedResolved != null) {
          _cacheStream(cacheKey, authedResolved);
          return authedResolved;
        }
      } on YouTubeStreamException catch (e) {
        if (e.statusCode != 401 && e.statusCode != 403 && e.isFailFast) {
          rethrow;
        }
      }
    }

    final visionResolved = await _resolveViaVisionOs(
      videoId,
      quality,
      skipProbe: skipProbe,
      hl: locale.hl,
      gl: locale.gl,
    );
    if (visionResolved != null) {
      _cacheStream(cacheKey, visionResolved);
      return visionResolved;
    }

    final clientFallbackOrder = <List<YoutubeApiClient>>[
      [YoutubeApiClient.androidSdkless],
      [YoutubeApiClient.android],
      [YoutubeApiClient.ios],
      [YoutubeApiClient.androidVr],
      [YoutubeApiClient.tv],
    ];

    Object? lastError;
    var sawTimeout = false;

    for (final clients in clientFallbackOrder) {
      try {
        final fetcher = fallbackManifestFetcher;
        final manifest = await (fetcher != null
                ? fetcher(videoId, clients)
                : _yt.videos.streamsClient.getManifest(
                    videoId,
                    ytClients: clients,
                  ))
            .timeout(_fallbackClientTimeout);
        final List<StreamInfo> sorted = manifest.audioOnly.isNotEmpty
            ? manifest.audioOnly.sortByBitrate()
            : manifest.muxed.sortByBitrate();
        if (sorted.isEmpty) continue;

        final candidates = _orderByQuality(sorted, quality);
        final clientInfo = clients.first.payload['context']?['client'];
        final ua = clientInfo is Map ? clientInfo['userAgent'] as String? : null;
        final headers = <String, String>{
          if (ua != null && ua.trim().isNotEmpty) 'User-Agent': ua.trim(),
        };

        for (final candidate in candidates) {
          final playable = skipProbe ||
              await _probeStreamUrl(candidate.url, headers: headers);
          if (!playable) continue;

          final containerName = candidate.container.name.toLowerCase();
          final resolved = ResolvedAudioStream(
            url: candidate.url.toString(),
            format: candidate.container.name.toUpperCase(),
            bitrateKbps: candidate.bitrate.kiloBitsPerSecond.round(),
            headers: headers,
            contentLength: candidate.size.totalBytes,
            mimeType: containerName == 'webm' ? 'audio/webm' : 'audio/mp4',
            requiresProxy: true,
          );
          _cacheStream(cacheKey, resolved);
          return resolved;
        }
      } on TimeoutException catch (e) {
        sawTimeout = true;
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }

    if (sawTimeout && lastError is TimeoutException) {
      throw YouTubeStreamException(
        type: YouTubePlayabilityError.timeout,
        message: 'Timed out resolving audio stream for $videoId.',
      );
    }

    throw lastError ??
        YouTubeStreamException(
          type: YouTubePlayabilityError.noPlayableStream,
          message: 'No playable audio stream available for video $videoId',
        );
  }

  static bool _isRetryableHttpStatus(int statusCode) =>
      statusCode == 429 ||
      statusCode == 500 ||
      statusCode == 502 ||
      statusCode == 503 ||
      statusCode == 504;

  Duration _computeBackoffDelay(int attempt, http.Response response) {
    final retryAfter = parseRetryAfter(response.headers['retry-after']);
    if (retryAfter != null) return retryAfter;
    final expMs = 400 * (1 << attempt);
    final jitterMs = (_jitterFn().clamp(0.0, 1.0) * 200).round();
    final total = Duration(milliseconds: expMs + jitterMs);
    return total > maxBackoffDelay ? maxBackoffDelay : total;
  }

  Future<http.Response> _postWithBackoff(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
    Duration timeout = const Duration(seconds: 10),
    int maxRetries = 2,
  }) async {
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      final resp = await _probeClient
          .post(uri, headers: headers, body: body)
          .timeout(timeout);
      if (!_isRetryableHttpStatus(resp.statusCode)) {
        return resp;
      }
      if (attempt < maxRetries) {
        final delay = _computeBackoffDelay(attempt, resp);
        if (delay > Duration.zero) {
          await _delayFn(delay);
        }
        continue;
      }
      if (resp.statusCode == 429) {
        throw YouTubeStreamException(
          type: YouTubePlayabilityError.rateLimited,
          message: 'YouTube Music rate-limited the request (HTTP 429).',
          statusCode: 429,
          retryAfter: parseRetryAfter(resp.headers['retry-after']),
        );
      }
      throw YouTubeStreamException(
        type: YouTubePlayabilityError.transientHttp,
        message: 'YouTube Music upstream failed (HTTP ${resp.statusCode}).',
        statusCode: resp.statusCode,
      );
    }
    throw const YouTubeStreamException(
      type: YouTubePlayabilityError.transientHttp,
      message: 'YouTube Music upstream retry budget exhausted.',
    );
  }

  YouTubeStreamException? _parsePlayabilityError(Map<String, dynamic> json) {
    final playability = json['playabilityStatus'];
    if (playability is! Map<String, dynamic>) return null;
    final status = (playability['status'] as String?)?.trim() ?? '';
    if (status == 'OK' || status.isEmpty) return null;

    var reason = (playability['reason'] as String?)?.trim();
    if (reason == null || reason.isEmpty) {
      final messages = playability['messages'];
      if (messages is List && messages.isNotEmpty) {
        reason = messages.first?.toString().trim();
      }
    }

    final lowerReason = (reason ?? '').toLowerCase();
    final type = switch (status) {
      'AGE_CHECK_REQUIRED' => YouTubePlayabilityError.ageRestricted,
      'LOGIN_REQUIRED' => (lowerReason.contains('age') ||
              lowerReason.contains('18') ||
              lowerReason.contains('inappropriate'))
          ? YouTubePlayabilityError.ageRestricted
          : YouTubePlayabilityError.loginRequired,
      'LIVE_STREAM_OFFLINE' => YouTubePlayabilityError.liveStreamOffline,
      _ => YouTubePlayabilityError.unplayable,
    };

    return YouTubeStreamException(
      type: type,
      playabilityStatus: status,
      reason: reason,
      message: (reason != null && reason.isNotEmpty)
          ? '$status: $reason'
          : 'Stream unavailable ($status)',
    );
  }

  Future<String?> _getVisitorData() async {
    final cached = _visitorData;
    final expiresAt = _visitorDataExpiresAt;
    if (cached != null &&
        cached.isNotEmpty &&
        expiresAt != null &&
        DateTime.now().isBefore(expiresAt)) {
      return cached;
    }

    try {
      final resp = await _probeClient
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false',
            ),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _visionOsUserAgent,
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'IOS',
                  'clientVersion': '20.10.4',
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final vd =
          (data['responseContext'] as Map<String, dynamic>?)?['visitorData']
              as String?;
      if (vd == null || vd.isEmpty) return null;
      _visitorData = vd;
      _visitorDataExpiresAt = DateTime.now().add(const Duration(minutes: 30));
      return vd;
    } catch (_) {
      return null;
    }
  }

  Future<ResolvedAudioStream?> _resolveViaVisionOs(
    String videoId,
    StreamQuality quality, {
    required bool skipProbe,
    YouTubeAccountSession? session,
    String hl = 'en',
    String gl = 'US',
  }) async {
    try {
      String visitorData = session?.visitorData.trim() ?? '';
      if (visitorData.isEmpty) {
        visitorData = (await _getVisitorData()) ?? '';
      }
      if (visitorData.isEmpty && session == null) return null;

      final headers = <String, String>{
        if (session != null && session.isValid)
          ...YouTubeAuthService.buildAuthHeaders(
            session,
            origin: _youtubeOrigin,
          ),
        'Content-Type': 'application/json',
        'User-Agent': _visionOsUserAgent,
        if (visitorData.isNotEmpty) 'X-Goog-Visitor-Id': visitorData,
      };

      final resp = await _postWithBackoff(
        Uri.parse(
          'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
        ),
        headers: headers,
        body: jsonEncode({
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {
              'clientName': 'VISIONOS',
              'clientVersion': '0.1',
              'osName': 'visionOS',
              'osVersion': '1.3.21O771',
              'deviceMake': 'Apple',
              'deviceModel': 'RealityDevice14,1',
              if (visitorData.isNotEmpty) 'visitorData': visitorData,
              'hl': hl,
              'gl': gl,
            },
          },
        }),
        timeout: const Duration(seconds: 10),
      );

      if (session != null && (resp.statusCode == 401 || resp.statusCode == 403)) {
        throw YouTubeStreamException(
          type: YouTubePlayabilityError.loginRequired,
          statusCode: resp.statusCode,
          message:
              'Authenticated YouTube player request unauthorized (${resp.statusCode}).',
        );
      }
      if (resp.statusCode != 200) return null;

      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final playabilityError = _parsePlayabilityError(json);
      if (playabilityError != null) {
        throw playabilityError;
      }

      final loudnessDb = extractLoudnessDb(json);

      final streamingData = json['streamingData'] as Map<String, dynamic>?;
      if (streamingData == null) return null;

      final rawFormats =
          (streamingData['adaptiveFormats'] as List<dynamic>?) ?? const [];
      final audioMaps = rawFormats
          .whereType<Map<String, dynamic>>()
          .where((f) {
            final mime = (f['mimeType'] as String?)?.toLowerCase() ?? '';
            final url = (f['url'] as String?) ?? '';
            return mime.startsWith('audio/') && url.isNotEmpty;
          })
          .toList()
        ..sort(
          (a, b) => (((a['bitrate'] as num?)?.toInt() ?? 0))
              .compareTo((b['bitrate'] as num?)?.toInt() ?? 0),
        );

      const cdnHeaders = {
        'User-Agent': _visionOsUserAgent,
        'Accept-Encoding': 'identity',
      };
      for (final f in _orderByQuality(audioMaps, quality)) {
        final rawUrl = f['url'] as String;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null) continue;

        final contentLength = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final bitrate = (f['bitrate'] as num?)?.toInt() ?? 128000;
        final mimeBase = ((f['mimeType'] as String?) ?? 'audio/mp4')
            .split(';')
            .first
            .trim()
            .toLowerCase();
        final format = mimeBase.contains('webm') ? 'WEBM' : 'MP4';

        if (!skipProbe) {
          final headOk = await _probeStreamUrl(uri, headers: cdnHeaders);
          if (!headOk) continue;
          if (contentLength > 2048) {
            final tailOk = await _probeStreamUrl(
              uri,
              headers: cdnHeaders,
              rangeHeader: 'bytes=${contentLength - 1024}-${contentLength - 1}',
            );
            if (!tailOk) continue;
          }
        }

        return ResolvedAudioStream(
          url: rawUrl,
          format: format,
          bitrateKbps: (bitrate / 1000).round(),
          headers: cdnHeaders,
          contentLength: contentLength,
          mimeType: mimeBase,
          requiresProxy: false,
          loudnessDb: loudnessDb,
        );
      }

      final hlsUrl = streamingData['hlsManifestUrl'] as String?;
      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        final hlsUri = Uri.tryParse(hlsUrl);
        if (hlsUri != null &&
            (skipProbe ||
                await _probeStreamUrl(
                  hlsUri,
                  headers: cdnHeaders,
                  rangeHeader: null,
                ))) {
          return ResolvedAudioStream(
            url: hlsUrl,
            format: 'HLS',
            bitrateKbps: 128,
            headers: cdnHeaders,
            contentLength: 0,
            mimeType: 'application/x-mpegURL',
            requiresProxy: false,
            loudnessDb: loudnessDb,
          );
        }
      }
      return null;
    } on YouTubeStreamException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  List<T> _orderByQuality<T>(
    List<T> sortedAscending,
    StreamQuality quality,
  ) {
    if (sortedAscending.length <= 1) return sortedAscending;
    return switch (quality) {
      StreamQuality.low => sortedAscending,
      StreamQuality.high => sortedAscending.reversed.toList(),
      StreamQuality.medium => [
          sortedAscending[sortedAscending.length ~/ 2],
          ...sortedAscending.reversed.where(
            (s) => s != sortedAscending[sortedAscending.length ~/ 2],
          ),
        ],
    };
  }

  Future<bool> _probeStreamUrl(
    Uri url, {
    required Map<String, String> headers,
    String? rangeHeader = 'bytes=0-1023',
  }) async {
    try {
      final req = http.Request('GET', url);
      if (rangeHeader != null && rangeHeader.isNotEmpty) {
        req.headers['Range'] = rangeHeader;
      }
      req.headers.addAll(headers);
      final resp = await _probeClient
          .send(req)
          .timeout(const Duration(seconds: 6));
      final ok = resp.statusCode == 200 || resp.statusCode == 206;
      await resp.stream.drain<void>().catchError((_) {});
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<void> _safeCloseSink(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {}
  }

  Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<int> _finalizePartFile(
    File partFile,
    File targetFile, {
    int expectedBytes = 0,
  }) async {
    if (!await partFile.exists()) {
      throw const HttpException('Downloaded file is missing');
    }
    final actualSize = await partFile.length();
    if (actualSize <= 0) {
      await _safeDeleteFile(partFile);
      throw const HttpException('Downloaded file is empty');
    }
    if (expectedBytes > 0 && actualSize != expectedBytes) {
      await _safeDeleteFile(partFile);
      throw HttpException(
        'Downloaded file size mismatch: expected $expectedBytes bytes, got $actualSize',
      );
    }
    if (Platform.isWindows && await targetFile.exists()) {
      await targetFile.delete();
    }
    await partFile.rename(targetFile.path);
    return actualSize;
  }

  Future<Song> downloadTrackToLocal(
    Song ytmSong, {
    void Function(double progress)? onProgress,
  }) async {
    final videoId = extractVideoId(ytmSong.filePath);
    if (videoId == null) {
      throw ArgumentError('Song is not a YouTube Music track');
    }

    final docsDir = await getApplicationDocumentsDirectory();
    final downloadsDir = Directory(p.join(docsDir.path, 'downloads'));
    if (!await downloadsDir.exists()) {
      await downloadsDir.create(recursive: true);
    }

    // Prefer direct full-stream URL from VISIONOS when available
    try {
      final resolved = await resolveAudioStream(
        videoId,
        quality: StreamQuality.high,
      );
      if (!resolved.requiresProxy && resolved.format != 'HLS') {
        final ext = resolved.format.toLowerCase() == 'webm' ? 'webm' : 'm4a';
        final filePath = p.join(downloadsDir.path, '$videoId.$ext');
        final file = File(filePath);
        final partFile = File('$filePath.part');
        await _safeDeleteFile(partFile);

        final req = http.Request('GET', Uri.parse(resolved.url));
        req.headers.addAll(resolved.headers);
        final resp = await _probeClient
            .send(req)
            .timeout(const Duration(seconds: 20));
        if (resp.statusCode == 200 || resp.statusCode == 206) {
          IOSink? sink = partFile.openWrite();
          final expectedBytes =
              (resp.contentLength != null && resp.contentLength! > 0)
                  ? resp.contentLength!
                  : (resp.statusCode == 200 ? resolved.contentLength : 0);
          final totalBytes = expectedBytes > 0
              ? expectedBytes
              : resolved.contentLength;
          var downloadedBytes = 0;
          try {
            await for (final chunk
                in resp.stream.timeout(const Duration(seconds: 30))) {
              sink.add(chunk);
              downloadedBytes += chunk.length;
              if (onProgress != null && totalBytes > 0) {
                onProgress((downloadedBytes / totalBytes).clamp(0.0, 1.0));
              }
            }
            await sink.flush();
            await sink.close();
            sink = null;
            final actualSize = await _finalizePartFile(
              partFile,
              file,
              expectedBytes: expectedBytes,
            );
            return ytmSong.copyWith(
              id: 'local_ytm_$videoId',
              filePath: filePath,
              fileName: '$videoId.$ext',
              format: ext.toUpperCase(),
              bitrate: resolved.bitrateKbps,
              fileSize: actualSize,
              dateAdded: DateTime.now(),
            );
          } catch (_) {
            await _safeCloseSink(sink);
            await _safeDeleteFile(partFile);
            rethrow;
          }
        }
        await resp.stream.drain<void>().catchError((_) {});
      }
    } catch (_) {
      // Fall through to youtube_explode_dart download fallback
    }

    final manifest = await _yt.videos.streamsClient
        .getManifest(videoId)
        .timeout(const Duration(seconds: 20));
    final audioStreams = manifest.audioOnly.sortByBitrate();
    if (audioStreams.isEmpty) {
      throw StateError('No downloadable audio stream for $videoId');
    }

    final streamInfo = audioStreams.last;
    final ext = streamInfo.container.name.toLowerCase();
    final filePath = p.join(downloadsDir.path, '$videoId.$ext');
    final file = File(filePath);
    final partFile = File('$filePath.part');
    await _safeDeleteFile(partFile);

    IOSink? sink = partFile.openWrite();
    final totalBytes = streamInfo.size.totalBytes;
    var downloadedBytes = 0;

    try {
      final stream = _yt.videos.streamsClient
          .get(streamInfo)
          .timeout(const Duration(seconds: 30));
      await for (final chunk in stream) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        if (onProgress != null && totalBytes > 0) {
          onProgress((downloadedBytes / totalBytes).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();
      sink = null;
      final actualSize = await _finalizePartFile(
        partFile,
        file,
        expectedBytes: totalBytes,
      );
      return ytmSong.copyWith(
        id: 'local_ytm_$videoId',
        filePath: filePath,
        fileName: '$videoId.$ext',
        format: ext.toUpperCase(),
        bitrate: streamInfo.bitrate.kiloBitsPerSecond.round(),
        fileSize: actualSize,
        dateAdded: DateTime.now(),
      );
    } catch (_) {
      await _safeCloseSink(sink);
      await _safeDeleteFile(partFile);
      rethrow;
    }
  }

  void dispose() {
    _streamCache.clear();
    _quickPicksCache.clear();
    _ytClient?.close();
    _ytClient = null;
    if (_ownsProbeClient) {
      _probeClient.close();
    }
  }
}
