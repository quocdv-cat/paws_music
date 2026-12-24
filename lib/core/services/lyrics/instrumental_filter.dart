/// Detects non-lyric instrumental placeholder strings returned by lyrics
/// providers so they are never cached, displayed as synced lyrics, or pushed
/// to media notifications.
class InstrumentalFilter {
  const InstrumentalFilter._();

  static final RegExp _metadataTagRegex = RegExp(r'\[[a-zA-Z]{1,12}:[^\]]*\]');
  static final RegExp _lineTimestampRegex =
      RegExp(r'\[\d{1,3}:\d{2}(?:[.:]\d{1,3})?\]');
  static final RegExp _wordTimestampRegex =
      RegExp(r'<\d{1,3}:\d{2}(?:[.:]\d{1,3})?>');

  /// Lines containing only music notes, ellipsis, punctuation, or whitespace.
  static final RegExp _symbolsOnlyRegex = RegExp(
    r'^[\s♪♫♬♩♭♮♯🎵🎶….\-–—•·*~_|/\\()\[\]{},，。!！?？:;：；"“”‘’]+$',
  );

  /// Outer brackets/parens/punctuation stripped before exact phrase checks.
  static final RegExp _edgeDecorationsRegex = RegExp(
    r'^[\s♪♫♬♩♭♮♯🎵🎶….\-–—•·*~_|/\\()\[\]{},，。!！?？:;：；"“”‘’]+|[\s♪♫♬♩♭♮♯🎵🎶….\-–—•·*~_|/\\()\[\]{},，。!！?？:;：；"“”‘’]+$',
  );

  /// Chinese credit header lines (only ignored when paired with a placeholder).
  static final RegExp _creditLineRegex = RegExp(
    r'^(?:作词|作曲|编曲|混音|制作人?|演唱|词|曲)\s*[:：]',
  );

  static const Set<String> _exactPlaceholderPhrases = <String>{
    // Chinese
    '纯音乐',
    '请欣赏',
    '纯音乐，请欣赏',
    '纯音乐,请欣赏',
    '纯音乐 请欣赏',
    '纯音乐请欣赏',
    '此歌曲为没有填词的纯音乐',
    '此歌曲为没有填词的纯音乐，请您欣赏',
    '此歌曲为没有填词的纯音乐,请您欣赏',
    '暂无歌词',
    // English
    'instrumental',
    'instrumental only',
    'instrumental version',
    'instrumental track',
    'instrumental music',
    'this is an instrumental',
    'this song is an instrumental',
    'this track is an instrumental',
    'music only',
    'music',
    'no lyrics',
    'no lyrics available',
    'lyrics not available',
    // Vietnamese
    'nhạc không lời',
    'nhac khong loi',
    'bài hát không lời',
    'bai hat khong loi',
    'không có lời',
    'khong co loi',
    'chưa có lời bài hát',
  };

  static final RegExp _chineseInstrumentalRegex = RegExp(
    r'^(?:此歌曲为没有填词的)?纯音乐(?:[，,。\s]*请您?欣赏)?$',
  );

  /// Removes LRC metadata tags, line timestamps, and enhanced word tags.
  static String stripTimestamps(String input) {
    return input
        .replaceAll(_metadataTagRegex, '')
        .replaceAll(_lineTimestampRegex, '')
        .replaceAll(_wordTimestampRegex, '');
  }

  /// Returns `true` if a single lyric line is an instrumental placeholder or
  /// contains only music-note / ellipsis / punctuation symbols.
  static bool isPlaceholderLine(String line) {
    final stripped = stripTimestamps(line).trim();
    if (stripped.isEmpty) return true;
    if (_symbolsOnlyRegex.hasMatch(stripped)) return true;

    final normalized = stripped
        .replaceAll(_edgeDecorationsRegex, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();
    if (normalized.isEmpty) return true;
    if (_exactPlaceholderPhrases.contains(normalized)) return true;
    if (_chineseInstrumentalRegex.hasMatch(normalized)) return true;
    return false;
  }

  static bool _isStrongPlaceholderPhrase(String line) {
    final normalized = stripTimestamps(line)
        .trim()
        .replaceAll(_edgeDecorationsRegex, '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();
    if (normalized.isEmpty) return false;
    return _exactPlaceholderPhrases.contains(normalized) ||
        _chineseInstrumentalRegex.hasMatch(normalized);
  }

  /// Returns `true` when [lyrics] consists solely of known instrumental
  /// placeholders (ignoring LRC timestamps and metadata tags) or music-note /
  /// ellipsis lines. Real lyrics that happen to contain an interlude `♪` line
  /// return `false`.
  static bool isPlaceholder(String? lyrics) {
    if (lyrics == null || lyrics.trim().isEmpty) return false;

    final contentLines = stripTimestamps(lyrics)
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);

    if (contentLines.isEmpty) return false;

    if (contentLines.every(isPlaceholderLine)) {
      return true;
    }

    // Handle short provider stubs that combine credits with an explicit
    // instrumental placeholder (e.g. "作曲: Foo\n纯音乐，请欣赏").
    if (contentLines.length <= 4 &&
        contentLines.any(_isStrongPlaceholderPhrase) &&
        contentLines.every(
          (l) => isPlaceholderLine(l) || _creditLineRegex.hasMatch(l),
        )) {
      return true;
    }

    return false;
  }
}
