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
    final cleanArtist = _cleanMetadata(artist);
    if (cleanTitle.isEmpty) return null;

    // 1. Exact lookup via /api/get
    if (cleanArtist.isNotEmpty &&
        cleanArtist.toLowerCase() != 'unknown artist') {
      try {
        final queryParams = <String, String>{
          'track_name': cleanTitle,
          'artist_name': cleanArtist,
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
      final q = (cleanArtist.isNotEmpty &&
              cleanArtist.toLowerCase() != 'unknown artist')
          ? '$cleanTitle $cleanArtist'
          : cleanTitle;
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
          if (plainFallback == null && plain != null && plain.trim().isNotEmpty) {
            plainFallback = plain.trim();
          }
        }
        return plainFallback;
      }
    } catch (_) {}

    return null;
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

  String _cleanMetadata(String input) {
    return input
        .replaceAll(RegExp(r'\(Official.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Official.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Lyrics.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Audio.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
