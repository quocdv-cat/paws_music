import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/audio/audio_player_service.dart';
import '../core/services/audio/equalizer_service.dart';
import '../core/services/audio/native_audio_effects_service.dart';
import '../core/services/youtube/sponsorblock_service.dart';
import '../models/song.dart';

final audioPlayerServiceProvider = Provider<AudioPlayerService>((ref) => AudioPlayerService.instance);

final playerStateStreamProvider = StreamProvider.autoDispose<PlayerStateModel>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream;
});

/// Fine-grained stream: Only emits when [currentSong] changes.
/// Prevents widgets from rebuilding on 5Hz position ticks.
final currentSongProvider = StreamProvider.autoDispose<Song?>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.currentSong).distinct();
});

/// Fine-grained stream: Only emits when [isPlaying] toggles.
final isPlayingProvider = StreamProvider.autoDispose<bool>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.isPlaying).distinct();
});

/// Fine-grained stream: Emits playback position and duration for the scrubber slider ONLY.
final playbackProgressProvider = StreamProvider.autoDispose<({Duration position, Duration duration})>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => (position: s.position, duration: s.duration)).distinct();
});

/// Fine-grained stream: Emits boolean indicating whether a track is currently loaded.
/// Used by [AppShell] to show/hide the MiniPlayer without rebuilding on position ticks.
final hasCurrentSongProvider = StreamProvider.autoDispose<bool>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.currentSong != null).distinct();
});

/// Fine-grained stream: Only emits when [shuffleMode] toggles.
final shuffleModeProvider = StreamProvider.autoDispose<ShuffleMode>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.shuffleMode).distinct();
});

/// Fine-grained stream: Only emits when [repeatMode] toggles.
final repeatModeProvider = StreamProvider.autoDispose<RepeatMode>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.repeatMode).distinct();
});

/// Fine-grained stream: Only emits when [speed] changes.
final playbackSpeedProvider = StreamProvider.autoDispose<double>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.speed).distinct();
});

/// Fine-grained stream: Only emits when [pitch] changes.
final playbackPitchProvider = StreamProvider.autoDispose<double>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.stateStream.map((s) => s.pitch).distinct();
});

/// Fine-grained stream: Hardware DSP capabilities and support flags.
final audioEffectsStatusProvider =
    StreamProvider.autoDispose<AudioEffectsStatus>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  return svc.effectsStatusStream;
});

/// Fine-grained stream: Probed AndroidEqualizer band count, labels, and dB bounds.
final equalizerDeviceParamsProvider =
    StreamProvider.autoDispose<EqualizerDeviceParams>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  try {
    return svc.equalizerDeviceParamsStream;
  } catch (_) {
    return Stream.value(const EqualizerDeviceParams());
  }
});

/// Fine-grained stream: Active A-B section loop boundaries for the current track.
final abLoopProvider = StreamProvider.autoDispose<ABLoopState>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  try {
    return svc.abLoopStream;
  } catch (_) {
    return Stream.value(const ABLoopState());
  }
});

/// Fine-grained stream: SponsorBlock non-music segments for the current YouTube track.
final currentSponsorSegmentsProvider =
    StreamProvider.autoDispose<List<SponsorSegment>>((ref) {
  final svc = ref.watch(audioPlayerServiceProvider);
  try {
    return svc.sponsorSegmentsStream;
  } catch (_) {
    return Stream.value(const []);
  }
});

