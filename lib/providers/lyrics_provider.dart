import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/audio/paws_audio_handler.dart';
import '../core/services/lyrics/instrumental_filter.dart';
import '../core/services/lyrics/lrc_parser.dart';
import '../core/services/lyrics/lyrics_romanizer.dart';
import '../core/services/lyrics/lyrics_translation_service.dart';
import '../models/song.dart';
import '../repositories/lyrics_repository.dart';
import '../repositories/settings_repository.dart';
import 'player_provider.dart';
import 'settings_provider.dart';

/// Describes the active audio output route returned by the platform channel
/// `com.example.paws_music/device_info` method `"getAudioOutputInfo"`.
@immutable
class AudioOutputInfo {
  const AudioOutputInfo({
    this.outputKey = 'speaker',
    this.isBluetooth = false,
    this.estimatedLatencyMs = 0,
  });

  final String outputKey;
  final bool isBluetooth;
  final int estimatedLatencyMs;

  factory AudioOutputInfo.fromMap(Map<dynamic, dynamic>? map) {
    if (map == null) return const AudioOutputInfo();
    final rawKey = (map['outputKey'] as String?)?.trim() ?? '';
    final outputKey = rawKey.isNotEmpty ? rawKey : 'speaker';
    final isBluetooth = map['isBluetooth'] == true;
    final rawLatency = map['estimatedLatencyMs'];
    final estimatedLatencyMs =
        rawLatency is num ? rawLatency.round().clamp(0, 1500) : 0;
    return AudioOutputInfo(
      outputKey: outputKey,
      isBluetooth: isBluetooth,
      estimatedLatencyMs: estimatedLatencyMs,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AudioOutputInfo &&
        other.outputKey == outputKey &&
        other.isBluetooth == isBluetooth &&
        other.estimatedLatencyMs == estimatedLatencyMs;
  }

  @override
  int get hashCode => Object.hash(outputKey, isBluetooth, estimatedLatencyMs);
}

const MethodChannel _deviceInfoChannel =
    MethodChannel('com.example.paws_music/device_info');

/// Reads active audio output info from the native platform channel with a
/// fail-safe fallback to speaker / 0ms latency.
Future<AudioOutputInfo> readAudioOutputInfo({
  MethodChannel channel = _deviceInfoChannel,
}) async {
  try {
    final map = await channel.invokeMapMethod<String, dynamic>(
      'getAudioOutputInfo',
    );
    return AudioOutputInfo.fromMap(map);
  } catch (_) {
    return const AudioOutputInfo();
  }
}

/// Computes the effective lyrics sync delay in milliseconds for [output].
///
/// Positive values delay lyric progression to match delayed audio (such as
/// Bluetooth latency), matching [ParsedLyrics.findActiveLineIndex].
int computeEffectiveLyricsDelayMs({
  required Map<String, int> perOutputDelays,
  required int fallbackDelayMs,
  required AudioOutputInfo output,
  required bool autoBluetoothOffset,
}) {
  final saved = perOutputDelays[output.outputKey] ?? fallbackDelayMs;
  final btOffset = (autoBluetoothOffset && output.isBluetooth)
      ? output.estimatedLatencyMs.clamp(0, 1500)
      : 0;
  return (saved + btOffset).clamp(-3000, 3000);
}

final audioOutputInfoReaderProvider = Provider<Future<AudioOutputInfo> Function()>(
  (ref) => readAudioOutputInfo,
);

final audioOutputInfoProvider = FutureProvider<AudioOutputInfo>((ref) async {
  final reader = ref.watch(audioOutputInfoReaderProvider);
  return reader();
});

class AutoBluetoothLyricsOffsetNotifier extends Notifier<bool> {
  bool _hasLocalOverride = false;

  @override
  bool build() {
    _hasLocalOverride = false;
    _loadSaved();
    return false;
  }

  Future<void> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved =
          prefs.getBool(SettingsRepository.keyAutoBluetoothLyricsOffset) ??
              false;
      if (!ref.mounted || _hasLocalOverride) return;
      state = saved;
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    _hasLocalOverride = true;
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(
        SettingsRepository.keyAutoBluetoothLyricsOffset,
        enabled,
      );
    } catch (_) {}
  }

  Future<void> toggle() => setEnabled(!state);
}

final autoBluetoothLyricsOffsetProvider =
    NotifierProvider<AutoBluetoothLyricsOffsetNotifier, bool>(
  AutoBluetoothLyricsOffsetNotifier.new,
);

class LyricsDelayPerOutputNotifier extends Notifier<Map<String, int>> {
  bool _hasLocalOverride = false;

  @override
  Map<String, int> build() {
    _hasLocalOverride = false;
    _loadSaved();
    return const <String, int>{};
  }

  Future<void> _loadSaved() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(SettingsRepository.keyLyricsDelayPerOutput);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final loaded = <String, int>{};
      for (final entry in decoded.entries) {
        final key = entry.key.trim();
        final value = entry.value;
        if (key.isNotEmpty && value is num) {
          loaded[key] = value.round().clamp(-3000, 3000);
        }
      }
      if (!ref.mounted || _hasLocalOverride) return;
      state = Map<String, int>.unmodifiable(loaded);
    } catch (_) {}
  }

  Future<void> setDelayForOutput(String outputKey, int ms) async {
    final key = outputKey.trim();
    if (key.isEmpty) return;
    _hasLocalOverride = true;
    final clamped = ms.clamp(-3000, 3000);
    final updated = Map<String, int>.from(state)..[key] = clamped;
    state = Map<String, int>.unmodifiable(updated);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        SettingsRepository.keyLyricsDelayPerOutput,
        jsonEncode(updated),
      );
    } catch (_) {}
  }

  Future<void> clearDelayForOutput(String outputKey) async {
    final key = outputKey.trim();
    if (!state.containsKey(key)) return;
    _hasLocalOverride = true;
    final updated = Map<String, int>.from(state)..remove(key);
    state = Map<String, int>.unmodifiable(updated);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        SettingsRepository.keyLyricsDelayPerOutput,
        jsonEncode(updated),
      );
    } catch (_) {}
  }
}

final lyricsDelayPerOutputProvider =
    NotifierProvider<LyricsDelayPerOutputNotifier, Map<String, int>>(
  LyricsDelayPerOutputNotifier.new,
);

final lyricsRepositoryProvider = Provider<LyricsRepository>((ref) {
  final repo = LyricsRepository();
  ref.onDispose(repo.close);
  return repo;
});

enum LyricsSecondaryMode { off, romanize, translate }

class LyricsSecondaryModeNotifier extends Notifier<LyricsSecondaryMode> {
  @override
  LyricsSecondaryMode build() => LyricsSecondaryMode.off;

  void setMode(LyricsSecondaryMode mode) => state = mode;

  void cycleMode() {
    state = switch (state) {
      LyricsSecondaryMode.off => LyricsSecondaryMode.romanize,
      LyricsSecondaryMode.romanize => LyricsSecondaryMode.translate,
      LyricsSecondaryMode.translate => LyricsSecondaryMode.off,
    };
  }
}

final lyricsSecondaryModeProvider =
    NotifierProvider<LyricsSecondaryModeNotifier, LyricsSecondaryMode>(
  LyricsSecondaryModeNotifier.new,
);

final lyricsTranslationServiceProvider =
    Provider<LyricsTranslationService>((ref) {
  final service = LyricsTranslationService();
  ref.onDispose(service.close);
  return service;
});

final songSecondaryLyricsProvider = FutureProvider.family<
    List<String?>,
    ({Song song, LyricsSecondaryMode mode, String targetLang})>(
  (ref, args) async {
    if (args.mode == LyricsSecondaryMode.off) {
      return const [];
    }
    final lyrics = await ref.watch(songLyricsProvider(args.song).future);
    if (lyrics == null || lyrics.isEmpty) {
      return const [];
    }
    if (args.mode == LyricsSecondaryMode.romanize) {
      return LyricsRomanizer.romanizeLines(lyrics.lines);
    }
    return ref.read(lyricsTranslationServiceProvider).translateLines(
          songId: args.song.id,
          lines: lyrics.lines,
          targetLang: args.targetLang,
        );
  },
);

class LyricsDelayNotifier extends Notifier<int> {
  bool _hasLocalOverride = false;
  int _legacySavedMs = 0;

  @override
  int build() {
    _hasLocalOverride = false;
    final output = ref.watch(audioOutputInfoProvider).asData?.value ??
        const AudioOutputInfo();
    final perOutput = ref.watch(lyricsDelayPerOutputProvider);
    final initial = perOutput[output.outputKey] ?? _legacySavedMs;
    _loadSaved(output.outputKey);
    return initial;
  }

  String get _currentOutputKey =>
      ref.read(audioOutputInfoProvider).asData?.value.outputKey ?? 'speaker';

  Future<void> _loadSaved(String outputKey) async {
    try {
      final saved = await ref.read(lyricsRepositoryProvider).getLyricsDelayMs();
      _legacySavedMs = saved;
      if (!ref.mounted || _hasLocalOverride) return;
      final perOutput = ref.read(lyricsDelayPerOutputProvider);
      state = perOutput[outputKey] ?? saved;
    } catch (_) {}
  }

  Future<void> setDelay(int ms) async {
    _hasLocalOverride = true;
    final next = ms.clamp(-3000, 3000);
    _legacySavedMs = next;
    state = next;
    final outputKey = _currentOutputKey;
    await ref
        .read(lyricsDelayPerOutputProvider.notifier)
        .setDelayForOutput(outputKey, next);
    await ref.read(lyricsRepositoryProvider).setLyricsDelayMs(next);
  }

  Future<void> adjust(int deltaMs) async {
    await setDelay(state + deltaMs);
  }

  Future<void> reset() async {
    await setDelay(0);
  }
}

final lyricsDelayMsProvider = NotifierProvider<LyricsDelayNotifier, int>(
  LyricsDelayNotifier.new,
);

/// Effective lyrics sync offset including optional Bluetooth auto-compensation.
final effectiveLyricsDelayMsProvider = Provider<int>((ref) {
  final manualDelay = ref.watch(lyricsDelayMsProvider);
  final perOutput = ref.watch(lyricsDelayPerOutputProvider);
  final output = ref.watch(audioOutputInfoProvider).asData?.value ??
      const AudioOutputInfo();
  final autoBt = ref.watch(autoBluetoothLyricsOffsetProvider);

  return computeEffectiveLyricsDelayMs(
    perOutputDelays: perOutput,
    fallbackDelayMs: manualDelay,
    output: output,
    autoBluetoothOffset: autoBt,
  );
});

final songLyricsProvider =
    FutureProvider.family<ParsedLyrics?, Song>((ref, song) async {
  final repository = ref.watch(lyricsRepositoryProvider);
  return repository.getLyricsForSong(song);
});

final currentSongLyricsProvider =
    FutureProvider<ParsedLyrics?>((ref) async {
  final currentSong = ref.watch(
    currentSongProvider.select((async) => async.asData?.value),
  );
  if (currentSong == null) return null;

  final repository = ref.watch(lyricsRepositoryProvider);
  return repository.getLyricsForSong(currentSong);
});

final activeLyricIndexProvider = Provider<int>((ref) {
  final progress = ref.watch(
    playbackProgressProvider.select((async) => async.asData?.value),
  );
  final lyrics = ref.watch(
    currentSongLyricsProvider.select((async) => async.asData?.value),
  );
  final delayMs = ref.watch(effectiveLyricsDelayMsProvider);

  if (progress == null || lyrics == null || !lyrics.isSynced) {
    return -1;
  }

  return lyrics.findActiveLineIndex(progress.position, extraOffsetMs: delayMs);
});

/// Overridable reference to the active [PawsAudioHandler] for testing.
final pawsAudioHandlerProvider = Provider<PawsAudioHandler?>(
  (ref) => PawsMediaSessionService.handler,
);

/// Pushes only line-change updates to the media notification artist slot when
/// `liveLyricsInNotification` is enabled and playback is active.
final liveLyricsNotificationSyncProvider = Provider<void>((ref) {
  final enabled = ref.watch(
    appearanceSettingsProvider.select(
      (async) => async.asData?.value.liveLyricsInNotification ?? false,
    ),
  );
  final handler = ref.watch(pawsAudioHandlerProvider);
  if (handler == null) return;

  ref.onDispose(handler.clearLiveLyricLine);

  final isPlaying = ref.watch(
    isPlayingProvider.select((async) => async.asData?.value ?? false),
  );
  if (!enabled || !isPlaying) {
    handler.clearLiveLyricLine();
    return;
  }

  final lyrics = ref.watch(
    currentSongLyricsProvider.select((async) => async.asData?.value),
  );
  final activeIndex = ref.watch(activeLyricIndexProvider);

  if (lyrics == null ||
      !lyrics.isSynced ||
      activeIndex < 0 ||
      activeIndex >= lyrics.lines.length) {
    handler.clearLiveLyricLine();
    return;
  }

  final rawLine = lyrics.lines[activeIndex].text.trim();
  if (rawLine.isEmpty || InstrumentalFilter.isPlaceholder(rawLine)) {
    handler.clearLiveLyricLine();
    return;
  }

  handler.updateLiveLyricLine(rawLine);
});
