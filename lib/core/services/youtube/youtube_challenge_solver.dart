import 'dart:io';

import 'package:flutter/services.dart';

/// Prepared player metadata returned by the native YouTube JS challenge solver.
class YouTubePreparedPlayer {
  const YouTubePreparedPlayer({
    required this.playerId,
    required this.signatureTimestamp,
  });

  final String playerId;
  final int signatureTimestamp;
}

/// Deciphered `n` and `s` (`signatureCipher`) challenge results.
class YouTubeChallengeSolution {
  const YouTubeChallengeSolution({
    this.n = const {},
    this.sig = const {},
    required this.signatureTimestamp,
  });

  final Map<String, String> n;
  final Map<String, String> sig;
  final int signatureTimestamp;
}

/// Parsed fields of a YouTube `signatureCipher` / `cipher` query string.
class ParsedSignatureCipher {
  const ParsedSignatureCipher({
    required this.url,
    required this.signature,
    this.signatureParam = 'signature',
  });

  final String url;
  final String signature;
  final String signatureParam;

  /// Parses a URL-encoded YouTube `signatureCipher` / `cipher` string.
  static ParsedSignatureCipher? parse(String? cipher) =>
      parseSignatureCipher(cipher);
}

/// Parses a URL-encoded YouTube `signatureCipher` / `cipher` string into its
/// decoded `url`, raw `s` signature challenge, and `sp` parameter name
/// (defaulting to `'signature'`).
ParsedSignatureCipher? parseSignatureCipher(String? cipher) {
  if (cipher == null) return null;
  final trimmed = cipher.trim();
  if (trimmed.isEmpty) return null;

  String? url;
  String? s;
  String? sp;

  for (final part in trimmed.split('&')) {
    if (part.isEmpty) continue;
    final eq = part.indexOf('=');
    if (eq <= 0) continue;
    final rawKey = part.substring(0, eq);
    final rawVal = part.substring(eq + 1);
    final key = _safeDecodeQueryComponent(rawKey);
    final val = _safeDecodeQueryComponent(rawVal);
    if (key == 'url') {
      url = val;
    } else if (key == 's') {
      s = val;
    } else if (key == 'sp') {
      sp = val;
    }
  }

  if (url == null || url.isEmpty || s == null || s.isEmpty) {
    return null;
  }

  final effectiveSp = (sp != null && sp.trim().isNotEmpty)
      ? sp.trim()
      : 'signature';
  return ParsedSignatureCipher(
    url: url,
    signature: s,
    signatureParam: effectiveSp,
  );
}

/// Extracts the decoded `n` query parameter from a stream [url], or `null` if
/// absent or empty.
String? extractNParam(String url) {
  final hashIdx = url.indexOf('#');
  final withoutFragment = hashIdx >= 0 ? url.substring(0, hashIdx) : url;
  final queryIdx = withoutFragment.indexOf('?');
  if (queryIdx < 0 || queryIdx + 1 >= withoutFragment.length) return null;

  final rawQuery = withoutFragment.substring(queryIdx + 1);
  for (final segment in rawQuery.split('&')) {
    if (segment.isEmpty) continue;
    final eq = segment.indexOf('=');
    if (eq <= 0) continue;
    final key = _safeDecodeQueryComponent(segment.substring(0, eq));
    if (key == 'n') {
      final value = _safeDecodeQueryComponent(segment.substring(eq + 1));
      return value.isEmpty ? null : value;
    }
  }
  return null;
}

/// Applies solved `sig` (`&$sigParam=...`) and/or solved `n` (`n=...`) query
/// parameters to [baseUrl] while preserving all other query parameters verbatim
/// so signed googlevideo URLs are never corrupted.
String applySolvedUrlParams(
  String baseUrl, {
  String? solvedSig,
  String sigParam = 'signature',
  String? solvedN,
}) {
  final hasSig = solvedSig != null && solvedSig.isNotEmpty;
  final hasN = solvedN != null && solvedN.isNotEmpty;
  if (!hasSig && !hasN) return baseUrl;

  final effectiveSigParam =
      sigParam.trim().isNotEmpty ? sigParam.trim() : 'signature';

  final hashIdx = baseUrl.indexOf('#');
  final fragment = hashIdx >= 0 ? baseUrl.substring(hashIdx) : '';
  final withoutFragment =
      hashIdx >= 0 ? baseUrl.substring(0, hashIdx) : baseUrl;

  final queryIdx = withoutFragment.indexOf('?');
  final prefix =
      queryIdx >= 0 ? withoutFragment.substring(0, queryIdx) : withoutFragment;
  final rawQuery =
      queryIdx >= 0 ? withoutFragment.substring(queryIdx + 1) : '';

  final segments = <String>[];
  var replacedSig = false;
  var replacedN = false;

  if (rawQuery.isNotEmpty) {
    for (final segment in rawQuery.split('&')) {
      if (segment.isEmpty) continue;
      final eq = segment.indexOf('=');
      final rawKey = eq >= 0 ? segment.substring(0, eq) : segment;
      final decodedKey = _safeDecodeQueryComponent(rawKey);

      if (hasN && decodedKey == 'n') {
        segments.add('n=${Uri.encodeQueryComponent(solvedN)}');
        replacedN = true;
      } else if (hasSig && decodedKey == effectiveSigParam) {
        segments.add(
          '${Uri.encodeQueryComponent(effectiveSigParam)}=${Uri.encodeQueryComponent(solvedSig)}',
        );
        replacedSig = true;
      } else {
        segments.add(segment);
      }
    }
  }

  if (hasSig && !replacedSig) {
    segments.add(
      '${Uri.encodeQueryComponent(effectiveSigParam)}=${Uri.encodeQueryComponent(solvedSig)}',
    );
  }
  if (hasN && !replacedN) {
    segments.add('n=${Uri.encodeQueryComponent(solvedN)}');
  }

  if (segments.isEmpty) {
    return '$prefix$fragment';
  }
  return '$prefix?${segments.join('&')}$fragment';
}

String _safeDecodeQueryComponent(String input) {
  try {
    return Uri.decodeQueryComponent(input);
  } catch (_) {
    return input;
  }
}

/// Abstract client for solving YouTube JS `n` and `signatureCipher` challenges.
abstract class YouTubeChallengeSolver {
  Future<bool> isSupported();

  Future<YouTubePreparedPlayer?> preparePlayer();

  Future<YouTubeChallengeSolution?> solve({
    List<String> n = const [],
    List<String> sig = const [],
  });

  Future<void> reset();
}

/// Android platform MethodChannel implementation of [YouTubeChallengeSolver].
///
/// Gracefully reports unsupported on non-Android platforms, under `FLUTTER_TEST`
/// (unless a custom [channel] or `allowInTest: true` is passed), and on
/// `MissingPluginException` or `PlatformException(code: 'SOLVER_UNSUPPORTED')`.
class MethodChannelYouTubeChallengeSolver implements YouTubeChallengeSolver {
  MethodChannelYouTubeChallengeSolver({
    MethodChannel? channel,
    bool? allowInTest,
  })  : _channel = channel ?? defaultChannel,
        _allowInTest = allowInTest ??
            (channel != null || !Platform.environment.containsKey('FLUTTER_TEST'));

  static const String channelName = 'com.example.paws_music/ytm_solver';
  static const MethodChannel defaultChannel = MethodChannel(channelName);
  static const String unsupportedErrorCode = 'SOLVER_UNSUPPORTED';

  final MethodChannel _channel;
  final bool _allowInTest;

  bool get _canInvoke {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return _allowInTest;
    }
    return Platform.isAndroid;
  }

  static int? _parseInt(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw.trim());
    return null;
  }

  static Map<String, String> _parseStringMap(Object? raw) {
    if (raw is! Map) return const {};
    final result = <String, String>{};
    for (final entry in raw.entries) {
      final k = entry.key?.toString();
      final v = entry.value?.toString();
      if (k != null && v != null) {
        result[k] = v;
      }
    }
    return result;
  }

  @override
  Future<bool> isSupported() async {
    if (!_canInvoke) return false;
    try {
      final result = await _channel.invokeMethod<bool>('isSupported');
      return result == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<YouTubePreparedPlayer?> preparePlayer() async {
    if (!_canInvoke) return null;
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'preparePlayer',
      );
      if (raw == null) return null;
      final playerId = raw['playerId']?.toString().trim() ?? '';
      final sts = _parseInt(raw['signatureTimestamp']);
      if (playerId.isEmpty || sts == null) return null;
      return YouTubePreparedPlayer(
        playerId: playerId,
        signatureTimestamp: sts,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == unsupportedErrorCode) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<YouTubeChallengeSolution?> solve({
    List<String> n = const [],
    List<String> sig = const [],
  }) async {
    if (!_canInvoke) return null;
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'solve',
        <String, dynamic>{
          'n': n,
          'sig': sig,
        },
      );
      if (raw == null) return null;
      final solvedN = _parseStringMap(raw['n']);
      final solvedSig = _parseStringMap(raw['sig']);
      final sts = _parseInt(raw['signatureTimestamp']) ?? 0;
      return YouTubeChallengeSolution(
        n: solvedN,
        sig: solvedSig,
        signatureTimestamp: sts,
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      if (e.code == unsupportedErrorCode) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<void> reset() async {
    if (!_canInvoke) return;
    try {
      await _channel.invokeMethod<bool>('reset');
    } on MissingPluginException {
      // No-op when plugin unavailable.
    } on PlatformException {
      // No-op on reset errors.
    }
  }
}
