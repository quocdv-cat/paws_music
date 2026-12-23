/// Clean-room pure Dart TTML lyrics converter producing standard LRC and
/// word-timed Enhanced LRC (`[mm:ss.xx]<mm:ss.xx>word ...`) compatible with
/// [LrcParser].
class TtmlParser {
  static final RegExp _commentRegex = RegExp(r'<!--[\s\S]*?-->');
  static final RegExp _paragraphRegex = RegExp(
    r'<p\b([^>]*)>([\s\S]*?)</p>',
    caseSensitive: false,
  );
  static final RegExp _spanRegex = RegExp(
    r'<span\b([^>]*)>([\s\S]*?)</span>',
    caseSensitive: false,
  );
  static final RegExp _attrRegex = RegExp(
    r'''([a-zA-Z_:][\w:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  );
  static final RegExp _tagStripRegex = RegExp(r'<[^>]+>');
  static final RegExp _multiSpaceRegex = RegExp(r'\s+');
  static final RegExp _ignoredSpanRoleRegex = RegExp(
    r'\b(?:x-trans|x-roman|x-translation)\b',
    caseSensitive: false,
  );
  static final RegExp _numericEntityRegex = RegExp(r'&#(x[0-9a-fA-F]+|\d+);');

  /// Converts a TTML document string into Enhanced LRC or synced LRC text.
  /// Returns `null` when no valid timed `<p>` lines are present.
  static String? toEnhancedLrc(String ttml) {
    if (ttml.trim().isEmpty) return null;

    final withoutComments = ttml.replaceAll(_commentRegex, '');
    final paragraphs = _paragraphRegex.allMatches(withoutComments);
    final entries = <({Duration start, String line})>[];

    for (final pMatch in paragraphs) {
      final pAttrs = _parseAttributes(pMatch.group(1) ?? '');
      final pBeginRaw = pAttrs['begin'];
      if (pBeginRaw == null) continue;
      final pStart = parseTimestamp(pBeginRaw);
      if (pStart == null) continue;
      final pEnd = pAttrs['end'] != null ? parseTimestamp(pAttrs['end']!) : null;
      final inner = pMatch.group(2) ?? '';

      final wordEntries = <({
        Duration start,
        Duration? end,
        String text,
      })>[];

      Duration? latestSpanEnd;
      var foundTimedSpan = false;

      for (final sMatch in _spanRegex.allMatches(inner)) {
        final sAttrs = _parseAttributes(sMatch.group(1) ?? '');
        final role = sAttrs['ttm:role'] ?? sAttrs['role'] ?? '';
        if (_ignoredSpanRoleRegex.hasMatch(role)) {
          continue;
        }
        final sBeginRaw = sAttrs['begin'];
        if (sBeginRaw == null) continue;
        final sStart = parseTimestamp(sBeginRaw);
        if (sStart == null) continue;
        final sEnd =
            sAttrs['end'] != null ? parseTimestamp(sAttrs['end']!) : null;

        final rawSpanContent = sMatch.group(2) ?? '';
        final cleanedText = _decodeEntities(
          rawSpanContent.replaceAll(_tagStripRegex, ''),
        ).replaceAll(_multiSpaceRegex, ' ');

        if (cleanedText.trim().isEmpty) continue;
        foundTimedSpan = true;

        // Preserve trailing spacing between adjacent spans when present in
        // either the span content itself or the inter-span gap in the source.
        final trailingStart = sMatch.end;
        final hasNextWhitespace = trailingStart < inner.length &&
            RegExp(r'^\s').hasMatch(inner.substring(trailingStart));
        var tokenText = cleanedText.trimLeft();
        if (!tokenText.endsWith(' ') && hasNextWhitespace) {
          tokenText = '$tokenText ';
        }

        wordEntries.add((
          start: sStart,
          end: sEnd,
          text: tokenText,
        ));
        if (sEnd != null &&
            (latestSpanEnd == null || sEnd > latestSpanEnd)) {
          latestSpanEnd = sEnd;
        }
      }

      if (foundTimedSpan && wordEntries.isNotEmpty) {
        final buf = StringBuffer()..write('[${formatLrcTime(pStart)}]');
        for (var i = 0; i < wordEntries.length; i++) {
          final word = wordEntries[i];
          var wordText = word.text;
          if (i < wordEntries.length - 1 && !wordText.endsWith(' ')) {
            wordText = '$wordText ';
          } else if (i == wordEntries.length - 1) {
            wordText = wordText.trimRight();
          }
          buf.write('<${formatLrcTime(word.start)}>$wordText');
        }
        final finalEnd = latestSpanEnd ?? pEnd;
        final lastStart = wordEntries.last.start;
        if (finalEnd != null && finalEnd > lastStart) {
          buf.write('<${formatLrcTime(finalEnd)}>');
        }
        entries.add((start: pStart, line: buf.toString()));
        continue;
      }

      // Fall back to line-level timing, removing translation/romanization spans.
      final filteredInner = inner.replaceAllMapped(_spanRegex, (sMatch) {
        final sAttrs = _parseAttributes(sMatch.group(1) ?? '');
        final role = sAttrs['ttm:role'] ?? sAttrs['role'] ?? '';
        if (_ignoredSpanRoleRegex.hasMatch(role)) return '';
        return sMatch.group(2) ?? '';
      });
      final plainText = _decodeEntities(
        filteredInner.replaceAll(_tagStripRegex, ''),
      ).replaceAll(_multiSpaceRegex, ' ').trim();
      if (plainText.isEmpty) continue;

      entries.add((
        start: pStart,
        line: '[${formatLrcTime(pStart)}]$plainText',
      ));
    }

    if (entries.isEmpty) return null;

    entries.sort((a, b) => a.start.compareTo(b.start));
    return entries.map((e) => e.line).join('\n');
  }

  /// Parses TTML time expressions:
  /// - `HH:MM:SS.mmm` / `HH:MM:SS:ff`
  /// - `MM:SS.mmm`
  /// - `SS.mmm`
  /// - `Xs` / `Xms`
  static Duration? parseTimestamp(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final lower = trimmed.toLowerCase();
    if (lower.endsWith('ms')) {
      final value = double.tryParse(lower.substring(0, lower.length - 2));
      if (value == null || !value.isFinite || value < 0) return null;
      return Duration(milliseconds: value.round());
    }
    if (lower.endsWith('s')) {
      final value = double.tryParse(lower.substring(0, lower.length - 1));
      if (value == null || !value.isFinite || value < 0) return null;
      return Duration(milliseconds: (value * 1000.0).round());
    }

    final parts = trimmed.split(':');
    if (parts.length == 3) {
      final hours = int.tryParse(parts[0]);
      final minutes = int.tryParse(parts[1]);
      final secondsMs = _parseSecondsFraction(parts[2]);
      if (hours == null || minutes == null || secondsMs == null) return null;
      if (hours < 0 || minutes < 0) return null;
      return Duration(
        hours: hours,
        minutes: minutes,
        milliseconds: secondsMs,
      );
    }
    if (parts.length == 2) {
      final minutes = int.tryParse(parts[0]);
      final secondsMs = _parseSecondsFraction(parts[1]);
      if (minutes == null || secondsMs == null || minutes < 0) return null;
      return Duration(minutes: minutes, milliseconds: secondsMs);
    }
    if (parts.length == 1) {
      final secondsMs = _parseSecondsFraction(parts[0]);
      if (secondsMs == null) return null;
      return Duration(milliseconds: secondsMs);
    }
    return null;
  }

  /// Formats a [Duration] as `mm:ss.xx` (centiseconds) for LRC/Enhanced LRC.
  static String formatLrcTime(Duration duration) {
    final safe = duration.isNegative ? Duration.zero : duration;
    final totalMinutes = safe.inMinutes;
    final seconds = safe.inSeconds.remainder(60);
    final centiseconds = (safe.inMilliseconds.remainder(1000)) ~/ 10;
    final mm = totalMinutes.toString().padLeft(2, '0');
    final ss = seconds.toString().padLeft(2, '0');
    final cc = centiseconds.toString().padLeft(2, '0');
    return '$mm:$ss.$cc';
  }

  static int? _parseSecondsFraction(String part) {
    final value = double.tryParse(part);
    if (value == null || !value.isFinite || value < 0) return null;
    return (value * 1000.0).round();
  }

  static Map<String, String> _parseAttributes(String rawAttrs) {
    final attrs = <String, String>{};
    for (final match in _attrRegex.allMatches(rawAttrs)) {
      final key = match.group(1)?.toLowerCase() ?? '';
      final value = match.group(2) ?? match.group(3) ?? '';
      if (key.isNotEmpty) {
        attrs[key] = _decodeEntities(value);
      }
    }
    return attrs;
  }

  static String _decodeEntities(String input) {
    if (!input.contains('&')) return input;
    var decoded = input
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
    decoded = decoded.replaceAllMapped(_numericEntityRegex, (match) {
      final raw = match.group(1) ?? '';
      final codePoint = raw.startsWith('x') || raw.startsWith('X')
          ? int.tryParse(raw.substring(1), radix: 16)
          : int.tryParse(raw, radix: 10);
      if (codePoint == null || codePoint <= 0 || codePoint > 0x10FFFF) {
        return match.group(0) ?? '';
      }
      return String.fromCharCode(codePoint);
    });
    return decoded;
  }
}
