import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'connect_crypto.dart';

/// Structured failure reason when validating an incoming `pawse://connect` URI.
enum ConnectDeepLinkErrorCode {
  invalidFormat,
  unsupportedVersion,
  expired,
  hubIdMismatch,
}

/// Result of validating an incoming `pawse://connect` URI.
///
/// Guarantees [toString] NEVER exposes the raw URI or `secret=` query parameter.
class ConnectDeepLinkValidationResult {
  const ConnectDeepLinkValidationResult.valid({
    required this.parsed,
    required this.rawUri,
    required this.redactedUri,
  }) : errorCode = null;

  const ConnectDeepLinkValidationResult.invalid({
    required this.errorCode,
    required this.redactedUri,
  })  : parsed = null,
        rawUri = null;

  final ConnectPairingUri? parsed;
  final String? rawUri;
  final ConnectDeepLinkErrorCode? errorCode;
  final String redactedUri;

  bool get isValid => parsed != null && errorCode == null;

  String get shortHubId =>
      parsed == null ? '' : ConnectDeepLinkService.formatShortHubId(parsed!.hubId);

  String get relayHost {
    final p = parsed;
    if (p == null) return '';
    final uri = Uri.tryParse(p.relayOrigin);
    if (uri == null || uri.host.isEmpty) return p.relayOrigin;
    return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
  }

  @override
  String toString() => isValid
      ? 'ConnectDeepLinkValidationResult(valid, hub=$shortHubId, relay=$relayHost)'
      : 'ConnectDeepLinkValidationResult(invalid, code=${errorCode?.name}, uri=$redactedUri)';
}

/// Handles cold-start (`getInitialLink`) and warm-start (`onDeepLink`)
/// `pawse://connect?v=1&...` deep links delivered from Android `MainActivity.kt`.
///
/// Security invariant: raw URIs containing `secret=` are NEVER logged.
class ConnectDeepLinkService {
  ConnectDeepLinkService({
    MethodChannel? channel,
    this.nowSecProvider,
  }) : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'com.example.paws_music/deep_link';
  static const int maxUriLength = 2048;

  static final RegExp _controlOrWhitespaceRe = RegExp(r'[\u0000-\u0020\u007F]');
  static final RegExp _secretParamRe = RegExp(
    r'([?&]secret=)[^&#\s]*',
    caseSensitive: false,
  );

  final MethodChannel _channel;
  final int Function()? nowSecProvider;

  final StreamController<String> _uriController =
      StreamController<String>.broadcast();
  bool _started = false;
  bool _disposed = false;

  Stream<String> get incomingUriStream => _uriController.stream;

  /// Masks `secret=...` and strips control characters before any diagnostic use.
  static String redactUriForLog(String? raw) {
    if (raw == null || raw.isEmpty) return '<empty>';
    final cleaned = raw.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '');
    final masked = cleaned.replaceAllMapped(
      _secretParamRe,
      (m) => '${m.group(1)}***',
    );
    return masked.length > 256 ? '${masked.substring(0, 256)}...' : masked;
  }

  /// Short human-readable Hub identifier (`abcd…wxyz`) for confirmation dialogs.
  static String formatShortHubId(String hubId) {
    if (hubId.length < 10) return hubId;
    return '${hubId.substring(0, 4)}…${hubId.substring(hubId.length - 4)}';
  }

  /// Cryptographically validates a `pawse://connect?v=1&...` URI without
  /// logging the secret.
  static Future<ConnectDeepLinkValidationResult> validateUri(
    String? raw, {
    int? nowSec,
  }) async {
    final redacted = redactUriForLog(raw);
    if (raw == null) {
      return ConnectDeepLinkValidationResult.invalid(
        errorCode: ConnectDeepLinkErrorCode.invalidFormat,
        redactedUri: redacted,
      );
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > maxUriLength ||
        _controlOrWhitespaceRe.hasMatch(trimmed)) {
      return ConnectDeepLinkValidationResult.invalid(
        errorCode: ConnectDeepLinkErrorCode.invalidFormat,
        redactedUri: redacted,
      );
    }

    try {
      final parsed = await ConnectCrypto.parsePairingUri(
        trimmed,
        nowSec: nowSec,
      );
      return ConnectDeepLinkValidationResult.valid(
        parsed: parsed,
        rawUri: trimmed,
        redactedUri: redacted,
      );
    } on ConnectCryptoException catch (e) {
      final code = switch (e.code) {
        'PAIRING_EXPIRED' => ConnectDeepLinkErrorCode.expired,
        'PROTOCOL_UNSUPPORTED' => ConnectDeepLinkErrorCode.unsupportedVersion,
        'HUB_ID_MISMATCH' => ConnectDeepLinkErrorCode.hubIdMismatch,
        _ => ConnectDeepLinkErrorCode.invalidFormat,
      };
      return ConnectDeepLinkValidationResult.invalid(
        errorCode: code,
        redactedUri: redacted,
      );
    } catch (_) {
      return ConnectDeepLinkValidationResult.invalid(
        errorCode: ConnectDeepLinkErrorCode.invalidFormat,
        redactedUri: redacted,
      );
    }
  }

  /// Convenience wrapper using this service instance's clock provider.
  Future<ConnectDeepLinkValidationResult> validate(String? raw) {
    return validateUri(raw, nowSec: nowSecProvider?.call());
  }

  /// Attaches the MethodChannel callback (`onDeepLink`) and consumes any
  /// pending cold-start link (`getInitialLink`).
  Future<void> start() async {
    if (_disposed || _started) return;
    _started = true;

    try {
      _channel.setMethodCallHandler((MethodCall call) async {
        if (_disposed) return null;
        if (call.method == 'onDeepLink') {
          final arg = call.arguments;
          if (arg is String) {
            dispatchIncomingUri(arg);
          } else if (arg is Map && arg['uri'] is String) {
            dispatchIncomingUri(arg['uri'] as String);
          }
        }
        return null;
      });
    } catch (_) {
      // Safe no-op in pure Dart tests without WidgetsFlutterBinding.
    }

    try {
      final initial = await _channel.invokeMethod<String>('getInitialLink');
      if (!_disposed && initial != null && initial.trim().isNotEmpty) {
        dispatchIncomingUri(initial);
      }
    } on MissingPluginException {
      // Safe no-op on non-Android platforms or tests without channel mocks.
    } on PlatformException {
      // Never crash startup on malformed native channel errors.
    } catch (_) {}
  }

  /// Emits an incoming deep-link string to listeners (used by native callback
  /// and widget/unit tests).
  @visibleForTesting
  void dispatchIncomingUri(String? raw) {
    if (_disposed || _uriController.isClosed) return;
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return;
    _uriController.add(trimmed);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      _channel.setMethodCallHandler(null);
    } catch (_) {}
    await _uriController.close();
  }
}
