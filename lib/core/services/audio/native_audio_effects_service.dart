import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hardware DSP capabilities reported by Android's AudioEffectsManager.
@immutable
class AudioEffectsCapabilities {
  const AudioEffectsCapabilities({
    this.bassBoostSupported = false,
    this.virtualizerSupported = false,
    this.reverbSupported = false,
    this.isHardwareSupported = false,
    this.hasProbedHardware = false,
  });

  final bool bassBoostSupported;
  final bool virtualizerSupported;
  final bool reverbSupported;
  final bool isHardwareSupported;
  final bool hasProbedHardware;

  factory AudioEffectsCapabilities.fromMap(
    Map<dynamic, dynamic>? map, {
    bool hasProbedHardware = true,
  }) {
    if (map == null) {
      return AudioEffectsCapabilities(hasProbedHardware: hasProbedHardware);
    }
    final bass = map['bassBoostSupported'] as bool? ?? false;
    final virt = map['virtualizerSupported'] as bool? ?? false;
    final rev = map['reverbSupported'] as bool? ?? false;
    final any = map['isHardwareSupported'] as bool? ?? (bass || virt || rev);
    return AudioEffectsCapabilities(
      bassBoostSupported: bass,
      virtualizerSupported: virt,
      reverbSupported: rev,
      isHardwareSupported: any,
      hasProbedHardware: hasProbedHardware,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AudioEffectsCapabilities &&
        other.bassBoostSupported == bassBoostSupported &&
        other.virtualizerSupported == virtualizerSupported &&
        other.reverbSupported == reverbSupported &&
        other.isHardwareSupported == isHardwareSupported &&
        other.hasProbedHardware == hasProbedHardware;
  }

  @override
  int get hashCode => Object.hash(
        bassBoostSupported,
        virtualizerSupported,
        reverbSupported,
        isHardwareSupported,
        hasProbedHardware,
      );
}

/// Combined DSP status across AndroidEqualizer and native AudioEffect APIs.
@immutable
class AudioEffectsStatus {
  const AudioEffectsStatus({
    this.equalizerSupported = true,
    this.bassBoostSupported = true,
    this.virtualizerSupported = true,
    this.reverbSupported = true,
    this.isHardwareSupported = true,
    this.hasProbedHardware = false,
  });

  final bool equalizerSupported;
  final bool bassBoostSupported;
  final bool virtualizerSupported;
  final bool reverbSupported;
  final bool isHardwareSupported;
  final bool hasProbedHardware;

  @override
  bool operator ==(Object other) {
    return other is AudioEffectsStatus &&
        other.equalizerSupported == equalizerSupported &&
        other.bassBoostSupported == bassBoostSupported &&
        other.virtualizerSupported == virtualizerSupported &&
        other.reverbSupported == reverbSupported &&
        other.isHardwareSupported == isHardwareSupported &&
        other.hasProbedHardware == hasProbedHardware;
  }

  @override
  int get hashCode => Object.hash(
        equalizerSupported,
        bassBoostSupported,
        virtualizerSupported,
        reverbSupported,
        isHardwareSupported,
        hasProbedHardware,
      );
}

/// Injectable delegate for native Android DSP effects so unit tests can mock
/// or intercept calls without triggering [MissingPluginException].
abstract class NativeAudioEffectsDelegate {
  Future<AudioEffectsCapabilities> attachSession(int audioSessionId);

  Future<AudioEffectsCapabilities> setEffects({
    required bool enabled,
    required double bassBoost,
    required double virtualizer,
    required int reverbPreset,
  });

  Future<void> release();
}

class _MethodChannelAudioEffectsDelegate implements NativeAudioEffectsDelegate {
  static const MethodChannel _channel =
      MethodChannel('com.example.paws_music/audio_effects');

  @override
  Future<AudioEffectsCapabilities> attachSession(int audioSessionId) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'attachSession',
        <String, dynamic>{'audioSessionId': audioSessionId},
      );
      return AudioEffectsCapabilities.fromMap(result);
    } on MissingPluginException {
      return const AudioEffectsCapabilities();
    } on PlatformException {
      return const AudioEffectsCapabilities(hasProbedHardware: true);
    }
  }

  @override
  Future<AudioEffectsCapabilities> setEffects({
    required bool enabled,
    required double bassBoost,
    required double virtualizer,
    required int reverbPreset,
  }) async {
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'setEffects',
        <String, dynamic>{
          'enabled': enabled,
          'bassBoost': bassBoost,
          'virtualizer': virtualizer,
          'reverbPreset': reverbPreset,
        },
      );
      return AudioEffectsCapabilities.fromMap(result);
    } on MissingPluginException {
      return const AudioEffectsCapabilities();
    } on PlatformException {
      return const AudioEffectsCapabilities(hasProbedHardware: true);
    }
  }

  @override
  Future<void> release() async {
    try {
      await _channel.invokeMethod<void>('release');
    } on MissingPluginException {
      // Safe no-op when channel is unavailable (e.g. unit tests / non-Android).
    } on PlatformException {
      // Ignore release errors during teardown.
    }
  }
}

/// Service bridging Dart EqualizerState to Android's native BassBoost,
/// Virtualizer, and PresetReverb AudioEffect APIs.
class NativeAudioEffectsService {
  NativeAudioEffectsService({NativeAudioEffectsDelegate? delegate})
      : _delegate = delegate ?? _MethodChannelAudioEffectsDelegate();

  static final NativeAudioEffectsService instance = NativeAudioEffectsService();

  NativeAudioEffectsDelegate _delegate;
  AudioEffectsCapabilities _lastCapabilities = const AudioEffectsCapabilities();

  AudioEffectsCapabilities get lastCapabilities => _lastCapabilities;

  bool get _supportsChannelCalls =>
      (!kIsWeb && Platform.isAndroid) ||
      Platform.environment.containsKey('FLUTTER_TEST');

  /// Replaces the underlying delegate for unit testing; pass `null` to restore
  /// the default [MethodChannel] delegate.
  void setDelegateForTesting(NativeAudioEffectsDelegate? delegate) {
    _delegate = delegate ?? _MethodChannelAudioEffectsDelegate();
    _lastCapabilities = const AudioEffectsCapabilities();
  }

  Future<AudioEffectsCapabilities> attachSession(int audioSessionId) async {
    if (audioSessionId <= 0 || !_supportsChannelCalls) {
      return _lastCapabilities;
    }
    _lastCapabilities = await _delegate.attachSession(audioSessionId);
    return _lastCapabilities;
  }

  Future<AudioEffectsCapabilities> setEffects({
    required bool enabled,
    required double bassBoost,
    required double virtualizer,
    required int reverbPreset,
  }) async {
    if (!_supportsChannelCalls) {
      return _lastCapabilities;
    }
    final safeBass = bassBoost.isFinite ? bassBoost.clamp(0.0, 1.0) : 0.0;
    final safeVirt = virtualizer.isFinite ? virtualizer.clamp(0.0, 1.0) : 0.0;
    final safeReverb = reverbPreset.clamp(0, 6);
    _lastCapabilities = await _delegate.setEffects(
      enabled: enabled,
      bassBoost: safeBass,
      virtualizer: safeVirt,
      reverbPreset: safeReverb,
    );
    return _lastCapabilities;
  }

  Future<void> release() async {
    if (!_supportsChannelCalls) return;
    await _delegate.release();
    _lastCapabilities = const AudioEffectsCapabilities();
  }
}
