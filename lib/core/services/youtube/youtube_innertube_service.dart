import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../models/song.dart';
import '../diagnostics/app_logger.dart';
import 'youtube_auth_service.dart';

class YtmAccountProfile {
  const YtmAccountProfile({
    required this.name,
    this.handle,
    this.avatarUrl,
  });

  final String name;
  final String? handle;
  final String? avatarUrl;
}

enum YtmLikeStatus { like, dislike, indifferent }

class YtmPlaylistInfo {
  const YtmPlaylistInfo({
    required this.id,
    required this.browseId,
    required this.title,
    required this.subtitle,
    this.thumbnailUrl,
    this.isEditable = false,
    this.songCountText,
  });

  final String id;
  final String browseId;
  final String title;
  final String subtitle;
  final String? thumbnailUrl;
  final bool isEditable;
  final String? songCountText;
}

class YtmPlaylistTracksPage {
  const YtmPlaylistTracksPage({
    required this.tracks,
    this.setVideoIds = const {},
    this.songCountText,
    this.stamp,
    this.continuationToken,
    this.musicVideoIds = const {},
    this.musicVideoTypes = const {},
  });

  final List<Song> tracks;
  final Map<String, String> setVideoIds;
  final String? songCountText;
  final String? stamp;
  final String? continuationToken;

  /// Raw videoIds on this page detected as Music Videos (`MUSIC_VIDEO_TYPE_OMV`
  /// / `MUSIC_VIDEO_TYPE_UGC`, or a wide 16:9 thumbnail).
  final Set<String> musicVideoIds;

  /// Raw `musicVideoType` per videoId when the renderer exposes one.
  final Map<String, String> musicVideoTypes;
}

class YtmHistorySection {
  const YtmHistorySection({
    required this.title,
    required this.tracks,
  });

  final String title;
  final List<Song> tracks;
}

class YtmAccountChannel {
  const YtmAccountChannel({
    required this.name,
    this.handle,
    this.avatarUrl,
    this.pageId,
    this.dataSyncId,
    this.isSelected = false,
  });

  final String name;
  final String? handle;
  final String? avatarUrl;
  final String? pageId;
  final String? dataSyncId;
  final bool isSelected;
}

class YtmServerQueue {
  const YtmServerQueue({
    required this.tracks,
    this.selectedIndex = 0,
    this.watchedAt,
  });

  final List<Song> tracks;
  final int selectedIndex;
  final DateTime? watchedAt;
}

class YtmHomeChip {
  const YtmHomeChip({
    required this.title,
    required this.params,
    this.isSelected = false,
  });

  final String title;
  final String params;
  final bool isSelected;

  YtmHomeChip copyWith({bool? isSelected}) => YtmHomeChip(
        title: title,
        params: params,
        isSelected: isSelected ?? this.isSelected,
      );
}

enum YtmHomeItemType { song, playlist, album, artist }

class YtmSearchResult {
  const YtmSearchResult({
    this.topResult,
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.playlists = const [],
  });

  final YtmHomeItem? topResult;
  final List<Song> songs;
  final List<YtmHomeItem> artists;
  final List<YtmHomeItem> albums;
  final List<YtmHomeItem> playlists;

  bool get isEmpty =>
      topResult == null &&
      songs.isEmpty &&
      artists.isEmpty &&
      albums.isEmpty &&
      playlists.isEmpty;

  bool get isNotEmpty => !isEmpty;
}

/// Candidate item returned by [YouTubeInnerTubeService.searchSpotifyCandidates]
/// carrying the parsed [Song], the full list of artist credits, and whether
/// YouTube Music classifies the item as a Music Video (OMV/UGC) vs Studio Song.
class YtmMatchCandidate {
  const YtmMatchCandidate({
    required this.song,
    required this.videoId,
    required this.title,
    required this.artists,
    required this.album,
    required this.durationMs,
    this.artworkUrl,
    required this.isMusicVideo,
  });

  final Song song;
  final String videoId;
  final String title;
  final List<String> artists;
  final String album;
  final int durationMs;
  final String? artworkUrl;
  final bool isMusicVideo;
}

class YtmHomeItem {
  const YtmHomeItem({
    required this.id,
    required this.title,
    required this.subtitle,
    this.thumbnailUrl,
    required this.type,
    this.song,
    this.playlist,
    this.browseId,
  });

  final String id;
  final String title;
  final String subtitle;
  final String? thumbnailUrl;
  final YtmHomeItemType type;
  final Song? song;
  final YtmPlaylistInfo? playlist;
  final String? browseId;
}

enum YtmHomeShelfLayout { quickPicksColumns, cardCarousel, mixedSongsAndCards }

class YtmHomeShelf {
  const YtmHomeShelf({
    required this.id,
    required this.title,
    this.strapline,
    required this.layout,
    this.numItemsPerColumn = 1,
    required this.items,
  });

  final String id;
  final String title;
  final String? strapline;
  final YtmHomeShelfLayout layout;
  final int numItemsPerColumn;
  final List<YtmHomeItem> items;
}

class YtmHomeFeedPage {
  const YtmHomeFeedPage({
    required this.chips,
    required this.shelves,
    this.continuationToken,
    this.visitorData,
    required this.fetchedAt,
  });

  final List<YtmHomeChip> chips;
  final List<YtmHomeShelf> shelves;
  final String? continuationToken;
  final String? visitorData;
  final DateTime fetchedAt;
}

class YtmMoodCategory {
  const YtmMoodCategory({
    required this.title,
    required this.browseId,
    this.params,
    this.groupTitle,
  });

  final String title;
  final String browseId;
  final String? params;
  final String? groupTitle;

  String get key => '$browseId::${params ?? ''}';
}

class YouTubeInnerTubeException implements Exception {
  const YouTubeInnerTubeException(
    this.message, {
    this.statusCode,
    this.isAuthExpired = false,
    this.retryAfter,
    this.isRateLimited = false,
  });

  final String message;
  final int? statusCode;
  final bool isAuthExpired;
  final Duration? retryAfter;
  final bool isRateLimited;

  @override
  String toString() => message;
}

class YtmRateLimitException implements Exception {
  const YtmRateLimitException(
    this.message, {
    this.retryAfter,
    this.statusCode,
  });

  final String message;
  final Duration? retryAfter;
  final int? statusCode;

  @override
  String toString() => message;
}

typedef YouTubeSessionUpdatedCallback = FutureOr<void> Function(
  YouTubeAccountSession updatedSession,
);

class YouTubeInnerTubeService {
  YouTubeInnerTubeService({
    http.Client? client,
    this.onSessionUpdated,
    Future<void> Function(Duration)? delayFn,
    double Function()? jitterFn,
    DateTime Function()? nowFn,
    this.allowLiveClientConfigFetch,
  })  : _ownsClient = client == null,
        _client = client ?? http.Client(),
        _delayFn = delayFn ?? Future<void>.delayed,
        _jitterFn = jitterFn ?? _defaultJitter,
        _nowFn = nowFn ?? DateTime.now;

  static const String _baseUrl = 'https://music.youtube.com/youtubei/v1';
  static const String _ytmHomeUrl = 'https://music.youtube.com';
  static const String youtubeWebOrigin = 'https://www.youtube.com';
  static const String webBrowseUrl =
      'https://www.youtube.com/youtubei/v1/browse?prettyPrint=false';
  static const String webAccountsListUrl =
      'https://www.youtube.com/youtubei/v1/account/accounts_list?prettyPrint=false';
  static const String webClientVersion = '2.20260707.00.00';
  static const String fallbackClientVersion = '1.20261006.10.00';
  static const Duration clientConfigCacheTtl = Duration(hours: 24);
  static const Duration rotateCookiesDebounce = Duration(seconds: 60);
  static const String rotateCookiesUrl =
      'https://accounts.youtube.com/RotateCookies';
  static const String rotateCookiesOrigin = 'https://accounts.youtube.com';
  static const String rotateCookiesBody = '[000,"-000000000000000000"]';
  static const List<Duration> retryBaseDelays = [
    Duration(milliseconds: 700),
    Duration(milliseconds: 2000),
    Duration(milliseconds: 4000),
  ];
  static const int consecutive403CooldownThreshold = 6;
  static const List<Duration> signedInCooldownLadder = [
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 40),
  ];

  static final Random _random = Random();
  static double _defaultJitter() => _random.nextDouble();

  static final RegExp _clientVersionRegex = RegExp(
    r'''['"]INNERTUBE_CLIENT_VERSION['"]\s*:\s*['"]([^'"]+)['"]''',
  );
  static final RegExp _visitorDataRegex = RegExp(
    r'''['"]VISITOR_DATA['"]\s*:\s*['"]([^'"]+)['"]''',
  );

  final bool _ownsClient;
  final http.Client _client;
  final Future<void> Function(Duration) _delayFn;
  final double Function() _jitterFn;
  final DateTime Function() _nowFn;
  final bool? allowLiveClientConfigFetch;
  YouTubeSessionUpdatedCallback? onSessionUpdated;

  String? _cachedClientVersion;
  String? _cachedVisitorData;
  DateTime? _clientConfigFetchedAt;
  Future<({String clientVersion, String? visitorData})>?
      _inflightClientConfigFetch;

  DateTime? _lastRotateCookiesAt;
  int _consecutive403Count = 0;
  int _cooldownEscalationIndex = 0;
  DateTime? _signedInCooldownUntil;
  Duration? _currentSignedInCooldownDuration;

  bool get hasInjectedClient => !_ownsClient;

  bool get _shouldFetchLiveClientConfig =>
      allowLiveClientConfigFetch ??
      !Platform.environment.containsKey('FLUTTER_TEST');

  @visibleForTesting
  int get consecutive403CountForTest => _consecutive403Count;

  @visibleForTesting
  DateTime? get signedInCooldownUntilForTest => _signedInCooldownUntil;

  @visibleForTesting
  Duration? get currentSignedInCooldownDurationForTest =>
      _currentSignedInCooldownDuration;

  @visibleForTesting
  bool get isInSignedInCooldownForTest {
    final until = _signedInCooldownUntil;
    return until != null && _nowFn().isBefore(until);
  }

  @visibleForTesting
  void resetClientConfigCacheForTest() {
    _cachedClientVersion = null;
    _cachedVisitorData = null;
    _clientConfigFetchedAt = null;
    _inflightClientConfigFetch = null;
  }

  void resetRotateCookiesDebounce() {
    _lastRotateCookiesAt = null;
  }

  void resetSignedInFailureState() {
    _resetConsecutive403State();
  }

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Extracts `INNERTUBE_CLIENT_VERSION` and `VISITOR_DATA` from YouTube Music
  /// HTML bootstrap payload (`ytcfg.set(...)`).
  static ({String? clientVersion, String? visitorData}) parseYtmBootstrapConfig(
    String html,
  ) {
    final versionMatch = _clientVersionRegex.firstMatch(html);
    final visitorMatch = _visitorDataRegex.firstMatch(html);
    final version = versionMatch?.group(1)?.trim();
    final visitor = visitorMatch?.group(1)?.trim();
    return (
      clientVersion:
          (version != null && version.isNotEmpty) ? version : null,
      visitorData: (visitor != null && visitor.isNotEmpty) ? visitor : null,
    );
  }

  /// Resolves live `INNERTUBE_CLIENT_VERSION` and `VISITOR_DATA` from
  /// `GET https://music.youtube.com` (`Cookie: SOCS=CAISAiAD`), cached for 24h,
  /// falling back to [fallbackClientVersion] when offline or in `FLUTTER_TEST`.
  Future<({String clientVersion, String? visitorData})> resolveClientConfig({
    bool forceRefresh = false,
    bool allowInTest = false,
  }) async {
    final now = _nowFn();
    if (!forceRefresh &&
        _cachedClientVersion != null &&
        _clientConfigFetchedAt != null &&
        now.difference(_clientConfigFetchedAt!) < clientConfigCacheTtl) {
      return (
        clientVersion: _cachedClientVersion!,
        visitorData: _cachedVisitorData,
      );
    }

    if (!allowInTest && !_shouldFetchLiveClientConfig) {
      return (
        clientVersion: _cachedClientVersion ?? fallbackClientVersion,
        visitorData: _cachedVisitorData,
      );
    }

    final inflight = _inflightClientConfigFetch;
    if (inflight != null && !forceRefresh) {
      return inflight;
    }

    final future = _fetchLiveClientConfig();
    _inflightClientConfigFetch = future;
    try {
      return await future;
    } finally {
      if (identical(_inflightClientConfigFetch, future)) {
        _inflightClientConfigFetch = null;
      }
    }
  }

  Future<({String clientVersion, String? visitorData})>
      _fetchLiveClientConfig() async {
    try {
      final response = await _client
          .get(
            Uri.parse(_ytmHomeUrl),
            headers: const {
              'Cookie': 'SOCS=CAISAiAD',
              'User-Agent': _publicUserAgent,
              'Accept-Language': 'en-US,en;q=0.9',
            },
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final parsed = parseYtmBootstrapConfig(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
        if (parsed.clientVersion != null) {
          _cachedClientVersion = parsed.clientVersion;
          if (parsed.visitorData != null) {
            _cachedVisitorData = parsed.visitorData;
          }
          _clientConfigFetchedAt = _nowFn();
          return (
            clientVersion: _cachedClientVersion!,
            visitorData: _cachedVisitorData,
          );
        }
      }
    } catch (_) {
      // Offline or transient bootstrap failure: keep cached or fallback version.
    }
    return (
      clientVersion: _cachedClientVersion ?? fallbackClientVersion,
      visitorData: _cachedVisitorData,
    );
  }

  /// Checks whether an authenticated InnerTube response indicates the session
  /// has been logged out (`responseContext.serviceTrackingParams` reports
  /// `logged_in=0` without any conflicting `logged_in=1`).
  static bool isLoggedOutResponseContext(Map<String, dynamic> root) {
    final ctx = root['responseContext'];
    if (ctx is! Map<String, dynamic>) return false;
    final stp = ctx['serviceTrackingParams'];
    if (stp is! List) return false;
    var sawLoggedOut = false;
    var sawLoggedIn = false;
    for (final entry in stp) {
      if (entry is! Map<String, dynamic>) continue;
      if (entry['key'] == 'logged_in') {
        final v = '${entry['value']}';
        if (v == '1') sawLoggedIn = true;
        if (v == '0') sawLoggedOut = true;
      }
      final params = entry['params'];
      if (params is List) {
        for (final p in params) {
          if (p is Map<String, dynamic> && p['key'] == 'logged_in') {
            final v = '${p['value']}';
            if (v == '1') sawLoggedIn = true;
            if (v == '0') sawLoggedOut = true;
          }
        }
      }
    }
    return sawLoggedOut && !sawLoggedIn;
  }

  static bool _isPermissionDeniedBody(List<int> bodyBytes) {
    if (bodyBytes.isEmpty) return false;
    final text = utf8.decode(bodyBytes, allowMalformed: true).toLowerCase();
    return text.contains('permission');
  }

  static Duration? _parseRetryAfterHeader(
    String? raw, {
    DateTime? now,
  }) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      return seconds <= 0 ? Duration.zero : Duration(seconds: seconds);
    }
    try {
      final target = HttpDate.parse(trimmed);
      final diff = target.difference((now ?? DateTime.now()).toUtc());
      return diff.isNegative ? Duration.zero : diff;
    } catch (_) {
      return null;
    }
  }

  static bool _textIndicatesRateLimit(String text) {
    if (text.isEmpty) return false;
    final upper = text.toUpperCase();
    return upper.contains('RESOURCE_EXHAUSTED') ||
        upper.contains('TOO_MANY_REQUESTS');
  }

  static bool _bodyIndicatesRateLimit(List<int> bodyBytes) {
    if (bodyBytes.isEmpty) return false;
    final text = utf8.decode(bodyBytes, allowMalformed: true);
    return _textIndicatesRateLimit(text);
  }

  static YtmRateLimitException? _detectRateLimitPayload(
    Map<String, dynamic> root,
  ) {
    final error = root['error'];
    if (error is Map<String, dynamic>) {
      final code = _parseIntValue(error['code']);
      final status = (error['status'] as String?) ?? '';
      final message = (error['message'] as String?) ?? '';
      final rawErrors = error['errors'];
      var reasonRateLimited = false;
      if (rawErrors is List) {
        for (final entry in rawErrors) {
          if (entry is! Map<String, dynamic>) continue;
          final reason = (entry['reason'] as String?) ?? '';
          final msg = (entry['message'] as String?) ?? '';
          if (_textIndicatesRateLimit(reason) || _textIndicatesRateLimit(msg)) {
            reasonRateLimited = true;
            break;
          }
        }
      }
      if (code == 429 ||
          code == 503 ||
          _textIndicatesRateLimit(status) ||
          _textIndicatesRateLimit(message) ||
          reasonRateLimited) {
        return YtmRateLimitException(
          message.isNotEmpty
              ? message
              : 'YouTube Music search rate limited (${status.isNotEmpty ? status : code ?? 429}).',
          statusCode: code,
        );
      }
    }
    final topStatus = root['status'];
    if (topStatus is String && _textIndicatesRateLimit(topStatus)) {
      return YtmRateLimitException(
        'YouTube Music search rate limited ($topStatus).',
        statusCode: 429,
      );
    }
    return null;
  }

  Duration _computeRetryDelay(int attempt, {String? retryAfterHeader}) {
    if (retryAfterHeader != null && retryAfterHeader.trim().isNotEmpty) {
      final seconds = int.tryParse(retryAfterHeader.trim());
      if (seconds != null) {
        if (seconds <= 0) return Duration.zero;
        final d = Duration(seconds: seconds);
        return d > const Duration(seconds: 10)
            ? const Duration(seconds: 10)
            : d;
      }
    }
    final base = retryBaseDelays[attempt.clamp(0, retryBaseDelays.length - 1)];
    final jitterFactor = _jitterFn().clamp(0.0, 1.0);
    final jitterMs = (base.inMilliseconds * 0.25 * jitterFactor).round();
    return Duration(milliseconds: base.inMilliseconds + jitterMs);
  }

  void _recordConsecutive403() {
    _consecutive403Count++;
    if (_consecutive403Count >= consecutive403CooldownThreshold) {
      final ladderIdx = _cooldownEscalationIndex.clamp(
        0,
        signedInCooldownLadder.length - 1,
      );
      final duration = signedInCooldownLadder[ladderIdx];
      _currentSignedInCooldownDuration = duration;
      _signedInCooldownUntil = _nowFn().add(duration);
      if (_cooldownEscalationIndex < signedInCooldownLadder.length - 1) {
        _cooldownEscalationIndex++;
      }
    }
  }

  void _resetConsecutive403State() {
    _consecutive403Count = 0;
    _cooldownEscalationIndex = 0;
    _signedInCooldownUntil = null;
    _currentSignedInCooldownDuration = null;
  }

  Future<void> _notifySessionUpdated(YouTubeAccountSession updated) async {
    final callback = onSessionUpdated;
    if (callback == null) return;
    try {
      await callback(updated);
    } catch (_) {
      // Best-effort persistence; never log raw cookies.
    }
  }

  Future<YouTubeAccountSession?> _mergeAndNotifyResponseCookies(
    YouTubeAccountSession session,
    http.Response response,
  ) async {
    final updated = YouTubeAuthService.mergeResponseSetCookies(
      session,
      response.headers,
      now: _nowFn(),
    );
    if (updated != null) {
      await _notifySessionUpdated(updated);
    }
    return updated;
  }

  /// Rotates session cookies via `POST https://accounts.youtube.com/RotateCookies`.
  ///
  /// Debounced to at least 60 seconds between calls to avoid HTTP 429.
  /// Returns:
  /// - updated [YouTubeAccountSession] (or unchanged [session]) on HTTP 200
  /// - `null` when skipped by debounce or on non-401 error status (e.g. 429/5xx)
  /// Throws [YouTubeInnerTubeException] with `isAuthExpired: true` on HTTP 401.
  Future<YouTubeAccountSession?> rotateCookies(
    YouTubeAccountSession session, {
    bool force = false,
  }) async {
    final now = _nowFn();
    if (!force &&
        _lastRotateCookiesAt != null &&
        now.difference(_lastRotateCookiesAt!) < rotateCookiesDebounce) {
      return null;
    }
    _lastRotateCookiesAt = now;

    final response = await _client
        .post(
          Uri.parse(rotateCookiesUrl),
          headers: {
            'Origin': rotateCookiesOrigin,
            'Content-Type': 'application/json',
            'Cookie': session.cookie,
            'User-Agent': _publicUserAgent,
          },
          body: rotateCookiesBody,
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401) {
      throw const YouTubeInnerTubeException(
        'YouTube Music session expired during cookie rotation (401). Please sign in again.',
        statusCode: 401,
        isAuthExpired: true,
      );
    }

    if (response.statusCode == 200) {
      final updated = await _mergeAndNotifyResponseCookies(session, response);
      return updated ?? session;
    }

    return null;
  }

  /// Lightweight cookie refresh against `music.youtube.com` (`/sw.js_data`,
  /// falling back to `/`) to pick up refreshed `Set-Cookie` headers without
  /// triggering sign-out on errors.
  Future<YouTubeAccountSession?> refreshCookiesFromOrigin(
    YouTubeAccountSession session,
  ) async {
    final effectiveAuthUser =
        session.authUser.trim().isNotEmpty ? session.authUser.trim() : '0';
    final headers = <String, String>{
      'Cookie': session.cookie,
      'User-Agent': _publicUserAgent,
      'Origin': _ytmHomeUrl,
      'Referer': '$_ytmHomeUrl/',
      'X-Goog-AuthUser': effectiveAuthUser,
    };

    for (final url in const [
      '$_ytmHomeUrl/sw.js_data',
      '$_ytmHomeUrl/',
    ]) {
      try {
        final response = await _client
            .get(Uri.parse(url), headers: headers)
            .timeout(const Duration(seconds: 10));
        final updated = await _mergeAndNotifyResponseCookies(session, response);
        if (updated != null && updated.cookie != session.cookie) {
          return updated;
        }
      } catch (_) {
        // Best-effort refresh; never sign out on transient errors.
      }
    }
    return null;
  }

  /// Attempts silent cookie recovery via `RotateCookies` (forced) followed by
  /// origin cookie refresh. Never throws `isAuthExpired`.
  Future<YouTubeAccountSession?> attemptSilentSessionRecovery(
    YouTubeAccountSession session,
  ) async {
    try {
      final rotated = await rotateCookies(session, force: true);
      if (rotated != null && rotated.cookie != session.cookie) {
        return rotated;
      }
    } catch (_) {
      // Swallow 401/network errors during silent recovery and try origin GET.
    }
    return refreshCookiesFromOrigin(session);
  }

  Map<String, dynamic> _buildContext(
    YouTubeAccountSession session, {
    required String clientVersion,
    String hl = 'en',
    String gl = 'US',
    String? visitorDataOverride,
  }) {
    final effectiveVisitor = (visitorDataOverride != null &&
            visitorDataOverride.trim().isNotEmpty)
        ? visitorDataOverride.trim()
        : session.visitorData;
    return {
      'client': {
        'clientName': 'WEB_REMIX',
        'clientVersion': clientVersion,
        'hl': hl,
        'gl': gl,
        if (effectiveVisitor.isNotEmpty) 'visitorData': effectiveVisitor,
      },
      'user': {
        'lockedSafetyMode': false,
      },
    };
  }

  static const String _publicUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String _songsSearchParams = 'EgWKAQIIAWoMEAMQBBAJEAoQBRAV';
  static const String _videosSearchParams = 'EgWKAQIQAWoMEAMQBBAJEAoQBRAV';
  static const String _albumsSearchParams = 'EgWKAQIYAWoMEAMQBBAJEAoQBRAV';
  static const String _artistsSearchParams = 'EgWKAQIgAWoMEAMQBBAJEAoQBRAV';

  Uri _buildEndpointUri(
    String endpoint, {
    Map<String, String>? queryParams,
  }) {
    final base = Uri.parse('$_baseUrl/$endpoint');
    final mergedQuery = <String, String>{
      'prettyPrint': 'false',
      ...?queryParams,
    };
    return base.replace(queryParameters: mergedQuery);
  }

  Future<Map<String, dynamic>> _postPublic(
    String endpoint,
    Map<String, dynamic> body, {
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
    Map<String, String>? queryParams,
    int? maxRetries,
  }) async {
    final config = await resolveClientConfig();
    final trimmedVisitor = (visitorData?.trim().isNotEmpty == true)
        ? visitorData!.trim()
        : (config.visitorData?.trim() ?? '');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': _publicUserAgent,
      'Origin': 'https://music.youtube.com',
      'Referer': 'https://music.youtube.com/',
      'Accept-Language':
          hl == 'vi' ? 'vi-VN,vi;q=0.9,en;q=0.8' : 'en-US,en;q=0.9',
      if (trimmedVisitor.isNotEmpty) 'X-Goog-Visitor-Id': trimmedVisitor,
    };
    final payload = {
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': config.clientVersion,
          'hl': hl,
          'gl': gl,
          if (trimmedVisitor.isNotEmpty) 'visitorData': trimmedVisitor,
        },
        'user': {
          'lockedSafetyMode': false,
        },
      },
      ...body,
    };

    final uri = _buildEndpointUri(endpoint, queryParams: queryParams);
    final encodedPayload = jsonEncode(payload);
    final retryBudget = (maxRetries ?? retryBaseDelays.length).clamp(
      0,
      retryBaseDelays.length,
    );

    for (var attempt = 0; attempt <= retryBudget; attempt++) {
      final response = await _client
          .post(uri, headers: headers, body: encodedPayload)
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 429 ||
          response.statusCode == 502 ||
          response.statusCode == 503 ||
          response.statusCode == 504) {
        if (attempt < retryBudget) {
          final delay = _computeRetryDelay(
            attempt,
            retryAfterHeader:
                (response.statusCode == 429 || response.statusCode == 503)
                    ? response.headers['retry-after']
                    : null,
          );
          if (delay > Duration.zero) {
            await _delayFn(delay);
          }
          continue;
        }
        final retryAfter = _parseRetryAfterHeader(
          response.headers['retry-after'],
          now: _nowFn(),
        );
        final isThrottle = response.statusCode == 429 ||
            response.statusCode == 503 ||
            _bodyIndicatesRateLimit(response.bodyBytes);
        throw YouTubeInnerTubeException(
          'YouTube Music public request failed (${response.statusCode}).',
          statusCode: response.statusCode,
          retryAfter: retryAfter,
          isRateLimited: isThrottle,
        );
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final retryAfter = _parseRetryAfterHeader(
          response.headers['retry-after'],
          now: _nowFn(),
        );
        final isThrottle = _bodyIndicatesRateLimit(response.bodyBytes);
        throw YouTubeInnerTubeException(
          'YouTube Music public request failed (${response.statusCode}).',
          statusCode: response.statusCode,
          retryAfter: retryAfter,
          isRateLimited: isThrottle,
        );
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const YouTubeInnerTubeException(
          'Invalid InnerTube JSON response.',
        );
      }
      return decoded;
    }

    throw const YouTubeInnerTubeException(
      'YouTube Music public request failed after retries.',
    );
  }

  /// Performs an anonymous YouTube Music `WEB_REMIX` search so unsigned users
  /// can search and stream public tracks reliably without web scraping failures.
  ///
  /// When [allowBroadFallback] is `false`, only the Songs-filtered search
  /// (`_songsSearchParams`) is used (no unfiltered fallback), so callers such
  /// as studio-audio counterpart resolution never receive video results.
  Future<List<Song>> searchPublicSongs(
    String query, {
    int limit = 20,
    String? visitorData,
    bool allowBroadFallback = true,
    String hl = 'en',
    String gl = 'US',
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];

    final filtered = await _postPublic(
      'search',
      {
        'query': trimmed,
        'params': _songsSearchParams,
      },
      visitorData: visitorData,
      hl: hl,
      gl: gl,
    );
    var songs = parseSongsFromBrowse(
      filtered,
      defaultAlbum: 'YouTube Music',
    );
    if (songs.isEmpty && allowBroadFallback) {
      final broad = await _postPublic(
        'search',
        {'query': trimmed},
        visitorData: visitorData,
        hl: hl,
        gl: gl,
      );
      songs = parseSongsFromBrowse(
        broad,
        defaultAlbum: 'YouTube Music',
      );
    }
    if (songs.length <= limit) return songs;
    return songs.sublist(0, limit);
  }

  /// Searches YouTube Music for Spotify track matching candidates, preserving
  /// full artist credits and accurate `SONG` vs `VIDEO` classification via
  /// [extractMusicVideoType] and [isMusicVideoResponsiveItem].
  ///
  /// When [includeVideos] is `false` (Pass 1), only the Songs-filtered endpoint
  /// is queried. When [includeVideos] is `true` (Pass 2 / manual search), both
  /// Songs and Videos filtered endpoints are queried and merged with Songs
  /// prioritized first and deduplicated by `videoId`.
  Future<List<YtmMatchCandidate>> searchSpotifyCandidates(
    String query, {
    YouTubeAccountSession? session,
    bool includeVideos = false,
    int songLimit = 5,
    int videoLimit = 3,
    String hl = 'en',
    String gl = 'US',
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    if (songLimit <= 0 && (!includeVideos || videoLimit <= 0)) return const [];

    Future<Map<String, dynamic>> runSearch(String params) async {
      final body = <String, dynamic>{
        'query': trimmed,
        'params': params,
      };
      Map<String, dynamic> response;
      // Prefer anonymous search first (no cookies/session needed); fall back
      // to signed-in session if available and anonymous search fails.
      try {
        response = await _postPublic(
          'search',
          body,
          hl: hl,
          gl: gl,
          maxRetries: 0,
        );
      } on YouTubeInnerTubeException catch (e) {
        if (session != null && session.isValid) {
          try {
            response = await _post(
              'search',
              body,
              session,
              hl: hl,
              gl: gl,
              maxRetries: 0,
            );
          } on YouTubeInnerTubeException catch (authErr) {
            if (authErr.isRateLimited) {
              throw YtmRateLimitException(
                authErr.message,
                retryAfter: authErr.retryAfter ?? e.retryAfter,
                statusCode: authErr.statusCode ?? e.statusCode,
              );
            }
            rethrow;
          }
        } else if (e.isRateLimited) {
          throw YtmRateLimitException(
            e.message,
            retryAfter: e.retryAfter,
            statusCode: e.statusCode,
          );
        } else {
          rethrow;
        }
      } catch (_) {
        if (session != null && session.isValid) {
          try {
            response = await _post(
              'search',
              body,
              session,
              hl: hl,
              gl: gl,
              maxRetries: 0,
            );
          } on YouTubeInnerTubeException catch (authErr) {
            if (authErr.isRateLimited) {
              throw YtmRateLimitException(
                authErr.message,
                retryAfter: authErr.retryAfter,
                statusCode: authErr.statusCode,
              );
            }
            rethrow;
          }
        } else {
          rethrow;
        }
      }

      final payloadThrottle = _detectRateLimitPayload(response);
      if (payloadThrottle != null) {
        throw payloadThrottle;
      }
      return response;
    }

    final songs = <YtmMatchCandidate>[];
    final videos = <YtmMatchCandidate>[];
    final seenVideoIds = <String>{};
    final seenSongKeys = <String>{};

    if (songLimit > 0) {
      final songResponse = await runSearch(_songsSearchParams);
      final parsedSongs = parseSpotifyMatchCandidates(
        songResponse,
        defaultIsMusicVideo: false,
      );
      for (final candidate in parsedSongs) {
        if (!seenVideoIds.add(candidate.videoId)) continue;
        final dedupeKey =
            '${candidate.title.toLowerCase()}|${candidate.artists.join(', ').toLowerCase()}';
        if (!seenSongKeys.add(dedupeKey)) continue;
        songs.add(candidate);
        if (songs.length >= songLimit) break;
      }
    }

    if (includeVideos && videoLimit > 0) {
      try {
        final videoResponse = await runSearch(_videosSearchParams);
        final parsedVideos = parseSpotifyMatchCandidates(
          videoResponse,
          defaultIsMusicVideo: true,
        );
        for (final candidate in parsedVideos) {
          if (!seenVideoIds.add(candidate.videoId)) continue;
          videos.add(candidate);
          if (videos.length >= videoLimit) break;
        }
      } on YtmRateLimitException {
        rethrow;
      } catch (_) {
        // Keep song hits if the secondary video lookup fails transiently.
      }
    }

    return List<YtmMatchCandidate>.unmodifiable([...songs, ...videos]);
  }

  /// Parses `musicResponsiveListItemRenderer` items from an InnerTube search
  /// response into [YtmMatchCandidate] objects with full artist lists and
  /// `SONG` vs `VIDEO` metadata.
  static List<YtmMatchCandidate> parseSpotifyMatchCandidates(
    Map<String, dynamic> root, {
    bool defaultIsMusicVideo = false,
  }) {
    final items = _findAllByKey(root, 'musicResponsiveListItemRenderer');
    final results = <YtmMatchCandidate>[];
    final seenIds = <String>{};

    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final candidate = _parseResponsiveMatchCandidate(
        raw,
        defaultAlbum: 'YouTube Music',
        defaultIsMusicVideo: defaultIsMusicVideo,
      );
      if (candidate == null) continue;
      if (seenIds.add(candidate.videoId)) {
        results.add(candidate);
      }
    }

    return results;
  }

  static YtmMatchCandidate? _parseResponsiveMatchCandidate(
    Map<String, dynamic> renderer, {
    required String defaultAlbum,
    required bool defaultIsMusicVideo,
  }) {
    final videoId = _extractVideoIdFromResponsive(renderer);
    if (videoId == null || videoId.isEmpty) return null;

    final flexColumns = renderer['flexColumns'] as List<dynamic>? ?? const [];
    String title = '';
    if (flexColumns.isNotEmpty) {
      final col0 = flexColumns[0]?['musicResponsiveListItemFlexColumnRenderer'];
      if (col0 is Map<String, dynamic>) {
        title = _extractRunsText(col0['text']);
      }
    }
    if (title.isEmpty) return null;

    final candidateArtists = <String>[];
    String album = defaultAlbum;
    int durationMs = 0;

    if (flexColumns.length > 1) {
      final col1 = flexColumns[1]?['musicResponsiveListItemFlexColumnRenderer'];
      if (col1 is Map<String, dynamic>) {
        final runs = (col1['text']?['runs'] as List<dynamic>?) ?? const [];
        for (final run in runs) {
          if (run is! Map<String, dynamic>) continue;
          final text = (run['text'] as String? ?? '').trim();
          if (text.isEmpty || text == '•' || text == ',' || text == '&') {
            continue;
          }

          final parsedDuration = parseDurationMs(text);
          if (parsedDuration > 0 && durationMs == 0) {
            durationMs = parsedDuration;
            continue;
          }

          if (_looksLikeMetadataBadge(text)) continue;

          final navBrowseId = run['navigationEndpoint']?['browseEndpoint']
              ?['browseId'] as String?;
          if (navBrowseId != null && navBrowseId.startsWith('MPRE')) {
            album = text;
          } else {
            candidateArtists.add(text);
          }
        }
      }
    }

    if (durationMs == 0) {
      final fixedCols = renderer['fixedColumns'] as List<dynamic>? ?? const [];
      for (final col in fixedCols) {
        final fixedRenderer = col?['musicResponsiveListItemFixedColumnRenderer'];
        if (fixedRenderer is Map<String, dynamic>) {
          final text = _extractRunsText(fixedRenderer['text']);
          final ms = parseDurationMs(text);
          if (ms > 0) {
            durationMs = ms;
            break;
          }
        }
      }
    }

    final artworkUrl = _extractThumbnailUrl(
      renderer['thumbnail']?['musicThumbnailRenderer']?['thumbnail'] ??
          renderer['thumbnail'],
    );

    final artists = candidateArtists.isNotEmpty
        ? List<String>.unmodifiable(candidateArtists)
        : const <String>['YouTube Music'];
    final artistLine = artists.join(', ');

    final videoType = extractMusicVideoType(renderer);
    final bool isMusicVideo;
    if (videoType == musicVideoTypeAtv) {
      isMusicVideo = false;
    } else if (videoType == musicVideoTypeOmv ||
        videoType == musicVideoTypeUgc) {
      isMusicVideo = true;
    } else if (hasWideThumbnail(renderer)) {
      isMusicVideo = true;
    } else {
      isMusicVideo = defaultIsMusicVideo;
    }

    final song = _buildYtmSong(
      videoId: videoId,
      title: title,
      artist: artistLine,
      album: album,
      durationMs: durationMs,
      artworkUrl: artworkUrl,
    );

    return YtmMatchCandidate(
      song: song,
      videoId: videoId,
      title: title,
      artists: artists,
      album: album,
      durationMs: durationMs,
      artworkUrl: artworkUrl,
      isMusicVideo: isMusicVideo,
    );
  }

  /// Performs a unified YouTube Music search returning Top Result, Songs,
  /// Artists, Albums, and Playlists in one call.
  ///
  /// [filter] may be `'songs'`, `'artists'`, `'albums'`, or `null`/`'all'`.
  Future<YtmSearchResult> searchUnified(
    String query, {
    YouTubeAccountSession? session,
    String? filter,
    String? params,
    String hl = 'en',
    String gl = 'US',
    int limit = 25,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return const YtmSearchResult();

    final normalizedFilter = filter?.trim().toLowerCase();
    final effectiveParams = params ??
        switch (normalizedFilter) {
          'songs' => _songsSearchParams,
          'albums' => _albumsSearchParams,
          'artists' => _artistsSearchParams,
          _ => null,
        };
    final body = <String, dynamic>{
      'query': trimmed,
      if (effectiveParams != null && effectiveParams.isNotEmpty)
        'params': effectiveParams,
    };

    Future<Map<String, dynamic>> execute(YouTubeAccountSession? s) {
      if (s != null && s.isValid) {
        return _post('search', body, s, hl: hl, gl: gl);
      }
      return _postPublic('search', body, hl: hl, gl: gl);
    }

    Map<String, dynamic> response;
    if (session != null && session.isValid) {
      try {
        response = await execute(session);
      } on YouTubeInnerTubeException catch (e) {
        if (e.isAuthExpired) rethrow;
        response = await execute(null);
      } catch (_) {
        response = await execute(null);
      }
    } else {
      response = await execute(null);
    }

    var parsed = parseUnifiedSearchResults(
      response,
      filter: normalizedFilter,
      limit: limit,
    );

    if ((normalizedFilter == null || normalizedFilter == 'all') &&
        parsed.songs.length < 6) {
      try {
        final songsOnlyBody = <String, dynamic>{
          'query': trimmed,
          'params': _songsSearchParams,
        };
        final songsJson = await _postPublic(
          'search',
          songsOnlyBody,
          hl: hl,
          gl: gl,
        );
        final extraSongs = parseSongsFromBrowse(
          songsJson,
          defaultAlbum: 'YouTube Music',
        );
        if (extraSongs.isNotEmpty) {
          final seenIds = parsed.songs.map((s) => s.id).toSet();
          final merged = List<Song>.from(parsed.songs);
          for (final song in extraSongs) {
            if (seenIds.add(song.id)) {
              merged.add(song);
              if (merged.length >= limit) break;
            }
          }
          parsed = YtmSearchResult(
            topResult: parsed.topResult,
            songs: List<Song>.unmodifiable(merged),
            artists: parsed.artists,
            albums: parsed.albums,
            playlists: parsed.playlists,
          );
        }
      } catch (_) {
        // Keep primary unified search results when supplemental song query fails.
      }
    }

    return parsed;
  }

  Future<Map<String, dynamic>> _post(
    String endpoint,
    Map<String, dynamic> body,
    YouTubeAccountSession session, {
    String hl = 'en',
    String gl = 'US',
    String? visitorDataOverride,
    Map<String, String>? queryParams,
    bool allowAuthRecovery = true,
    bool omitPageId = false,
    int? maxRetries,
  }) async {
    final cooldownUntil = _signedInCooldownUntil;
    if (cooldownUntil != null && _nowFn().isBefore(cooldownUntil)) {
      throw const YouTubeInnerTubeException(
        'YouTube Music signed-in requests are temporarily cooling down after repeated HTTP 403 responses.',
        statusCode: 403,
        isAuthExpired: false,
      );
    }

    final config = await resolveClientConfig();
    final effectiveVisitor = (visitorDataOverride != null &&
            visitorDataOverride.trim().isNotEmpty)
        ? visitorDataOverride.trim()
        : (session.visitorData.trim().isNotEmpty
            ? session.visitorData.trim()
            : (config.visitorData?.trim() ?? ''));
    final effectiveSession = (effectiveVisitor.isNotEmpty &&
            effectiveVisitor != session.visitorData)
        ? session.copyWith(visitorData: effectiveVisitor)
        : session;
    final headers = YouTubeAuthService.buildAuthHeaders(
      effectiveSession,
      omitPageId: omitPageId,
    );
    headers['Accept-Language'] =
        hl == 'vi' ? 'vi-VN,vi;q=0.9,en;q=0.8' : 'en-US,en;q=0.9';
    final payload = {
      'context': _buildContext(
        effectiveSession,
        clientVersion: config.clientVersion,
        hl: hl,
        gl: gl,
      ),
      ...body,
    };

    final uri = _buildEndpointUri(endpoint, queryParams: queryParams);
    final encodedPayload = jsonEncode(payload);
    final retryBudget = (maxRetries ?? retryBaseDelays.length).clamp(
      0,
      retryBaseDelays.length,
    );

    for (var attempt = 0; attempt <= retryBudget; attempt++) {
      final response = await _client
          .post(uri, headers: headers, body: encodedPayload)
          .timeout(const Duration(seconds: 20));

      if (response.statusCode == 401) {
        if (allowAuthRecovery) {
          final recovered =
              await attemptSilentSessionRecovery(effectiveSession);
          if (recovered != null && recovered.cookie != effectiveSession.cookie) {
            return _post(
              endpoint,
              body,
              recovered,
              hl: hl,
              gl: gl,
              visitorDataOverride: visitorDataOverride,
              queryParams: queryParams,
              allowAuthRecovery: false,
              omitPageId: omitPageId,
              maxRetries: maxRetries,
            );
          }
        }
        throw const YouTubeInnerTubeException(
          'YouTube Music session expired or unauthorized (401). Please sign in again.',
          statusCode: 401,
          isAuthExpired: true,
        );
      }

      if (response.statusCode == 403) {
        if (_isPermissionDeniedBody(response.bodyBytes)) {
          throw const YouTubeInnerTubeException(
            'YouTube Music permission error (403).',
            statusCode: 403,
            isAuthExpired: false,
          );
        }
        if (attempt < retryBudget) {
          final delay = _computeRetryDelay(attempt);
          if (delay > Duration.zero) {
            await _delayFn(delay);
          }
          continue;
        }
        _recordConsecutive403();
        throw const YouTubeInnerTubeException(
          'YouTube Music request temporarily forbidden (403).',
          statusCode: 403,
          isAuthExpired: false,
        );
      }

      if (response.statusCode == 429 ||
          response.statusCode == 500 ||
          response.statusCode == 502 ||
          response.statusCode == 503 ||
          response.statusCode == 504) {
        if (attempt < retryBudget) {
          final delay = _computeRetryDelay(
            attempt,
            retryAfterHeader:
                (response.statusCode == 429 || response.statusCode == 503)
                    ? response.headers['retry-after']
                    : null,
          );
          if (delay > Duration.zero) {
            await _delayFn(delay);
          }
          continue;
        }
        final retryAfter = _parseRetryAfterHeader(
          response.headers['retry-after'],
          now: _nowFn(),
        );
        final isThrottle = response.statusCode == 429 ||
            response.statusCode == 503 ||
            _bodyIndicatesRateLimit(response.bodyBytes);
        throw YouTubeInnerTubeException(
          'YouTube Music API request failed (${response.statusCode}).',
          statusCode: response.statusCode,
          retryAfter: retryAfter,
          isRateLimited: isThrottle,
        );
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final retryAfter = _parseRetryAfterHeader(
          response.headers['retry-after'],
          now: _nowFn(),
        );
        final isThrottle = _bodyIndicatesRateLimit(response.bodyBytes);
        throw YouTubeInnerTubeException(
          'YouTube Music API request failed (${response.statusCode}).',
          statusCode: response.statusCode,
          retryAfter: retryAfter,
          isRateLimited: isThrottle,
        );
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map<String, dynamic>) {
        throw const YouTubeInnerTubeException(
          'Invalid InnerTube JSON response.',
        );
      }

      if (isLoggedOutResponseContext(decoded)) {
        if (allowAuthRecovery) {
          final recovered =
              await attemptSilentSessionRecovery(effectiveSession);
          if (recovered != null && recovered.cookie != effectiveSession.cookie) {
            return _post(
              endpoint,
              body,
              recovered,
              hl: hl,
              gl: gl,
              visitorDataOverride: visitorDataOverride,
              queryParams: queryParams,
              allowAuthRecovery: false,
              omitPageId: omitPageId,
              maxRetries: maxRetries,
            );
          }
        }
        throw YouTubeInnerTubeException(
          'YouTube Music session is no longer logged in (logged_in=0). Please sign in again.',
          statusCode: response.statusCode,
          isAuthExpired: true,
        );
      }

      _resetConsecutive403State();
      await _mergeAndNotifyResponseCookies(session, response);
      return decoded;
    }

    throw const YouTubeInnerTubeException(
      'YouTube Music API retry budget exhausted.',
    );
  }

  Future<YtmAccountProfile?> getAccountInfo(
    YouTubeAccountSession session,
  ) async {
    final json = await _post('account/account_menu', {}, session);
    return parseAccountProfile(json);
  }

  /// Parses whether a signed-in `www.youtube.com/youtubei/v1/browse` response
  /// belongs to a YouTube Premium account by checking
  /// `topbar.desktopTopbarRenderer.logo.topbarLogoRenderer` for
  /// `iconImage.iconType == 'YOUTUBE_PREMIUM_LOGO'` or `tooltipText` containing
  /// `'premium'` (case-insensitive).
  static bool parseIsPremiumFromBrowse(Map<String, dynamic> root) {
    final topbar = root['topbar'];
    if (topbar is! Map<String, dynamic>) return false;

    Map<String, dynamic>? logoRenderer;
    final desktopTopbar = topbar['desktopTopbarRenderer'];
    if (desktopTopbar is Map<String, dynamic>) {
      final logo = desktopTopbar['logo'];
      if (logo is Map<String, dynamic>) {
        final candidate = logo['topbarLogoRenderer'];
        if (candidate is Map<String, dynamic>) {
          logoRenderer = candidate;
        }
      }
    }
    logoRenderer ??=
        _findFirstByKey(topbar, 'topbarLogoRenderer') as Map<String, dynamic>?;
    if (logoRenderer == null) return false;

    final iconImage = logoRenderer['iconImage'];
    if (iconImage is Map<String, dynamic>) {
      final iconType = (iconImage['iconType'] as String?)?.trim().toUpperCase();
      if (iconType == 'YOUTUBE_PREMIUM_LOGO') {
        return true;
      }
    }

    final tooltipNode = logoRenderer['tooltipText'];
    final tooltipText = tooltipNode is String
        ? tooltipNode.trim()
        : _extractRunsText(tooltipNode);
    if (tooltipText.toLowerCase().contains('premium')) {
      return true;
    }

    return false;
  }

  /// Checks whether [session] has an active YouTube Premium entitlement via a
  /// signed-in `WEB` `FEwhat_to_watch` browse call on `https://www.youtube.com`.
  Future<bool> checkIsPremium(YouTubeAccountSession session) async {
    final effectiveVisitor = session.visitorData.trim();
    final headers = YouTubeAuthService.buildAuthHeaders(
      session,
      origin: youtubeWebOrigin,
    );
    headers['Accept-Language'] = 'en-US,en;q=0.9';
    headers['User-Agent'] = _publicUserAgent;
    headers['X-Youtube-Client-Name'] = '1';
    headers['X-Youtube-Client-Version'] = webClientVersion;

    final payload = <String, dynamic>{
      'context': {
        'client': {
          'clientName': 'WEB',
          'clientVersion': webClientVersion,
          'hl': 'en',
          'gl': 'US',
          if (effectiveVisitor.isNotEmpty) 'visitorData': effectiveVisitor,
        },
        'user': {
          'lockedSafetyMode': false,
        },
      },
      'browseId': 'FEwhat_to_watch',
    };

    final response = await _client
        .post(
          Uri.parse(webBrowseUrl),
          headers: headers,
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 401) {
      throw const YouTubeInnerTubeException(
        'YouTube session expired or unauthorized (401). Please sign in again.',
        statusCode: 401,
        isAuthExpired: true,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw YouTubeInnerTubeException(
        'YouTube Premium check failed (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const YouTubeInnerTubeException('Invalid InnerTube JSON response.');
    }

    if (isLoggedOutResponseContext(decoded)) {
      throw YouTubeInnerTubeException(
        'YouTube session is no longer logged in (logged_in=0). Please sign in again.',
        statusCode: response.statusCode,
        isAuthExpired: true,
      );
    }

    await _mergeAndNotifyResponseCookies(session, response);
    return parseIsPremiumFromBrowse(decoded);
  }

  /// Extracts a continuation token from InnerTube `nextContinuationData` or
  /// `continuationItemRenderer.continuationEndpoint.continuationCommand`.
  static String? extractContinuationToken(Map<String, dynamic> root) {
    final nextNodes = _findAllByKey(root, 'nextContinuationData');
    for (final node in nextNodes) {
      if (node is Map<String, dynamic>) {
        final token = (node['continuation'] as String?)?.trim();
        if (token != null && token.isNotEmpty) return token;
      }
    }
    final itemNodes = _findAllByKey(root, 'continuationItemRenderer');
    for (final node in itemNodes) {
      if (node is Map<String, dynamic>) {
        final token = (node['continuationEndpoint']?['continuationCommand']
                ?['token'] as String?)
            ?.trim();
        if (token != null && token.isNotEmpty) return token;
      }
    }
    return null;
  }

  /// Extracts a continuation token from a single `continuationItemRenderer`,
  /// supporting both direct `continuationCommand.token` and nested
  /// `commandExecutorCommand.commands[].continuationCommand.token`.
  static String? _extractContinuationFromItemRenderer(
    Map<String, dynamic> renderer,
  ) {
    final endpoint = renderer['continuationEndpoint'];
    if (endpoint is! Map<String, dynamic>) return null;

    final direct =
        (endpoint['continuationCommand']?['token'] as String?)?.trim();
    if (direct != null && direct.isNotEmpty) return direct;

    final commands =
        endpoint['commandExecutorCommand']?['commands'] as List<dynamic>?;
    if (commands != null) {
      for (final cmd in commands) {
        if (cmd is! Map<String, dynamic>) continue;
        final tok =
            (cmd['continuationCommand']?['token'] as String?)?.trim();
        if (tok != null && tok.isNotEmpty) return tok;
      }
    }
    return null;
  }

  static String? _extractContinuationFromItems(List<dynamic> items) {
    for (final entry in items) {
      if (entry is! Map<String, dynamic>) continue;
      final renderer = entry['continuationItemRenderer'];
      if (renderer is Map<String, dynamic>) {
        final token = _extractContinuationFromItemRenderer(renderer);
        if (token != null && token.isNotEmpty) return token;
      }
    }
    return null;
  }

  /// Extracts a continuation token strictly scoped to [shelf]: checks
  /// `continuationItemRenderer` inside `shelf['contents']` (or `shelf['items']`)
  /// FIRST, then local `shelf['continuations']`. Never reads outer
  /// `sectionListRenderer.continuations`.
  static String? _extractShelfContinuationToken(Map<String, dynamic> shelf) {
    final contents = shelf['contents'] as List<dynamic>? ??
        shelf['items'] as List<dynamic>?;
    if (contents != null) {
      final fromItems = _extractContinuationFromItems(contents);
      if (fromItems != null && fromItems.isNotEmpty) return fromItems;
    }

    final continuations = shelf['continuations'] as List<dynamic>?;
    if (continuations != null) {
      for (final cont in continuations) {
        if (cont is! Map<String, dynamic>) continue;
        final token =
            (cont['nextContinuationData']?['continuation'] as String?)?.trim();
        if (token != null && token.isNotEmpty) return token;
      }
    }
    return null;
  }

  static String? _resolveNextRadioPlaylistId(
    String browseId,
    Map<String, dynamic> browseJson,
  ) {
    final watchPlaylist = _findFirstByKey(browseJson, 'watchPlaylistEndpoint');
    if (watchPlaylist is Map<String, dynamic>) {
      final watchPlaylistId = (watchPlaylist['playlistId'] as String?)?.trim();
      if (watchPlaylistId != null && watchPlaylistId.isNotEmpty) {
        return normalizeRawPlaylistId(watchPlaylistId);
      }
    }
    final normalizedRawId = normalizeRawPlaylistId(browseId);
    if (normalizedRawId.toUpperCase().startsWith('RD')) {
      return normalizedRawId;
    }
    return null;
  }

  Future<List<Song>> _fetchPlaylistPanelTracksViaNext(
    YouTubeAccountSession? session,
    String rawPlaylistId, {
    required String defaultAlbum,
    String? fallbackArtworkUrl,
    String hl = 'en',
    String gl = 'US',
    int maxRadioPages = 2,
  }) async {
    final playlistId = normalizeRawPlaylistId(rawPlaylistId);
    if (playlistId.isEmpty || maxRadioPages <= 0) return const [];

    final allSongs = <Song>[];
    final seenSongIds = <String>{};
    final seenTokens = <String>{};

    var responseJson = (session != null && session.isValid)
        ? await _post(
            'next',
            {
              'playlistId': playlistId,
              'enablePersistentPlaylistPanel': true,
              'isAudioOnly': true,
            },
            session,
            hl: hl,
            gl: gl,
          )
        : await _postPublic(
            'next',
            {
              'playlistId': playlistId,
              'enablePersistentPlaylistPanel': true,
              'isAudioOnly': true,
            },
            hl: hl,
            gl: gl,
          );
    var visitorData =
        (responseJson['responseContext'] as Map<String, dynamic>?)?['visitorData']
            as String?;

    for (var page = 0; page < maxRadioPages; page++) {
      final parsed = _parsePlaylistPanelDetailed(
        responseJson,
        defaultAlbum: defaultAlbum,
        fallbackArtworkUrl: fallbackArtworkUrl,
      );
      var addedOnPage = 0;
      for (final song in parsed.tracks) {
        if (seenSongIds.add(song.id)) {
          allSongs.add(song);
          addedOnPage++;
        }
      }
      if (page > 0 && addedOnPage == 0) break;
      if (page + 1 >= maxRadioPages) break;

      final nextToken = parsed.continuationToken;
      if (nextToken == null || !seenTokens.add(nextToken)) break;

      responseJson = (session != null && session.isValid)
          ? await _post(
              'next',
              {'continuation': nextToken},
              session,
              hl: hl,
              gl: gl,
              visitorDataOverride: visitorData,
            )
          : await _postPublic(
              'next',
              {'continuation': nextToken},
              visitorData: visitorData,
              hl: hl,
              gl: gl,
            );
      visitorData ??=
          (responseJson['responseContext'] as Map<String, dynamic>?)
              ?['visitorData'] as String?;
    }

    return List<Song>.unmodifiable(allSongs);
  }

  Future<List<Song>> _fetchBrowseSongsPaginated(
    YouTubeAccountSession? session,
    Map<String, dynamic> initialBody, {
    required String defaultAlbum,
    String? fallbackArtworkUrl,
    String hl = 'en',
    String gl = 'US',
    int maxPages = 50,
    bool enableNextRadioFallback = false,
    String? rawBrowseId,
  }) async {
    final allSongs = <Song>[];
    final seenSongIds = <String>{};
    final seenTokens = <String>{};
    var consecutiveZeroNewTracks = 0;

    var responseJson = (session != null && session.isValid)
        ? await _post('browse', initialBody, session, hl: hl, gl: gl)
        : await _postPublic('browse', initialBody, hl: hl, gl: gl);
    var resolvedArtwork =
        fallbackArtworkUrl ?? _extractBrowseHeaderThumbnail(responseJson);
    var visitorData =
        (responseJson['responseContext'] as Map<String, dynamic>?)?['visitorData']
            as String?;

    for (var page = 0; page < maxPages; page++) {
      final parsedPage = parsePlaylistTracksPage(
        responseJson,
        defaultAlbum: defaultAlbum,
        fallbackArtworkUrl: resolvedArtwork,
      );
      if (page == 0 && parsedPage.tracks.isEmpty && enableNextRadioFallback) {
        final nextPlaylistId = _resolveNextRadioPlaylistId(
          rawBrowseId ?? (initialBody['browseId'] as String? ?? ''),
          responseJson,
        );
        if (nextPlaylistId != null && nextPlaylistId.isNotEmpty) {
          return _fetchPlaylistPanelTracksViaNext(
            session,
            nextPlaylistId,
            defaultAlbum: defaultAlbum,
            fallbackArtworkUrl: resolvedArtwork,
            hl: hl,
            gl: gl,
            maxRadioPages: 2,
          );
        }
      }
      if (page == 0 &&
          parsedPage.tracks.isEmpty &&
          (responseJson.containsKey('contents') ||
              responseJson.containsKey('continuationContents'))) {
        unawaited(
          AppLogger.w(
            'InnerTube browse returned 0 playable tracks despite non-empty payload for "$defaultAlbum"',
            tag: 'YTM-InnerTube',
          ),
        );
      }

      var addedOnPage = 0;
      for (final song in parsedPage.tracks) {
        if (seenSongIds.add(song.id)) {
          allSongs.add(song);
          addedOnPage++;
        }
      }
      if (page > 0) {
        if (addedOnPage == 0) {
          consecutiveZeroNewTracks++;
          if (consecutiveZeroNewTracks >= 2) break;
        } else {
          consecutiveZeroNewTracks = 0;
        }
      }

      if (page + 1 >= maxPages) break;
      final token = parsedPage.continuationToken;
      if (token == null || !seenTokens.add(token)) break;

      final contBody = <String, dynamic>{'continuation': token};
      responseJson = (session != null && session.isValid)
          ? await _post(
              'browse',
              contBody,
              session,
              hl: hl,
              gl: gl,
              visitorDataOverride: visitorData,
            )
          : await _postPublic(
              'browse',
              contBody,
              visitorData: visitorData,
              hl: hl,
              gl: gl,
            );
      resolvedArtwork ??= _extractBrowseHeaderThumbnail(responseJson);
      visitorData ??=
          (responseJson['responseContext'] as Map<String, dynamic>?)
              ?['visitorData'] as String?;
    }
    return allSongs;
  }

  Future<List<Song>> getLikedSongs(
    YouTubeAccountSession session, {
    int maxPages = 50,
  }) async {
    final songs = await _fetchBrowseSongsPaginated(
      session,
      {'browseId': 'FEmusic_liked_videos'},
      defaultAlbum: 'Liked Songs',
      maxPages: maxPages,
    );
    if (songs.isNotEmpty) return songs;

    return _fetchBrowseSongsPaginated(
      session,
      {'browseId': 'VLLM'},
      defaultAlbum: 'Liked Songs',
      maxPages: maxPages,
    );
  }

  Future<List<YtmPlaylistInfo>> getUserPlaylists(
    YouTubeAccountSession session,
  ) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_liked_playlists'},
      session,
    );
    return parsePlaylistsFromBrowse(json);
  }

  static const int _maxPlaylistEditBatchSize = 200;

  static String normalizeRawPlaylistId(String playlistId) {
    final trimmed = playlistId.trim();
    return trimmed.startsWith('VL') ? trimmed.substring(2) : trimmed;
  }

  /// Returns `true` for empty, system, auto-mix, radio, or album IDs that
  /// must never be deleted via `playlist/delete`.
  static bool isProtectedSystemPlaylistId(String idOrBrowseId) {
    final trimmed = idOrBrowseId.trim();
    if (trimmed.isEmpty) return true;
    final upper = trimmed.toUpperCase();
    final normalized = upper.startsWith('VL') ? upper.substring(2) : upper;
    if (normalized.isEmpty) return true;
    if (normalized == 'LM' ||
        normalized == 'SE' ||
        normalized == 'LL' ||
        normalized == 'WL') {
      return true;
    }
    if (normalized.startsWith('FE') ||
        normalized.startsWith('RD') ||
        normalized.startsWith('MPRE') ||
        normalized.startsWith('OLAK5UY_')) {
      return true;
    }
    return false;
  }

  /// Returns `true` only when [session] is valid, [playlist] is user-editable,
  /// and neither `playlist.id` nor `playlist.browseId` is a protected system ID.
  static bool canDeleteYtmPlaylist(
    YtmPlaylistInfo playlist,
    YouTubeAccountSession? session,
  ) {
    return session != null &&
        session.isValid &&
        playlist.isEditable &&
        !isProtectedSystemPlaylistId(playlist.id) &&
        !isProtectedSystemPlaylistId(playlist.browseId);
  }

  /// Deterministic playlist stamp computed from page-1 metadata and track keys
  /// (`setVideoId` when present, falling back to `videoId`).
  static String computePlaylistStamp({
    String? songCountText,
    required List<String> trackKeys,
    required int pageItemCount,
  }) {
    final normalizedCount = (songCountText ?? '').trim();
    final payload = 'v2|$normalizedCount|$pageItemCount|${trackKeys.join(',')}';
    return sha1.convert(utf8.encode(payload)).toString();
  }

  static void _assertMutationSucceeded(
    Map<String, dynamic> response,
    String action,
  ) {
    final rawStatus = response['status'];
    if (rawStatus is String) {
      if (!rawStatus.trim().toUpperCase().contains('SUCCEEDED')) {
        throw YouTubeInnerTubeException(
          'YouTube Music $action failed (status: $rawStatus).',
        );
      }
    }
  }

  String _normalizePlaylistBrowseId(String browseId) {
    final trimmed = browseId.trim();
    return (trimmed.startsWith('VL') ||
            trimmed.startsWith('FE') ||
            trimmed.startsWith('MPREb_') ||
            trimmed.startsWith('OLAK5uy_') ||
            trimmed.startsWith('FEmusic_'))
        ? trimmed
        : 'VL$trimmed';
  }

  /// Fetches playlist tracks with page-1 Playlist Stamp validation.
  ///
  /// When [cachedStamp] and [cachedTracks] are supplied (with [cachedIsComplete]
  /// true) and page 1 produces an identical stamp, returns immediately after
  /// the single page-1 request without fetching continuation pages.
  Future<({
    List<Song> tracks,
    Map<String, String> setVideoIds,
    String? songCountText,
    String? stamp,
    bool stampMatched,
    bool isComplete,
    Set<String> musicVideoIds,
  })> fetchPlaylistTracksWithStamp(
    YouTubeAccountSession? session,
    String browseId, {
    String? playlistTitle,
    String? fallbackArtworkUrl,
    String? cachedStamp,
    List<Song>? cachedTracks,
    Map<String, String>? cachedSetVideoIds,
    Set<String>? cachedMusicVideoIds,
    bool cachedIsComplete = true,
    String hl = 'en',
    String gl = 'US',
    int maxPages = 50,
  }) async {
    final trimmed = browseId.trim();
    if (trimmed.isEmpty) {
      return (
        tracks: const <Song>[],
        setVideoIds: const <String, String>{},
        songCountText: null,
        stamp: null,
        stampMatched: false,
        isComplete: true,
        musicVideoIds: const <String>{},
      );
    }

    final initialBody = <String, dynamic>{
      'browseId': _normalizePlaylistBrowseId(trimmed),
    };
    final defaultAlbum = playlistTitle ?? 'YouTube Music Playlist';

    var responseJson = (session != null && session.isValid)
        ? await _post('browse', initialBody, session, hl: hl, gl: gl)
        : await _postPublic('browse', initialBody, hl: hl, gl: gl);
    var resolvedArtwork =
        fallbackArtworkUrl ?? _extractBrowseHeaderThumbnail(responseJson);
    var visitorData =
        (responseJson['responseContext'] as Map<String, dynamic>?)?['visitorData']
            as String?;

    final page1 = parsePlaylistTracksPage(
      responseJson,
      defaultAlbum: defaultAlbum,
      fallbackArtworkUrl: resolvedArtwork,
    );

    if (page1.tracks.isEmpty) {
      final nextPlaylistId = _resolveNextRadioPlaylistId(trimmed, responseJson);
      if (nextPlaylistId != null && nextPlaylistId.isNotEmpty) {
        final nextTracks = await _fetchPlaylistPanelTracksViaNext(
          session,
          nextPlaylistId,
          defaultAlbum: defaultAlbum,
          fallbackArtworkUrl: resolvedArtwork,
          hl: hl,
          gl: gl,
          maxRadioPages: 2,
        );
        return (
          tracks: List<Song>.unmodifiable(nextTracks),
          setVideoIds: const <String, String>{},
          songCountText: page1.songCountText,
          stamp: null,
          stampMatched: false,
          isComplete: nextTracks.isNotEmpty,
          musicVideoIds: const <String>{},
        );
      }
      if (responseJson.containsKey('contents') ||
          responseJson.containsKey('continuationContents')) {
        unawaited(
          AppLogger.w(
            'InnerTube browse returned 0 playable tracks despite non-empty payload for "$defaultAlbum"',
            tag: 'YTM-InnerTube',
          ),
        );
      }
    }

    if (cachedStamp != null &&
        cachedStamp.isNotEmpty &&
        cachedTracks != null &&
        cachedIsComplete &&
        page1.tracks.isNotEmpty &&
        page1.stamp == cachedStamp &&
        (page1.continuationToken == null ||
            cachedTracks.length > page1.tracks.length)) {
      final mergedIds = <String, String>{
        ...?cachedSetVideoIds,
        ...page1.setVideoIds,
      };
      return (
        tracks: List<Song>.unmodifiable(cachedTracks),
        setVideoIds: Map<String, String>.unmodifiable(mergedIds),
        songCountText: page1.songCountText,
        stamp: page1.stamp,
        stampMatched: true,
        isComplete: true,
        musicVideoIds: Set<String>.unmodifiable(<String>{
          ...?cachedMusicVideoIds,
          ...page1.musicVideoIds,
        }),
      );
    }

    final allSongs = <Song>[];
    final seenSongIds = <String>{};
    final allSetVideoIds = <String, String>{};
    final allMusicVideoIds = <String>{};
    final seenTokens = <String>{};
    var consecutiveZeroNewTracks = 0;

    int absorbPage(YtmPlaylistTracksPage page) {
      allMusicVideoIds.addAll(page.musicVideoIds);
      var added = 0;
      for (final song in page.tracks) {
        if (seenSongIds.add(song.id)) {
          allSongs.add(song);
          added++;
        }
      }
      allSetVideoIds.addAll(page.setVideoIds);
      return added;
    }

    absorbPage(page1);
    var nextToken = page1.continuationToken;

    for (var page = 1; page < maxPages; page++) {
      if (nextToken == null || !seenTokens.add(nextToken)) break;
      final contBody = <String, dynamic>{'continuation': nextToken};
      responseJson = (session != null && session.isValid)
          ? await _post(
              'browse',
              contBody,
              session,
              hl: hl,
              gl: gl,
              visitorDataOverride: visitorData,
            )
          : await _postPublic(
              'browse',
              contBody,
              visitorData: visitorData,
              hl: hl,
              gl: gl,
            );
      resolvedArtwork ??= _extractBrowseHeaderThumbnail(responseJson);
      visitorData ??=
          (responseJson['responseContext'] as Map<String, dynamic>?)
              ?['visitorData'] as String?;

      final parsedPage = parsePlaylistTracksPage(
        responseJson,
        defaultAlbum: defaultAlbum,
        fallbackArtworkUrl: resolvedArtwork,
      );
      final added = absorbPage(parsedPage);
      nextToken = parsedPage.continuationToken;
      if (added == 0) {
        consecutiveZeroNewTracks++;
        if (consecutiveZeroNewTracks >= 2) break;
      } else {
        consecutiveZeroNewTracks = 0;
      }
    }

    return (
      tracks: List<Song>.unmodifiable(allSongs),
      setVideoIds: Map<String, String>.unmodifiable(allSetVideoIds),
      songCountText: page1.songCountText,
      stamp: page1.stamp,
      stampMatched: false,
      isComplete: nextToken == null,
      musicVideoIds: Set<String>.unmodifiable(allMusicVideoIds),
    );
  }

  // ==================== Two-Way Mutations, History, Channels & Queue ====================

  Future<void> setLikeStatus(
    YouTubeAccountSession session,
    String videoId,
    YtmLikeStatus status,
  ) async {
    final trimmed = videoId.trim();
    if (trimmed.isEmpty) {
      throw const YouTubeInnerTubeException('Video ID cannot be empty.');
    }
    final endpoint = switch (status) {
      YtmLikeStatus.like => 'like/like',
      YtmLikeStatus.indifferent => 'like/removelike',
      YtmLikeStatus.dislike => 'like/dislike',
    };
    final response = await _post(
      endpoint,
      {
        'target': {'videoId': trimmed},
      },
      session,
    );
    _assertMutationSucceeded(response, 'setLikeStatus');
  }

  Future<String> createPlaylist(
    YouTubeAccountSession session,
    String title, {
    String description = '',
    String privacyStatus = 'PRIVATE',
    List<String> videoIds = const [],
  }) async {
    final sanitizedTitle = title.replaceAll(RegExp(r'[<>]'), '').trim();
    if (sanitizedTitle.isEmpty) {
      throw const YouTubeInnerTubeException(
        'Playlist title cannot be empty.',
      );
    }
    final cleanedVideoIds = videoIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    final body = <String, dynamic>{
      'title': sanitizedTitle,
      'description': description,
      'privacyStatus': privacyStatus,
      if (cleanedVideoIds.isNotEmpty) 'videoIds': cleanedVideoIds,
    };
    final response = await _post('playlist/create', body, session);
    _assertMutationSucceeded(response, 'createPlaylist');
    final playlistId = (response['playlistId'] as String?)?.trim();
    if (playlistId == null || playlistId.isEmpty) {
      throw const YouTubeInnerTubeException(
        'YouTube Music did not return a playlistId.',
      );
    }
    return playlistId;
  }

  Future<void> deletePlaylist(
    YouTubeAccountSession session,
    String playlistId,
  ) async {
    final normalized = normalizeRawPlaylistId(playlistId);
    if (normalized.isEmpty) {
      throw const YouTubeInnerTubeException('Playlist ID cannot be empty.');
    }
    if (isProtectedSystemPlaylistId(normalized)) {
      throw YouTubeInnerTubeException(
        'Protected system or auto-generated playlist "$normalized" cannot be deleted.',
      );
    }
    final response = await _post(
      'playlist/delete',
      {'playlistId': normalized},
      session,
    );
    _assertMutationSucceeded(response, 'deletePlaylist');
  }

  Future<void> addTracksToPlaylist(
    YouTubeAccountSession session,
    String playlistId,
    List<String> videoIds,
  ) async {
    final normalized = normalizeRawPlaylistId(playlistId);
    if (normalized.isEmpty) {
      throw const YouTubeInnerTubeException('Playlist ID cannot be empty.');
    }
    final cleaned = videoIds
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    if (cleaned.isEmpty) return;

    for (var start = 0;
        start < cleaned.length;
        start += _maxPlaylistEditBatchSize) {
      final end = min(start + _maxPlaylistEditBatchSize, cleaned.length);
      final batch = cleaned.sublist(start, end);
      final actions = batch
          .map(
            (id) => <String, dynamic>{
              'action': 'ACTION_ADD_VIDEO',
              'addedVideoId': id,
              'dedupeOption': 'DEDUPE_OPTION_SKIP',
            },
          )
          .toList(growable: false);
      final response = await _post(
        'browse/edit_playlist',
        {
          'playlistId': normalized,
          'actions': actions,
        },
        session,
      );
      _assertMutationSucceeded(response, 'addTracksToPlaylist');
    }
  }

  Future<void> removeTrackFromPlaylist(
    YouTubeAccountSession session,
    String playlistId,
    String videoId,
    String setVideoId,
  ) async {
    final normalized = normalizeRawPlaylistId(playlistId);
    final trimmedVideoId = videoId.trim();
    final trimmedSetVideoId = setVideoId.trim();
    if (normalized.isEmpty ||
        trimmedVideoId.isEmpty ||
        trimmedSetVideoId.isEmpty) {
      throw const YouTubeInnerTubeException(
        'Playlist ID, videoId, and setVideoId are required to remove a track.',
      );
    }
    final response = await _post(
      'browse/edit_playlist',
      {
        'playlistId': normalized,
        'actions': [
          {
            'action': 'ACTION_REMOVE_VIDEO',
            'removedVideoId': trimmedVideoId,
            'setVideoId': trimmedSetVideoId,
          },
        ],
      },
      session,
    );
    _assertMutationSucceeded(response, 'removeTrackFromPlaylist');
  }

  Future<void> moveTrackInPlaylist(
    YouTubeAccountSession session,
    String playlistId,
    String setVideoId,
    String? movedBeforeSetVideoId,
  ) async {
    final normalized = normalizeRawPlaylistId(playlistId);
    final trimmedSetVideoId = setVideoId.trim();
    if (normalized.isEmpty || trimmedSetVideoId.isEmpty) {
      throw const YouTubeInnerTubeException(
        'Playlist ID and setVideoId are required to reorder a track.',
      );
    }
    final successor = movedBeforeSetVideoId?.trim();
    final action = <String, dynamic>{
      'action': 'ACTION_MOVE_VIDEO_BEFORE',
      'setVideoId': trimmedSetVideoId,
      if (successor != null && successor.isNotEmpty)
        'movedVideoIdSuccessor': successor,
    };
    final response = await _post(
      'browse/edit_playlist',
      {
        'playlistId': normalized,
        'actions': [action],
      },
      session,
    );
    _assertMutationSucceeded(response, 'moveTrackInPlaylist');
  }

  Future<List<YtmHistorySection>> getHistory(
    YouTubeAccountSession session,
  ) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_history'},
      session,
    );
    return parseHistorySections(json);
  }

  Future<List<YtmAccountChannel>> getAccountChannels(
    YouTubeAccountSession session,
  ) async {
    final primaryJson = await _post(
      'account/accounts_list',
      {},
      session,
      omitPageId: true,
    );
    var channels = parseAccountChannels(primaryJson);

    // Always complement with www.youtube.com WEB endpoint because music.youtube.com
    // may omit sibling Brand Channels on the same Gmail account.
    try {
      final effectiveVisitor = session.visitorData.trim();
      final headers = YouTubeAuthService.buildAuthHeaders(
        session,
        origin: youtubeWebOrigin,
        omitPageId: true,
      );
      headers['Accept-Language'] = 'en-US,en;q=0.9';
      headers['User-Agent'] = _publicUserAgent;
      headers['X-Youtube-Client-Name'] = '1';
      headers['X-Youtube-Client-Version'] = webClientVersion;

      final payload = <String, dynamic>{
        'context': {
          'client': {
            'clientName': 'WEB',
            'clientVersion': webClientVersion,
            'hl': 'en',
            'gl': 'US',
            if (effectiveVisitor.isNotEmpty) 'visitorData': effectiveVisitor,
          },
          'user': {
            'lockedSafetyMode': false,
          },
        },
      };

      final response = await _client
          .post(
            Uri.parse(webAccountsListUrl),
            headers: headers,
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic> &&
            !isLoggedOutResponseContext(decoded)) {
          await _mergeAndNotifyResponseCookies(session, response);
          final webChannels = parseAccountChannels(decoded);
          if (webChannels.isNotEmpty) {
            channels = _mergeAccountChannels(
              channels,
              webChannels,
              activeSession: session,
            );
          }
        }
      }
    } catch (_) {
      // Fallback failure must never discard primary channels or log out.
    }

    return _reconcileActiveChannel(channels, session);
  }

  static bool _channelMatchesSession(
    YtmAccountChannel ch,
    YouTubeAccountSession session,
  ) {
    final activePageId = session.pageId?.trim() ?? '';
    final activeHandle = session.accountHandle?.trim().toLowerCase() ?? '';
    final activeName = session.accountName?.trim().toLowerCase() ?? '';
    final activeDataSyncId = session.dataSyncId.trim();

    if (activePageId.isNotEmpty) {
      if (ch.pageId?.trim() == activePageId) return true;
      return false;
    }

    if (activeHandle.isNotEmpty &&
        (ch.handle?.trim().toLowerCase() ?? '') == activeHandle) {
      return true;
    }
    if (activeName.isNotEmpty &&
        ch.name.trim().toLowerCase() == activeName) {
      return true;
    }
    if (activeDataSyncId.isNotEmpty &&
        ch.dataSyncId?.trim() == activeDataSyncId &&
        (ch.pageId?.trim().isEmpty ?? true)) {
      return true;
    }
    return false;
  }

  static List<YtmAccountChannel> _reconcileActiveChannel(
    List<YtmAccountChannel> channels,
    YouTubeAccountSession session,
  ) {
    if (channels.isEmpty) {
      final sessionName = session.accountName?.trim() ?? '';
      if (sessionName.isNotEmpty) {
        return List<YtmAccountChannel>.unmodifiable([
          YtmAccountChannel(
            name: sessionName,
            handle: session.accountHandle,
            avatarUrl: session.avatarUrl,
            pageId: session.pageId,
            dataSyncId:
                session.dataSyncId.isNotEmpty ? session.dataSyncId : null,
            isSelected: true,
          ),
        ]);
      }
      return channels;
    }

    final hasAnyMatch =
        channels.any((ch) => _channelMatchesSession(ch, session));
    if (hasAnyMatch) {
      return List<YtmAccountChannel>.unmodifiable(
        channels.map(
          (ch) => YtmAccountChannel(
            name: ch.name,
            handle: ch.handle,
            avatarUrl: ch.avatarUrl,
            pageId: ch.pageId,
            dataSyncId: ch.dataSyncId,
            isSelected: _channelMatchesSession(ch, session),
          ),
        ),
      );
    }

    // Never prepend a synthetic channel from cached session name when the
    // server returned real channels (renamed channels would appear twice).
    if (channels.any((ch) => ch.isSelected)) {
      return List<YtmAccountChannel>.unmodifiable(channels);
    }

    final activePageId = session.pageId?.trim() ?? '';
    if (activePageId.isEmpty) {
      var markedPersonal = false;
      return List<YtmAccountChannel>.unmodifiable(
        channels.map((ch) {
          final isPersonal = ch.pageId?.trim().isEmpty ?? true;
          final shouldSelect = isPersonal && !markedPersonal;
          if (shouldSelect) markedPersonal = true;
          return YtmAccountChannel(
            name: ch.name,
            handle: ch.handle,
            avatarUrl: ch.avatarUrl,
            pageId: ch.pageId,
            dataSyncId: ch.dataSyncId,
            isSelected: shouldSelect,
          );
        }),
      );
    }

    return List<YtmAccountChannel>.unmodifiable(channels);
  }

  static List<YtmAccountChannel> _mergeAccountChannels(
    List<YtmAccountChannel> primary,
    List<YtmAccountChannel> secondary, {
    YouTubeAccountSession? activeSession,
  }) {
    final merged = <YtmAccountChannel>[];

    bool isSameChannel(YtmAccountChannel a, YtmAccountChannel b) {
      final pidA = a.pageId?.trim() ?? '';
      final pidB = b.pageId?.trim() ?? '';
      if (pidA.isNotEmpty || pidB.isNotEmpty) {
        return pidA.isNotEmpty && pidA == pidB;
      }

      // Both are personal channels (empty pageId).
      final syncA = a.dataSyncId?.trim() ?? '';
      final syncB = b.dataSyncId?.trim() ?? '';
      if (syncA.isNotEmpty && syncB.isNotEmpty && syncA == syncB) {
        return true;
      }

      final handleA = a.handle?.trim().toLowerCase() ?? '';
      final handleB = b.handle?.trim().toLowerCase() ?? '';
      if (handleA.isNotEmpty && handleB.isNotEmpty && handleA == handleB) {
        return true;
      }

      final nameA = a.name.trim().toLowerCase();
      final nameB = b.name.trim().toLowerCase();
      if (nameA.isNotEmpty && nameA == nameB) {
        return handleA.isEmpty || handleB.isEmpty || handleA == handleB;
      }
      return false;
    }

    void addOrMerge(YtmAccountChannel ch) {
      final idx = merged.indexWhere((existing) => isSameChannel(existing, ch));
      if (idx < 0) {
        merged.add(ch);
      } else {
        final existing = merged[idx];
        merged[idx] = YtmAccountChannel(
          name: existing.name.isNotEmpty ? existing.name : ch.name,
          handle: (existing.handle?.isNotEmpty == true)
              ? existing.handle
              : ch.handle,
          avatarUrl: (existing.avatarUrl?.isNotEmpty == true)
              ? existing.avatarUrl
              : ch.avatarUrl,
          pageId: existing.pageId ?? ch.pageId,
          dataSyncId: existing.dataSyncId ?? ch.dataSyncId,
          isSelected: existing.isSelected || ch.isSelected,
        );
      }
    }

    for (final ch in primary) {
      addOrMerge(ch);
    }
    for (final ch in secondary) {
      addOrMerge(ch);
    }
    return List<YtmAccountChannel>.unmodifiable(merged);
  }

  Future<YtmServerQueue?> getServerQueue(
    YouTubeAccountSession session,
  ) async {
    final json = await _post(
      'next',
      {
        'watchNextType': 'WATCH_NEXT_TYPE_GET_QUEUE',
        'queueContextParams': '',
        'enablePersistentPlaylistPanel': true,
        'isAudioOnly': true,
      },
      session,
    );
    return parseServerQueue(json);
  }

  Future<Map<String, dynamic>> fetchPlayerResponse(
    YouTubeAccountSession session,
    String videoId, {
    int? signatureTimestamp,
  }) async {
    final trimmed = videoId.trim();
    final body = <String, dynamic>{
      'videoId': trimmed,
      if (signatureTimestamp != null)
        'playbackContext': {
          'contentPlaybackContext': {
            'signatureTimestamp': signatureTimestamp,
          },
        },
    };
    return _post('player', body, session);
  }

  Future<List<Song>> getPlaylistTracks(
    YouTubeAccountSession session,
    String browseId, {
    String? playlistTitle,
    String? fallbackArtworkUrl,
    String hl = 'en',
    String gl = 'US',
    int maxPages = 50,
  }) async {
    final trimmed = browseId.trim();
    if (trimmed.isEmpty) return const [];

    return _fetchBrowseSongsPaginated(
      session,
      {'browseId': _normalizePlaylistBrowseId(trimmed)},
      defaultAlbum: playlistTitle ?? 'YouTube Music Playlist',
      fallbackArtworkUrl: fallbackArtworkUrl,
      hl: hl,
      gl: gl,
      maxPages: maxPages,
      enableNextRadioFallback: true,
      rawBrowseId: trimmed,
    );
  }

  Future<List<Song>> getPublicPlaylistTracks(
    String browseId, {
    String? playlistTitle,
    String? fallbackArtworkUrl,
    String hl = 'en',
    String gl = 'US',
    int maxPages = 50,
  }) async {
    final trimmed = browseId.trim();
    if (trimmed.isEmpty) return const [];

    return _fetchBrowseSongsPaginated(
      null,
      {'browseId': _normalizePlaylistBrowseId(trimmed)},
      defaultAlbum: playlistTitle ?? 'YouTube Music Playlist',
      fallbackArtworkUrl: fallbackArtworkUrl,
      hl: hl,
      gl: gl,
      maxPages: maxPages,
      enableNextRadioFallback: true,
      rawBrowseId: trimmed,
    );
  }

  Future<YtmHomeFeedPage> getBrowseFeedPage({
    required String browseId,
    YouTubeAccountSession? session,
    String? params,
    String? continuation,
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
  }) async {
    final isCont = continuation != null && continuation.trim().isNotEmpty;
    final trimmedCont = continuation?.trim() ?? '';
    final body = isCont
        ? <String, dynamic>{'continuation': trimmedCont}
        : <String, dynamic>{
            'browseId': browseId.trim(),
            if (params != null && params.trim().isNotEmpty)
              'params': params.trim(),
          };
    final queryParams = isCont
        ? <String, String>{
            'ctoken': trimmedCont,
            'continuation': trimmedCont,
            'type': 'next',
          }
        : null;

    final json = (session != null && session.isValid)
        ? await _post(
            'browse',
            body,
            session,
            hl: hl,
            gl: gl,
            visitorDataOverride: visitorData,
            queryParams: queryParams,
          )
        : await _postPublic(
            'browse',
            body,
            visitorData: visitorData,
            hl: hl,
            gl: gl,
            queryParams: queryParams,
          );

    return parseHomeFeedPage(json);
  }

  Future<YtmHomeFeedPage> getHomeFeedPage({
    YouTubeAccountSession? session,
    String? params,
    String? continuation,
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
  }) {
    return getBrowseFeedPage(
      browseId: 'FEmusic_home',
      session: session,
      params: params,
      continuation: continuation,
      visitorData: visitorData,
      hl: hl,
      gl: gl,
    );
  }

  Future<YtmHomeFeedPage> getNewReleasesPage({
    YouTubeAccountSession? session,
    String? params,
    String? continuation,
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
  }) {
    return getBrowseFeedPage(
      browseId: 'FEmusic_new_releases',
      session: session,
      params: params,
      continuation: continuation,
      visitorData: visitorData,
      hl: hl,
      gl: gl,
    );
  }

  Future<YtmHomeFeedPage> getChartsPage({
    YouTubeAccountSession? session,
    String? params,
    String? continuation,
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
  }) {
    return getBrowseFeedPage(
      browseId: 'FEmusic_charts',
      session: session,
      params: params,
      continuation: continuation,
      visitorData: visitorData,
      hl: hl,
      gl: gl,
    );
  }

  Future<List<YtmMoodCategory>> getMoodsAndGenres({
    YouTubeAccountSession? session,
    String hl = 'en',
    String gl = 'US',
  }) async {
    final body = <String, dynamic>{'browseId': 'FEmusic_moods_and_genres'};
    final json = (session != null && session.isValid)
        ? await _post('browse', body, session, hl: hl, gl: gl)
        : await _postPublic('browse', body, hl: hl, gl: gl);
    return parseMoodsAndGenres(json);
  }

  Future<YtmHomeFeedPage> getMoodCategoryShelves({
    required String browseId,
    String? params,
    YouTubeAccountSession? session,
    String? continuation,
    String? visitorData,
    String hl = 'en',
    String gl = 'US',
  }) {
    return getBrowseFeedPage(
      browseId: browseId,
      session: session,
      params: params,
      continuation: continuation,
      visitorData: visitorData,
      hl: hl,
      gl: gl,
    );
  }

  Future<List<Song>> getPersonalizedHome(YouTubeAccountSession session) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_home'},
      session,
    );
    return parseSongsFromBrowse(json, defaultAlbum: 'YouTube Music');
  }

  Future<List<Song>> getExploreSongs(
    YouTubeAccountSession session, {
    String hl = 'en',
    String gl = 'US',
  }) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_explore'},
      session,
      hl: hl,
      gl: gl,
    );
    return parseSongsFromBrowse(json, defaultAlbum: 'New Releases');
  }

  // ==================== Parsers ====================

  static String? _extractBrowseHeaderThumbnail(Map<String, dynamic> root) {
    final respHeader = _findFirstByKey(root, 'musicResponsiveHeaderRenderer');
    if (respHeader is Map<String, dynamic>) {
      final url = _extractThumbnailUrl(respHeader['thumbnail']);
      if (url != null && url.isNotEmpty) return url;
    }
    final detailHeader = _findFirstByKey(root, 'musicDetailHeaderRenderer');
    if (detailHeader is Map<String, dynamic>) {
      final url = _extractThumbnailUrl(detailHeader['thumbnail']);
      if (url != null && url.isNotEmpty) return url;
    }
    return null;
  }

  /// Safely parses `musicNavigationButtonRenderer` nodes from
  /// `FEmusic_moods_and_genres` responses into [YtmMoodCategory] items.
  static List<YtmMoodCategory> parseMoodsAndGenres(
    Map<String, dynamic> root,
  ) {
    final categories = <YtmMoodCategory>[];
    final seenKeys = <String>{};

    void absorbButton(Map<String, dynamic> btn, {String? groupTitle}) {
      final parsed = parseMusicNavigationButton(btn, groupTitle: groupTitle);
      if (parsed == null) return;
      if (seenKeys.add(parsed.key)) {
        categories.add(parsed);
      }
    }

    for (final grid in _findAllByKey(root, 'gridRenderer')) {
      if (grid is! Map<String, dynamic>) continue;
      final header = grid['header']?['gridHeaderRenderer'];
      final groupTitle = header is Map<String, dynamic>
          ? _extractRunsText(header['title'])
          : '';
      final normalizedGroup = groupTitle.isNotEmpty ? groupTitle : null;
      final items = grid['items'];
      if (items is! List) continue;
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final btn = item['musicNavigationButtonRenderer'];
        if (btn is Map<String, dynamic>) {
          absorbButton(btn, groupTitle: normalizedGroup);
        }
      }
    }

    // Fallback scan for any buttons outside gridRenderer containers.
    for (final raw in _findAllByKey(root, 'musicNavigationButtonRenderer')) {
      if (raw is Map<String, dynamic>) {
        absorbButton(raw);
      }
    }

    return List<YtmMoodCategory>.unmodifiable(categories);
  }

  /// Parses a single `musicNavigationButtonRenderer` payload safely.
  static YtmMoodCategory? parseMusicNavigationButton(
    Map<String, dynamic> renderer, {
    String? groupTitle,
  }) {
    final title = _extractRunsText(renderer['buttonText']);
    if (title.isEmpty) return null;

    final clickCommand = renderer['clickCommand'];
    final navEndpoint = renderer['navigationEndpoint'];
    Map<String, dynamic>? browseEndpoint;
    if (clickCommand is Map<String, dynamic> &&
        clickCommand['browseEndpoint'] is Map<String, dynamic>) {
      browseEndpoint = clickCommand['browseEndpoint'] as Map<String, dynamic>;
    } else if (navEndpoint is Map<String, dynamic> &&
        navEndpoint['browseEndpoint'] is Map<String, dynamic>) {
      browseEndpoint = navEndpoint['browseEndpoint'] as Map<String, dynamic>;
    }
    if (browseEndpoint == null) return null;

    final browseId = (browseEndpoint['browseId'] as String?)?.trim();
    if (browseId == null || browseId.isEmpty) return null;
    final rawParams = (browseEndpoint['params'] as String?)?.trim();
    final params =
        (rawParams != null && rawParams.isNotEmpty) ? rawParams : null;

    return YtmMoodCategory(
      title: title,
      browseId: browseId,
      params: params,
      groupTitle: groupTitle,
    );
  }

  static YtmHomeFeedPage parseHomeFeedPage(
    Map<String, dynamic> root, {
    DateTime? fetchedAt,
  }) {
    final visitorData =
        (root['responseContext'] as Map<String, dynamic>?)?['visitorData']
            as String?;

    final chips = <YtmHomeChip>[];
    final seenChipKeys = <String>{};
    for (final chip in _findAllByKey(root, 'chipCloudChipRenderer')) {
      if (chip is! Map<String, dynamic>) continue;
      final title = _extractRunsText(chip['text']);
      final params = (chip['navigationEndpoint']?['browseEndpoint']?['params']
              as String?)
          ?.trim();
      if (title.isEmpty || params == null || params.isEmpty) continue;
      if (!seenChipKeys.add(params)) continue;
      chips.add(
        YtmHomeChip(
          title: title,
          params: params,
          isSelected: chip['isSelected'] == true,
        ),
      );
    }

    final shelves = <YtmHomeShelf>[];
    final rawShelves = _findAllByKey(root, 'musicCarouselShelfRenderer');
    for (var sIdx = 0; sIdx < rawShelves.length; sIdx++) {
      final raw = rawShelves[sIdx];
      if (raw is! Map<String, dynamic>) continue;
      final hdr = raw['header']?['musicCarouselShelfBasicHeaderRenderer']
          as Map<String, dynamic>?;
      final title = _extractRunsText(hdr?['title']);
      final strapline = _extractRunsText(hdr?['strapline']);
      final rawNumPerCol = _parseIntValue(raw['numItemsPerColumn']) ?? 1;
      final contents = raw['contents'] as List<dynamic>? ?? const [];

      final parsedItems = <YtmHomeItem>[];
      final seenItemIds = <String>{};
      var responsiveCount = 0;
      var songCount = 0;
      var collectionCount = 0;

      for (final entry in contents) {
        if (entry is! Map<String, dynamic>) continue;
        final respRenderer =
            entry['musicResponsiveListItemRenderer'] as Map<String, dynamic>?;
        if (respRenderer != null) {
          final song = _parseResponsiveSong(
            respRenderer,
            defaultAlbum: title.isNotEmpty ? title : 'YouTube Music',
          );
          if (song != null && seenItemIds.add(song.id)) {
            responsiveCount++;
            songCount++;
            parsedItems.add(
              YtmHomeItem(
                id: song.id,
                title: song.title,
                subtitle: song.artist,
                thumbnailUrl: song.artworkPath,
                type: YtmHomeItemType.song,
                song: song,
              ),
            );
          }
          continue;
        }

        final twoRow = entry['musicTwoRowItemRenderer'] as Map<String, dynamic>?;
        if (twoRow != null) {
          final item = _parseTwoRowHomeItem(
            twoRow,
            defaultAlbum: title.isNotEmpty ? title : 'YouTube Music',
          );
          if (item != null && seenItemIds.add(item.id)) {
            if (item.type == YtmHomeItemType.song) {
              songCount++;
            } else {
              collectionCount++;
            }
            parsedItems.add(item);
          }
        }
      }

      if (parsedItems.isEmpty) continue;

      final YtmHomeShelfLayout layout;
      final int effectiveNumPerCol;
      if (rawNumPerCol >= 3 ||
          (responsiveCount == parsedItems.length && collectionCount == 0)) {
        layout = YtmHomeShelfLayout.quickPicksColumns;
        effectiveNumPerCol = rawNumPerCol >= 3 ? rawNumPerCol : 4;
      } else if (songCount >= 3 && collectionCount >= 2) {
        layout = YtmHomeShelfLayout.mixedSongsAndCards;
        effectiveNumPerCol = 4;
      } else {
        layout = YtmHomeShelfLayout.cardCarousel;
        effectiveNumPerCol = 1;
      }

      final normalizedTitle =
          title.isNotEmpty ? title : (strapline.isNotEmpty ? strapline : 'YouTube Music');
      final shelfId = '${normalizedTitle.toLowerCase()}_$sIdx';
      shelves.add(
        YtmHomeShelf(
          id: shelfId,
          title: normalizedTitle,
          strapline: strapline.isNotEmpty ? strapline : null,
          layout: layout,
          numItemsPerColumn: effectiveNumPerCol,
          items: List<YtmHomeItem>.unmodifiable(parsedItems),
        ),
      );
    }

    return YtmHomeFeedPage(
      chips: List<YtmHomeChip>.unmodifiable(chips),
      shelves: List<YtmHomeShelf>.unmodifiable(shelves),
      continuationToken: extractContinuationToken(root),
      visitorData: visitorData?.trim().isNotEmpty == true ? visitorData!.trim() : null,
      fetchedAt: fetchedAt ?? DateTime.now(),
    );
  }

  static YtmHomeItem? _parseTwoRowHomeItem(
    Map<String, dynamic> renderer, {
    required String defaultAlbum,
  }) {
    final title = _extractRunsText(renderer['title']);
    if (title.isEmpty) return null;

    final thumbnailUrl = _extractThumbnailUrl(
      renderer['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail'] ??
          renderer['thumbnailRenderer'],
    );
    final nav = renderer['navigationEndpoint'] as Map<String, dynamic>?;
    final subtitleRuns =
        (renderer['subtitle']?['runs'] as List<dynamic>?) ?? const [];

    final watch = nav?['watchEndpoint'] as Map<String, dynamic>?;
    final watchVideoId = (watch?['videoId'] as String?)?.trim();
    if (watchVideoId != null && watchVideoId.isNotEmpty) {
      final artist = _extractCleanSubtitle(
        subtitleRuns,
        fallback: 'YouTube Music',
      );
      final song = _buildYtmSong(
        videoId: watchVideoId,
        title: title,
        artist: artist,
        album: defaultAlbum,
        durationMs: 0,
        artworkUrl: thumbnailUrl,
      );
      return YtmHomeItem(
        id: song.id,
        title: title,
        subtitle: artist,
        thumbnailUrl: thumbnailUrl,
        type: YtmHomeItemType.song,
        song: song,
      );
    }

    final browse = nav?['browseEndpoint'] as Map<String, dynamic>?;
    final browseId = (browse?['browseId'] as String?)?.trim();
    if (browseId != null && browseId.isNotEmpty) {
      final pageType = browse?['browseEndpointContextSupportedConfigs']
              ?['browseEndpointContextMusicConfig']?['pageType']
          as String?;
      final isAlbum = browseId.startsWith('MPREb_') ||
          pageType == 'MUSIC_PAGE_TYPE_ALBUM';
      final isPlaylist = isAlbum ||
          browseId.startsWith('VL') ||
          browseId.startsWith('PL') ||
          browseId.startsWith('OLAK5uy_') ||
          pageType == 'MUSIC_PAGE_TYPE_PLAYLIST';
      if (!isPlaylist) return null;

      final subtitle = _extractCleanSubtitle(
        subtitleRuns,
        fallback: isAlbum ? 'YouTube Music' : 'YouTube Music Playlist',
        preserveChartLabel: true,
      );
      final id = browseId.startsWith('VL') ? browseId.substring(2) : browseId;
      final playlist = YtmPlaylistInfo(
        id: id,
        browseId: browseId,
        title: title,
        subtitle: subtitle,
        thumbnailUrl: thumbnailUrl,
      );
      return YtmHomeItem(
        id: browseId,
        title: title,
        subtitle: subtitle,
        thumbnailUrl: thumbnailUrl,
        type: isAlbum ? YtmHomeItemType.album : YtmHomeItemType.playlist,
        playlist: playlist,
        browseId: browseId,
      );
    }

    final watchPlaylist = nav?['watchPlaylistEndpoint'] as Map<String, dynamic>?;
    final playlistId = (watchPlaylist?['playlistId'] as String?)?.trim();
    if (playlistId != null && playlistId.isNotEmpty) {
      final browseId =
          playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
      final subtitle = _extractCleanSubtitle(
        subtitleRuns,
        fallback: 'YouTube Music Mix',
        preserveChartLabel: true,
      );
      final playlist = YtmPlaylistInfo(
        id: playlistId,
        browseId: browseId,
        title: title,
        subtitle: subtitle,
        thumbnailUrl: thumbnailUrl,
      );
      return YtmHomeItem(
        id: browseId,
        title: title,
        subtitle: subtitle,
        thumbnailUrl: thumbnailUrl,
        type: YtmHomeItemType.playlist,
        playlist: playlist,
        browseId: browseId,
      );
    }

    return null;
  }

  static String _extractCleanSubtitle(
    List<dynamic> runs, {
    required String fallback,
    bool preserveChartLabel = false,
  }) {
    final parts = <String>[];
    for (final run in runs) {
      if (run is! Map<String, dynamic>) continue;
      final text = (run['text'] as String? ?? '').trim();
      if (text.isEmpty || text == '•' || text == ',' || text == '&') {
        continue;
      }
      if (_looksLikeMetadataBadge(text)) continue;
      final lower = text.toLowerCase();
      if (lower == 'bảng xếp hạng trên youtube' ||
          lower == 'youtube charts') {
        continue;
      }
      if (!preserveChartLabel &&
          (lower == 'bảng xếp hạng' || lower == 'chart')) {
        continue;
      }
      parts.add(text);
    }
    if (parts.isEmpty) return fallback;
    if (parts.length == 1) return parts.first;
    // Join artist lists cleanly without duplicate separators
    return parts.join(', ');
  }

  static YtmAccountProfile? parseAccountProfile(Map<String, dynamic> root) {
    final header = _findFirstByKey(root, 'activeAccountHeaderRenderer');
    if (header is! Map<String, dynamic>) return null;

    final name = _extractRunsText(header['accountName']);
    if (name.isEmpty) return null;

    final handleText = _extractRunsText(header['channelHandle']);
    final emailText = _extractRunsText(header['email']);
    final handle = handleText.isNotEmpty
        ? handleText
        : (emailText.isNotEmpty ? emailText : null);

    final avatarUrl = _extractThumbnailUrl(header['accountPhoto']);

    return YtmAccountProfile(
      name: name,
      handle: handle,
      avatarUrl: avatarUrl,
    );
  }

  static List<Song> parseSongsFromBrowse(
    Map<String, dynamic> root, {
    String defaultAlbum = 'YouTube Music',
    String? fallbackArtworkUrl,
  }) {
    final songs = <Song>[];
    final seenVideoIds = <String>{};
    final effectiveArtwork =
        fallbackArtworkUrl ?? _extractBrowseHeaderThumbnail(root);

    final responsiveItems =
        _findAllByKey(root, 'musicResponsiveListItemRenderer');
    for (final item in responsiveItems) {
      if (item is! Map<String, dynamic>) continue;
      final song = _parseResponsiveSong(
        item,
        defaultAlbum: defaultAlbum,
        fallbackArtworkUrl: effectiveArtwork,
      );
      if (song != null && seenVideoIds.add(song.id)) {
        songs.add(song);
      }
    }

    final twoRowItems = _findAllByKey(root, 'musicTwoRowItemRenderer');
    for (final item in twoRowItems) {
      if (item is! Map<String, dynamic>) continue;
      final song = _parseTwoRowSong(
        item,
        defaultAlbum: defaultAlbum,
        fallbackArtworkUrl: effectiveArtwork,
      );
      if (song != null && seenVideoIds.add(song.id)) {
        songs.add(song);
      }
    }

    return songs;
  }

  static String? _extractBrowseSongCountText(Map<String, dynamic> root) {
    for (final key in const [
      'musicResponsiveHeaderRenderer',
      'musicDetailHeaderRenderer',
    ]) {
      final header = _findFirstByKey(root, key);
      if (header is Map<String, dynamic>) {
        final secondSubtitle = _extractRunsText(header['secondSubtitle']);
        if (secondSubtitle.isNotEmpty) return secondSubtitle;
        final subtitle = _extractRunsText(header['subtitle']);
        if (subtitle.isNotEmpty) return subtitle;
      }
    }
    return null;
  }

  static String? extractSetVideoIdFromResponsive(
    Map<String, dynamic> renderer,
  ) {
    final direct =
        (renderer['playlistItemData']?['playlistSetVideoId'] as String?)?.trim();
    if (direct != null && direct.isNotEmpty) return direct;

    final menuItems = renderer['menu']?['menuRenderer']?['items'];
    if (menuItems is List) {
      for (final item in menuItems) {
        if (item is! Map<String, dynamic>) continue;
        final serviceItem = item['menuServiceItemRenderer'];
        if (serviceItem is! Map<String, dynamic>) continue;
        final endpoint = serviceItem['serviceEndpoint'];
        if (endpoint is! Map<String, dynamic>) continue;
        final editEndpoint = endpoint['playlistEditEndpoint'];
        if (editEndpoint is! Map<String, dynamic>) continue;
        final actions = editEndpoint['actions'];
        if (actions is List) {
          for (final action in actions) {
            if (action is! Map<String, dynamic>) continue;
            final actionType = (action['action'] as String?) ?? '';
            final setVideoId = (action['setVideoId'] as String?)?.trim();
            if (setVideoId != null &&
                setVideoId.isNotEmpty &&
                (actionType.isEmpty ||
                    actionType == 'ACTION_REMOVE_VIDEO' ||
                    actionType == 'ACTION_REMOVE_VIDEO_BY_VIDEO_ID')) {
              return setVideoId;
            }
          }
        }
      }
    }
    return null;
  }

  static List<dynamic>? _findPrimarySectionListContents(
    Map<String, dynamic> contents,
  ) {
    final twoCol = contents['twoColumnBrowseResultsRenderer'];
    if (twoCol is Map<String, dynamic>) {
      final secContents = twoCol['secondaryContents']?['sectionListRenderer']
          ?['contents'];
      if (secContents is List<dynamic>) return secContents;
    }

    final singleCol = contents['singleColumnBrowseResultsRenderer'];
    if (singleCol is Map<String, dynamic>) {
      final tabs = singleCol['tabs'];
      if (tabs is List<dynamic>) {
        List<dynamic>? firstSectionList;
        for (final tab in tabs) {
          if (tab is! Map<String, dynamic>) continue;
          final secContents =
              tab['tabRenderer']?['content']?['sectionListRenderer']?['contents'];
          if (secContents is List<dynamic>) {
            firstSectionList ??= secContents;
            if (secContents.isNotEmpty) return secContents;
          }
        }
        if (firstSectionList != null) return firstSectionList;
      }
    }

    final directSec = contents['sectionListRenderer']?['contents'];
    if (directSec is List<dynamic>) return directSec;

    return null;
  }

  static YtmPlaylistTracksPage _buildPlaylistTracksPageFromItems({
    required List<dynamic> rawItems,
    required String defaultAlbum,
    required String? effectiveArtwork,
    required String? songCountText,
    required String? continuationToken,
  }) {
    final songs = <Song>[];
    final seenSongIds = <String>{};
    final setVideoIds = <String, String>{};
    final musicVideoIds = <String>{};
    final musicVideoTypes = <String, String>{};
    final trackKeys = <String>[];

    for (final entry in rawItems) {
      if (entry is! Map<String, dynamic>) continue;
      final dynamic rawRenderer = entry['musicResponsiveListItemRenderer'];
      if (rawRenderer is! Map<String, dynamic>) continue;
      final song = _parseResponsiveSong(
        rawRenderer,
        defaultAlbum: defaultAlbum,
        fallbackArtworkUrl: effectiveArtwork,
      );
      if (song == null || !seenSongIds.add(song.id)) continue;
      final videoId = _extractVideoIdFromResponsive(rawRenderer) ??
          (song.id.startsWith('ytm_') ? song.id.substring(4) : song.id);
      final setVideoId = extractSetVideoIdFromResponsive(rawRenderer);
      final videoType = extractMusicVideoType(rawRenderer);
      if (videoType != null) musicVideoTypes[videoId] = videoType;
      if (isMusicVideoResponsiveItem(rawRenderer)) musicVideoIds.add(videoId);
      if (setVideoId != null && setVideoId.isNotEmpty) {
        setVideoIds[videoId] = setVideoId;
        trackKeys.add(setVideoId);
      } else {
        trackKeys.add(videoId);
      }
      songs.add(song);
    }

    final stamp = computePlaylistStamp(
      songCountText: songCountText,
      trackKeys: trackKeys,
      pageItemCount: songs.length,
    );

    return YtmPlaylistTracksPage(
      tracks: List<Song>.unmodifiable(songs),
      setVideoIds: Map<String, String>.unmodifiable(setVideoIds),
      songCountText: songCountText,
      stamp: stamp,
      continuationToken: continuationToken,
      musicVideoIds: Set<String>.unmodifiable(musicVideoIds),
      musicVideoTypes: Map<String, String>.unmodifiable(musicVideoTypes),
    );
  }

  static YtmPlaylistTracksPage parsePlaylistTracksPage(
    Map<String, dynamic> root, {
    String defaultAlbum = 'YouTube Music Playlist',
    String? fallbackArtworkUrl,
  }) {
    final effectiveArtwork =
        fallbackArtworkUrl ?? _extractBrowseHeaderThumbnail(root);
    final songCountText = _extractBrowseSongCountText(root);

    // Branch 1: Continuation Append (`onResponseReceivedActions`).
    final actions = root['onResponseReceivedActions'];
    if (actions is List<dynamic>) {
      final appendedItems = <dynamic>[];
      var foundAppendAction = false;
      for (final action in actions) {
        if (action is! Map<String, dynamic>) continue;
        final appendAction = action['appendContinuationItemsAction'];
        if (appendAction is! Map<String, dynamic>) continue;
        final contItems = appendAction['continuationItems'];
        if (contItems is List<dynamic>) {
          foundAppendAction = true;
          appendedItems.addAll(contItems);
        }
      }
      if (foundAppendAction) {
        return _buildPlaylistTracksPageFromItems(
          rawItems: appendedItems,
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: _extractContinuationFromItems(appendedItems),
        );
      }
    }

    final rawContents = root['contents'];
    final rawContContents = root['continuationContents'];

    // Branch 2: Continuation Shelf (`continuationContents`, without initial `contents`).
    if (rawContents is! Map<String, dynamic> &&
        rawContContents is Map<String, dynamic>) {
      final dynamic shelf = rawContContents['musicPlaylistShelfContinuation'] ??
          rawContContents['musicShelfContinuation'];
      if (shelf is Map<String, dynamic>) {
        final shelfItems = (shelf['contents'] as List<dynamic>?) ??
            (shelf['items'] as List<dynamic>?) ??
            const <dynamic>[];
        return _buildPlaylistTracksPageFromItems(
          rawItems: shelfItems,
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: _extractShelfContinuationToken(shelf),
        );
      }

      // Suggestions / Related playlists footer arrives inside `sectionListContinuation`:
      // strictly discard it so Suggestions never leak into the playlist tracks.
      if (rawContContents.containsKey('sectionListContinuation')) {
        return _buildPlaylistTracksPageFromItems(
          rawItems: const <dynamic>[],
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: null,
        );
      }

      // Legacy minimal unit-test fixture (`continuationContents.items`).
      final legacyItems = rawContContents['items'];
      if (legacyItems is List<dynamic>) {
        return _buildPlaylistTracksPageFromItems(
          rawItems: legacyItems,
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: _extractShelfContinuationToken(rawContContents),
        );
      }

      return _buildPlaylistTracksPageFromItems(
        rawItems: const <dynamic>[],
        defaultAlbum: defaultAlbum,
        effectiveArtwork: effectiveArtwork,
        songCountText: songCountText,
        continuationToken: null,
      );
    }

    // Branch 3: Initial `/browse` (`contents`).
    if (rawContents is Map<String, dynamic>) {
      final sectionContents = _findPrimarySectionListContents(rawContents);
      if (sectionContents != null) {
        // Priority 3.1: First `musicPlaylistShelfRenderer` inside primary sectionList.
        for (final entry in sectionContents) {
          if (entry is! Map<String, dynamic>) continue;
          final shelf = entry['musicPlaylistShelfRenderer'];
          if (shelf is Map<String, dynamic>) {
            final shelfItems =
                (shelf['contents'] as List<dynamic>?) ?? const <dynamic>[];
            return _buildPlaylistTracksPageFromItems(
              rawItems: shelfItems,
              defaultAlbum: defaultAlbum,
              effectiveArtwork: effectiveArtwork,
              songCountText: songCountText,
              continuationToken: _extractShelfContinuationToken(shelf),
            );
          }
        }
        // Priority 3.2: First `musicShelfRenderer` inside primary sectionList
        // (Albums / Liked Songs), strictly ignoring `musicCarouselShelfRenderer`
        // and any 2nd+ `musicShelfRenderer` (Suggestions).
        for (final entry in sectionContents) {
          if (entry is! Map<String, dynamic>) continue;
          final shelf = entry['musicShelfRenderer'];
          if (shelf is Map<String, dynamic>) {
            final shelfItems =
                (shelf['contents'] as List<dynamic>?) ?? const <dynamic>[];
            return _buildPlaylistTracksPageFromItems(
              rawItems: shelfItems,
              defaultAlbum: defaultAlbum,
              effectiveArtwork: effectiveArtwork,
              songCountText: songCountText,
              continuationToken: _extractShelfContinuationToken(shelf),
            );
          }
        }
        return _buildPlaylistTracksPageFromItems(
          rawItems: const <dynamic>[],
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: null,
        );
      }

      // Direct shelf without a sectionListRenderer wrapper.
      final directShelf = rawContents['musicPlaylistShelfRenderer'] ??
          rawContents['musicShelfRenderer'];
      if (directShelf is Map<String, dynamic>) {
        final shelfItems =
            (directShelf['contents'] as List<dynamic>?) ?? const <dynamic>[];
        return _buildPlaylistTracksPageFromItems(
          rawItems: shelfItems,
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: _extractShelfContinuationToken(directShelf),
        );
      }

      // Priority 3.3: Minimal legacy unit-test fixture (`contents.items`) ONLY when
      // no shelf, carousel, or sectionListContinuation exists in the payload.
      final hasStructuredNonTrackContainer =
          _findFirstByKey(root, 'musicCarouselShelfRenderer') != null ||
              _findFirstByKey(root, 'sectionListContinuation') != null;
      final legacyItems = rawContents['items'];
      if (!hasStructuredNonTrackContainer && legacyItems is List<dynamic>) {
        String? token = _extractShelfContinuationToken(rawContents);
        if (token == null && rawContContents is Map<String, dynamic>) {
          final dynamic contShelf =
              rawContContents['musicPlaylistShelfContinuation'] ??
                  rawContContents['musicShelfContinuation'];
          if (contShelf is Map<String, dynamic>) {
            token = _extractShelfContinuationToken(contShelf);
          }
        }
        return _buildPlaylistTracksPageFromItems(
          rawItems: legacyItems,
          defaultAlbum: defaultAlbum,
          effectiveArtwork: effectiveArtwork,
          songCountText: songCountText,
          continuationToken: token,
        );
      }
    }

    return _buildPlaylistTracksPageFromItems(
      rawItems: const <dynamic>[],
      defaultAlbum: defaultAlbum,
      effectiveArtwork: effectiveArtwork,
      songCountText: songCountText,
      continuationToken: null,
    );
  }

  static const String musicVideoTypeOmv = 'MUSIC_VIDEO_TYPE_OMV';
  static const String musicVideoTypeUgc = 'MUSIC_VIDEO_TYPE_UGC';
  static const String musicVideoTypeAtv = 'MUSIC_VIDEO_TYPE_ATV';

  /// Reads `watchEndpointMusicConfig.musicVideoType` from the item's play
  /// overlay, title column, or `navigationEndpoint` (menu entries such as
  /// "Start radio" are deliberately ignored).
  static String? extractMusicVideoType(Map<String, dynamic> renderer) {
    String? read(dynamic node) {
      if (node == null) return null;
      final value = _findFirstByKey(node, 'musicVideoType');
      return value is String && value.isNotEmpty ? value : null;
    }

    final overlay = renderer['overlay']?['musicItemThumbnailOverlayRenderer']
        ?['content']?['musicPlayButtonRenderer']?['playNavigationEndpoint'];
    final flexColumns = renderer['flexColumns'];
    final col0 = (flexColumns is List && flexColumns.isNotEmpty)
        ? flexColumns.first
        : null;
    return read(overlay) ??
        read(renderer['navigationEndpoint']) ??
        read(col0) ??
        read(renderer['playlistItemData']);
  }

  /// True when a thumbnails node (list of `{url,width,height}`) is clearly wide
  /// (`width > height * 1.35`), i.e. a 16:9 video frame rather than square art.
  static bool hasWideThumbnail(Map<String, dynamic> renderer) {
    final node = renderer['thumbnail']?['musicThumbnailRenderer']
            ?['thumbnail'] ??
        renderer['thumbnail'];
    final thumbs = node is Map<String, dynamic> ? node['thumbnails'] : null;
    if (thumbs is! List) return false;
    for (final t in thumbs) {
      if (t is! Map<String, dynamic>) continue;
      final w = t['width'];
      final h = t['height'];
      if (w is num && h is num && h > 0 && w > h * 1.35) return true;
    }
    return false;
  }

  /// Whether a `musicResponsiveListItemRenderer` is a Music Video (OMV/UGC, or
  /// wide thumbnail when the type is absent). `MUSIC_VIDEO_TYPE_ATV` (studio
  /// audio) is authoritative and never treated as a music video.
  static bool isMusicVideoResponsiveItem(Map<String, dynamic> renderer) {
    final type = extractMusicVideoType(renderer);
    if (type == musicVideoTypeAtv) return false;
    if (type == musicVideoTypeOmv || type == musicVideoTypeUgc) return true;
    return hasWideThumbnail(renderer);
  }

  static List<YtmHistorySection> parseHistorySections(
    Map<String, dynamic> root,
  ) {
    final sections = <YtmHistorySection>[];
    final shelves = _findAllByKey(root, 'musicShelfRenderer');
    for (final rawShelf in shelves) {
      if (rawShelf is! Map<String, dynamic>) continue;
      final title = _extractRunsText(rawShelf['title']);
      final contents = rawShelf['contents'] as List<dynamic>? ?? const [];
      final tracks = <Song>[];
      for (final entry in contents) {
        if (entry is! Map<String, dynamic>) continue;
        final renderer = entry['musicResponsiveListItemRenderer'];
        if (renderer is! Map<String, dynamic>) continue;
        final song = _parseResponsiveSong(
          renderer,
          defaultAlbum: title.isNotEmpty ? title : 'YouTube Music History',
        );
        if (song != null) {
          tracks.add(song);
        }
      }
      if (tracks.isEmpty) continue;
      sections.add(
        YtmHistorySection(
          title: title.isNotEmpty ? title : 'History',
          tracks: List<Song>.unmodifiable(tracks),
        ),
      );
    }
    return List<YtmHistorySection>.unmodifiable(sections);
  }

  static List<YtmAccountChannel> parseAccountChannels(
    Map<String, dynamic> root,
  ) {
    final rawItems = <dynamic>[
      ..._findAllByKey(root, 'accountItem'),
      ..._findAllByKey(root, 'accountItemRenderer'),
      ..._findAllByKey(root, 'brandAccountItem'),
    ];
    final byKey = <String, YtmAccountChannel>{};

    for (final raw in rawItems) {
      if (raw is! Map<String, dynamic>) continue;
      if (raw['isDisabled'] == true) continue;

      final name = _extractRunsText(raw['accountName']);
      final resolvedName =
          name.isNotEmpty ? name : _extractRunsText(raw['title']);
      if (resolvedName.isEmpty) continue;

      final handleText = _extractRunsText(raw['channelHandle']);
      final bylineText = _extractRunsText(raw['accountByline']);
      final handle = handleText.isNotEmpty
          ? handleText
          : (bylineText.isNotEmpty ? bylineText : null);
      final avatarUrl = _extractThumbnailUrl(raw['accountPhoto']);
      final isSelected = raw['isSelected'] == true;

      String? pageId;
      String? dataSyncId;

      final supportedTokens = raw['serviceEndpoint']
              ?['selectActiveIdentityEndpoint']?['supportedTokens'] ??
          raw['navigationEndpoint']?['selectActiveIdentityEndpoint']
              ?['supportedTokens'] ??
          _findFirstByKey(raw, 'supportedTokens');
      if (supportedTokens is List) {
        for (final token in supportedTokens) {
          if (token is! Map<String, dynamic>) continue;
          final pageIdToken = token['pageIdToken'];
          if (pageIdToken is Map<String, dynamic>) {
            final pid = (pageIdToken['pageId'] as String?)?.trim();
            if (pid != null && pid.isNotEmpty) pageId = pid;
          }
          final dsToken =
              token['datasyncIdToken'] ?? token['dataSyncIdToken'];
          if (dsToken is Map<String, dynamic>) {
            final dsid = ((dsToken['datasyncIdToken'] ??
                    dsToken['dataSyncIdToken'] ??
                    dsToken['datasyncId']) as String?)
                ?.trim();
            if (dsid != null && dsid.isNotEmpty) dataSyncId = dsid;
          }
          final gaiaToken = token['gaiaDelegationToken'];
          if (pageId == null && gaiaToken is Map<String, dynamic>) {
            final pid = (gaiaToken['pageId'] as String?)?.trim();
            if (pid != null && pid.isNotEmpty) pageId = pid;
          }
        }
      }

      if (pageId == null) {
        final directPid = (raw['pageId'] as String?)?.trim();
        if (directPid != null && directPid.isNotEmpty) pageId = directPid;
      }
      if (dataSyncId == null) {
        final directDsid =
            ((raw['dataSyncId'] ?? raw['datasyncId']) as String?)?.trim();
        if (directDsid != null && directDsid.isNotEmpty) {
          dataSyncId = directDsid;
        }
      }

      // Derive Brand Account pageId from "pageId||userId" dataSyncId when not
      // explicitly provided; personal accounts end with "||" and stay null.
      if (pageId == null && dataSyncId != null) {
        final sepIdx = dataSyncId.indexOf('||');
        if (sepIdx > 0) {
          final left = dataSyncId.substring(0, sepIdx).trim();
          final right = dataSyncId.substring(sepIdx + 2).trim();
          if (left.isNotEmpty && right.isNotEmpty) {
            pageId = left;
          }
        }
      }

      final dedupeKey = (pageId != null && pageId.isNotEmpty)
          ? 'pid:$pageId'
          : 'nh:${resolvedName.toLowerCase()}|${handle?.toLowerCase() ?? ''}';

      final existing = byKey[dedupeKey];
      if (existing == null) {
        byKey[dedupeKey] = YtmAccountChannel(
          name: resolvedName,
          handle: handle,
          avatarUrl: avatarUrl,
          pageId: pageId,
          dataSyncId: dataSyncId,
          isSelected: isSelected,
        );
      } else {
        byKey[dedupeKey] = YtmAccountChannel(
          name: existing.name.isNotEmpty ? existing.name : resolvedName,
          handle: (existing.handle?.isNotEmpty == true)
              ? existing.handle
              : handle,
          avatarUrl: (existing.avatarUrl?.isNotEmpty == true)
              ? existing.avatarUrl
              : avatarUrl,
          pageId: existing.pageId ?? pageId,
          dataSyncId: existing.dataSyncId ?? dataSyncId,
          isSelected: existing.isSelected || isSelected,
        );
      }
    }
    return List<YtmAccountChannel>.unmodifiable(byKey.values);
  }

  /// Parses a YouTube Music `/search` response into structured [YtmSearchResult]
  /// sections (`topResult`, `songs`, `artists`, `albums`, `playlists`).
  static YtmSearchResult parseUnifiedSearchResults(
    Map<String, dynamic> root, {
    String? filter,
    int limit = 25,
  }) {
    final normalizedFilter = filter?.trim().toLowerCase();
    YtmHomeItem? topResult;
    final songs = <Song>[];
    final artists = <YtmHomeItem>[];
    final albums = <YtmHomeItem>[];
    final playlists = <YtmHomeItem>[];
    final seenSongIds = <String>{};
    final seenArtistKeys = <String>{};
    final seenAlbumKeys = <String>{};
    final seenPlaylistKeys = <String>{};

    // 1. Parse musicCardShelfRenderer as Top Result when unfiltered.
    if (normalizedFilter == null || normalizedFilter == 'all') {
      final cardShelf = _findFirstByKey(root, 'musicCardShelfRenderer');
      if (cardShelf is Map<String, dynamic>) {
        final title = _extractRunsText(cardShelf['title']);
        final subtitle = _extractRunsText(cardShelf['subtitle']);
        final thumbUrl = _extractThumbnailUrl(cardShelf['thumbnail']);
        final onTap = cardShelf['title']?['runs'] is List &&
                (cardShelf['title']['runs'] as List).isNotEmpty
            ? (cardShelf['title']['runs'] as List).first['navigationEndpoint']
            : cardShelf['onTap'];
        final watchVideoId = (onTap?['watchEndpoint']?['videoId'] as String?)?.trim();
        final browseId = (onTap?['browseEndpoint']?['browseId'] as String?)?.trim();
        final pageType = (onTap?['browseEndpoint']?['browseEndpointContextSupportedConfigs']
                    ?['browseEndpointContextMusicConfig']?['pageType']
                as String?)
            ?.toUpperCase();

        if (title.isNotEmpty) {
          if (watchVideoId != null && watchVideoId.isNotEmpty) {
            final cleanSubtitle = subtitle.isNotEmpty ? subtitle : 'YouTube Music';
            final parts = cleanSubtitle.split('•').map((e) => e.trim()).toList();
            final artistName = parts.firstWhere(
              (p) =>
                  p.isNotEmpty &&
                  !_looksLikeMetadataBadge(p) &&
                  parseDurationMs(p) == 0,
              orElse: () => 'YouTube Music',
            );
            final durationMs = parts
                .map(parseDurationMs)
                .firstWhere((d) => d > 0, orElse: () => 0);
            final song = _buildYtmSong(
              videoId: watchVideoId,
              title: title,
              artist: artistName,
              album: 'YouTube Music',
              durationMs: durationMs,
              artworkUrl: thumbUrl,
            );
            topResult = YtmHomeItem(
              id: watchVideoId,
              title: title,
              subtitle: subtitle,
              thumbnailUrl: thumbUrl,
              type: YtmHomeItemType.song,
              song: song,
            );
          } else if (browseId != null && browseId.isNotEmpty) {
            final isArtist = browseId.startsWith('UC') ||
                (pageType?.contains('ARTIST') ?? false);
            final isAlbum = browseId.startsWith('MPRE') ||
                (pageType?.contains('ALBUM') ?? false);
            final type = isArtist
                ? YtmHomeItemType.artist
                : isAlbum
                    ? YtmHomeItemType.album
                    : YtmHomeItemType.playlist;
            topResult = YtmHomeItem(
              id: browseId,
              title: title,
              subtitle: subtitle,
              thumbnailUrl: thumbUrl,
              type: type,
              browseId: browseId,
              playlist: (type == YtmHomeItemType.album ||
                      type == YtmHomeItemType.playlist)
                  ? YtmPlaylistInfo(
                      id: normalizeRawPlaylistId(browseId),
                      browseId: browseId,
                      title: title,
                      subtitle: subtitle,
                      thumbnailUrl: thumbUrl,
                    )
                  : null,
            );
          }
        }
      }
    }

    // 2. Parse songs embedded inside musicCardShelfRenderer using the Top Result
    // artist as fallback when YouTube omits the artist run on card items.
    final cardShelfNode = _findFirstByKey(root, 'musicCardShelfRenderer');
    final cardShelfArtist = (topResult?.type == YtmHomeItemType.artist &&
            topResult!.title.trim().isNotEmpty)
        ? topResult.title.trim()
        : null;
    if (cardShelfNode is Map<String, dynamic> &&
        normalizedFilter != 'artists' &&
        normalizedFilter != 'albums') {
      final cardItems =
          _findAllByKey(cardShelfNode, 'musicResponsiveListItemRenderer');
      for (final raw in cardItems) {
        if (raw is! Map<String, dynamic>) continue;
        final parsedSong = _parseResponsiveSong(
          raw,
          defaultAlbum: 'YouTube Music',
          fallbackArtist: cardShelfArtist,
        );
        if (parsedSong != null &&
            seenSongIds.add(parsedSong.id) &&
            songs.length < limit) {
          songs.add(parsedSong);
        }
      }
    }

    // 3. Walk every musicResponsiveListItemRenderer across search shelves.
    final items = _findAllByKey(root, 'musicResponsiveListItemRenderer');
    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final parsedSong = _parseResponsiveSong(
        raw,
        defaultAlbum: 'YouTube Music',
        fallbackArtist: cardShelfArtist,
      );
      if (parsedSong != null) {
        if (normalizedFilter == 'artists' || normalizedFilter == 'albums') {
          continue;
        }
        if (seenSongIds.add(parsedSong.id) && songs.length < limit) {
          songs.add(parsedSong);
        }
        continue;
      }

      final navEndpoint = raw['navigationEndpoint'];
      final browseId =
          (navEndpoint?['browseEndpoint']?['browseId'] as String?)?.trim();
      if (browseId == null || browseId.isEmpty) continue;
      final pageType = (navEndpoint?['browseEndpoint']
                  ?['browseEndpointContextSupportedConfigs']
                  ?['browseEndpointContextMusicConfig']?['pageType']
              as String?)
          ?.toUpperCase();

      final flexColumns = raw['flexColumns'] as List<dynamic>? ?? const [];
      final title = flexColumns.isNotEmpty
          ? _extractRunsText(
              flexColumns[0]['musicResponsiveListItemFlexColumnRenderer']
                  ?['text'],
            )
          : '';
      if (title.isEmpty) continue;
      final subtitle = flexColumns.length > 1
          ? _extractRunsText(
              flexColumns[1]['musicResponsiveListItemFlexColumnRenderer']
                  ?['text'],
            )
          : '';
      final thumbUrl = _extractThumbnailUrl(raw['thumbnail']);

      final isArtist = browseId.startsWith('UC') ||
          (pageType?.contains('ARTIST') ?? false);
      final isAlbum = browseId.startsWith('MPRE') ||
          (pageType?.contains('ALBUM') ?? false);

      if (isArtist) {
        if (normalizedFilter == 'songs' || normalizedFilter == 'albums') {
          continue;
        }
        if (seenArtistKeys.add(browseId) && artists.length < limit) {
          artists.add(
            YtmHomeItem(
              id: browseId,
              title: title,
              subtitle: subtitle,
              thumbnailUrl: thumbUrl,
              type: YtmHomeItemType.artist,
              browseId: browseId,
            ),
          );
        }
      } else if (isAlbum) {
        if (normalizedFilter == 'songs' || normalizedFilter == 'artists') {
          continue;
        }
        if (seenAlbumKeys.add(browseId) && albums.length < limit) {
          albums.add(
            YtmHomeItem(
              id: browseId,
              title: title,
              subtitle: subtitle,
              thumbnailUrl: thumbUrl,
              type: YtmHomeItemType.album,
              browseId: browseId,
              playlist: YtmPlaylistInfo(
                id: normalizeRawPlaylistId(browseId),
                browseId: browseId,
                title: title,
                subtitle: subtitle,
                thumbnailUrl: thumbUrl,
              ),
            ),
          );
        }
      } else {
        if (normalizedFilter == 'songs' ||
            normalizedFilter == 'artists' ||
            normalizedFilter == 'albums') {
          continue;
        }
        if (seenPlaylistKeys.add(browseId) && playlists.length < limit) {
          playlists.add(
            YtmHomeItem(
              id: browseId,
              title: title,
              subtitle: subtitle,
              thumbnailUrl: thumbUrl,
              type: YtmHomeItemType.playlist,
              browseId: browseId,
              playlist: YtmPlaylistInfo(
                id: normalizeRawPlaylistId(browseId),
                browseId: browseId,
                title: title,
                subtitle: subtitle,
                thumbnailUrl: thumbUrl,
              ),
            ),
          );
        }
      }
    }

    return YtmSearchResult(
      topResult: topResult,
      songs: List<Song>.unmodifiable(songs),
      artists: List<YtmHomeItem>.unmodifiable(artists),
      albums: List<YtmHomeItem>.unmodifiable(albums),
      playlists: List<YtmHomeItem>.unmodifiable(playlists),
    );
  }

  static String? _extractPlaylistPanelContinuationToken(
    Map<String, dynamic> panelNode,
  ) {
    final continuations = panelNode['continuations'];
    if (continuations is List<dynamic>) {
      for (final entry in continuations) {
        if (entry is! Map<String, dynamic>) continue;
        final radioToken =
            (entry['nextRadioContinuationData']?['continuation'] as String?)
                ?.trim();
        if (radioToken != null && radioToken.isNotEmpty) return radioToken;
        final nextToken =
            (entry['nextContinuationData']?['continuation'] as String?)?.trim();
        if (nextToken != null && nextToken.isNotEmpty) return nextToken;
      }
    }
    final contents = panelNode['contents'];
    if (contents is List<dynamic>) {
      return _extractContinuationFromItems(contents);
    }
    return null;
  }

  static ({
    List<Song> tracks,
    int? selectedIndex,
    String? continuationToken,
    Map<String, dynamic>? queueRenderer,
  }) _parsePlaylistPanelDetailed(
    Map<String, dynamic> root, {
    String defaultAlbum = '',
    String? fallbackArtworkUrl,
  }) {
    final queueRenderer = _findFirstByKey(root, 'musicQueueRenderer');
    final Map<String, dynamic>? queueMap =
        queueRenderer is Map<String, dynamic> ? queueRenderer : null;
    final dynamic panelRenderer = (queueMap != null
            ? (queueMap['content']?['playlistPanelRenderer'] ??
                _findFirstByKey(queueMap, 'playlistPanelRenderer'))
            : null) ??
        _findFirstByKey(root, 'playlistPanelRenderer') ??
        root['continuationContents']?['playlistPanelContinuation'];
    if (panelRenderer is! Map<String, dynamic>) {
      return (
        tracks: const <Song>[],
        selectedIndex: null,
        continuationToken: null,
        queueRenderer: queueMap,
      );
    }

    final resolvedDefaultAlbum =
        defaultAlbum.trim().isNotEmpty ? defaultAlbum.trim() : 'YouTube Music';
    final contents = panelRenderer['contents'] as List<dynamic>? ?? const [];
    final tracks = <Song>[];
    int? selectedIndex;

    for (final entry in contents) {
      if (entry is! Map<String, dynamic>) continue;
      final dynamic rawVideo = entry['playlistPanelVideoRenderer'] ??
          entry['playlistPanelVideoWrapperRenderer']?['primaryRenderer']
              ?['playlistPanelVideoRenderer'];
      if (rawVideo is! Map<String, dynamic>) continue;

      final videoId = ((rawVideo['videoId'] as String?) ??
              (rawVideo['navigationEndpoint']?['watchEndpoint']?['videoId']
                  as String?))
          ?.trim();
      if (videoId == null || videoId.isEmpty) continue;

      final title = _extractRunsText(rawVideo['title']);
      if (title.isEmpty) continue;

      final bylineNode =
          rawVideo['longBylineText'] ?? rawVideo['shortBylineText'];
      final bylineRuns = (bylineNode is Map<String, dynamic>)
          ? (bylineNode['runs'] as List<dynamic>? ?? const [])
          : const <dynamic>[];

      String artist = '';
      String album = resolvedDefaultAlbum;
      final candidateArtists = <String>[];
      for (final run in bylineRuns) {
        if (run is! Map<String, dynamic>) continue;
        final text = (run['text'] as String? ?? '').trim();
        if (text.isEmpty || text == '•' || text == ',' || text == '&') {
          continue;
        }
        if (parseDurationMs(text) > 0 || _looksLikeMetadataBadge(text)) {
          continue;
        }
        final navBrowseId = run['navigationEndpoint']?['browseEndpoint']
            ?['browseId'] as String?;
        if (navBrowseId != null && navBrowseId.startsWith('MPRE')) {
          album = text;
        } else {
          candidateArtists.add(text);
        }
      }
      if (candidateArtists.isNotEmpty) {
        artist = candidateArtists.first;
      }

      final durationMs = parseDurationMs(
        _extractRunsText(rawVideo['lengthText']),
      );
      final artworkUrl =
          _extractThumbnailUrl(rawVideo['thumbnail']) ?? fallbackArtworkUrl;

      if (rawVideo['selected'] == true && selectedIndex == null) {
        selectedIndex = tracks.length;
      }

      tracks.add(
        _buildYtmSong(
          videoId: videoId,
          title: title,
          artist: artist.isEmpty ? 'YouTube Music' : artist,
          album: album,
          durationMs: durationMs,
          artworkUrl: artworkUrl,
        ),
      );
    }

    return (
      tracks: List<Song>.unmodifiable(tracks),
      selectedIndex: selectedIndex,
      continuationToken: _extractPlaylistPanelContinuationToken(panelRenderer),
      queueRenderer: queueMap,
    );
  }

  /// Parses tracks from a `/next` `playlistPanelRenderer` or
  /// `playlistPanelContinuation` payload (shared by `parseServerQueue` and
  /// `RD*` Mix/Radio playlist fallback).
  static List<Song> parsePlaylistPanelTracks(
    Map<String, dynamic> root, {
    String defaultAlbum = '',
    String? fallbackArtworkUrl,
  }) {
    return _parsePlaylistPanelDetailed(
      root,
      defaultAlbum: defaultAlbum,
      fallbackArtworkUrl: fallbackArtworkUrl,
    ).tracks;
  }

  static YtmServerQueue? parseServerQueue(Map<String, dynamic> root) {
    final parsed = _parsePlaylistPanelDetailed(
      root,
      defaultAlbum: 'YouTube Music',
    );
    if (parsed.tracks.isEmpty) return null;

    DateTime? watchedAt;
    final rawTs = _findFirstByKey(
          parsed.queueRenderer ?? root,
          'lastWatchTimestamp',
        ) ??
        _findFirstByKey(root, 'lastWatchTimestamp');
    if (rawTs is Map<String, dynamic>) {
      final sec = _parseIntValue(rawTs['seconds']);
      if (sec != null && sec > 0) {
        watchedAt = DateTime.fromMillisecondsSinceEpoch(
          sec * 1000,
          isUtc: true,
        );
      }
    } else {
      final sec = _parseIntValue(rawTs);
      if (sec != null && sec > 0) {
        watchedAt = DateTime.fromMillisecondsSinceEpoch(
          sec * 1000,
          isUtc: true,
        );
      }
    }

    return YtmServerQueue(
      tracks: parsed.tracks,
      selectedIndex: parsed.selectedIndex ?? 0,
      watchedAt: watchedAt,
    );
  }

  static bool _isUserPlaylistEditable(
    String id,
    String browseId,
    Map<String, dynamic> item,
  ) {
    if (id == 'LM' ||
        id == 'SE' ||
        id.startsWith('RD') ||
        browseId == 'VLLM' ||
        browseId == 'VLSE' ||
        browseId.startsWith('MPREb_') ||
        browseId.startsWith('OLAK5uy_')) {
      return false;
    }
    final menu = item['menu'];
    if (menu is Map<String, dynamic>) {
      if (_findFirstByKey(menu, 'deletePlaylistEndpoint') != null ||
          _findFirstByKey(menu, 'playlistEditEndpoint') != null ||
          _findFirstByKey(menu, 'editPlaylistEndpoint') != null) {
        return true;
      }
      // If menu is present and explicitly only offers unlike/remove from library
      // without delete/edit, it is someone else's saved playlist.
      if (_findFirstByKey(menu, 'likeEndpoint') != null) {
        return false;
      }
    }
    return id.startsWith('PL');
  }

  static String? _extractPlaylistSongCountFromSubtitle(dynamic subtitleNode) {
    if (subtitleNode is! Map<String, dynamic>) return null;
    final runs = subtitleNode['runs'] as List<dynamic>?;
    if (runs != null) {
      for (final run in runs) {
        if (run is! Map<String, dynamic>) continue;
        final text = (run['text'] as String? ?? '').trim();
        if (text.isEmpty || text == '•') continue;
        final lower = text.toLowerCase();
        if (RegExp(r'\d').hasMatch(text) &&
            (lower.contains('song') ||
                lower.contains('track') ||
                lower.contains('video') ||
                lower.contains('bài hát') ||
                lower.contains('mục'))) {
          return text;
        }
      }
    }
    return null;
  }

  static List<YtmPlaylistInfo> parsePlaylistsFromBrowse(
    Map<String, dynamic> root,
  ) {
    final playlists = <YtmPlaylistInfo>[];
    final seenBrowseIds = <String>{};

    final twoRowItems = _findAllByKey(root, 'musicTwoRowItemRenderer');
    for (final item in twoRowItems) {
      if (item is! Map<String, dynamic>) continue;
      final nav = item['navigationEndpoint'] as Map<String, dynamic>?;
      final browse = nav?['browseEndpoint'] as Map<String, dynamic>?;
      final browseId = browse?['browseId'] as String?;
      if (browseId == null || browseId.isEmpty) continue;

      final pageType = browse?['browseEndpointContextSupportedConfigs']
              ?['browseEndpointContextMusicConfig']?['pageType']
          as String?;

      final looksLikePlaylist = browseId.startsWith('VL') ||
          browseId.startsWith('PL') ||
          pageType == 'MUSIC_PAGE_TYPE_PLAYLIST';
      if (!looksLikePlaylist) continue;
      if (browseId == 'VLSE' || !seenBrowseIds.add(browseId)) continue;

      final title = _extractRunsText(item['title']);
      if (title.isEmpty) continue;

      final subtitle = _extractRunsText(item['subtitle']);
      final songCountText =
          _extractPlaylistSongCountFromSubtitle(item['subtitle']);
      final thumbnailUrl = _extractThumbnailUrl(
            item['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail'],
          ) ??
          _extractThumbnailUrl(
            item['thumbnailRenderer']?['musicAnimatedThumbnailRenderer']
                ?['backupRenderer']?['musicThumbnailRenderer']?['thumbnail'],
          ) ??
          _extractThumbnailUrl(
            item['thumbnailRenderer']?['musicAnimatedThumbnailRenderer']
                ?['animatedThumbnail'],
          ) ??
          _extractThumbnailUrl(item['thumbnailRenderer']) ??
          _extractThumbnailUrl(item['thumbnail']);
      final id = browseId.startsWith('VL') ? browseId.substring(2) : browseId;

      playlists.add(
        YtmPlaylistInfo(
          id: id,
          browseId: browseId,
          title: title,
          subtitle: subtitle.isEmpty ? 'YouTube Music Playlist' : subtitle,
          thumbnailUrl: thumbnailUrl,
          isEditable: _isUserPlaylistEditable(id, browseId, item),
          songCountText: songCountText,
        ),
      );
    }

    return playlists;
  }

  static Song? _parseResponsiveSong(
    Map<String, dynamic> renderer, {
    required String defaultAlbum,
    String? fallbackArtworkUrl,
    String? fallbackArtist,
  }) {
    final videoId = _extractVideoIdFromResponsive(renderer);
    if (videoId == null || videoId.isEmpty) return null;

    final flexColumns = renderer['flexColumns'] as List<dynamic>? ?? const [];
    String title = '';
    if (flexColumns.isNotEmpty) {
      final col0 = flexColumns[0]?['musicResponsiveListItemFlexColumnRenderer'];
      if (col0 is Map<String, dynamic>) {
        title = _extractRunsText(col0['text']);
      }
    }
    if (title.isEmpty) return null;

    String artist = '';
    String album = defaultAlbum;
    int durationMs = 0;

    if (flexColumns.length > 1) {
      final col1 = flexColumns[1]?['musicResponsiveListItemFlexColumnRenderer'];
      if (col1 is Map<String, dynamic>) {
        final runs = (col1['text']?['runs'] as List<dynamic>?) ?? const [];
        final candidateArtists = <String>[];

        for (final run in runs) {
          if (run is! Map<String, dynamic>) continue;
          final text = (run['text'] as String? ?? '').trim();
          if (text.isEmpty || text == '•' || text == ',' || text == '&') {
            continue;
          }

          final parsedDuration = parseDurationMs(text);
          if (parsedDuration > 0 && durationMs == 0) {
            durationMs = parsedDuration;
            continue;
          }

          if (_looksLikeMetadataBadge(text)) continue;

          final navBrowseId = run['navigationEndpoint']?['browseEndpoint']
              ?['browseId'] as String?;
          if (navBrowseId != null && navBrowseId.startsWith('MPRE')) {
            album = text;
          } else {
            candidateArtists.add(text);
          }
        }

        if (candidateArtists.isNotEmpty) {
          artist = candidateArtists.first;
        }
      }
    }

    if (durationMs == 0) {
      final fixedCols = renderer['fixedColumns'] as List<dynamic>? ?? const [];
      for (final col in fixedCols) {
        final fixedRenderer = col?['musicResponsiveListItemFixedColumnRenderer'];
        if (fixedRenderer is Map<String, dynamic>) {
          final text = _extractRunsText(fixedRenderer['text']);
          final ms = parseDurationMs(text);
          if (ms > 0) {
            durationMs = ms;
            break;
          }
        }
      }
    }

    final artworkUrl = _extractThumbnailUrl(
          renderer['thumbnail']?['musicThumbnailRenderer']?['thumbnail'] ??
              renderer['thumbnail'],
        ) ??
        fallbackArtworkUrl;

    return _buildYtmSong(
      videoId: videoId,
      title: title,
      artist: artist.isNotEmpty
          ? artist
          : ((fallbackArtist?.trim().isNotEmpty == true)
              ? fallbackArtist!.trim()
              : 'YouTube Music'),
      album: album,
      durationMs: durationMs,
      artworkUrl: artworkUrl,
    );
  }

  static Song? _parseTwoRowSong(
    Map<String, dynamic> renderer, {
    required String defaultAlbum,
    String? fallbackArtworkUrl,
  }) {
    final watch =
        renderer['navigationEndpoint']?['watchEndpoint'] as Map<String, dynamic>?;
    final videoId = watch?['videoId'] as String?;
    if (videoId == null || videoId.isEmpty) return null;

    final title = _extractRunsText(renderer['title']);
    if (title.isEmpty) return null;

    final subtitleRuns =
        (renderer['subtitle']?['runs'] as List<dynamic>?) ?? const [];
    final artist = _extractCleanSubtitle(
      subtitleRuns,
      fallback: 'YouTube Music',
    );

    final artworkUrl = _extractThumbnailUrl(
          renderer['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail'] ??
              renderer['thumbnailRenderer'],
        ) ??
        fallbackArtworkUrl;

    return _buildYtmSong(
      videoId: videoId,
      title: title,
      artist: artist,
      album: defaultAlbum,
      durationMs: 0,
      artworkUrl: artworkUrl,
    );
  }

  static Song _buildYtmSong({
    required String videoId,
    required String title,
    required String artist,
    required String album,
    required int durationMs,
    String? artworkUrl,
  }) {
    return Song(
      id: 'ytm_$videoId',
      title: title,
      artist: artist,
      album: album,
      albumArtist: artist,
      genre: 'YouTube Music',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: durationMs,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: artworkUrl,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  static String? _extractVideoIdFromResponsive(Map<String, dynamic> renderer) {
    final direct = renderer['playlistItemData']?['videoId'] as String?;
    if (direct != null && direct.isNotEmpty) return direct;

    final overlay = renderer['overlay']?['musicItemThumbnailOverlayRenderer']
            ?['content']?['musicPlayButtonRenderer']?['playNavigationEndpoint']
        ?['watchEndpoint']?['videoId'] as String?;
    if (overlay != null && overlay.isNotEmpty) return overlay;

    final flexWatch = _findFirstByKey(renderer, 'watchEndpoint');
    if (flexWatch is Map<String, dynamic>) {
      final id = flexWatch['videoId'] as String?;
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  static int parseDurationMs(String text) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(
      text.trim(),
    );
    if (match == null) return 0;

    final first = int.parse(match.group(1)!);
    final second = int.parse(match.group(2)!);
    final thirdGroup = match.group(3);

    final totalSeconds = thirdGroup != null
        ? (first * 3600) + (second * 60) + int.parse(thirdGroup)
        : (first * 60) + second;
    return totalSeconds * 1000;
  }

  static final RegExp _playCountBadgePattern = RegExp(
    r'^\d+(?:[.,]\d+)?\s*[kmbtr]?\s*(?:plays|views|lượt phát|lượt xem|người nghe)$',
    caseSensitive: false,
  );

  static bool _looksLikeMetadataBadge(String text) {
    final lower = text.trim().toLowerCase();
    return lower == 'song' ||
        lower == 'video' ||
        lower == 'album' ||
        lower == 'single' ||
        lower == 'ep' ||
        lower == 'playlist' ||
        lower == 'music video' ||
        lower == 'bài hát' ||
        lower == 'bài hát và video' ||
        lower == 'đĩa đơn' ||
        lower == 'đĩa nhạc' ||
        lower == 'danh sách phát' ||
        lower.endsWith('plays') ||
        lower.endsWith('views') ||
        lower.contains('lượt phát') ||
        lower.contains('lượt xem') ||
        _playCountBadgePattern.hasMatch(lower);
  }

  static int? _parseIntValue(dynamic value) {
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static String _extractRunsText(dynamic node) {
    if (node is! Map<String, dynamic>) return '';
    final simple = node['simpleText'] as String?;
    if (simple != null && simple.trim().isNotEmpty) return simple.trim();

    final runs = node['runs'] as List<dynamic>?;
    if (runs == null || runs.isEmpty) return '';

    final buf = StringBuffer();
    for (final run in runs) {
      if (run is Map<String, dynamic> && run['text'] is String) {
        buf.write(run['text'] as String);
      }
    }
    return buf.toString().trim();
  }

  static String? _extractThumbnailUrl(dynamic node) {
    if (node is! Map<String, dynamic>) return null;
    final list = node['thumbnails'] as List<dynamic>?;
    if (list != null && list.isNotEmpty) {
      final last = list.last;
      if (last is Map<String, dynamic>) {
        final url = last['url'] as String?;
        if (url != null && url.isNotEmpty) return url;
      }
    }
    final nested = _findFirstByKey(node, 'thumbnails');
    if (nested is List<dynamic> && nested.isNotEmpty) {
      final last = nested.last;
      if (last is Map<String, dynamic>) {
        final url = last['url'] as String?;
        if (url != null && url.isNotEmpty) return url;
      }
    }
    return null;
  }

  static dynamic _findFirstByKey(dynamic node, String targetKey) {
    if (node is Map<String, dynamic>) {
      if (node.containsKey(targetKey)) return node[targetKey];
      for (final value in node.values) {
        final found = _findFirstByKey(value, targetKey);
        if (found != null) return found;
      }
    } else if (node is List<dynamic>) {
      for (final item in node) {
        final found = _findFirstByKey(item, targetKey);
        if (found != null) return found;
      }
    }
    return null;
  }

  static List<dynamic> _findAllByKey(dynamic node, String targetKey) {
    final results = <dynamic>[];
    void walk(dynamic current) {
      if (current is Map<String, dynamic>) {
        if (current.containsKey(targetKey)) {
          results.add(current[targetKey]);
        }
        for (final value in current.values) {
          walk(value);
        }
      } else if (current is List<dynamic>) {
        for (final item in current) {
          walk(item);
        }
      }
    }

    walk(node);
    return results;
  }
}
