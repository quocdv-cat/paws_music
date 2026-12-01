import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';

void main() {
  group('LRC Parser Tests', () {
    test('Parse standard synced LRC with centiseconds', () {
      const lrc = '''
[ti:Midnight City]
[ar:M83]
[al:Hurry Up, We're Dreaming]
[offset:0]
[00:05.10]Waiting in a car
[00:10.50]Waiting for a ride in the dark
[00:15.90]The night city grows
''';

      final parsed = LrcParser.parse(lrc);

      expect(parsed.isSynced, isTrue);
      expect(parsed.title, 'Midnight City');
      expect(parsed.artist, 'M83');
      expect(parsed.album, "Hurry Up, We're Dreaming");
      expect(parsed.lines.length, 3);

      expect(parsed.lines[0].text, 'Waiting in a car');
      expect(parsed.lines[0].timestamp, const Duration(seconds: 5, milliseconds: 100));

      expect(parsed.lines[1].text, 'Waiting for a ride in the dark');
      expect(parsed.lines[1].timestamp, const Duration(seconds: 10, milliseconds: 500));

      expect(parsed.lines[2].text, 'The night city grows');
      expect(parsed.lines[2].timestamp, const Duration(seconds: 15, milliseconds: 900));
    });

    test('Parse LRC with milliseconds and multiple timestamps per line', () {
      const lrc = '''
[00:02.125]First line
[00:08.000][00:18.500]Repeated chorus
[00:25.00]Ending line
''';

      final parsed = LrcParser.parse(lrc);

      expect(parsed.isSynced, isTrue);
      expect(parsed.lines.length, 4);

      // Should be sorted chronologically
      expect(parsed.lines[0].timestamp, const Duration(seconds: 2, milliseconds: 125));
      expect(parsed.lines[0].text, 'First line');

      expect(parsed.lines[1].timestamp, const Duration(seconds: 8));
      expect(parsed.lines[1].text, 'Repeated chorus');

      expect(parsed.lines[2].timestamp, const Duration(seconds: 18, milliseconds: 500));
      expect(parsed.lines[2].text, 'Repeated chorus');

      expect(parsed.lines[3].timestamp, const Duration(seconds: 25));
      expect(parsed.lines[3].text, 'Ending line');
    });

    test('Parse plain text lyrics without timestamps (unsynced fallback)', () {
      const plainText = '''
Is this the real life?
Is this just fantasy?
Caught in a landslide, no escape from reality
''';

      final parsed = LrcParser.parse(plainText);

      expect(parsed.isSynced, isFalse);
      expect(parsed.lines.length, 3);
      expect(parsed.lines[0].text, 'Is this the real life?');
      expect(parsed.lines[1].text, 'Is this just fantasy?');
      expect(parsed.lines[2].text, 'Caught in a landslide, no escape from reality');
    });

    test('Parse empty or whitespace string', () {
      final parsed = LrcParser.parse('   \n\n   ');
      expect(parsed.isEmpty, isTrue);
      expect(parsed.lines, isEmpty);
      expect(parsed.isSynced, isFalse);
    });

    test('Active lyric line index finder', () {
      const lrc = '''
[00:05.00]Line 1
[00:10.00]Line 2
[00:20.00]Line 3
[00:30.00]Line 4
''';

      final parsed = LrcParser.parse(lrc);

      // Before first line
      expect(parsed.findActiveLineIndex(const Duration(seconds: 2)), equals(-1));

      // Exactly at Line 1
      expect(parsed.findActiveLineIndex(const Duration(seconds: 5)), equals(0));

      // Between Line 1 and Line 2
      expect(parsed.findActiveLineIndex(const Duration(seconds: 8)), equals(0));

      // At Line 2
      expect(parsed.findActiveLineIndex(const Duration(seconds: 10)), equals(1));

      // Between Line 2 and Line 3
      expect(parsed.findActiveLineIndex(const Duration(seconds: 15)), equals(1));

      // At Line 3
      expect(parsed.findActiveLineIndex(const Duration(seconds: 20)), equals(2));

      // At Line 4
      expect(parsed.findActiveLineIndex(const Duration(seconds: 30)), equals(3));

      // Far beyond last line
      expect(parsed.findActiveLineIndex(const Duration(seconds: 120)), equals(3));
    });

    test('Active lyric line index with offset', () {
      const lrcWithOffset = '''
[offset:1000]
[00:05.00]Line with +1000ms offset
[00:10.00]Next line
''';

      final parsed = LrcParser.parse(lrcWithOffset);
      expect(parsed.offsetMs, 1000);

      // At 5.0s, with offset +1000ms, effective playback timestamp is 4.0s (before line 1)
      expect(parsed.findActiveLineIndex(const Duration(milliseconds: 5000)), equals(-1));

      // At 6.0s, with offset +1000ms, effective playback timestamp is 5.0s (Line 1 active)
      expect(parsed.findActiveLineIndex(const Duration(milliseconds: 6000)), equals(0));
    });
  });
}

