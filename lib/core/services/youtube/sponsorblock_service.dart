import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Represents a skippable non-music segment returned by SponsorBlock.
@immutable
class SponsorSegment {
  const SponsorSegment({
    required this.uuid,
    required this.category,
    required this.start,
    required this.end,
    this.actionType = 'skip',
  });

  final String uuid;
  final String category;
  final Duration start;
  final Duration end;
  final String actionType;

  bool contains(Duration position) => position >= start && position < end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SponsorSegment &&
          runtimeType == other.runtimeType &&
          uuid == other.uuid &&
          category == other.category &&
          start == other.start &&
          end == other.end &&
          actionType == other.actionType;

  @override
  int get hashCode => Object.hash(uuid, category, start, end, actionType);
}

/// Privacy-preserving SponsorBlock client using 4-hex-character SHA-256 video ID
/// hash prefixes (`/api/skipSegments/<prefix>`).
class SponsorBlockService {
  SponsorBlockService({http.Client? client})
      : _ownsClient = client == null,
        _client = client ?? http.Client();

  static const List<String> defaultMusicCategories = <String>[
    'music_offtopic',
    'sponsor',
    'intro',
    'outro',
  ];

  static const int _maxCacheEntries = 128;
  static const Duration _requestTimeout = Duration(seconds: 5);

  final bool _ownsClient;
  final http.Client _client;
  final Map<String, List<SponsorSegment>> _cache = {};

  /// Computes the 4-hex-character SHA-256 prefix for [videoId].
  static String hashPrefixForVideoId(String videoId) {
    final digest = sha256.convert(utf8.encode(videoId)).toString();
    return digest.substring(0, 4);
  }

  Future<List<SponsorSegment>> fetchSegments(
    String videoId, {
    List<String> categories = defaultMusicCategories,
  }) async {
    final trimmedId = videoId.trim();
    if (trimmedId.isEmpty) return const [];

    final cacheKey = '$trimmedId|${categories.join(',')}';
    final cached = _cache[cacheKey];
    if (cached != null) {
      // Refresh LRU ordering.
      _cache.remove(cacheKey);
      _cache[cacheKey] = cached;
      return cached;
    }

    final prefix = hashPrefixForVideoId(trimmedId);
    final uri = Uri.https(
      'sponsor.ajay.app',
      '/api/skipSegments/$prefix',
      {'categories': jsonEncode(categories)},
    );

    try {
      final response = await _client.get(uri).timeout(_requestTimeout);
      if (response.statusCode == 404) {
        _putCache(cacheKey, const []);
        return const [];
      }
      if (response.statusCode != 200) {
        return const [];
      }

      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is! List<dynamic>) {
        return const [];
      }

      final segments = <SponsorSegment>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        if (item['videoID'] != trimmedId) continue;

        final rawSegments = item['segments'];
        if (rawSegments is! List<dynamic>) continue;

        for (final rawSeg in rawSegments) {
          if (rawSeg is! Map<String, dynamic>) continue;
          final actionType =
              (rawSeg['actionType'] as String?)?.trim().toLowerCase() ?? 'skip';
          if (actionType != 'skip') continue;

          final range = rawSeg['segment'];
          if (range is! List<dynamic> || range.length < 2) continue;
          final startSec = range[0];
          final endSec = range[1];
          if (startSec is! num || endSec is! num) continue;
          if (!startSec.isFinite || !endSec.isFinite) continue;

          final startMs = (startSec * 1000).round();
          final endMs = (endSec * 1000).round();
          if (startMs < 0 || endMs <= startMs) continue;

          final uuid = (rawSeg['UUID'] as String?)?.trim() ??
              '${trimmedId}_${startMs}_$endMs';
          final category =
              (rawSeg['category'] as String?)?.trim() ?? 'music_offtopic';

          segments.add(
            SponsorSegment(
              uuid: uuid,
              category: category,
              start: Duration(milliseconds: startMs),
              end: Duration(milliseconds: endMs),
              actionType: actionType,
            ),
          );
        }
      }

      segments.sort((a, b) => a.start.compareTo(b.start));
      final immutable = List<SponsorSegment>.unmodifiable(segments);
      _putCache(cacheKey, immutable);
      return immutable;
    } catch (_) {
      return const [];
    }
  }

  void _putCache(String key, List<SponsorSegment> segments) {
    _cache.remove(key);
    _cache[key] = segments;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  void clearCache() {
    _cache.clear();
  }

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }
}
