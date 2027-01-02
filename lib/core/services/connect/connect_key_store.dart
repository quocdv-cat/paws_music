import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../youtube/youtube_auth_service.dart'
    show MethodChannelYouTubeSecureStorage, YouTubeSecureStorage;
import 'connect_crypto.dart';

/// Persistent local device Ed25519 identity stored ONLY in AndroidKeyStore
/// via [YouTubeSecureStorage] (`com.example.paws_music/secure_storage`).
class ConnectDeviceIdentity {
  const ConnectDeviceIdentity({
    required this.deviceId,
    required this.seed,
    required this.keyPair,
    required this.pkDevBytes,
    required this.pkDevB64,
  });

  final String deviceId;
  final Uint8List seed;
  final SimpleKeyPair keyPair;
  final Uint8List pkDevBytes;
  final String pkDevB64;

  @override
  String toString() => 'ConnectDeviceIdentity(deviceId=$deviceId, <redacted>)';
}

/// Persistent Pawse Connect Hub credentials stored ONLY in secure storage.
class ConnectHubCredentials {
  const ConnectHubCredentials({
    required this.hubId,
    required this.kMaster,
    required this.relayOrigin,
    required this.e2eeEnabled,
    required this.pairedAtMs,
  });

  final String hubId;
  final Uint8List kMaster;
  final String relayOrigin;
  final bool e2eeEnabled;
  final int pairedAtMs;

  @override
  String toString() =>
      'ConnectHubCredentials(hubId=$hubId, relay=$relayOrigin, enc=$e2eeEnabled, <redacted>)';
}

/// Hardware-backed secure storage adapter for Pawse Connect v1 secrets.
///
/// Guarantees:
/// - ZERO plaintext secrets in SharedPreferences.
/// - ZERO secret material in logs / `toString()`.
class ConnectKeyStore {
  ConnectKeyStore({YouTubeSecureStorage? secureStorage})
      : _storage = secureStorage ?? MethodChannelYouTubeSecureStorage();

  static const String keyDeviceIdentity = 'pawse_connect_v1_device_identity';
  static const String keyHubCredentials = 'pawse_connect_v1_hub_credentials';

  final YouTubeSecureStorage _storage;

  /// Loads or lazily generates and persists this device's Ed25519 identity.
  Future<ConnectDeviceIdentity> getOrCreateDeviceIdentity({
    String platformPrefix = 'android',
    Random? random,
  }) async {
    final existing = await readDeviceIdentity();
    if (existing != null) return existing;

    final suffix = ConnectCrypto.base64UrlNoPadEncode(
      ConnectCrypto.randomBytes(6, random: random),
    );
    final sanitizedPrefix = platformPrefix
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]'), '');
    final deviceId =
        'dev_${sanitizedPrefix.isEmpty ? 'android' : sanitizedPrefix}_$suffix';
    final generated = await ConnectCrypto.generateDeviceKeyPair(random: random);

    final payload = jsonEncode(<String, dynamic>{
      'deviceId': deviceId,
      'seed': ConnectCrypto.base64UrlNoPadEncode(generated.seed),
    });
    await _storage.write(keyDeviceIdentity, payload);

    return ConnectDeviceIdentity(
      deviceId: deviceId,
      seed: generated.seed,
      keyPair: generated.keyPair,
      pkDevBytes: generated.pkBytes,
      pkDevB64: generated.pkB64,
    );
  }

  Future<ConnectDeviceIdentity?> readDeviceIdentity() async {
    final raw = await _storage.read(keyDeviceIdentity);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final deviceId = map['deviceId'];
      final seedB64 = map['seed'];
      if (deviceId is! String ||
          !ConnectCrypto.isValidDeviceId(deviceId) ||
          seedB64 is! String) {
        return null;
      }
      final seed = ConnectCrypto.base64UrlNoPadDecode(seedB64);
      if (seed == null || seed.length != ConnectCrypto.keyBytes) return null;
      final derived = await ConnectCrypto.deriveEd25519FromSeed(seed);
      return ConnectDeviceIdentity(
        deviceId: deviceId,
        seed: derived.seed,
        keyPair: derived.keyPair,
        pkDevBytes: derived.pkBytes,
        pkDevB64: derived.pkB64,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveHubCredentials(ConnectHubCredentials credentials) async {
    final payload = jsonEncode(<String, dynamic>{
      'hubId': credentials.hubId,
      'kMaster': ConnectCrypto.base64UrlNoPadEncode(credentials.kMaster),
      'relayOrigin': credentials.relayOrigin,
      'e2eeEnabled': credentials.e2eeEnabled,
      'pairedAtMs': credentials.pairedAtMs,
    });
    await _storage.write(keyHubCredentials, payload);
  }

  Future<ConnectHubCredentials?> readHubCredentials() async {
    final raw = await _storage.read(keyHubCredentials);
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final hubId = map['hubId'];
      final kMasterB64 = map['kMaster'];
      final relayOrigin = map['relayOrigin'];
      if (hubId is! String ||
          !ConnectCrypto.isValidHubId(hubId) ||
          kMasterB64 is! String ||
          relayOrigin is! String) {
        return null;
      }
      final kMaster = ConnectCrypto.base64UrlNoPadDecode(kMasterB64);
      final validRelay = ConnectCrypto.validateRelayOrigin(relayOrigin);
      if (kMaster == null ||
          kMaster.length != ConnectCrypto.keyBytes ||
          validRelay == null) {
        return null;
      }
      final derived = await ConnectCrypto.deriveHubKeys(kMaster);
      if (derived.hubId != hubId) return null;
      final pairedAt = map['pairedAtMs'] is num
          ? (map['pairedAtMs'] as num).toInt()
          : 0;
      return ConnectHubCredentials(
        hubId: hubId,
        kMaster: kMaster,
        relayOrigin: validRelay,
        e2eeEnabled: map['e2eeEnabled'] != false,
        pairedAtMs: pairedAt,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clearHubCredentials() async {
    await _storage.delete(keyHubCredentials);
  }
}
