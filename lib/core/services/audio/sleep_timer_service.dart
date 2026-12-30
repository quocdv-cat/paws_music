import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rxdart/rxdart.dart';

import 'audio_player_service.dart';

class SleepTimerService {
  SleepTimerService._internal([this._playerService]);

  @visibleForTesting
  factory SleepTimerService.forTesting({AudioPlayerService? playerService}) =>
      SleepTimerService._internal(playerService);

  static final SleepTimerService instance = SleepTimerService._internal();

  final AudioPlayerService? _playerService;
  AudioPlayerService get _player => _playerService ?? AudioPlayerService.instance;

  Timer? _countdownTimer;
  StreamSubscription<PlayerStateModel>? _songChangeSubscription;
  String? _targetSongId;
  bool _isFadingOut = false;
  bool _disposed = false;

  final BehaviorSubject<Duration?> _remainingController =
      BehaviorSubject<Duration?>.seeded(null);

  Stream<Duration?> get remainingStream => _remainingController.stream;
  Duration? get remaining => _disposed ? null : _remainingController.value;
  bool get isDisposed => _disposed;
  bool get isActive =>
      !_disposed && (_remainingController.value != null || _isStopAfterCurrentSong);

  bool _isStopAfterCurrentSong = false;
  bool get isStopAfterCurrentSong => _isStopAfterCurrentSong;

  void _emitRemaining(Duration? value) {
    if (!_remainingController.isClosed) {
      _remainingController.add(value);
    }
  }

  void setTimer(Duration duration) {
    if (_disposed) return;
    cancel();
    if (duration <= Duration.zero) {
      _executeStop();
      return;
    }
    _isStopAfterCurrentSong = false;
    _isFadingOut = false;

    var secondsLeft = duration.inSeconds;
    _emitRemaining(Duration(seconds: secondsLeft));

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      secondsLeft--;
      if (secondsLeft <= 10 &&
          secondsLeft > 0 &&
          !_isFadingOut &&
          _player.currentState.isPlaying) {
        _isFadingOut = true;
        _player.fadeOutAndPause(
          duration: Duration(seconds: secondsLeft),
        );
      }

      if (secondsLeft <= 0) {
        _countdownTimer?.cancel();
        _countdownTimer = null;
        _emitRemaining(null);
        if (!_isFadingOut || _player.currentState.isPlaying) {
          _executeStop();
        }
        _isFadingOut = false;
      } else {
        _emitRemaining(Duration(seconds: secondsLeft));
      }
    });
  }

  void setStopAfterCurrentSong() {
    if (_disposed) return;
    cancel();
    _isStopAfterCurrentSong = true;
    _emitRemaining(null);

    final currentSong = _player;
    // Track current playing song ID
    _songChangeSubscription = currentSong.stateStream.listen((state) {
      if (_disposed) return;
      if (_targetSongId == null && state.currentSong != null) {
        _targetSongId = state.currentSong!.id;
      } else if (_targetSongId != null &&
          (state.currentSong == null ||
              state.currentSong!.id != _targetSongId)) {
        // Song changed or playback finished
        cancel();
        _executeStop();
      }
    });
  }

  void clearStopAfterCurrentSong() {
    if (!_isStopAfterCurrentSong) return;
    _songChangeSubscription?.cancel();
    _songChangeSubscription = null;
    _targetSongId = null;
    _isStopAfterCurrentSong = false;
    _emitRemaining(null);
  }

  void cancel() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _songChangeSubscription?.cancel();
    _songChangeSubscription = null;
    _targetSongId = null;
    _isStopAfterCurrentSong = false;
    if (_isFadingOut) {
      _isFadingOut = false;
      _player.cancelSleepFade();
    }
    _emitRemaining(null);
  }

  void _executeStop() {
    _player.pause();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    cancel();
    if (!_remainingController.isClosed) {
      _remainingController.close();
    }
  }
}
