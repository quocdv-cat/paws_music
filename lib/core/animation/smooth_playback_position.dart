import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../providers/player_provider.dart';

/// High-frequency playback position controller backed by a Flutter [Ticker].
///
/// Interpolates smoothly at display refresh rate between real position updates
/// from [playbackProgressProvider], scaled by [playbackSpeedProvider], and
/// freezes immediately whenever playback pauses or buffers.
///
/// Uses zero [Timer]s and is deterministic under `FLUTTER_TEST`.
class SmoothPlaybackPositionController extends ValueNotifier<Duration> {
  SmoothPlaybackPositionController({
    required TickerProvider vsync,
    Duration initialPosition = Duration.zero,
    Duration initialDuration = Duration.zero,
    double initialSpeed = 1.0,
    bool initialIsPlaying = false,
    bool initialIsBuffering = false,
    String? initialTrackId,
  })  : _duration = initialDuration < Duration.zero ? Duration.zero : initialDuration,
        _speed = initialSpeed.clamp(0.25, 4.0).toDouble(),
        _isPlaying = initialIsPlaying,
        _isBuffering = initialIsBuffering,
        _trackId = initialTrackId,
        _anchorPosition = _clampDuration(initialPosition, initialDuration),
        _lastReportedPosition = _clampDuration(initialPosition, initialDuration),
        super(_clampDuration(initialPosition, initialDuration)) {
    _ticker = vsync.createTicker(_onTick);
    _updateTickerState();
  }

  /// Drift beyond this threshold triggers an immediate seek snap instead of
  /// gradual convergence.
  static const int seekSnapThresholdMs = 350;

  late final Ticker _ticker;

  Duration _duration;
  double _speed;
  bool _isPlaying;
  bool _isBuffering;
  String? _trackId;

  Duration _anchorPosition;
  Duration _lastReportedPosition;
  Duration _anchorTickElapsed = Duration.zero;
  Duration _currentTickElapsed = Duration.zero;
  bool _disposed = false;

  Duration get duration => _duration;
  double get speed => _speed;
  bool get isPlaying => _isPlaying;
  bool get isBuffering => _isBuffering;
  String? get trackId => _trackId;
  bool get isTicking => _ticker.isActive;

  static Duration _clampDuration(Duration position, Duration duration) {
    if (position <= Duration.zero) return Duration.zero;
    if (duration > Duration.zero && position > duration) return duration;
    return position;
  }

  /// Synchronizes the controller with real player state.
  void sync({
    Duration? position,
    Duration? duration,
    double? speed,
    bool? isPlaying,
    bool? isBuffering,
    String? trackId,
    bool notify = true,
  }) {
    if (_disposed) return;

    final nextDuration = duration != null
        ? (duration < Duration.zero ? Duration.zero : duration)
        : _duration;
    final nextSpeed =
        (speed ?? _speed).clamp(0.25, 4.0).toDouble();
    final nextIsPlaying = isPlaying ?? _isPlaying;
    final nextIsBuffering = isBuffering ?? _isBuffering;
    final trackChanged = trackId != null && trackId != _trackId;

    if (trackId != null) {
      _trackId = trackId;
    }
    _duration = nextDuration;

    if (trackChanged) {
      final snapped = _clampDuration(position ?? Duration.zero, nextDuration);
      _speed = nextSpeed;
      _isPlaying = nextIsPlaying;
      _isBuffering = nextIsBuffering;
      _lastReportedPosition = snapped;
      _anchorPosition = snapped;
      _anchorTickElapsed = Duration.zero;
      _currentTickElapsed = Duration.zero;
      _updateTickerState();
      _setValue(snapped, notify: notify);
      return;
    }

    if (position != null) {
      final clampedPos = _clampDuration(position, nextDuration);
      final positionChanged = clampedPos != _lastReportedPosition;
      final driftMs = (clampedPos - value).inMilliseconds;
      final isBackwardsSeek = clampedPos < _lastReportedPosition;
      final shouldSnap = !nextIsPlaying ||
          nextIsBuffering ||
          isBackwardsSeek ||
          driftMs.abs() > seekSnapThresholdMs;

      if (shouldSnap) {
        if (positionChanged || driftMs != 0) {
          _anchorPosition = clampedPos;
          _anchorTickElapsed = _currentTickElapsed;
          _setValue(clampedPos, notify: notify);
        }
      } else if (positionChanged && driftMs != 0) {
        // Gentle convergence during steady playback avoids visible micro-jumps
        // between ticker frames and lower-frequency player position ticks.
        final blendedMs = value.inMilliseconds + (driftMs * 0.4).round();
        final blended = _clampDuration(
          Duration(milliseconds: blendedMs),
          nextDuration,
        );
        _anchorPosition = blended;
        _anchorTickElapsed = _currentTickElapsed;
        _setValue(blended, notify: notify);
      }

      _lastReportedPosition = clampedPos;
    } else if (nextDuration > Duration.zero && value > nextDuration) {
      _anchorPosition = nextDuration;
      _anchorTickElapsed = _currentTickElapsed;
      _setValue(nextDuration, notify: notify);
    }

    if (nextSpeed != _speed) {
      _anchorPosition = value;
      _anchorTickElapsed = _currentTickElapsed;
      _speed = nextSpeed;
    }

    _isPlaying = nextIsPlaying;
    _isBuffering = nextIsBuffering;
    _updateTickerState();
  }

  /// Immediately snaps to [position] and re-anchors ticker interpolation.
  void snapTo(Duration position, {bool notify = true}) {
    if (_disposed) return;
    final clamped = _clampDuration(position, _duration);
    _lastReportedPosition = clamped;
    _anchorPosition = clamped;
    _anchorTickElapsed = _currentTickElapsed;
    _setValue(clamped, notify: notify);
  }

  /// Resets position and clears track state.
  void reset({Duration position = Duration.zero, bool notify = true}) {
    if (_disposed) return;
    _trackId = null;
    _isPlaying = false;
    _isBuffering = false;
    _lastReportedPosition = position;
    _anchorPosition = position;
    _anchorTickElapsed = Duration.zero;
    _currentTickElapsed = Duration.zero;
    _updateTickerState();
    _setValue(position, notify: notify);
  }

  void _updateTickerState() {
    final shouldTick = _isPlaying && !_isBuffering && !_disposed;
    if (shouldTick && !_ticker.isActive) {
      _anchorPosition = value;
      _anchorTickElapsed = Duration.zero;
      _currentTickElapsed = Duration.zero;
      _ticker.start();
    } else if (!shouldTick && _ticker.isActive) {
      _anchorPosition = value;
      _ticker.stop();
      _anchorTickElapsed = Duration.zero;
      _currentTickElapsed = Duration.zero;
    }
  }

  void _onTick(Duration elapsed) {
    if (_disposed || !_isPlaying || _isBuffering) return;
    _currentTickElapsed = elapsed;
    final dtMicros = (elapsed - _anchorTickElapsed).inMicroseconds;
    if (dtMicros <= 0) return;

    final scaledDelta = Duration(microseconds: (dtMicros * _speed).round());
    final next = _clampDuration(_anchorPosition + scaledDelta, _duration);
    _setValue(next, notify: true);
  }

  void _setValue(Duration next, {required bool notify}) {
    if (value == next) return;
    if (notify) {
      value = next;
    } else {
      // ignore: invalid_use_of_protected_member
      super.value = next;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_ticker.isActive) {
      _ticker.stop();
    }
    _ticker.dispose();
    super.dispose();
  }
}

/// Connects a [SmoothPlaybackPositionController] to real Riverpod playback
/// providers without rebuilding its child on every position tick.
class SmoothPlaybackPositionScope extends ConsumerStatefulWidget {
  const SmoothPlaybackPositionScope({
    super.key,
    required this.builder,
  });

  final Widget Function(
    BuildContext context,
    SmoothPlaybackPositionController controller,
  ) builder;

  @override
  ConsumerState<SmoothPlaybackPositionScope> createState() =>
      _SmoothPlaybackPositionScopeState();
}

class _SmoothPlaybackPositionScopeState
    extends ConsumerState<SmoothPlaybackPositionScope>
    with SingleTickerProviderStateMixin {
  late final SmoothPlaybackPositionController _controller;
  String? _lastSongId;

  @override
  void initState() {
    super.initState();
    final progress = ref.read(playbackProgressProvider).asData?.value;
    final speed = ref.read(playbackSpeedProvider).asData?.value ?? 1.0;
    final isPlaying = ref.read(isPlayingProvider).asData?.value ?? false;
    final song = ref.read(currentSongProvider).asData?.value;
    final processingState =
        ref.read(playerStateStreamProvider).asData?.value.processingState;
    final isBuffering = processingState == ProcessingState.buffering ||
        processingState == ProcessingState.loading;

    _lastSongId = song?.id;
    _controller = SmoothPlaybackPositionController(
      vsync: this,
      initialPosition: progress?.position ?? Duration.zero,
      initialDuration: progress?.duration ?? Duration.zero,
      initialSpeed: speed,
      initialIsPlaying: isPlaying,
      initialIsBuffering: isBuffering,
      initialTrackId: song?.id,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<({Duration position, Duration duration})>>(
      playbackProgressProvider,
      (_, next) {
        final data = next.asData?.value;
        if (data == null) return;
        _controller.sync(
          position: data.position,
          duration: data.duration,
        );
      },
    );

    ref.listen<AsyncValue<double>>(playbackSpeedProvider, (_, next) {
      final speed = next.asData?.value;
      if (speed == null) return;
      _controller.sync(speed: speed);
    });

    ref.listen<AsyncValue<bool>>(isPlayingProvider, (_, next) {
      final isPlaying = next.asData?.value;
      if (isPlaying == null) return;
      _controller.sync(isPlaying: isPlaying);
    });

    ref.listen<ProcessingState?>(
      playerStateStreamProvider.select((s) => s.asData?.value.processingState),
      (_, processingState) {
        if (processingState == null) return;
        final buffering = processingState == ProcessingState.buffering ||
            processingState == ProcessingState.loading;
        _controller.sync(isBuffering: buffering);
      },
    );

    ref.listen(currentSongProvider, (prev, next) {
      final song = next.asData?.value;
      if (song == null) {
        _lastSongId = null;
        _controller.reset();
        return;
      }
      final newSongId = song.id;
      if (newSongId != _lastSongId) {
        final hadPreviousSong = _lastSongId != null;
        _lastSongId = newSongId;
        final songDuration = song.duration > 0
            ? Duration(milliseconds: song.duration)
            : Duration.zero;
        if (hadPreviousSong) {
          // On track change, never carry over the previous track's non-zero
          // position before playbackProgressProvider emits the reset position.
          final progress = ref.read(playbackProgressProvider).asData?.value;
          final rawPosition = progress?.position;
          final resetPosition =
              (rawPosition != null && rawPosition <= const Duration(milliseconds: 250))
                  ? rawPosition
                  : Duration.zero;
          _controller.sync(
            trackId: newSongId,
            position: resetPosition,
            duration: songDuration,
          );
        } else {
          final progress = ref.read(playbackProgressProvider).asData?.value;
          _controller.sync(
            trackId: newSongId,
            position: progress?.position ?? Duration.zero,
            duration: progress?.duration ?? songDuration,
          );
        }
      }
    });

    return widget.builder(context, _controller);
  }
}
