import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../../models/song.dart';
import '../youtube/youtube_auth_service.dart'
    show
        YouTubeSecureStorage,
        MethodChannelYouTubeSecureStorage,
        InMemoryYouTubeSecureStorage;

/// SecureSessionStore keys for third-party scrobbling credentials.
///
/// These values must ONLY ever be persisted via the secure storage channel
/// (`com.example.paws_music/secure_storage`), never SharedPreferences or logs.
class ScrobbleSecureKeys {
  const ScrobbleSecureKeys._();

  static const lastFmApiKey = 'scrobble_lastfm_api_key';
  static const lastFmApiSecret = 'scrobble_lastfm_api_secret';
  static const lastFmSessionKey = 'scrobble_lastfm_session_key';
  static const lastFmUsername = 'scrobble_lastfm_username';
  static const listenBrainzToken = 'scrobble_listenbrainz_token';
}

class ScrobbleCredentials {
  const ScrobbleCredentials({
    this.apiKey = '',
    this.apiSecret = '',
    this.sessionKey = '',
    this.username = '',
    this.listenBrainzToken = '',
  });

  final String apiKey;
  final String apiSecret;
  final String sessionKey;
  final String username;
  final String listenBrainzToken;

  String get token => listenBrainzToken;

  bool get hasLastFm =>
      apiKey.isNotEmpty && apiSecret.isNotEmpty && sessionKey.isNotEmpty;
  bool get hasListenBrainz => listenBrainzToken.isNotEmpty;

  /// Never leak secrets through accidental string interpolation / logging.
  @override
  String toString() => 'ScrobbleCredentials(<redacted>)';
}

enum ScrobbleTarget {
  lastFm('lastfm'),
  listenBrainz('listenbrainz');

  const ScrobbleTarget(this.wireName);
  final String wireName;

  static ScrobbleTarget? fromWire(String? value) {
    for (final t in values) {
      if (t.wireName == value) return t;
    }
    return null;
  }
}

class PendingScrobble {
  const PendingScrobble({
    required this.id,
    required this.target,
    required this.artist,
    required this.track,
    this.album = '',
    this.durationSec = 0,
    required this.listenedAtUnix,
    this.retryCount = 0,
  });

  final String id;
  final String target; // 'lastfm' | 'listenbrainz'
  final String artist;
  final String track;
  final String album;
  final int durationSec;
  final int listenedAtUnix;
  final int retryCount;

  PendingScrobble copyWith({int? retryCount}) => PendingScrobble(
        id: id,
        target: target,
        artist: artist,
        track: track,
        album: album,
        durationSec: durationSec,
        listenedAtUnix: listenedAtUnix,
        retryCount: retryCount ?? this.retryCount,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'target': target,
        'artist': artist,
        'track': track,
        'album': album,
        'durationSec': durationSec,
        'listenedAtUnix': listenedAtUnix,
        'retryCount': retryCount,
      };

  static PendingScrobble? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final target = raw['target'];
    final artist = raw['artist'];
    final track = raw['track'];
    final listenedAt = raw['listenedAtUnix'];
    if (id is! String ||
        target is! String ||
        artist is! String ||
        track is! String ||
        listenedAt is! num ||
        ScrobbleTarget.fromWire(target) == null) {
      return null;
    }
    return PendingScrobble(
      id: id,
      target: target,
      artist: artist,
      track: track,
      album: raw['album'] is String ? raw['album'] as String : '',
      durationSec: raw['durationSec'] is num
          ? (raw['durationSec'] as num).toInt()
          : 0,
      listenedAtUnix: listenedAt.toInt(),
      retryCount:
          raw['retryCount'] is num ? (raw['retryCount'] as num).toInt() : 0,
    );
  }
}

enum ScrobbleOutcome { success, transientFailure, permanentFailure }

typedef QueueFileResolver = Future<File?> Function();
typedef AsyncBool = Future<bool> Function();

class ScrobbleService {
  ScrobbleService({
    YouTubeSecureStorage? secureStorage,
    http.Client? httpClient,
    QueueFileResolver? queueFileResolver,
    this.isLastFmEnabled,
    this.isListenBrainzEnabled,
    DateTime Function()? clock,
    this.requestTimeout = const Duration(seconds: 15),
  })  : _storage = secureStorage ?? MethodChannelYouTubeSecureStorage(),
        _httpInjected = httpClient != null,
        _client = httpClient,
        _queueFileResolver = queueFileResolver ?? _defaultQueueFile,
        _clock = clock ?? DateTime.now;

  static const String lastFmEndpoint = 'https://ws.audioscrobbler.com/2.0/';
  static const String listenBrainzEndpoint =
      'https://api.listenbrainz.org/1/submit-listens';

  static const int minTrackDurationMs = 30000;
  static const int maxScrobbleThresholdMs = 240000;
  static const int maxQueueEntries = 500;
  static const int maxRetries = 50;

  final YouTubeSecureStorage _storage;
  final bool _httpInjected;
  http.Client? _client;
  final QueueFileResolver _queueFileResolver;
  final AsyncBool? isLastFmEnabled;
  final AsyncBool? isListenBrainzEnabled;
  final DateTime Function() _clock;
  final Duration requestTimeout;

  Timer? _autoFlushTimer;
  Future<void> _queueLock = Future<void>.value();
  bool _flushing = false;
  int _idCounter = 0;

  // ==================== Pure eligibility helpers ====================

  /// Continuous listening required before a scrobble: `min(50%, 4 minutes)`.
  static int computeScrobbleThresholdMs(int durationMs) {
    if (durationMs <= 0) return maxScrobbleThresholdMs;
    return math.min(durationMs ~/ 2, maxScrobbleThresholdMs);
  }

  static bool isEligibleForScrobble({
    required int durationMs,
    required int listenedMs,
  }) {
    if (durationMs < minTrackDurationMs) return false;
    return listenedMs >= computeScrobbleThresholdMs(durationMs);
  }

  /// Alias kept for readability at call sites.
  static bool shouldScrobble({
    required int durationMs,
    required int listenedMs,
  }) =>
      isEligibleForScrobble(durationMs: durationMs, listenedMs: listenedMs);

  /// Last.fm signature: md5 of sorted `k1v1k2v2...` (excluding `format` and
  /// `api_sig` itself) followed by the shared secret.
  static String computeLastFmSignature(
    Map<String, String> params,
    String apiSecret,
  ) {
    final keys = params.keys
        .where((k) => k != 'format' && k != 'api_sig' && k != 'callback')
        .toList()
      ..sort();
    final buf = StringBuffer();
    for (final k in keys) {
      buf
        ..write(k)
        ..write(params[k]);
    }
    buf.write(apiSecret);
    return md5.convert(utf8.encode(buf.toString())).toString();
  }

  // ==================== Credentials (SecureSessionStore only) ====================

  Future<ScrobbleCredentials> loadCredentials() async {
    Future<String> read(String k) async {
      try {
        return (await _storage.read(k)) ?? '';
      } catch (_) {
        return '';
      }
    }

    return ScrobbleCredentials(
      apiKey: await read(ScrobbleSecureKeys.lastFmApiKey),
      apiSecret: await read(ScrobbleSecureKeys.lastFmApiSecret),
      sessionKey: await read(ScrobbleSecureKeys.lastFmSessionKey),
      username: await read(ScrobbleSecureKeys.lastFmUsername),
      listenBrainzToken: await read(ScrobbleSecureKeys.listenBrainzToken),
    );
  }

  Future<void> _writeOrDelete(String key, String? value) async {
    final v = value?.trim() ?? '';
    if (v.isEmpty) {
      await _storage.delete(key);
    } else {
      await _storage.write(key, v);
    }
  }

  Future<void> saveLastFmCredentials({
    required String apiKey,
    required String apiSecret,
    required String sessionKey,
    String? username,
  }) async {
    await _writeOrDelete(ScrobbleSecureKeys.lastFmApiKey, apiKey);
    await _writeOrDelete(ScrobbleSecureKeys.lastFmApiSecret, apiSecret);
    await _writeOrDelete(ScrobbleSecureKeys.lastFmSessionKey, sessionKey);
    await _writeOrDelete(ScrobbleSecureKeys.lastFmUsername, username);
  }

  Future<void> saveListenBrainzToken(String token) =>
      _writeOrDelete(ScrobbleSecureKeys.listenBrainzToken, token);

  Future<void> clearLastFmCredentials() async {
    await _storage.delete(ScrobbleSecureKeys.lastFmApiKey);
    await _storage.delete(ScrobbleSecureKeys.lastFmApiSecret);
    await _storage.delete(ScrobbleSecureKeys.lastFmSessionKey);
    await _storage.delete(ScrobbleSecureKeys.lastFmUsername);
  }

  Future<void> clearListenBrainzToken() =>
      _storage.delete(ScrobbleSecureKeys.listenBrainzToken);

  // ==================== Public fail-safe hooks ====================

  bool get _networkAllowed =>
      _httpInjected || !Platform.environment.containsKey('FLUTTER_TEST');

  /// Now Playing. Never throws.
  Future<void> onTrackStarted(Song song) async {
    try {
      if (!_networkAllowed) return;
      final artist = song.artist.trim();
      final title = song.title.trim();
      if (artist.isEmpty || title.isEmpty) return;
      final creds = await loadCredentials();
      final album = song.album.trim();
      final durationSec = song.duration > 0 ? song.duration ~/ 1000 : 0;
      var anySuccess = false;

      if (await _targetActive(ScrobbleTarget.lastFm, creds)) {
        final r = await _sendLastFm(
          creds,
          method: 'track.updateNowPlaying',
          artist: artist,
          track: title,
          album: album,
          durationSec: durationSec,
        );
        anySuccess = anySuccess || r == ScrobbleOutcome.success;
      }
      if (await _targetActive(ScrobbleTarget.listenBrainz, creds)) {
        final r = await _sendListenBrainz(
          creds,
          listenType: 'playing_now',
          artist: artist,
          track: title,
          album: album,
        );
        anySuccess = anySuccess || r == ScrobbleOutcome.success;
      }
      if (anySuccess) unawaited(flushOfflineQueue());
    } catch (_) {}
  }

  /// Scrobble. Never throws; transient failures are queued on disk.
  Future<void> onTrackScrobbleEligible(
    Song song, {
    required DateTime listenedAt,
  }) async {
    try {
      if (!_networkAllowed) return;
      await submitScrobble(
        artist: song.artist,
        track: song.title,
        album: song.album,
        durationSec: song.duration > 0 ? song.duration ~/ 1000 : 0,
        listenedAtUnix: listenedAt.millisecondsSinceEpoch ~/ 1000,
      );
    } catch (_) {}
  }

  /// Submits a scrobble to every active target; queues transient failures.
  Future<void> submitScrobble({
    required String artist,
    required String track,
    String? album,
    int durationSec = 0,
    required int listenedAtUnix,
  }) async {
    try {
      final a = artist.trim();
      final t = track.trim();
      if (a.isEmpty || t.isEmpty) return;
      final alb = album?.trim() ?? '';
      final creds = await loadCredentials();
      var anySuccess = false;

      for (final target in ScrobbleTarget.values) {
        if (!await _targetActive(target, creds)) continue;
        final outcome = target == ScrobbleTarget.lastFm
            ? await _sendLastFm(
                creds,
                method: 'track.scrobble',
                artist: a,
                track: t,
                album: alb,
                durationSec: durationSec,
                timestamp: listenedAtUnix,
              )
            : await _sendListenBrainz(
                creds,
                listenType: 'single',
                artist: a,
                track: t,
                album: alb,
                listenedAtUnix: listenedAtUnix,
              );
        if (outcome == ScrobbleOutcome.success) {
          anySuccess = true;
        } else if (outcome == ScrobbleOutcome.transientFailure) {
          await _enqueue(
            PendingScrobble(
              id: _newId(),
              target: target.wireName,
              artist: a,
              track: t,
              album: alb,
              durationSec: durationSec,
              listenedAtUnix: listenedAtUnix,
            ),
          );
        }
      }
      if (anySuccess) unawaited(flushOfflineQueue());
    } catch (_) {}
  }

  Future<bool> _targetActive(
    ScrobbleTarget target,
    ScrobbleCredentials creds,
  ) async {
    try {
      if (target == ScrobbleTarget.lastFm) {
        if (!creds.hasLastFm) return false;
        final gate = isLastFmEnabled;
        return gate == null ? true : await gate();
      }
      if (!creds.hasListenBrainz) return false;
      final gate = isListenBrainzEnabled;
      return gate == null ? true : await gate();
    } catch (_) {
      return false;
    }
  }

  String _newId() =>
      '${_clock().microsecondsSinceEpoch}-${_idCounter++}';

  // ==================== HTTP ====================

  http.Client get _http => _client ??= http.Client();

  ScrobbleOutcome _classifyStatus(int status) {
    if (status >= 200 && status < 300) return ScrobbleOutcome.success;
    if (status == 429 || status >= 500) return ScrobbleOutcome.transientFailure;
    return ScrobbleOutcome.permanentFailure;
  }

  Future<ScrobbleOutcome> _sendLastFm(
    ScrobbleCredentials creds, {
    required String method,
    required String artist,
    required String track,
    String album = '',
    int durationSec = 0,
    int? timestamp,
  }) async {
    final params = <String, String>{
      'method': method,
      'artist': artist,
      'track': track,
      if (timestamp != null) 'timestamp': timestamp.toString(),
      if (album.isNotEmpty) 'album': album,
      if (durationSec > 0) 'duration': durationSec.toString(),
      'api_key': creds.apiKey,
      'sk': creds.sessionKey,
    };
    params['api_sig'] = computeLastFmSignature(params, creds.apiSecret);
    params['format'] = 'json';
    try {
      final response = await _http
          .post(Uri.parse(lastFmEndpoint), body: params)
          .timeout(requestTimeout);
      var outcome = _classifyStatus(response.statusCode);
      // Last.fm may answer {"error": N, "message": ...} (sometimes HTTP 200).
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] != null) {
          final code = decoded['error'] is num
              ? (decoded['error'] as num).toInt()
              : -1;
          outcome = const {11, 16, 29}.contains(code)
              ? ScrobbleOutcome.transientFailure
              : ScrobbleOutcome.permanentFailure;
        }
      } catch (_) {}
      return outcome;
    } on TimeoutException {
      return ScrobbleOutcome.transientFailure;
    } on SocketException {
      return ScrobbleOutcome.transientFailure;
    } on http.ClientException {
      return ScrobbleOutcome.transientFailure;
    } on HandshakeException {
      return ScrobbleOutcome.transientFailure;
    } catch (_) {
      return ScrobbleOutcome.transientFailure;
    }
  }

  Future<ScrobbleOutcome> _sendListenBrainz(
    ScrobbleCredentials creds, {
    required String listenType,
    required String artist,
    required String track,
    String album = '',
    int? listenedAtUnix,
  }) async {
    final body = <String, dynamic>{
      'listen_type': listenType,
      'payload': [
        {
          if (listenType == 'single' && listenedAtUnix != null)
            'listened_at': listenedAtUnix,
          'track_metadata': {
            'artist_name': artist,
            'track_name': track,
            if (album.isNotEmpty) 'release_name': album,
          },
        },
      ],
    };
    try {
      final response = await _http
          .post(
            Uri.parse(listenBrainzEndpoint),
            headers: {
              'Authorization': 'Token ${creds.listenBrainzToken}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(requestTimeout);
      return _classifyStatus(response.statusCode);
    } on TimeoutException {
      return ScrobbleOutcome.transientFailure;
    } on SocketException {
      return ScrobbleOutcome.transientFailure;
    } on http.ClientException {
      return ScrobbleOutcome.transientFailure;
    } catch (_) {
      return ScrobbleOutcome.transientFailure;
    }
  }

  // ==================== Offline queue ====================

  static Future<File?> _defaultQueueFile() async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}scrobble_queue.json');
  }

  Future<T> _withLock<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _queueLock;
    _queueLock = completer.future.then<void>((_) {}, onError: (_) {});
    previous.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<File?> _resolveQueueFile() async {
    try {
      return await _queueFileResolver();
    } catch (_) {
      return null;
    }
  }

  Future<List<PendingScrobble>> _readQueue(File file) async {
    try {
      if (!await file.exists()) return <PendingScrobble>[];
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return <PendingScrobble>[];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <PendingScrobble>[];
      return decoded
          .map(PendingScrobble.tryFromJson)
          .whereType<PendingScrobble>()
          .toList();
    } catch (_) {
      return <PendingScrobble>[];
    }
  }

  Future<void> _writeQueue(File file, List<PendingScrobble> items) async {
    final capped = items.length > maxQueueEntries
        ? items.sublist(items.length - maxQueueEntries)
        : items;
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(
      jsonEncode(capped.map((e) => e.toJson()).toList()),
      flush: true,
    );
    await tmp.rename(file.path);
  }

  Future<void> _enqueue(PendingScrobble item) async {
    try {
      await _withLock(() async {
        final file = await _resolveQueueFile();
        if (file == null) return;
        final items = await _readQueue(file);
        items.add(item);
        await _writeQueue(file, items);
      });
    } catch (_) {}
  }

  Future<List<PendingScrobble>> pendingScrobbles() async {
    try {
      return await _withLock(() async {
        final file = await _resolveQueueFile();
        if (file == null) return <PendingScrobble>[];
        return _readQueue(file);
      });
    } catch (_) {
      return <PendingScrobble>[];
    }
  }

  Future<int> pendingCount() async => (await pendingScrobbles()).length;

  /// Replays queued scrobbles. Returns the number successfully submitted.
  Future<int> flushOfflineQueue() async {
    if (_flushing || !_networkAllowed) return 0;
    _flushing = true;
    try {
      final snapshot = await pendingScrobbles();
      if (snapshot.isEmpty) return 0;
      final creds = await loadCredentials();

      final removeIds = <String>{};
      final retryBumps = <String, int>{};
      var succeeded = 0;
      var stopTargets = <String>{};

      for (final item in snapshot) {
        final target = ScrobbleTarget.fromWire(item.target);
        if (target == null) {
          removeIds.add(item.id);
          continue;
        }
        // Skip (keep) entries for disabled / unconfigured targets, or targets
        // that just failed transiently in this pass (likely still offline).
        if (stopTargets.contains(item.target)) continue;
        if (!await _targetActive(target, creds)) continue;

        final outcome = target == ScrobbleTarget.lastFm
            ? await _sendLastFm(
                creds,
                method: 'track.scrobble',
                artist: item.artist,
                track: item.track,
                album: item.album,
                durationSec: item.durationSec,
                timestamp: item.listenedAtUnix,
              )
            : await _sendListenBrainz(
                creds,
                listenType: 'single',
                artist: item.artist,
                track: item.track,
                album: item.album,
                listenedAtUnix: item.listenedAtUnix,
              );
        switch (outcome) {
          case ScrobbleOutcome.success:
            removeIds.add(item.id);
            succeeded++;
          case ScrobbleOutcome.permanentFailure:
            removeIds.add(item.id);
          case ScrobbleOutcome.transientFailure:
            retryBumps[item.id] = item.retryCount + 1;
            stopTargets = {...stopTargets, item.target};
        }
      }

      await _withLock(() async {
        final file = await _resolveQueueFile();
        if (file == null) return;
        final current = await _readQueue(file);
        final next = <PendingScrobble>[];
        for (final e in current) {
          if (removeIds.contains(e.id)) continue;
          final bump = retryBumps[e.id];
          if (bump != null) {
            if (bump >= maxRetries) continue; // give up
            next.add(e.copyWith(retryCount: bump));
          } else {
            next.add(e);
          }
        }
        await _writeQueue(file, next);
      });
      return succeeded;
    } catch (_) {
      return 0;
    } finally {
      _flushing = false;
    }
  }

  Future<void> clearQueue() async {
    try {
      await _withLock(() async {
        final file = await _resolveQueueFile();
        if (file == null) return;
        await _writeQueue(file, const []);
      });
    } catch (_) {}
  }

  /// Periodically retries the offline queue (stand-in for a connectivity
  /// listener; no connectivity plugin is available per ADR-002).
  void startAutoFlush({Duration interval = const Duration(minutes: 5)}) {
    _autoFlushTimer?.cancel();
    if (!_networkAllowed) return;
    _autoFlushTimer = Timer.periodic(interval, (_) {
      unawaited(flushOfflineQueue());
    });
    unawaited(flushOfflineQueue());
  }

  void dispose() {
    _autoFlushTimer?.cancel();
    _autoFlushTimer = null;
    if (!_httpInjected) _client?.close();
  }

  // Exposed for tests that want an in-memory store.
  static YouTubeSecureStorage newInMemoryStorage() =>
      InMemoryYouTubeSecureStorage();
}
