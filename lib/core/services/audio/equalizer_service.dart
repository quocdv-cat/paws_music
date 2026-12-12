import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Maps a 5-band (or arbitrary-length) preset gain curve to [targetCount] bands
/// using piecewise-linear interpolation across normalized frequency positions.
List<double> interpolatePresetBands(List<double> preset5Bands, int targetCount) {
  if (targetCount <= 0) return const [];
  if (preset5Bands.isEmpty) {
    return List<double>.filled(targetCount, 0.0, growable: false);
  }
  if (preset5Bands.length == 1) {
    final v = preset5Bands.first.isFinite ? preset5Bands.first : 0.0;
    return List<double>.filled(targetCount, v, growable: false);
  }
  if (targetCount == 1) {
    final v = preset5Bands.first.isFinite ? preset5Bands.first : 0.0;
    return List<double>.unmodifiable([v]);
  }
  if (targetCount == preset5Bands.length) {
    return List<double>.unmodifiable(
      preset5Bands.map((v) => v.isFinite ? v : 0.0),
    );
  }

  final srcMax = preset5Bands.length - 1;
  final dstMax = targetCount - 1;
  return List<double>.generate(targetCount, (i) {
    final pos = (i / dstMax) * srcMax;
    final lowerIdx = pos.floor().clamp(0, srcMax);
    final upperIdx = pos.ceil().clamp(0, srcMax);
    final frac = pos - lowerIdx;
    final a = preset5Bands[lowerIdx].isFinite ? preset5Bands[lowerIdx] : 0.0;
    final b = preset5Bands[upperIdx].isFinite ? preset5Bands[upperIdx] : 0.0;
    final interpolated = a + (b - a) * frac;
    return interpolated.isFinite ? interpolated : 0.0;
  }, growable: false);
}

/// Hardware parameters probed from AndroidEqualizer (or safe 5-band defaults).
@immutable
class EqualizerDeviceParams {
  const EqualizerDeviceParams({
    this.bandCount = 5,
    this.bandLabels = EqualizerState.bandLabels,
    this.minDecibels = EqualizerState.minBandGainDb,
    this.maxDecibels = EqualizerState.maxBandGainDb,
    this.hasProbedHardware = false,
    List<double>? defaultBands,
  }) :
       // ignore: prefer_initializing_formals
       _defaultBands = defaultBands;

  final int bandCount;
  final List<String> bandLabels;
  final double minDecibels;
  final double maxDecibels;
  final bool hasProbedHardware;
  final List<double>? _defaultBands;

  List<double> get defaultBands =>
      _defaultBands ?? List<double>.filled(bandCount, 0.0, growable: false);

  static String formatFrequencyHz(double hz) {
    if (!hz.isFinite || hz <= 0) return '0 Hz';
    if (hz >= 1000.0) {
      final khz = hz / 1000.0;
      if ((khz - khz.roundToDouble()).abs() < 0.05) {
        return '${khz.round()} kHz';
      }
      return '${khz.toStringAsFixed(1)} kHz';
    }
    return '${hz.round()} Hz';
  }

  static List<double> interpolatePresetBands(
    List<double> preset5Bands,
    int targetCount,
  ) =>
      _interpolatePresetBandsTop(preset5Bands, targetCount);

  factory EqualizerDeviceParams.fromHardware({
    required double minDecibels,
    required double maxDecibels,
    required List<double> centerFrequenciesHz,
  }) {
    final safeMin = minDecibels.isFinite
        ? minDecibels
        : EqualizerState.minBandGainDb;
    final safeMax = (maxDecibels.isFinite && maxDecibels > safeMin)
        ? maxDecibels
        : (safeMin < EqualizerState.maxBandGainDb
            ? EqualizerState.maxBandGainDb
            : safeMin + 1.0);
    final hasBands = centerFrequenciesHz.isNotEmpty;
    final count =
        hasBands ? centerFrequenciesHz.length : EqualizerState.bandLabels.length;
    final labels = hasBands
        ? centerFrequenciesHz.map(formatFrequencyHz).toList(growable: false)
        : List<String>.unmodifiable(EqualizerState.bandLabels);
    return EqualizerDeviceParams(
      bandCount: count,
      bandLabels: labels,
      minDecibels: safeMin,
      maxDecibels: safeMax,
      hasProbedHardware: true,
      defaultBands: List<double>.filled(count, 0.0, growable: false),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is EqualizerDeviceParams &&
        other.bandCount == bandCount &&
        listEquals(other.bandLabels, bandLabels) &&
        other.minDecibels == minDecibels &&
        other.maxDecibels == maxDecibels &&
        other.hasProbedHardware == hasProbedHardware &&
        listEquals(other.defaultBands, defaultBands);
  }

  @override
  int get hashCode => Object.hash(
        bandCount,
        Object.hashAll(bandLabels),
        minDecibels,
        maxDecibels,
        hasProbedHardware,
        Object.hashAll(defaultBands),
      );
}

List<double> _interpolatePresetBandsTop(
  List<double> preset5Bands,
  int targetCount,
) =>
    interpolatePresetBands(preset5Bands, targetCount);

class EqualizerState {
  const EqualizerState({
    this.enabled = true,
    this.currentPreset = 'Normal',
    this.bands = const [0.0, 0.0, 0.0, 0.0, 0.0],
    this.bassBoost = 0.0,
    this.virtualizer = 0.0,
    this.reverb = 0.0,
    this.isHardwareSupported = true,
    this.bassBoostSupported = true,
    this.virtualizerSupported = true,
    this.reverbSupported = true,
  });

  final bool enabled;
  final String currentPreset;
  final List<double> bands; // N bands in dB (clamped to hardware range)
  final double bassBoost; // 0.0 to 1.0
  final double virtualizer; // 0.0 to 1.0
  final double reverb; // 0.0 to 1.0
  final bool isHardwareSupported;
  final bool bassBoostSupported;
  final bool virtualizerSupported;
  final bool reverbSupported;

  static const double minBandGainDb = -10.0;
  static const double maxBandGainDb = 10.0;
  static const double minHardwareGainDb = -24.0;
  static const double maxHardwareGainDb = 24.0;
  static const double maxAutoHeadroomAttenuationDb = 12.0;
  static const double maxBassBoostHeadroomDb = 6.0;

  /// Returns a non-positive headroom attenuation in dB (in `[-12.0, 0.0]`)
  /// to prevent digital clipping (`> 0 dBFS`) when positive EQ bands and/or
  /// BassBoost are enabled. Returns `0.0` when disabled or flat/cut-only.
  double computeAutoHeadroomDb() {
    if (!enabled) return 0.0;
    var maxPositiveBandDb = 0.0;
    for (final gain in bands) {
      if (gain.isFinite && gain > maxPositiveBandDb) {
        maxPositiveBandDb = gain;
      }
    }
    final clampedBass = bassBoost.isFinite ? bassBoost.clamp(0.0, 1.0) : 0.0;
    final bassDb = clampedBass * maxBassBoostHeadroomDb;
    if (maxPositiveBandDb <= 0.0 && bassDb <= 0.0) return 0.0;
    final dominant = maxPositiveBandDb >= bassDb ? maxPositiveBandDb : bassDb;
    final secondary = maxPositiveBandDb >= bassDb ? bassDb : maxPositiveBandDb;
    final combined = (dominant + 0.5 * secondary)
        .clamp(0.0, maxAutoHeadroomAttenuationDb)
        .toDouble();
    return combined <= 0.0 ? 0.0 : -combined;
  }

  static const List<String> bandLabels = [
    '60 Hz',
    '230 Hz',
    '910 Hz',
    '3.6 kHz',
    '14 kHz',
  ];

  static const Map<String, List<double>> presets = {
    'Normal': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Flat': [0.0, 0.0, 0.0, 0.0, 0.0],
    'Classical': [4.0, 3.0, -1.0, 2.0, 3.0],
    'Dance': [3.0, 5.0, 2.0, 1.0, 4.0],
    'Hip-Hop': [5.0, 3.0, 0.0, 1.0, 4.0],
    'Jazz': [3.0, 2.0, 1.0, 2.0, 4.0],
    'Pop': [-1.0, 2.0, 5.0, 2.0, -1.0],
    'Rock': [4.0, 2.0, -1.0, 3.0, 5.0],
    'Vocal': [-2.0, 1.0, 4.0, 3.0, 1.0],
  };

  static double clampBandGain(
    double gainDb, {
    double minDb = minBandGainDb,
    double maxDb = maxBandGainDb,
  }) {
    if (!gainDb.isFinite) return 0.0;
    final lo = minDb.isFinite ? minDb : minBandGainDb;
    final hi = (maxDb.isFinite && maxDb > lo) ? maxDb : maxBandGainDb;
    return gainDb.clamp(lo, hi).toDouble();
  }

  static List<double> interpolatePresetBands(
    List<double> preset5Bands,
    int targetCount,
  ) =>
      _interpolatePresetBandsTop(preset5Bands, targetCount);

  static double _clampUnit(double value) {
    if (!value.isFinite) return 0.0;
    return value.clamp(0.0, 1.0).toDouble();
  }

  EqualizerState copyWith({
    bool? enabled,
    String? currentPreset,
    List<double>? bands,
    double? bassBoost,
    double? virtualizer,
    double? reverb,
    bool? isHardwareSupported,
    bool? bassBoostSupported,
    bool? virtualizerSupported,
    bool? reverbSupported,
  }) {
    return EqualizerState(
      enabled: enabled ?? this.enabled,
      currentPreset: currentPreset ?? this.currentPreset,
      bands: bands ?? this.bands,
      bassBoost: bassBoost ?? this.bassBoost,
      virtualizer: virtualizer ?? this.virtualizer,
      reverb: reverb ?? this.reverb,
      isHardwareSupported: isHardwareSupported ?? this.isHardwareSupported,
      bassBoostSupported: bassBoostSupported ?? this.bassBoostSupported,
      virtualizerSupported: virtualizerSupported ?? this.virtualizerSupported,
      reverbSupported: reverbSupported ?? this.reverbSupported,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'currentPreset': currentPreset,
        'bands': bands,
        'bassBoost': bassBoost,
        'virtualizer': virtualizer,
        'reverb': reverb,
      };

  factory EqualizerState.fromJson(Map<String, dynamic> json) {
    final rawList = json['bands'] as List<dynamic>?;
    final parsedBands = rawList
        ?.map(
          (e) => e is num
              ? clampBandGain(
                  e.toDouble(),
                  minDb: minHardwareGainDb,
                  maxDb: maxHardwareGainDb,
                )
              : 0.0,
        )
        .toList(growable: false);
    final normalizedBands = (parsedBands == null || parsedBands.isEmpty)
        ? const [0.0, 0.0, 0.0, 0.0, 0.0]
        : List<double>.unmodifiable(parsedBands);

    return EqualizerState(
      enabled: json['enabled'] as bool? ?? true,
      currentPreset: json['currentPreset'] as String? ?? 'Normal',
      bands: normalizedBands,
      bassBoost: _clampUnit((json['bassBoost'] as num?)?.toDouble() ?? 0.0),
      virtualizer: _clampUnit((json['virtualizer'] as num?)?.toDouble() ?? 0.0),
      reverb: _clampUnit((json['reverb'] as num?)?.toDouble() ?? 0.0),
    );
  }
}

class EqualizerService {
  EqualizerService._internal();

  @visibleForTesting
  EqualizerService.forTesting();

  static final EqualizerService instance = EqualizerService._internal();

  static const _prefKey = 'paws_equalizer_settings';

  Future<EqualizerState> loadState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = prefs.getString(_prefKey);
      if (str != null) {
        final map = jsonDecode(str) as Map<String, dynamic>;
        return EqualizerState.fromJson(map);
      }
    } catch (_) {}
    return const EqualizerState();
  }

  Future<void> saveState(EqualizerState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, jsonEncode(state.toJson()));
    } catch (_) {}
  }
}

