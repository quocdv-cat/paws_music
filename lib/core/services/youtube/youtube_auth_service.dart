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
    this.authUser = '0',
    this.accountName,
    this.accountHandle,
    this.avatarUrl,
    this.signedInAt,
  });

  final String cookie;
  final String visitorData;
  final String dataSyncId;
  final String authUser;
  final String? accountName;
  final String? accountHandle;
  final String? avatarUrl;
  final DateTime? signedInAt;

  bool get isValid => YouTubeAuthService.extractSapisid(cookie) != null;

  YouTubeAccountSession copyWith({
    String? cookie,
    String? visitorData,
    String? dataSyncId,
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
    return YouTubeAccountSession(
      cookie: json['cookie'] as String? ?? '',
      visitorData: json['visitorData'] as String? ?? '',
      dataSyncId: json['dataSyncId'] as String? ?? '',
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

  /// Extracts SAPISID (or fallback __Secure-3PAPISID / __Secure-1PAPISID) from a Cookie header string.
  static String? extractSapisid(String cookie) {
    if (cookie.trim().isEmpty) return null;

    final map = <String, String>{};
    for (final part in cookie.split(';')) {
      final eqIndex = part.indexOf('=');
      if (eqIndex <= 0) continue;
      final name = part.substring(0, eqIndex).trim();
      final value = part.substring(eqIndex + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) {
        map[name] = value;
      }
    }

    return map['SAPISID'] ??
        map['__Secure-3PAPISID'] ??
        map['__Secure-1PAPISID'];
  }

  /// Computes Google's SAPISIDHASH authorization header value.
  static String buildSapisidHash(
    String sapisid, {
    int? timestampSeconds,
    String origin = ytmOrigin,
  }) {
    final ts =
        timestampSeconds ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final payload = '$ts $sapisid $origin';
    final digest = sha1.convert(utf8.encode(payload)).toString();
    return 'SAPISIDHASH ${ts}_$digest';
  }

  /// Builds authenticated headers for YouTube Music / YouTube InnerTube requests.
  static Map<String, String> buildAuthHeaders(
    YouTubeAccountSession session, {
    int? timestampSeconds,
    String origin = ytmOrigin,
  }) {
    final sapisid = extractSapisid(session.cookie);
    if (sapisid == null || sapisid.isEmpty) {
      throw StateError(
        'YouTube Music session is missing required SAPISID cookie.',
      );
    }

    final normalizedOrigin = origin.endsWith('/')
        ? origin.substring(0, origin.length - 1)
        : origin;

    final effectiveAuthUser =
        session.authUser.trim().isNotEmpty ? session.authUser.trim() : '0';

    final headers = <String, String>{
      'Authorization': buildSapisidHash(
        sapisid,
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

    if (session.dataSyncId.trim().isNotEmpty) {
      final pageId = session.dataSyncId.split('||').first.trim();
      if (pageId.isNotEmpty) {
        headers['X-Goog-PageId'] = pageId;
      }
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
    final session = YouTubeAccountSession(
      cookie: trimmed,
      visitorData: visitorData.trim(),
      dataSyncId: dataSyncId.trim(),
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
