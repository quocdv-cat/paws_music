import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../../models/song.dart';
import '../diagnostics/app_logger.dart';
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

class YouTubeCancelledException implements Exception {
  const YouTubeCancelledException([this.message = 'Request cancelled']);

  final String message;

  @override
  String toString() => message;
}

class YouTubeCancelToken {
  bool _isCancelled = false;
  final List<void Function()> _listeners = [];

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final listeners = List<void Function()>.from(_listeners);
    _listeners.clear();
    for (final cb in listeners) {
      try {
        cb();
      } catch (_) {}
    }
  }

  void addListener(void Function() listener) {
    if (_isCancelled) {
      try {
        listener();
      } catch (_) {}
      return;
    }
    _listeners.add(listener);
  }

  void throwIfCancelled() {
    if (_isCancelled) throw const YouTubeCancelledException();
  }
}

class DownloadStorageException implements Exception {
  const DownloadStorageException(this.message);

  final String message;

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
    this.expiresAt,
  });

  final String url;
  final String format;
  final int bitrateKbps;
  final Map<String, String> headers;
  final int contentLength;
  final String mimeType;
  final bool requiresProxy;
  final double? loudnessDb;
  final DateTime? expiresAt;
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
        fallbackManifestFetcher = null,
        downloadsDirectoryProvider = null,
        availableStorageBytesProvider = null,
        downloadQuotaBytesProvider = null;

  @visibleForTesting
  YouTubeMusicService.forTesting({
    http.Client? httpClient,
    this.localeNameProvider,
    Future<void> Function(Duration)? delayFn,
    double Function()? jitterFn,
    Duration? fallbackClientTimeout,
    this.fallbackManifestFetcher,
    this.downloadsDirectoryProvider,
    this.availableStorageBytesProvider,
    this.downloadQuotaBytesProvider,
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
  static const Duration defaultStreamExpirySafetyMargin = Duration(seconds: 120);
  static const Duration defaultFallbackClientTimeout = Duration(seconds: 10);
  static const Duration maxBackoffDelay = Duration(seconds: 15);
  static const int minFreeDiskSafetyBytes = 50 * 1024 * 1024;
  static const int defaultDownloadQuotaBytes = 2 * 1024 * 1024 * 1024;
  static const String downloadQuotaPrefsKey = 'ytm_offline_download_quota_bytes';
  static const MethodChannel _appUpdaterChannel =
      MethodChannel('com.example.paws_music/app_updater');
  static const String _youtubeOrigin = 'https://www.youtube.com';

  static final List<List<YoutubeApiClient>> _clientFallbackOrder =
      <List<YoutubeApiClient>>[
    [YoutubeApiClient.androidSdkless],
    [YoutubeApiClient.android],
    [YoutubeApiClient.ios],
    [YoutubeApiClient.androidVr],
    [YoutubeApiClient.tv],
  ];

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
  @visibleForTesting
  final Future<Directory> Function()? downloadsDirectoryProvider;
  @visibleForTesting
  final Future<int?> Function(String path)? availableStorageBytesProvider;
  @visibleForTesting
  final Future<int> Function()? downloadQuotaBytesProvider;

  String? _visitorData;
  DateTime? _visitorDataExpiresAt;

  final Map<String, _CachedStreamEntry> _streamCache = {};
  final Map<String, _CachedSongListEntry> _quickPicksCache = {};
  final Map<String, Future<Song>> _activeDownloads = {};

  @visibleForTesting
  int get streamCacheLengthForTest => _streamCache.length;

  @visibleForTesting
  int get quickPicksCacheLengthForTest => _quickPicksCache.length;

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

  /// Computes the effective cache expiration for a resolved stream URL using
  /// upstream `expire=` Unix timestamps or `expiresInSeconds` minus a safety
  /// margin, clamped to [maxTtl].
  static DateTime computeEffectiveStreamExpiry(
    String url, {
    int? expiresInSeconds,
    DateTime? now,
    Duration maxTtl = streamCacheTtl,
    Duration safetyMargin = defaultStreamExpirySafetyMargin,
  }) {
    final current = now ?? DateTime.now();
    var deadline = current.add(maxTtl);

    if (expiresInSeconds != null && expiresInSeconds > 0) {
      final fromRelative = current
          .add(Duration(seconds: expiresInSeconds))
          .subtract(safetyMargin);
      if (fromRelative.isBefore(deadline)) {
        deadline = fromRelative;
      }
    }

    final parsedUri = Uri.tryParse(url);
    final rawExpire = parsedUri?.queryParameters['expire'];
    if (rawExpire != null && rawExpire.isNotEmpty) {
      final epochSecs = int.tryParse(rawExpire);
      if (epochSecs != null && epochSecs > 0) {
        final fromEpoch = DateTime.fromMillisecondsSinceEpoch(
          epochSecs * 1000,
          isUtc: true,
        ).toLocal().subtract(safetyMargin);
        if (fromEpoch.isBefore(deadline)) {
          deadline = fromEpoch;
        }
      }
    }

    return deadline;
  }

  /// Scores audio formats with Opus codec preference over equivalent-bitrate
  /// AAC while still preserving higher-bitrate Premium tiers (e.g. 256 kbps).
  static double computeAudioFormatScore({
    required int bitrateBps,
    required String mimeType,
    String? codecs,
  }) {
    final lowerMime = mimeType.toLowerCase();
    final lowerCodecs = (codecs ?? '').toLowerCase();
    final isOpus =
        lowerCodecs.contains('opus') || lowerMime.contains('audio/webm');
    return bitrateBps * (isOpus ? 1.25 : 1.0);
  }

  void sweepExpiredCaches() {
    final now = DateTime.now();
    _streamCache.removeWhere((_, entry) => !now.isBefore(entry.expiresAt));
    _quickPicksCache.removeWhere((_, entry) => !entry.isValid);
    if (_visitorDataExpiresAt != null && !now.isBefore(_visitorDataExpiresAt!)) {
      _visitorData = null;
      _visitorDataExpiresAt = null;
    }
  }

  void _cacheStream(String key, ResolvedAudioStream stream) {
    final now = DateTime.now();
    sweepExpiredCaches();
    final effectiveExpiry =
        stream.expiresAt ?? computeEffectiveStreamExpiry(stream.url, now: now);
    _streamCache.remove(key);
    if (!effectiveExpiry.isAfter(now)) {
      return;
    }
    _streamCache[key] = _CachedStreamEntry(stream, effectiveExpiry);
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
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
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
      sweepExpiredCaches();
      final cached = _streamCache[cacheKey];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        _streamCache.remove(cacheKey);
        _streamCache[cacheKey] = cached;
        return cached.stream;
      }
    }

    final skipProbe = Platform.environment.containsKey('FLUTTER_TEST');

    if (activeSession != null) {
      cancelToken?.throwIfCancelled();
      try {
        final authedResolved = await _resolveViaVisionOs(
          videoId,
          quality,
          skipProbe: skipProbe,
          session: activeSession,
          hl: locale.hl,
          gl: locale.gl,
          cancelToken: cancelToken,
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

    cancelToken?.throwIfCancelled();
    final visionResolved = await _resolveViaVisionOs(
      videoId,
      quality,
      skipProbe: skipProbe,
      hl: locale.hl,
      gl: locale.gl,
      cancelToken: cancelToken,
    );
    if (visionResolved != null) {
      _cacheStream(cacheKey, visionResolved);
      return visionResolved;
    }

    Object? lastError;
    var sawTimeout = false;

    for (final clients in _clientFallbackOrder) {
      cancelToken?.throwIfCancelled();
      try {
        final fetcher = fallbackManifestFetcher;
        final manifest = await (fetcher != null
                ? fetcher(videoId, clients)
                : _yt.videos.streamsClient.getManifest(
                    videoId,
                    ytClients: clients,
                  ))
            .timeout(_fallbackClientTimeout);
        cancelToken?.throwIfCancelled();
        final List<StreamInfo> sorted = manifest.audioOnly.isNotEmpty
            ? (manifest.audioOnly.toList()
              ..sort(
                (a, b) => computeAudioFormatScore(
                  bitrateBps: a.bitrate.bitsPerSecond,
                  mimeType: a.codec.mimeType,
                  codecs: a.codec.parameters['codecs'] ?? a.codec.toString(),
                ).compareTo(
                  computeAudioFormatScore(
                    bitrateBps: b.bitrate.bitsPerSecond,
                    mimeType: b.codec.mimeType,
                    codecs: b.codec.parameters['codecs'] ?? b.codec.toString(),
                  ),
                ),
              ))
            : manifest.muxed.sortByBitrate();
        if (sorted.isEmpty) continue;

        final candidates = _orderByQuality(sorted, quality);
        final clientInfo = clients.first.payload['context']?['client'];
        final ua = clientInfo is Map ? clientInfo['userAgent'] as String? : null;
        final headers = <String, String>{
          if (ua != null && ua.trim().isNotEmpty) 'User-Agent': ua.trim(),
        };

        for (final candidate in candidates) {
          cancelToken?.throwIfCancelled();
          if (!candidate.url.hasAuthority || candidate.url.host.isEmpty) {
            _logStreamDiag('fallback $videoId skipped hostless candidate url');
            continue;
          }
          final playable = skipProbe ||
              await _probeStreamUrl(candidate.url, headers: headers);
          if (!playable) continue;

          final urlStr = candidate.url.toString();
          final containerName = candidate.container.name.toLowerCase();
          final resolved = ResolvedAudioStream(
            url: urlStr,
            format: candidate.container.name.toUpperCase(),
            bitrateKbps: candidate.bitrate.kiloBitsPerSecond.round(),
            headers: headers,
            contentLength: candidate.size.totalBytes,
            mimeType: containerName == 'webm' ? 'audio/webm' : 'audio/mp4',
            requiresProxy: true,
            expiresAt: computeEffectiveStreamExpiry(urlStr),
          );
          _cacheStream(cacheKey, resolved);
          return resolved;
        }
        _logStreamDiag('fallback $videoId exhausted ${candidates.length} candidates for ${clients.first.payload['context']?['client']?['clientName']}');
      } on YouTubeCancelledException {
        rethrow;
      } on TimeoutException catch (e) {
        sawTimeout = true;
        lastError = e;
        _logStreamDiag('fallback $videoId timeout: ${e.runtimeType}');
      } catch (e) {
        lastError = e;
        _logStreamDiag('fallback $videoId err: ${e.runtimeType}: $e');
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
    YouTubeCancelToken? cancelToken,
  }) async {
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      cancelToken?.throwIfCancelled();
      final resp = await _probeClient
          .post(uri, headers: headers, body: body)
          .timeout(timeout);
      cancelToken?.throwIfCancelled();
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

  void _logStreamDiag(String message) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(AppLogger.w(message, tag: 'YTM-Stream'));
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
      if (resp.statusCode != 200) {
        _logStreamDiag('visitor_id HTTP ${resp.statusCode}');
        return null;
      }
      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final vd =
          (data['responseContext'] as Map<String, dynamic>?)?['visitorData']
              as String?;
      if (vd == null || vd.isEmpty) {
        _logStreamDiag('visitor_id missing visitorData in response');
        return null;
      }
      _visitorData = vd;
      _visitorDataExpiresAt = DateTime.now().add(const Duration(minutes: 30));
      return vd;
    } catch (e) {
      _logStreamDiag('visitor_id error: ${e.runtimeType}: $e');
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
    YouTubeCancelToken? cancelToken,
  }) async {
    try {
      cancelToken?.throwIfCancelled();
      String visitorData = session?.visitorData.trim() ?? '';
      if (visitorData.isEmpty) {
        visitorData = (await _getVisitorData()) ?? '';
      }
      if (visitorData.isEmpty && session == null) {
        _logStreamDiag('VisionOS $videoId skipped: empty visitorData');
        return null;
      }
      cancelToken?.throwIfCancelled();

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
        cancelToken: cancelToken,
      );

      if (session != null && (resp.statusCode == 401 || resp.statusCode == 403)) {
        throw YouTubeStreamException(
          type: YouTubePlayabilityError.loginRequired,
          statusCode: resp.statusCode,
          message:
              'Authenticated YouTube player request unauthorized (${resp.statusCode}).',
        );
      }
      if (resp.statusCode != 200) {
        _logStreamDiag('VisionOS $videoId player HTTP ${resp.statusCode}');
        return null;
      }

      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final playabilityError = _parsePlayabilityError(json);
      if (playabilityError != null) {
        throw playabilityError;
      }

      final loudnessDb = extractLoudnessDb(json);

      final streamingData = json['streamingData'] as Map<String, dynamic>?;
      if (streamingData == null) {
        _logStreamDiag('VisionOS $videoId streamingData is null');
        return null;
      }
      final expiresInSeconds =
          int.tryParse('${streamingData['expiresInSeconds'] ?? ''}');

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
        ..sort((a, b) {
          final scoreA = computeAudioFormatScore(
            bitrateBps: (a['bitrate'] as num?)?.toInt() ?? 0,
            mimeType: (a['mimeType'] as String?) ?? '',
          );
          final scoreB = computeAudioFormatScore(
            bitrateBps: (b['bitrate'] as num?)?.toInt() ?? 0,
            mimeType: (b['mimeType'] as String?) ?? '',
          );
          return scoreA.compareTo(scoreB);
        });

      if (audioMaps.isEmpty) {
        _logStreamDiag(
          'VisionOS $videoId audioMaps empty (rawFormats=${rawFormats.length})',
        );
      }

      const cdnHeaders = {
        'User-Agent': _visionOsUserAgent,
        'Accept-Encoding': 'identity',
      };
      var lastProbeFail = 'none';
      for (final f in _orderByQuality(audioMaps, quality)) {
        cancelToken?.throwIfCancelled();
        final rawUrl = f['url'] as String;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
          lastProbeFail = 'invalid_uri';
          continue;
        }

        final contentLength = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final bitrate = (f['bitrate'] as num?)?.toInt() ?? 128000;
        final mimeBase = ((f['mimeType'] as String?) ?? 'audio/mp4')
            .split(';')
            .first
            .trim()
            .toLowerCase();
        final format = mimeBase.contains('webm') ? 'WEBM' : 'MP4';

        if (!skipProbe) {
          final headProbe = await _probeStreamDetail(uri, headers: cdnHeaders);
          if (!headProbe.ok) {
            lastProbeFail = 'head:${headProbe.detail}';
            continue;
          }
          if (contentLength > 2048) {
            final tailProbe = await _probeStreamDetail(
              uri,
              headers: cdnHeaders,
              rangeHeader: 'bytes=${contentLength - 1024}-${contentLength - 1}',
            );
            if (!tailProbe.ok) {
              lastProbeFail = 'tail:${tailProbe.detail}';
              continue;
            }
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
          expiresAt: computeEffectiveStreamExpiry(
            rawUrl,
            expiresInSeconds: expiresInSeconds,
          ),
        );
      }

      final hlsUrl = streamingData['hlsManifestUrl'] as String?;
      var hlsFail = 'absent';
      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        cancelToken?.throwIfCancelled();
        final hlsUri = Uri.tryParse(hlsUrl);
        if (hlsUri != null && hlsUri.hasAuthority && hlsUri.host.isNotEmpty) {
          final hlsProbe = skipProbe
              ? (ok: true, detail: 'skip')
              : await _probeStreamDetail(
                  hlsUri,
                  headers: cdnHeaders,
                  rangeHeader: null,
                );
          if (hlsProbe.ok) {
            return ResolvedAudioStream(
              url: hlsUrl,
              format: 'HLS',
              bitrateKbps: 128,
              headers: cdnHeaders,
              contentLength: 0,
              mimeType: 'application/x-mpegURL',
              requiresProxy: false,
              loudnessDb: loudnessDb,
              expiresAt: computeEffectiveStreamExpiry(
                hlsUrl,
                expiresInSeconds: expiresInSeconds,
              ),
            );
          }
          hlsFail = hlsProbe.detail;
        } else {
          hlsFail = 'invalid_uri';
        }
      }
      _logStreamDiag(
        'VisionOS $videoId returned null: tried=${audioMaps.length} probe=$lastProbeFail hls=$hlsFail',
      );
      return null;
    } on YouTubeCancelledException {
      rethrow;
    } on YouTubeStreamException {
      rethrow;
    } catch (e) {
      _logStreamDiag('VisionOS $videoId exception: ${e.runtimeType}: $e');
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

  Future<({bool ok, String detail})> _probeStreamDetail(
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
      return (ok: ok, detail: 'HTTP_${resp.statusCode}');
    } catch (e) {
      return (ok: false, detail: '${e.runtimeType}');
    }
  }

  Future<bool> _probeStreamUrl(
    Uri url, {
    required Map<String, String> headers,
    String? rangeHeader = 'bytes=0-1023',
  }) async {
    final result = await _probeStreamDetail(
      url,
      headers: headers,
      rangeHeader: rangeHeader,
    );
    return result.ok;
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

  Future<Directory> _getDownloadsDirectory() async {
    if (downloadsDirectoryProvider != null) {
      return downloadsDirectoryProvider!();
    }
    final docsDir = await getApplicationDocumentsDirectory();
    return Directory(p.join(docsDir.path, 'downloads'));
  }

  Future<int?> _getAvailableStorageBytes(String path) async {
    if (availableStorageBytesProvider != null) {
      return availableStorageBytesProvider!(path);
    }
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    try {
      return await _appUpdaterChannel.invokeMethod<int>(
        'getAvailableStorageBytes',
        <String, dynamic>{'path': path},
      );
    } catch (_) {
      return null;
    }
  }

  Future<int> _getDownloadQuotaBytes() async {
    if (downloadQuotaBytesProvider != null) {
      return downloadQuotaBytesProvider!();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(downloadQuotaPrefsKey) ?? defaultDownloadQuotaBytes;
    } catch (_) {
      return defaultDownloadQuotaBytes;
    }
  }

  Future<int> _computeDirectoryUsageBytes(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  Future<void> _ensureDownloadStorageCapacity(
    Directory downloadsDir, {
    required int additionalBytesNeeded,
  }) async {
    final safeAdditional = additionalBytesNeeded < 0 ? 0 : additionalBytesNeeded;
    final freeBytes = await _getAvailableStorageBytes(downloadsDir.path);
    if (freeBytes != null &&
        freeBytes < safeAdditional + minFreeDiskSafetyBytes) {
      throw const DownloadStorageException(
        'Insufficient device storage for offline download (minimum 50 MB buffer required).',
      );
    }

    final quotaBytes = await _getDownloadQuotaBytes();
    if (quotaBytes > 0) {
      final currentUsage = await _computeDirectoryUsageBytes(downloadsDir);
      if (currentUsage + safeAdditional > quotaBytes) {
        throw const DownloadStorageException(
          'Offline download storage quota exceeded.',
        );
      }
    }
  }

  /// Removes orphaned `.part` download files that are not part of an active
  /// download and exceed [maxAge]. Returns the number of files deleted.
  Future<int> cleanupOrphanPartFiles({
    Duration maxAge = const Duration(hours: 24),
  }) async {
    var deleted = 0;
    try {
      final downloadsDir = await _getDownloadsDirectory();
      if (!await downloadsDir.exists()) return 0;
      final cutoff = DateTime.now().subtract(maxAge);
      await for (final entity in downloadsDir.list(recursive: true, followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.part')) continue;
        final baseName = p.basenameWithoutExtension(
          p.basenameWithoutExtension(entity.path),
        );
        if (_activeDownloads.containsKey(baseName)) continue;
        try {
          final stat = await entity.stat();
          if (maxAge == Duration.zero || stat.modified.isBefore(cutoff)) {
            await entity.delete();
            deleted++;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return deleted;
  }

  Future<String?> _saveOfflineArtwork(
    String? rawUrl,
    String videoId,
    Directory downloadsDir,
  ) async {
    final url = rawUrl?.trim();
    if (url == null ||
        (!url.startsWith('https://') && !url.startsWith('http://'))) {
      return url;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return url;

    final artDir = Directory(p.join(downloadsDir.path, 'art'));
    if (!await artDir.exists()) {
      await artDir.create(recursive: true);
    }
    final targetFile = File(p.join(artDir.path, '$videoId.jpg'));
    if (await targetFile.exists() && (await targetFile.length()) > 0) {
      return targetFile.path;
    }

    final partFile = File('${targetFile.path}.part');
    await _safeDeleteFile(partFile);
    try {
      final resp = await _probeClient.get(uri).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200 &&
          resp.bodyBytes.isNotEmpty &&
          resp.bodyBytes.length <= 5 * 1024 * 1024) {
        await partFile.writeAsBytes(resp.bodyBytes, flush: true);
        if (Platform.isWindows && await targetFile.exists()) {
          await targetFile.delete();
        }
        await partFile.rename(targetFile.path);
        return targetFile.path;
      }
    } catch (_) {
      await _safeDeleteFile(partFile);
    }
    return url;
  }

  Future<Song> downloadTrackToLocal(
    Song ytmSong, {
    void Function(double progress)? onProgress,
    StreamQuality quality = StreamQuality.high,
    YouTubeAccountSession? session,
    YouTubeCancelToken? cancelToken,
  }) async {
    final videoId = extractVideoId(ytmSong.filePath);
    if (videoId == null) {
      throw ArgumentError('Song is not a YouTube Music track');
    }
    cancelToken?.throwIfCancelled();

    final existing = _activeDownloads[videoId];
    if (existing != null) {
      final song = await existing;
      cancelToken?.throwIfCancelled();
      return song;
    }

    final future = _executeDownloadTrackToLocal(
      ytmSong,
      videoId,
      onProgress: onProgress,
      quality: quality,
      session: session,
      cancelToken: cancelToken,
    );
    _activeDownloads[videoId] = future;
    try {
      return await future;
    } finally {
      if (identical(_activeDownloads[videoId], future)) {
        _activeDownloads.remove(videoId);
      }
    }
  }

  Future<Song> _executeDownloadTrackToLocal(
    Song ytmSong,
    String videoId, {
    void Function(double progress)? onProgress,
    StreamQuality quality = StreamQuality.high,
    YouTubeAccountSession? session,
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final downloadsDir = await _getDownloadsDirectory();
    if (!await downloadsDir.exists()) {
      await downloadsDir.create(recursive: true);
    }

    await _ensureDownloadStorageCapacity(downloadsDir, additionalBytesNeeded: 0);

    // Prefer direct full-stream URL from VISIONOS (or resolved stream) first
    try {
      final resolved = await resolveAudioStream(
        videoId,
        quality: quality,
        session: session,
        cancelToken: cancelToken,
      );
      if (!resolved.requiresProxy && resolved.format != 'HLS') {
        cancelToken?.throwIfCancelled();
        final ext = resolved.format.toLowerCase() == 'webm' ? 'webm' : 'm4a';
        final filePath = p.join(downloadsDir.path, '$videoId.$ext');
        final file = File(filePath);
        final partFile = File('$filePath.part');
        final existingLen =
            await partFile.exists() ? await partFile.length() : 0;

        await _ensureDownloadStorageCapacity(
          downloadsDir,
          additionalBytesNeeded: resolved.contentLength > existingLen
              ? resolved.contentLength - existingLen
              : 0,
        );

        final req = http.Request('GET', Uri.parse(resolved.url));
        req.headers.addAll(resolved.headers);
        if (existingLen > 0) {
          req.headers['Range'] = 'bytes=$existingLen-';
        }
        final resp = await _probeClient
            .send(req)
            .timeout(const Duration(seconds: 20));
        cancelToken?.throwIfCancelled();

        if (resp.statusCode == 200 || resp.statusCode == 206) {
          final isResume = resp.statusCode == 206 && existingLen > 0;
          final remainingLen =
              (resp.contentLength != null && resp.contentLength! > 0)
                  ? resp.contentLength!
                  : 0;
          final expectedTotal = isResume
              ? (remainingLen > 0
                  ? existingLen + remainingLen
                  : resolved.contentLength)
              : (remainingLen > 0 ? remainingLen : resolved.contentLength);

          await _ensureDownloadStorageCapacity(
            downloadsDir,
            additionalBytesNeeded:
                expectedTotal > existingLen ? expectedTotal - existingLen : 0,
          );

          IOSink? sink = partFile.openWrite(
            mode: isResume ? FileMode.append : FileMode.write,
          );
          var downloadedBytes = isResume ? existingLen : 0;
          try {
            await for (final chunk
                in resp.stream.timeout(const Duration(seconds: 30))) {
              cancelToken?.throwIfCancelled();
              sink.add(chunk);
              downloadedBytes += chunk.length;
              if (onProgress != null && expectedTotal > 0) {
                onProgress((downloadedBytes / expectedTotal).clamp(0.0, 1.0));
              }
            }
            await sink.flush();
            await sink.close();
            sink = null;
            final actualSize = await _finalizePartFile(
              partFile,
              file,
              expectedBytes: expectedTotal,
            );
            final localArtPath = await _saveOfflineArtwork(
              ytmSong.artworkPath,
              videoId,
              downloadsDir,
            );
            return ytmSong.copyWith(
              id: 'local_ytm_$videoId',
              filePath: filePath,
              fileName: '$videoId.$ext',
              format: ext.toUpperCase(),
              bitrate: resolved.bitrateKbps,
              fileSize: actualSize,
              artworkPath: localArtPath,
              dateAdded: DateTime.now(),
            );
          } on YouTubeCancelledException {
            await _safeCloseSink(sink);
            rethrow;
          } catch (_) {
            await _safeCloseSink(sink);
            await _safeDeleteFile(partFile);
            rethrow;
          }
        }
        await resp.stream.drain<void>().catchError((_) {});
      }
    } on YouTubeCancelledException {
      rethrow;
    } on DownloadStorageException {
      rethrow;
    } catch (_) {
      // Fall through to multi-client youtube_explode_dart download fallback
    }

    StreamInfo? selectedStream;
    for (final clients in _clientFallbackOrder) {
      cancelToken?.throwIfCancelled();
      try {
        final fetcher = fallbackManifestFetcher;
        final manifest = await (fetcher != null
                ? fetcher(videoId, clients)
                : _yt.videos.streamsClient.getManifest(
                    videoId,
                    ytClients: clients,
                  ))
            .timeout(_fallbackClientTimeout);
        final audioStreams = manifest.audioOnly.isNotEmpty
            ? (manifest.audioOnly.toList()
              ..sort(
                (a, b) => computeAudioFormatScore(
                  bitrateBps: a.bitrate.bitsPerSecond,
                  mimeType: a.codec.mimeType,
                  codecs: a.codec.parameters['codecs'] ?? a.codec.toString(),
                ).compareTo(
                  computeAudioFormatScore(
                    bitrateBps: b.bitrate.bitsPerSecond,
                    mimeType: b.codec.mimeType,
                    codecs: b.codec.parameters['codecs'] ?? b.codec.toString(),
                  ),
                ),
              ))
            : const <StreamInfo>[];
        if (audioStreams.isEmpty) continue;
        selectedStream = _orderByQuality(audioStreams, quality).first;
        break;
      } on YouTubeCancelledException {
        rethrow;
      } catch (_) {}
    }

    if (selectedStream == null) {
      throw StateError('No downloadable audio stream for $videoId');
    }

    final ext = selectedStream.container.name.toLowerCase();
    final filePath = p.join(downloadsDir.path, '$videoId.$ext');
    final file = File(filePath);
    final partFile = File('$filePath.part');
    await _safeDeleteFile(partFile);

    final totalBytes = selectedStream.size.totalBytes;
    await _ensureDownloadStorageCapacity(
      downloadsDir,
      additionalBytesNeeded: totalBytes,
    );

    IOSink? sink = partFile.openWrite();
    var downloadedBytes = 0;

    try {
      final stream = _yt.videos.streamsClient
          .get(selectedStream)
          .timeout(const Duration(seconds: 30));
      await for (final chunk in stream) {
        cancelToken?.throwIfCancelled();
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
      final localArtPath = await _saveOfflineArtwork(
        ytmSong.artworkPath,
        videoId,
        downloadsDir,
      );
      return ytmSong.copyWith(
        id: 'local_ytm_$videoId',
        filePath: filePath,
        fileName: '$videoId.$ext',
        format: ext.toUpperCase(),
        bitrate: selectedStream.bitrate.kiloBitsPerSecond.round(),
        fileSize: actualSize,
        artworkPath: localArtPath,
        dateAdded: DateTime.now(),
      );
    } on YouTubeCancelledException {
      await _safeCloseSink(sink);
      rethrow;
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
