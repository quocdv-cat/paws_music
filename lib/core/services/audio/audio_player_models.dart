import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../../../models/song.dart';

enum RepeatMode { off, all, one }

enum ShuffleMode { off, on }

/// Immutable state for A-B section looping on the current track.
@immutable
class ABLoopState {
  const ABLoopState({this.start, this.end});

  final Duration? start;
  final Duration? end;

  bool get hasStart => start != null;
  bool get isActive => start != null && end != null && end! > start!;

  ABLoopState copyWith({
    Duration? start,
    Duration? end,
    bool clearEnd = false,
  }) {
    return ABLoopState(
      start: start ?? this.start,
      end: clearEnd ? null : (end ?? this.end),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ABLoopState &&
          runtimeType == other.runtimeType &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// Opt-in configuration for gentle volume fade-out / fade-in transitions
/// across track switches. Disabled by default to preserve deterministic
/// instant track switches unless explicitly enabled by the user.
@immutable
class AudioCrossfadeConfig {
  const AudioCrossfadeConfig({
    this.enabled = false,
    this.fadeOutDuration = const Duration(milliseconds: 450),
    this.fadeInDuration = const Duration(milliseconds: 600),
    this.steps = 8,
  });

  final bool enabled;
  final Duration fadeOutDuration;
  final Duration fadeInDuration;
  final int steps;

  Duration get clampedFadeOut =>
      Duration(milliseconds: fadeOutDuration.inMilliseconds.clamp(0, 6000));

  Duration get clampedFadeIn =>
      Duration(milliseconds: fadeInDuration.inMilliseconds.clamp(0, 6000));

  Duration get totalDuration =>
      enabled ? clampedFadeOut + clampedFadeIn : Duration.zero;

  int get clampedSteps => steps.clamp(1, 30);

  factory AudioCrossfadeConfig.fromSeconds(int seconds) {
    final clamped = seconds.clamp(0, 12);
    if (clamped <= 0) {
      return const AudioCrossfadeConfig(enabled: false);
    }
    return AudioCrossfadeConfig(
      enabled: true,
      fadeOutDuration: Duration(milliseconds: (clamped * 500).clamp(200, 6000)),
      fadeInDuration: Duration(milliseconds: (clamped * 500).clamp(200, 6000)),
      steps: (clamped * 3).clamp(6, 24),
    );
  }

  AudioCrossfadeConfig copyWith({
    bool? enabled,
    Duration? fadeOutDuration,
    Duration? fadeInDuration,
    int? steps,
  }) {
    return AudioCrossfadeConfig(
      enabled: enabled ?? this.enabled,
      fadeOutDuration: fadeOutDuration ?? this.fadeOutDuration,
      fadeInDuration: fadeInDuration ?? this.fadeInDuration,
      steps: steps ?? this.steps,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AudioCrossfadeConfig &&
        other.enabled == enabled &&
        other.fadeOutDuration == fadeOutDuration &&
        other.fadeInDuration == fadeInDuration &&
        other.steps == steps;
  }

  @override
  int get hashCode =>
      Object.hash(enabled, fadeOutDuration, fadeInDuration, steps);
}

class PlayerStateModel {
  const PlayerStateModel({
    this.currentSong,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.queue = const [],
    this.currentIndex = 0,
    this.shuffleMode = ShuffleMode.off,
    this.repeatMode = RepeatMode.off,
    this.volume = 1.0,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.processingState = ProcessingState.idle,
    this.isTransitioningTrack = false,
    this.lastError,
  });

  final Song? currentSong;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;
  final List<Song> queue;
  final int currentIndex;
  final ShuffleMode shuffleMode;
  final RepeatMode repeatMode;
  final double volume;
  final double speed;
  final double pitch;
  final ProcessingState processingState;
  final bool isTransitioningTrack;
  final String? lastError;

  PlayerStateModel copyWith({
    Song? currentSong,
    bool clearCurrentSong = false,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    Duration? bufferedPosition,
    List<Song>? queue,
    int? currentIndex,
    ShuffleMode? shuffleMode,
    RepeatMode? repeatMode,
    double? volume,
    double? speed,
    double? pitch,
    ProcessingState? processingState,
    bool? isTransitioningTrack,
    String? lastError,
    bool clearError = false,
  }) {
    return PlayerStateModel(
      currentSong: clearCurrentSong ? null : (currentSong ?? this.currentSong),
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      shuffleMode: shuffleMode ?? this.shuffleMode,
      repeatMode: repeatMode ?? this.repeatMode,
      volume: volume ?? this.volume,
      speed: speed ?? this.speed,
      pitch: pitch ?? this.pitch,
      processingState: processingState ?? this.processingState,
      isTransitioningTrack: isTransitioningTrack ?? this.isTransitioningTrack,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}
