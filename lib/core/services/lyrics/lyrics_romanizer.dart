import 'lrc_parser.dart';

/// Offline pure-Dart lyrics romanizer supporting:
/// - Korean Hangul (Revised Romanization via Unicode decomposition)
/// - Japanese Hiragana & Katakana (Hepburn romanization + digrams)
/// - Cyrillic (basic Latin transliteration preserving capitalization)
class LyricsRomanizer {
  const LyricsRomanizer._();

  static const List<String> _hangulInitials = <String>[
    'g', 'kk', 'n', 'd', 'tt', 'r', 'm', 'b', 'pp', 's', 'ss', '', 'j', 'jj',
    'ch', 'k', 't', 'p', 'h',
  ];

  static const List<String> _hangulMedials = <String>[
    'a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa', 'wae', 'oe',
    'yo', 'u', 'wo', 'we', 'wi', 'yu', 'eu', 'ui', 'i',
  ];

  static const List<String> _hangulFinals = <String>[
    '', 'k', 'k', 'k', 'n', 'n', 'n', 't', 'l', 'k', 'm', 'l', 'l', 'l', 'p',
    'l', 'm', 'p', 'p', 't', 't', 'ng', 't', 't', 'k', 't', 'p', 't',
  ];

  static const Map<String, String> _kanaDigraphs = <String, String>{
    'きゃ': 'kya', 'きゅ': 'kyu', 'きょ': 'kyo',
    'ぎゃ': 'gya', 'ぎゅ': 'gyu', 'ぎょ': 'gyo',
    'しゃ': 'sha', 'しゅ': 'shu', 'しょ': 'sho',
    'じゃ': 'ja', 'じゅ': 'ju', 'じょ': 'jo',
    'ちゃ': 'cha', 'ちゅ': 'chu', 'ちょ': 'cho',
    'ぢゃ': 'ja', 'ぢゅ': 'ju', 'ぢょ': 'jo',
    'にゃ': 'nya', 'にゅ': 'nyu', 'にょ': 'nyo',
    'ひゃ': 'hya', 'ひゅ': 'hyu', 'ひょ': 'hyo',
    'びゃ': 'bya', 'びゅ': 'byu', 'びょ': 'byo',
    'ぴゃ': 'pya', 'ぴゅ': 'pyu', 'ぴょ': 'pyo',
    'みゃ': 'mya', 'みゅ': 'myu', 'みょ': 'myo',
    'りゃ': 'rya', 'りゅ': 'ryu', 'りょ': 'ryo',
    'ふぁ': 'fa', 'ふぃ': 'fi', 'ふぇ': 'fe', 'ふぉ': 'fo',
    'てぃ': 'ti', 'でぃ': 'di', 'うぃ': 'wi', 'うぇ': 'we', 'うぉ': 'wo',
  };

  static const Map<String, String> _hiragana = <String, String>{
    'あ': 'a', 'い': 'i', 'う': 'u', 'え': 'e', 'お': 'o',
    'か': 'ka', 'き': 'ki', 'く': 'ku', 'け': 'ke', 'こ': 'ko',
    'が': 'ga', 'ぎ': 'gi', 'ぐ': 'gu', 'げ': 'ge', 'ご': 'go',
    'さ': 'sa', 'し': 'shi', 'す': 'su', 'せ': 'se', 'そ': 'so',
    'ざ': 'za', 'じ': 'ji', 'ず': 'zu', 'ぜ': 'ze', 'ぞ': 'zo',
    'た': 'ta', 'ち': 'chi', 'つ': 'tsu', 'て': 'te', 'と': 'to',
    'だ': 'da', 'ぢ': 'ji', 'づ': 'zu', 'で': 'de', 'ど': 'do',
    'な': 'na', 'に': 'ni', 'ぬ': 'nu', 'ね': 'ne', 'の': 'no',
    'は': 'ha', 'ひ': 'hi', 'ふ': 'fu', 'へ': 'he', 'ほ': 'ho',
    'ば': 'ba', 'び': 'bi', 'ぶ': 'bu', 'べ': 'be', 'ぼ': 'bo',
    'ぱ': 'pa', 'ぴ': 'pi', 'ぷ': 'pu', 'ぺ': 'pe', 'ぽ': 'po',
    'ま': 'ma', 'み': 'mi', 'む': 'mu', 'め': 'me', 'も': 'mo',
    'や': 'ya', 'ゆ': 'yu', 'よ': 'yo',
    'ら': 'ra', 'り': 'ri', 'る': 'ru', 'れ': 're', 'ろ': 'ro',
    'わ': 'wa', 'ゐ': 'wi', 'ゑ': 'we', 'を': 'o', 'ん': 'n',
    'ゔ': 'vu',
    'ぁ': 'a', 'ぃ': 'i', 'ぅ': 'u', 'ぇ': 'e', 'ぉ': 'o',
    'ゃ': 'ya', 'ゅ': 'yu', 'ょ': 'yo',
  };

  static const Map<int, String> _cyrillic = <int, String>{
    0x0410: 'A', 0x0430: 'a',
    0x0411: 'B', 0x0431: 'b',
    0x0412: 'V', 0x0432: 'v',
    0x0413: 'G', 0x0433: 'g',
    0x0414: 'D', 0x0434: 'd',
    0x0415: 'E', 0x0435: 'e',
    0x0401: 'Yo', 0x0451: 'yo',
    0x0416: 'Zh', 0x0436: 'zh',
    0x0417: 'Z', 0x0437: 'z',
    0x0418: 'I', 0x0438: 'i',
    0x0419: 'Y', 0x0439: 'y',
    0x041A: 'K', 0x043A: 'k',
    0x041B: 'L', 0x043B: 'l',
    0x041C: 'M', 0x043C: 'm',
    0x041D: 'N', 0x043D: 'n',
    0x041E: 'O', 0x043E: 'o',
    0x041F: 'P', 0x043F: 'p',
    0x0420: 'R', 0x0440: 'r',
    0x0421: 'S', 0x0441: 's',
    0x0422: 'T', 0x0442: 't',
    0x0423: 'U', 0x0443: 'u',
    0x0424: 'F', 0x0444: 'f',
    0x0425: 'Kh', 0x0445: 'kh',
    0x0426: 'Ts', 0x0446: 'ts',
    0x0427: 'Ch', 0x0447: 'ch',
    0x0428: 'Sh', 0x0448: 'sh',
    0x0429: 'Shch', 0x0449: 'shch',
    0x042A: '', 0x044A: '',
    0x042B: 'Y', 0x044B: 'y',
    0x042C: "'", 0x044C: "'",
    0x042D: 'E', 0x044D: 'e',
    0x042E: 'Yu', 0x044E: 'yu',
    0x042F: 'Ya', 0x044F: 'ya',
    0x0406: 'I', 0x0456: 'i',
    0x0407: 'Yi', 0x0457: 'yi',
    0x0404: 'Ye', 0x0454: 'ye',
    0x0490: 'G', 0x0491: 'g',
  };

  /// Returns true if [text] contains Hangul, Hiragana/Katakana, or Cyrillic.
  static bool needsRomanization(String text) {
    for (final code in text.runes) {
      if ((code >= 0xAC00 && code <= 0xD7A3) ||
          (code >= 0x3040 && code <= 0x30FF) ||
          (code >= 0x0400 && code <= 0x04FF)) {
        return true;
      }
    }
    return false;
  }

  /// Normalizes Katakana (`0x30A1..0x30F6`) to Hiragana (`0x3041..0x3096`).
  static String _toHiraganaChar(int code) {
    if (code >= 0x30A1 && code <= 0x30F6) {
      return String.fromCharCode(code - 0x60);
    }
    return String.fromCharCode(code);
  }

  /// Converts a single lyric line to Latin romanization offline.
  static String romanizeLine(String line) {
    if (line.isEmpty || !needsRomanization(line)) return line;

    final runes = line.runes.toList(growable: false);
    final out = StringBuffer();
    String lastRomanized = '';
    var pendingGeminate = false;

    for (var i = 0; i < runes.length; i++) {
      final code = runes[i];

      // Korean Hangul syllable decomposition
      if (code >= 0xAC00 && code <= 0xD7A3) {
        final base = code - 0xAC00;
        final initial = base ~/ 588;
        final medial = (base % 588) ~/ 28;
        final finalIdx = base % 28;
        final syl =
            '${_hangulInitials[initial]}${_hangulMedials[medial]}${_hangulFinals[finalIdx]}';
        out.write(syl);
        lastRomanized = syl;
        pendingGeminate = false;
        continue;
      }

      // Katakana/Hiragana long vowel mark
      if (code == 0x30FC) {
        final vowel = _lastVowel(lastRomanized);
        if (vowel != null) {
          out.write(vowel);
          lastRomanized = vowel;
        }
        pendingGeminate = false;
        continue;
      }

      // Japanese small tsu (consonant doubling)
      if (code == 0x3063 || code == 0x30C3) {
        pendingGeminate = true;
        continue;
      }

      // Hiragana & Katakana
      if (code >= 0x3040 && code <= 0x30FF) {
        final currentHira = _toHiraganaChar(code);
        String? rom;
        if (i + 1 < runes.length) {
          final nextCode = runes[i + 1];
          if (nextCode >= 0x3040 && nextCode <= 0x30FF) {
            final pair = '$currentHira${_toHiraganaChar(nextCode)}';
            final digraph = _kanaDigraphs[pair];
            if (digraph != null) {
              rom = digraph;
              i++; // Consume trailing small kana
            }
          }
        }
        rom ??= _hiragana[currentHira];
        if (rom != null) {
          if (pendingGeminate && rom.isNotEmpty) {
            final first = rom[0];
            if (!_isVowel(first)) {
              out.write(first == 'c' && rom.startsWith('ch') ? 't' : first);
            }
          }
          out.write(rom);
          lastRomanized = rom;
          pendingGeminate = false;
          continue;
        }
      }

      // Cyrillic
      final cyr = _cyrillic[code];
      if (cyr != null) {
        out.write(cyr);
        lastRomanized = cyr;
        pendingGeminate = false;
        continue;
      }

      pendingGeminate = false;
      final ch = String.fromCharCode(code);
      out.write(ch);
      lastRomanized = ch;
    }

    return out.toString();
  }

  /// Returns a list aligned 1-to-1 with [lines], containing `null` for lines
  /// that do not require romanization or remain unchanged.
  static List<String?> romanizeLines(List<LyricLine> lines) {
    return List<String?>.generate(lines.length, (i) {
      final original = lines[i].text.trim();
      if (original.isEmpty || !needsRomanization(original)) return null;
      final romanized = romanizeLine(original).trim();
      if (romanized.isEmpty || romanized == original) return null;
      return romanized;
    }, growable: false);
  }

  static bool _isVowel(String ch) {
    final lower = ch.toLowerCase();
    return lower == 'a' ||
        lower == 'e' ||
        lower == 'i' ||
        lower == 'o' ||
        lower == 'u';
  }

  static String? _lastVowel(String s) {
    for (var i = s.length - 1; i >= 0; i--) {
      final ch = s[i].toLowerCase();
      if (_isVowel(ch)) return ch;
    }
    return null;
  }
}
