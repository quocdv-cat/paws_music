import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'spotify_transfer_models.dart';

/// Cache hook for persisting the extracted `fetchPlaylist` persisted-query hash
/// keyed by Spotify's `web-player` JS bundle URL.
abstract class SpotifyHashCache {
  Future<String?> readHash(String bundleUrl);
  Future<void> writeHash(String bundleUrl, String sha256Hash);
}

class SharedPrefsSpotifyHashCache implements SpotifyHashCache {
  const SharedPrefsSpotifyHashCache({
    this.prefsKey = 'spotify_pathfinder_hash_cache_v1',
  });

  final String prefsKey;

  @override
  Future<String?> readHash(String bundleUrl) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['bundleUrl'] != bundleUrl) return null;
      final hash = decoded['fetchPlaylist'] as String?;
      return (hash != null && hash.length == 64) ? hash : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeHash(String bundleUrl, String sha256Hash) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefsKey,
        jsonEncode({'bundleUrl': bundleUrl, 'fetchPlaylist': sha256Hash}),
      );
    } catch (_) {
      // Cache write failure is non-fatal.
    }
  }
}

/// Pure parsers and crypto helpers for Spotify's public playlist URLs (with
/// SSRF guard), RFC 6238 TOTP generation, Pathfinder GraphQL responses,
/// webpack chunk URLs, and embed `__NEXT_DATA__` fallback payloads.
class SpotifyPublicPlaylistParser {
  const SpotifyPublicPlaylistParser._();

  /// Generates Spotify's 6-digit RFC 6238 SHA-1 TOTP code from the obfuscated
  /// secret byte array and Unix timestamp in seconds.
  /// Reference vector: v61 fallback secret at `1699999980` -> `"371599"`.
  static String generateTotp(List<int> secretBytes, int unixSeconds) {
    final keyBuf = StringBuffer();
    for (var i = 0; i < secretBytes.length; i++) {
      keyBuf.write((secretBytes[i] ^ ((i % 33) + 9)).toString());
    }
    final keyBytes = ascii.encode(keyBuf.toString());

    final counter = unixSeconds ~/ 30;
    final counterBytes = Uint8List(8);
    var value = counter;
    for (var i = 7; i >= 0; i--) {
      counterBytes[i] = value & 0xFF;
      value = value >> 8;
    }

    final digest = Hmac(sha1, keyBytes).convert(counterBytes).bytes;
    final offset = digest[19] & 0x0F;
    final binaryCode = ((digest[offset] & 0x7F) << 24) |
        ((digest[offset + 1] & 0xFF) << 16) |
        ((digest[offset + 2] & 0xFF) << 8) |
        (digest[offset + 3] & 0xFF);
    return (binaryCode % 1000000).toString().padLeft(6, '0');
  }

  static const String cdnBundlePrefix =
      'https://open.spotifycdn.com/cdn/build/web-player/';

  static const Set<String> _allowedHosts = <String>{
    'open.spotify.com',
    'www.open.spotify.com',
    'm.open.spotify.com',
    'play.spotify.com',
  };

  static final RegExp _playlistIdPattern = RegExp(r'^[A-Za-z0-9]{22}$');
  static final RegExp _spotifyUriPlaylistPattern = RegExp(
    r'^spotify:playlist:([A-Za-z0-9]{22})$',
    caseSensitive: false,
  );
  static final RegExp _spotifyUriUnsupportedPattern = RegExp(
    r'^spotify:(track|album|artist|episode|show|user|collection):',
    caseSensitive: false,
  );
  static final RegExp _ipv4HostPattern = RegExp(r'^\d+\.\d+\.\d+\.\d+$');
  static final RegExp _nextDataPattern = RegExp(
    r'<script[^>]*id="__NEXT_DATA__"[^>]*>([\s\S]*?)</script>',
    caseSensitive: false,
  );
  static final RegExp _webpackChunkNamesPattern = RegExp(
    r'\{((?:\d+:"[^"]+",?)+)\}',
  );
  static final RegExp _webpackChunkHashesPattern = RegExp(
    r'\{((?:\d+:"[0-9a-f]{8}",?)+)\}',
  );
  static final RegExp _webpackPairPattern = RegExp(r'(\d+):"([^"]+)"');

  /// Strict URL/URI parser & SSRF guard.
  static SpotifyPlaylistLink parsePlaylistUrl(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Empty playlist link.',
      );
    }

    final lower = trimmed.toLowerCase();
    if (lower.startsWith('javascript:') ||
        lower.startsWith('file:') ||
        lower.startsWith('data:') ||
        lower.startsWith('http://')) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Only HTTPS Spotify playlist links are allowed.',
      );
    }

    final uriMatch = _spotifyUriPlaylistPattern.firstMatch(trimmed);
    if (uriMatch != null) {
      final id = uriMatch.group(1)!;
      return SpotifyPlaylistLink(
        playlistId: id,
        canonicalUrl: 'https://open.spotify.com/playlist/$id',
      );
    }
    if (_spotifyUriUnsupportedPattern.hasMatch(trimmed)) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.unsupportedResource,
        'Only public Spotify playlists are supported.',
      );
    }

    final Uri parsed;
    try {
      parsed = Uri.parse(trimmed);
    } catch (_) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Malformed URL.',
      );
    }

    if (parsed.scheme.toLowerCase() != 'https') {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Only HTTPS Spotify URLs are supported.',
      );
    }

    final host = parsed.host.toLowerCase();
    if (host.isEmpty ||
        host == 'localhost' ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.contains(':') ||
        _ipv4HostPattern.hasMatch(host) ||
        !_allowedHosts.contains(host)) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Host is not an allowed public Spotify playlist host.',
      );
    }

    final rawSegments = parsed.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    final segments = <String>[];
    var i = 0;
    while (i < rawSegments.length) {
      final seg = rawSegments[i];
      final segLower = seg.toLowerCase();
      if (segLower.startsWith('intl-') || segLower == 'embed') {
        i++;
        continue;
      }
      if (segLower == 'user' && i + 1 < rawSegments.length) {
        i += 2;
        continue;
      }
      segments.add(seg);
      i++;
    }

    if (segments.isEmpty) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Missing Spotify playlist path.',
      );
    }

    final resource = segments.first.toLowerCase();
    if (resource == 'track' ||
        resource == 'album' ||
        resource == 'artist' ||
        resource == 'collection' ||
        resource == 'episode' ||
        resource == 'show') {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.unsupportedResource,
        'Only public Spotify playlist links are supported.',
      );
    }

    if (resource != 'playlist' || segments.length != 2) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'URL must point to /playlist/<id>.',
      );
    }

    final playlistId = segments[1];
    if (!_playlistIdPattern.hasMatch(playlistId)) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.invalidUrl,
        'Invalid Spotify playlist ID format.',
      );
    }

    return SpotifyPlaylistLink(
      playlistId: playlistId,
      canonicalUrl: 'https://open.spotify.com/playlist/$playlistId',
    );
  }

  /// Extracts webpack chunk URLs from Spotify's main web-player bundle.
  static List<String> extractWebpackChunkUrls(String js) {
    final names = <String, String>{};
    for (final match in _webpackChunkNamesPattern.allMatches(js)) {
      final body = match.group(1) ?? '';
      for (final pair in _webpackPairPattern.allMatches(body)) {
        final id = pair.group(1)!;
        final val = pair.group(2)!;
        if (!RegExp(r'^[0-9a-f]{8}$').hasMatch(val)) {
          names[id] = val;
        }
      }
    }

    final hashes = <String, String>{};
    for (final match in _webpackChunkHashesPattern.allMatches(js)) {
      final body = match.group(1) ?? '';
      for (final pair in _webpackPairPattern.allMatches(body)) {
        hashes[pair.group(1)!] = pair.group(2)!;
      }
    }

    return [
      for (final entry in hashes.entries)
        if ((names[entry.key] ?? '').isNotEmpty)
          '$cdnBundlePrefix${names[entry.key]}.${entry.value}.js',
    ];
  }

  /// Parses a Pathfinder `fetchPlaylist` GraphQL JSON response.
  static SpotifyPublicPlaylist parsePathfinderResponse(
    SpotifyPlaylistLink link,
    Map<String, dynamic> root,
  ) {
    final data = root['data'];
    final playlistV2 =
        data is Map<String, dynamic> ? data['playlistV2'] : null;

    if (playlistV2 is! Map<String, dynamic>) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.privateOrNotFound,
        'Playlist data is missing or private.',
      );
    }

    final typename = (playlistV2['__typename'] as String? ?? '').trim();
    if (typename == 'NotFound' || typename == 'GenericError') {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.privateOrNotFound,
        'Playlist not found or private.',
      );
    }

    final name = (playlistV2['name'] as String? ?? '').trim();
    final ownerData = playlistV2['ownerV2']?['data'];
    String owner = '';
    if (ownerData is Map<String, dynamic>) {
      owner = (ownerData['name'] as String? ?? '').trim();
      if (owner.isEmpty) {
        owner = (ownerData['username'] as String? ?? '').trim();
      }
    }

    final coverUrl = _pickPlaylistCover(playlistV2['images']);
    final content = playlistV2['content'];
    final totalCount =
        (content is Map<String, dynamic> ? content['totalCount'] as num? : null)
                ?.toInt() ??
            0;
    final rawItems = (content is Map<String, dynamic>
            ? content['items'] as List<dynamic>?
            : null) ??
        const [];

    final tracks = <SpotifyTrack>[];
    var skipped = 0;

    for (final rawItem in rawItems) {
      if (rawItem is! Map<String, dynamic>) {
        skipped++;
        continue;
      }
      final track = _parsePathfinderTrack(rawItem);
      if (track == null) {
        skipped++;
      } else {
        tracks.add(track);
      }
    }

    return SpotifyPublicPlaylist(
      playlistId: link.playlistId,
      canonicalUrl: link.canonicalUrl,
      name: name.isNotEmpty ? name : 'Spotify Playlist',
      owner: owner.isNotEmpty ? owner : 'Spotify',
      coverUrl: coverUrl,
      totalCount: totalCount,
      tracks: List<SpotifyTrack>.unmodifiable(tracks),
      skippedNonTrackCount: skipped,
      usedEmbedFallback: false,
    );
  }

  /// Parses Spotify's `/embed/playlist/<id>` HTML (`__NEXT_DATA__`) fallback.
  static SpotifyPublicPlaylist parseEmbedHtml(
    SpotifyPlaylistLink link,
    String html,
  ) {
    final nextMatch = _nextDataPattern.firstMatch(html);
    if (nextMatch == null) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.unexpected,
        'Embed fallback page missing __NEXT_DATA__ payload.',
      );
    }

    final decoded = decodeJsonMap(utf8.encode(nextMatch.group(1)!));
    final entity = decoded['props']?['pageProps']?['state']?['data']?['entity'];
    if (entity is! Map<String, dynamic>) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.privateOrNotFound,
        'Playlist not found in embed payload.',
      );
    }

    final name = (entity['name'] as String? ?? entity['title'] as String? ?? '')
        .trim();
    final owner = (entity['subtitle'] as String? ?? 'Spotify').trim();
    final coverSources =
        entity['coverArt']?['sources'] as List<dynamic>? ?? const [];
    final coverUrl =
        _pickPreferredImageUrl(coverSources, minPreferredWidth: 200);

    final trackList = entity['trackList'] as List<dynamic>? ?? const [];
    final tracks = <SpotifyTrack>[];
    var skipped = 0;

    for (final raw in trackList) {
      if (raw is! Map<String, dynamic>) {
        skipped++;
        continue;
      }
      final title = (raw['title'] as String? ?? '').trim();
      final subtitle = (raw['subtitle'] as String? ?? '').trim();
      if (title.isEmpty || subtitle.isEmpty) {
        skipped++;
        continue;
      }
      final uri = (raw['uri'] as String? ?? '').trim();
      final spotifyId = uri.startsWith('spotify:track:')
          ? uri.substring('spotify:track:'.length)
          : '';
      final artists = subtitle
          .split(RegExp(r',\u00A0|,\s*'))
          .map((a) => a.trim())
          .where((a) => a.isNotEmpty)
          .toList(growable: false);
      if (artists.isEmpty) {
        skipped++;
        continue;
      }
      final durationMs = (raw['duration'] as num?)?.toInt() ?? 0;

      tracks.add(
        SpotifyTrack(
          spotifyId: spotifyId,
          uri: uri,
          title: title,
          artists: List<String>.unmodifiable(artists),
          durationMs: durationMs,
        ),
      );
    }

    if (tracks.isEmpty) {
      throw const SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.emptyPlaylist,
        'Playlist contains no tracks.',
      );
    }

    return SpotifyPublicPlaylist(
      playlistId: link.playlistId,
      canonicalUrl: link.canonicalUrl,
      name: name.isNotEmpty ? name : 'Spotify Playlist',
      owner: owner.isNotEmpty ? owner : 'Spotify',
      coverUrl: coverUrl,
      totalCount: tracks.length,
      tracks: List<SpotifyTrack>.unmodifiable(tracks),
      skippedNonTrackCount: skipped,
      usedEmbedFallback: true,
    );
  }

  static Map<String, dynamic> decodeJsonMap(List<int> bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // Fall through.
    }
    throw const SpotifyPublicPlaylistException(
      SpotifyFetchErrorCode.unexpected,
      'Invalid JSON response from Spotify.',
    );
  }

  static SpotifyTrack? _parsePathfinderTrack(Map<String, dynamic> item) {
    final itemV2 = item['itemV2'] ?? item['item'] ?? item['track'];
    final dynamic rawData =
        itemV2 is Map<String, dynamic> ? (itemV2['data'] ?? itemV2) : null;
    if (rawData is! Map<String, dynamic>) return null;

    final typename = (rawData['__typename'] as String? ?? '').trim();
    if (typename == 'Episode' ||
        typename == 'NotFound' ||
        typename == 'RestrictedContent') {
      return null;
    }

    final isLocal = typename == 'LocalTrack';
    final uri = (rawData['uri'] as String? ?? '').trim();
    if (!isLocal && uri.isNotEmpty && !uri.startsWith('spotify:track:')) {
      return null;
    }

    final title = (rawData['name'] as String? ?? '').trim();
    if (title.isEmpty) return null;

    final artists = _extractArtists(rawData, isLocal: isLocal);
    if (artists.isEmpty) return null;

    final albumObj = rawData['albumOfTrack'] ?? rawData['album'];
    final album = albumObj is Map<String, dynamic>
        ? (albumObj['name'] as String? ?? '').trim()
        : '';

    final durationMs =
        ((rawData['trackDuration']?['totalMilliseconds'] as num?) ??
                (rawData['duration']?['totalMilliseconds'] as num?) ??
                (rawData['duration_ms'] as num?) ??
                0)
            .toInt();

    final artworkUrl = albumObj is Map<String, dynamic>
        ? _pickTrackArtwork(albumObj['coverArt'])
        : null;

    final isrc = (rawData['externalIds']?['isrc'] as String?)?.trim() ??
        (rawData['isrc'] as String?)?.trim();

    String spotifyId = '';
    if (uri.startsWith('spotify:track:')) {
      spotifyId = uri.substring('spotify:track:'.length);
    } else if (rawData['id'] is String) {
      spotifyId = (rawData['id'] as String).trim();
    }

    return SpotifyTrack(
      spotifyId: spotifyId,
      uri: uri,
      title: title,
      artists: List<String>.unmodifiable(artists),
      album: album,
      durationMs: durationMs,
      artworkUrl: artworkUrl,
      isrc: (isrc != null && isrc.isNotEmpty) ? isrc : null,
      isLocal: isLocal,
    );
  }

  static List<String> _extractArtists(
    Map<String, dynamic> data, {
    required bool isLocal,
  }) {
    final result = <String>[];
    if (isLocal) {
      final rawArtist = (data['artistName'] as String? ?? '').trim();
      if (rawArtist.isNotEmpty) {
        for (final part in rawArtist.split(RegExp(r'[,;]'))) {
          final cleaned = part.trim();
          if (cleaned.isNotEmpty) result.add(cleaned);
        }
      }
      if (result.isNotEmpty) return result;
    }

    final artistsNode = data['artists'];
    if (artistsNode is Map<String, dynamic>) {
      final items = artistsNode['items'] as List<dynamic>? ?? const [];
      for (final a in items) {
        if (a is! Map<String, dynamic>) continue;
        final name =
            (a['profile']?['name'] as String? ?? a['name'] as String? ?? '')
                .trim();
        if (name.isNotEmpty) result.add(name);
      }
    } else if (artistsNode is List<dynamic>) {
      for (final a in artistsNode) {
        if (a is! Map<String, dynamic>) continue;
        final name =
            (a['name'] as String? ?? a['profile']?['name'] as String? ?? '')
                .trim();
        if (name.isNotEmpty) result.add(name);
      }
    }
    return result;
  }

  static String? _pickPlaylistCover(dynamic imagesNode) {
    if (imagesNode is! Map<String, dynamic>) return null;
    final items = imagesNode['items'] as List<dynamic>? ?? const [];
    if (items.isEmpty) return null;
    final first = items.first;
    if (first is! Map<String, dynamic>) return null;
    final sources = first['sources'] as List<dynamic>? ?? const [];
    return _pickPreferredImageUrl(sources, minPreferredWidth: 200);
  }

  static String? _pickTrackArtwork(dynamic coverArtNode) {
    if (coverArtNode is! Map<String, dynamic>) return null;
    final sources = coverArtNode['sources'] as List<dynamic>? ?? const [];
    return _pickPreferredImageUrl(sources, minPreferredWidth: 200);
  }

  static String? _pickPreferredImageUrl(
    List<dynamic> sources, {
    required int minPreferredWidth,
  }) {
    String? firstUrl;
    String? bestUrl;
    int? bestWidth;

    for (final s in sources) {
      if (s is! Map<String, dynamic>) continue;
      final url = (s['url'] as String? ?? '').trim();
      if (url.isEmpty) continue;
      firstUrl ??= url;
      final width = (s['width'] as num?)?.toInt();
      if (width != null && width >= minPreferredWidth) {
        if (bestWidth == null || width < bestWidth) {
          bestWidth = width;
          bestUrl = url;
        }
      }
    }
    return bestUrl ?? firstUrl;
  }
}
