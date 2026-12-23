import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'lrc_parser.dart';

/// Batched lyrics translation service backed by the public Google Translate
/// endpoint with bounded LRU memory cache and best-effort disk caching.
class LyricsTranslationService {
  LyricsTranslationService({
    http.Client? client,
    this.cacheDirProvider,
  })  : _hasInjectedClient = client != null,
        _client = client ?? http.Client();

  static const int _maxMemoryCacheEntries = 32;
  static const int _maxChunkChars = 1400;
  static const Duration _requestTimeout = Duration(seconds: 6);

  final bool _hasInjectedClient;
  final http.Client _client;
  final Future<Directory> Function()? cacheDirProvider;
  final Map<String, List<String?>> _memoryCache = {};

  void close() {
    if (!_hasInjectedClient) {
      _client.close();
    }
  }

  void clearCache() {
    _memoryCache.clear();
  }

  String _linesHash(List<LyricLine> lines) {
    final joined = lines.map((l) => l.text).join('\n');
    return sha256.convert(utf8.encode(joined)).toString().substring(0, 12);
  }

  String _sanitizeSegment(String value) {
    return value.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  Future<File?> _resolveDiskCacheFile(String songId, String targetLang) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        cacheDirProvider == null) {
      return null;
    }
    try {
      final dir = cacheDirProvider != null
          ? await cacheDirProvider!()
          : Directory(
              p.join((await getApplicationDocumentsDirectory()).path, 'lyrics'),
            );
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final safeId = _sanitizeSegment(songId);
      final safeLang = _sanitizeSegment(targetLang);
      return File(p.join(dir.path, '$safeId.trans.$safeLang.json'));
    } catch (_) {
      return null;
    }
  }

  void _putMemoryCache(String key, List<String?> value) {
    _memoryCache.remove(key);
    _memoryCache[key] = value;
    while (_memoryCache.length > _maxMemoryCacheEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
  }

  /// Translates [lines] into [targetLang] (e.g. `'vi'`, `'en'`).
  /// Returns a list aligned 1-to-1 with [lines], using `null` for empty lines
  /// or lines whose translation equals the original text.
  Future<List<String?>> translateLines({
    required String songId,
    required List<LyricLine> lines,
    required String targetLang,
  }) async {
    if (lines.isEmpty) return const [];

    final normalizedLang = targetLang.trim().toLowerCase();
    if (normalizedLang.isEmpty) {
      return List<String?>.filled(lines.length, null, growable: false);
    }

    final hash = _linesHash(lines);
    final cacheKey = '$songId|$normalizedLang|$hash';
    final cached = _memoryCache[cacheKey];
    if (cached != null) {
      _memoryCache.remove(cacheKey);
      _memoryCache[cacheKey] = cached;
      return cached;
    }

    // Check disk cache
    final diskFile = await _resolveDiskCacheFile(songId, normalizedLang);
    if (diskFile != null && await diskFile.exists()) {
      try {
        final raw = jsonDecode(await diskFile.readAsString(encoding: utf8));
        if (raw is Map<String, dynamic> && raw['hash'] == hash) {
          final items = raw['lines'];
          if (items is List<dynamic> && items.length == lines.length) {
            final restored = items
                .map((e) => e is String && e.trim().isNotEmpty ? e : null)
                .toList(growable: false);
            _putMemoryCache(cacheKey, restored);
            return restored;
          }
        }
      } catch (_) {}
    }

    // Keep FLUTTER_TEST isolated unless an explicit http.Client is injected.
    if (Platform.environment.containsKey('FLUTTER_TEST') && !_hasInjectedClient) {
      return List<String?>.filled(lines.length, null, growable: false);
    }

    final nonEmptyIndices = <int>[];
    final nonEmptyTexts = <String>[];
    for (var i = 0; i < lines.length; i++) {
      final text = lines[i].text.trim();
      if (text.isNotEmpty) {
        nonEmptyIndices.add(i);
        nonEmptyTexts.add(text);
      }
    }

    if (nonEmptyTexts.isEmpty) {
      return List<String?>.filled(lines.length, null, growable: false);
    }

    final result = List<String?>.filled(lines.length, null, growable: false);
    final chunks = <List<int>>[];
    var currentChunk = <int>[];
    var currentLength = 0;

    for (var i = 0; i < nonEmptyTexts.length; i++) {
      final len = nonEmptyTexts[i].length + 1;
      if (currentChunk.isNotEmpty && currentLength + len > _maxChunkChars) {
        chunks.add(currentChunk);
        currentChunk = <int>[];
        currentLength = 0;
      }
      currentChunk.add(i);
      currentLength += len;
    }
    if (currentChunk.isNotEmpty) {
      chunks.add(currentChunk);
    }

    var succeededAny = false;
    for (final chunk in chunks) {
      final joined = chunk.map((idx) => nonEmptyTexts[idx]).join('\n');
      final translated = await _translateChunk(joined, normalizedLang);
      if (translated == null) {
        return List<String?>.filled(lines.length, null, growable: false);
      }
      final split = translated.split('\n');
      succeededAny = true;
      for (var j = 0; j < chunk.length && j < split.length; j++) {
        final origPos = chunk[j];
        final lineIndex = nonEmptyIndices[origPos];
        final originalText = nonEmptyTexts[origPos];
        final candidate = split[j].trim();
        if (candidate.isNotEmpty &&
            candidate.toLowerCase() != originalText.toLowerCase()) {
          result[lineIndex] = candidate;
        }
      }
    }

    if (!succeededAny) {
      return List<String?>.filled(lines.length, null, growable: false);
    }

    _putMemoryCache(cacheKey, result);
    if (diskFile != null) {
      try {
        await diskFile.writeAsString(
          jsonEncode({'hash': hash, 'lines': result}),
          encoding: utf8,
          flush: true,
        );
      } catch (_) {}
    }

    return result;
  }

  Future<String?> _translateChunk(String text, String targetLang) async {
    try {
      final uri = Uri.https(
        'translate.googleapis.com',
        '/translate_a/single',
        <String, String>{
          'client': 'gtx',
          'sl': 'auto',
          'tl': targetLang,
          'dt': 't',
          'q': text,
        },
      );
      final response = await _client.get(uri).timeout(_requestTimeout);
      if (response.statusCode != 200) return null;

      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is! List<dynamic> || decoded.isEmpty) return null;
      final segments = decoded.first;
      if (segments is! List<dynamic>) return null;

      final buf = StringBuffer();
      for (final seg in segments) {
        if (seg is List<dynamic> && seg.isNotEmpty && seg.first is String) {
          buf.write(seg.first as String);
        }
      }
      final combined = buf.toString();
      return combined.isEmpty ? null : combined;
    } catch (_) {
      return null;
    }
  }
}
