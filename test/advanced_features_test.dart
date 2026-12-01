import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/repositories/history_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Equalizer Tests', () {
    test('Verify all 9 presets are defined with 5 bands', () {
      final presets = EqualizerState.presets;
      final expectedPresets = [
        'Normal',
        'Flat',
        'Classical',
        'Dance',
        'Hip-Hop',
        'Jazz',
        'Pop',
        'Rock',
        'Vocal',
      ];

      for (final name in expectedPresets) {
        expect(presets.containsKey(name), isTrue, reason: 'Preset $name should exist');
        expect(presets[name]!.length, 5, reason: 'Preset $name should have exactly 5 bands');
      }
    });

    test('EqualizerState copyWith and custom bands', () {
      const state = EqualizerState();
      expect(state.enabled, isTrue);
      expect(state.currentPreset, 'Normal');
      expect(state.bassBoost, 0.0);
      expect(state.virtualizer, 0.0);
      expect(state.bands, equals([0.0, 0.0, 0.0, 0.0, 0.0]));

      final modified = state.copyWith(
        enabled: false,
        currentPreset: 'Rock',
        bands: [4.0, 2.0, -1.0, 2.5, 4.5],
        bassBoost: 0.6,
        virtualizer: 0.4,
      );

      expect(modified.enabled, isFalse);
      expect(modified.currentPreset, 'Rock');
      expect(modified.bassBoost, 0.6);
      expect(modified.virtualizer, 0.4);
      expect(modified.bands[0], 4.0);
      expect(modified.bands[4], 4.5);
    });

    test('EqualizerState JSON serialization / deserialization', () {
      final original = EqualizerState(
        enabled: true,
        currentPreset: 'Jazz',
        bands: [3.5, 1.5, -1.5, 1.0, 3.0],
        bassBoost: 0.5,
        virtualizer: 0.7,
      );

      final json = original.toJson();
      final restored = EqualizerState.fromJson(json);

      expect(restored.enabled, isTrue);
      expect(restored.currentPreset, 'Jazz');
      expect(restored.bassBoost, 0.5);
      expect(restored.virtualizer, 0.7);
      expect(restored.bands, equals([3.5, 1.5, -1.5, 1.0, 3.0]));
    });
  });

  group('Advanced Playback Tests', () {
    test('AdvancedPlaybackSettings defaults and copyWith', () {
      const settings = AdvancedPlaybackSettings();
      expect(settings.playbackSpeed, 1.0);
      expect(settings.pitch, 1.0);
      expect(settings.gaplessPlayback, isTrue);
      expect(settings.crossfadeSeconds, 0);
      expect(settings.volumeNormalization, isFalse);

      final updated = settings.copyWith(
        playbackSpeed: 1.5,
        crossfadeSeconds: 4,
        volumeNormalization: true,
      );

      expect(updated.playbackSpeed, 1.5);
      expect(updated.pitch, 1.0);
      expect(updated.gaplessPlayback, isTrue);
      expect(updated.crossfadeSeconds, 4);
      expect(updated.volumeNormalization, isTrue);
    });
  });

  group('History & Statistics Models Tests', () {
    test('HistoryPeriod enum values', () {
      expect(HistoryPeriod.values.length, 4);
      expect(HistoryPeriod.values, contains(HistoryPeriod.today));
      expect(HistoryPeriod.values, contains(HistoryPeriod.thisWeek));
      expect(HistoryPeriod.values, contains(HistoryPeriod.thisMonth));
      expect(HistoryPeriod.values, contains(HistoryPeriod.allTime));
    });

    test('DetailedStatistics model construction', () {
      final sampleSong1 = Song(
        id: '1',
        title: 'Song A',
        artist: 'Artist 1',
        album: 'Album X',
        albumArtist: 'Artist 1',
        genre: 'Pop',
        year: 2024,
        trackNumber: 1,
        discNumber: 1,
        duration: 200000,
        filePath: '/test/a.mp3',
        fileName: 'a.mp3',
        format: 'mp3',
        bitrate: 320000,
        sampleRate: 44100,
        fileSize: 5000000,
        artworkPath: null,
        dateAdded: DateTime.now(),
        playCount: 15,
        isFavorite: true,
      );
      final sampleSong2 = Song(
        id: '2',
        title: 'Song B',
        artist: 'Artist 2',
        album: 'Album Y',
        albumArtist: 'Artist 2',
        genre: 'Rock',
        year: 2023,
        trackNumber: 2,
        discNumber: 1,
        duration: 180000,
        filePath: '/test/b.mp3',
        fileName: 'b.mp3',
        format: 'mp3',
        bitrate: 320000,
        sampleRate: 44100,
        fileSize: 4500000,
        artworkPath: null,
        dateAdded: DateTime.now(),
        playCount: 10,
        isFavorite: false,
      );

      final stats = DetailedStatistics(
        totalSongs: 2,
        totalAlbums: 2,
        totalArtists: 2,
        totalListeningTimeMs: 4800000,
        mostPlayedSong: sampleSong1,
        mostPlayedArtist: const MapEntry('Artist 1', 15),
        mostPlayedAlbum: const MapEntry('Album X', 15),
        rankedSongs: [sampleSong1, sampleSong2],
        rankedArtists: const [MapEntry('Artist 1', 15), MapEntry('Artist 2', 10)],
        rankedAlbums: const [MapEntry('Album X', 15), MapEntry('Album Y', 10)],
      );

      expect(stats.totalSongs, 2);
      expect(stats.totalAlbums, 2);
      expect(stats.totalArtists, 2);
      expect(stats.totalListeningTimeMs, 4800000);
      expect(stats.mostPlayedSong?.title, 'Song A');
      expect(stats.mostPlayedArtist?.key, 'Artist 1');
      expect(stats.mostPlayedAlbum?.key, 'Album X');
      expect(stats.rankedSongs.length, 2);
    });
  });
}
