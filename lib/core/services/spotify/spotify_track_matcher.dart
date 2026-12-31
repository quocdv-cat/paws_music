import 'dart:math' as math;

import '../youtube/youtube_innertube_service.dart';
import 'spotify_transfer_models.dart';

/// Result of deduplicating raw Spotify tracks prior to YTM matching.
class SpotifyDedupResult {
  const SpotifyDedupResult({
    required this.uniqueTracks,
    required this.duplicatesRemoved,
  });

  final List<SpotifyTrack> uniqueTracks;
  final int duplicatesRemoved;
}

/// Evaluation outcome of ranking YTM candidates for a single [SpotifyTrack].
class SpotifyTrackMatchOutcome {
  const SpotifyTrackMatchOutcome({
    required this.status,
    required this.candidates,
    this.selectedCandidateIndex,
  });

  final SpotifyMatchStatus status;
  final List<SpotifyMatchCandidate> candidates;
  final int? selectedCandidateIndex;
}

/// Clean-room Spotify -> YouTube Music normalization, query builder, candidate
/// scorer, strict variant guard, and deduplication engine.
class SpotifyTrackMatcher {
  const SpotifyTrackMatcher._();

  static const List<String> _versionTags = <String>[
    'lofi',
    'lo-fi',
    'remix',
    'edit',
    'mix',
    'live',
    'karaoke',
    'instrumental',
    'cover',
    'sped up',
    'speed up',
    'slowed',
    'acoustic',
    'version',
    'made famous',
    'originally performed',
    'in the style of',
    'tribute',
    'tv size',
    'nightcore',
  ];

  /// Major variant tags that MUST NOT auto-match when present on only one side
  /// (forces `needsReview` so the user explicitly confirms).
  static const List<String> _majorVariantTags = <String>[
    'lofi',
    'lo-fi',
    'remix',
    'live',
    'cover',
    'karaoke',
    'sped up',
    'speed up',
    'slowed',
    'nightcore',
  ];

  static final RegExp _featStripRegex = RegExp(
    r'(?:[\(\[]\s*)?\b(?:feat|ft|featuring)\.?\s+[^\)\]]*(?:[\)\]])?',
    caseSensitive: false,
  );
  static final RegExp _leadingTheRegex = RegExp(
    r'^the\s+',
    caseSensitive: false,
  );
  static final RegExp _compoundArtistSplit = RegExp(
    r'\s*(?:&|\band\b|,)\s*',
    caseSensitive: false,
  );
  static final RegExp _asciiLetterRegex = RegExp(r'[A-Za-z]');
  static final RegExp _alnumKeepRegex = RegExp(
    r'[\p{L}\p{N}\u3099\u309A]',
    unicode: true,
  );

  /// Complete Latin & Vietnamese diacritic folding map (NFKD-equivalent for
  /// European & Vietnamese scripts while preserving Japanese kana voicing marks
  /// `U+3099`/`U+309A` and all non-Latin CJK/Hangul/Cyrillic letters).
  static const Map<String, String> _diacriticFoldMap = <String, String>{
    // a
    'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ā': 'a',
    'ă': 'a', 'ą': 'a', 'ạ': 'a', 'ả': 'a', 'ấ': 'a', 'ầ': 'a', 'ẩ': 'a',
    'ẫ': 'a', 'ậ': 'a', 'ắ': 'a', 'ằ': 'a', 'ẳ': 'a', 'ẵ': 'a', 'ặ': 'a',
    // e
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ē': 'e', 'ĕ': 'e', 'ė': 'e',
    'ę': 'e', 'ě': 'e', 'ẹ': 'e', 'ẻ': 'e', 'ẽ': 'e', 'ế': 'e', 'ề': 'e',
    'ể': 'e', 'ễ': 'e', 'ệ': 'e',
    // i
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i', 'ĩ': 'i', 'ī': 'i', 'ĭ': 'i',
    'į': 'i', 'ı': 'i', 'ỉ': 'i', 'ị': 'i',
    // o
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'ō': 'o',
    'ŏ': 'o', 'ő': 'o', 'ơ': 'o', 'ọ': 'o', 'ỏ': 'o', 'ố': 'o', 'ồ': 'o',
    'ổ': 'o', 'ỗ': 'o', 'ộ': 'o', 'ớ': 'o', 'ờ': 'o', 'ở': 'o', 'ỡ': 'o',
    'ợ': 'o',
    // u
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ũ': 'u', 'ū': 'u', 'ŭ': 'u',
    'ů': 'u', 'ű': 'u', 'ų': 'u', 'ư': 'u', 'ụ': 'u', 'ủ': 'u', 'ứ': 'u',
    'ừ': 'u', 'ử': 'u', 'ữ': 'u', 'ự': 'u',
    // y
    'ý': 'y', 'ÿ': 'y', 'ŷ': 'y', 'ỳ': 'y', 'ỵ': 'y', 'ỷ': 'y', 'ỹ': 'y',
    // consonants & ligatures
    'ç': 'c', 'ć': 'c', 'ĉ': 'c', 'ċ': 'c', 'č': 'c',
    'đ': 'd', 'ď': 'd', 'ð': 'd',
    'ñ': 'n', 'ń': 'n', 'ņ': 'n', 'ň': 'n',
    'ś': 's', 'ŝ': 's', 'ş': 's', 'š': 's', 'ß': 'ss',
    'ź': 'z', 'ż': 'z', 'ž': 'z',
    'ł': 'l', 'ĺ': 'l', 'ļ': 'l', 'ľ': 'l',
    'ř': 'r', 'ŕ': 'r', 'ŗ': 'r',
    'ť': 't', 'ţ': 't', 'ŧ': 't',
    'ğ': 'g', 'ĝ': 'g', 'ġ': 'g', 'ģ': 'g',
    'ĥ': 'h', 'ħ': 'h',
    'ĵ': 'j', 'ķ': 'k', 'ŵ': 'w',
    'æ': 'ae', 'œ': 'oe',
  };

  /// Normalizes a music title or artist for comparison:
  /// `&` -> `and`, strips `feat.`/`ft.`/`featuring`, folds Latin & Vietnamese
  /// diacritics, drops combining diacritics `U+0300..U+036F` (preserving
  /// Japanese voicing marks `U+3099`/`U+309A`), keeps alphanumerics only,
  /// lowercase.
  static String normalize(String input) {
    if (input.isEmpty) return '';
    var s = input.replaceAll('&', ' and ');
    s = s.replaceAll(_featStripRegex, ' ');
    s = s.toLowerCase();

    final folded = StringBuffer();
    for (final rune in s.runes) {
      // Strip Unicode combining diacritical marks U+0300..U+036F,
      // while preserving Japanese kana voicing marks U+3099 & U+309A.
      if (rune >= 0x0300 && rune <= 0x036F) continue;
      final ch = String.fromCharCode(rune);
      folded.write(_diacriticFoldMap[ch] ?? ch);
    }

    final kept = StringBuffer();
    for (final match in _alnumKeepRegex.allMatches(folded.toString())) {
      kept.write(match.group(0));
    }
    return kept.toString();
  }

  /// Extracts the plain title prefix before the earliest `(`, `[`, or ` - `.
  /// Keeps the full title if the prefix would be empty (e.g.
  /// `"(What's the Story) Morning Glory?"`).
  static String plainTitle(String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return '';

    final cutCandidates = <int>[
      trimmed.indexOf('('),
      trimmed.indexOf('['),
      trimmed.indexOf(' - '),
    ].where((idx) => idx > 0).toList();

    if (cutCandidates.isEmpty) return trimmed;
    cutCandidates.sort();
    final prefix = trimmed.substring(0, cutCandidates.first).trim();
    return prefix.isEmpty ? trimmed : prefix;
  }

  /// Computes normalized base title: if [rawTitle] starts with `(` or `[`,
  /// skips past the matching closing `)`/`]` before truncating at `(`, `[`,
  /// or ` - `, then calls [normalize].
  static String baseTitle(String rawTitle) {
    var trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return '';

    var searchFrom = 0;
    if (trimmed.startsWith('(')) {
      final close = trimmed.indexOf(')');
      if (close > 0) searchFrom = close + 1;
    } else if (trimmed.startsWith('[')) {
      final close = trimmed.indexOf(']');
      if (close > 0) searchFrom = close + 1;
    }

    final cutCandidates = <int>[
      trimmed.indexOf('(', searchFrom),
      trimmed.indexOf('[', searchFrom),
      trimmed.indexOf(' - ', searchFrom),
    ].where((idx) => idx > 0).toList();

    if (cutCandidates.isNotEmpty) {
      cutCandidates.sort();
      final prefix = trimmed.substring(0, cutCandidates.first).trim();
      if (prefix.isNotEmpty) {
        trimmed = prefix;
      }
    }
    return normalize(trimmed);
  }

  /// Primary YouTube Music search query: `<plainTitle> <firstArtist>`.
  static String buildPrimaryQuery(SpotifyTrack track) {
    final title = plainTitle(track.title);
    final lead = track.leadArtist.trim();
    if (lead.isEmpty) return title;
    return '$title $lead'.trim();
  }

  /// Secondary YouTube Music search query: `<fullTitle> <allArtists>`.
  /// Returns `null` if identical (case-insensitively) to the primary query.
  static String? buildSecondaryQuery(SpotifyTrack track) {
    final primary = buildPrimaryQuery(track).toLowerCase();
    final allArtists = track.artists.join(' ').trim();
    final secondary = '${track.title.trim()} $allArtists'.trim();
    if (secondary.isEmpty || secondary.toLowerCase() == primary) return null;
    return secondary;
  }

  /// Fuzzy Levenshtein similarity: requires `min(lenA, lenB) >= 6` and
  /// `dist * 7 <= max(lenA, lenB)`.
  static bool similar(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    final runesA = a.runes.toList(growable: false);
    final runesB = b.runes.toList(growable: false);
    final minLen = math.min(runesA.length, runesB.length);
    final maxLen = math.max(runesA.length, runesB.length);
    if (minLen < 6) return false;
    if ((runesA.length - runesB.length).abs() * 7 > maxLen) return false;
    final dist = _levenshtein(runesA, runesB);
    return dist * 7 <= maxLen;
  }

  static int _levenshtein(List<int> a, List<int> b) {
    final m = a.length;
    final n = b.length;
    var prev = List<int>.generate(n + 1, (j) => j);
    var curr = List<int>.filled(n + 1, 0);

    for (var i = 1; i <= m; i++) {
      curr[0] = i;
      for (var j = 1; j <= n; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        curr[j] = math.min(
          math.min(prev[j] + 1, curr[j - 1] + 1),
          prev[j - 1] + cost,
        );
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  static String _normalizeArtistName(String raw) {
    final stripped = raw.trim().replaceFirst(_leadingTheRegex, '');
    return normalize(stripped);
  }

  static bool _containsVersionTag(String rawTitle, String tag) {
    final lower = rawTitle.toLowerCase();
    final pattern = RegExp(
      r'(?:^|[^a-z0-9])' + RegExp.escape(tag) + r'(?:$|[^a-z0-9])',
    );
    return pattern.hasMatch(lower);
  }

  /// True when either title carries a major variant marker (`lofi`, `remix`,
  /// `live`, `cover`, `karaoke`, `sped up`, `speed up`, `slowed`, `nightcore`)
  /// that the other title does NOT carry.
  static bool hasMajorVariantMismatch(String spotifyTitle, String ytmTitle) {
    for (final tag in _majorVariantTags) {
      final inSp = _containsVersionTag(spotifyTitle, tag);
      final inYt = _containsVersionTag(ytmTitle, tag);
      if (inSp != inYt) return true;
    }
    return false;
  }

  /// Detailed scoring breakdown for a single [YtmMatchCandidate] vs
  /// [SpotifyTrack].
  static ({
    int score,
    int titleScore,
    bool artistMatches,
    bool tooLongOrShort,
    int? durationGapSec,
    bool otherScript,
    bool majorVariantMismatch,
  }) evaluateCandidate(YtmMatchCandidate hit, SpotifyTrack track) {
    final spBase = baseTitle(track.title);
    final spNorm = normalize(track.title);

    // 1. Title score across full YTM title and each ` - ` split part.
    final titleParts = <String>[
      hit.title,
      ...hit.title.split(' - ').where((p) => p.trim().isNotEmpty),
    ];
    var titleScore = 0;
    for (final part in titleParts) {
      final ytBase = baseTitle(part);
      final ytNorm = normalize(part);
      var partScore = 0;
      if (spBase.isNotEmpty && ytBase.isNotEmpty) {
        if (spBase == ytBase || (spNorm.isNotEmpty && spNorm == ytNorm)) {
          partScore = 4;
        } else if (similar(spBase, ytBase) || similar(spNorm, ytNorm)) {
          partScore = 3;
        } else if (ytBase.contains(spBase) ||
            spBase.contains(ytBase) ||
            (spNorm.isNotEmpty &&
                ytNorm.isNotEmpty &&
                (ytNorm.contains(spNorm) || spNorm.contains(ytNorm)))) {
          partScore = 2;
        }
      }
      if (partScore > titleScore) titleScore = partScore;
    }

    // 2. Artists score.
    final ytArtistList = hit.artists.isNotEmpty ? hit.artists : [hit.song.artist];
    final ytArtistLineNorm = _normalizeArtistName(ytArtistList.join(' '));
    final ytArtistsNorm = ytArtistList
        .map(_normalizeArtistName)
        .where((a) => a.isNotEmpty)
        .toList(growable: false);

    var artistScore = 0;
    var artistMatches = false;

    for (var i = 0; i < track.artists.length; i++) {
      final rawSpArtist = track.artists[i];
      final want = _normalizeArtistName(rawSpArtist);
      if (want.isEmpty) continue;

      var matched = false;
      if (ytArtistLineNorm.isNotEmpty && ytArtistLineNorm.contains(want)) {
        matched = true;
      } else if (ytArtistsNorm.any((a) => a == want || similar(a, want))) {
        matched = true;
      } else {
        final members = rawSpArtist
            .split(_compoundArtistSplit)
            .map(_normalizeArtistName)
            .where((m) => m.isNotEmpty);
        for (final m in members) {
          if (ytArtistsNorm.contains(m) ||
              (ytArtistLineNorm.isNotEmpty && ytArtistLineNorm.contains(m))) {
            matched = true;
            break;
          }
        }
      }

      if (matched) {
        artistMatches = true;
        artistScore += i == 0 ? 3 : 1;
      }
    }

    // 3. Duration score.
    final spSec = track.durationSeconds;
    final ytSec = hit.durationMs > 0 ? (hit.durationMs + 500) ~/ 1000 : 0;
    var durationScore = 0;
    var tooLongOrShort = false;
    int? durationGapSec;

    if (spSec > 0 && ytSec > 0) {
      final gap = (ytSec - spSec).abs();
      durationGapSec = gap;
      final maxAllowedGap = math.max(30, spSec ~/ 5);
      if (gap > maxAllowedGap) {
        tooLongOrShort = true;
        durationScore = -3;
      } else if (titleScore > 0) {
        if (gap <= 3) {
          durationScore = 3;
        } else if (gap <= 10) {
          durationScore = 1;
        }
      }
    }

    // 4. Version / variant tags.
    var versionScore = 0;
    for (final tag in _versionTags) {
      final inSp = _containsVersionTag(track.title, tag);
      final inYt = _containsVersionTag(hit.title, tag);
      if (inYt && !inSp) {
        versionScore -= 1;
      } else if (inYt && inSp) {
        versionScore += 1;
      }
    }

    final majorVariantMismatch = hasMajorVariantMismatch(track.title, hit.title);

    // Script check: one artist string uses ASCII Latin and the other does not.
    final spArtistsJoined = track.artists.join(' ');
    final ytArtistsJoined = ytArtistList.join(' ');
    final spHasLatin = _asciiLetterRegex.hasMatch(spArtistsJoined);
    final ytHasLatin = _asciiLetterRegex.hasMatch(ytArtistsJoined);
    final otherScript = spHasLatin != ytHasLatin;

    final totalScore = titleScore + artistScore + durationScore + versionScore;

    return (
      score: totalScore,
      titleScore: titleScore,
      artistMatches: artistMatches,
      tooLongOrShort: tooLongOrShort,
      durationGapSec: durationGapSec,
      otherScript: otherScript,
      majorVariantMismatch: majorVariantMismatch,
    );
  }

  /// Convenience score helper returning just the numeric score.
  static int scoreCandidate(YtmMatchCandidate hit, SpotifyTrack track) =>
      evaluateCandidate(hit, track).score;

  /// Ranks raw YTM candidates and classifies the match outcome (`matched`,
  /// `needsReview`, or `notFound`).
  ///
  /// Songs are ranked ahead of Videos (sorted by descending score, preserving
  /// original YouTube order on ties), keeping up to [maxSongs] Songs +
  /// [maxVideos] Videos (capped at [maxTotal], default 7).
  static SpotifyTrackMatchOutcome rankAndClassify(
    SpotifyTrack track,
    List<YtmMatchCandidate> rawCandidates, {
    int maxSongs = 5,
    int maxVideos = 3,
    int maxTotal = 7,
  }) {
    if (rawCandidates.isEmpty) {
      return const SpotifyTrackMatchOutcome(
        status: SpotifyMatchStatus.notFound,
        candidates: [],
        selectedCandidateIndex: null,
      );
    }

    // Deduplicate by videoId while preserving order.
    final seenVideoIds = <String>{};
    final deduped = <YtmMatchCandidate>[];
    for (final c in rawCandidates) {
      if (seenVideoIds.add(c.videoId)) {
        deduped.add(c);
      }
    }

    final scoredSongs = <({
      SpotifyMatchCandidate candidate,
      int originalOrder,
      bool sure,
    })>[];
    final scoredVideos = <({
      SpotifyMatchCandidate candidate,
      int originalOrder,
      bool sure,
    })>[];

    for (var i = 0; i < deduped.length; i++) {
      final hit = deduped[i];
      final eval = evaluateCandidate(hit, track);
      final candidate = SpotifyMatchCandidate(
        song: hit.song,
        videoId: hit.videoId,
        title: hit.title,
        artists: hit.artists,
        album: hit.album,
        durationMs: hit.durationMs,
        artworkUrl: hit.artworkUrl,
        isMusicVideo: hit.isMusicVideo,
        score: eval.score,
      );

      final sureByArtist = eval.artistMatches ||
          (eval.durationGapSec != null &&
              eval.durationGapSec! <= 3 &&
              eval.otherScript);
      final isSure = eval.titleScore > 0 &&
          !eval.tooLongOrShort &&
          sureByArtist &&
          !eval.majorVariantMismatch;

      final entry = (candidate: candidate, originalOrder: i, sure: isSure);
      if (hit.isMusicVideo) {
        scoredVideos.add(entry);
      } else {
        scoredSongs.add(entry);
      }
    }

    // Songs sorted by score descending (stable on ties via originalOrder).
    scoredSongs.sort((a, b) {
      final byScore = b.candidate.score.compareTo(a.candidate.score);
      if (byScore != 0) return byScore;
      return a.originalOrder.compareTo(b.originalOrder);
    });

    // Videos keep YouTube order (or score tie-break? spec: Songs sorted by
    // score desc first, then Videos, keeping top 5-7 candidates).
    scoredVideos.sort((a, b) {
      final byScore = b.candidate.score.compareTo(a.candidate.score);
      if (byScore != 0) return byScore;
      return a.originalOrder.compareTo(b.originalOrder);
    });

    final cappedSongs = scoredSongs.take(maxSongs).toList(growable: false);
    final cappedVideos = scoredVideos.take(maxVideos).toList(growable: false);

    final combined = [...cappedSongs, ...cappedVideos]
        .take(maxTotal)
        .toList(growable: false);

    if (combined.isEmpty) {
      return const SpotifyTrackMatchOutcome(
        status: SpotifyMatchStatus.notFound,
        candidates: [],
        selectedCandidateIndex: null,
      );
    }

    final best = combined.first;
    final candidates = List<SpotifyMatchCandidate>.unmodifiable(
      combined.map((e) => e.candidate),
    );

    // Only studio Songs (not Videos) may auto-promote to high-confidence
    // `matched`; if only Videos exist or best fails strict `sure` checks, mark
    // `needsReview`.
    final isMatched = !best.candidate.isMusicVideo && best.sure;

    return SpotifyTrackMatchOutcome(
      status: isMatched
          ? SpotifyMatchStatus.matched
          : SpotifyMatchStatus.needsReview,
      candidates: candidates,
      selectedCandidateIndex: 0,
    );
  }

  /// Deduplicates Spotify tracks by `spotifyId` (when non-empty), falling back
  /// to normalized `title|leadArtist`. Preserves first-seen order.
  static SpotifyDedupResult deduplicateSpotifyTracks(
    List<SpotifyTrack> tracks,
  ) {
    final seenIds = <String>{};
    final seenFallbackKeys = <String>{};
    final unique = <SpotifyTrack>[];
    var duplicates = 0;

    for (final track in tracks) {
      final id = track.spotifyId.trim();
      final fallbackKey =
          '${normalize(track.title)}|${_normalizeArtistName(track.leadArtist)}';

      var isDup = false;
      if (id.isNotEmpty) {
        if (!seenIds.add(id)) {
          isDup = true;
        } else {
          seenFallbackKeys.add(fallbackKey);
        }
      } else {
        if (!seenFallbackKeys.add(fallbackKey)) {
          isDup = true;
        }
      }

      if (isDup) {
        duplicates++;
      } else {
        unique.add(track);
      }
    }

    return SpotifyDedupResult(
      uniqueTracks: List<SpotifyTrack>.unmodifiable(unique),
      duplicatesRemoved: duplicates,
    );
  }

  /// Deduplicates final selected candidates by YouTube `videoId`, preserving
  /// playlist order and returning the deduplicated list + collision count.
  static ({List<SpotifyMatchCandidate> unique, int duplicateCount})
      deduplicateByVideoId(List<SpotifyMatchCandidate> selected) {
    final seen = <String>{};
    final unique = <SpotifyMatchCandidate>[];
    var dups = 0;
    for (final c in selected) {
      if (seen.add(c.videoId)) {
        unique.add(c);
      } else {
        dups++;
      }
    }
    return (
      unique: List<SpotifyMatchCandidate>.unmodifiable(unique),
      duplicateCount: dups,
    );
  }
}
