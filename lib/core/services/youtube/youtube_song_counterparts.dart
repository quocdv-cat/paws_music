import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../models/song.dart';

/// Resolves "Song counterparts": swaps Music Video items in a personal
/// YouTube Music playlist for their studio audio (`ATV`) song equivalent.
///
/// * Pure, side-effect-free matching engine ([findBestStudioAudioMatch],
///   [computeMatchScore]).
/// * Persistent JSON cache (`ytm_song_counterparts_v1.json`) holding both hits
///   and misses (bounded size + TTL) so reopening a playlist is instant.
/// * Reverse mapping (`counterpartVideoId -> originalVideoId`, per playlist and
///   global) so library mutations always target the original track.
///
/// Never logs cookies/secrets; strictly fail-safe (errors keep the original
/// track). Disk access is skipped under `FLUTTER_TEST` unless a cache
/// directory/file is injected or [allowInTest] is true.
class YouTubeSongCounterpartsService {
  YouTubeSongCounterpartsService({
    this.cacheDirectoryProvider,
    File? cacheFile,
    DateTime Function()? nowFn,
    this.hitTtl = const Duration(days: 30),
    this.missTtl = const Duration(days: 7),
    this.maxEntries = 2000,
    this.maxSearchesPerCall = 200,
    this.searchConcurrency = 4,
    this.allowInTest = false,
  })  : _injectedCacheFile = cacheFile,
        _nowFn = nowFn ?? DateTime.now;

  static const String cacheFileName = 'ytm_song_counterparts_v1.json';
  static const int cacheVersion = 1;

  /// Maximum |candidate.duration - musicVideo.duration| in milliseconds.
  static const int maxDurationDeltaMs = 15000;

  /// Minimum normalized-title similarity (0..1) for a counterpart match.
  static const double minTitleSimilarity = 0.85;

  final Future<Directory> Function()? cacheDirectoryProvider;
  final File? _injectedCacheFile;
  final DateTime Function() _nowFn;
  final Duration hitTtl;
  final Duration missTtl;
  final int maxEntries;
  final int maxSearchesPerCall;
  final int searchConcurrency;
  final bool allowInTest;

  final Map<String, _CounterpartEntry> _entries = {};
  final Map<String, Map<String, String>> _reverseByPlaylist = {};
  final Map<String, String> _reverseGlobal = {};
  Future<void>? _loading;
  bool _loaded = false;
  bool _dirty = false;
  Future<void> _writeChain = Future<void>.value();

  bool get _diskEnabled {
    if (_injectedCacheFile != null || cacheDirectoryProvider != null) {
      return true;
    }
    return allowInTest || !Platform.environment.containsKey('FLUTTER_TEST');
  }

  @visibleForTesting
  int get cachedEntryCountForTest => _entries.length;

  // ==================== Pure matching engine ====================

  static final RegExp _bracketGroup = RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]');
  static final RegExp _noiseWords = RegExp(
    r'\b(official|music|video|videoclip|clip|mv|m\/v|lyrics?|lyric|audio|'
    r'visuali[sz]er|visualizer|4k|8k|hd|hq|1080p|720p|remastered|remaster|'
    r'explicit|clean|full|version|topic)\b',
  );
  static final RegExp _featSplit = RegExp(
    r'\s*[\(\[]?\s*\b(?:feat|ft|featuring)\b\.?\s.*$',
    caseSensitive: false,
  );
  static final RegExp _nonWord = RegExp(r'[^\p{L}\p{N}\s]', unicode: true);
  static final RegExp _spaces = RegExp(r'\s+');
  static final RegExp _versionWords = RegExp(
    r'\b(remix|live|acoustic|instrumental|karaoke|cover|sped up|slowed|'
    r'reverb|nightcore|demo|unplugged|session|mashup|edit)\b',
  );

  static const Map<String, String> _foldMap = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ă': 'a',
    'ạ': 'a', 'ả': 'a', 'ấ': 'a', 'ầ': 'a', 'ẩ': 'a', 'ẫ': 'a', 'ậ': 'a',
    'ắ': 'a', 'ằ': 'a', 'ẳ': 'a', 'ẵ': 'a', 'ặ': 'a',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e',
    'ế': 'e', 'ề': 'e', 'ể': 'e', 'ễ': 'e', 'ệ': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ị': 'i', 'ỉ': 'i', 'ĩ': 'i',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ơ': 'o',
    'ọ': 'o', 'ỏ': 'o', 'ố': 'o', 'ồ': 'o', 'ổ': 'o', 'ỗ': 'o', 'ộ': 'o',
    'ớ': 'o', 'ờ': 'o', 'ở': 'o', 'ỡ': 'o', 'ợ': 'o',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ư': 'u', 'ụ': 'u', 'ủ': 'u',
    'ũ': 'u', 'ứ': 'u', 'ừ': 'u', 'ử': 'u', 'ữ': 'u', 'ự': 'u',
    'ý': 'y', 'ỳ': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y', 'ÿ': 'y',
    'ç': 'c', 'ñ': 'n', 'đ': 'd', 'ß': 'ss',
  };

  static String _fold(String input) {
    final lower = input.toLowerCase();
    final buf = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      buf.write(_foldMap[ch] ?? ch);
    }
    return buf.toString();
  }

  static String _squash(String s) =>
      s.replaceAll(_nonWord, ' ').replaceAll(_spaces, ' ').trim();

  /// Lowercases and strips Music-Video noise (`(Official Music Video)`,
  /// `[Official MV]`, `(Lyric Video)`, `(4K)`, `ft./feat.` credits, ...).
  /// Version markers such as `remix` / `live` are intentionally preserved.
  static String normalizeTitle(String title) {
    var s = _fold(title);
    s = s.replaceAllMapped(_bracketGroup, (m) {
      final inner = m.group(0)!;
      final stripped = _squash(inner.replaceAll(_noiseWords, ' '));
      final hasFeat = RegExp(r'\b(feat|ft|featuring)\b').hasMatch(inner);
      // Drop bracket groups that only contain noise (or feat credits).
      if (stripped.isEmpty || hasFeat) return ' ';
      return inner;
    });
    s = s.replaceAll(_featSplit, '');
    // "Song - Official Video" / "Song | Official MV" tails.
    s = s.replaceAllMapped(
      RegExp(r'\s[-|–—:]\s*([^-|–—:]*)$'),
      (m) {
        final tail = m.group(1) ?? '';
        final rest = _squash(tail.replaceAll(_noiseWords, ' '));
        return rest.isEmpty ? '' : m.group(0)!;
      },
    );
    s = s.replaceAll(_noiseWords, ' ');
    return _squash(s);
  }

  /// Normalizes an artist/channel string (strips `VEVO`, `- Topic`,
  /// `Official`, accents, punctuation).
  static String normalizeArtist(String artist) {
    var s = _fold(artist);
    s = s.replaceAll(RegExp(r'\s-\s*topic\b'), ' ');
    s = s.replaceAll(RegExp(r'vevo\b'), ' ');
    s = s.replaceAll(RegExp(r'\b(official|channel|music)\b'), ' ');
    return _squash(s);
  }

  static List<String> _artistTokens(String artist) {
    final parts = _fold(artist).split(
      RegExp(r'\s*(?:,|&|/|;|\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bx\b|\band\b)\s*'),
    );
    final out = <String>[];
    for (final part in parts) {
      final n = normalizeArtist(part);
      if (n.isNotEmpty) out.add(n);
    }
    return out;
  }

  /// True when the two artist strings share at least one normalized artist
  /// (exact, compacted, or substring match for names >= 3 chars).
  static bool artistsMatch(String a, String b) {
    final ta = _artistTokens(a);
    final tb = _artistTokens(b);
    if (ta.isEmpty || tb.isEmpty) return false;
    final fullA = normalizeArtist(a);
    final fullB = normalizeArtist(b);
    bool eq(String x, String y) {
      if (x == y) return true;
      final cx = x.replaceAll(' ', '');
      final cy = y.replaceAll(' ', '');
      if (cx.isEmpty || cy.isEmpty) return false;
      if (cx == cy) return true;
      if (cx.length >= 3 && cy.length >= 3) {
        return cx.contains(cy) || cy.contains(cx);
      }
      return false;
    }

    if (eq(fullA, fullB)) return true;
    for (final x in ta) {
      for (final y in tb) {
        if (eq(x, y)) return true;
      }
    }
    return false;
  }

  /// Normalized Levenshtein similarity in `0..1`.
  static double stringSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    final la = a.length;
    final lb = b.length;
    var prev = List<int>.generate(lb + 1, (j) => j);
    for (var i = 1; i <= la; i++) {
      final cur = List<int>.filled(lb + 1, 0);
      cur[0] = i;
      for (var j = 1; j <= lb; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        cur[j] = math.min(
          math.min(cur[j - 1] + 1, prev[j] + 1),
          prev[j - 1] + cost,
        );
      }
      prev = cur;
    }
    return 1.0 - prev[lb] / math.max(la, lb);
  }

  static String _stripArtistPrefix(String title, String artist) {
    final a = normalizeArtist(artist);
    if (a.isEmpty) return title;
    if (title.startsWith('$a ') && title.length > a.length + 1) {
      return title.substring(a.length + 1).trim();
    }
    return title;
  }

  static Set<String> _versionMarkers(String normalizedTitle) =>
      _versionWords.allMatches(normalizedTitle).map((m) => m.group(0)!).toSet();

  static double _titleSimilarity(Song mv, Song candidate) {
    final tMv = _stripArtistPrefix(normalizeTitle(mv.title), mv.artist);
    final tCand =
        _stripArtistPrefix(normalizeTitle(candidate.title), candidate.artist);
    if (tMv.isEmpty || tCand.isEmpty) return 0.0;
    final vMv = _versionMarkers(tMv);
    final vCand = _versionMarkers(tCand);
    if (vMv.length != vCand.length || !vMv.containsAll(vCand)) return 0.0;
    return stringSimilarity(tMv, tCand);
  }

  /// Match score in `0..1`, or `0.0` when ANY hard gate fails: title
  /// similarity `< minTitleSimilarity`, no artist overlap, a duration delta
  /// above 15 s (when both are known), or an identical videoId.
  static double computeMatchScore(Song mvTrack, Song candidate) {
    if (_videoIdOf(mvTrack) == _videoIdOf(candidate)) return 0.0;
    final titleSim = _titleSimilarity(mvTrack, candidate);
    if (titleSim < minTitleSimilarity) return 0.0;
    if (!artistsMatch(mvTrack.artist, candidate.artist)) return 0.0;

    double durationScore;
    if (mvTrack.duration > 0 && candidate.duration > 0) {
      final delta = (candidate.duration - mvTrack.duration).abs();
      if (delta > maxDurationDeltaMs) return 0.0;
      durationScore = 1.0 - delta / (maxDurationDeltaMs * 2);
    } else {
      // Unknown duration: only trust (near-)exact titles.
      if (titleSim < 0.95) return 0.0;
      durationScore = 0.5;
    }

    final exactArtist =
        normalizeArtist(mvTrack.artist) == normalizeArtist(candidate.artist);
    final artistScore = exactArtist ? 1.0 : 0.8;
    return 0.6 * titleSim + 0.25 * artistScore + 0.15 * durationScore;
  }

  /// Picks the best studio-audio counterpart for [mvTrack] among [candidates],
  /// or `null` (keep the original Music Video) when nothing is confident.
  static Song? findBestStudioAudioMatch(Song mvTrack, List<Song> candidates) {
    Song? best;
    var bestScore = 0.0;
    for (final candidate in candidates) {
      final score = computeMatchScore(mvTrack, candidate);
      if (score > bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    return best;
  }

  /// Search query used to locate the studio song for [mvTrack].
  static String buildSearchQuery(Song mvTrack) {
    final title = _stripArtistPrefix(normalizeTitle(mvTrack.title), mvTrack.artist);
    final artist = normalizeArtist(mvTrack.artist);
    return '$title $artist'.trim();
  }

  static String _videoIdOf(Song song) => normalizeVideoId(song.id);

  /// Strips `ytm_` / `ytm://` prefixes down to the raw videoId.
  static String normalizeVideoId(String idOrPath) {
    final t = idOrPath.trim();
    if (t.startsWith('ytm://')) return t.substring(6);
    if (t.startsWith('ytm_')) return t.substring(4);
    return t;
  }

  static String _playlistKey(String playlistId) {
    final t = playlistId.trim();
    return t.startsWith('VL') ? t.substring(2) : t;
  }

  // ==================== Reverse mapping ====================

  /// Returns the original (Music Video) videoId for a counterpart
  /// [songOrVideoId] (a `ytm_...` song id or raw videoId), preferring the
  /// per-playlist mapping and falling back to the global one. `null` when the
  /// id is not a known counterpart.
  String? originalVideoIdFor(String playlistId, String songOrVideoId) {
    final vid = normalizeVideoId(songOrVideoId);
    if (vid.isEmpty) return null;
    return _reverseByPlaylist[_playlistKey(playlistId)]?[vid] ??
        _reverseGlobal[vid];
  }

  /// Per-playlist only (no global fallback).
  String? originalVideoIdForPlaylistOnly(
    String playlistId,
    String songOrVideoId,
  ) {
    final vid = normalizeVideoId(songOrVideoId);
    return _reverseByPlaylist[_playlistKey(playlistId)]?[vid];
  }

  void _recordReverse(String playlistId, String counterpart, String original) {
    _reverseByPlaylist
        .putIfAbsent(_playlistKey(playlistId), () => <String, String>{})[counterpart] =
        original;
    _reverseGlobal[counterpart] = original;
  }

  // ==================== Resolution ====================

  /// Swaps Music Video tracks in [tracks] (ids in [musicVideoIds]) for their
  /// studio-audio counterparts. Returns [tracks] unchanged when `!enabled`.
  ///
  /// * Tracks in [locallyDownloadedVideoIds] are never swapped.
  /// * Hits and misses are cached (memory + disk); only uncached tracks cost a
  ///   [searchSongs] call, and a failed search is not cached (retried later).
  Future<List<Song>> resolvePlaylistCounterparts({
    required String playlistId,
    required List<Song> tracks,
    required Set<String> musicVideoIds,
    required Set<String> locallyDownloadedVideoIds,
    required Future<List<Song>> Function(String query) searchSongs,
    bool enabled = true,
  }) async {
    if (!enabled || tracks.isEmpty || musicVideoIds.isEmpty) return tracks;
    try {
      await ensureLoaded();
      final mvIds = musicVideoIds.map(normalizeVideoId).toSet();
      final downloaded = locallyDownloadedVideoIds.map(normalizeVideoId).toSet();
      final presentIds = tracks.map(_videoIdOf).toSet();
      final now = _nowFn();

      final pending = <Song>[];
      for (final track in tracks) {
        final vid = _videoIdOf(track);
        if (!mvIds.contains(vid) || downloaded.contains(vid)) continue;
        final entry = _entries[vid];
        if (entry != null && !_isExpired(entry, now)) continue;
        if (entry != null) {
          _entries.remove(vid);
          _dirty = true;
        }
        pending.add(track);
      }

      final toSearch = pending.length <= maxSearchesPerCall
          ? pending
          : pending.sublist(0, maxSearchesPerCall);
      final width = math.max(1, searchConcurrency);
      for (var i = 0; i < toSearch.length; i += width) {
        final batch = toSearch.skip(i).take(width);
        await Future.wait(batch.map((mv) async {
          try {
            final candidates = await searchSongs(buildSearchQuery(mv));
            final match = findBestStudioAudioMatch(mv, candidates);
            _entries[_videoIdOf(mv)] = _CounterpartEntry(
              cachedAt: _nowFn(),
              song: match,
            );
            _dirty = true;
          } catch (_) {
            // Transient failure: keep the original track, retry next open.
          }
        }));
      }
      if (_dirty) await _persist();

      final result = <Song>[];
      final emitted = <String>{};
      for (final track in tracks) {
        final vid = _videoIdOf(track);
        Song out = track;
        if (mvIds.contains(vid) && !downloaded.contains(vid)) {
          final counterpart = _entries[vid]?.song;
          if (counterpart != null) {
            final cid = _videoIdOf(counterpart);
            // Never create duplicates inside the same playlist view.
            if (cid != vid && !presentIds.contains(cid) && emitted.add(cid)) {
              out = counterpart.album.trim().isEmpty &&
                      track.album.trim().isNotEmpty
                  ? counterpart.copyWith(album: track.album)
                  : counterpart;
              _recordReverse(playlistId, cid, vid);
            }
          }
        }
        result.add(out);
      }
      return result;
    } catch (_) {
      return tracks;
    }
  }

  bool _isExpired(_CounterpartEntry e, DateTime now) {
    final ttl = e.song == null ? missTtl : hitTtl;
    return now.difference(e.cachedAt) > ttl;
  }

  // ==================== Disk cache ====================

  Future<File?> _resolveFile() async {
    if (_injectedCacheFile != null) return _injectedCacheFile;
    if (!_diskEnabled) return null;
    try {
      final dir = cacheDirectoryProvider != null
          ? await cacheDirectoryProvider!()
          : await getApplicationSupportDirectory();
      return File(p.join(dir.path, cacheFileName));
    } catch (_) {
      return null;
    }
  }

  /// Lazily loads the disk cache once (safe to call repeatedly).
  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final file = await _resolveFile();
      if (file != null && await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic> &&
            decoded['version'] == cacheVersion &&
            decoded['entries'] is Map) {
          final now = _nowFn();
          (decoded['entries'] as Map).forEach((key, value) {
            if (key is! String || value is! Map) return;
            final entry = _CounterpartEntry.tryParse(
              Map<String, dynamic>.from(value),
            );
            if (entry == null || _isExpired(entry, now)) return;
            _entries[key] = entry;
          });
          _trim();
        }
      }
    } catch (_) {
      // Corrupt/unreadable cache: start empty.
    }
    _entries.forEach((original, entry) {
      final song = entry.song;
      if (song != null) _reverseGlobal[_videoIdOf(song)] = original;
    });
    _loaded = true;
  }

  void _trim() {
    if (_entries.length <= maxEntries) return;
    final sorted = _entries.entries.toList()
      ..sort((a, b) => a.value.cachedAt.compareTo(b.value.cachedAt));
    for (final e in sorted.take(_entries.length - maxEntries)) {
      _entries.remove(e.key);
    }
  }

  Future<void> _persist() {
    _trim();
    _dirty = false;
    final snapshot = <String, dynamic>{
      'version': cacheVersion,
      'entries': {
        for (final e in _entries.entries) e.key: e.value.toJson(),
      },
    };
    _writeChain = _writeChain.then((_) async {
      try {
        final file = await _resolveFile();
        if (file == null) return;
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(jsonEncode(snapshot), flush: true);
        await tmp.rename(file.path);
      } catch (_) {
        // Best effort; memory cache remains valid.
      }
    });
    return _writeChain;
  }

  /// Clears memory + disk cache and reverse mappings.
  Future<void> clearCache() async {
    _entries.clear();
    _reverseByPlaylist.clear();
    _reverseGlobal.clear();
    _dirty = false;
    _loaded = true;
    _loading = Future<void>.value();
    await _writeChain;
    try {
      final file = await _resolveFile();
      if (file != null && await file.exists()) await file.delete();
    } catch (_) {}
  }

  @visibleForTesting
  bool get isLoadedForTest => _loaded;
}

class _CounterpartEntry {
  const _CounterpartEntry({required this.cachedAt, required this.song});

  final DateTime cachedAt;

  /// `null` records a miss (no confident studio counterpart).
  final Song? song;

  Map<String, dynamic> toJson() => {
        't': cachedAt.millisecondsSinceEpoch,
        if (song != null) 'song': song!.toJson(),
      };

  static _CounterpartEntry? tryParse(Map<String, dynamic> json) {
    final t = json['t'];
    if (t is! int) return null;
    Song? song;
    final raw = json['song'];
    if (raw != null) {
      if (raw is! Map) return null;
      try {
        song = Song.fromJson(Map<String, dynamic>.from(raw));
      } catch (_) {
        return null;
      }
    }
    return _CounterpartEntry(
      cachedAt: DateTime.fromMillisecondsSinceEpoch(t),
      song: song,
    );
  }
}
