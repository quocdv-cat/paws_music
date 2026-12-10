import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'update_models.dart';

const bool _isReleaseMode = bool.fromEnvironment('dart.vm.product');

/// Canonical deterministic payload builder for Ed25519 OTA manifest signing
/// and verification.
class OtaCanonicalPayload {
  const OtaCanonicalPayload._();

  static const String domainPrefix = 'PAWS_MUSIC_OTA_MANIFEST_V1\n';

  /// Normalizes [dt] to UTC with deterministic fractional second formatting
  /// (`YYYY-MM-DDTHH:MM:SSZ` when sub-second components are zero, or minimal
  /// stripped fractional microseconds + `Z` otherwise).
  static String formatCanonicalUtc(DateTime dt) {
    final utc = dt.toUtc();
    String two(int value) => value.toString().padLeft(2, '0');
    String four(int value) => value.toString().padLeft(4, '0');
    final base =
        '${four(utc.year)}-${two(utc.month)}-${two(utc.day)}T'
        '${two(utc.hour)}:${two(utc.minute)}:${two(utc.second)}';
    final totalMicros = utc.millisecond * 1000 + utc.microsecond;
    if (totalMicros == 0) {
      return '${base}Z';
    }
    final frac = totalMicros
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$base.${frac}Z';
  }

  /// Builds the domain-separated, lexicographically sorted JSON payload string
  /// covered by the manifest signature.
  static String buildCanonicalString(UpdateManifest manifest) {
    final keyId = manifest.signingKeyId;
    if (keyId == null || keyId.isEmpty) {
      throw const FormatException(
        'Cannot build canonical OTA payload without signingKeyId',
      );
    }

    final canonicalMap = SplayTreeMap<String, Object>.from(<String, Object>{
      'changelog': manifest.changelog,
      'downloadUrl': manifest.downloadUrl,
      if (manifest.expiresAt != null)
        'expiresAt': formatCanonicalUtc(manifest.expiresAt!),
      'fileSize': manifest.fileSize,
      'keyId': keyId,
      'minimumSupportedVersionCode': manifest.minimumSupportedVersionCode,
      'releaseDate': manifest.releaseDate,
      'schemaVersion': manifest.schemaVersion,
      'sha256': manifest.sha256.toUpperCase(),
      'versionCode': manifest.versionCode,
      'versionName': manifest.versionName,
    });

    return '$domainPrefix${jsonEncode(canonicalMap)}';
  }

  /// Encodes the canonical payload as UTF-8 bytes for Ed25519 signing/verify.
  static Uint8List encode(UpdateManifest manifest) {
    return Uint8List.fromList(utf8.encode(buildCanonicalString(manifest)));
  }
}

class OtaSigningPublicKey {
  const OtaSigningPublicKey({
    required this.keyId,
    required this.publicKeyBase64,
    this.notBefore,
    this.notAfter,
    this.isRevoked = false,
  });

  final String keyId;
  final String publicKeyBase64;
  final DateTime? notBefore;
  final DateTime? notAfter;
  final bool isRevoked;
}

class OtaKeyLookupResult {
  const OtaKeyLookupResult._({
    this.publicKey,
    this.signingKey,
    this.errorCode,
    this.failureReason,
  });

  const OtaKeyLookupResult.found({
    required SimplePublicKey publicKey,
    required OtaSigningPublicKey signingKey,
  }) : this._(publicKey: publicKey, signingKey: signingKey);

  const OtaKeyLookupResult.failure({
    required String errorCode,
    required String failureReason,
  }) : this._(errorCode: errorCode, failureReason: failureReason);

  final SimplePublicKey? publicKey;
  final OtaSigningPublicKey? signingKey;
  final String? errorCode;
  final String? failureReason;

  bool get isFound => publicKey != null;
}

class OtaKeyRing {
  const OtaKeyRing({
    required this.keys,
    this.revokedKeyIds = const <String>{},
  });

  /// Production Ed25519 public keys compiled into the app binary.
  /// Never embed private signing seeds here or anywhere in the repository.
  static const List<OtaSigningPublicKey> pinnedProductionKeys =
      <OtaSigningPublicKey>[
        OtaSigningPublicKey(
          keyId: 'paws-ota-2026-01',
          publicKeyBase64: 'ARfY7mWYu1VQgvbd7aXToriJKEyqERAqo/xwqkBdkKc=',
        )
      ];

  static const Set<String> revokedProductionKeyIds = <String>{};

  static const String _envPrimaryKeyId =
      String.fromEnvironment('PAWS_OTA_KEY_ID');
  static const String _envPrimaryPublicKeyB64 =
      String.fromEnvironment('PAWS_OTA_PUBLIC_KEY_B64');
  static const String _envSecondaryKeyId =
      String.fromEnvironment('PAWS_OTA_SECONDARY_KEY_ID');
  static const String _envSecondaryPublicKeyB64 =
      String.fromEnvironment('PAWS_OTA_SECONDARY_PUBLIC_KEY_B64');

  factory OtaKeyRing.production() {
    return OtaKeyRing.productionWithOverrides(
      isReleaseMode: _isReleaseMode,
      primaryKeyId: _envPrimaryKeyId,
      primaryPublicKeyB64: _envPrimaryPublicKeyB64,
      secondaryKeyId: _envSecondaryKeyId,
      secondaryPublicKeyB64: _envSecondaryPublicKeyB64,
    );
  }

  /// Builds the production keyring, gating `--dart-define` override keys
  /// strictly behind `!isReleaseMode` so release builds trust compiled keys only.
  factory OtaKeyRing.productionWithOverrides({
    required bool isReleaseMode,
    String primaryKeyId = '',
    String primaryPublicKeyB64 = '',
    String secondaryKeyId = '',
    String secondaryPublicKeyB64 = '',
  }) {
    final combined = <OtaSigningPublicKey>[...pinnedProductionKeys];

    void addIfConfigured(String keyId, String publicKeyB64) {
      final trimmedId = keyId.trim();
      final trimmedPub = publicKeyB64.trim();
      if (trimmedId.isNotEmpty && trimmedPub.isNotEmpty) {
        combined.add(
          OtaSigningPublicKey(
            keyId: trimmedId,
            publicKeyBase64: trimmedPub,
          ),
        );
      }
    }

    if (!isReleaseMode) {
      addIfConfigured(primaryKeyId, primaryPublicKeyB64);
      addIfConfigured(secondaryKeyId, secondaryPublicKeyB64);
    }

    return OtaKeyRing(
      keys: List<OtaSigningPublicKey>.unmodifiable(combined),
      revokedKeyIds: revokedProductionKeyIds,
    );
  }

  final List<OtaSigningPublicKey> keys;
  final Set<String> revokedKeyIds;

  bool get hasActiveKeys => keys.any(
        (key) => !key.isRevoked && !revokedKeyIds.contains(key.keyId),
      );

  OtaKeyLookupResult resolveKey(String keyId, {DateTime? now}) {
    if (!hasActiveKeys) {
      return const OtaKeyLookupResult.failure(
        errorCode: 'no_active_keys',
        failureReason: 'No active OTA signing keys are configured.',
      );
    }

    if (revokedKeyIds.contains(keyId)) {
      return OtaKeyLookupResult.failure(
        errorCode: 'key_revoked',
        failureReason: 'Signing key "$keyId" has been revoked.',
      );
    }

    OtaSigningPublicKey? matched;
    for (final candidate in keys) {
      if (candidate.keyId == keyId) {
        matched = candidate;
        break;
      }
    }

    if (matched == null) {
      return OtaKeyLookupResult.failure(
        errorCode: 'unknown_key_id',
        failureReason: 'Unknown OTA signing keyId "$keyId".',
      );
    }

    if (matched.isRevoked) {
      return OtaKeyLookupResult.failure(
        errorCode: 'key_revoked',
        failureReason: 'Signing key "$keyId" is marked as revoked.',
      );
    }

    final checkTime = (now ?? DateTime.now()).toUtc();
    final notBefore = matched.notBefore?.toUtc();
    if (notBefore != null && checkTime.isBefore(notBefore)) {
      return OtaKeyLookupResult.failure(
        errorCode: 'key_not_yet_valid',
        failureReason: 'Signing key "$keyId" is not valid yet.',
      );
    }

    final notAfter = matched.notAfter?.toUtc();
    if (notAfter != null && checkTime.isAfter(notAfter)) {
      return OtaKeyLookupResult.failure(
        errorCode: 'key_expired',
        failureReason: 'Signing key "$keyId" has expired.',
      );
    }

    final trimmedB64 = matched.publicKeyBase64.trim();
    if (trimmedB64.isEmpty || RegExp(r'\s').hasMatch(trimmedB64)) {
      return OtaKeyLookupResult.failure(
        errorCode: 'invalid_public_key',
        failureReason: 'Public key for "$keyId" has invalid format.',
      );
    }

    final Uint8List keyBytes;
    try {
      keyBytes = Uint8List.fromList(base64Decode(trimmedB64));
    } on FormatException {
      return OtaKeyLookupResult.failure(
        errorCode: 'invalid_public_key_encoding',
        failureReason: 'Public key for "$keyId" is not valid Base64.',
      );
    }

    if (keyBytes.length != 32) {
      return OtaKeyLookupResult.failure(
        errorCode: 'invalid_public_key_length',
        failureReason:
            'Ed25519 public key for "$keyId" must be 32 bytes (got ${keyBytes.length}).',
      );
    }

    return OtaKeyLookupResult.found(
      publicKey: SimplePublicKey(keyBytes, type: KeyPairType.ed25519),
      signingKey: matched,
    );
  }
}

class OtaSignatureVerificationResult {
  const OtaSignatureVerificationResult({
    required this.isValid,
    this.errorCode,
    this.failureReason,
  });

  const OtaSignatureVerificationResult.valid()
      : isValid = true,
        errorCode = null,
        failureReason = null;

  const OtaSignatureVerificationResult.invalid({
    required String this.errorCode,
    required String this.failureReason,
  }) : isValid = false;

  final bool isValid;
  final String? errorCode;
  final String? failureReason;
}

class Ed25519ManifestVerifier {
  Ed25519ManifestVerifier({
    required this.keyRing,
    DateTime Function()? clock,
    this.requireExpiresAt = false,
  })  : _clock = clock ?? DateTime.now,
        _algorithm = Ed25519();

  final OtaKeyRing keyRing;
  final DateTime Function() _clock;
  final Ed25519 _algorithm;
  final bool requireExpiresAt;

  Future<OtaSignatureVerificationResult> verifyManifest(
    UpdateManifest manifest, {
    Map<String, dynamic>? rawJson,
  }) async {
    try {
      if (!keyRing.hasActiveKeys) {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'no_active_keys',
          failureReason: 'No active OTA signing keys are configured.',
        );
      }

      if (rawJson != null) {
        if (rawJson.containsKey('manifestSignature') &&
            rawJson.containsKey('signature')) {
          return const OtaSignatureVerificationResult.invalid(
            errorCode: 'ambiguous_signature_fields',
            failureReason:
                'Both manifestSignature and signature are present in manifest JSON.',
          );
        }
        if (rawJson.containsKey('signingKeyId') &&
            rawJson.containsKey('keyId')) {
          return const OtaSignatureVerificationResult.invalid(
            errorCode: 'ambiguous_key_id_fields',
            failureReason:
                'Both signingKeyId and keyId are present in manifest JSON.',
          );
        }
        final rawAlg = rawJson['signatureAlgorithm'];
        if (rawAlg != null &&
            (rawAlg is! String ||
                rawAlg.trim().toLowerCase() != 'ed25519')) {
          return const OtaSignatureVerificationResult.invalid(
            errorCode: 'unsupported_algorithm',
            failureReason: 'Unsupported signatureAlgorithm in raw manifest.',
          );
        }
      }

      final algorithm = manifest.signatureAlgorithm;
      if (algorithm != null && algorithm.trim().toLowerCase() != 'ed25519') {
        return OtaSignatureVerificationResult.invalid(
          errorCode: 'unsupported_algorithm',
          failureReason: 'Unsupported signatureAlgorithm: $algorithm',
        );
      }

      final now = _clock().toUtc();
      final expiresAt = manifest.expiresAt?.toUtc();
      if (expiresAt == null && requireExpiresAt) {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'missing_expires_at',
          failureReason: 'Update manifest is missing required expiresAt timestamp.',
        );
      }
      if (expiresAt != null) {
        final releaseParts = manifest.releaseDate.split('-');
        if (releaseParts.length == 3) {
          final ry = int.tryParse(releaseParts[0]);
          final rm = int.tryParse(releaseParts[1]);
          final rd = int.tryParse(releaseParts[2]);
          if (ry != null && rm != null && rd != null) {
            final releaseDateUtc = DateTime.utc(ry, rm, rd);
            if (expiresAt.difference(releaseDateUtc) >
                UpdateManifest.maxManifestValidity) {
              return const OtaSignatureVerificationResult.invalid(
                errorCode: 'expires_at_exceeds_policy',
                failureReason:
                    'Update manifest expiresAt exceeds maximum 90-day validity window.',
              );
            }
          }
        }
        if (now.isAfter(expiresAt)) {
          return const OtaSignatureVerificationResult.invalid(
            errorCode: 'manifest_expired',
            failureReason: 'Update manifest signature has expired.',
          );
        }
      }

      final keyId = manifest.signingKeyId?.trim() ?? '';
      if (keyId.isEmpty) {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'missing_key_id',
          failureReason: 'Manifest is missing signingKeyId.',
        );
      }

      final sigB64 = manifest.manifestSignature?.trim() ?? '';
      if (sigB64.isEmpty) {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'missing_signature',
          failureReason: 'Manifest is missing manifestSignature.',
        );
      }
      if (RegExp(r'\s').hasMatch(sigB64)) {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'invalid_signature_encoding',
          failureReason: 'Manifest signature contains whitespace.',
        );
      }

      final Uint8List sigBytes;
      try {
        sigBytes = Uint8List.fromList(base64Decode(sigB64));
      } on FormatException {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'invalid_signature_encoding',
          failureReason: 'Manifest signature is not valid Base64.',
        );
      }

      if (sigBytes.length != 64) {
        return OtaSignatureVerificationResult.invalid(
          errorCode: 'invalid_signature_length',
          failureReason:
              'Ed25519 signature must be 64 bytes (got ${sigBytes.length}).',
        );
      }

      final keyLookup = keyRing.resolveKey(keyId, now: now);
      if (!keyLookup.isFound) {
        return OtaSignatureVerificationResult.invalid(
          errorCode: keyLookup.errorCode ?? 'key_resolution_failed',
          failureReason:
              keyLookup.failureReason ?? 'Failed to resolve signing key.',
        );
      }

      final payloadBytes = OtaCanonicalPayload.encode(manifest);
      final isVerified = await _algorithm.verify(
        payloadBytes,
        signature: Signature(sigBytes, publicKey: keyLookup.publicKey!),
      );

      if (!isVerified) {
        return const OtaSignatureVerificationResult.invalid(
          errorCode: 'invalid_signature',
          failureReason: 'Ed25519 manifest signature verification failed.',
        );
      }

      return const OtaSignatureVerificationResult.valid();
    } catch (e) {
      return OtaSignatureVerificationResult.invalid(
        errorCode: 'verification_error',
        failureReason: 'Manifest signature verification failed: $e',
      );
    }
  }

  ManifestSignatureVerifier asVerifier() {
    return (
      String rawBody,
      UpdateManifest manifest,
      Map<String, dynamic> rawJson,
    ) async {
      final result = await verifyManifest(manifest, rawJson: rawJson);
      return result.isValid;
    };
  }
}
