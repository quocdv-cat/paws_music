import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/repositories/settings_repository.dart';

void main() {
  group('Settings Models & StorageStats Tests', () {
    test('PlaybackSettings defaults', () {
      const settings = PlaybackSettings();
      expect(settings.resumePlayback, isTrue);
      expect(settings.autoPlay, isTrue);
      expect(settings.rememberQueue, isTrue);
      expect(settings.defaultShuffle, isFalse);
      expect(settings.defaultRepeat, 'off');
      expect(settings.enableNotification, isTrue);
    });

    test('PlaybackSettings copyWith', () {
      const settings = PlaybackSettings();
      final updated = settings.copyWith(
        resumePlayback: false,
        defaultRepeat: 'all',
      );
      expect(updated.resumePlayback, isFalse);
      expect(updated.defaultRepeat, 'all');
      expect(updated.autoPlay, isTrue);
    });

    test('StorageStats formatted size calculation', () {
      const statsZero = StorageStats(
        songCount: 0,
        albumCount: 0,
        artistCount: 0,
        playlistCount: 0,
        totalBytes: 0,
      );
      expect(statsZero.formattedStorageSize, '0 B');

      const statsMB = StorageStats(
        songCount: 50,
        albumCount: 5,
        artistCount: 10,
        playlistCount: 2,
        totalBytes: 52428800, // 50 MB
      );
      expect(statsMB.formattedStorageSize, '50.0 MB');

      const statsGB = StorageStats(
        songCount: 2000,
        albumCount: 100,
        artistCount: 200,
        playlistCount: 10,
        totalBytes: 2147483648, // 2 GB
      );
      expect(statsGB.formattedStorageSize, '2.0 GB');
    });

    test('SleepTimerService cancel and state', () {
      final timerService = SleepTimerService.instance;
      expect(timerService.isActive, isFalse);
      expect(timerService.remaining, isNull);

      timerService.setTimer(const Duration(minutes: 15));
      expect(timerService.isActive, isTrue);
      expect(timerService.remaining?.inMinutes, equals(15));

      timerService.cancel();
      expect(timerService.isActive, isFalse);
      expect(timerService.remaining, isNull);
    });
  });
}

