import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Performance classification used to tune GPU blur and motion cost.
enum DeviceTier {
  flagship,
  midRange,
  lowEnd,
}

/// Hardware snapshot retrieved from the Android `device_info` MethodChannel.
@immutable
class DeviceInfo {
  const DeviceInfo({
    required this.socModel,
    required this.hardware,
    required this.board,
    required this.sdkInt,
    required this.totalRamMb,
    this.manufacturer = '',
    this.model = '',
  });

  static const DeviceInfo fallback = DeviceInfo(
    socModel: '',
    hardware: '',
    board: '',
    sdkInt: 0,
    totalRamMb: 0,
  );

  final String socModel;
  final String hardware;
  final String board;
  final int sdkInt;
  final int totalRamMb;
  final String manufacturer;
  final String model;

  bool get isFallback => sdkInt <= 0 && totalRamMb <= 0;

  factory DeviceInfo.fromMap(Map<Object?, Object?> map) {
    return DeviceInfo(
      socModel: _readString(map['socModel']),
      hardware: _readString(map['hardware']),
      board: _readString(map['board']),
      sdkInt: _readInt(map['sdkInt']),
      totalRamMb: _readInt(map['totalRamMb']),
      manufacturer: _readString(map['manufacturer']),
      model: _readString(map['model']),
    );
  }
}

/// Active audio output route used for per-output lyrics latency compensation.
@immutable
class AudioOutputInfo {
  const AudioOutputInfo({
    this.outputKey = 'speaker',
    this.isBluetooth = false,
    this.estimatedLatencyMs = 0,
  });

  static const AudioOutputInfo speaker = AudioOutputInfo(
    outputKey: 'speaker',
    isBluetooth: false,
    estimatedLatencyMs: 0,
  );

  final String outputKey;
  final bool isBluetooth;
  final int estimatedLatencyMs;

  factory AudioOutputInfo.fromMap(Map<Object?, Object?>? map) {
    if (map == null) return speaker;
    final key = _readString(map['outputKey']);
    return AudioOutputInfo(
      outputKey: key.isEmpty ? 'speaker' : key,
      isBluetooth: map['isBluetooth'] == true,
      estimatedLatencyMs: _readInt(map['estimatedLatencyMs']).clamp(0, 2000),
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

String _readString(Object? value) {
  if (value is String) return value.trim();
  return '';
}

int _readInt(Object? value) {
  if (value is int) return value;
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

/// Queries Android device hardware and classifies runtime rendering tier.
class DeviceTierService {
  const DeviceTierService({
    this.channel = defaultChannel,
  });

  static const String channelName = 'com.example.paws_music/device_info';
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  final MethodChannel channel;

  static const List<String> _flagshipPrefixes = <String>[
    'SM8',
    'MT6983',
    'MT6985',
    'MT6989',
    'MT6991',
    'MT6993',
  ];

  static const Set<String> _flagshipTokens = <String>{
    'TENSOR',
    'ZUMA',
    'KALAMA',
    'PINEAPPLE',
    'SUN',
    'CANOE',
  };

  static final RegExp _tensorCodePattern = RegExp(r'^GS[1-5]\d*$');
  static final RegExp _exynosFlagshipPattern =
      RegExp(r'^S5E99(2[5-9]|[3-5][0-9]|6[0-5])$');
  static final RegExp _tokenSplitPattern = RegExp(r'[^A-Z0-9]+');

  /// Classifies a device into [DeviceTier.flagship], [DeviceTier.midRange], or
  /// [DeviceTier.lowEnd] from raw SoC/RAM/SDK properties.
  static DeviceTier classifyTier({
    required String socModel,
    required String hardware,
    required String board,
    required int sdkInt,
    required int totalRamMb,
  }) {
    if (totalRamMb < 3600 || sdkInt < 28) {
      return DeviceTier.lowEnd;
    }

    if (totalRamMb >= 6000 &&
        _isFlagshipSoc(socModel: socModel, hardware: hardware, board: board)) {
      return DeviceTier.flagship;
    }

    return DeviceTier.midRange;
  }

  static bool _isFlagshipSoc({
    required String socModel,
    required String hardware,
    required String board,
  }) {
    for (final raw in <String>[socModel, hardware, board]) {
      final normalized = raw.trim().toUpperCase();
      if (normalized.isEmpty) continue;

      final tokens = normalized
          .split(_tokenSplitPattern)
          .where((token) => token.isNotEmpty);

      for (final token in tokens) {
        if (_flagshipTokens.contains(token)) {
          return true;
        }
        if (_flagshipPrefixes.any(token.startsWith)) {
          return true;
        }
        if (_tensorCodePattern.hasMatch(token)) {
          return true;
        }
        if (_exynosFlagshipPattern.hasMatch(token)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Fetches device hardware details from the native Android channel.
  /// Returns [DeviceInfo.fallback] on non-Android platforms or channel errors.
  Future<DeviceInfo> getDeviceInfo() async {
    if (kIsWeb) return DeviceInfo.fallback;
    try {
      final result =
          await channel.invokeMapMethod<Object?, Object?>('getDeviceInfo');
      if (result == null) return DeviceInfo.fallback;
      return DeviceInfo.fromMap(result);
    } on MissingPluginException {
      return DeviceInfo.fallback;
    } on PlatformException {
      return DeviceInfo.fallback;
    } catch (_) {
      return DeviceInfo.fallback;
    }
  }

  /// Fetches the active audio output route from the native Android channel.
  /// Returns [AudioOutputInfo.speaker] on non-Android platforms or errors.
  Future<AudioOutputInfo> getAudioOutputInfo() async {
    if (kIsWeb) return AudioOutputInfo.speaker;
    try {
      final result = await channel
          .invokeMapMethod<Object?, Object?>('getAudioOutputInfo');
      if (result == null) return AudioOutputInfo.speaker;
      return AudioOutputInfo.fromMap(result);
    } on MissingPluginException {
      return AudioOutputInfo.speaker;
    } on PlatformException {
      return AudioOutputInfo.speaker;
    } catch (_) {
      return AudioOutputInfo.speaker;
    }
  }

  /// Queries [getDeviceInfo] and returns the corresponding [DeviceTier],
  /// defaulting to [DeviceTier.midRange] when hardware info is unavailable.
  Future<DeviceTier> detectTier() async {
    final info = await getDeviceInfo();
    if (info.isFallback) return DeviceTier.midRange;
    return classifyTier(
      socModel: info.socModel,
      hardware: info.hardware,
      board: info.board,
      sdkInt: info.sdkInt,
      totalRamMb: info.totalRamMb,
    );
  }
}
