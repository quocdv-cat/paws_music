import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/audio/equalizer_service.dart';
import '../core/services/audio/native_audio_effects_service.dart';
import '../core/services/audio/replay_gain_parser.dart';
import '../models/song.dart';

export '../core/services/audio/replay_gain_parser.dart' show ReplayGainMode;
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
  static const Duration _saveDebounceDuration = Duration(milliseconds: 300);

  Timer? _saveDebounceTimer;
  EqualizerState? _pendingPersistState;
  bool _disposed = false;

  @override
  Future<EqualizerState> build() async {
    _disposed = false;
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    _pendingPersistState = null;

    ref.onDispose(() {
      _disposed = true;
      _saveDebounceTimer?.cancel();
      _saveDebounceTimer = null;
      _pendingPersistState = null;
    });

    ref.listen<AsyncValue<EqualizerDeviceParams>>(
      equalizerDeviceParamsProvider,
      (_, next) {
        final params = next.asData?.value;
        if (params != null && params.hasProbedHardware) {
          unawaited(resizeBandsIfNeeded(params.bandCount));
        }
      },
    );

    final service = ref.watch(equalizerServiceProvider);
    var loaded = await service.loadState();
    final deviceParams = _currentDeviceParams();
    if (deviceParams.hasProbedHardware) {
      loaded = _normalizeToDeviceParams(loaded, deviceParams);
    }
    return _withCapabilities(loaded);
  }

  EqualizerDeviceParams _currentDeviceParams() {
    try {
      final watched = ref.read(equalizerDeviceParamsProvider).asData?.value;
      if (watched != null) return watched;
      final dynamic svc = ref.read(audioPlayerServiceProvider);
      final dynamic current = svc.currentEqualizerDeviceParams;
      if (current is EqualizerDeviceParams) return current;
    } catch (_) {}
    return const EqualizerDeviceParams();
  }

  EqualizerState _normalizeToDeviceParams(
    EqualizerState eqState,
    EqualizerDeviceParams params,
  ) {
    final targetCount = params.bandCount > 0 ? params.bandCount : eqState.bands.length;
    final source = eqState.bands.length == targetCount
        ? eqState.bands
        : (eqState.currentPreset != 'Custom' &&
                EqualizerState.presets.containsKey(eqState.currentPreset))
            ? EqualizerState.presets[eqState.currentPreset]!
            : eqState.bands;
    final normalized = (source.length == targetCount
            ? source
            : interpolatePresetBands(source, targetCount))
        .map(
          (g) => EqualizerState.clampBandGain(
            g,
            minDb: params.minDecibels,
            maxDb: params.maxDecibels,
          ),
        )
        .toList(growable: false);
    return eqState.copyWith(bands: normalized);
  }

  EqualizerState _withCapabilities(EqualizerState eqState) {
    final caps = NativeAudioEffectsService.instance.lastCapabilities;
    if (!caps.hasProbedHardware) {
      return eqState;
    }
    return eqState.copyWith(
      isHardwareSupported: caps.isHardwareSupported,
      bassBoostSupported: caps.bassBoostSupported,
      virtualizerSupported: caps.virtualizerSupported,
      reverbSupported: caps.reverbSupported,
    );
  }

  Future<void> resizeBandsIfNeeded(int bandCount) async {
    if (bandCount <= 0 || _disposed) return;
    final current = state.value;
    if (current == null) return;
    final deviceParams = _currentDeviceParams();
    final minDb = deviceParams.minDecibels;
    final maxDb = deviceParams.maxDecibels;

    late final List<double> nextBands;
    if (current.bands.length == bandCount) {
      final clamped = current.bands
          .map((g) => EqualizerState.clampBandGain(g, minDb: minDb, maxDb: maxDb))
          .toList(growable: false);
      var changed = false;
      for (var i = 0; i < clamped.length; i++) {
        if (clamped[i] != current.bands[i]) {
          changed = true;
          break;
        }
      }
      if (!changed) return;
      nextBands = clamped;
    } else {
      final source = (current.currentPreset != 'Custom' &&
              EqualizerState.presets.containsKey(current.currentPreset))
          ? EqualizerState.presets[current.currentPreset]!
          : current.bands;
      nextBands = interpolatePresetBands(source, bandCount)
          .map((g) => EqualizerState.clampBandGain(g, minDb: minDb, maxDb: maxDb))
          .toList(growable: false);
    }

    final updated = current.copyWith(bands: nextBands);
    await _flushAndSave(updated);
  }

  Future<void> toggleEnabled() async {
    final current = state.value ?? const EqualizerState();
    final updated = current.copyWith(enabled: !current.enabled);
    await _flushAndSave(updated);
  }

  Future<void> setPreset(String presetName) async {
    final current = state.value ?? const EqualizerState();
    final presetBands = EqualizerState.presets[presetName];
    if (presetBands != null) {
      final deviceParams = _currentDeviceParams();
      final targetCount = deviceParams.hasProbedHardware &&
              deviceParams.bandCount > 0
          ? deviceParams.bandCount
          : current.bands.length;
      final mappedBands = interpolatePresetBands(presetBands, targetCount)
          .map(
            (g) => EqualizerState.clampBandGain(
              g,
              minDb: deviceParams.minDecibels,
              maxDb: deviceParams.maxDecibels,
            ),
          )
          .toList(growable: false);
      final updated = current.copyWith(
        currentPreset: presetName,
        bands: mappedBands,
      );
      await _flushAndSave(updated);
    }
  }

  Future<void> setBandGain(int index, double gainDb) async {
    final current = state.value ?? const EqualizerState();
    final deviceParams = _currentDeviceParams();
    final targetCount = deviceParams.hasProbedHardware &&
            deviceParams.bandCount > 0 &&
            current.bands.length != deviceParams.bandCount
        ? deviceParams.bandCount
        : current.bands.length;
    final newBands = current.bands.length == targetCount
        ? List<double>.from(current.bands)
        : List<double>.from(interpolatePresetBands(current.bands, targetCount));

    if (index >= 0 && index < newBands.length) {
      newBands[index] = EqualizerState.clampBandGain(
        gainDb,
        minDb: deviceParams.minDecibels,
        maxDb: deviceParams.maxDecibels,
      );
      final updated = current.copyWith(
        currentPreset: 'Custom',
        bands: newBands,
      );
      await _applyAndScheduleSave(updated);
    }
  }

  Future<void> setBassBoost(double value) async {
    final current = state.value ?? const EqualizerState();
    final safe = value.isFinite ? value.clamp(0.0, 1.0).toDouble() : 0.0;
    final updated = current.copyWith(bassBoost: safe);
    await _applyAndScheduleSave(updated);
  }

  Future<void> setVirtualizer(double value) async {
    final current = state.value ?? const EqualizerState();
    final safe = value.isFinite ? value.clamp(0.0, 1.0).toDouble() : 0.0;
    final updated = current.copyWith(virtualizer: safe);
    await _applyAndScheduleSave(updated);
  }

  Future<void> setReverb(double value) async {
    final current = state.value ?? const EqualizerState();
    final safe = value.isFinite ? value.clamp(0.0, 1.0).toDouble() : 0.0;
    final updated = current.copyWith(reverb: safe);
    await _applyAndScheduleSave(updated);
  }

  Future<void> reset() async {
    final current = state.value ?? const EqualizerState();
    final deviceParams = _currentDeviceParams();
    final targetCount = deviceParams.hasProbedHardware &&
            deviceParams.bandCount > 0
        ? deviceParams.bandCount
        : current.bands.length;
    final defaultState = EqualizerState(
      bands: List<double>.filled(targetCount, 0.0, growable: false),
    );
    await _flushAndSave(defaultState);
  }

  void _scheduleDebouncedSave(EqualizerState newState) {
    _pendingPersistState = newState;
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = Timer(_saveDebounceDuration, () {
      _saveDebounceTimer = null;
      final toSave = _pendingPersistState;
      _pendingPersistState = null;
      if (_disposed || toSave == null) return;
      unawaited(ref.read(equalizerServiceProvider).saveState(toSave));
    });
  }

  Future<void> _applyAndScheduleSave(EqualizerState newState) async {
    state = AsyncValue.data(_withCapabilities(newState));
    _scheduleDebouncedSave(newState);
    await ref.read(audioPlayerServiceProvider).applyEqualizerState(newState);
    if (_disposed) return;
    _syncCapabilitiesOnCurrentState();
  }

  Future<void> _flushAndSave(EqualizerState newState) async {
    _saveDebounceTimer?.cancel();
    _saveDebounceTimer = null;
    _pendingPersistState = null;
    state = AsyncValue.data(_withCapabilities(newState));
    final service = ref.read(equalizerServiceProvider);
    await service.saveState(newState);
    await ref.read(audioPlayerServiceProvider).applyEqualizerState(newState);
    if (_disposed) return;
    _syncCapabilitiesOnCurrentState();
  }

  void _syncCapabilitiesOnCurrentState() {
    final latest = state.value;
    if (latest == null) return;
    final synced = _withCapabilities(latest);
    if (synced.isHardwareSupported != latest.isHardwareSupported ||
        synced.bassBoostSupported != latest.bassBoostSupported ||
        synced.virtualizerSupported != latest.virtualizerSupported ||
        synced.reverbSupported != latest.reverbSupported) {
      state = AsyncValue.data(synced);
    }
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
  final db = ref.watch(appDatabaseProvider);
  final albumRepo = ref.watch(albumRepositoryProvider);
  final artistRepo = ref.watch(artistRepositoryProvider);
  final historyRepo = ref.watch(historyRepositoryProvider);

  final totalCountRow = await db.customSelect(
    'SELECT COUNT(*) AS c FROM music_songs',
    readsFrom: {db.musicSongs},
  ).getSingle();
  final totalSongs = totalCountRow.read<int>('c');

  final allAlbums = await albumRepo.getAlbums();
  final allArtists = await artistRepo.getArtists();
  final totalTimeMs = await historyRepo.getTotalListeningTimeMs();

  final playedRows = await (db.select(db.musicSongs)
        ..where((t) => t.playCount.isBiggerThanValue(0))
        ..orderBy([
          (t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.desc),
        ]))
      .get();
  final songsWithPlays = playedRows.map(Song.fromDriftRow).toList();

  final artistPlayRows = await db.customSelect(
    '''
    SELECT TRIM(artist) AS k, SUM(play_count) AS plays
    FROM music_songs
    WHERE play_count > 0
      AND TRIM(artist) <> ''
      AND TRIM(artist) <> 'Unknown Artist'
    GROUP BY k
    ORDER BY plays DESC
    ''',
    readsFrom: {db.musicSongs},
  ).get();
  final rankedArtists = [
    for (final row in artistPlayRows)
      MapEntry(row.read<String>('k'), row.read<int>('plays')),
  ];

  final albumPlayRows = await db.customSelect(
    '''
    SELECT TRIM(album) AS k, SUM(play_count) AS plays
    FROM music_songs
    WHERE play_count > 0
      AND TRIM(album) <> ''
      AND TRIM(album) <> 'Unknown Album'
    GROUP BY k
    ORDER BY plays DESC
    ''',
    readsFrom: {db.musicSongs},
  ).get();
  final rankedAlbums = [
    for (final row in albumPlayRows)
      MapEntry(row.read<String>('k'), row.read<int>('plays')),
  ];

  return DetailedStatistics(
    totalSongs: totalSongs,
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
    this.replayGainMode = ReplayGainMode.off,
    this.smartQueueEnabled = false,
  });

  final double playbackSpeed;
  final double pitch;
  final bool gaplessPlayback;
  final int crossfadeSeconds;
  final bool volumeNormalization;
  final ReplayGainMode replayGainMode;
  final bool smartQueueEnabled;

  AdvancedPlaybackSettings copyWith({
    double? playbackSpeed,
    double? pitch,
    bool? gaplessPlayback,
    int? crossfadeSeconds,
    bool? volumeNormalization,
    ReplayGainMode? replayGainMode,
    bool? smartQueueEnabled,
  }) {
    final resolvedMode = replayGainMode ??
        (volumeNormalization == null
            ? this.replayGainMode
            : (volumeNormalization
                ? (this.replayGainMode == ReplayGainMode.off
                    ? ReplayGainMode.track
                    : this.replayGainMode)
                : ReplayGainMode.off));
    final resolvedNorm = volumeNormalization ??
        (replayGainMode != null
            ? replayGainMode != ReplayGainMode.off
            : this.volumeNormalization);
    return AdvancedPlaybackSettings(
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      pitch: pitch ?? this.pitch,
      gaplessPlayback: gaplessPlayback ?? this.gaplessPlayback,
      crossfadeSeconds: crossfadeSeconds ?? this.crossfadeSeconds,
      volumeNormalization: resolvedNorm,
      replayGainMode: resolvedMode,
      smartQueueEnabled: smartQueueEnabled ?? this.smartQueueEnabled,
    );
  }
}

class AdvancedPlaybackNotifier extends Notifier<AdvancedPlaybackSettings> {
  static const _keySpeed = 'adv_playback_speed';
  static const _keyPitch = 'adv_playback_pitch';
  static const _keyGapless = 'adv_gapless_playback';
  static const _keyCrossfade = 'adv_crossfade_seconds';
  static const _keyVolumeNorm = 'adv_volume_normalization';
  static const _keyReplayGainMode = 'adv_replay_gain_mode';
  static const _keySmartQueue = 'adv_smart_queue_enabled';

  bool _hasUserMutation = false;
  bool _disposed = false;

  @override
  AdvancedPlaybackSettings build() {
    _disposed = false;
    _hasUserMutation = false;
    ref.onDispose(() {
      _disposed = true;
    });
    unawaited(_loadPersisted());
    return const AdvancedPlaybackSettings();
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _hasUserMutation) return;

      final speed = (prefs.getDouble(_keySpeed) ?? 1.0).clamp(0.25, 3.0);
      final pitch = (prefs.getDouble(_keyPitch) ?? 1.0).clamp(0.5, 2.0);
      final gapless = prefs.getBool(_keyGapless) ?? true;
      final crossfade = (prefs.getInt(_keyCrossfade) ?? 0).clamp(0, 12);
      var volumeNorm = prefs.getBool(_keyVolumeNorm) ?? false;
      final rgStr = prefs.getString(_keyReplayGainMode);
      final replayGainMode = rgStr != null
          ? ReplayGainMode.values.firstWhere(
              (m) => m.name == rgStr,
              orElse: () =>
                  volumeNorm ? ReplayGainMode.track : ReplayGainMode.off,
            )
          : (volumeNorm ? ReplayGainMode.track : ReplayGainMode.off);
      volumeNorm = replayGainMode != ReplayGainMode.off;
      final smartQueue = prefs.getBool(_keySmartQueue) ?? false;

      final loaded = AdvancedPlaybackSettings(
        playbackSpeed: speed,
        pitch: pitch,
        gaplessPlayback: gapless,
        crossfadeSeconds: crossfade,
        volumeNormalization: volumeNorm,
        replayGainMode: replayGainMode,
        smartQueueEnabled: smartQueue,
      );
      if (_disposed || _hasUserMutation) return;
      state = loaded;

      final playerSvc = ref.read(audioPlayerServiceProvider);
      await playerSvc.applyAdvancedSettings(
        crossfadeSeconds: crossfade,
        volumeNormalization: volumeNorm,
        playbackSpeed: speed,
        pitch: pitch,
        gaplessPlayback: gapless,
      );
      await playerSvc.setReplayGainMode(replayGainMode);
      await playerSvc.setSmartQueueEnabled(smartQueue);
    } catch (_) {}
  }

  Future<void> _persist(AdvancedPlaybackSettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_keySpeed, settings.playbackSpeed);
      await prefs.setDouble(_keyPitch, settings.pitch);
      await prefs.setBool(_keyGapless, settings.gaplessPlayback);
      await prefs.setInt(_keyCrossfade, settings.crossfadeSeconds);
      await prefs.setBool(_keyVolumeNorm, settings.volumeNormalization);
      await prefs.setString(_keyReplayGainMode, settings.replayGainMode.name);
      await prefs.setBool(_keySmartQueue, settings.smartQueueEnabled);
    } catch (_) {}
  }

  void setPlaybackSpeed(double speed) {
    _hasUserMutation = true;
    final safeSpeed = speed.isFinite ? speed.clamp(0.25, 3.0).toDouble() : 1.0;
    state = state.copyWith(playbackSpeed: safeSpeed);
    unawaited(ref.read(audioPlayerServiceProvider).setSpeed(safeSpeed));
    unawaited(_persist(state));
  }

  void setPitch(double pitch) {
    _hasUserMutation = true;
    final safePitch = pitch.isFinite ? pitch.clamp(0.5, 2.0).toDouble() : 1.0;
    state = state.copyWith(pitch: safePitch);
    unawaited(ref.read(audioPlayerServiceProvider).setPitch(safePitch));
    unawaited(_persist(state));
  }

  void toggleGaplessPlayback() {
    _hasUserMutation = true;
    final next = !state.gaplessPlayback;
    state = state.copyWith(gaplessPlayback: next);
    unawaited(
      ref
          .read(audioPlayerServiceProvider)
          .applyAdvancedSettings(gaplessPlayback: next),
    );
    unawaited(_persist(state));
  }

  void setCrossfadeSeconds(int seconds) {
    _hasUserMutation = true;
    final clamped = seconds.clamp(0, 12);
    state = state.copyWith(crossfadeSeconds: clamped);
    unawaited(
      ref
          .read(audioPlayerServiceProvider)
          .applyAdvancedSettings(crossfadeSeconds: clamped),
    );
    unawaited(_persist(state));
  }

  void toggleVolumeNormalization() {
    final nextMode =
        state.volumeNormalization ? ReplayGainMode.off : ReplayGainMode.track;
    setReplayGainMode(nextMode);
  }

  void setReplayGainMode(ReplayGainMode mode) {
    _hasUserMutation = true;
    state = state.copyWith(
      replayGainMode: mode,
      volumeNormalization: mode != ReplayGainMode.off,
    );
    unawaited(ref.read(audioPlayerServiceProvider).setReplayGainMode(mode));
    unawaited(_persist(state));
  }

  void toggleSmartQueue() {
    setSmartQueueEnabled(!state.smartQueueEnabled);
  }

  void setSmartQueueEnabled(bool enabled) {
    _hasUserMutation = true;
    state = state.copyWith(smartQueueEnabled: enabled);
    unawaited(
      ref.read(audioPlayerServiceProvider).setSmartQueueEnabled(enabled),
    );
    unawaited(_persist(state));
  }
}

final advancedPlaybackSettingsProvider =
    NotifierProvider<AdvancedPlaybackNotifier, AdvancedPlaybackSettings>(
  AdvancedPlaybackNotifier.new,
);
