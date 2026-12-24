import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/device/device_tier_service.dart';

/// SharedPreferences key storing the user override for faster glass rendering.
///
/// - `null` (key absent): auto-select based on [DeviceTier].
/// - `true`: force faster glass (capped blur sigma).
/// - `false`: force full blur (uncapped on mid-range / flagship).
const String kFasterGlassModeKey = 'faster_glass_mode';

final deviceTierServiceProvider = Provider<DeviceTierService>((ref) {
  return const DeviceTierService();
});

final deviceTierProvider = FutureProvider<DeviceTier>((ref) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return DeviceTier.midRange;
  }
  final service = ref.watch(deviceTierServiceProvider);
  return service.detectTier();
});

final audioOutputInfoProvider = FutureProvider<AudioOutputInfo>((ref) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return AudioOutputInfo.speaker;
  }
  final service = ref.watch(deviceTierServiceProvider);
  return service.getAudioOutputInfo();
});

class FasterGlassNotifier extends AsyncNotifier<bool?> {
  @override
  Future<bool?> build() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(kFasterGlassModeKey);
    } catch (_) {
      return null;
    }
  }

  Future<void> setMode(bool? enabled) async {
    state = AsyncValue.data(enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (enabled == null) {
        await prefs.remove(kFasterGlassModeKey);
      } else {
        await prefs.setBool(kFasterGlassModeKey, enabled);
      }
    } catch (_) {
      // Keep in-memory state if SharedPreferences is unavailable (e.g. tests).
    }
  }
}

final fasterGlassProvider = AsyncNotifierProvider<FasterGlassNotifier, bool?>(
  FasterGlassNotifier.new,
);

/// Resolves whether faster glass blur capping should be active.
///
/// Returns `true` if forced on, `false` if forced off, otherwise
/// `tier != DeviceTier.flagship`.
final shouldUseFasterGlassProvider = Provider<bool>((ref) {
  final override = ref.watch(fasterGlassProvider).value;
  if (override != null) return override;
  final tier = ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
  return tier != DeviceTier.flagship;
});
