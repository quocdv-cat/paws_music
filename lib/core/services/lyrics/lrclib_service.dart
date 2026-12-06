import 'dart:convert';

import 'package:http/http.dart' as http;

class LrcLibService {
  LrcLibService({http.Client? client})
      : _ownsClient = client == null,
        _client = client ?? http.Client();

  final bool _ownsClient;
  final http.Client _client;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static const Map<String, String> _headers = {
    'User-Agent': 'PawsMusic/1.0 (https://github.com/paws-music)',
  };

  Future<String?> fetchLyrics({
    required String title,
    required String artist,
    String? album,
    int? durationSeconds,
  }) async {
    final cleanTitle = _cleanMetadata(title);
    final cleanArtist = _cleanArtistName(artist);
    if (cleanTitle.isEmpty) return null;

    // Build ordered lookup candidates: primary metadata first, followed by
    // inferred "Artist - Track" split when YouTube uploads embed artist in title.
    final candidates = <({String title, String artist})>[
      (title: cleanTitle, artist: cleanArtist),
    ];

    final dashSplit = _splitArtistDashTitle(title);
    if (dashSplit != null) {
      final inferredArtist = _cleanArtistName(dashSplit.artist);
      final inferredTitle = _cleanMetadata(dashSplit.title);
      if (inferredTitle.isNotEmpty &&
          (inferredTitle != cleanTitle || inferredArtist != cleanArtist)) {
        candidates.add((title: inferredTitle, artist: inferredArtist));
      }
    }

    for (final candidate in candidates) {
      final result = await _lookupCandidate(
        title: candidate.title,
        artist: candidate.artist,
        album: album,
        durationSeconds: durationSeconds,
      );
      if (result != null) {
        return result;
      }
    }

    return null;
  }

  Future<String?> _lookupCandidate({
    required String title,
    required String artist,
    String? album,
    int? durationSeconds,
  }) async {
    final hasArtist =
        artist.isNotEmpty && artist.toLowerCase() != 'unknown artist';

    // 1. Exact lookup via /api/get
    if (hasArtist) {
      try {
        final queryParams = <String, String>{
          'track_name': title,
          'artist_name': artist,
          if (album != null &&
              album.trim().isNotEmpty &&
              album.toLowerCase() != 'unknown album' &&
              album.toLowerCase() != 'youtube music')
            'album_name': album.trim(),
          if (durationSeconds != null && durationSeconds > 0)
            'duration': durationSeconds.toString(),
        };

        final uri = Uri.https('lrclib.net', '/api/get', queryParams);
        final response = await _client
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final extracted = _extractLyricsFromItem(data);
          if (extracted != null) return extracted;
        }
      } catch (_) {}
    }

    // 2. Fallback search via /api/search
    try {
      final q = hasArtist ? '$title $artist' : title;
      final uri = Uri.https('lrclib.net', '/api/search', {'q': q});
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));

      if (response.statusCode == 200) {
        final list = jsonDecode(response.body) as List<dynamic>;
        String? plainFallback;
        for (final item in list) {
          if (item is! Map<String, dynamic>) continue;
          final synced = item['syncedLyrics'] as String?;
          if (synced != null && synced.trim().isNotEmpty) {
            return synced.trim();
          }
          final plain = item['plainLyrics'] as String?;
          if (plainFallback == null &&
              plain != null &&
              plain.trim().isNotEmpty) {
            plainFallback = plain.trim();
          }
        }
        return plainFallback;
      }
    } catch (_) {}

    return null;
  }

  ({String artist, String title})? _splitArtistDashTitle(String rawTitle) {
    final withoutPipe = rawTitle.split('|').first.trim();
    final match = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(withoutPipe);
    if (match == null) return null;
    final left = match.group(1)?.trim() ?? '';
    final right = match.group(2)?.trim() ?? '';
    if (left.isEmpty || right.isEmpty) return null;
    return (artist: left, title: right);
  }

  String? _extractLyricsFromItem(Map<String, dynamic> data) {
    final synced = data['syncedLyrics'] as String?;
    if (synced != null && synced.trim().isNotEmpty) {
      return synced.trim();
    }
    final plain = data['plainLyrics'] as String?;
    if (plain != null && plain.trim().isNotEmpty) {
      return plain.trim();
    }
    return null;
  }

  String _cleanArtistName(String input) {
    final cleaned = _cleanMetadata(input)
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .trim();
    if (cleaned.toLowerCase() == 'youtube music') return '';
    return cleaned;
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
