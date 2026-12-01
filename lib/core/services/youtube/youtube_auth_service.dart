import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class YouTubeAccountSession {
  const YouTubeAccountSession({
    required this.cookie,
    this.visitorData = '',
    this.dataSyncId = '',
    this.accountName,
    this.accountHandle,
    this.avatarUrl,
    this.signedInAt,
  });

  final String cookie;
  final String visitorData;
  final String dataSyncId;
  final String? accountName;
  final String? accountHandle;
  final String? avatarUrl;
  final DateTime? signedInAt;

  bool get isValid => YouTubeAuthService.extractSapisid(cookie) != null;

  YouTubeAccountSession copyWith({
    String? cookie,
    String? visitorData,
    String? dataSyncId,
    String? accountName,
    String? accountHandle,
    String? avatarUrl,
    DateTime? signedInAt,
  }) {
    return YouTubeAccountSession(
      cookie: cookie ?? this.cookie,
      visitorData: visitorData ?? this.visitorData,
      dataSyncId: dataSyncId ?? this.dataSyncId,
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
      'accountName': accountName,
      'accountHandle': accountHandle,
      'avatarUrl': avatarUrl,
      'signedInAt': signedInAt?.toIso8601String(),
    };
  }

  factory YouTubeAccountSession.fromJson(Map<String, dynamic> json) {
    final signedInAtRaw = json['signedInAt'] as String?;
    return YouTubeAccountSession(
      cookie: json['cookie'] as String? ?? '',
      visitorData: json['visitorData'] as String? ?? '',
      dataSyncId: json['dataSyncId'] as String? ?? '',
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
  YouTubeAuthService({YouTubeAuthBridge? bridge})
      : _bridge = bridge ?? MethodChannelYouTubeAuthBridge();

  static const String ytmOrigin = 'https://music.youtube.com';
  static const String _sessionPrefsKey = 'ytm_account_session_v1';
  static const String _defaultUserAgent =
      'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';

  final YouTubeAuthBridge _bridge;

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

  /// Builds authenticated headers for YouTube Music InnerTube requests.
  static Map<String, String> buildAuthHeaders(
    YouTubeAccountSession session, {
    int? timestampSeconds,
  }) {
    final sapisid = extractSapisid(session.cookie);
    if (sapisid == null || sapisid.isEmpty) {
      throw StateError(
        'YouTube Music session is missing required SAPISID cookie.',
      );
    }

    final headers = <String, String>{
      'Authorization': buildSapisidHash(
        sapisid,
        timestampSeconds: timestampSeconds,
      ),
      'Cookie': session.cookie,
      'Origin': ytmOrigin,
      'Referer': '$ytmOrigin/',
      'X-Origin': ytmOrigin,
      'X-Goog-AuthUser': '0',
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

  Future<YouTubeAccountSession?> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_sessionPrefsKey);
    if (raw == null || raw.isEmpty) return null;

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final session = YouTubeAccountSession.fromJson(decoded);
      if (!session.isValid) return null;
      return session;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSession(YouTubeAccountSession session) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionPrefsKey, jsonEncode(session.toJson()));
  }

  Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionPrefsKey);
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

    final session = YouTubeAccountSession(
      cookie: cookie,
      visitorData: result['visitorData']?.trim() ?? '',
      dataSyncId: result['dataSyncId']?.trim() ?? '',
      signedInAt: DateTime.now(),
    );
    await saveSession(session);
    return session;
  }

  Future<YouTubeAccountSession> signInWithCookie(
    String rawCookie, {
    String visitorData = '',
    String dataSyncId = '',
  }) async {
    final trimmed = rawCookie.trim();
    if (extractSapisid(trimmed) == null) {
      throw const FormatException(
        'Cookie must include SAPISID or __Secure-3PAPISID from music.youtube.com.',
      );
    }

    final session = YouTubeAccountSession(
      cookie: trimmed,
      visitorData: visitorData.trim(),
      dataSyncId: dataSyncId.trim(),
      signedInAt: DateTime.now(),
    );
    await saveSession(session);
    return session;
  }

  Future<void> signOut() async {
    await clearSession();
    await _bridge.clearCookies();
  }
}
