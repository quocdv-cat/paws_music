import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../../models/song.dart';
import '../../../repositories/song_repository.dart';
import '../youtube/youtube_music_service.dart';

const String kMusicDataProvider = '311synd.';

@immutable
class SongCredits {
  const SongCredits({
    required this.artists,
    required this.songwriters,
    required this.producers,
    this.dataProvider = kMusicDataProvider,
  });

  final List<String> artists;
  final List<String> songwriters;
  final List<String> producers;
  final String dataProvider;

  bool get hasSongwriters => songwriters.isNotEmpty;
  bool get hasProducers => producers.isNotEmpty;
}

class _RawTagCredits {
  const _RawTagCredits({
    this.artists = const [],
    this.songwriters = const [],
    this.producers = const [],
  });

  static const _RawTagCredits empty = _RawTagCredits();

  final List<String> artists;
  final List<String> songwriters;
  final List<String> producers;
}

typedef YtmDescriptionFetcher = Future<String?> Function(String videoId);

class SongCreditsService {
  SongCreditsService({
    http.Client? client,
    this.ytmDescriptionFetcher,
    bool? enableOnlineLookup,
    Duration? musicBrainzRequestInterval,
  })  : _ownsClient = client == null,
        _client = client ?? http.Client(),
        _enableOnlineLookup = enableOnlineLookup ??
            !Platform.environment.containsKey('FLUTTER_TEST'),
        _musicBrainzRequestInterval = musicBrainzRequestInterval ??
            (client == null
                ? const Duration(milliseconds: 1150)
                : Duration.zero);

  final bool _ownsClient;
  final http.Client _client;
  final YtmDescriptionFetcher? ytmDescriptionFetcher;
  final bool _enableOnlineLookup;
  final Duration _musicBrainzRequestInterval;
  YoutubeExplode? _ytClient;

  static const int _maxCacheEntries = 128;
  static const int _maxId3ReadBytes = 2 * 1024 * 1024;
  static const int _maxVorbisBlockBytes = 1024 * 1024;
  static const int _maxOggReadBytes = 256 * 1024;
  static const int _maxMp4ContainerBytes = 2 * 1024 * 1024;

  final LinkedHashMap<String, SongCredits> _cache = LinkedHashMap();
  final Map<String, Future<SongCredits>> _inFlight = {};
  Future<void> _mbThrottleChain = Future<void>.value();
  DateTime? _lastMbRequestAt;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
    _ytClient?.close();
    _ytClient = null;
  }

  /// Splits contributor lists separated by commas, `&`, `;`, `ft.`, `feat.`,
  /// `featuring`, or collaboration `x`, preserving order and avoiding blanks.
  static List<String> splitContributors(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return const [];
    final parts = trimmed
        .split(
          RegExp(
            r'\s*(?:,|&|;|\bft\.|\bft\b|\bfeat\.|\bfeat\b|\bfeaturing\b|\s+[x×]\s+)\s*',
            caseSensitive: false,
          ),
        )
        .map((e) => e.trim())
        .where(_isMeaningfulContributor)
        .toList();
    if (parts.isEmpty) {
      return _isMeaningfulContributor(trimmed) ? [trimmed] : const [];
    }
    return deduplicateNames(parts);
  }

  static bool _isMeaningfulContributor(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return false;
    final lower = s.toLowerCase();
    return lower != 'và' &&
        lower != 'and' &&
        lower != 'unknown' &&
        lower != 'unknown artist' &&
        lower != 'various artists' &&
        lower != 'youtube music' &&
        lower != 'n/a';
  }

  static List<String> deduplicateNames(Iterable<String> names) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in names) {
      final cleaned = raw.trim();
      if (!_isMeaningfulContributor(cleaned)) continue;
      final key = cleaned.toLowerCase();
      if (seen.add(key)) {
        out.add(cleaned);
      }
    }
    return List<String>.unmodifiable(out);
  }

  /// Fast synchronous extraction of verifiable credits from [song] metadata
  /// and explicit title/filename annotations (without fabricating writers/producers).
  static SongCredits extractImmediateCredits(Song song) {
    final artists = <String>[];
    final producers = <String>[];

    final splitArtist = splitContributors(song.artist);
    final dashInfo = _extractArtistAndTitleFromDash(song.title);
    final isGenericYtmArtist = YouTubeMusicService.isYouTubeSong(song) &&
        dashInfo != null &&
        (splitArtist.isEmpty ||
            !_titleMentionsArtist(song.title, song.artist));

    if (isGenericYtmArtist) {
      artists.addAll(splitContributors(dashInfo.artist));
    } else {
      artists.addAll(splitArtist);
    }

    // Explicit `prod. ...` inside title or filename is a direct factual credit.
    producers.addAll(extractProducersFromTitle(song.title));
    if (song.fileName.isNotEmpty && song.fileName != song.title) {
      producers.addAll(extractProducersFromTitle(song.fileName));
    }

    return SongCredits(
      artists: deduplicateNames(artists),
      songwriters: const [],
      producers: deduplicateNames(producers),
    );
  }

  static bool _titleMentionsArtist(String title, String artist) {
    final normalizedTitle = title.split('|').first.toLowerCase();
    final parts = splitContributors(artist);
    for (final p in parts) {
      if (normalizedTitle.contains(p.toLowerCase())) return true;
    }
    return false;
  }

  static ({String artist, String title})? _extractArtistAndTitleFromDash(
    String rawTitle,
  ) {
    final withoutPipe = rawTitle.split('|').first.trim();
    final match = RegExp(r'^(.+?)\s+[-–—]\s+(.+)$').firstMatch(withoutPipe);
    if (match == null) return null;
    final left = match.group(1)?.trim() ?? '';
    final right = match.group(2)?.trim() ?? '';
    if (!_isMeaningfulContributor(left) || right.isEmpty) return null;
    return (artist: left, title: right);
  }

  /// Extracts explicit producer credits annotated with `prod.`, `prod by`,
  /// or `produced by` in a track title or filename.
  static List<String> extractProducersFromTitle(String rawTitle) {
    final withoutExt =
        rawTitle.replaceFirst(RegExp(r'\.[a-zA-Z0-9]{2,5}$'), '').trim();
    final primarySegment = withoutExt.split('|').first.trim();
    final match = RegExp(
      r'\b(?:produced\s+by|prod\.?\s*by|prod\.?)\s+([^\(\[\]\)\|]+)',
      caseSensitive: false,
    ).firstMatch(primarySegment);
    if (match == null) return const [];
    final raw = (match.group(1) ?? '')
        .replaceAll(RegExp(r'[\)\]]+$'), '')
        .trim();
    return splitContributors(raw);
  }

  static String _cacheKey(Song song) =>
      '${song.id}|${song.title}|${song.artist}|${song.filePath}';

  void _putCache(String key, SongCredits value) {
    _cache.remove(key);
    while (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }

  /// Resolves accurate credits for [song] from local audio tags, title/filename
  /// annotations, YouTube Music descriptions (when applicable), and MusicBrainz.
  Future<SongCredits> resolveCredits(Song song) async {
    final key = _cacheKey(song);
    final cached = _cache.remove(key);
    if (cached != null) {
      _cache[key] = cached;
      return cached;
    }

    final existingFuture = _inFlight[key];
    if (existingFuture != null) {
      return existingFuture;
    }

    final future = _resolveInternal(song);
    _inFlight[key] = future;
    try {
      final result = await future;
      _putCache(key, result);
      return result;
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    }
  }

  Future<SongCredits> _resolveInternal(Song song) async {
    final immediate = extractImmediateCredits(song);
    final artists = <String>[...immediate.artists];
    final songwriters = <String>[];
    final producers = <String>[...immediate.producers];

    final isRemote = SongRepository.isRemoteOrContentUri(song.filePath);

    // 1. Local audio tags (ID3v2, FLAC VorbisComment, OGG/Opus, MP4)
    if (!isRemote && song.filePath.trim().isNotEmpty) {
      final tagCredits = await parseLocalAudioFile(song.filePath);
      if (tagCredits.artists.isNotEmpty && artists.isEmpty) {
        artists.addAll(tagCredits.artists);
      }
      songwriters.addAll(tagCredits.songwriters);
      producers.addAll(tagCredits.producers);
    }

    // 2. YouTube Music video description credit block
    final ytmVideoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (_enableOnlineLookup && ytmVideoId != null) {
      final desc = await _fetchYouTubeDescription(ytmVideoId);
      if (desc != null && desc.trim().isNotEmpty) {
        final descCredits = parseYouTubeDescription(desc);
        if (descCredits.artists.isNotEmpty) {
          artists.addAll(descCredits.artists);
        }
        songwriters.addAll(descCredits.songwriters);
        producers.addAll(descCredits.producers);
      }
    }

    // 3. MusicBrainz fallback when writers or producers are still incomplete
    if (_enableOnlineLookup &&
        song.format.toUpperCase() != 'RADIO' &&
        (songwriters.isEmpty || producers.isEmpty)) {
      final mbCredits = await lookupMusicBrainzCredits(
        title: _cleanTitleForLookup(song.title),
        artist: artists.isNotEmpty ? artists.first : song.artist,
        durationMs: song.duration > 0 ? song.duration : null,
      );
      songwriters.addAll(mbCredits.songwriters);
      producers.addAll(mbCredits.producers);
    }

    return SongCredits(
      artists: deduplicateNames(artists),
      songwriters: deduplicateNames(songwriters),
      producers: deduplicateNames(producers),
    );
  }

  Future<String?> _fetchYouTubeDescription(String videoId) async {
    try {
      final customFetcher = ytmDescriptionFetcher;
      if (customFetcher != null) {
        return await customFetcher(videoId).timeout(const Duration(seconds: 6));
      }
      _ytClient ??= YoutubeExplode();
      final video =
          await _ytClient!.videos.get(videoId).timeout(const Duration(seconds: 6));
      return video.description;
    } catch (_) {
      return null;
    }
  }

  /// Parses structured YouTube auto-generated ("Provided to YouTube by ...")
  /// or creator-authored description lines into accurate artist/writer/producer roles.
  static SongCredits parseYouTubeDescription(String description) {
    final artists = <String>[];
    final songwriters = <String>[];
    final producers = <String>[];

    final lines = const LineSplitter().convert(description);
    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final colonIdx = line.indexOf(':');
      if (colonIdx <= 0 || colonIdx >= line.length - 1) continue;

      final label = line.substring(0, colonIdx).trim().toLowerCase();
      final value = line.substring(colonIdx + 1).trim();
      if (value.isEmpty) continue;

      if (_matchesAnyLabel(label, const [
        'artist',
        'artists',
        'performer',
        'main artist',
        'featured artist',
        'associated performer',
        'vocals',
        'singer',
        'nghệ sĩ',
        'ca sĩ',
        'trình bày',
      ])) {
        artists.addAll(splitContributors(value));
      } else if (_matchesAnyLabel(label, const [
        'composer',
        'composers',
        'lyricist',
        'lyricists',
        'writer',
        'writers',
        'songwriter',
        'songwriters',
        'written by',
        'composer, lyricist',
        'music & lyrics',
        'lyrics',
        'music',
        'sáng tác',
        'nhạc sĩ',
        'lời',
        'tác giả',
      ])) {
        songwriters.addAll(splitContributors(value));
      } else if (_matchesAnyLabel(label, const [
        'producer',
        'producers',
        'produced by',
        'music producer',
        'beat',
        'beatmaker',
        'arranger',
        'nhà sản xuất',
        'sản xuất',
        'sản xuất âm nhạc',
      ])) {
        producers.addAll(splitContributors(value));
      }
    }

    return SongCredits(
      artists: deduplicateNames(artists),
      songwriters: deduplicateNames(songwriters),
      producers: deduplicateNames(producers),
    );
  }

  static bool _matchesAnyLabel(String label, List<String> candidates) {
    for (final c in candidates) {
      if (label == c || label.startsWith('$c ')) return true;
    }
    return false;
  }

  static String _cleanTitleForLookup(String rawTitle) {
    final dashSplit = _extractArtistAndTitleFromDash(rawTitle);
    final base = dashSplit?.title ?? rawTitle.split('|').first;
    return base
        .replaceAll(RegExp(r'\(Official.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\[Official.*?\]', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Lyrics.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Audio.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(Music Video.*?\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bprod\.?\s+by\b.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bprod\.\s*.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Queries MusicBrainz recording & work relations to accurately retrieve
  /// songwriters (`composer` / `lyricist` / `writer`) and `producer` credits.
  @visibleForTesting
  Future<SongCredits> lookupMusicBrainzCredits({
    required String title,
    required String artist,
    int? durationMs,
  }) async {
    final cleanTitle = title.trim();
    final cleanArtist =
        artist.replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '').trim();
    if (cleanTitle.isEmpty || !_isMeaningfulContributor(cleanArtist)) {
      return const SongCredits(artists: [], songwriters: [], producers: []);
    }

    const headers = {
      'User-Agent': 'PawsMusic/1.8.3 (https://github.com/quocdv-cat/paws_music)',
      'Accept': 'application/json',
    };

    try {
      final escapedTitle = cleanTitle.replaceAll('"', '');
      final escapedArtist = cleanArtist.replaceAll('"', '');
      final query = 'recording:"$escapedTitle" AND artist:"$escapedArtist"';
      final searchUri = Uri.https('musicbrainz.org', '/ws/2/recording/', {
        'query': query,
        'limit': '8',
        'fmt': 'json',
      });
      final searchResp = await _getMusicBrainz(searchUri, headers);
      if (searchResp == null || searchResp.statusCode != 200) {
        return const SongCredits(artists: [], songwriters: [], producers: []);
      }

      final searchJson = jsonDecode(searchResp.body);
      if (searchJson is! Map<String, dynamic>) {
        return const SongCredits(artists: [], songwriters: [], producers: []);
      }
      final recordings = searchJson['recordings'];
      if (recordings is! List || recordings.isEmpty) {
        return const SongCredits(artists: [], songwriters: [], producers: []);
      }

      final candidateMbids = _selectTopRecordingMbids(
        recordings,
        cleanTitle: cleanTitle,
        cleanArtist: cleanArtist,
        durationMs: durationMs,
        maxCandidates: 2,
      );
      if (candidateMbids.isEmpty) {
        return const SongCredits(artists: [], songwriters: [], producers: []);
      }

      for (final mbid in candidateMbids) {
        final detailUri = Uri.https('musicbrainz.org', '/ws/2/recording/$mbid', {
          'inc': 'artist-rels+work-rels+work-level-rels',
          'fmt': 'json',
        });
        final detailResp = await _getMusicBrainz(detailUri, headers);
        if (detailResp == null || detailResp.statusCode != 200) {
          continue;
        }

        final detailJson = jsonDecode(detailResp.body);
        if (detailJson is! Map<String, dynamic>) {
          continue;
        }

        final parsed = parseMusicBrainzRecordingDetail(detailJson);
        if (parsed.hasSongwriters || parsed.hasProducers) {
          return parsed;
        }
      }

      return const SongCredits(artists: [], songwriters: [], producers: []);
    } catch (_) {
      return const SongCredits(artists: [], songwriters: [], producers: []);
    }
  }

  Future<http.Response?> _getMusicBrainz(
    Uri uri,
    Map<String, String> headers,
  ) {
    final completer = Completer<http.Response?>();
    _mbThrottleChain = _mbThrottleChain.then((_) async {
      try {
        Future<http.Response> sendOnce() async {
          if (_musicBrainzRequestInterval > Duration.zero &&
              _lastMbRequestAt != null) {
            final elapsed = DateTime.now().difference(_lastMbRequestAt!);
            final remaining = _musicBrainzRequestInterval - elapsed;
            if (remaining > Duration.zero) {
              await Future<void>.delayed(remaining);
            }
          }
          try {
            return await _client
                .get(uri, headers: headers)
                .timeout(const Duration(seconds: 7));
          } finally {
            _lastMbRequestAt = DateTime.now();
          }
        }

        var response = await sendOnce();
        if (response.statusCode == 503 || response.statusCode == 429) {
          final retryDelay = _musicBrainzRequestInterval > Duration.zero
              ? const Duration(milliseconds: 1300)
              : Duration.zero;
          if (retryDelay > Duration.zero) {
            await Future<void>.delayed(retryDelay);
          }
          response = await sendOnce();
        }
        completer.complete(response);
      } catch (_) {
        completer.complete(null);
      }
    });
    return completer.future;
  }

  static List<String> _selectTopRecordingMbids(
    List<dynamic> recordings, {
    required String cleanTitle,
    required String cleanArtist,
    int? durationMs,
    int maxCandidates = 2,
  }) {
    final targetTitle = cleanTitle.toLowerCase();
    final targetArtist = cleanArtist.toLowerCase();

    final scored = <({String id, int rank})>[];

    for (final item in recordings) {
      if (item is! Map<String, dynamic>) continue;
      final id = (item['id'] as String?)?.trim();
      final recTitle = (item['title'] as String?)?.trim().toLowerCase() ?? '';
      if (id == null || id.isEmpty || recTitle.isEmpty) continue;

      final mbScore = (item['score'] as num?)?.toInt() ?? 0;
      if (mbScore < 70) continue;

      final titleMatches = recTitle == targetTitle ||
          recTitle.contains(targetTitle) ||
          targetTitle.contains(recTitle);
      if (!titleMatches) continue;

      var rank = mbScore;
      if (recTitle == targetTitle) {
        rank += 20;
      }
      final credits = item['artist-credit'];
      if (credits is List) {
        final joined = credits
            .whereType<Map<String, dynamic>>()
            .map((e) => (e['name'] as String? ?? '').toLowerCase())
            .join(' ');
        if (joined.contains(targetArtist) || targetArtist.contains(joined.trim())) {
          rank += 30;
        }
      }
      final length = (item['length'] as num?)?.toInt();
      if (durationMs != null && durationMs > 0 && length != null && length > 0) {
        final diffSec = (durationMs - length).abs() / 1000.0;
        if (diffSec <= 4.0) rank += 25;
      }
      if (item['video'] == true) {
        rank -= 40;
      }
      final disambiguation =
          ((item['disambiguation'] as String?) ?? '').toLowerCase();
      if (disambiguation.contains('live')) {
        rank -= 25;
      }

      scored.add((id: id, rank: rank));
    }

    scored.sort((a, b) => b.rank.compareTo(a.rank));
    final seen = <String>{};
    final result = <String>[];
    for (final entry in scored) {
      if (seen.add(entry.id)) {
        result.add(entry.id);
        if (result.length >= maxCandidates) break;
      }
    }
    return result;
  }

  /// Extracts producer & songwriter (composer/lyricist/writer) names from a
  /// MusicBrainz recording lookup payload with `artist-rels+work-rels+work-level-rels`.
  static SongCredits parseMusicBrainzRecordingDetail(
    Map<String, dynamic> detailJson,
  ) {
    final writers = <String>[];
    final producers = <String>[];

    void inspectRelations(dynamic relations) {
      if (relations is! List) return;
      for (final rel in relations) {
        if (rel is! Map<String, dynamic>) continue;
        final type = (rel['type'] as String?)?.trim().toLowerCase() ?? '';
        final artistObj = rel['artist'];
        final name = artistObj is Map<String, dynamic>
            ? (artistObj['name'] as String?)?.trim()
            : null;

        if (name != null && name.isNotEmpty) {
          if (type == 'producer' || type == 'co-producer') {
            producers.add(name);
          } else if (type == 'composer' ||
              type == 'lyricist' ||
              type == 'writer') {
            writers.add(name);
          }
        }

        final workObj = rel['work'];
        if (type == 'performance' && workObj is Map<String, dynamic>) {
          inspectRelations(workObj['relations']);
        }
      }
    }

    inspectRelations(detailJson['relations']);

    return SongCredits(
      artists: const [],
      songwriters: deduplicateNames(writers),
      producers: deduplicateNames(producers),
    );
  }

  // ---------------------------------------------------------------------------
  // Binary local audio metadata parsing (ID3v2, FLAC, OGG, MP4)
  // ---------------------------------------------------------------------------

  @visibleForTesting
  static Future<SongCredits> parseLocalAudioFile(String filePath) async {
    final raw = await _parseLocalAudioFileRaw(filePath);
    return SongCredits(
      artists: raw.artists,
      songwriters: raw.songwriters,
      producers: raw.producers,
    );
  }

  @visibleForTesting
  static Future<Uint8List?> Function(String uri)? contentHeaderReaderForTest;

  static const MethodChannel _mediaScannerChannel =
      MethodChannel('com.example.paws_music/media_scanner');

  static Future<_RawTagCredits> _parseLocalAudioFileRaw(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('ytm://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      return _RawTagCredits.empty;
    }

    if (trimmed.startsWith('content://')) {
      try {
        final slice = contentHeaderReaderForTest != null
            ? await contentHeaderReaderForTest!(trimmed)
            : await _mediaScannerChannel.invokeMethod<Uint8List>(
                'readContentHeader',
                <String, dynamic>{'uri': trimmed, 'maxBytes': 524288},
              );
        if (slice == null || slice.length < 12) return _RawTagCredits.empty;
        return slice.length >= 4096
            ? await Isolate.run(() => _parseBytes(slice))
            : _parseBytes(slice);
      } catch (_) {
        return _RawTagCredits.empty;
      }
    }

    final file = File(trimmed);
    if (!await file.exists()) {
      return _RawTagCredits.empty;
    }

    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.read);
      final fileLen = await raf.length();
      if (fileLen < 12) return _RawTagCredits.empty;

      final header = await raf.read(12);
      if (header.length < 12) return _RawTagCredits.empty;

      // 1. ID3v2
      if (header[0] == 0x49 && header[1] == 0x44 && header[2] == 0x33) {
        final tagSize = _readSynchsafeInt(header, 6);
        final totalBytes = math.min(fileLen, math.min(10 + tagSize, _maxId3ReadBytes + 10));
        if (totalBytes <= 10) return _RawTagCredits.empty;
        await raf.setPosition(0);
        final slice = await raf.read(totalBytes);
        return slice.length >= 4096
            ? await Isolate.run(() => _parseBytes(slice))
            : _parseBytes(slice);
      }

      // 2. FLAC
      if (header[0] == 0x66 &&
          header[1] == 0x4C &&
          header[2] == 0x61 &&
          header[3] == 0x43) {
        return await _readFlacMetadata(raf, fileLen);
      }

      // 3. OGG
      if (header[0] == 0x4F &&
          header[1] == 0x67 &&
          header[2] == 0x67 &&
          header[3] == 0x53) {
        final readLen = math.min(fileLen, _maxOggReadBytes);
        await raf.setPosition(0);
        final slice = await raf.read(readLen);
        return slice.length >= 4096
            ? await Isolate.run(() => _parseBytes(slice))
            : _parseBytes(slice);
      }

      // 4. MP4 / M4A
      if (header[4] == 0x66 &&
          header[5] == 0x74 &&
          header[6] == 0x79 &&
          header[7] == 0x70) {
        return await _readMp4Metadata(raf, fileLen);
      }

      return _RawTagCredits.empty;
    } catch (_) {
      return _RawTagCredits.empty;
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  static Future<_RawTagCredits> _readFlacMetadata(
    RandomAccessFile raf,
    int fileLen,
  ) async {
    var offset = 4;
    var blocksVisited = 0;
    while (offset + 4 <= fileLen && blocksVisited < 64) {
      blocksVisited++;
      await raf.setPosition(offset);
      final blockHdr = await raf.read(4);
      if (blockHdr.length < 4) break;
      final isLast = (blockHdr[0] & 0x80) != 0;
      final blockType = blockHdr[0] & 0x7F;
      final blockLen = (blockHdr[1] << 16) | (blockHdr[2] << 8) | blockHdr[3];
      final dataStart = offset + 4;
      if (dataStart + blockLen > fileLen) break;

      if (blockType == 4 && blockLen > 0 && blockLen <= _maxVorbisBlockBytes) {
        final blockBytes = await raf.read(blockLen);
        final acc = _TagCreditsAccumulator();
        _parseVorbisComments(blockBytes, 0, blockBytes.length, acc);
        return acc.build();
      }

      offset = dataStart + blockLen;
      if (isLast) break;
    }
    return _RawTagCredits.empty;
  }

  static Future<_RawTagCredits> _readMp4Metadata(
    RandomAccessFile raf,
    int fileLen,
  ) async {
    final ilstSlice = await _findMp4IlstSlice(raf, 0, fileLen, 0);
    if (ilstSlice == null) return _RawTagCredits.empty;
    final acc = _TagCreditsAccumulator();
    _parseMp4Ilst(ilstSlice, 0, ilstSlice.length, acc);
    return acc.build();
  }

  static Future<Uint8List?> _findMp4IlstSlice(
    RandomAccessFile raf,
    int start,
    int end,
    int depth,
  ) async {
    if (depth > 8) return null;
    var offset = start;
    var boxesVisited = 0;
    while (offset + 8 <= end && boxesVisited < 128) {
      boxesVisited++;
      await raf.setPosition(offset);
      final hdr = await raf.read(16);
      if (hdr.length < 8) break;
      var size = _readUint32BE(hdr, 0);
      final type = String.fromCharCodes(hdr.sublist(4, 8));
      var headerSize = 8;
      if (size == 1) {
        if (hdr.length < 16) break;
        size = _readUint64BE(hdr, 8);
        headerSize = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < headerSize || offset + size > end) break;

      final payloadStart = offset + headerSize;
      final payloadEnd = offset + size;

      if (type == 'ilst') {
        final len = payloadEnd - payloadStart;
        if (len <= 0 || len > _maxMp4ContainerBytes) return null;
        await raf.setPosition(payloadStart);
        return await raf.read(len);
      }

      if (type == 'moov' || type == 'udta') {
        final found =
            await _findMp4IlstSlice(raf, payloadStart, payloadEnd, depth + 1);
        if (found != null) return found;
      } else if (type == 'meta') {
        final childStart =
            payloadStart + 4 <= payloadEnd ? payloadStart + 4 : payloadStart;
        final found =
            await _findMp4IlstSlice(raf, childStart, payloadEnd, depth + 1);
        if (found != null) return found;
      }

      offset = payloadEnd;
    }
    return null;
  }

  static _RawTagCredits _parseBytes(Uint8List bytes) {
    if (bytes.length < 12) return _RawTagCredits.empty;
    if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) {
      return _parseId3v2(bytes);
    }
    if (bytes[0] == 0x66 &&
        bytes[1] == 0x4C &&
        bytes[2] == 0x61 &&
        bytes[3] == 0x43) {
      return _parseFlac(bytes);
    }
    if (bytes[0] == 0x4F &&
        bytes[1] == 0x67 &&
        bytes[2] == 0x67 &&
        bytes[3] == 0x53) {
      return _parseOgg(bytes);
    }
    if (bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final acc = _TagCreditsAccumulator();
      _walkMp4Container(bytes, 0, bytes.length, acc, 0);
      return acc.build();
    }
    return _RawTagCredits.empty;
  }

  static void _walkMp4Container(
    Uint8List bytes,
    int start,
    int end,
    _TagCreditsAccumulator acc,
    int depth,
  ) {
    if (depth > 8) return;
    var offset = start;
    var boxesVisited = 0;
    while (offset + 8 <= end && boxesVisited < 128) {
      boxesVisited++;
      var size = _readUint32BE(bytes, offset);
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      var headerSize = 8;
      if (size == 1) {
        if (offset + 16 > end) break;
        size = _readUint64BE(bytes, offset + 8);
        headerSize = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < headerSize || offset + size > end) break;

      final payloadStart = offset + headerSize;
      final payloadEnd = offset + size;

      if (type == 'ilst') {
        _parseMp4Ilst(bytes, payloadStart, payloadEnd, acc);
        return;
      } else if (type == 'moov' || type == 'udta') {
        _walkMp4Container(bytes, payloadStart, payloadEnd, acc, depth + 1);
      } else if (type == 'meta') {
        final childStart =
            payloadStart + 4 <= payloadEnd ? payloadStart + 4 : payloadStart;
        _walkMp4Container(bytes, childStart, payloadEnd, acc, depth + 1);
      }
      offset = payloadEnd;
    }
  }

  static _RawTagCredits _parseId3v2(Uint8List bytes) {
    final versionMajor = bytes[3];
    if (versionMajor < 2 || versionMajor > 4) return _RawTagCredits.empty;
    final flags = bytes[5];
    final tagSize = _readSynchsafeInt(bytes, 6);
    final tagEnd = math.min(bytes.length, 10 + tagSize);
    var offset = 10;

    if (versionMajor >= 3 && (flags & 0x40) != 0 && offset + 4 <= tagEnd) {
      final extSize = versionMajor == 4
          ? _readSynchsafeInt(bytes, offset)
          : _readUint32BE(bytes, offset);
      offset += versionMajor == 4 ? math.max(extSize, 6) : 4 + extSize;
    }

    final acc = _TagCreditsAccumulator();
    var framesVisited = 0;

    if (versionMajor == 2) {
      while (offset + 6 <= tagEnd && framesVisited < 256) {
        framesVisited++;
        if (bytes[offset] == 0) break;
        final frameId = String.fromCharCodes(bytes.sublist(offset, offset + 3));
        final frameSize = (bytes[offset + 3] << 16) |
            (bytes[offset + 4] << 8) |
            bytes[offset + 5];
        offset += 6;
        if (frameSize <= 0 || offset + frameSize > tagEnd) break;
        final payload = bytes.sublist(offset, offset + frameSize);
        offset += frameSize;

        if (frameId == 'TP1' || frameId == 'TCM' || frameId == 'TXT') {
          final text = _decodeId3TextFrame(payload);
          if (frameId == 'TP1') acc.addArtists(text);
          if (frameId == 'TCM' || frameId == 'TXT') acc.addSongwriters(text);
        } else if (frameId == 'IPL') {
          final pairs = _decodeId3StringList(payload);
          _consumeInvolvedPairs(pairs, acc);
        } else if (frameId == 'TXX') {
          final pair = _decodeId3Txxx(payload);
          if (pair != null) acc.addNamedTag(pair.key, pair.value);
        }
      }
      return acc.build();
    }

    while (offset + 10 <= tagEnd && framesVisited < 512) {
      framesVisited++;
      if (bytes[offset] == 0) break;
      final frameId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final frameSize = versionMajor == 4
          ? _readSynchsafeInt(bytes, offset + 4)
          : _readUint32BE(bytes, offset + 4);
      final frameFlags = (bytes[offset + 8] << 8) | bytes[offset + 9];
      offset += 10;
      if (frameSize <= 0 || offset + frameSize > tagEnd) break;

      var payloadStart = offset;
      final payloadEnd = offset + frameSize;
      offset = payloadEnd;

      if (versionMajor == 4 && (frameFlags & 0x000F) != 0) continue;
      if (versionMajor == 3 && (frameFlags & 0x00C0) != 0) continue;
      if (payloadStart >= payloadEnd) continue;

      final payload = bytes.sublist(payloadStart, payloadEnd);
      if (frameId == 'TPE1') {
        acc.addArtists(_decodeId3TextFrame(payload));
      } else if (frameId == 'TCOM' || frameId == 'TEXT') {
        acc.addSongwriters(_decodeId3TextFrame(payload));
      } else if (frameId == 'TIPL' || frameId == 'IPLS') {
        final pairs = _decodeId3StringList(payload);
        _consumeInvolvedPairs(pairs, acc);
      } else if (frameId == 'TXXX') {
        final pair = _decodeId3Txxx(payload);
        if (pair != null) acc.addNamedTag(pair.key, pair.value);
      }
    }

    return acc.build();
  }

  static void _consumeInvolvedPairs(
    List<String> items,
    _TagCreditsAccumulator acc,
  ) {
    for (var i = 0; i + 1 < items.length; i += 2) {
      final role = items[i].trim().toLowerCase();
      final person = items[i + 1].trim();
      if (person.isEmpty) continue;
      if (role.contains('producer')) {
        acc.addProducers(person);
      } else if (role.contains('composer') ||
          role.contains('lyricist') ||
          role.contains('writer') ||
          role.contains('songwriter')) {
        acc.addSongwriters(person);
      }
    }
  }

  static String _decodeId3TextFrame(Uint8List payload) {
    if (payload.length <= 1) return '';
    final encoding = payload[0];
    return _decodeEncodedBytes(encoding, payload.sublist(1))
        .replaceAll('\u0000', ', ');
  }

  static List<String> _decodeId3StringList(Uint8List payload) {
    if (payload.length <= 1) return const [];
    final encoding = payload[0];
    final decoded = _decodeEncodedBytes(encoding, payload.sublist(1));
    return decoded
        .split('\u0000')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  static ({String key, String value})? _decodeId3Txxx(Uint8List payload) {
    if (payload.length <= 1) return null;
    final encoding = payload[0];
    final content = payload.sublist(1);
    final isUtf16 = encoding == 1 || encoding == 2;

    if (isUtf16) {
      var sepIdx = -1;
      for (var i = 0; i + 1 < content.length; i += 2) {
        if (content[i] == 0 && content[i + 1] == 0) {
          sepIdx = i;
          break;
        }
      }
      if (sepIdx < 0) return null;
      final key = _decodeEncodedBytes(encoding, content.sublist(0, sepIdx));
      final valStart = sepIdx + 2;
      if (valStart >= content.length) return null;
      final value = _decodeEncodedBytes(encoding, content.sublist(valStart));
      return (key: key.trim(), value: value.trim());
    }

    final sepIdx = content.indexOf(0);
    if (sepIdx < 0) return null;
    final key = _decodeEncodedBytes(encoding, content.sublist(0, sepIdx));
    final valStart = sepIdx + 1;
    if (valStart >= content.length) return null;
    final value = _decodeEncodedBytes(encoding, content.sublist(valStart));
    return (key: key.trim(), value: value.trim());
  }

  static String _decodeEncodedBytes(int encoding, Uint8List data) {
    if (data.isEmpty) return '';
    switch (encoding) {
      case 0:
        return latin1.decode(data, allowInvalid: true).trim();
      case 3:
        return utf8.decode(data, allowMalformed: true).trim();
      case 1:
      case 2:
        final isLittleEndian = encoding == 1 &&
            data.length >= 2 &&
            data[0] == 0xFF &&
            data[1] == 0xFE;
        final hasBom = data.length >= 2 &&
            ((data[0] == 0xFF && data[1] == 0xFE) ||
                (data[0] == 0xFE && data[1] == 0xFF));
        final start = hasBom ? 2 : 0;
        final codeUnits = <int>[];
        for (var i = start; i + 1 < data.length; i += 2) {
          final cu = isLittleEndian
              ? (data[i] | (data[i + 1] << 8))
              : ((data[i] << 8) | data[i + 1]);
          codeUnits.add(cu);
        }
        return String.fromCharCodes(codeUnits).trim();
      default:
        return utf8.decode(data, allowMalformed: true).trim();
    }
  }

  static _RawTagCredits _parseFlac(Uint8List bytes) {
    var offset = 4;
    var blocksVisited = 0;
    final acc = _TagCreditsAccumulator();
    while (offset + 4 <= bytes.length && blocksVisited < 64) {
      blocksVisited++;
      final isLast = (bytes[offset] & 0x80) != 0;
      final blockType = bytes[offset] & 0x7F;
      final blockLen = (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          bytes[offset + 3];
      final dataStart = offset + 4;
      if (dataStart + blockLen > bytes.length) break;

      if (blockType == 4) {
        _parseVorbisComments(bytes, dataStart, dataStart + blockLen, acc);
        return acc.build();
      }
      offset = dataStart + blockLen;
      if (isLast) break;
    }
    return _RawTagCredits.empty;
  }

  static _RawTagCredits _parseOgg(Uint8List bytes) {
    final acc = _TagCreditsAccumulator();
    for (var i = 0; i + 8 < bytes.length; i++) {
      if (bytes[i] == 0x03 &&
          bytes[i + 1] == 0x76 &&
          bytes[i + 2] == 0x6F &&
          bytes[i + 3] == 0x72 &&
          bytes[i + 4] == 0x62 &&
          bytes[i + 5] == 0x69 &&
          bytes[i + 6] == 0x73) {
        _parseVorbisComments(bytes, i + 7, bytes.length, acc);
        return acc.build();
      }
      if (i + 8 < bytes.length &&
          bytes[i] == 0x4F &&
          bytes[i + 1] == 0x70 &&
          bytes[i + 2] == 0x75 &&
          bytes[i + 3] == 0x73 &&
          bytes[i + 4] == 0x54 &&
          bytes[i + 5] == 0x61 &&
          bytes[i + 6] == 0x67 &&
          bytes[i + 7] == 0x73) {
        _parseVorbisComments(bytes, i + 8, bytes.length, acc);
        return acc.build();
      }
    }
    return _RawTagCredits.empty;
  }

  static void _parseVorbisComments(
    Uint8List bytes,
    int start,
    int end,
    _TagCreditsAccumulator acc,
  ) {
    if (start + 8 > end) return;
    final vendorLen = _readUint32LE(bytes, start);
    if (vendorLen < 0 || start + 4 + vendorLen + 4 > end) return;
    var offset = start + 4 + vendorLen;
    final commentCount = _readUint32LE(bytes, offset);
    offset += 4;
    if (commentCount < 0 || commentCount > 2048) return;

    for (var i = 0; i < commentCount; i++) {
      if (offset + 4 > end) break;
      final len = _readUint32LE(bytes, offset);
      offset += 4;
      if (len < 0 || offset + len > end) break;
      final comment = utf8.decode(
        bytes.sublist(offset, offset + len),
        allowMalformed: true,
      );
      offset += len;
      final eq = comment.indexOf('=');
      if (eq <= 0) continue;
      final key = comment.substring(0, eq).trim();
      final value = comment.substring(eq + 1).trim();
      acc.addNamedTag(key, value);
    }
  }

  static void _parseMp4Ilst(
    Uint8List bytes,
    int start,
    int end,
    _TagCreditsAccumulator acc,
  ) {
    var offset = start;
    var itemsVisited = 0;
    while (offset + 8 <= end && itemsVisited < 256) {
      itemsVisited++;
      final size = _readUint32BE(bytes, offset);
      if (size < 8 || offset + size > end) break;
      final atomBytes = bytes.sublist(offset + 4, offset + 8);
      final atomLatin1 = latin1.decode(atomBytes);
      final itemStart = offset + 8;
      final itemEnd = offset + size;

      if (atomLatin1 == '----') {
        String? fieldName;
        String? fieldValue;
        var sub = itemStart;
        var subVisited = 0;
        while (sub + 8 <= itemEnd && subVisited < 16) {
          subVisited++;
          final subSize = _readUint32BE(bytes, sub);
          if (subSize < 8 || sub + subSize > itemEnd) break;
          final subType = latin1.decode(bytes.sublist(sub + 4, sub + 8));
          if (subType == 'name' && sub + 12 <= sub + subSize) {
            fieldName = utf8.decode(
              bytes.sublist(sub + 12, sub + subSize),
              allowMalformed: true,
            );
          } else if (subType == 'data' && sub + 16 <= sub + subSize) {
            fieldValue = utf8.decode(
              bytes.sublist(sub + 16, sub + subSize),
              allowMalformed: true,
            );
          }
          sub += subSize;
        }
        if (fieldName != null && fieldValue != null) {
          acc.addNamedTag(fieldName, fieldValue);
        }
      } else if (atomLatin1 == '©ART' || atomLatin1 == '©wrt') {
        var sub = itemStart;
        var subVisited = 0;
        while (sub + 8 <= itemEnd && subVisited < 8) {
          subVisited++;
          final subSize = _readUint32BE(bytes, sub);
          if (subSize < 8 || sub + subSize > itemEnd) break;
          final subType = latin1.decode(bytes.sublist(sub + 4, sub + 8));
          if (subType == 'data' && sub + 16 <= sub + subSize) {
            final value = utf8.decode(
              bytes.sublist(sub + 16, sub + subSize),
              allowMalformed: true,
            );
            if (atomLatin1 == '©ART') acc.addArtists(value);
            if (atomLatin1 == '©wrt') acc.addSongwriters(value);
          }
          sub += subSize;
        }
      }

      offset = itemEnd;
    }
  }

  static int _readSynchsafeInt(Uint8List b, int o) =>
      ((b[o] & 0x7F) << 21) |
      ((b[o + 1] & 0x7F) << 14) |
      ((b[o + 2] & 0x7F) << 7) |
      (b[o + 3] & 0x7F);

  static int _readUint32BE(Uint8List b, int o) =>
      (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

  static int _readUint64BE(Uint8List b, int o) =>
      (b[o] << 56) |
      (b[o + 1] << 48) |
      (b[o + 2] << 40) |
      (b[o + 3] << 32) |
      (b[o + 4] << 24) |
      (b[o + 5] << 16) |
      (b[o + 6] << 8) |
      b[o + 7];

  static int _readUint32LE(Uint8List b, int o) =>
      b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
}

class _TagCreditsAccumulator {
  final List<String> _artists = [];
  final List<String> _songwriters = [];
  final List<String> _producers = [];

  void addArtists(String raw) {
    _artists.addAll(SongCreditsService.splitContributors(raw));
  }

  void addSongwriters(String raw) {
    _songwriters.addAll(SongCreditsService.splitContributors(raw));
  }

  void addProducers(String raw) {
    _producers.addAll(SongCreditsService.splitContributors(raw));
  }

  void addNamedTag(String rawKey, String rawValue) {
    final key = rawKey.trim().toUpperCase();
    if (key.isEmpty || rawValue.trim().isEmpty) return;

    if (key == 'ARTIST' || key == 'PERFORMER') {
      addArtists(rawValue);
    } else if (key == 'COMPOSER' ||
        key == 'WRITER' ||
        key == 'LYRICIST' ||
        key == 'SONGWRITER' ||
        key == 'COMPOSERS' ||
        key == 'WRITERS') {
      addSongwriters(rawValue);
    } else if (key == 'PRODUCER' ||
        key == 'PRODUCERS' ||
        key == 'PRODUCED BY') {
      addProducers(rawValue);
    }
  }

  _RawTagCredits build() => _RawTagCredits(
        artists: SongCreditsService.deduplicateNames(_artists),
        songwriters: SongCreditsService.deduplicateNames(_songwriters),
        producers: SongCreditsService.deduplicateNames(_producers),
      );
}
