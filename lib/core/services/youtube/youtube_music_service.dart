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
import 'youtube_challenge_solver.dart';
import 'youtube_innertube_service.dart';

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
    this.durationMs = 0,
    this.artworkUrl,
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
  final int durationMs;
  final String? artworkUrl;
  final DateTime? expiresAt;
}

class ResolvedVideoStream {
  const ResolvedVideoStream({
    required this.url,
    required this.width,
    required this.height,
    this.expiresAt,
    this.headers = const {},
    this.mimeType = 'video/mp4',
    this.contentLength,
    this.isMuxed = false,
  });

  final String url;
  final int width;
  final int height;
  final DateTime? expiresAt;
  final Map<String, String> headers;
  final String mimeType;
  final int? contentLength;
  final bool isMuxed;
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

class _SolverExecutionException implements Exception {
  const _SolverExecutionException(this.cause);
  final Object cause;

  @override
  String toString() => '_SolverExecutionException($cause)';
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
        _nowFn = DateTime.now,
        _fallbackClientTimeout = defaultFallbackClientTimeout,
        fallbackManifestFetcher = null,
        downloadsDirectoryProvider = null,
        availableStorageBytesProvider = null,
        downloadQuotaBytesProvider = null,
        localDurationProber = null,
        challengeSolver = MethodChannelYouTubeChallengeSolver(),
        isPremiumResolver = null,
        clientVersionProvider = null,
        awaitReadyPollInterval = defaultAwaitReadyPollInterval,
        awaitReadyTimeout = defaultAwaitReadyTimeout;

  @visibleForTesting
  YouTubeMusicService.forTesting({
    http.Client? httpClient,
    this.localeNameProvider,
    Future<void> Function(Duration)? delayFn,
    double Function()? jitterFn,
    DateTime Function()? nowFn,
    Duration? fallbackClientTimeout,
    this.fallbackManifestFetcher,
    this.downloadsDirectoryProvider,
    this.availableStorageBytesProvider,
    this.downloadQuotaBytesProvider,
    this.localDurationProber,
    this.challengeSolver,
    this.isPremiumResolver,
    this.clientVersionProvider,
    this.awaitReadyPollInterval = defaultAwaitReadyPollInterval,
    this.awaitReadyTimeout = defaultAwaitReadyTimeout,
  })  : _ownsProbeClient = httpClient == null,
        _probeClient = httpClient ?? http.Client(),
        _delayFn = delayFn ?? _defaultDelay,
        _jitterFn = jitterFn ?? _defaultJitter,
        _nowFn = nowFn ?? DateTime.now,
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
  static const Duration defaultAwaitReadyPollInterval =
      Duration(milliseconds: 500);
  static const Duration defaultAwaitReadyTimeout = Duration(seconds: 10);
  static const Duration maxBackoffDelay = Duration(seconds: 15);
  static const List<int> premiumItagPriority = [774, 141, 251, 140];
  static const int minFreeDiskSafetyBytes = 50 * 1024 * 1024;
  static const int defaultDownloadQuotaBytes = 2 * 1024 * 1024 * 1024;
  static const String downloadQuotaPrefsKey = 'ytm_offline_download_quota_bytes';
  static const MethodChannel _appUpdaterChannel =
      MethodChannel('com.example.paws_music/app_updater');
  static const MethodChannel _mediaScannerChannel =
      MethodChannel('com.example.paws_music/media_scanner');
  static const String _youtubeOrigin = 'https://www.youtube.com';

  static final List<List<YoutubeApiClient>> _clientFallbackOrder =
      <List<YoutubeApiClient>>[
    [YoutubeApiClient.androidSdkless],
    [YoutubeApiClient.android],
    [YoutubeApiClient.ios],
    [YoutubeApiClient.androidVr],
    [YoutubeApiClient.tv],
  ];

  static const String _visionOsClientName = 'VISIONOS';
  static const String _visionOsClientNameId = '101';
  static const String _visionOsClientVersion = '1.02';
  static const String _visionOsOsName = 'visionOS';
  static const String _visionOsOsVersion = '26.5.23O471';
  static const String _visionOsDeviceMake = 'Apple';
  static const String _visionOsDeviceModel = 'RealityDevice17,1';
  static const String _visionOsUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';

  static const String _iosProducerClientName = 'IOS_PRODUCER';
  static const String _iosProducerClientNameId = '92';
  static const String _iosProducerClientVersion = '0.147.945';
  static const String _iosProducerOsName = 'iPhone';
  static const String _iosProducerOsVersion = '18.3.2.22D82';
  static const String _iosProducerDeviceMake = 'Apple';
  static const String _iosProducerDeviceModel = 'iPhone16,2';
  static const String _iosProducerUserAgent =
      'com.google.ios.youtubeproducer/0.147.945 '
      '(iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

  static const String _webRemixClientName = 'WEB_REMIX';
  static const String _webRemixClientNameId = '67';
  static const String _webRemixUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const String _tvHtml5ClientName = 'TVHTML5';
  static const String _tvHtml5ClientNameId = '7';
  static const String _tvHtml5ClientVersion = '5.20260707';
  static const String _tvHtml5DeviceMake = 'Samsung';
  static const String _tvHtml5DeviceModel = 'UKS9800';
  static const String _tvHtml5OsName = 'Tizen';
  static const String _tvHtml5OsVersion = '2.4.0';
  static const String _tvHtml5UserAgent =
      'Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 '
      '(KHTML, like Gecko) Version/2.4.0 TV Safari/538.1';

  /// Protobuf byte sequence `\x05acont\x12\x08original` inside base64url `xtags`.
  static const List<int> _originalAudioXtagsMarker = <int>[
    0x05, 0x61, 0x63, 0x6f, 0x6e, 0x74, // \x05acont
    0x12, 0x08, // \x12\x08
    0x6f, 0x72, 0x69, 0x67, 0x69, 0x6e, 0x61, 0x6c, // original
  ];

  YoutubeExplode? _ytClient;
  YoutubeExplode get _yt => _ytClient ??= YoutubeExplode();
  final bool _ownsProbeClient;
  final http.Client _probeClient;
  @visibleForTesting
  final String Function()? localeNameProvider;
  final Future<void> Function(Duration) _delayFn;
  final double Function() _jitterFn;
  final DateTime Function() _nowFn;
  final Duration _fallbackClientTimeout;
  @visibleForTesting
  final FallbackManifestFetcher? fallbackManifestFetcher;
  @visibleForTesting
  final Future<Directory> Function()? downloadsDirectoryProvider;
  @visibleForTesting
  final Future<int?> Function(String path)? availableStorageBytesProvider;
  @visibleForTesting
  final Future<int> Function()? downloadQuotaBytesProvider;
  @visibleForTesting
  final Future<int> Function(String path)? localDurationProber;
  YouTubeChallengeSolver? challengeSolver;
  Future<bool> Function(YouTubeAccountSession)? isPremiumResolver;
  Future<String> Function()? clientVersionProvider;
  final Duration awaitReadyPollInterval;
  final Duration awaitReadyTimeout;

  /// Protobuf byte sequence `\x03drc\x12\x011` inside base64url `xtags`.
  static const List<int> _drcXtagsMarker = <int>[
    0x03, 0x64, 0x72, 0x63, // \x03drc
    0x12, 0x01, 0x31, // \x12\x011
  ];

  bool preferNonDrcAudio = true;

  String? _visitorData;
  DateTime? _visitorDataExpiresAt;

  final Map<String, _CachedStreamEntry> _streamCache = {};
  final Map<String, ResolvedVideoStream> _videoStreamCache = {};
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

  /// Returns true when base64url-encoded protobuf [xtags] contains the
  /// `acont=original` marker (`\x05acont\x12\x08original`), distinguishing
  /// original audio from YouTube Auto-Dub tracks.
  static bool isOriginalAudioXtags(String? xtags) {
    if (xtags == null) return false;
    final stripped = xtags.trim().replaceAll('=', '');
    if (stripped.isEmpty) return false;
    final remainder = stripped.length % 4;
    if (remainder == 1) return false;
    final normalized = remainder == 0
        ? stripped
        : stripped.padRight(stripped.length + (4 - remainder), '=');
    try {
      final decoded = base64Url.decode(normalized);
      return _containsByteSequence(decoded, _originalAudioXtagsMarker);
    } catch (_) {
      return false;
    }
  }

  static bool _containsByteSequence(List<int> haystack, List<int> needle) {
    if (needle.isEmpty || haystack.length < needle.length) return false;
    final limit = haystack.length - needle.length;
    for (var i = 0; i <= limit; i++) {
      var matched = true;
      for (var j = 0; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return true;
    }
    return false;
  }

  /// Parses an HLS master m3u8 playlist and returns the URI of the
  /// `#EXT-X-MEDIA:TYPE=AUDIO` rendition with `GROUP-ID="234"` matching
  /// `YT-EXT-AUDIO-CONTENT-ID="[preferredAudioContentId]"`.
  ///
  /// When [preferredAudioContentId] is null/empty, selects the `GROUP-ID="234"`
  /// rendition with `DEFAULT=YES` (or the first `GROUP-ID="234"` audio entry).
  /// Returns `null` when no matching rendition is found.
  static String? selectOriginalHlsAudioUrl(
    String masterPlaylist, {
    String? preferredAudioContentId,
    Uri? baseUri,
  }) {
    if (masterPlaylist.trim().isEmpty) return null;
    final preferredId = preferredAudioContentId?.trim();
    final hasPreferredId = preferredId != null && preferredId.isNotEmpty;

    String? defaultGroup234Uri;
    String? firstGroup234Uri;

    for (final rawLine in masterPlaylist.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (!line.startsWith('#EXT-X-MEDIA:')) continue;
      final attrs = _parseHlsAttributeList(
        line.substring('#EXT-X-MEDIA:'.length),
      );
      if ((attrs['TYPE'] ?? '').toUpperCase() != 'AUDIO') continue;
      if (attrs['GROUP-ID'] != '234') continue;
      final rawUri = attrs['URI']?.trim() ?? '';
      if (rawUri.isEmpty) continue;

      final resolvedUri =
          baseUri != null ? baseUri.resolve(rawUri).toString() : rawUri;

      if (hasPreferredId) {
        if (attrs['YT-EXT-AUDIO-CONTENT-ID'] == preferredId) {
          return resolvedUri;
        }
      } else {
        firstGroup234Uri ??= resolvedUri;
        if ((attrs['DEFAULT'] ?? '').toUpperCase() == 'YES') {
          defaultGroup234Uri ??= resolvedUri;
        }
      }
    }

    if (hasPreferredId) return null;
    return defaultGroup234Uri ?? firstGroup234Uri;
  }

  static Map<String, String> _parseHlsAttributeList(String raw) {
    final attrs = <String, String>{};
    final pattern = RegExp(r'([A-Z0-9-]+)=("([^"]*)"|([^,]*))');
    for (final match in pattern.allMatches(raw)) {
      final key = match.group(1);
      final value = match.group(3) ?? match.group(4);
      if (key != null && value != null) {
        attrs[key] = value.trim();
      }
    }
    return attrs;
  }

  static int? _parseFormatItag(Map<String, dynamic> format) {
    final raw = format['itag'];
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  /// Returns true when an `adaptiveFormats` entry uses YouTube's dynamic range
  /// compression (DRC), detected via `isDrc: true` or `xtags` markers.
  static bool isDrcAudioFormat(Map<String, dynamic> format) {
    if (format['isDrc'] == true) return true;
    final rawXtags = (format['xtags'] as String?)?.trim() ?? '';
    if (rawXtags.isEmpty) return false;
    final lowerXtags = rawXtags.toLowerCase();
    if (lowerXtags.contains('drc=1') || lowerXtags.contains('drc:1')) {
      return true;
    }
    final stripped = rawXtags.replaceAll('=', '');
    final remainder = stripped.length % 4;
    if (remainder == 1) return false;
    final normalized = remainder == 0
        ? stripped
        : stripped.padRight(stripped.length + (4 - remainder), '=');
    try {
      final decoded = base64Url.decode(normalized);
      return _containsByteSequence(decoded, _drcXtagsMarker);
    } catch (_) {
      return false;
    }
  }

  static List<Map<String, dynamic>> _orderNonDrcFirst(
    List<Map<String, dynamic>> bucket,
    bool preferNonDrc,
  ) {
    if (!preferNonDrc || bucket.length <= 1) return bucket;
    final nonDrc = <Map<String, dynamic>>[];
    final drc = <Map<String, dynamic>>[];
    for (final f in bucket) {
      if (isDrcAudioFormat(f)) {
        drc.add(f);
      } else {
        nonDrc.add(f);
      }
    }
    return nonDrc.isEmpty || drc.isEmpty ? bucket : [...nonDrc, ...drc];
  }

  static List<Map<String, dynamic>> _prioritizeOriginalAudio(
    Iterable<Map<String, dynamic>> formats, {
    bool preferNonDrc = true,
  }) {
    final original = <Map<String, dynamic>>[];
    final defaultTrack = <Map<String, dynamic>>[];
    final others = <Map<String, dynamic>>[];
    for (final f in formats) {
      if (isOriginalAudioXtags(f['xtags'] as String?)) {
        original.add(f);
      } else {
        final audioTrack = f['audioTrack'];
        if (audioTrack is Map && audioTrack['audioIsDefault'] == true) {
          defaultTrack.add(f);
        } else {
          others.add(f);
        }
      }
    }
    return [
      ..._orderNonDrcFirst(original, preferNonDrc),
      ..._orderNonDrcFirst(defaultTrack, preferNonDrc),
      ..._orderNonDrcFirst(others, preferNonDrc),
    ];
  }

  static String? _extractOriginalAudioContentId(List<dynamic> rawFormats) {
    String? fallbackDefaultId;
    for (final entry in rawFormats.whereType<Map<String, dynamic>>()) {
      final mime = (entry['mimeType'] as String?)?.toLowerCase() ?? '';
      if (mime.isNotEmpty && !mime.startsWith('audio/')) continue;
      final audioTrack = entry['audioTrack'];
      if (audioTrack is! Map) continue;
      final trackId = (audioTrack['id'] as String?)?.trim() ?? '';
      if (trackId.isEmpty) continue;
      if (isOriginalAudioXtags(entry['xtags'] as String?)) {
        return trackId;
      }
      if (fallbackDefaultId == null &&
          audioTrack['audioIsDefault'] == true &&
          ((entry['xtags'] as String?)?.trim().isEmpty ?? true)) {
        fallbackDefaultId = trackId;
      }
    }
    return fallbackDefaultId;
  }

  /// Orders playable audio entries from `adaptiveFormats` by target itag and
  /// quality while prioritizing original audio (`isOriginalAudioXtags`) over
  /// auto-dubbed tracks.
  static List<Map<String, dynamic>> selectOrderedAudioFormats(
    List<dynamic> rawFormats, {
    StreamQuality quality = StreamQuality.high,
    bool preferAac = false,
    bool includeCipherFormats = false,
    bool preferNonDrc = true,
    List<int>? customItagPriority,
  }) {
    final audioMaps = rawFormats
        .whereType<Map<String, dynamic>>()
        .where((f) {
          final mime = (f['mimeType'] as String?)?.toLowerCase() ?? '';
          if (!mime.startsWith('audio/')) return false;
          final url = (f['url'] as String?)?.trim() ?? '';
          if (url.isNotEmpty) return true;
          if (!includeCipherFormats) return false;
          final cipher =
              ((f['signatureCipher'] ?? f['cipher']) as String?)?.trim() ?? '';
          return cipher.isNotEmpty;
        })
        .toList(growable: false);

    if (audioMaps.isEmpty) return const [];

    final targetItags = customItagPriority ??
        (preferAac
            ? switch (quality) {
                StreamQuality.low => const [139, 140, 251],
                StreamQuality.medium => const [140, 139, 251],
                StreamQuality.high => const [140, 139, 251],
              }
            : switch (quality) {
                StreamQuality.low => const [139, 140, 251],
                StreamQuality.medium => const [140, 251, 139],
                StreamQuality.high => const [251, 140, 139],
              });

    final ordered = <Map<String, dynamic>>[];
    final included = Set<Map<String, dynamic>>.identity();

    for (final targetItag in targetItags) {
      final matches = audioMaps
          .where((f) => _parseFormatItag(f) == targetItag)
          .toList(growable: false);
      if (matches.isEmpty) continue;
      for (final m in _prioritizeOriginalAudio(matches, preferNonDrc: preferNonDrc)) {
        if (included.add(m)) {
          ordered.add(m);
        }
      }
    }

    final remaining = audioMaps
        .where((f) => !included.contains(f))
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

    if (remaining.isNotEmpty) {
      final qualityOrdered = _orderListByQuality(remaining, quality);
      ordered.addAll(
        _prioritizeOriginalAudio(qualityOrdered, preferNonDrc: preferNonDrc),
      );
    }

    return ordered;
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

  void invalidateVideoStreamCache([String? videoId]) {
    if (videoId == null) {
      _videoStreamCache.clear();
      return;
    }
    _videoStreamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
  }

  void invalidateStreamCache([String? videoId]) {
    if (videoId == null) {
      _streamCache.clear();
      _videoStreamCache.clear();
      return;
    }
    _streamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
    _videoStreamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
  }

  void clearCaches() {
    _visitorData = null;
    _visitorDataExpiresAt = null;
    _streamCache.clear();
    _videoStreamCache.clear();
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

  static int _lowResCodecTier({
    required int? itag,
    required String mimeType,
    required String rawMime,
  }) {
    final isMp4 = mimeType == 'video/mp4';
    final isAvc = rawMime.contains('avc1');
    final isBaselineAvc = rawMime.contains('avc1.42');
    final isWebmOrVp = mimeType == 'video/webm' ||
        rawMime.contains('vp9') ||
        rawMime.contains('vp09') ||
        rawMime.contains('vp8');
    if (itag == 18 && isMp4 && (isAvc || !rawMime.contains('codecs='))) {
      return 0;
    }
    if (isMp4 && isBaselineAvc) return 1;
    if (isMp4 && isAvc) return 2;
    if (isWebmOrVp) return 3;
    return 4;
  }

  static int _compareVideoCandidates(
    ({
      String url,
      int? itag,
      int width,
      int height,
      String mimeType,
      String rawMime,
      int bitrate,
      int? contentLength,
      bool isMuxed,
    }) a,
    ({
      String url,
      int? itag,
      int width,
      int height,
      String mimeType,
      String rawMime,
      int bitrate,
      int? contentLength,
      bool isMuxed,
    }) b, {
    required int maxHeight,
  }) {
    final aWithin = a.height <= maxHeight;
    final bWithin = b.height <= maxHeight;
    if (aWithin != bWithin) return aWithin ? -1 : 1;

    if (maxHeight <= 360) {
      final aTier = _lowResCodecTier(
        itag: a.itag,
        mimeType: a.mimeType,
        rawMime: a.rawMime,
      );
      final bTier = _lowResCodecTier(
        itag: b.itag,
        mimeType: b.mimeType,
        rawMime: b.rawMime,
      );
      if (aTier != bTier) return aTier.compareTo(bTier);
    } else {
      final aMp4 = a.mimeType == 'video/mp4';
      final bMp4 = b.mimeType == 'video/mp4';
      if (aMp4 != bMp4) return aMp4 ? -1 : 1;

      final aAvc = a.rawMime.contains('avc1');
      final bAvc = b.rawMime.contains('avc1');
      if (aAvc != bAvc) return aAvc ? -1 : 1;
    }

    if (a.height != b.height) {
      // Within cap: prefer highest resolution up to maxHeight.
      // Above cap: prefer lowest resolution above maxHeight to save memory.
      return aWithin
          ? b.height.compareTo(a.height)
          : a.height.compareTo(b.height);
    }

    if (a.isMuxed != b.isMuxed) return a.isMuxed ? -1 : 1;
    return b.bitrate.compareTo(a.bitrate);
  }

  /// Returns ranked playable video stream candidates from an InnerTube
  /// `/player` JSON response, preferring MP4 (and H.264 `avc1` when present)
  /// at or below [maxHeight] (default 720p) to keep memory and GPU usage low.
  ///
  /// When [maxHeight] is `<= 360`, prefers `itag 18` and baseline H.264 MP4
  /// (`avc1.42*`) for legacy hardware decoder compatibility, with VP9/WebM
  /// kept as a secondary fallback when H.264 is unavailable.
  static List<ResolvedVideoStream> selectVideoFormatCandidates(
    Map<String, dynamic> playerJson, {
    int maxHeight = 720,
    Map<String, String> headers = const {},
    DateTime? now,
  }) {
    final streamingData = playerJson['streamingData'];
    if (streamingData is! Map<String, dynamic>) return const [];

    final expiresInSeconds =
        int.tryParse('${streamingData['expiresInSeconds'] ?? ''}');
    final candidates = <({
      String url,
      int? itag,
      int width,
      int height,
      String mimeType,
      String rawMime,
      int bitrate,
      int? contentLength,
      bool isMuxed,
    })>[];

    void collect(dynamic rawList, {required bool isMuxed}) {
      if (rawList is! List) return;
      for (final entry in rawList.whereType<Map<String, dynamic>>()) {
        final rawUrl = (entry['url'] as String?)?.trim() ?? '';
        if (rawUrl.isEmpty) continue;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || !uri.hasAuthority || uri.host.isEmpty) continue;

        final rawMime = ((entry['mimeType'] as String?) ?? '').trim();
        final lowerMime = rawMime.toLowerCase();
        if (!lowerMime.startsWith('video/')) continue;
        final mimeBase = lowerMime.split(';').first.trim();

        final width = (entry['width'] as num?)?.toInt() ?? 0;
        final height = (entry['height'] as num?)?.toInt() ?? 0;
        if (width <= 0 || height <= 0) continue;

        final bitrate = (entry['bitrate'] as num?)?.toInt() ?? 0;
        final parsedLength = int.tryParse('${entry['contentLength'] ?? ''}');
        final contentLength =
            (parsedLength != null && parsedLength > 0) ? parsedLength : null;
        candidates.add((
          url: rawUrl,
          itag: _parseFormatItag(entry),
          width: width,
          height: height,
          mimeType: mimeBase,
          rawMime: lowerMime,
          bitrate: bitrate,
          contentLength: contentLength,
          isMuxed: isMuxed,
        ));
      }
    }

    collect(streamingData['formats'], isMuxed: true);
    collect(streamingData['adaptiveFormats'], isMuxed: false);

    if (candidates.isEmpty) return const [];

    candidates.sort((a, b) => _compareVideoCandidates(a, b, maxHeight: maxHeight));

    return candidates
        .map(
          (best) => ResolvedVideoStream(
            url: best.url,
            width: best.width,
            height: best.height,
            mimeType: best.mimeType,
            contentLength: best.contentLength,
            isMuxed: best.isMuxed,
            headers: headers,
            expiresAt: computeEffectiveStreamExpiry(
              best.url,
              expiresInSeconds: expiresInSeconds,
              now: now,
            ),
          ),
        )
        .toList(growable: false);
  }

  /// Selects the best playable video stream from an InnerTube `/player` JSON
  /// response, preferring MP4 (and H.264 `avc1` when present) at or below
  /// [maxHeight] (default 720p) to keep memory and GPU usage low.
  static ResolvedVideoStream? selectBestVideoFormat(
    Map<String, dynamic> playerJson, {
    int maxHeight = 720,
    Map<String, String> headers = const {},
    DateTime? now,
  }) {
    final candidates = selectVideoFormatCandidates(
      playerJson,
      maxHeight: maxHeight,
      headers: headers,
      now: now,
    );
    return candidates.isEmpty ? null : candidates.first;
  }

  /// Resolves a playable video stream URL (muted overlay playback) for a
  /// YouTube Music track without altering audio stream resolution.
  ///
  /// Prefers MP4 streams at or below [maxHeight] (720p default). Returns `null`
  /// when no suitable video stream is available.
  Future<ResolvedVideoStream?> resolveVideoStreamUrl(
    String videoId, {
    YouTubeAccountSession? session,
    YouTubeCancelToken? cancelToken,
    int maxHeight = 720,
    bool forceRefresh = false,
    @visibleForTesting bool? skipProbe,
  }) async {
    final cleanId = videoId.trim();
    if (cleanId.isEmpty) return null;
    cancelToken?.throwIfCancelled();

    final cacheKey = '${cleanId}_$maxHeight';
    final now = _nowFn();
    if (forceRefresh) {
      _videoStreamCache.remove(cacheKey);
    } else {
      final cached = _videoStreamCache[cacheKey];
      if (cached != null) {
        if (cached.expiresAt == null || now.isBefore(cached.expiresAt!)) {
          return cached;
        }
        _videoStreamCache.remove(cacheKey);
      }
    }

    final effectiveSkipProbe =
        skipProbe ?? Platform.environment.containsKey('FLUTTER_TEST');
    final activeSession =
        (session != null && session.isValid) ? session : null;
    final locale = resolveLocale(localeName: localeNameProvider?.call());

    // Try InnerTube VISIONOS first, then IOS_PRODUCER.
    final clientConfigs = <({
      String name,
      String nameId,
      String version,
      String userAgent,
      Map<String, dynamic> clientPayload,
      bool allowAuth,
    })>[
      (
        name: _visionOsClientName,
        nameId: _visionOsClientNameId,
        version: _visionOsClientVersion,
        userAgent: _visionOsUserAgent,
        allowAuth: activeSession != null,
        clientPayload: {
          'clientName': _visionOsClientName,
          'clientVersion': _visionOsClientVersion,
          'osName': _visionOsOsName,
          'osVersion': _visionOsOsVersion,
          'deviceMake': _visionOsDeviceMake,
          'deviceModel': _visionOsDeviceModel,
          'hl': locale.hl,
          'gl': locale.gl,
        },
      ),
      (
        name: _iosProducerClientName,
        nameId: _iosProducerClientNameId,
        version: _iosProducerClientVersion,
        userAgent: _iosProducerUserAgent,
        allowAuth: false,
        clientPayload: {
          'clientName': _iosProducerClientName,
          'clientVersion': _iosProducerClientVersion,
          'deviceMake': _iosProducerDeviceMake,
          'deviceModel': _iosProducerDeviceModel,
          'osName': _iosProducerOsName,
          'osVersion': _iosProducerOsVersion,
          'hl': locale.hl,
          'gl': locale.gl,
        },
      ),
    ];

    final visitorData = (activeSession?.visitorData.trim().isNotEmpty ?? false)
        ? activeSession!.visitorData.trim()
        : ((await _getVisitorData()) ?? '');

    for (final cfg in clientConfigs) {
      cancelToken?.throwIfCancelled();
      try {
        final payload = Map<String, dynamic>.from(cfg.clientPayload);
        if (visitorData.isNotEmpty) {
          payload['visitorData'] = visitorData;
        }
        final headers = <String, String>{
          if (cfg.allowAuth && activeSession != null)
            ...YouTubeAuthService.buildAuthHeaders(
              activeSession,
              origin: _youtubeOrigin,
            ),
          'Content-Type': 'application/json',
          'Origin': _youtubeOrigin,
          'User-Agent': cfg.userAgent,
          'X-YouTube-Client-Name': cfg.nameId,
          'X-YouTube-Client-Version': cfg.version,
          if (visitorData.isNotEmpty) 'X-Goog-Visitor-Id': visitorData,
        };

        final resp = await _postWithBackoff(
          Uri.parse(
            'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
          ),
          headers: headers,
          body: jsonEncode({
            'videoId': cleanId,
            'contentCheckOk': true,
            'racyCheckOk': true,
            'context': {'client': payload},
          }),
          timeout: const Duration(seconds: 10),
          cancelToken: cancelToken,
        );

        if (resp.statusCode != 200) continue;

        final json =
            jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true))
                as Map<String, dynamic>;
        if (_parsePlayabilityError(json) != null) continue;

        final cdnHeaders = <String, String>{
          'User-Agent': cfg.userAgent,
          'Accept-Encoding': 'identity',
        };
        final ranked = selectVideoFormatCandidates(
          json,
          maxHeight: maxHeight,
          headers: cdnHeaders,
          now: _nowFn(),
        );
        for (final candidate in ranked.take(3)) {
          cancelToken?.throwIfCancelled();
          if (!effectiveSkipProbe) {
            final uri = Uri.tryParse(candidate.url);
            if (uri == null || !uri.hasAuthority || uri.host.isEmpty) continue;
            final probe = await _probeStreamDetail(uri, headers: cdnHeaders);
            if (!probe.ok) {
              _logStreamDiag(
                'video ${cfg.name} $cleanId probe ${probe.detail} (${candidate.height}p muxed=${candidate.isMuxed})',
              );
              continue;
            }
          }
          _cacheVideoStream(cacheKey, candidate);
          return candidate;
        }
      } on YouTubeCancelledException {
        rethrow;
      } catch (e) {
        _logStreamDiag('video ${cfg.name} $cleanId err: ${e.runtimeType}: $e');
      }
    }

    // Fallback to youtube_explode_dart manifest videoOnly/muxed streams.
    for (final clients in _clientFallbackOrder) {
      cancelToken?.throwIfCancelled();
      try {
        final fetcher = fallbackManifestFetcher;
        final manifest = await (fetcher != null
                ? fetcher(cleanId, clients)
                : _yt.videos.streamsClient.getManifest(
                    cleanId,
                    ytClients: clients,
                  ))
            .timeout(_fallbackClientTimeout);
        cancelToken?.throwIfCancelled();

        final candidates = <({
          String url,
          int? itag,
          int width,
          int height,
          String mimeType,
          String rawMime,
          int bitrate,
          int? contentLength,
          bool isMuxed,
        })>[];

        for (final s in manifest.muxed) {
          final urlStr = s.url.toString();
          if (!s.url.hasAuthority || s.url.host.isEmpty) continue;
          final bytes = s.size.totalBytes;
          candidates.add((
            url: urlStr,
            itag: s.tag,
            width: s.videoResolution.width,
            height: s.videoResolution.height,
            mimeType: s.codec.mimeType.toLowerCase(),
            rawMime: s.codec.toString().toLowerCase(),
            bitrate: s.bitrate.bitsPerSecond,
            contentLength: bytes > 0 ? bytes : null,
            isMuxed: true,
          ));
        }
        for (final s in manifest.videoOnly) {
          final urlStr = s.url.toString();
          if (!s.url.hasAuthority || s.url.host.isEmpty) continue;
          final bytes = s.size.totalBytes;
          candidates.add((
            url: urlStr,
            itag: s.tag,
            width: s.videoResolution.width,
            height: s.videoResolution.height,
            mimeType: s.codec.mimeType.toLowerCase(),
            rawMime: s.codec.toString().toLowerCase(),
            bitrate: s.bitrate.bitsPerSecond,
            contentLength: bytes > 0 ? bytes : null,
            isMuxed: false,
          ));
        }

        if (candidates.isEmpty) continue;
        candidates.sort(
          (a, b) => _compareVideoCandidates(a, b, maxHeight: maxHeight),
        );

        final clientInfo = clients.first.payload['context']?['client'];
        final ua = clientInfo is Map ? clientInfo['userAgent'] as String? : null;
        final fallbackHeaders = <String, String>{
          if (ua != null && ua.trim().isNotEmpty) 'User-Agent': ua.trim(),
          'Accept-Encoding': 'identity',
        };
        for (final candidate in candidates.take(3)) {
          cancelToken?.throwIfCancelled();
          if (!effectiveSkipProbe) {
            final uri = Uri.tryParse(candidate.url);
            if (uri == null || !uri.hasAuthority || uri.host.isEmpty) continue;
            final probe = await _probeStreamDetail(
              uri,
              headers: fallbackHeaders,
            );
            if (!probe.ok) {
              _logStreamDiag(
                'video fallback $cleanId probe ${probe.detail} (${candidate.height}p muxed=${candidate.isMuxed})',
              );
              continue;
            }
          }
          final resolved = ResolvedVideoStream(
            url: candidate.url,
            width: candidate.width,
            height: candidate.height,
            mimeType:
                candidate.mimeType.isNotEmpty ? candidate.mimeType : 'video/mp4',
            contentLength: candidate.contentLength,
            isMuxed: candidate.isMuxed,
            headers: fallbackHeaders,
            expiresAt: computeEffectiveStreamExpiry(
              candidate.url,
              now: _nowFn(),
            ),
          );
          _cacheVideoStream(cacheKey, resolved);
          return resolved;
        }
      } on YouTubeCancelledException {
        rethrow;
      } catch (e) {
        _logStreamDiag('video fallback $cleanId err: ${e.runtimeType}: $e');
      }
    }

    return null;
  }

  void _cacheVideoStream(String key, ResolvedVideoStream stream) {
    final now = _nowFn();
    _videoStreamCache.removeWhere(
      (_, entry) => entry.expiresAt != null && !now.isBefore(entry.expiresAt!),
    );
    _videoStreamCache.remove(key);
    if (stream.expiresAt != null && !stream.expiresAt!.isAfter(now)) {
      return;
    }
    _videoStreamCache[key] = stream;
    while (_videoStreamCache.length > _maxStreamCacheEntries) {
      _videoStreamCache.remove(_videoStreamCache.keys.first);
    }
  }

  Future<ResolvedAudioStream> resolveAudioStream(
    String videoId, {
    StreamQuality quality = StreamQuality.high,
    bool forceRefresh = false,
    YouTubeAccountSession? session,
    bool useAuthHeaders = false,
    bool? isPremiumAccount,
    bool? preferNonDrc,
    YouTubeChallengeSolver? challengeSolver,
    String? hl,
    String? gl,
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final effectivePreferNonDrc = preferNonDrc ?? preferNonDrcAudio;
    final activeSession =
        (session != null && session.isValid) ? session : null;
    final effectiveSolver = challengeSolver ?? this.challengeSolver;
    final locale = resolveLocale(
      localeName: localeNameProvider?.call(),
      hlOverride: hl,
      glOverride: gl,
    );

    var isPremium = false;
    if (activeSession != null &&
        quality == StreamQuality.high &&
        effectiveSolver != null) {
      if (isPremiumAccount != null) {
        isPremium = isPremiumAccount;
      } else if (isPremiumResolver != null) {
        try {
          isPremium = await isPremiumResolver!(activeSession);
        } catch (_) {
          isPremium = false;
        }
      }
    }

    final authScope = isPremium
        ? 'premium'
        : ((useAuthHeaders && activeSession != null) ? 'auth' : 'anon');
    final cacheKey =
        '${videoId}_${quality.name}_${authScope}_${effectivePreferNonDrc ? 'nodrc' : 'drc'}_${locale.hl}_${locale.gl}';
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
    YouTubeStreamException? visionUnplayableError;

    // Path A — YouTube Premium 256 kbps (WEB_REMIX signed-in + JS solver).
    if (isPremium &&
        activeSession != null &&
        quality == StreamQuality.high &&
        effectiveSolver != null) {
      cancelToken?.throwIfCancelled();
      final premiumResolved = await _resolveViaPremiumWebRemix(
        videoId,
        quality,
        skipProbe: skipProbe,
        session: activeSession,
        solver: effectiveSolver,
        preferNonDrc: effectivePreferNonDrc,
        hl: locale.hl,
        gl: locale.gl,
        cancelToken: cancelToken,
      );
      if (premiumResolved != null) {
        _cacheStream(cacheKey, premiumResolved);
        return premiumResolved;
      }
    }

    // Decouple user account from stream extraction by default: only send
    // Cookie / SAPISIDHASH on VISIONOS when explicitly requested via
    // [useAuthHeaders] or as a gated fallback on LOGIN_REQUIRED /
    // AGE_CHECK_REQUIRED.
    if (useAuthHeaders && activeSession != null) {
      cancelToken?.throwIfCancelled();
      try {
        final authedResolved = await _resolveViaVisionOs(
          videoId,
          quality,
          skipProbe: skipProbe,
          session: activeSession,
          includeAuthHeaders: true,
          preferNonDrc: effectivePreferNonDrc,
          hl: locale.hl,
          gl: locale.gl,
          cancelToken: cancelToken,
        );
        if (authedResolved != null) {
          _cacheStream(cacheKey, authedResolved);
          return authedResolved;
        }
      } on YouTubeStreamException catch (e) {
        if (e.type == YouTubePlayabilityError.unplayable) {
          visionUnplayableError = e;
        } else if (e.statusCode != 401 && e.statusCode != 403 && e.isFailFast) {
          rethrow;
        }
      }
    }

    if (visionUnplayableError == null) {
      cancelToken?.throwIfCancelled();
      try {
        final visionResolved = await _resolveViaVisionOs(
          videoId,
          quality,
          skipProbe: skipProbe,
          includeAuthHeaders: false,
          preferNonDrc: effectivePreferNonDrc,
          hl: locale.hl,
          gl: locale.gl,
          cancelToken: cancelToken,
        );
        if (visionResolved != null) {
          _cacheStream(cacheKey, visionResolved);
          return visionResolved;
        }
      } on YouTubeStreamException catch (e) {
        final canTryAuthFallback =
            shouldTryTvHtml5Fallback(e) && !useAuthHeaders && activeSession != null;
        if (canTryAuthFallback) {
          // Path B — TVHTML5 Samsung UKS9800 fallback when signed in + solver supported.
          if (effectiveSolver != null) {
            cancelToken?.throwIfCancelled();
            final tvResolved = await _resolveViaTvHtml5(
              videoId,
              quality,
              session: activeSession,
              solver: effectiveSolver,
              preferNonDrc: effectivePreferNonDrc,
              hl: locale.hl,
              gl: locale.gl,
              cancelToken: cancelToken,
            );
            if (tvResolved != null) {
              _cacheStream(cacheKey, tvResolved);
              return tvResolved;
            }
          }

          if (e.type == YouTubePlayabilityError.loginRequired ||
              e.type == YouTubePlayabilityError.ageRestricted) {
            cancelToken?.throwIfCancelled();
            try {
              final authedFallback = await _resolveViaVisionOs(
                videoId,
                quality,
                skipProbe: skipProbe,
                session: activeSession,
                includeAuthHeaders: true,
                preferNonDrc: effectivePreferNonDrc,
                hl: locale.hl,
                gl: locale.gl,
                cancelToken: cancelToken,
              );
              if (authedFallback != null) {
                _cacheStream(cacheKey, authedFallback);
                return authedFallback;
              }
            } on YouTubeStreamException catch (authErr) {
              if (authErr.type == YouTubePlayabilityError.unplayable) {
                visionUnplayableError = authErr;
              } else {
                rethrow;
              }
            }
            if (visionUnplayableError == null) {
              rethrow;
            }
          } else if (e.type == YouTubePlayabilityError.unplayable) {
            visionUnplayableError = e;
          } else if (e.isFailFast) {
            rethrow;
          }
        } else if (e.type == YouTubePlayabilityError.unplayable) {
          visionUnplayableError = e;
        } else if (e.isFailFast) {
          rethrow;
        }
      }
    }

    // Made-for-Kids / VISIONOS UNPLAYABLE or missing stream fallback:
    // query IOS_PRODUCER preferring AAC (140/139) before youtube_explode_dart.
    cancelToken?.throwIfCancelled();
    try {
      final iosProducerResolved = await _resolveViaIosProducer(
        videoId,
        quality,
        skipProbe: skipProbe,
        preferNonDrc: effectivePreferNonDrc,
        hl: locale.hl,
        gl: locale.gl,
        cancelToken: cancelToken,
      );
      if (iosProducerResolved != null) {
        _cacheStream(cacheKey, iosProducerResolved);
        return iosProducerResolved;
      }
    } on YouTubeStreamException catch (e) {
      if (e.isFailFast) {
        rethrow;
      }
    }

    if (visionUnplayableError != null) {
      throw visionUnplayableError;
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

  /// Returns true when a playability error indicates a YouTube bot-check prompt
  /// (e.g. `Sign in to confirm you're not a bot`).
  static bool isBotCheckPlayability(YouTubeStreamException error) {
    final normalized =
        '${error.reason ?? ''} ${error.message}'.toLowerCase().replaceAll('\u2019', "'");
    return normalized.contains("confirm you're not a bot") ||
        normalized.contains('not a bot');
  }

  /// Returns true when [error] should trigger the signed-in `TVHTML5` fallback.
  static bool shouldTryTvHtml5Fallback(YouTubeStreamException error) {
    return error.type == YouTubePlayabilityError.loginRequired ||
        error.type == YouTubePlayabilityError.ageRestricted ||
        error.playabilityStatus == 'LOGIN_REQUIRED' ||
        error.playabilityStatus == 'AGE_CHECK_REQUIRED' ||
        isBotCheckPlayability(error);
  }

  Future<void> _cancellableDelay(
    Duration duration,
    YouTubeCancelToken? cancelToken,
  ) async {
    cancelToken?.throwIfCancelled();
    if (duration <= Duration.zero) return;
    if (cancelToken == null) {
      await _delayFn(duration);
      return;
    }
    final completer = Completer<void>();
    cancelToken.addListener(() {
      if (!completer.isCompleted) {
        completer.completeError(const YouTubeCancelledException());
      }
    });
    unawaited(
      _delayFn(duration).then(
        (_) {
          if (!completer.isCompleted) {
            completer.complete();
          }
        },
        onError: (Object err, StackTrace st) {
          if (!completer.isCompleted) {
            completer.completeError(err, st);
          }
        },
      ),
    );
    await completer.future;
    cancelToken.throwIfCancelled();
  }

  /// Polls a newly deciphered `TVHTML5` stream URL with `Range: bytes=0-1`
  /// every [awaitReadyPollInterval] (default 500ms) for up to
  /// [awaitReadyTimeout] (default 10s) from [startedAt] until HTTP status !=
  /// 403 or [cancelToken] is cancelled.
  Future<bool> awaitReady(
    String url,
    YouTubeCancelToken? cancelToken, {
    DateTime? startedAt,
    Map<String, String> headers = const {},
  }) async {
    cancelToken?.throwIfCancelled();
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) {
      return false;
    }

    final originTime = startedAt ?? _nowFn();
    var accumulatedDelay = Duration.zero;

    while (true) {
      cancelToken?.throwIfCancelled();
      int? statusCode;
      try {
        final req = http.Request('GET', uri);
        req.headers.addAll(headers);
        req.headers['Range'] = 'bytes=0-1';
        final resp = await _probeClient
            .send(req)
            .timeout(const Duration(seconds: 6));
        statusCode = resp.statusCode;
        await resp.stream.drain<void>().catchError((_) {});
      } on YouTubeCancelledException {
        rethrow;
      } catch (_) {
        statusCode = null;
      }

      cancelToken?.throwIfCancelled();
      if (statusCode != null && statusCode != 403) {
        return true;
      }

      final wallElapsed = _nowFn().difference(originTime);
      final elapsed =
          wallElapsed > accumulatedDelay ? wallElapsed : accumulatedDelay;
      if (elapsed >= awaitReadyTimeout) {
        return false;
      }

      final remaining = awaitReadyTimeout - elapsed;
      final wait = remaining < awaitReadyPollInterval
          ? remaining
          : awaitReadyPollInterval;
      if (wait <= Duration.zero) {
        return false;
      }
      await _cancellableDelay(wait, cancelToken);
      accumulatedDelay += wait;
    }
  }

  Future<String> _resolveWebRemixClientVersion() async {
    final provider = clientVersionProvider;
    if (provider != null) {
      try {
        final v = (await provider()).trim();
        if (v.isNotEmpty) return v;
      } catch (_) {}
    }
    return YouTubeInnerTubeService.fallbackClientVersion;
  }

  Future<String?> _solveFormatUrl(
    Map<String, dynamic> format,
    YouTubeChallengeSolver solver,
  ) async {
    final directUrl = (format['url'] as String?)?.trim() ?? '';
    String baseUrl;
    String? sigChallenge;
    var sigParam = 'signature';

    if (directUrl.isNotEmpty) {
      baseUrl = directUrl;
    } else {
      final rawCipher = (format['signatureCipher'] ?? format['cipher']) as String?;
      final parsed = parseSignatureCipher(rawCipher);
      if (parsed == null) {
        return null;
      }
      baseUrl = parsed.url;
      sigChallenge = parsed.signature;
      sigParam = parsed.signatureParam;
    }

    final nChallenge = extractNParam(baseUrl);
    if (sigChallenge == null && nChallenge == null) {
      return baseUrl;
    }

    final YouTubeChallengeSolution? solution;
    try {
      solution = await solver.solve(
        n: nChallenge != null ? <String>[nChallenge] : const <String>[],
        sig: sigChallenge != null ? <String>[sigChallenge] : const <String>[],
      );
    } on YouTubeCancelledException {
      rethrow;
    } catch (e) {
      throw _SolverExecutionException(e);
    }
    if (solution == null) {
      throw _SolverExecutionException(
        StateError('Challenge solver returned null solution'),
      );
    }

    String? solvedSig;
    if (sigChallenge != null) {
      solvedSig = solution.sig[sigChallenge];
      if (solvedSig == null || solvedSig.isEmpty) {
        throw _SolverExecutionException(
          StateError('Challenge solver omitted solved signature'),
        );
      }
    }

    String? solvedN;
    if (nChallenge != null) {
      solvedN = solution.n[nChallenge];
      if (solvedN == null || solvedN.isEmpty) {
        throw _SolverExecutionException(
          StateError('Challenge solver omitted solved n parameter'),
        );
      }
    }

    return applySolvedUrlParams(
      baseUrl,
      solvedSig: solvedSig,
      sigParam: sigParam,
      solvedN: solvedN,
    );
  }

  Future<ResolvedAudioStream?> _resolveViaPremiumWebRemix(
    String videoId,
    StreamQuality quality, {
    required bool skipProbe,
    required YouTubeAccountSession session,
    required YouTubeChallengeSolver solver,
    bool preferNonDrc = true,
    String hl = 'en',
    String gl = 'US',
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    try {
      if (!await solver.isSupported()) {
        return null;
      }
    } catch (_) {
      unawaited(solver.reset());
      return null;
    }

    try {
      cancelToken?.throwIfCancelled();
      final prepared = await solver.preparePlayer();
      if (prepared == null) {
        unawaited(solver.reset());
        return null;
      }
      cancelToken?.throwIfCancelled();

      final clientVersion = await _resolveWebRemixClientVersion();
      final visitorData = session.visitorData.trim();
      final headers = YouTubeAuthService.buildAuthHeaders(
        session,
        origin: YouTubeAuthService.ytmOrigin,
      );
      headers['User-Agent'] = _webRemixUserAgent;
      headers['X-Youtube-Client-Name'] = _webRemixClientNameId;
      headers['X-Youtube-Client-Version'] = clientVersion;

      final resp = await _postWithBackoff(
        Uri.parse(
          'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
        ),
        headers: headers,
        body: jsonEncode({
          'videoId': videoId,
          'contentCheckOk': true,
          'racyCheckOk': true,
          'context': {
            'client': {
              'clientName': _webRemixClientName,
              'clientVersion': clientVersion,
              'hl': hl,
              'gl': gl,
              if (visitorData.isNotEmpty) 'visitorData': visitorData,
            },
            'user': {
              'lockedSafetyMode': false,
            },
          },
          'playbackContext': {
            'contentPlaybackContext': {
              'signatureTimestamp': prepared.signatureTimestamp,
              'html5Preference': 'HTML5_PREF_WANTS',
            },
          },
        }),
        timeout: const Duration(seconds: 10),
        cancelToken: cancelToken,
      );

      if (resp.statusCode != 200) {
        _logStreamDiag('WEB_REMIX Premium $videoId HTTP ${resp.statusCode}');
        return null;
      }

      final json = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true))
          as Map<String, dynamic>;
      final playabilityError = _parsePlayabilityError(json);
      if (playabilityError != null) {
        _logStreamDiag(
          'WEB_REMIX Premium $videoId playability: ${playabilityError.playabilityStatus}',
        );
        return null;
      }

      final loudnessDb = extractLoudnessDb(json);
      final streamingData = json['streamingData'] as Map<String, dynamic>?;
      if (streamingData == null) {
        return null;
      }
      final expiresInSeconds =
          int.tryParse('${streamingData['expiresInSeconds'] ?? ''}');
      final rawFormats =
          (streamingData['adaptiveFormats'] as List<dynamic>?) ?? const [];
      final orderedCandidates = selectOrderedAudioFormats(
        rawFormats,
        quality: quality,
        includeCipherFormats: true,
        preferNonDrc: preferNonDrc,
        customItagPriority: premiumItagPriority,
      );
      if (orderedCandidates.isEmpty) {
        return null;
      }

      const cdnHeaders = {
        'User-Agent': _webRemixUserAgent,
        'Accept-Encoding': 'identity',
      };

      var solvedAny = false;
      var sawProbe403 = false;
      for (final f in orderedCandidates) {
        cancelToken?.throwIfCancelled();
        final resolvedUrl = await _solveFormatUrl(f, solver);
        if (resolvedUrl == null || resolvedUrl.isEmpty) continue;
        solvedAny = true;

        final uri = Uri.tryParse(resolvedUrl);
        if (uri == null || !uri.hasAuthority || uri.host.isEmpty) continue;

        final contentLength = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final bitrate = (f['bitrate'] as num?)?.toInt() ?? 256000;
        final mimeBase = ((f['mimeType'] as String?) ?? 'audio/webm')
            .split(';')
            .first
            .trim()
            .toLowerCase();
        final format = mimeBase.contains('webm') ? 'WEBM' : 'MP4';

        if (!skipProbe) {
          final headProbe = await _probeStreamDetail(uri, headers: cdnHeaders);
          if (!headProbe.ok) {
            if (headProbe.detail == 'HTTP_403') sawProbe403 = true;
            continue;
          }
          if (contentLength > 2048) {
            final tailProbe = await _probeStreamDetail(
              uri,
              headers: cdnHeaders,
              rangeHeader: 'bytes=${contentLength - 1024}-${contentLength - 1}',
            );
            if (!tailProbe.ok) {
              if (tailProbe.detail == 'HTTP_403') sawProbe403 = true;
              continue;
            }
          }
        }

        return ResolvedAudioStream(
          url: resolvedUrl,
          format: format,
          bitrateKbps: (bitrate / 1000).round(),
          headers: cdnHeaders,
          contentLength: contentLength,
          mimeType: mimeBase,
          requiresProxy: true,
          loudnessDb: loudnessDb,
          durationMs: _extractDurationMsFromPlayerJson(f, json),
          artworkUrl: _extractPlayerThumbnailUrl(json),
          expiresAt: computeEffectiveStreamExpiry(
            resolvedUrl,
            expiresInSeconds: expiresInSeconds,
          ),
        );
      }

      if (solvedAny && sawProbe403) {
        unawaited(solver.reset());
      }
      return null;
    } on YouTubeCancelledException {
      rethrow;
    } on _SolverExecutionException catch (e) {
      _logStreamDiag('WEB_REMIX Premium $videoId solver error: ${e.cause}');
      unawaited(solver.reset());
      return null;
    } catch (e) {
      _logStreamDiag('WEB_REMIX Premium $videoId error: ${e.runtimeType}: $e');
      return null;
    }
  }

  Future<ResolvedAudioStream?> _resolveViaTvHtml5(
    String videoId,
    StreamQuality quality, {
    required YouTubeAccountSession session,
    required YouTubeChallengeSolver solver,
    bool preferNonDrc = true,
    String hl = 'en',
    String gl = 'US',
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    try {
      if (!await solver.isSupported()) {
        return null;
      }
    } catch (_) {
      unawaited(solver.reset());
      return null;
    }

    try {
      cancelToken?.throwIfCancelled();
      final prepared = await solver.preparePlayer();
      if (prepared == null) {
        unawaited(solver.reset());
        return null;
      }
      cancelToken?.throwIfCancelled();

      final visitorData = session.visitorData.trim();
      final headers = YouTubeAuthService.buildAuthHeaders(
        session,
        origin: _youtubeOrigin,
      );
      headers['Origin'] = _youtubeOrigin;
      headers['X-Origin'] = _youtubeOrigin;
      headers['User-Agent'] = _tvHtml5UserAgent;
      headers['X-Youtube-Client-Name'] = _tvHtml5ClientNameId;
      headers['X-Youtube-Client-Version'] = _tvHtml5ClientVersion;
      if (visitorData.isNotEmpty) {
        headers['X-Goog-Visitor-Id'] = visitorData;
      }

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
              'clientName': _tvHtml5ClientName,
              'clientVersion': _tvHtml5ClientVersion,
              'deviceMake': _tvHtml5DeviceMake,
              'deviceModel': _tvHtml5DeviceModel,
              'osName': _tvHtml5OsName,
              'osVersion': _tvHtml5OsVersion,
              if (visitorData.isNotEmpty) 'visitorData': visitorData,
              'hl': hl,
              'gl': gl,
            },
          },
          'playbackContext': {
            'contentPlaybackContext': {
              'signatureTimestamp': prepared.signatureTimestamp,
            },
          },
        }),
        timeout: const Duration(seconds: 10),
        cancelToken: cancelToken,
      );

      final playerResponseReceivedAt = _nowFn();
      if (resp.statusCode != 200) {
        _logStreamDiag('TVHTML5 $videoId HTTP ${resp.statusCode}');
        return null;
      }

      final json = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true))
          as Map<String, dynamic>;
      final playabilityError = _parsePlayabilityError(json);
      if (playabilityError != null) {
        _logStreamDiag(
          'TVHTML5 $videoId playability: ${playabilityError.playabilityStatus}',
        );
        return null;
      }

      final loudnessDb = extractLoudnessDb(json);
      final streamingData = json['streamingData'] as Map<String, dynamic>?;
      if (streamingData == null) {
        return null;
      }
      final expiresInSeconds =
          int.tryParse('${streamingData['expiresInSeconds'] ?? ''}');
      final rawFormats =
          (streamingData['adaptiveFormats'] as List<dynamic>?) ?? const [];
      final orderedCandidates = selectOrderedAudioFormats(
        rawFormats,
        quality: quality,
        includeCipherFormats: true,
        preferNonDrc: preferNonDrc,
      );
      if (orderedCandidates.isEmpty) {
        return null;
      }

      const cdnHeaders = {
        'User-Agent': _tvHtml5UserAgent,
        'Accept-Encoding': 'identity',
      };

      var solvedAny = false;
      for (final f in orderedCandidates) {
        cancelToken?.throwIfCancelled();
        final resolvedUrl = await _solveFormatUrl(f, solver);
        if (resolvedUrl == null || resolvedUrl.isEmpty) continue;
        solvedAny = true;

        final uri = Uri.tryParse(resolvedUrl);
        if (uri == null || !uri.hasAuthority || uri.host.isEmpty) continue;

        final ready = await awaitReady(
          resolvedUrl,
          cancelToken,
          startedAt: playerResponseReceivedAt,
          headers: cdnHeaders,
        );
        if (!ready) continue;

        final contentLength = int.tryParse('${f['contentLength'] ?? ''}') ?? 0;
        final bitrate = (f['bitrate'] as num?)?.toInt() ?? 128000;
        final mimeBase = ((f['mimeType'] as String?) ?? 'audio/mp4')
            .split(';')
            .first
            .trim()
            .toLowerCase();
        final format = mimeBase.contains('webm') ? 'WEBM' : 'MP4';

        return ResolvedAudioStream(
          url: resolvedUrl,
          format: format,
          bitrateKbps: (bitrate / 1000).round(),
          headers: cdnHeaders,
          contentLength: contentLength,
          mimeType: mimeBase,
          requiresProxy: true,
          loudnessDb: loudnessDb,
          durationMs: _extractDurationMsFromPlayerJson(f, json),
          artworkUrl: _extractPlayerThumbnailUrl(json),
          expiresAt: computeEffectiveStreamExpiry(
            resolvedUrl,
            expiresInSeconds: expiresInSeconds,
          ),
        );
      }

      if (solvedAny) {
        unawaited(solver.reset());
      }
      return null;
    } on YouTubeCancelledException {
      rethrow;
    } on _SolverExecutionException catch (e) {
      _logStreamDiag('TVHTML5 $videoId solver error: ${e.cause}');
      unawaited(solver.reset());
      return null;
    } catch (e) {
      _logStreamDiag('TVHTML5 $videoId error: ${e.runtimeType}: $e');
      return null;
    }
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
    bool includeAuthHeaders = false,
    bool preferNonDrc = true,
    String hl = 'en',
    String gl = 'US',
    YouTubeCancelToken? cancelToken,
  }) async {
    try {
      cancelToken?.throwIfCancelled();
      final sendAuth = includeAuthHeaders && session != null && session.isValid;
      String visitorData = sendAuth ? session.visitorData.trim() : '';
      if (visitorData.isEmpty) {
        visitorData = (await _getVisitorData()) ?? '';
      }
      cancelToken?.throwIfCancelled();

      final headers = <String, String>{
        if (sendAuth)
          ...YouTubeAuthService.buildAuthHeaders(
            session,
            origin: _youtubeOrigin,
          ),
        'Content-Type': 'application/json',
        'Origin': _youtubeOrigin,
        'User-Agent': _visionOsUserAgent,
        'X-YouTube-Client-Name': _visionOsClientNameId,
        'X-YouTube-Client-Version': _visionOsClientVersion,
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
              'clientName': _visionOsClientName,
              'clientVersion': _visionOsClientVersion,
              'osName': _visionOsOsName,
              'osVersion': _visionOsOsVersion,
              'deviceMake': _visionOsDeviceMake,
              'deviceModel': _visionOsDeviceModel,
              if (visitorData.isNotEmpty) 'visitorData': visitorData,
              'hl': hl,
              'gl': gl,
            },
          },
        }),
        timeout: const Duration(seconds: 10),
        cancelToken: cancelToken,
      );

      if (sendAuth && (resp.statusCode == 401 || resp.statusCode == 403)) {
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

      final json = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true))
          as Map<String, dynamic>;
      const cdnHeaders = {
        'User-Agent': _visionOsUserAgent,
        'Accept-Encoding': 'identity',
      };
      return await _extractStreamFromPlayerJson(
        videoId,
        json,
        quality: quality,
        skipProbe: skipProbe,
        cdnHeaders: cdnHeaders,
        preferAac: false,
        preferNonDrc: preferNonDrc,
        clientTag: 'VisionOS',
        cancelToken: cancelToken,
      );
    } on YouTubeCancelledException {
      rethrow;
    } on YouTubeStreamException {
      rethrow;
    } catch (e) {
      _logStreamDiag('VisionOS $videoId exception: ${e.runtimeType}: $e');
      return null;
    }
  }

  Future<ResolvedAudioStream?> _resolveViaIosProducer(
    String videoId,
    StreamQuality quality, {
    required bool skipProbe,
    bool preferNonDrc = true,
    String hl = 'en',
    String gl = 'US',
    YouTubeCancelToken? cancelToken,
  }) async {
    try {
      cancelToken?.throwIfCancelled();
      final visitorData = (await _getVisitorData()) ?? '';
      cancelToken?.throwIfCancelled();

      final headers = <String, String>{
        'Content-Type': 'application/json',
        'Origin': _youtubeOrigin,
        'User-Agent': _iosProducerUserAgent,
        'X-YouTube-Client-Name': _iosProducerClientNameId,
        'X-YouTube-Client-Version': _iosProducerClientVersion,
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
              'clientName': _iosProducerClientName,
              'clientVersion': _iosProducerClientVersion,
              'deviceMake': _iosProducerDeviceMake,
              'deviceModel': _iosProducerDeviceModel,
              'osName': _iosProducerOsName,
              'osVersion': _iosProducerOsVersion,
              if (visitorData.isNotEmpty) 'visitorData': visitorData,
              'hl': hl,
              'gl': gl,
            },
          },
        }),
        timeout: const Duration(seconds: 10),
        cancelToken: cancelToken,
      );

      if (resp.statusCode != 200) {
        _logStreamDiag('IOS_PRODUCER $videoId player HTTP ${resp.statusCode}');
        return null;
      }

      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      const cdnHeaders = {
        'User-Agent': _iosProducerUserAgent,
        'Accept-Encoding': 'identity',
      };
      return await _extractStreamFromPlayerJson(
        videoId,
        json,
        quality: quality,
        skipProbe: skipProbe,
        cdnHeaders: cdnHeaders,
        preferAac: true,
        preferNonDrc: preferNonDrc,
        clientTag: 'IOS_PRODUCER',
        cancelToken: cancelToken,
      );
    } on YouTubeCancelledException {
      rethrow;
    } on YouTubeStreamException {
      rethrow;
    } catch (e) {
      _logStreamDiag('IOS_PRODUCER $videoId exception: ${e.runtimeType}: $e');
      return null;
    }
  }

  Future<ResolvedAudioStream?> _extractStreamFromPlayerJson(
    String videoId,
    Map<String, dynamic> json, {
    required StreamQuality quality,
    required bool skipProbe,
    required Map<String, String> cdnHeaders,
    required bool preferAac,
    bool preferNonDrc = true,
    required String clientTag,
    YouTubeCancelToken? cancelToken,
  }) async {
    final playabilityError = _parsePlayabilityError(json);
    if (playabilityError != null) {
      throw playabilityError;
    }

    final loudnessDb = extractLoudnessDb(json);

    final streamingData = json['streamingData'] as Map<String, dynamic>?;
    if (streamingData == null) {
      _logStreamDiag('$clientTag $videoId streamingData is null');
      return null;
    }
    final expiresInSeconds =
        int.tryParse('${streamingData['expiresInSeconds'] ?? ''}');

    final rawFormats =
        (streamingData['adaptiveFormats'] as List<dynamic>?) ?? const [];
    final orderedCandidates = selectOrderedAudioFormats(
      rawFormats,
      quality: quality,
      preferAac: preferAac,
      preferNonDrc: preferNonDrc,
    );

    if (orderedCandidates.isEmpty) {
      _logStreamDiag(
        '$clientTag $videoId audioMaps empty (rawFormats=${rawFormats.length})',
      );
    }

    var lastProbeFail = 'none';
    for (final f in orderedCandidates) {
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
        requiresProxy: true,
        loudnessDb: loudnessDb,
        durationMs: _extractDurationMsFromPlayerJson(f, json),
        artworkUrl: _extractPlayerThumbnailUrl(json),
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
        final preferredAudioContentId =
            _extractOriginalAudioContentId(rawFormats);
        var resolvedHlsUrl = hlsUrl;
        var hlsReachable = skipProbe;

        try {
          final manifestResp = await _probeClient
              .get(hlsUri, headers: cdnHeaders)
              .timeout(const Duration(seconds: 8));
          cancelToken?.throwIfCancelled();
          if (manifestResp.statusCode == 200) {
            hlsReachable = true;
            if (manifestResp.body.isNotEmpty) {
              final selectedAudioUri = selectOriginalHlsAudioUrl(
                manifestResp.body,
                preferredAudioContentId: preferredAudioContentId,
                baseUri: hlsUri,
              );
              if (selectedAudioUri != null && selectedAudioUri.isNotEmpty) {
                resolvedHlsUrl = selectedAudioUri;
              }
            }
          } else {
            hlsFail = 'HTTP_${manifestResp.statusCode}';
          }
        } on YouTubeCancelledException {
          rethrow;
        } catch (e) {
          hlsFail = '${e.runtimeType}';
        }

        if (hlsReachable) {
          return ResolvedAudioStream(
            url: resolvedHlsUrl,
            format: 'HLS',
            bitrateKbps: 128,
            headers: cdnHeaders,
            contentLength: 0,
            mimeType: 'application/x-mpegURL',
            requiresProxy: false,
            loudnessDb: loudnessDb,
            expiresAt: computeEffectiveStreamExpiry(
              resolvedHlsUrl,
              expiresInSeconds: expiresInSeconds,
            ),
          );
        }
      } else {
        hlsFail = 'invalid_uri';
      }
    }
    _logStreamDiag(
      '$clientTag $videoId returned null: tried=${orderedCandidates.length} probe=$lastProbeFail hls=$hlsFail',
    );
    return null;
  }

  static List<T> _orderListByQuality<T>(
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

  List<T> _orderByQuality<T>(
    List<T> sortedAscending,
    StreamQuality quality,
  ) =>
      _orderListByQuality(sortedAscending, quality);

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

  static int _extractDurationMsFromPlayerJson(
    Map<String, dynamic> format,
    Map<String, dynamic> playerJson,
  ) {
    final approx = int.tryParse('${format['approxDurationMs'] ?? ''}') ?? 0;
    if (approx > 0) return approx;
    final lengthSec =
        int.tryParse('${playerJson['videoDetails']?['lengthSeconds'] ?? ''}') ??
            0;
    return lengthSec > 0 ? lengthSec * 1000 : 0;
  }

  /// Probes exact audio duration in ms from a local file via Android's
  /// `MediaMetadataRetriever` (`com.example.paws_music/media_scanner`).
  /// Returns 0 on unsupported platforms, errors, or in `FLUTTER_TEST` unless
  /// [proberOverride] is provided.
  static Future<int> probeLocalAudioDurationMs(
    String filePath, {
    Future<int> Function(String path)? proberOverride,
  }) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return 0;
    if (proberOverride != null) {
      try {
        final v = await proberOverride(trimmed);
        return v > 0 ? v : 0;
      } catch (_) {
        return 0;
      }
    }
    if (Platform.environment.containsKey('FLUTTER_TEST') || !Platform.isAndroid) {
      return 0;
    }
    try {
      final meta = await _mediaScannerChannel
          .invokeMapMethod<String, dynamic>(
            'extractAudioMetadata',
            <String, dynamic>{'path': trimmed},
          )
          .timeout(const Duration(seconds: 4));
      final raw = meta?['duration'];
      final ms = raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
      return ms > 0 ? ms : 0;
    } catch (_) {
      return 0;
    }
  }

  /// Probes missing local durations for a list of downloaded songs with
  /// bounded concurrency (4 workers) so opening Downloaded Songs backfills
  /// quickly without blocking the UI thread.
  static Future<Map<String, int>> probeLocalDurationsBatch(
    List<Song> songs, {
    Future<int> Function(String path)? proberOverride,
  }) async {
    final missing = songs
        .where((s) => s.duration <= 0 && s.filePath.trim().isNotEmpty)
        .toList();
    if (missing.isEmpty) return const <String, int>{};
    if (proberOverride == null &&
        (Platform.environment.containsKey('FLUTTER_TEST') ||
            !Platform.isAndroid)) {
      return const <String, int>{};
    }
    final results = <String, int>{};
    const batchSize = 4;
    for (var i = 0; i < missing.length; i += batchSize) {
      final chunk = missing.sublist(i, min(i + batchSize, missing.length));
      final durations = await Future.wait(
        chunk.map(
          (s) => probeLocalAudioDurationMs(
            s.filePath,
            proberOverride: proberOverride,
          ),
        ),
      );
      for (var j = 0; j < chunk.length; j++) {
        if (durations[j] > 0) {
          results[chunk[j].id] = durations[j];
        }
      }
    }
    return results;
  }

  static String? _extractPlayerThumbnailUrl(Map<String, dynamic> json) {
    final thumbs = json['videoDetails']?['thumbnail']?['thumbnails'];
    if (thumbs is! List || thumbs.isEmpty) return null;
    String? bestUrl;
    var bestArea = -1;
    for (final entry in thumbs) {
      if (entry is! Map) continue;
      final url = (entry['url'] as String?)?.trim();
      if (url == null || url.isEmpty) continue;
      final w = (entry['width'] as num?)?.toInt() ?? 0;
      final h = (entry['height'] as num?)?.toInt() ?? 0;
      final area = w * h;
      if (area >= bestArea) {
        bestArea = area;
        bestUrl = url;
      }
    }
    return bestUrl;
  }

  /// Fast header-only dimension reader for PNG, JPEG, and WebP bytes.
  @visibleForTesting
  static ({int width, int height})? readImageDimensions(Uint8List bytes) {
    if (bytes.length < 16) return null;

    // PNG: 8-byte signature + IHDR chunk (length 13, type 'IHDR', width, height)
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A &&
        bytes[12] == 0x49 &&
        bytes[13] == 0x48 &&
        bytes[14] == 0x44 &&
        bytes[15] == 0x52) {
      final w = (bytes[16] << 24) |
          (bytes[17] << 16) |
          (bytes[18] << 8) |
          bytes[19];
      final h = (bytes[20] << 24) |
          (bytes[21] << 16) |
          (bytes[22] << 8) |
          bytes[23];
      if (w > 0 && h > 0) return (width: w, height: h);
      return null;
    }

    // JPEG: SOI (FF D8), scan SOF0/SOF1/SOF2 markers (FF C0..C2)
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var i = 2;
      while (i + 8 < bytes.length) {
        if (bytes[i] != 0xFF) {
          i++;
          continue;
        }
        while (i < bytes.length && bytes[i] == 0xFF) {
          i++;
        }
        if (i >= bytes.length) break;
        final marker = bytes[i++];
        if (marker == 0xD8 || marker == 0xD9 || marker == 0x01) continue;
        if (marker >= 0xD0 && marker <= 0xD7) continue;
        if (i + 1 >= bytes.length) break;
        final segLen = (bytes[i] << 8) | bytes[i + 1];
        if (segLen < 2) break;
        if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
          if (i + 6 >= bytes.length) break;
          final h = (bytes[i + 3] << 8) | bytes[i + 4];
          final w = (bytes[i + 5] << 8) | bytes[i + 6];
          if (w > 0 && h > 0) return (width: w, height: h);
          return null;
        }
        i += segLen;
      }
      return null;
    }

    // WebP: RIFF....WEBP
    if (bytes.length >= 30 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      final b12 = bytes[12];
      final b13 = bytes[13];
      final b14 = bytes[14];
      final b15 = bytes[15];
      // VP8X
      if (b12 == 0x56 && b13 == 0x50 && b14 == 0x38 && b15 == 0x58) {
        final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
        final h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
        if (w > 0 && h > 0) return (width: w, height: h);
      }
      // VP8L
      if (b12 == 0x56 && b13 == 0x50 && b14 == 0x38 && b15 == 0x4C) {
        final b0 = bytes[21];
        final b1 = bytes[22];
        final b2 = bytes[23];
        final b3 = bytes[24];
        final w = 1 + (((b1 & 0x3F) << 8) | b0);
        final h = 1 + (((b3 & 0x0F) << 10) | (b2 << 2) | ((b1 & 0xC0) >> 6));
        if (w > 0 && h > 0) return (width: w, height: h);
      }
      // VP8  (lossy)
      if (b12 == 0x56 && b13 == 0x50 && b14 == 0x38 && b15 == 0x20 &&
          bytes[23] == 0x9D &&
          bytes[24] == 0x01 &&
          bytes[25] == 0x2A) {
        final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
        final h = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
        if (w > 0 && h > 0) return (width: w, height: h);
      }
    }

    return null;
  }

  @visibleForTesting
  static String upgradeArtworkUrlForOffline(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority) return trimmed;
    final host = uri.host.toLowerCase();
    if (host.endsWith('googleusercontent.com') || host.endsWith('ggpht.com')) {
      final upgradedWH = trimmed.replaceFirst(
        RegExp(r'=w\d+-h\d+[^&\s]*'),
        '=w1200-h1200-l90-rj',
      );
      if (upgradedWH != trimmed) return upgradedWH;
      return trimmed.replaceFirst(
        RegExp(r'=s\d+[^&\s]*'),
        '=w1200-h1200-l90-rj',
      );
    }
    if (host == 'i.ytimg.com' || host == 'img.youtube.com') {
      return trimmed.replaceFirst(
        RegExp(r'/(default|mqdefault|hqdefault|sddefault)\.jpg'),
        '/maxresdefault.jpg',
      );
    }
    return trimmed;
  }

  @visibleForTesting
  static List<String> buildOfflineArtworkCandidates(
    String? rawUrl,
    String videoId, {
    String? playerThumbUrl,
  }) {
    final candidates = <String>[];
    void addUnique(String? value) {
      if (value == null) return;
      final t = value.trim();
      if (t.isEmpty) return;
      if (!t.startsWith('https://') && !t.startsWith('http://')) return;
      if (!candidates.contains(t)) candidates.add(t);
    }

    final rawTrimmed = rawUrl?.trim();
    final playerTrimmed = playerThumbUrl?.trim();
    final rawIsNet = rawTrimmed != null &&
        (rawTrimmed.startsWith('https://') || rawTrimmed.startsWith('http://'));
    final playerIsNet = playerTrimmed != null &&
        (playerTrimmed.startsWith('https://') ||
            playerTrimmed.startsWith('http://'));

    if (rawIsNet) addUnique(upgradeArtworkUrlForOffline(rawTrimmed));
    if (playerIsNet) addUnique(upgradeArtworkUrlForOffline(playerTrimmed));

    final hasYtImg = candidates.any(
      (c) => c.contains('i.ytimg.com') || c.contains('img.youtube.com'),
    );
    if (videoId.isNotEmpty && (hasYtImg || (!rawIsNet && !playerIsNet))) {
      addUnique('https://i.ytimg.com/vi/$videoId/maxresdefault.jpg');
      addUnique('https://i.ytimg.com/vi/$videoId/sddefault.jpg');
      addUnique('https://i.ytimg.com/vi/$videoId/hqdefault.jpg');
    }

    if (rawIsNet) addUnique(rawTrimmed);
    if (playerIsNet) addUnique(playerTrimmed);
    return candidates;
  }

  static bool _isGoogleArtworkUrl(String? url) {
    if (url == null) return false;
    final uri = Uri.tryParse(url.trim());
    if (uri == null || !uri.hasAuthority) return false;
    final host = uri.host.toLowerCase();
    return host.endsWith('googleusercontent.com') || host.endsWith('ggpht.com');
  }

  static bool _isNearlySquare(({int width, int height}) dims) {
    final maxDim = max(dims.width, dims.height);
    if (maxDim <= 0) return false;
    return (dims.width - dims.height).abs() <= maxDim * 0.15;
  }

  static bool _isAlreadyHighResSquare(({int width, int height}) dims) {
    return min(dims.width, dims.height) >= 900 && _isNearlySquare(dims);
  }

  static bool _isStrictlyBetterArtwork(
    ({int width, int height})? fetched,
    ({int width, int height})? existing, {
    required int fetchedBytes,
    required int existingBytes,
  }) {
    if (existingBytes <= 0) return true;
    if (fetched != null && existing != null) {
      final fetchedMin = min(fetched.width, fetched.height);
      final existingMin = min(existing.width, existing.height);
      if (fetchedMin > existingMin) return true;
      if (fetchedMin == existingMin &&
          _isNearlySquare(fetched) &&
          !_isNearlySquare(existing)) {
        return true;
      }
      return false;
    }
    return fetchedBytes > max(existingBytes, 20000);
  }

  Future<String?> fetchWebRemixArtworkUrl(
    String videoId, {
    YouTubeAccountSession? session,
  }) async {
    final trimmedId = videoId.trim();
    if (trimmedId.isEmpty) return null;
    final isFlutterTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (isFlutterTest && _ownsProbeClient) return null;
    try {
      final clientVersion = await _resolveWebRemixClientVersion();
      final sendAuth = session != null && session.isValid;
      final headers = <String, String>{
        if (sendAuth)
          ...YouTubeAuthService.buildAuthHeaders(
            session,
            origin: 'https://music.youtube.com',
          ),
        'Content-Type': 'application/json',
        'Origin': 'https://music.youtube.com',
        'Referer': 'https://music.youtube.com/',
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      };
      final resp = await _probeClient
          .post(
            Uri.parse(
              'https://music.youtube.com/youtubei/v1/player?prettyPrint=false',
            ),
            headers: headers,
            body: jsonEncode({
              'videoId': trimmedId,
              'context': {
                'client': {
                  'clientName': 'WEB_REMIX',
                  'clientVersion': clientVersion,
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;
      final json = jsonDecode(utf8.decode(resp.bodyBytes, allowMalformed: true));
      if (json is! Map<String, dynamic>) return null;
      return _extractPlayerThumbnailUrl(json);
    } catch (_) {
      return null;
    }
  }

  Future<String?> _saveOfflineArtwork(
    String? rawUrl,
    String videoId,
    Directory downloadsDir, {
    String? playerThumbUrl,
    YouTubeAccountSession? session,
  }) async {
    final url = rawUrl?.trim();
    final artDir = Directory(p.join(downloadsDir.path, 'art'));
    if (!await artDir.exists()) {
      await artDir.create(recursive: true);
    }
    final targetFile = File(p.join(artDir.path, '$videoId.jpg'));
    var existingLen = 0;
    ({int width, int height})? existingDims;
    if (await targetFile.exists()) {
      existingLen = await targetFile.length();
      if (existingLen > 0) {
        try {
          final existingBytes = await targetFile.readAsBytes();
          existingDims = readImageDimensions(existingBytes);
          if (existingDims != null && _isAlreadyHighResSquare(existingDims)) {
            unawaited(
              AppLogger.d(
                'save skipped $videoId: already ${existingDims.width}x${existingDims.height}',
                tag: 'YTM-Art',
              ),
            );
            return targetFile.path;
          }
        } catch (_) {}
      }
    }

    var effectivePlayerThumb = playerThumbUrl;
    if (!_isGoogleArtworkUrl(url) && !_isGoogleArtworkUrl(effectivePlayerThumb)) {
      final webRemixThumb =
          await fetchWebRemixArtworkUrl(videoId, session: session);
      if (webRemixThumb != null && webRemixThumb.isNotEmpty) {
        effectivePlayerThumb = webRemixThumb;
      }
    }

    final candidates = buildOfflineArtworkCandidates(
      url,
      videoId,
      playerThumbUrl: effectivePlayerThumb,
    );
    if (candidates.isEmpty) {
      return existingLen > 0 ? targetFile.path : url;
    }

    final partFile = File('${targetFile.path}.part');
    await _safeDeleteFile(partFile);
    for (final candidateStr in candidates) {
      final candidate = Uri.tryParse(candidateStr);
      if (candidate == null) continue;
      try {
        final resp =
            await _probeClient.get(candidate).timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200 ||
            resp.bodyBytes.isEmpty ||
            resp.bodyBytes.length > 5 * 1024 * 1024) {
          continue;
        }
        final fetchedDims = readImageDimensions(resp.bodyBytes);
        // Skip tiny YouTube 120x90 placeholder responses on maxresdefault probes.
        if (candidateStr.contains('i.ytimg.com') &&
            fetchedDims != null &&
            fetchedDims.width <= 120 &&
            fetchedDims.height <= 90 &&
            candidateStr != candidates.last) {
          continue;
        }
        if (existingLen > 0 &&
            !_isStrictlyBetterArtwork(
              fetchedDims,
              existingDims,
              fetchedBytes: resp.bodyBytes.length,
              existingBytes: existingLen,
            )) {
          continue;
        }
        await partFile.writeAsBytes(resp.bodyBytes, flush: true);
        if (Platform.isWindows && await targetFile.exists()) {
          await targetFile.delete();
        }
        await partFile.rename(targetFile.path);
        unawaited(
          AppLogger.i(
            'saved $videoId: ${existingDims?.width ?? 0}x${existingDims?.height ?? 0} -> ${fetchedDims?.width ?? 0}x${fetchedDims?.height ?? 0} (${candidate.host})',
            tag: 'YTM-Art',
          ),
        );
        return targetFile.path;
      } catch (_) {
        await _safeDeleteFile(partFile);
      }
    }
    return existingLen > 0 ? targetFile.path : candidates.first;
  }

  Future<bool> upgradeExistingOfflineArtwork(
    Song song, {
    YouTubeAccountSession? session,
  }) async {
    final isFlutterTest = Platform.environment.containsKey('FLUTTER_TEST');
    if (isFlutterTest && _ownsProbeClient) {
      return false;
    }
    final rawArt = song.artworkPath?.trim();
    if (rawArt == null ||
        rawArt.isEmpty ||
        rawArt.startsWith('http://') ||
        rawArt.startsWith('https://')) {
      return false;
    }
    final videoId = song.id.startsWith('local_ytm_') && song.id.length > 10
        ? song.id.substring(10)
        : extractVideoId(song.filePath);
    if (videoId == null || videoId.isEmpty) return false;

    final targetFile = File(rawArt);
    var existingLen = 0;
    ({int width, int height})? existingDims;
    if (await targetFile.exists()) {
      existingLen = await targetFile.length();
      if (existingLen > 0) {
        try {
          existingDims = readImageDimensions(await targetFile.readAsBytes());
          if (existingDims != null && _isAlreadyHighResSquare(existingDims)) {
            unawaited(
              AppLogger.d(
                'upgrade skipped $videoId: already ${existingDims.width}x${existingDims.height}',
                tag: 'YTM-Art',
              ),
            );
            return false;
          }
        } catch (_) {}
      }
    }

    String? playerThumbUrl =
        await fetchWebRemixArtworkUrl(videoId, session: session);
    if (playerThumbUrl == null || playerThumbUrl.isEmpty) {
      final cachedStream = _streamCache.entries
          .where((e) => e.key.startsWith('$videoId|'))
          .map((e) => e.value.stream)
          .firstOrNull;
      playerThumbUrl = cachedStream?.artworkUrl;
    }

    final candidates = buildOfflineArtworkCandidates(
      null,
      videoId,
      playerThumbUrl: playerThumbUrl,
    );
    if (candidates.isEmpty) {
      unawaited(
        AppLogger.i(
          'upgrade $videoId: no candidates (existing ${existingDims?.width ?? 0}x${existingDims?.height ?? 0})',
          tag: 'YTM-Art',
        ),
      );
      return false;
    }

    final partFile = File('${targetFile.path}.part');
    await _safeDeleteFile(partFile);
    for (final candidateStr in candidates) {
      final candidate = Uri.tryParse(candidateStr);
      if (candidate == null) continue;
      try {
        final resp =
            await _probeClient.get(candidate).timeout(const Duration(seconds: 10));
        if (resp.statusCode != 200 ||
            resp.bodyBytes.isEmpty ||
            resp.bodyBytes.length > 5 * 1024 * 1024) {
          continue;
        }
        final dims = readImageDimensions(resp.bodyBytes);
        if (dims != null && dims.width <= 120 && dims.height <= 90) {
          continue;
        }
        final meetsQualityFloor = dims != null
            ? min(dims.width, dims.height) >= 480
            : resp.bodyBytes.length > max(existingLen, 20000);
        if (!meetsQualityFloor) continue;
        final improved = _isStrictlyBetterArtwork(
          dims,
          existingDims,
          fetchedBytes: resp.bodyBytes.length,
          existingBytes: existingLen,
        );
        if (!improved) continue;

        await partFile.writeAsBytes(resp.bodyBytes, flush: true);
        if (Platform.isWindows && await targetFile.exists()) {
          await targetFile.delete();
        }
        await partFile.rename(targetFile.path);
        unawaited(
          AppLogger.i(
            'upgraded $videoId: ${existingDims?.width ?? 0}x${existingDims?.height ?? 0} -> ${dims?.width ?? 0}x${dims?.height ?? 0} (${candidate.host})',
            tag: 'YTM-Art',
          ),
        );
        return true;
      } catch (_) {
        await _safeDeleteFile(partFile);
      }
    }
    unawaited(
      AppLogger.i(
        'upgrade $videoId: kept existing ${existingDims?.width ?? 0}x${existingDims?.height ?? 0} (${candidates.length} candidates checked)',
        tag: 'YTM-Art',
      ),
    );
    return false;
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
      if (resolved.format != 'HLS') {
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

        final resolvedUri = Uri.parse(resolved.url);
        final isGoogleVideo =
            resolvedUri.host.toLowerCase().endsWith('googlevideo.com');
        const ytChunkSizeBytes = 1024 * 1024; // 1 MB bounded ranges beat CDN throttling

        // For googlevideo.com streams > 1 MB, fetch bounded Range chunks sequentially.
        if (isGoogleVideo && resolved.contentLength > ytChunkSizeBytes) {
          final totalBytes = resolved.contentLength;
          var offset = (existingLen > 0 && existingLen < totalBytes)
              ? existingLen
              : 0;
          if (offset == 0 && existingLen > 0) {
            await _safeDeleteFile(partFile);
          }

          IOSink? sink = partFile.openWrite(
            mode: offset > 0 ? FileMode.append : FileMode.write,
          );
          try {
            var activeSink = sink;
            var fellBackToFallback = false;
            while (offset < totalBytes) {
              cancelToken?.throwIfCancelled();
              final chunkEnd = min(offset + ytChunkSizeBytes - 1, totalBytes - 1);
              final req = http.Request('GET', resolvedUri);
              req.headers.addAll(resolved.headers);
              req.headers['Range'] = 'bytes=$offset-$chunkEnd';
              final resp = await _probeClient
                  .send(req)
                  .timeout(const Duration(seconds: 20));
              cancelToken?.throwIfCancelled();

              if (resp.statusCode != 206 && resp.statusCode != 200) {
                await resp.stream.drain<void>().catchError((_) {});
                fellBackToFallback = true;
                break;
              }
              final isFullBody = resp.statusCode == 200;
              if (isFullBody && offset > 0) {
                await activeSink.flush();
                await activeSink.close();
                activeSink = partFile.openWrite(mode: FileMode.write);
                sink = activeSink;
                offset = 0;
              }
              var chunkBytesRead = 0;
              await for (final chunk
                  in resp.stream.timeout(const Duration(seconds: 30))) {
                cancelToken?.throwIfCancelled();
                activeSink.add(chunk);
                offset += chunk.length;
                chunkBytesRead += chunk.length;
                if (onProgress != null && totalBytes > 0) {
                  onProgress((offset / totalBytes).clamp(0.0, 1.0));
                }
              }
              if (chunkBytesRead == 0) {
                throw const HttpException('Stalled download chunk');
              }
              if (isFullBody) {
                break;
              }
            }
            if (!fellBackToFallback) {
              await activeSink.flush();
              await activeSink.close();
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
                playerThumbUrl: resolved.artworkUrl,
                session: session,
              );
              var finalDurationMs =
                  ytmSong.duration > 0 ? ytmSong.duration : resolved.durationMs;
              if (finalDurationMs <= 0) {
                finalDurationMs = await probeLocalAudioDurationMs(
                  filePath,
                  proberOverride: localDurationProber,
                );
              }
              return ytmSong.copyWith(
                id: 'local_ytm_$videoId',
                duration: finalDurationMs,
                filePath: filePath,
                fileName: '$videoId.$ext',
                format: ext.toUpperCase(),
                bitrate: resolved.bitrateKbps,
                fileSize: actualSize,
                artworkPath: localArtPath,
                dateAdded: DateTime.now(),
              );
            }
            await _safeCloseSink(sink);
            sink = null;
          } on YouTubeCancelledException {
            await _safeCloseSink(sink);
            rethrow;
          } catch (_) {
            await _safeCloseSink(sink);
            await _safeDeleteFile(partFile);
            rethrow;
          }
        } else {
          final req = http.Request('GET', resolvedUri);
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
                playerThumbUrl: resolved.artworkUrl,
                session: session,
              );
              var finalDurationMs =
                  ytmSong.duration > 0 ? ytmSong.duration : resolved.durationMs;
              if (finalDurationMs <= 0) {
                finalDurationMs = await probeLocalAudioDurationMs(
                  filePath,
                  proberOverride: localDurationProber,
                );
              }
              return ytmSong.copyWith(
                id: 'local_ytm_$videoId',
                duration: finalDurationMs,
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
        session: session,
      );
      var finalDurationMs = ytmSong.duration;
      if (finalDurationMs <= 0) {
        finalDurationMs = await probeLocalAudioDurationMs(
          filePath,
          proberOverride: localDurationProber,
        );
      }
      return ytmSong.copyWith(
        id: 'local_ytm_$videoId',
        duration: finalDurationMs,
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
    _videoStreamCache.clear();
    _quickPicksCache.clear();
    _ytClient?.close();
    _ytClient = null;
    if (_ownsProbeClient) {
      _probeClient.close();
    }
  }
}
