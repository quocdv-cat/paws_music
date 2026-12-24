import 'dart:convert';

import 'package:http/http.dart' as http;

import 'instrumental_filter.dart';
import 'lrclib_service.dart';
import 'ttml_parser.dart';

/// Aggregates word-synced and line-synced lyrics across multiple open providers:
/// 1. LyricsPlus (syllable JSON / TTML, official + mirror host)
/// 2. BetterLyrics (TTML word-synced)
/// 3. SimpMusic Lyrics (by YouTube `videoId`, prefers `richSyncLyrics`)
/// 4. LRCLib (exact + search fallback)
class LyricsAggregatorService {
  LyricsAggregatorService({
    http.Client? client,
    LrcLibService? lrcLibService,
  })  : _ownsClient = client == null,
        _client = client ?? http.Client(),
        _ownsLrcLib = lrcLibService == null,
        _lrcLibService = lrcLibService ?? LrcLibService(client: client);

  final bool _ownsClient;
  final http.Client _client;
  final bool _ownsLrcLib;
  final LrcLibService _lrcLibService;

  static const Duration _providerTimeout = Duration(seconds: 5);
  static const List<String> _lyricsPlusHosts = <String>[
    'https://lyricsplus.prjktla.my.id',
    'https://lyricsplus.binimum.org',
  ];
  static const String _betterLyricsEndpoint =
      'https://api.betterlyrics.org/getLyrics';
  static const String _simpMusicBaseUrl =
      'https://api-lyrics.simpmusic.org/v1/';

  static const Map<String, String> _defaultHeaders = <String, String>{
    'User-Agent': 'PawsMusic/1.0 (https://github.com/quocdv-cat/paws_music)',
    'Accept': 'application/json',
  };

  static final RegExp _wordTagRegex = RegExp(r'<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>');
  static final RegExp _lineTagRegex = RegExp(r'\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\]');

  void close() {
    if (_ownsLrcLib) {
      _lrcLibService.close();
    }
    if (_ownsClient) {
      _client.close();
    }
  }

  /// Scores lyrics quality:
  /// - `3`: word-synced Enhanced LRC (`<mm:ss.xx>`)
  /// - `2`: line-synced LRC (`[mm:ss.xx]`)
  /// - `1`: non-empty plain text
  /// - `0`: empty or instrumental placeholder
  static int scoreLrcQuality(String? text) {
    if (text == null || text.trim().isEmpty) return 0;
    if (InstrumentalFilter.stripTimestamps(text).trim().isEmpty) return 0;
    if (InstrumentalFilter.isPlaceholder(text)) return 0;
    if (_wordTagRegex.hasMatch(text)) return 3;
    if (_lineTagRegex.hasMatch(text)) return 2;
    return 1;
  }

  /// Fetches the highest-quality lyrics available across providers.
  Future<String?> fetchLyrics({
    required String title,
    required String artist,
    String? album,
    int? durationSeconds,
    String? videoId,
  }) async {
    final cleanTitle = _cleanMetadata(title);
    final cleanArtist = _cleanArtistName(artist);
    final cleanAlbum = _cleanAlbumName(album);
    if (cleanTitle.isEmpty) return null;

    String? bestLyrics;
    var bestScore = 0;

    void consider(String? candidate) {
      final score = scoreLrcQuality(candidate);
      if (score > bestScore) {
        bestScore = score;
        bestLyrics = candidate!.trim();
      }
    }

    // 1. LyricsPlus (syllable JSON or TTML)
    final lyricsPlus = await _fetchFromLyricsPlus(
      title: cleanTitle,
      artist: cleanArtist,
      album: cleanAlbum,
      durationSeconds: durationSeconds,
    );
    consider(lyricsPlus);
    if (bestScore >= 3) return bestLyrics;

    // 2. BetterLyrics (TTML)
    if (cleanArtist.isNotEmpty) {
      final betterLyrics = await _fetchFromBetterLyrics(
        title: cleanTitle,
        artist: cleanArtist,
        album: cleanAlbum,
        durationSeconds: durationSeconds,
      );
      consider(betterLyrics);
      if (bestScore >= 3) return bestLyrics;
    }

    // 3. SimpMusic Lyrics (by YouTube videoId)
    final trimmedVideoId = videoId?.trim() ?? '';
    if (trimmedVideoId.isNotEmpty) {
      final simpMusic = await _fetchFromSimpMusic(trimmedVideoId);
      consider(simpMusic);
      if (bestScore >= 3) return bestLyrics;
    }

    // 4. LRCLib fallback when no synced lyrics have been found yet
    if (bestScore < 2) {
      try {
        final lrcLib = await _lrcLibService.fetchLyrics(
          title: title,
          artist: artist,
          album: album,
          durationSeconds: durationSeconds,
        );
        consider(lrcLib);
      } catch (_) {}
    }

    return bestLyrics;
  }

  Future<String?> _fetchFromLyricsPlus({
    required String title,
    required String artist,
    String? album,
    int? durationSeconds,
  }) async {
    final query = <String, String>{
      'title': title,
      if (artist.isNotEmpty) 'artist': artist,
      if (album != null && album.isNotEmpty) 'album': album,
      if (durationSeconds != null && durationSeconds > 0)
        'duration': durationSeconds.toString(),
    };
    final queryStr = query.entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');

    for (final host in _lyricsPlusHosts) {
      try {
        final uri = Uri.parse('$host/v1/ttml/get?$queryStr');
        final response = await _client
            .get(uri, headers: _defaultHeaders)
            .timeout(_providerTimeout);
        if (response.statusCode != 200) continue;

        final decoded =
            jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
        if (decoded is! Map<String, dynamic>) continue;

        final ttml = decoded['ttml'];
        if (ttml is String && ttml.trim().isNotEmpty) {
          final converted = TtmlParser.toEnhancedLrc(ttml);
          if (converted != null && scoreLrcQuality(converted) > 0) {
            return converted;
          }
        }

        final lyricsArray = decoded['lyrics'];
        if (lyricsArray is List<dynamic> && lyricsArray.isNotEmpty) {
          final converted = _serializeLyricsPlusArray(lyricsArray);
          if (converted != null && scoreLrcQuality(converted) > 0) {
            return converted;
          }
        }
      } catch (_) {
        // Continue to next mirror/provider on transient error.
      }
    }
    return null;
  }

  static String? _serializeLyricsPlusArray(List<dynamic> lyricsArray) {
    final lines = <({int startMs, String text})>[];

    for (final item in lyricsArray) {
      if (item is! Map<String, dynamic>) continue;
      final lineStartMs = _asInt(item['time']);
      final lineDurationMs = _asInt(item['duration']);
      if (lineStartMs == null || lineStartMs < 0) continue;

      final lineStartTag =
          '[${TtmlParser.formatLrcTime(Duration(milliseconds: lineStartMs))}]';
      final syllabus = item['syllabus'];
      if (syllabus is List<dynamic> && syllabus.isNotEmpty) {
        final wordBuf = StringBuffer(lineStartTag);
        var wroteWord = false;
        int? latestEndMs;

        for (var i = 0; i < syllabus.length; i++) {
          final syl = syllabus[i];
          if (syl is! Map<String, dynamic>) continue;
          final wStartMs = _asInt(syl['time']) ?? lineStartMs;
          final wDurMs = _asInt(syl['duration']) ?? 0;
          final rawText = (syl['text'] as String?) ?? '';
          if (rawText.trim().isEmpty) continue;

          final cleanedWord = rawText.trimLeft();
          wordBuf.write(
            '<${TtmlParser.formatLrcTime(Duration(milliseconds: wStartMs))}>',
          );
          if (i < syllabus.length - 1 && !cleanedWord.endsWith(' ')) {
            wordBuf.write('$cleanedWord ');
          } else if (i == syllabus.length - 1) {
            wordBuf.write(cleanedWord.trimRight());
          } else {
            wordBuf.write(cleanedWord);
          }

          wroteWord = true;
          final endCandidate = wStartMs + (wDurMs > 0 ? wDurMs : 0);
          if (latestEndMs == null || endCandidate > latestEndMs) {
            latestEndMs = endCandidate;
          }
        }

        if (wroteWord) {
          final effectiveEnd =
              latestEndMs ?? (lineStartMs + (lineDurationMs ?? 0));
          if (effectiveEnd > lineStartMs) {
            wordBuf.write(
              '<${TtmlParser.formatLrcTime(Duration(milliseconds: effectiveEnd))}>',
            );
          }
          lines.add((startMs: lineStartMs, text: wordBuf.toString()));
          continue;
        }
      }

      final plainText = ((item['text'] as String?) ?? '').trim();
      if (plainText.isNotEmpty) {
        lines.add((startMs: lineStartMs, text: '$lineStartTag$plainText'));
      }
    }

    if (lines.isEmpty) return null;
    lines.sort((a, b) => a.startMs.compareTo(b.startMs));
    return lines.map((e) => e.text).join('\n');
  }

  Future<String?> _fetchFromBetterLyrics({
    required String title,
    required String artist,
    String? album,
    int? durationSeconds,
  }) async {
    try {
      final params = <String, String>{
        's': title,
        'a': artist,
        if (durationSeconds != null && durationSeconds > 0)
          'd': durationSeconds.toString(),
        if (album != null && album.isNotEmpty) 'al': album,
      };
      final uri = Uri.parse(_betterLyricsEndpoint).replace(
        queryParameters: params,
      );
      final response = await _client
          .get(uri, headers: _defaultHeaders)
          .timeout(_providerTimeout);
      if (response.statusCode != 200) return null;

      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) return null;
      final ttml = decoded['ttml'];
      if (ttml is String && ttml.trim().isNotEmpty) {
        final converted = TtmlParser.toEnhancedLrc(ttml);
        if (converted != null && scoreLrcQuality(converted) > 0) {
          return converted;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _fetchFromSimpMusic(String videoId) async {
    try {
      final uri = Uri.parse('$_simpMusicBaseUrl${Uri.encodeComponent(videoId)}');
      final response = await _client
          .get(
            uri,
            headers: const <String, String>{
              'User-Agent': 'SimpMusicLyrics/1.0',
              'Accept': 'application/json',
            },
          )
          .timeout(_providerTimeout);
      if (response.statusCode != 200) return null;

      final decoded =
          jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['success'] != true) return null;
      final data = decoded['data'];
      if (data is! List<dynamic> || data.isEmpty) return null;

      String? bestCandidate;
      var bestQuality = 0;
      var bestVote = -1 << 30;

      for (final rawEntry in data) {
        if (rawEntry is! Map<String, dynamic>) continue;
        final vote = _asInt(rawEntry['vote']) ?? 0;

        String? candidate;
        final richSync = rawEntry['richSyncLyrics'] as String?;
        final synced = rawEntry['syncedLyrics'] as String?;
        final plain = rawEntry['plainLyric'] as String?;

        if (richSync != null && richSync.trim().isNotEmpty) {
          candidate = richSync.trim();
        } else if (synced != null && synced.trim().isNotEmpty) {
          candidate = synced.trim();
        } else if (plain != null && plain.trim().isNotEmpty) {
          candidate = plain.trim();
        }
        if (candidate == null) continue;

        final quality = scoreLrcQuality(candidate);
        if (quality == 0) continue;
        if (quality > bestQuality ||
            (quality == bestQuality && vote > bestVote)) {
          bestQuality = quality;
          bestVote = vote;
          bestCandidate = candidate;
        }
      }
      return bestCandidate;
    } catch (_) {}
    return null;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  String _cleanArtistName(String input) {
    final cleaned = _cleanMetadata(input)
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .trim();
    final lower = cleaned.toLowerCase();
    if (lower == 'youtube music' || lower == 'unknown artist') return '';
    return cleaned;
  }

  String? _cleanAlbumName(String? album) {
    if (album == null) return null;
    final trimmed = album.trim();
    if (trimmed.isEmpty) return null;
    final lower = trimmed.toLowerCase();
    if (lower == 'unknown album' || lower == 'youtube music') return null;
    return trimmed;
  }

  String _cleanMetadata(String input) {
    return input
        .split('|')
        .first
        .replaceAll(RegExp(r'\(Official.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Official.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Lyrics.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Lyrics.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Audio.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Audio.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Visualizer.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Visualizer.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Music Video.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bprod\.?\s+by\b.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bprod\.\s*.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
