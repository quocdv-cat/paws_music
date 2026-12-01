import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class EqualizerState {
  const EqualizerState({
    this.enabled = true,
    this.currentPreset = 'Normal',
    this.bands = const [0.0, 0.0, 0.0, 0.0, 0.0],
    this.bassBoost = 0.0,
    this.virtualizer = 0.0,
    this.isHardwareSupported = true,
  });

  final bool enabled;
  final String currentPreset;
  final List<double> bands; // 5 bands in dB (-10.0 to 10.0)
  final double bassBoost; // 0.0 to 1.0
  final double virtualizer; // 0.0 to 1.0
  final bool isHardwareSupported;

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

  EqualizerState copyWith({
    bool? enabled,
    String? currentPreset,
    List<double>? bands,
    double? bassBoost,
    double? virtualizer,
    bool? isHardwareSupported,
  }) {
    return EqualizerState(
      enabled: enabled ?? this.enabled,
      currentPreset: currentPreset ?? this.currentPreset,
      bands: bands ?? this.bands,
      bassBoost: bassBoost ?? this.bassBoost,
      virtualizer: virtualizer ?? this.virtualizer,
      isHardwareSupported: isHardwareSupported ?? this.isHardwareSupported,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'currentPreset': currentPreset,
        'bands': bands,
        'bassBoost': bassBoost,
        'virtualizer': virtualizer,
      };

  factory EqualizerState.fromJson(Map<String, dynamic> json) {
    return EqualizerState(
      enabled: json['enabled'] as bool? ?? true,
      currentPreset: json['currentPreset'] as String? ?? 'Normal',
      bands: (json['bands'] as List<dynamic>?)
              ?.map((e) => (e as num).toDouble())
              .toList() ??
          const [0.0, 0.0, 0.0, 0.0, 0.0],
      bassBoost: (json['bassBoost'] as num?)?.toDouble() ?? 0.0,
      virtualizer: (json['virtualizer'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class EqualizerService {
  EqualizerService._internal();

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

