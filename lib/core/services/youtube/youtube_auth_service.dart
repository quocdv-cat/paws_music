import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class YouTubeAccountSession {
  const YouTubeAccountSession({
    required this.cookie,
    this.visitorData = '',
    this.dataSyncId = '',
    this.pageId,
    this.authUser = '0',
    this.accountName,
    this.accountHandle,
    this.avatarUrl,
    this.signedInAt,
  });

  final String cookie;
  final String visitorData;
  final String dataSyncId;
  final String? pageId;
  final String authUser;
  final String? accountName;
  final String? accountHandle;
  final String? avatarUrl;
  final DateTime? signedInAt;

  bool get isValid => YouTubeAuthService.extractSapisid(cookie) != null;

  /// Merges valid `Set-Cookie` headers for `youtube.com` into this session.
  ///
  /// Returns a new [YouTubeAccountSession] if at least one cookie changed or
  /// was added, or `null` if no cookies changed. Existing cookies are never
  /// deleted by expired/empty `Set-Cookie` directives.
  YouTubeAccountSession? mergeSetCookies(
    Iterable<String> setCookieHeaders, {
    DateTime? now,
  }) =>
      YouTubeAuthService.mergeSetCookies(this, setCookieHeaders, now: now);

  YouTubeAccountSession copyWith({
    String? cookie,
    String? visitorData,
    String? dataSyncId,
    String? pageId,
    String? authUser,
    String? accountName,
    String? accountHandle,
    String? avatarUrl,
    DateTime? signedInAt,
  }) {
    return YouTubeAccountSession(
      cookie: cookie ?? this.cookie,
      visitorData: visitorData ?? this.visitorData,
      dataSyncId: dataSyncId ?? this.dataSyncId,
      pageId: pageId ?? this.pageId,
      authUser: authUser ?? this.authUser,
      accountName: accountName ?? this.accountName,
      accountHandle: accountHandle ?? this.accountHandle,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      signedInAt: signedInAt ?? this.signedInAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'cookie': cookie,
      'visitorData': visitorData,
      'dataSyncId': dataSyncId,
      if (pageId != null && pageId!.trim().isNotEmpty) 'pageId': pageId!.trim(),
      'authUser': authUser,
      'accountName': accountName,
      'accountHandle': accountHandle,
      'avatarUrl': avatarUrl,
      'signedInAt': signedInAt?.toIso8601String(),
    };
  }

  factory YouTubeAccountSession.fromJson(Map<String, dynamic> json) {
    final signedInAtRaw = json['signedInAt'] as String?;
    final rawAuthUser = (json['authUser'] as String?)?.trim();
    final rawPageId = (json['pageId'] as String?)?.trim();
    return YouTubeAccountSession(
      cookie: json['cookie'] as String? ?? '',
      visitorData: json['visitorData'] as String? ?? '',
      dataSyncId: json['dataSyncId'] as String? ?? '',
      pageId: (rawPageId != null && rawPageId.isNotEmpty) ? rawPageId : null,
      authUser:
          (rawAuthUser != null && rawAuthUser.isNotEmpty) ? rawAuthUser : '0',
      accountName: json['accountName'] as String?,
      accountHandle: json['accountHandle'] as String?,
      avatarUrl: json['avatarUrl'] as String?,
      signedInAt:
          signedInAtRaw != null ? DateTime.tryParse(signedInAtRaw) : null,
    );
  }
}

abstract class YouTubeAuthBridge {
  Future<Map<String, String>?> startWebViewLogin();
  Future<void> clearCookies();
}

abstract class YouTubeSecureStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class InMemoryYouTubeSecureStorage implements YouTubeSecureStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }
}

class MethodChannelYouTubeSecureStorage implements YouTubeSecureStorage {
  static const MethodChannel _channel =
      MethodChannel('com.example.paws_music/secure_storage');

  final Map<String, String> _testFallbackStore = {};

  bool get _isFlutterTest => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Future<String?> read(String key) async {
    try {
      return await _channel.invokeMethod<String>('read', {'key': key});
    } on MissingPluginException {
      if (_isFlutterTest) {
        return _testFallbackStore[key];
      }
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _channel.invokeMethod<bool>('write', {
        'key': key,
        'value': value,
      });
    } on MissingPluginException {
      if (_isFlutterTest) {
        _testFallbackStore[key] = value;
        return;
      }
      throw UnsupportedError(
        'Encrypted YouTube session storage is only available on Android.',
      );
    }
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _channel.invokeMethod<bool>('delete', {'key': key});
    } on MissingPluginException {
      if (_isFlutterTest) {
        _testFallbackStore.remove(key);
      }
    }
  }
}

class MethodChannelYouTubeAuthBridge implements YouTubeAuthBridge {
  static const MethodChannel _channel =
      MethodChannel('com.example.paws_music/ytm_auth');

  @override
  Future<Map<String, String>?> startWebViewLogin() async {
    try {
      final raw =
          await _channel.invokeMapMethod<String, dynamic>('startYouTubeLogin');
      if (raw == null) return null;
      return raw.map(
        (key, value) => MapEntry(key, value?.toString() ?? ''),
      );
    } on MissingPluginException {
      throw UnsupportedError(
        'In-app Google login is only available on Android. You can import a YouTube Music cookie instead.',
      );
    }
  }

  @override
  Future<void> clearCookies() async {
    try {
      await _channel.invokeMethod<bool>('clearYouTubeCookies');
    } on MissingPluginException {
      // Ignore on non-Android platforms / unit tests
    }
  }
}

class YouTubeAuthService {
  YouTubeAuthService({
    YouTubeAuthBridge? bridge,
    YouTubeSecureStorage? secureStorage,
  })  : _bridge = bridge ?? MethodChannelYouTubeAuthBridge(),
        _secureStorage = secureStorage ?? MethodChannelYouTubeSecureStorage();

  static const String ytmOrigin = 'https://music.youtube.com';
  static const String _sessionPrefsKey = 'ytm_account_session_v1';
  static const String _savedQueuePrefsKey = 'player_saved_queue';
  static const String _savedIndexPrefsKey = 'player_saved_index';
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  final YouTubeAuthBridge _bridge;
  final YouTubeSecureStorage _secureStorage;

  static final RegExp _cookieNamePattern =
      RegExp(r"^[A-Za-z0-9!#$%&'*+\-.^_`|~]+$");
  static final RegExp _rfcDatePattern = RegExp(
    r'^(?:[A-Za-z]{3,9},\s*)?(\d{1,2})[-\s]([A-Za-z]{3})[-\s](\d{2,4})\s+(\d{2}):(\d{2}):(\d{2})\s*(?:GMT|UTC)$',
    caseSensitive: false,
  );
  static const Map<String, int> _monthMap = {
    'jan': 1,
    'feb': 2,
    'mar': 3,
    'apr': 4,
    'may': 5,
    'jun': 6,
    'jul': 7,
    'aug': 8,
    'sep': 9,
    'oct': 10,
    'nov': 11,
    'dec': 12,
  };

  /// Parses a `Cookie` header into an ordered map of `name -> value`.
  static Map<String, String> parseCookieMap(String cookie) {
    final map = <String, String>{};
    if (cookie.trim().isEmpty) return map;
    for (final part in cookie.split(';')) {
      final eqIndex = part.indexOf('=');
      if (eqIndex <= 0) continue;
      final name = part.substring(0, eqIndex).trim();
      final value = part.substring(eqIndex + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) {
        map[name] = value;
      }
    }
    return map;
  }

  /// Extracts SAPISID (or fallback __Secure-3PAPISID / __Secure-1PAPISID) from a Cookie header string.
  static String? extractSapisid(String cookie) {
    if (cookie.trim().isEmpty) return null;
    final map = parseCookieMap(cookie);
    return map['SAPISID'] ??
        map['__Secure-3PAPISID'] ??
        map['__Secure-1PAPISID'];
  }

  /// Computes a Google SAPISID-family authorization token (`SAPISIDHASH`,
  /// `SAPISID1PHASH`, or `SAPISID3PHASH`).
  static String buildSapisidHash(
    String sapisid, {
    int? timestampSeconds,
    String origin = ytmOrigin,
    String scheme = 'SAPISIDHASH',
  }) {
    final ts =
        timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final payload = '$ts $sapisid $origin';
    final digest = sha1.convert(utf8.encode(payload)).toString();
    return '$scheme ${ts}_$digest';
  }

  /// Builds the multi-scheme `Authorization` header value:
  /// 1) `SAPISIDHASH` (from `SAPISID`, fallback `__Secure-3PAPISID` / `__Secure-1PAPISID`) — ALWAYS FIRST.
  /// 2) `SAPISID1PHASH` (from `__Secure-1PAPISID`, if present).
  /// 3) `SAPISID3PHASH` (from `__Secure-3PAPISID`, if present).
  static String buildAuthorizationHeader(
    String cookie, {
    int? timestampSeconds,
    String origin = ytmOrigin,
  }) {
    final map = parseCookieMap(cookie);
    final primary = map['SAPISID'] ??
        map['__Secure-3PAPISID'] ??
        map['__Secure-1PAPISID'];
    if (primary == null || primary.isEmpty) {
      throw StateError(
        'YouTube Music session is missing required SAPISID cookie.',
      );
    }

    final normalizedOrigin = origin.endsWith('/')
        ? origin.substring(0, origin.length - 1)
        : origin;
    final ts =
        timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);

    final tokens = <String>[
      buildSapisidHash(
        primary,
        timestampSeconds: ts,
        origin: normalizedOrigin,
        scheme: 'SAPISIDHASH',
      ),
    ];

    final sapisid1p = map['__Secure-1PAPISID'];
    if (sapisid1p != null && sapisid1p.isNotEmpty) {
      tokens.add(
        buildSapisidHash(
          sapisid1p,
          timestampSeconds: ts,
          origin: normalizedOrigin,
          scheme: 'SAPISID1PHASH',
        ),
      );
    }

    final sapisid3p = map['__Secure-3PAPISID'];
    if (sapisid3p != null && sapisid3p.isNotEmpty) {
      tokens.add(
        buildSapisidHash(
          sapisid3p,
          timestampSeconds: ts,
          origin: normalizedOrigin,
          scheme: 'SAPISID3PHASH',
        ),
      );
    }

    return tokens.join(' ');
  }

  /// Resolves `X-Goog-PageId` strictly for Brand Channels or explicit `pageId`.
  ///
  /// Personal accounts have `dataSyncId` ending with `||` (empty right side)
  /// and MUST NOT send `X-Goog-PageId`.
  static String? resolvePageId(YouTubeAccountSession session) {
    final explicit = session.pageId?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      return explicit;
    }
    final syncId = session.dataSyncId.trim();
    if (syncId.isEmpty) return null;
    final sepIdx = syncId.indexOf('||');
    if (sepIdx <= 0) return null;
    final left = syncId.substring(0, sepIdx).trim();
    final right = syncId.substring(sepIdx + 2).trim();
    if (left.isEmpty || right.isEmpty) return null;
    return left;
  }

  /// Splits `package:http`'s comma-joined `set-cookie` header safely without
  /// splitting commas inside `Expires=Thu, 28-Oct-2027 00:00:00 GMT` or quotes.
  static List<String> splitSetCookieHeader(String? rawHeader) {
    if (rawHeader == null || rawHeader.trim().isEmpty) return const [];
    final result = <String>[];
    var start = 0;
    var inQuotes = false;

    for (var i = 0; i < rawHeader.length; i++) {
      final ch = rawHeader[i];
      if (ch == '"' && (i == 0 || rawHeader[i - 1] != r'\')) {
        inQuotes = !inQuotes;
        continue;
      }
      if (ch == ',' && !inQuotes && _startsNewSetCookieAt(rawHeader, i + 1)) {
        final part = rawHeader.substring(start, i).trim();
        if (part.isNotEmpty) result.add(part);
        start = i + 1;
      }
    }
    final tail = rawHeader.substring(start).trim();
    if (tail.isNotEmpty) result.add(tail);
    return result;
  }

  static bool _startsNewSetCookieAt(String header, int index) {
    var i = index;
    while (i < header.length && (header[i] == ' ' || header[i] == '\t')) {
      i++;
    }
    if (i >= header.length) return false;
    var end = i;
    while (end < header.length && header[end] != ';' && header[end] != ',') {
      end++;
    }
    final firstSegment = header.substring(i, end);
    final eq = firstSegment.indexOf('=');
    if (eq <= 0) return false;
    final candidateName = firstSegment.substring(0, eq).trim();
    return _cookieNamePattern.hasMatch(candidateName);
  }

  static bool _isAllowedCookieDomain(String? rawDomain) {
    if (rawDomain == null || rawDomain.trim().isEmpty) {
      return true;
    }
    final lower = rawDomain.trim().toLowerCase();
    return lower == 'youtube.com' ||
        lower == '.youtube.com' ||
        lower == 'music.youtube.com' ||
        lower == '.music.youtube.com';
  }

  static DateTime? _parseCookieExpires(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final match = _rfcDatePattern.firstMatch(trimmed);
    if (match != null) {
      final day = int.tryParse(match.group(1)!);
      final month = _monthMap[match.group(2)!.toLowerCase()];
      var year = int.tryParse(match.group(3)!);
      final hour = int.tryParse(match.group(4)!);
      final minute = int.tryParse(match.group(5)!);
      final second = int.tryParse(match.group(6)!);
      if (day != null &&
          month != null &&
          year != null &&
          hour != null &&
          minute != null &&
          second != null) {
        if (year < 100) {
          year += year >= 70 ? 1900 : 2000;
        }
        return DateTime.utc(year, month, day, hour, minute, second);
      }
    }
    try {
      return HttpDate.parse(trimmed).toUtc();
    } catch (_) {
      return null;
    }
  }

  /// Merges valid `Set-Cookie` directives into [session].
  ///
  /// Accepts either individual `Set-Cookie` strings or comma-joined `set-cookie`
  /// headers from `package:http`. Only merges cookies for `youtube.com` /
  /// `.youtube.com` (or no explicit domain). Ignores empty values, `Max-Age <= 0`,
  /// and past `Expires` without ever deleting existing cookies from the jar.
  ///
  /// Returns an updated [YouTubeAccountSession] if any cookie changed, else `null`.
  static YouTubeAccountSession? mergeSetCookies(
    YouTubeAccountSession session,
    Iterable<String> setCookieHeaders, {
    DateTime? now,
  }) {
    final effectiveNow = (now ?? DateTime.now()).toUtc();
    final jar = parseCookieMap(session.cookie);
    var changed = false;

    for (final rawEntry in setCookieHeaders) {
      for (final header in splitSetCookieHeader(rawEntry)) {
        final parts = header.split(';');
        if (parts.isEmpty) continue;
        final pair = parts.first;
        final eq = pair.indexOf('=');
        if (eq <= 0) continue;

        final name = pair.substring(0, eq).trim();
        final value = pair.substring(eq + 1).trim();
        if (name.isEmpty || value.isEmpty || value == '""') continue;

        String? domain;
        int? maxAge;
        DateTime? expiresAt;
        var invalidDirective = false;

        for (var i = 1; i < parts.length; i++) {
          final attr = parts[i].trim();
          if (attr.isEmpty) continue;
          final attrEq = attr.indexOf('=');
          if (attrEq <= 0) continue;
          final attrName = attr.substring(0, attrEq).trim().toLowerCase();
          final attrVal = attr.substring(attrEq + 1).trim();

          if (attrName == 'domain') {
            domain = attrVal;
          } else if (attrName == 'max-age') {
            final parsedAge = int.tryParse(attrVal);
            if (parsedAge != null) {
              maxAge = parsedAge;
            }
          } else if (attrName == 'expires') {
            expiresAt = _parseCookieExpires(attrVal);
          }
        }

        if (!_isAllowedCookieDomain(domain)) {
          invalidDirective = true;
        } else if (maxAge != null) {
          if (maxAge <= 0) invalidDirective = true;
        } else if (expiresAt != null && !expiresAt.isAfter(effectiveNow)) {
          invalidDirective = true;
        }

        if (invalidDirective) continue;

        if (jar[name] != value) {
          jar[name] = value;
          changed = true;
        }
      }
    }

    if (!changed) return null;
    final serialized =
        jar.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
    return session.copyWith(cookie: serialized);
  }

  /// Extracts `set-cookie` (case-insensitively) from HTTP response headers and
  /// merges valid updates into [session]. Returns `null` if unchanged.
  static YouTubeAccountSession? mergeResponseSetCookies(
    YouTubeAccountSession session,
    Map<String, String> responseHeaders, {
    DateTime? now,
  }) {
    String? rawSetCookie;
    for (final entry in responseHeaders.entries) {
      if (entry.key.toLowerCase() == 'set-cookie') {
        rawSetCookie = entry.value;
        break;
      }
    }
    if (rawSetCookie == null || rawSetCookie.trim().isEmpty) return null;
    return mergeSetCookies(session, [rawSetCookie], now: now);
  }

  /// Builds authenticated headers for YouTube Music / YouTube InnerTube requests.
  static Map<String, String> buildAuthHeaders(
    YouTubeAccountSession session, {
    int? timestampSeconds,
    String origin = ytmOrigin,
  }) {
    final normalizedOrigin = origin.endsWith('/')
        ? origin.substring(0, origin.length - 1)
        : origin;

    final effectiveAuthUser =
        session.authUser.trim().isNotEmpty ? session.authUser.trim() : '0';

    final headers = <String, String>{
      'Authorization': buildAuthorizationHeader(
        session.cookie,
        timestampSeconds: timestampSeconds,
        origin: normalizedOrigin,
      ),
      'Cookie': session.cookie,
      'Origin': normalizedOrigin,
      'Referer': '$normalizedOrigin/',
      'X-Origin': normalizedOrigin,
      'X-Goog-AuthUser': effectiveAuthUser,
      'Content-Type': 'application/json',
      'User-Agent': _defaultUserAgent,
    };

    if (session.visitorData.trim().isNotEmpty) {
      headers['X-Goog-Visitor-Id'] = session.visitorData.trim();
    }

    final pageId = resolvePageId(session);
    if (pageId != null) {
      headers['X-Goog-PageId'] = pageId;
    }

    return headers;
  }

  YouTubeAccountSession? _parseValidSession(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final session = YouTubeAccountSession.fromJson(decoded);
      if (!session.isValid) return null;
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<YouTubeAccountSession?> loadSession() async {
    final secureRaw = await _secureStorage.read(_sessionPrefsKey);
    if (secureRaw != null && secureRaw.isNotEmpty) {
      final session = _parseValidSession(secureRaw);
      if (session == null) {
        await clearSession();
        return null;
      }
      await _deleteLegacyPrefsKey();
      return session;
    }

    // One-time migration from legacy plaintext SharedPreferences
    final prefs = await SharedPreferences.getInstance();
    final legacyRaw = prefs.getString(_sessionPrefsKey);
    if (legacyRaw == null || legacyRaw.isEmpty) return null;

    await prefs.remove(_sessionPrefsKey);

    final migratedSession = _parseValidSession(legacyRaw);
    if (migratedSession == null) {
      await clearSession();
      return null;
    }

    await _secureStorage.write(
      _sessionPrefsKey,
      jsonEncode(migratedSession.toJson()),
    );
    return migratedSession;
  }

  Future<void> saveSession(YouTubeAccountSession session) async {
    await _secureStorage.write(
      _sessionPrefsKey,
      jsonEncode(session.toJson()),
    );
    await _deleteLegacyPrefsKey();
  }

  Future<void> clearSession() async {
    await _secureStorage.delete(_sessionPrefsKey);
    await _deleteLegacyPrefsKey();
  }

  Future<void> _deleteLegacyPrefsKey() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(_sessionPrefsKey)) {
        await prefs.remove(_sessionPrefsKey);
      }
    } catch (_) {
      // Ignore SharedPreferences cleanup failures
    }
  }

  static const _savedPositionPrefsKey = 'player_saved_position_ms';

  static bool _isYtmSongIdOrPath(String? id, String? filePath) {
    if (filePath != null && filePath.startsWith('ytm://')) return true;
    if (id != null && id.startsWith('ytm_')) return true;
    return false;
  }

  Future<void> _clearSavedYtmQueue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_savedQueuePrefsKey);
      if (raw == null || raw.isEmpty) return;

      final savedIdx = prefs.getInt(_savedIndexPrefsKey) ?? 0;
      final decoded = jsonDecode(raw);

      if (decoded is List) {
        final kept = <dynamic>[];
        var newIndex = 0;
        var currentWasYtm = false;
        for (var i = 0; i < decoded.length; i++) {
          final item = decoded[i];
          final id = item is Map ? item['id'] as String? : null;
          final path = item is Map ? item['filePath'] as String? : null;
          final isYtm = _isYtmSongIdOrPath(id, path);
          if (i == savedIdx && isYtm) {
            currentWasYtm = true;
          }
          if (!isYtm) {
            if (i < savedIdx) newIndex++;
            kept.add(item);
          }
        }
        if (kept.length == decoded.length) return;
        if (kept.isEmpty) {
          await prefs.remove(_savedQueuePrefsKey);
          await prefs.remove(_savedIndexPrefsKey);
          await prefs.remove(_savedPositionPrefsKey);
          return;
        }
        await prefs.setString(_savedQueuePrefsKey, jsonEncode(kept));
        await prefs.setInt(
          _savedIndexPrefsKey,
          newIndex.clamp(0, kept.length - 1),
        );
        if (currentWasYtm) {
          await prefs.remove(_savedPositionPrefsKey);
        }
        return;
      }

      if (decoded is Map<String, dynamic>) {
        final songIds = (decoded['songIds'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        if (songIds.isEmpty) return;
        final rawInline =
            decoded['inlineSongs'] as Map<String, dynamic>? ?? const {};
        final keptIds = <String>[];
        final keptInline = <String, dynamic>{};
        var newIndex = 0;
        var currentWasYtm = false;
        for (var i = 0; i < songIds.length; i++) {
          final id = songIds[i];
          final inlineEntry = rawInline[id];
          final filePath =
              inlineEntry is Map ? inlineEntry['filePath'] as String? : null;
          final isYtm = _isYtmSongIdOrPath(id, filePath);
          if (i == savedIdx && isYtm) {
            currentWasYtm = true;
          }
          if (!isYtm) {
            if (i < savedIdx) newIndex++;
            keptIds.add(id);
            if (inlineEntry != null) {
              keptInline[id] = inlineEntry;
            }
          }
        }
        if (keptIds.length == songIds.length) return;
        if (keptIds.isEmpty) {
          await prefs.remove(_savedQueuePrefsKey);
          await prefs.remove(_savedIndexPrefsKey);
          await prefs.remove(_savedPositionPrefsKey);
          return;
        }
        final updatedPayload = <String, dynamic>{
          ...decoded,
          'songIds': keptIds,
          if (keptInline.isNotEmpty) 'inlineSongs': keptInline,
        };
        if (keptInline.isEmpty) {
          updatedPayload.remove('inlineSongs');
        }
        await prefs.setString(_savedQueuePrefsKey, jsonEncode(updatedPayload));
        await prefs.setInt(
          _savedIndexPrefsKey,
          newIndex.clamp(0, keptIds.length - 1),
        );
        if (currentWasYtm) {
          await prefs.remove(_savedPositionPrefsKey);
        }
      }
    } catch (_) {
      // Best-effort cleanup
    }
  }

  Future<YouTubeAccountSession?> signInWithWebView() async {
    final result = await _bridge.startWebViewLogin();
    if (result == null) return null;

    final cookie = result['cookie']?.trim() ?? '';
    if (extractSapisid(cookie) == null) {
      throw const FormatException(
        'Login completed without a valid SAPISID cookie. Please try signing in again.',
      );
    }

    final rawAuthUser = result['authUser']?.trim();
    final session = YouTubeAccountSession(
      cookie: cookie,
      visitorData: result['visitorData']?.trim() ?? '',
      dataSyncId: result['dataSyncId']?.trim() ?? '',
      authUser:
          (rawAuthUser != null && rawAuthUser.isNotEmpty) ? rawAuthUser : '0',
      signedInAt: DateTime.now(),
    );
    await saveSession(session);
    return session;
  }

  Future<YouTubeAccountSession> signInWithCookie(
    String rawCookie, {
    String visitorData = '',
    String dataSyncId = '',
    String? pageId,
    String authUser = '0',
  }) async {
    final trimmed = rawCookie.trim();
    if (trimmed.contains('\r') || trimmed.contains('\n')) {
      throw const FormatException('Cookie must not contain newline characters.');
    }
    if (extractSapisid(trimmed) == null) {
      throw const FormatException(
        'Cookie must include SAPISID, __Secure-3PAPISID, or __Secure-1PAPISID from music.youtube.com.',
      );
    }

    final cleanAuthUser = authUser.trim();
    final cleanPageId = pageId?.trim();
    final session = YouTubeAccountSession(
      cookie: trimmed,
      visitorData: visitorData.trim(),
      dataSyncId: dataSyncId.trim(),
      pageId:
          (cleanPageId != null && cleanPageId.isNotEmpty) ? cleanPageId : null,
      authUser: cleanAuthUser.isNotEmpty ? cleanAuthUser : '0',
      signedInAt: DateTime.now(),
    );
    await saveSession(session);
    return session;
  }

  Future<void> signOut() async {
    await clearSession();
    await _bridge.clearCookies();
    await _clearSavedYtmQueue();
  }
}
