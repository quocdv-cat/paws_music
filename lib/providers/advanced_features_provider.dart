import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/audio/equalizer_service.dart';
import '../models/song.dart';
import '../repositories/history_repository.dart';
import 'database_provider.dart';
import 'discovery_provider.dart';
import 'library_provider.dart';
import 'player_provider.dart';

// ==================== Equalizer Provider ====================

final equalizerServiceProvider = Provider<EqualizerService>((ref) {
  return EqualizerService.instance;
});

class EqualizerNotifier extends AsyncNotifier<EqualizerState> {
  @override
  Future<EqualizerState> build() async {
    final service = ref.watch(equalizerServiceProvider);
    return service.loadState();
  }

  Future<void> toggleEnabled() async {
    final current = state.value ?? const EqualizerState();
    final updated = current.copyWith(enabled: !current.enabled);
    await _save(updated);
  }

  Future<void> setPreset(String presetName) async {
    final current = state.value ?? const EqualizerState();
    final presetBands = EqualizerState.presets[presetName];
    if (presetBands != null) {
      final updated = current.copyWith(
        currentPreset: presetName,
        bands: List<double>.from(presetBands),
      );
      await _save(updated);
    }
  }

  Future<void> setBandGain(int index, double gainDb) async {
    final current = state.value ?? const EqualizerState();
    final newBands = List<double>.from(current.bands);
    if (index >= 0 && index < newBands.length) {
      newBands[index] = gainDb;
      final updated = current.copyWith(
        currentPreset: 'Custom',
        bands: newBands,
      );
      await _save(updated);
    }
  }

  Future<void> setBassBoost(double value) async {
    final current = state.value ?? const EqualizerState();
    final updated = current.copyWith(bassBoost: value.clamp(0.0, 1.0));
    await _save(updated);
  }

  Future<void> setVirtualizer(double value) async {
    final current = state.value ?? const EqualizerState();
    final updated = current.copyWith(virtualizer: value.clamp(0.0, 1.0));
    await _save(updated);
  }

  Future<void> reset() async {
    const defaultState = EqualizerState();
    await _save(defaultState);
  }

  Future<void> _save(EqualizerState newState) async {
    final service = ref.read(equalizerServiceProvider);
    await service.saveState(newState);
    await ref.read(audioPlayerServiceProvider).applyEqualizerState(newState);
    state = AsyncValue.data(newState);
  }
}

final equalizerStateProvider =
    AsyncNotifierProvider<EqualizerNotifier, EqualizerState>(
  EqualizerNotifier.new,
);

// ==================== History Providers ====================

class HistoryPeriodNotifier extends Notifier<HistoryPeriod> {
  @override
  HistoryPeriod build() => HistoryPeriod.today;

  void setPeriod(HistoryPeriod period) => state = period;
}

final historyPeriodProvider =
    NotifierProvider<HistoryPeriodNotifier, HistoryPeriod>(
  HistoryPeriodNotifier.new,
);

final filteredHistoryProvider =
    FutureProvider<List<HistoryEntry>>((ref) async {
  final period = ref.watch(historyPeriodProvider);
  final repo = ref.watch(historyRepositoryProvider);
  return repo.getHistoryEntriesByPeriod(period);
});

// ==================== Statistics Model & Provider ====================

class DetailedStatistics {
  const DetailedStatistics({
    required this.totalSongs,
    required this.totalAlbums,
    required this.totalArtists,
    required this.totalListeningTimeMs,
    this.mostPlayedSong,
    this.mostPlayedArtist,
    this.mostPlayedAlbum,
    this.rankedSongs = const [],
    this.rankedArtists = const [],
    this.rankedAlbums = const [],
  });

  final int totalSongs;
  final int totalAlbums;
  final int totalArtists;
  final int totalListeningTimeMs;
  final Song? mostPlayedSong;
  final MapEntry<String, int>? mostPlayedArtist;
  final MapEntry<String, int>? mostPlayedAlbum;
  final List<Song> rankedSongs;
  final List<MapEntry<String, int>> rankedArtists;
  final List<MapEntry<String, int>> rankedAlbums;
}

final detailedStatisticsProvider =
    FutureProvider<DetailedStatistics>((ref) async {
  final songRepo = ref.watch(songRepositoryProvider);
  final albumRepo = ref.watch(albumRepositoryProvider);
  final artistRepo = ref.watch(artistRepositoryProvider);
  final historyRepo = ref.watch(historyRepositoryProvider);

  final allSongs = await songRepo.getAllSongs();
  final allAlbums = await albumRepo.getAlbums();
  final allArtists = await artistRepo.getArtists();
  final totalTimeMs = await historyRepo.getTotalListeningTimeMs();

  // Ranked songs
  final songsWithPlays = allSongs.where((s) => s.playCount > 0).toList()
    ..sort((a, b) => b.playCount.compareTo(a.playCount));

  // Ranked artists
  final artistPlays = <String, int>{};
  for (final song in allSongs) {
    if (song.playCount > 0 && song.artist.isNotEmpty && song.artist != 'Unknown Artist') {
      artistPlays[song.artist] = (artistPlays[song.artist] ?? 0) + song.playCount;
    }
  }
  final rankedArtists = artistPlays.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));

  // Ranked albums
  final albumPlays = <String, int>{};
  for (final song in allSongs) {
    if (song.playCount > 0 && song.album.isNotEmpty && song.album != 'Unknown Album') {
      albumPlays[song.album] = (albumPlays[song.album] ?? 0) + song.playCount;
    }
  }
  final rankedAlbums = albumPlays.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));

  return DetailedStatistics(
    totalSongs: allSongs.length,
    totalAlbums: allAlbums.length,
    totalArtists: allArtists.length,
    totalListeningTimeMs: totalTimeMs,
    mostPlayedSong: songsWithPlays.firstOrNull,
    mostPlayedArtist: rankedArtists.firstOrNull,
    mostPlayedAlbum: rankedAlbums.firstOrNull,
    rankedSongs: songsWithPlays,
    rankedArtists: rankedArtists,
    rankedAlbums: rankedAlbums,
  );
});

// ==================== Advanced Playback Settings ====================

class AdvancedPlaybackSettings {
  const AdvancedPlaybackSettings({
    this.playbackSpeed = 1.0,
    this.pitch = 1.0,
    this.gaplessPlayback = true,
    this.crossfadeSeconds = 0,
    this.volumeNormalization = false,
  });

  final double playbackSpeed;
  final double pitch;
  final bool gaplessPlayback;
  final int crossfadeSeconds;
  final bool volumeNormalization;

  AdvancedPlaybackSettings copyWith({
    double? playbackSpeed,
    double? pitch,
    bool? gaplessPlayback,
    int? crossfadeSeconds,
    bool? volumeNormalization,
  }) {
    return AdvancedPlaybackSettings(
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      pitch: pitch ?? this.pitch,
      gaplessPlayback: gaplessPlayback ?? this.gaplessPlayback,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
      volumeNormalization: volumeNormalization ?? this.volumeNormalization,
    );
  }
}

class AdvancedPlaybackNotifier extends Notifier<AdvancedPlaybackSettings> {
  @override
  AdvancedPlaybackSettings build() => const AdvancedPlaybackSettings();

  void setPlaybackSpeed(double speed) {
    state = state.copyWith(playbackSpeed: speed);
    ref.read(audioPlayerServiceProvider).setSpeed(speed);
  }

  void setPitch(double pitch) {
    state = state.copyWith(pitch: pitch);
    ref.read(audioPlayerServiceProvider).setPitch(pitch);
  }

  void toggleGaplessPlayback() {
    state = state.copyWith(gaplessPlayback: !state.gaplessPlayback);
  }

  void setCrossfadeSeconds(int seconds) {
    state = state.copyWith(crossfadeSeconds: seconds);
    ref.read(audioPlayerServiceProvider).applyAdvancedSettings(crossfadeSeconds: seconds);
  }

  void toggleVolumeNormalization() {
    final next = !state.volumeNormalization;
    state = state.copyWith(volumeNormalization: next);
    ref.read(audioPlayerServiceProvider).applyAdvancedSettings(volumeNormalization: next);
  }
}

final advancedPlaybackSettingsProvider =
    NotifierProvider<AdvancedPlaybackNotifier, AdvancedPlaybackSettings>(
  AdvancedPlaybackNotifier.new,
);
