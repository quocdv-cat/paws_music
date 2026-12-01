import 'dart:async';

import 'package:rxdart/rxdart.dart';

import 'audio_player_service.dart';

class SleepTimerService {
  SleepTimerService._internal();

  static final SleepTimerService instance = SleepTimerService._internal();

  Timer? _countdownTimer;
  StreamSubscription<PlayerStateModel>? _songChangeSubscription;
  String? _targetSongId;
  bool _isFadingOut = false;

  final BehaviorSubject<Duration?> _remainingController =
      BehaviorSubject<Duration?>.seeded(null);

  Stream<Duration?> get remainingStream => _remainingController.stream;
  Duration? get remaining => _remainingController.value;
  bool get isActive => _remainingController.value != null || _isStopAfterCurrentSong;

  bool _isStopAfterCurrentSong = false;
  bool get isStopAfterCurrentSong => _isStopAfterCurrentSong;

  void setTimer(Duration duration) {
    cancel();
    _isStopAfterCurrentSong = false;
    _isFadingOut = false;

    var secondsLeft = duration.inSeconds;
    _remainingController.add(Duration(seconds: secondsLeft));

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      secondsLeft--;
      if (secondsLeft <= 10 && secondsLeft > 0 && !_isFadingOut) {
        _isFadingOut = true;
        AudioPlayerService.instance.fadeOutAndPause(
          duration: Duration(seconds: secondsLeft),
        );
      }

      if (secondsLeft <= 0) {
        _countdownTimer?.cancel();
        _countdownTimer = null;
        _remainingController.add(null);
        if (!_isFadingOut) {
          _executeStop();
        }
        _isFadingOut = false;
      } else {
        _remainingController.add(Duration(seconds: secondsLeft));
      }
    });
  }

  void setStopAfterCurrentSong() {
    cancel();
    _isStopAfterCurrentSong = true;
    _remainingController.add(null);

    final currentSong = AudioPlayerService.instance;
    // Track current playing song ID
    _songChangeSubscription = currentSong.stateStream.listen((state) {
      if (_targetSongId == null && state.currentSong != null) {
        _targetSongId = state.currentSong!.id;
      } else if (_targetSongId != null &&
          (state.currentSong == null || state.currentSong!.id != _targetSongId)) {
        // Song changed or playback finished
        cancel();
        _executeStop();
      }
    });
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
      AudioPlayerService.instance.cancelSleepFade();
    }
    _remainingController.add(null);
  }

  void _executeStop() {
    AudioPlayerService.instance.pause();
  }

  void dispose() {
    cancel();
    _remainingController.close();
  }
}
