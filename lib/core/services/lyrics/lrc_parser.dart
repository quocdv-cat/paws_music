class LyricWord {
  const LyricWord({
    required this.timestamp,
    required this.text,
  });

  final Duration timestamp;
  final String text;
}

class LyricLine {
  const LyricLine({
    required this.timestamp,
    required this.text,
    this.words = const [],
  });

  final Duration timestamp;
  final String text;
  final List<LyricWord> words;

  bool get hasWordTimings => words.isNotEmpty;

  int findActiveWordIndex(Duration position, {int extraOffsetMs = 0}) {
    if (words.isEmpty) return -1;
    final adjusted = position - Duration(milliseconds: extraOffsetMs);
    var active = -1;
    for (var i = 0; i < words.length; i++) {
      if (words[i].timestamp <= adjusted) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  @override
  String toString() => '[${_formatDuration(timestamp)}] $text';

  static String _formatDuration(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = (d.inSeconds.remainder(60)).toString().padLeft(2, '0');
    final ms = ((d.inMilliseconds.remainder(1000)) ~/ 10).toString().padLeft(2, '0');
    return '$mm:$ss.$ms';
  }
}

class ParsedLyrics {
  const ParsedLyrics({
    required this.lines,
    required this.isSynced,
    required this.rawText,
    this.title,
    this.artist,
    this.album,
    this.offsetMs = 0,
  });

  final List<LyricLine> lines;
  final bool isSynced;
  final String rawText;
  final String? title;
  final String? artist;
  final String? album;
  final int offsetMs;

  bool get isEmpty => lines.isEmpty || (lines.length == 1 && lines.first.text.trim().isEmpty);
  bool get isNotEmpty => !isEmpty;

  /// Find the index of the lyric line corresponding to the current playback position
  int findActiveLineIndex(Duration position, {int extraOffsetMs = 0}) {
    if (!isSynced || lines.isEmpty) return -1;

    final adjustedPosition = position + Duration(milliseconds: -(offsetMs + extraOffsetMs));
    if (adjustedPosition < lines.first.timestamp) {
      return -1;
    }

    var low = 0;
    var high = lines.length - 1;
    var activeIndex = -1;

    while (low <= high) {
      final mid = (low + high) ~/ 2;
      if (lines[mid].timestamp <= adjustedPosition) {
        activeIndex = mid;
        low = mid + 1;
      } else {
        high = mid - 1;
      }
    }

    return activeIndex;
  }
}

class LrcParser {
  static final RegExp _timestampRegex = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
  static final RegExp _wordTimestampRegex = RegExp(r'<(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?>');
  static final RegExp _metaRegex = RegExp(r'^\[([a-zA-Z]+):(.*)\]$');

  static Duration _parseDurationMatch(RegExpMatch match) {
    final minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
    final seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
    final fractionStr = match.group(3) ?? '0';

    var milliseconds = 0;
    if (fractionStr.length == 1) {
      milliseconds = (int.tryParse(fractionStr) ?? 0) * 100;
    } else if (fractionStr.length == 2) {
      milliseconds = (int.tryParse(fractionStr) ?? 0) * 10;
    } else if (fractionStr.length >= 3) {
      milliseconds = int.tryParse(fractionStr.substring(0, 3)) ?? 0;
    }

    return Duration(
      minutes: minutes,
      seconds: seconds,
      milliseconds: milliseconds,
    );
  }

  static List<LyricWord> _parseWords(String rawAfterLineTimestamps, Duration lineTimestamp) {
    final wordMatches = _wordTimestampRegex.allMatches(rawAfterLineTimestamps).toList();
    if (wordMatches.isEmpty) return const [];

    final words = <LyricWord>[];
    final prefix = rawAfterLineTimestamps.substring(0, wordMatches.first.start);
    if (prefix.isNotEmpty) {
      words.add(LyricWord(timestamp: lineTimestamp, text: prefix));
    }

    for (var i = 0; i < wordMatches.length; i++) {
      final m = wordMatches[i];
      final ts = _parseDurationMatch(m);
      final nextStart = (i + 1 < wordMatches.length)
          ? wordMatches[i + 1].start
          : rawAfterLineTimestamps.length;
      final segment = rawAfterLineTimestamps.substring(m.end, nextStart);
      if (segment.isNotEmpty) {
        words.add(LyricWord(timestamp: ts, text: segment));
      }
    }
    return words;
  }

  /// Parses raw LRC or plain text lyrics
  static ParsedLyrics parse(String content) {
    if (content.trim().isEmpty) {
      return const ParsedLyrics(
        lines: [],
        isSynced: false,
        rawText: '',
      );
    }

    final rawLines = content.split(RegExp(r'\r?\n'));
    final lyricLines = <LyricLine>[];
    String? title;
    String? artist;
    String? album;
    var offsetMs = 0;
    var foundAnyTimestamp = false;

    for (final rawLine in rawLines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      // Check metadata tags
      final metaMatch = _metaRegex.firstMatch(trimmed);
      if (metaMatch != null) {
        final tag = metaMatch.group(1)?.toLowerCase();
        final value = metaMatch.group(2)?.trim() ?? '';
        switch (tag) {
          case 'ti':
            title = value;
          case 'ar':
            artist = value;
          case 'al':
            album = value;
          case 'offset':
            offsetMs = int.tryParse(value) ?? 0;
        }
        continue;
      }

      // Check timestamps
      final matches = _timestampRegex.allMatches(rawLine).toList();
      if (matches.isNotEmpty) {
        foundAnyTimestamp = true;
        final afterLineTags = rawLine.replaceAll(_timestampRegex, '').trim();
        final cleanText = afterLineTags.replaceAll(_wordTimestampRegex, '').replaceAll(RegExp(r'\s+'), ' ').trim();

        for (final match in matches) {
          final timestamp = _parseDurationMatch(match);
          final words = _parseWords(afterLineTags, timestamp);

          lyricLines.add(
            LyricLine(
              timestamp: timestamp,
              text: cleanText,
              words: words,
            ),
          );
        }
      }
    }

    if (foundAnyTimestamp && lyricLines.isNotEmpty) {
      // Sort chronologically
      lyricLines.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      return ParsedLyrics(
        lines: lyricLines,
        isSynced: true,
        rawText: content,
        title: title,
        artist: artist,
        album: album,
        offsetMs: offsetMs,
      );
    }

    // Fallback: Plain text lyrics without timestamps
    final plainLines = rawLines
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => LyricLine(timestamp: Duration.zero, text: line))
        .toList();

    return ParsedLyrics(
      lines: plainLines,
      isSynced: false,
      rawText: content,
      title: title,
      artist: artist,
      album: album,
      offsetMs: offsetMs,
    );
  }
}

