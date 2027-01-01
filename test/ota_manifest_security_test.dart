import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/update/android_update_bridge.dart';
import 'package:paws_music/core/services/update/app_update_service.dart';
import 'package:paws_music/core/services/update/ota_manifest_verifier.dart';
import 'package:paws_music/core/services/update/update_models.dart';
import 'package:paws_music/providers/update_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SecurityFakeAndroidUpdateBridge implements AndroidUpdateBridge {
  _SecurityFakeAndroidUpdateBridge({
    this.appInfo = const AppVersionInfo(
      packageName: 'com.example.paws_music',
      versionName: '1.1.0',
      versionCode: 2,
    ),
    this.canInstall = true,
    this.verificationResult,
  });

  AppVersionInfo appInfo;
  bool canInstall;
  int? availableBytes = 500 * 1024 * 1024;
  ApkVerificationResult? verificationResult;
  bool installSucceeds = true;
  String? installedPath;
  int installCallCount = 0;

  @override
  Future<AppVersionInfo> getAppInfo() async => appInfo;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> openUnknownSourcesSettings() async => true;

  @override
  Future<int?> getAvailableStorageBytes(String directoryPath) async =>
      availableBytes;

  @override
  Future<ApkVerificationResult> verifyApkPackage(String apkPath) async {
    return verificationResult ??
        const ApkVerificationResult(
          isValid: true,
          packageName: 'com.example.paws_music',
          versionCode: 3,
          versionName: '1.2.0',
          packageNameMatches: true,
          signatureCompatible: true,
        );
  }

  @override
  Future<bool> installApk(String apkPath) async {
    installCallCount++;
    installedPath = apkPath;
    return installSucceeds;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleApkBytes = utf8.encode(
    'PAWS_MUSIC_OTA_SECURITY_TEST_APK_PAYLOAD_${List.filled(32, 'X').join()}',
  );
  final sampleApkSha256 =
      sha256.convert(sampleApkBytes).toString().toUpperCase();

  final fixedNow = DateTime.utc(2026, 12, 10, 12, 0, 0);

  Map<String, dynamic> baseUnsignedManifest({
    int schemaVersion = 1,
    int versionCode = 3,
    String versionName = '1.2.0',
    int minimumSupportedVersionCode = 1,
    String? downloadUrl,
    String? sha,
    int? fileSize,
    String releaseDate = '2026-12-01',
    String? expiresAt = '2026-12-31T23:59:59Z',
    List<String> changelog = const ['Security fixes', 'Stability improvements'],
  }) {
    return <String, dynamic>{
      'schemaVersion': schemaVersion,
      'versionCode': versionCode,
      'versionName': versionName,
      'minimumSupportedVersionCode': minimumSupportedVersionCode,
      'downloadUrl': downloadUrl ??
          'https://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app-release.apk',
      'sha256': sha ?? sampleApkSha256,
      'fileSize': fileSize ?? sampleApkBytes.length,
      'releaseDate': releaseDate,
      'expiresAt': ?expiresAt,
      'changelog': changelog,
    };
  }

  Future<({
    SimpleKeyPair keyPair,
    String publicKeyBase64,
    String keyId,
    Map<String, dynamic> signedMap,
    UpdateManifest signedManifest,
    OtaKeyRing keyRing,
    Ed25519ManifestVerifier verifier,
  })> signManifest({
    Map<String, dynamic>? unsignedJson,
    String keyId = 'ephemeral-key-1',
    SimpleKeyPair? keyPair,
    DateTime Function()? clock,
  }) async {
    final algorithm = Ed25519();
    final kp = keyPair ?? await algorithm.newKeyPair();
    final pub = await kp.extractPublicKey();
    final pubB64 = base64Encode(pub.bytes);

    final withKey = <String, dynamic>{
      ...(unsignedJson ?? baseUnsignedManifest()),
      'signatureAlgorithm': 'ed25519',
      'signingKeyId': keyId,
    };
    final parsed = UpdateManifest.fromJson(withKey);
    final payload = OtaCanonicalPayload.encode(parsed);
    final sig = await algorithm.sign(payload, keyPair: kp);
    final signedMap = <String, dynamic>{
      ...withKey,
      'manifestSignature': base64Encode(sig.bytes),
    };
    final signedManifest = UpdateManifest.fromJson(signedMap);
    final keyRing = OtaKeyRing(
      keys: [
        OtaSigningPublicKey(
          keyId: keyId,
          publicKeyBase64: pubB64,
        ),
      ],
    );
    final verifier = Ed25519ManifestVerifier(
      keyRing: keyRing,
      clock: clock ?? () => fixedNow,
    );
    return (
      keyPair: kp,
      publicKeyBase64: pubB64,
      keyId: keyId,
      signedMap: signedMap,
      signedManifest: signedManifest,
      keyRing: keyRing,
      verifier: verifier,
    );
  }

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('paws_ota_sec_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('1. Valid Signature & Canonical Payload Invariance', () {
    test('signed manifest passes Ed25519ManifestVerifier and AppUpdateService.fetchManifest', () async {
      final bundle = await signManifest();

      final directResult = await bundle.verifier.verifyManifest(
        bundle.signedManifest,
        rawJson: bundle.signedMap,
      );
      expect(directResult.isValid, isTrue);

      final service = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(bundle.signedMap), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      final fetched = await service.fetchManifest();
      expect(fetched.versionCode, 3);
      expect(fetched.signingKeyId, bundle.keyId);
    });

    test('reordering top-level JSON keys and changing whitespace still verifies, while value tampering fails', () async {
      final bundle = await signManifest();
      final reversedEntries = bundle.signedMap.entries.toList().reversed;
      final reorderedMap = <String, dynamic>{
        for (final entry in reversedEntries) entry.key: entry.value,
      };
      // Pretty-printed with extra whitespace and different key order
      final prettyReorderedJson =
          const JsonEncoder.withIndent('    ').convert(reorderedMap);

      final service = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(prettyReorderedJson, 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      final fetched = await service.fetchManifest();
      expect(fetched.versionCode, bundle.signedManifest.versionCode);
      expect(fetched.sha256, bundle.signedManifest.sha256);

      // Modifying a field value breaks verification
      final modifiedMap = <String, dynamic>{
        ...reorderedMap,
        'versionName': '1.2.1',
      };
      final failingService = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(modifiedMap), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        failingService.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );
    });
  });

  group('2. Fail-Closed Defaults & Missing/Malformed/Invalid Signatures', () {
    test('empty key ring, default AppUpdateService, and appUpdateServiceProvider fail closed on unpinned/unsigned manifests', () async {
      final unsignedBody = jsonEncode(baseUnsignedManifest());
      final signedBundle = await signManifest();
      final signedBody = jsonEncode(signedBundle.signedMap);

      // Empty key ring fails closed with no_active_keys
      final emptyRingVerifier = Ed25519ManifestVerifier(
        keyRing: const OtaKeyRing(keys: <OtaSigningPublicKey>[]),
        clock: () => fixedNow,
      );
      final emptyRingResult = await emptyRingVerifier.verifyManifest(
        signedBundle.signedManifest,
        rawJson: signedBundle.signedMap,
      );
      expect(emptyRingResult.isValid, isFalse);
      expect(emptyRingResult.errorCode, 'no_active_keys');

      final defaultUnsignedSvc = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(unsignedBody, 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        clock: () => fixedNow,
      );
      expect(defaultUnsignedSvc.requireManifestSignature, isTrue);

      await expectLater(
        defaultUnsignedSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );

      final defaultUnpinnedSignedSvc = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(signedBody, 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        clock: () => fixedNow,
      );

      await expectLater(
        defaultUnpinnedSignedSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );

      // Verify appUpdateServiceProvider enforces requireManifestSignature=true & rejects unpinned/unsigned
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final providerService = container.read(appUpdateServiceProvider);
      expect(providerService.requireManifestSignature, isTrue);
      expect(providerService.signatureVerifier, isNotNull);

      final unsignedParsed = UpdateManifest.fromJson(baseUnsignedManifest());
      expect(
        await providerService.signatureVerifier!(
          unsignedBody,
          unsignedParsed,
          baseUnsignedManifest(),
        ),
        isFalse,
      );
      expect(
        await providerService.signatureVerifier!(
          signedBody,
          signedBundle.signedManifest,
          signedBundle.signedMap,
        ),
        isFalse,
      );
    });

    test('signed repository update/manifest.json verifies against OtaKeyRing.production()', () async {
      final manifestFile = File('update/manifest.json');
      expect(await manifestFile.exists(), isTrue);

      final rawBody = await manifestFile.readAsString();
      final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
      final parsed = UpdateManifest.fromJson(decoded);

      final prodRing = OtaKeyRing.production();
      expect(prodRing.hasActiveKeys, isTrue);

      final verifier = Ed25519ManifestVerifier(keyRing: prodRing);
      final verifyResult = await verifier.verifyManifest(parsed, rawJson: decoded);
      expect(
        verifyResult.isValid,
        isTrue,
        reason: verifyResult.failureReason,
      );

      final svc = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response.bytes(utf8.encode(rawBody), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );
      final fetched = await svc.fetchManifest();
      expect(fetched.versionCode, parsed.versionCode);
      expect(fetched.signingKeyId, parsed.signingKeyId);
    });

    test('rejects missing manifestSignature and missing signingKeyId', () async {
      final bundle = await signManifest();

      final missingSigMap = <String, dynamic>{...bundle.signedMap}
        ..remove('manifestSignature');
      final missingKeyIdMap = <String, dynamic>{...bundle.signedMap}
        ..remove('signingKeyId');

      final missingSigVerify = await bundle.verifier.verifyManifest(
        UpdateManifest.fromJson(missingSigMap),
        rawJson: missingSigMap,
      );
      expect(missingSigVerify.isValid, isFalse);
      expect(missingSigVerify.errorCode, 'missing_signature');

      final missingKeyVerify = await bundle.verifier.verifyManifest(
        UpdateManifest.fromJson(missingKeyIdMap),
        rawJson: missingKeyIdMap,
      );
      expect(missingKeyVerify.isValid, isFalse);
      expect(missingKeyVerify.errorCode, 'missing_key_id');

      for (final map in [missingSigMap, missingKeyIdMap]) {
        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(map), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: bundle.verifier.asVerifier(),
          clock: () => fixedNow,
        );
        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>()
                .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
          ),
        );
      }
    });

    test('rejects non-Base64, wrong-length (32B / 65B), and bit-flipped signatures', () async {
      final bundle = await signManifest();
      final validSigBytes =
          base64Decode(bundle.signedMap['manifestSignature'] as String);
      final flippedSigBytes = List<int>.from(validSigBytes);
      flippedSigBytes[0] = flippedSigBytes[0] ^ 0x01;

      final badSignatures = <String, String>{
        'non-base64': '!!!not-valid-base64!!!',
        '32-bytes': base64Encode(List<int>.filled(32, 0x42)),
        '65-bytes': base64Encode(List<int>.filled(65, 0x42)),
        'flipped-bit': base64Encode(flippedSigBytes),
      };

      for (final entry in badSignatures.entries) {
        final tamperedMap = <String, dynamic>{
          ...bundle.signedMap,
          'manifestSignature': entry.value,
        };
        final direct = await bundle.verifier.verifyManifest(
          UpdateManifest.fromJson(tamperedMap),
          rawJson: tamperedMap,
        );
        expect(direct.isValid, isFalse, reason: '${entry.key} must fail');

        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(tamperedMap), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: bundle.verifier.asVerifier(),
          clock: () => fixedNow,
        );
        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>()
                .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
          ),
          reason: '${entry.key} must fail in fetchManifest',
        );
      }
    });

    test('rejects unsupported signatureAlgorithm values', () async {
      final bundle = await signManifest();
      for (final alg in ['rsa', 'none', 'ecdsa']) {
        final map = <String, dynamic>{
          ...bundle.signedMap,
          'signatureAlgorithm': alg,
        };
        expect(
          () => UpdateManifest.fromJson(map),
          throwsFormatException,
          reason: 'Algorithm $alg must be rejected by fromJson',
        );

        final verifierResult = await bundle.verifier.verifyManifest(
          UpdateManifest(
            versionCode: 3,
            versionName: '1.2.0',
            minimumSupportedVersionCode: 1,
            downloadUrl:
                'https://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app-release.apk',
            sha256: sampleApkSha256,
            fileSize: sampleApkBytes.length,
            releaseDate: '2026-12-01',
            changelog: const ['test'],
            signatureAlgorithm: alg,
            signingKeyId: bundle.keyId,
            manifestSignature: bundle.signedMap['manifestSignature'] as String,
          ),
          rawJson: map,
        );
        expect(verifierResult.isValid, isFalse);
        expect(verifierResult.errorCode, 'unsupported_algorithm');
      }
    });
  });

  group('3. Tampered Manifest Fields & Ambiguous JSON Parsing Rejection', () {
    test('tampering any individual signed field breaks Ed25519 verification', () async {
      // Create a ring with two keys holding the SAME public key so tampering signingKeyId
      // still resolves a valid key and proves signingKeyId is cryptographically bound.
      final algorithm = Ed25519();
      final keyPair = await algorithm.newKeyPair();
      final pubB64 = base64Encode((await keyPair.extractPublicKey()).bytes);

      final bundle = await signManifest(
        keyId: 'key-primary',
        keyPair: keyPair,
      );

      final dualIdKeyRing = OtaKeyRing(
        keys: [
          OtaSigningPublicKey(keyId: 'key-primary', publicKeyBase64: pubB64),
          OtaSigningPublicKey(keyId: 'key-secondary', publicKeyBase64: pubB64),
        ],
      );
      final verifier = Ed25519ManifestVerifier(
        keyRing: dualIdKeyRing,
        clock: () => fixedNow,
      );

      final flippedSha =
          '${sampleApkSha256.substring(0, 63)}${sampleApkSha256.endsWith('0') ? '1' : '0'}';

      final tamperedCases = <String, Map<String, dynamic>>{
        'versionCode': {...bundle.signedMap, 'versionCode': 4},
        'versionName': {...bundle.signedMap, 'versionName': '1.2.9'},
        'minimumSupportedVersionCode': {
          ...bundle.signedMap,
          'minimumSupportedVersionCode': 2,
        },
        'downloadUrl': {
          ...bundle.signedMap,
          'downloadUrl':
              'https://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/evil.apk',
        },
        'sha256': {...bundle.signedMap, 'sha256': flippedSha},
        'fileSize': {
          ...bundle.signedMap,
          'fileSize': sampleApkBytes.length + 1,
        },
        'releaseDate': {...bundle.signedMap, 'releaseDate': '2026-12-02'},
        'changelog': {
          ...bundle.signedMap,
          'changelog': ['Security fixes', 'Injected note'],
        },
        'expiresAt': {
          ...bundle.signedMap,
          'expiresAt': '2027-01-01T00:00:00Z',
        },
        'signingKeyId': {
          ...bundle.signedMap,
          'signingKeyId': 'key-secondary',
        },
      };

      for (final entry in tamperedCases.entries) {
        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(entry.value), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: verifier.asVerifier(),
          clock: () => fixedNow,
        );

        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>()
                .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
          ),
          reason: 'Tampered field "${entry.key}" must fail verification',
        );
      }
    });

    test('rejects unknown top-level keys, duplicate alias keys, and float versionCode', () async {
      final bundle = await signManifest();

      final invalidJsons = <String, Map<String, dynamic>>{
        'unknownTopLevelKey': {
          ...bundle.signedMap,
          'extraField': 'attacker-controlled',
        },
        'duplicateSignatureAliases': {
          ...bundle.signedMap,
          'signature': bundle.signedMap['manifestSignature'],
        },
        'duplicateKeyIdAliases': {
          ...bundle.signedMap,
          'keyId': bundle.signedMap['signingKeyId'],
        },
        'floatVersionCode': {
          ...bundle.signedMap,
          'versionCode': 3.5,
        },
      };

      for (final entry in invalidJsons.entries) {
        expect(
          () => UpdateManifest.fromJson(entry.value),
          throwsFormatException,
          reason: '${entry.key} must fail UpdateManifest.fromJson',
        );

        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(entry.value), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: bundle.verifier.asVerifier(),
          clock: () => fixedNow,
        );
        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>()
                .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
          ),
          reason: '${entry.key} must fail fetchManifest',
        );
      }
    });
  });

  group('4. Manifest Metadata & URL Hardening', () {
    test('rejects invalid releaseDate, expired expiresAt, expiresAt before releaseDate, oversized fileSize, bad versionName, and invalid changelog', () async {
      expect(
        () => UpdateManifest.fromJson(
          baseUnsignedManifest(releaseDate: '2026-02-31'),
        ),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(
          baseUnsignedManifest(releaseDate: '12-01-2026'),
        ),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(
          baseUnsignedManifest(
            releaseDate: '2026-12-10',
            expiresAt: '2026-12-09T23:59:59Z',
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(
          baseUnsignedManifest(fileSize: UpdateManifest.maxApkSizeBytes + 1),
        ),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(baseUnsignedManifest(versionName: 'v1.2')),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson({
          ...baseUnsignedManifest(),
          'changelog': 'not-a-list',
        }),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(
          baseUnsignedManifest(
            changelog: List<String>.generate(51, (i) => 'Item $i'),
          ),
        ),
        throwsFormatException,
      );

      // Expired manifest (now > expiresAt)
      final expiredBundle = await signManifest(
        unsignedJson: baseUnsignedManifest(
          releaseDate: '2026-12-01',
          expiresAt: '2026-12-05T00:00:00Z',
        ),
        clock: () => fixedNow,
      );

      final directExpired = await expiredBundle.verifier.verifyManifest(
        expiredBundle.signedManifest,
        rawJson: expiredBundle.signedMap,
      );
      expect(directExpired.isValid, isFalse);
      expect(directExpired.errorCode, 'manifest_expired');

      final svc = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(expiredBundle.signedMap), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: expiredBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );
      await expectLater(
        svc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );
    });

    test('rejects insecure, untrusted, foreign repo, userInfo, non-443, and path traversal URLs', () async {
      const badUrls = <String>[
        'http://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app.apk',
        'https://bit.ly/paws-music-apk',
        'https://evil.example.com/quocdv-cat/paws_music/app.apk',
        'https://github.com/attacker/paws_music/releases/download/v1.2.0/app.apk',
        'https://raw.githubusercontent.com/attacker/paws_music/main/update/manifest.json',
        'https://user@github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app.apk',
        'https://github.com:8443/quocdv-cat/paws_music/releases/download/v1.2.0/app.apk',
        'https://github.com/quocdv-cat/paws_music/../attacker/app.apk',
        'https://github.com/quocdv-cat/paws_music/%2e%2e/attacker/app.apk',
      ];

      final bundle = await signManifest();
      for (final badUrl in badUrls) {
        expect(
          UpdateManifest.isValidUpdateUrl(badUrl),
          isFalse,
          reason: 'URL must be rejected: $badUrl',
        );
        expect(
          () => UpdateManifest.fromJson(
            baseUnsignedManifest(downloadUrl: badUrl),
          ),
          throwsFormatException,
          reason: 'Manifest with bad URL must throw: $badUrl',
        );

        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(bundle.signedMap), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: bundle.verifier.asVerifier(),
          clock: () => fixedNow,
        );
        await expectLater(
          svc.fetchManifest(urlOverride: badUrl),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.type,
              'type',
              UpdateErrorType.invalidDownloadUrl,
            ),
          ),
          reason: 'fetchManifest urlOverride must reject $badUrl',
        );
      }
    });

    test('rejects manifest JSON exceeding maxManifestBytes (256 KB)', () async {
      final bundle = await signManifest();
      final oversizedBody = ' ' * (AppUpdateService.maxManifestBytes + 1);

      // Streamed response exceeding maxManifestBytes without contentLength
      final streamSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(utf8.encode(oversizedBody)),
            200,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        streamSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );

      // Content-Length header exceeding maxManifestBytes
      final headerSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            200,
            contentLength: AppUpdateService.maxManifestBytes + 1,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        headerSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );
    });
  });

  group('5. Key ID, Revocation & Controlled Key Rotation', () {
    test('rejects unknown signingKeyId and revoked signingKeyId (isRevoked & revokedKeyIds)', () async {
      final bundle1 = await signManifest(keyId: 'key-1');
      final bundle2 = await signManifest(keyId: 'key-2');

      // Unknown keyId (manifest uses key-2, ring only knows key-1)
      final unknownResult = await bundle1.verifier.verifyManifest(
        bundle2.signedManifest,
        rawJson: bundle2.signedMap,
      );
      expect(unknownResult.isValid, isFalse);
      expect(unknownResult.errorCode, 'unknown_key_id');

      // Revoked via isRevoked: true (while key-2 remains active)
      final ringWithFlagRevoked = OtaKeyRing(
        keys: [
          OtaSigningPublicKey(
            keyId: 'key-1',
            publicKeyBase64: bundle1.publicKeyBase64,
            isRevoked: true,
          ),
          OtaSigningPublicKey(
            keyId: 'key-2',
            publicKeyBase64: bundle2.publicKeyBase64,
          ),
        ],
      );
      final flagRevokedResult = await Ed25519ManifestVerifier(
        keyRing: ringWithFlagRevoked,
        clock: () => fixedNow,
      ).verifyManifest(bundle1.signedManifest, rawJson: bundle1.signedMap);
      expect(flagRevokedResult.isValid, isFalse);
      expect(flagRevokedResult.errorCode, 'key_revoked');

      // Revoked via revokedKeyIds set
      final ringWithSetRevoked = OtaKeyRing(
        keys: [
          OtaSigningPublicKey(
            keyId: 'key-1',
            publicKeyBase64: bundle1.publicKeyBase64,
          ),
          OtaSigningPublicKey(
            keyId: 'key-2',
            publicKeyBase64: bundle2.publicKeyBase64,
          ),
        ],
        revokedKeyIds: const {'key-1'},
      );
      final setRevokedResult = await Ed25519ManifestVerifier(
        keyRing: ringWithSetRevoked,
        clock: () => fixedNow,
      ).verifyManifest(bundle1.signedManifest, rawJson: bundle1.signedMap);
      expect(setRevokedResult.isValid, isFalse);
      expect(setRevokedResult.errorCode, 'key_revoked');
    });

    test('supports dual-key overlap rotation and rejects old key once revoked', () async {
      final k1Bundle = await signManifest(keyId: 'rotation-k1');
      final k2Bundle = await signManifest(keyId: 'rotation-k2');

      // Phase A: dual-key overlap (both k1 and k2 active)
      final overlapRing = OtaKeyRing(
        keys: [
          OtaSigningPublicKey(
            keyId: 'rotation-k1',
            publicKeyBase64: k1Bundle.publicKeyBase64,
          ),
          OtaSigningPublicKey(
            keyId: 'rotation-k2',
            publicKeyBase64: k2Bundle.publicKeyBase64,
          ),
        ],
      );
      final overlapVerifier = Ed25519ManifestVerifier(
        keyRing: overlapRing,
        clock: () => fixedNow,
      );

      for (final manifestMap in [k1Bundle.signedMap, k2Bundle.signedMap]) {
        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(manifestMap), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: overlapVerifier.asVerifier(),
          clock: () => fixedNow,
        );
        final fetched = await svc.fetchManifest();
        expect(fetched.versionCode, 3);
      }

      // Phase B: k1 revoked, only k2 remains valid
      final rotatedRing = OtaKeyRing(
        keys: overlapRing.keys,
        revokedKeyIds: const {'rotation-k1'},
      );
      final rotatedVerifier = Ed25519ManifestVerifier(
        keyRing: rotatedRing,
        clock: () => fixedNow,
      );

      final k1Service = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(k1Bundle.signedMap), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: rotatedVerifier.asVerifier(),
        clock: () => fixedNow,
      );
      await expectLater(
        k1Service.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );

      final k2Service = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(k2Bundle.signedMap), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: rotatedVerifier.asVerifier(),
        clock: () => fixedNow,
      );
      final fetchedK2 = await k2Service.fetchManifest();
      expect(fetchedK2.signingKeyId, 'rotation-k2');
    });

    test('attacker-injected public key fields in manifest cannot bypass or replace pinned keys', () async {
      final attacker = await signManifest(keyId: 'attacker-key');
      final pinned = await signManifest(keyId: 'pinned-key');

      for (final injectedField in ['publicKey', 'signingPublicKey', 'jwk', 'key']) {
        final injectedMap = <String, dynamic>{
          ...attacker.signedMap,
          injectedField: attacker.publicKeyBase64,
        };
        expect(
          () => UpdateManifest.fromJson(injectedMap),
          throwsFormatException,
        );

        final svc = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(injectedMap), 200),
          ),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: pinned.verifier.asVerifier(),
          clock: () => fixedNow,
        );
        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>()
                .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
          ),
        );
      }
    });
  });

  group('6. Redirect Abuse Hardening', () {
    test('fails closed on redirect to http, untrusted host, foreign GitHub repo, loop, and >5 hops', () async {
      final bundle = await signManifest();

      // Disallowed redirect targets -> invalidDownloadUrl
      const badRedirectTargets = <String>[
        'http://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app.apk',
        'https://evil.example.com/malicious.apk',
        'https://github.com/attacker/paws_music/releases/download/v1.2.0/app.apk',
      ];

      for (final target in badRedirectTargets) {
        final svc = AppUpdateService(
          clientFactory: () => MockClient.streaming((request, _) async {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: {'location': target},
            );
          }),
          bridge: _SecurityFakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
          signatureVerifier: bundle.verifier.asVerifier(),
          clock: () => fixedNow,
        );

        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.type,
              'type',
              UpdateErrorType.invalidDownloadUrl,
            ),
          ),
          reason: 'Redirect to $target must fail with invalidDownloadUrl',
        );
      }

      // Redirect loop A -> B -> A across allowed URLs -> downloadFailed
      const urlA = AppUpdateService.defaultManifestUrl;
      const urlB =
          'https://objects.githubusercontent.com/github-production-release-asset/manifest-b.json';

      final loopSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, _) async {
          final next = request.url.toString() == urlA ? urlB : urlA;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {'location': next},
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        loopSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.downloadFailed),
        ),
      );

      // >5 redirect hops -> downloadFailed
      final tooManyHopsSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, _) async {
          final hopCount =
              int.tryParse(request.url.queryParameters['hop'] ?? '0') ?? 0;
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {
              'location':
                  'https://objects.githubusercontent.com/hop?hop=${hopCount + 1}',
            },
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        tooManyHopsSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.downloadFailed),
        ),
      );
    });

    test('allows cross-repo rename redirect chain paws_music -> 301 pawse -> 302 release-assets -> 200 and rejects prefix-confused 301 pawse-evil', () async {
      const legacyApkUrl =
          'https://github.com/quocdv-cat/paws_music/releases/download/v2.0.9/app-release.apk';
      const pawseApkUrl =
          'https://github.com/quocdv-cat/pawse/releases/download/v2.0.9/app-release.apk';
      const cdnAssetUrl =
          'https://release-assets.githubusercontent.com/github-production-release-asset/12345/app-release.apk?sig=valid';
      const evilRedirectUrl =
          'https://github.com/quocdv-cat/pawse-evil/releases/download/v2.0.9/app-release.apk';

      final manifest = UpdateManifest.fromJson(
        baseUnsignedManifest(
          versionCode: 3,
          versionName: '2.0.9',
          downloadUrl: legacyApkUrl,
        ),
      );
      const currentVersion = AppVersionInfo(
        packageName: 'com.example.paws_music',
        versionName: '2.0.8',
        versionCode: 2,
      );

      final visited = <String>[];
      final allowedSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, _) async {
          final current = request.url.toString();
          visited.add(current);
          if (current == legacyApkUrl) {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              301,
              headers: {'location': pawseApkUrl},
            );
          }
          if (current == pawseApkUrl) {
            return http.StreamedResponse(
              const Stream<List<int>>.empty(),
              302,
              headers: {'location': cdnAssetUrl},
            );
          }
          expect(current, cdnAssetUrl);
          return http.StreamedResponse(
            Stream.value(sampleApkBytes),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(
          appInfo: currentVersion,
          verificationResult: const ApkVerificationResult(
            isValid: true,
            packageName: 'com.example.paws_music',
            versionCode: 3,
            versionName: '2.0.9',
            packageNameMatches: true,
            signatureCompatible: true,
          ),
        ),
        cacheDirProvider: () async => tempDir,
        clock: () => fixedNow,
      );

      final apkPath = await allowedSvc.downloadAndVerifyApk(
        manifest: manifest,
        currentVersion: currentVersion,
        onProgress: (_, _, _) {},
      );
      expect(await File(apkPath).exists(), isTrue);
      expect(visited, [legacyApkUrl, pawseApkUrl, cdnAssetUrl]);

      // Prefix-confused 301 redirect target (pawse-evil) must fail closed
      final evilVisited = <String>[];
      final evilSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, _) async {
          evilVisited.add(request.url.toString());
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            301,
            headers: {'location': evilRedirectUrl},
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(appInfo: currentVersion),
        cacheDirProvider: () async => tempDir,
        clock: () => fixedNow,
      );

      await expectLater(
        evilSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.invalidDownloadUrl,
          ),
        ),
      );
      expect(evilVisited, [legacyApkUrl]);
    });
  });

  group('7. Hardened APK Download, Atomic Replacement & Pre-Install Verification', () {
    Future<File> seedExistingValidApk(int versionCode) async {
      final updatesDir = Directory(p.join(tempDir.path, 'updates'));
      await updatesDir.create(recursive: true);
      final existing = File(p.join(updatesDir.path, 'paws_music_v$versionCode.apk'));
      await existing.writeAsBytes(utf8.encode('EXISTING_VALID_APK_CONTENT'));
      return existing;
    }

    Future<List<String>> listUpdatesFiles() async {
      final updatesDir = Directory(p.join(tempDir.path, 'updates'));
      if (!await updatesDir.exists()) return const [];
      return updatesDir
          .listSync()
          .whereType<File>()
          .map((f) => p.basename(f.path))
          .toList();
    }

    test('pre-download downgrade throws incompatibleApk with 0 HTTP requests', () async {
      final manifest = UpdateManifest.fromJson(
        baseUnsignedManifest(versionCode: 2),
      );
      var httpRequests = 0;
      final svc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          httpRequests++;
          return http.StreamedResponse(Stream.value(sampleApkBytes), 200);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(
          appInfo: const AppVersionInfo(
            packageName: 'com.example.paws_music',
            versionName: '1.1.0',
            versionCode: 2,
          ),
        ),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        svc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: const AppVersionInfo(
            packageName: 'com.example.paws_music',
            versionName: '1.1.0',
            versionCode: 2,
          ),
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.incompatibleApk),
        ),
      );
      expect(httpRequests, 0);
    });

    test('interrupted download (truncated & socket error) and oversized stream clean staging and preserve existing valid APK', () async {
      final manifest = UpdateManifest.fromJson(baseUnsignedManifest(versionCode: 3));
      const currentVersion = AppVersionInfo(
        packageName: 'com.example.paws_music',
        versionName: '1.1.0',
        versionCode: 2,
      );
      final existingApk = await seedExistingValidApk(2);

      // Case 1: Truncated stream
      final truncatedSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(sampleApkBytes.sublist(0, sampleApkBytes.length ~/ 2)),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        truncatedSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.downloadInterrupted),
        ),
      );
      expect(await existingApk.exists(), isTrue);
      expect(await existingApk.readAsString(), 'EXISTING_VALID_APK_CONTENT');
      expect(await listUpdatesFiles(), ['paws_music_v2.apk']);

      // Case 2: SocketException mid-stream
      final socketSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          Stream<List<int>> failingStream() async* {
            yield sampleApkBytes.sublist(0, 10);
            throw const SocketException('connection reset');
          }
          return http.StreamedResponse(
            failingStream(),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        socketSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.downloadInterrupted),
        ),
      );
      expect(await existingApk.exists(), isTrue);
      expect(await listUpdatesFiles(), ['paws_music_v2.apk']);

      // Case 3: Oversized stream (> manifest.fileSize)
      final oversizedPayload = <int>[...sampleApkBytes, 0x01, 0x02];
      final oversizedSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(oversizedPayload),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        oversizedSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.downloadFailed),
        ),
      );
      expect(await existingApk.exists(), isTrue);
      expect(await listUpdatesFiles(), ['paws_music_v2.apk']);
    });

    test('modified hash, incompatible package/signature, and post-download downgrade delete staging and preserve existing valid APK', () async {
      final manifest = UpdateManifest.fromJson(baseUnsignedManifest(versionCode: 3));
      const currentVersion = AppVersionInfo(
        packageName: 'com.example.paws_music',
        versionName: '1.1.0',
        versionCode: 2,
      );
      final existingApk = await seedExistingValidApk(2);

      // 1. Modified APK bytes (same length, wrong SHA-256)
      final wrongHashBytes = List<int>.from(sampleApkBytes);
      wrongHashBytes[0] = wrongHashBytes[0] ^ 0xFF;
      final hashSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(wrongHashBytes),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        hashSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.checksumMismatch),
        ),
      );
      expect(await existingApk.exists(), isTrue);
      expect(await listUpdatesFiles(), ['paws_music_v2.apk']);

      // 2. Incompatible signature / package name mismatch
      final badPkgSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(sampleApkBytes),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(
          verificationResult: const ApkVerificationResult(
            isValid: false,
            packageName: 'com.attacker.paws',
            versionCode: 3,
            packageNameMatches: false,
            signatureCompatible: false,
            errorReason: 'Signature mismatch',
          ),
        ),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        badPkgSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.incompatibleApk),
        ),
      );
      expect(await existingApk.exists(), isTrue);
      expect(await listUpdatesFiles(), ['paws_music_v2.apk']);

      // 3. Post-download downgrade (pkgVerify.versionCode <= currentVersion.versionCode)
      final downgradePkgSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((_, _) async {
          return http.StreamedResponse(
            Stream.value(sampleApkBytes),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(
          verificationResult: const ApkVerificationResult(
            isValid: true,
            packageName: 'com.example.paws_music',
            versionCode: 2,
            versionName: '1.1.0',
            packageNameMatches: true,
            signatureCompatible: true,
          ),
        ),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        downgradePkgSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.incompatibleApk),
        ),
      );
      expect(await existingApk.exists(), isTrue);
      expect(await listUpdatesFiles(), ['paws_music_v2.apk']);
    });

    test('pre-install re-verification in UpdateNotifier.installReadyApk catches on-disk tampering before calling installApk', () async {
      final bundle = await signManifest();
      final bridge = _SecurityFakeAndroidUpdateBridge(canInstall: false);
      final service = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('manifest.json')) {
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode(bundle.signedMap))),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(sampleApkBytes),
            200,
            contentLength: sampleApkBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
        signatureVerifier: bundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      final container = ProviderContainer(
        overrides: [appUpdateServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(updateStateProvider.notifier);
      expect(await notifier.checkForUpdates(isManual: true), isTrue);

      await notifier.startDownloadAndInstall();
      expect(
        container.read(updateStateProvider).status,
        UpdateStatus.awaitingPermission,
      );
      final cachedPath = container.read(updateStateProvider).verifiedApkPath!;
      expect(await File(cachedPath).exists(), isTrue);

      // Attacker tampers the cached APK on disk (same size, flipped byte) before install
      final tamperedBytes = List<int>.from(sampleApkBytes);
      tamperedBytes[0] = tamperedBytes[0] ^ 0xFF;
      await File(cachedPath).writeAsBytes(tamperedBytes, flush: true);

      bridge.canInstall = true;
      await notifier.installReadyApk();

      final finalState = container.read(updateStateProvider);
      expect(finalState.status, UpdateStatus.error);
      expect(finalState.errorType, UpdateErrorType.checksumMismatch);
      expect(finalState.verifiedApkPath, isNull);
      expect(await File(cachedPath).exists(), isFalse);
      expect(bridge.installCallCount, 0);
      expect(bridge.installedPath, isNull);
    });
  });

  group('5. Wave 0 OTA expiresAt Policy & Package Identity Checks', () {
    test('rejects missing expiresAt when requireExpiresAt is enabled (fail-closed)', () async {
      final unsignedNoExpiry = baseUnsignedManifest(expiresAt: null);
      final bundle = await signManifest(
        unsignedJson: unsignedNoExpiry,
        clock: () => fixedNow,
      );

      final relaxedVerifier = Ed25519ManifestVerifier(
        keyRing: bundle.keyRing,
        clock: () => fixedNow,
        requireExpiresAt: false,
      );
      expect(
        (await relaxedVerifier.verifyManifest(
          bundle.signedManifest,
          rawJson: bundle.signedMap,
        ))
            .isValid,
        isTrue,
      );

      final strictVerifier = Ed25519ManifestVerifier(
        keyRing: bundle.keyRing,
        clock: () => fixedNow,
        requireExpiresAt: true,
      );
      final strictResult = await strictVerifier.verifyManifest(
        bundle.signedManifest,
        rawJson: bundle.signedMap,
      );
      expect(strictResult.isValid, isFalse);
      expect(strictResult.errorCode, 'missing_expires_at');

      final strictService = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(bundle.signedMap), 200),
        ),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: strictVerifier.asVerifier(),
        requireManifestSignature: true,
        clock: () => fixedNow,
      );
      await expectLater(
        strictService.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );
    });

    test('enforces maximum 90-day expiresAt window in parser and verifier', () async {
      // 90 days exactly from 2026-12-01T00:00:00Z -> 2027-03-01T00:00:00Z (valid)
      final validAtBoundary = UpdateManifest.fromJson(
        baseUnsignedManifest(
          releaseDate: '2026-12-01',
          expiresAt: '2027-03-01T00:00:00Z',
        ),
      );
      expect(validAtBoundary.expiresAt, DateTime.utc(2027, 3, 1, 0, 0, 0));

      // 91 days exceeds maxManifestValidityDays -> FormatException
      expect(
        () => UpdateManifest.fromJson(
          baseUnsignedManifest(
            releaseDate: '2026-12-01',
            expiresAt: '2027-03-02T00:00:00Z',
          ),
        ),
        throwsFormatException,
      );

      // Direct programmatic UpdateManifest bypassing fromJson also fails verifier
      final algorithm = Ed25519();
      final keyPair = await algorithm.newKeyPair();
      final publicKey = await keyPair.extractPublicKey();
      const keyId = 'policy-test-key';
      final oversizedManifest = UpdateManifest(
        versionCode: 3,
        versionName: '1.2.0',
        minimumSupportedVersionCode: 1,
        downloadUrl:
            'https://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app-release.apk',
        sha256: sampleApkSha256,
        fileSize: sampleApkBytes.length,
        releaseDate: '2026-12-01',
        expiresAt: DateTime.utc(2027, 4, 15, 0, 0, 0),
        changelog: const ['Oversized expiry'],
        signatureAlgorithm: 'ed25519',
        signingKeyId: keyId,
      );
      final sig = await algorithm.sign(
        OtaCanonicalPayload.encode(oversizedManifest),
        keyPair: keyPair,
      );
      final signedOversized = UpdateManifest(
        versionCode: oversizedManifest.versionCode,
        versionName: oversizedManifest.versionName,
        minimumSupportedVersionCode:
            oversizedManifest.minimumSupportedVersionCode,
        downloadUrl: oversizedManifest.downloadUrl,
        sha256: oversizedManifest.sha256,
        fileSize: oversizedManifest.fileSize,
        releaseDate: oversizedManifest.releaseDate,
        expiresAt: oversizedManifest.expiresAt,
        changelog: oversizedManifest.changelog,
        signatureAlgorithm: 'ed25519',
        signingKeyId: keyId,
        manifestSignature: base64Encode(sig.bytes),
      );
      final verifier = Ed25519ManifestVerifier(
        requireExpiresAt: true,
        clock: () => fixedNow,
        keyRing: OtaKeyRing(
          keys: <OtaSigningPublicKey>[
            OtaSigningPublicKey(
              keyId: keyId,
              publicKeyBase64: base64Encode(publicKey.bytes),
            ),
          ],
        ),
      );
      final result = await verifier.verifyManifest(signedOversized);
      expect(result.isValid, isFalse);
      expect(result.errorCode, 'expires_at_exceeds_policy');
    });

    test('rejects non-UTC expiresAt formats, normalizes clock timezone to UTC, and rejects tampered expiresAt signature', () async {
      // Non-UTC / offset formats rejected by parser
      for (final badTimestamp in const [
        '2026-12-31T23:59:59+07:00',
        '2026-12-31T23:59:59-05:00',
        '2026-12-31T23:59:59',
      ]) {
        expect(
          () => UpdateManifest.fromJson(
            baseUnsignedManifest(
              releaseDate: '2026-12-01',
              expiresAt: badTimestamp,
            ),
          ),
          throwsFormatException,
          reason: 'Must reject non-UTC expiresAt: $badTimestamp',
        );
      }

      // Sign with valid expiry 2026-12-10T12:00:00Z
      final bundle = await signManifest(
        unsignedJson: baseUnsignedManifest(
          releaseDate: '2026-12-01',
          expiresAt: '2026-12-10T12:00:00Z',
        ),
        clock: () => DateTime(2026, 12, 10, 18, 59, 59), // local helper
      );

      // Local timezone +07:00 18:59:59 == 11:59:59Z (1s before expiry -> valid)
      final nonUtcBeforeClock = Ed25519ManifestVerifier(
        keyRing: bundle.keyRing,
        requireExpiresAt: true,
        clock: () => DateTime.utc(2026, 12, 10, 11, 59, 59).toLocal(),
      );
      expect(
        (await nonUtcBeforeClock.verifyManifest(
          bundle.signedManifest,
          rawJson: bundle.signedMap,
        ))
            .isValid,
        isTrue,
      );

      // 1 second after expiry -> rejected regardless of local timezone representation
      final nonUtcAfterClock = Ed25519ManifestVerifier(
        keyRing: bundle.keyRing,
        requireExpiresAt: true,
        clock: () => DateTime.utc(2026, 12, 10, 12, 0, 1).toLocal(),
      );
      final expiredResult = await nonUtcAfterClock.verifyManifest(
        bundle.signedManifest,
        rawJson: bundle.signedMap,
      );
      expect(expiredResult.isValid, isFalse);
      expect(expiredResult.errorCode, 'manifest_expired');

      // Modifying expiresAt without re-signing invalidates Ed25519 signature
      final tamperedMap = Map<String, dynamic>.from(bundle.signedMap)
        ..['expiresAt'] = '2027-01-15T00:00:00Z';
      final tamperedManifest = UpdateManifest.fromJson(tamperedMap);
      final tamperedResult = await nonUtcBeforeClock.verifyManifest(
        tamperedManifest,
        rawJson: tamperedMap,
      );
      expect(tamperedResult.isValid, isFalse);
      expect(tamperedResult.errorCode, 'invalid_signature');
    });

    test('package identity consistency matches ADR-001 (com.example.paws_music + dual-repo OTA URLs)', () {
      expect(
        UpdateManifest.allowedRepoPathPrefix,
        '/quocdv-cat/paws_music/',
      );
      expect(
        UpdateManifest.pawseRepoPathPrefix,
        '/quocdv-cat/pawse/',
      );
      expect(
        UpdateManifest.allowedRepoPathPrefixes,
        containsAll(const ['/quocdv-cat/pawse/', '/quocdv-cat/paws_music/']),
      );
      expect(
        AppUpdateService.defaultManifestUrl,
        'https://raw.githubusercontent.com/quocdv-cat/pawse/main/update/manifest.json',
      );
      for (final validUrl in const [
        'https://github.com/quocdv-cat/paws_music/releases/download/v2.0.8/app-release.apk',
        'https://github.com/quocdv-cat/pawse/releases/download/v2.0.9/app-release.apk',
        'https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json',
        'https://raw.githubusercontent.com/quocdv-cat/pawse/main/update/manifest.json',
      ]) {
        expect(
          UpdateManifest.isValidUpdateUrl(validUrl),
          isTrue,
          reason: 'Expected dual-repo URL to be accepted: $validUrl',
        );
      }

      for (final rejectedUrl in const [
        'https://github.com/quocdv-cat/pawse-evil/releases/download/v2.0.9/app-release.apk',
        'https://github.com/quocdv-cat/paws_music_evil/releases/download/v2.0.9/app-release.apk',
        'https://raw.githubusercontent.com/quocdv-cat/pawse-evil/main/update/manifest.json',
        'https://raw.githubusercontent.com/quocdv-cat/paws_music_evil/main/update/manifest.json',
        'https://github.com/attacker/pawse/releases/download/v2.0.9/app-release.apk',
        'https://raw.githubusercontent.com/attacker/pawse/main/update/manifest.json',
        'https://github.com/quocdv-cat/pawse/../attacker/repo/releases/download/v2.0.9/app-release.apk',
        'https://github.com/quocdv-cat/pawse/%2e%2e/attacker/releases/download/v2.0.9/app-release.apk',
        'https://raw.githubusercontent.com/quocdv-cat/pawse/%2e%2e/attacker/manifest.json',
        'http://github.com/quocdv-cat/pawse/releases/download/v2.0.9/app-release.apk',
        'https://github.com:8443/quocdv-cat/pawse/releases/download/v2.0.9/app-release.apk',
        'https://user@github.com/quocdv-cat/pawse/releases/download/v2.0.9/app-release.apk',
        'https://github.com/quocdv-cat/pawse%2freleases/download/v2.0.9/app-release.apk',
        'https://raw.githubusercontent.com/quocdv-cat/pawse%2fmain/update/manifest.json',
      ]) {
        expect(
          UpdateManifest.isValidUpdateUrl(rejectedUrl),
          isFalse,
          reason: 'Expected prefix-confused or traversal URL to be rejected: $rejectedUrl',
        );
      }
    });

    test('fetchManifest targets quocdv-cat/pawse directly and fails closed on HTTP 404 and non-404 errors without falling back to retired paws_music slug', () async {
      final pawseBundle = await signManifest(
        unsignedJson: baseUnsignedManifest(
          versionCode: 4031,
          versionName: '2.1.0',
          downloadUrl:
              'https://github.com/quocdv-cat/pawse/releases/download/v2.1.0/app-release.apk',
        ),
        keyId: 'pawse-direct-key',
      );

      // 1) Default fetchManifest hits quocdv-cat/pawse directly and succeeds
      final directRequests = <String>[];
      final directSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          final url = request.url.toString();
          directRequests.add(url);
          if (url == AppUpdateService.defaultManifestUrl) {
            return http.Response(jsonEncode(pawseBundle.signedMap), 200);
          }
          return http.Response('Unexpected URL', 500);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      final directManifest = await directSvc.fetchManifest();
      expect(directManifest.versionCode, 4031);
      expect(
        directManifest.downloadUrl,
        'https://github.com/quocdv-cat/pawse/releases/download/v2.1.0/app-release.apk',
      );
      expect(directRequests, [AppUpdateService.defaultManifestUrl]);

      // 2) HTTP 404 on default quocdv-cat/pawse URL fails closed without hitting retired paws_music slug
      final notFoundRequests = <String>[];
      final notFoundSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          notFoundRequests.add(request.url.toString());
          return http.Response('Not Found', 404);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        notFoundSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.manifestNotFound,
          ),
        ),
      );
      expect(notFoundRequests, [AppUpdateService.defaultManifestUrl]);
      expect(
        notFoundRequests.any((url) => url.contains('/quocdv-cat/paws_music/')),
        isFalse,
      );

      // 3) Default quocdv-cat/pawse returns 200 with invalid signature -> fails closed with single request
      final tamperedMap = Map<String, dynamic>.from(pawseBundle.signedMap)
        ..['versionName'] = '9.9.9';
      final invalidSigRequests = <String>[];
      final invalidSigSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          invalidSigRequests.add(request.url.toString());
          return http.Response(jsonEncode(tamperedMap), 200);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        invalidSigSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.invalidManifest,
          ),
        ),
      );
      expect(invalidSigRequests, [AppUpdateService.defaultManifestUrl]);

      // 4) Explicit urlOverride returning 404 fails closed with single request
      final overrideRequests = <String>[];
      final overrideSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          overrideRequests.add(request.url.toString());
          return http.Response('Not Found', 404);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        overrideSvc.fetchManifest(
          urlOverride: AppUpdateService.defaultManifestUrl,
        ),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.manifestNotFound,
          ),
        ),
      );
      expect(overrideRequests, [AppUpdateService.defaultManifestUrl]);

      // 5) Non-404 errors (HTTP 502, SocketException, TimeoutException, disallowed redirect) fail closed cleanly
      final errorRequests = <String>[];
      final serverErrSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          errorRequests.add(request.url.toString());
          return http.Response('Bad Gateway', 502);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        serverErrSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.serverUnreachable,
          ),
        ),
      );
      expect(errorRequests, [AppUpdateService.defaultManifestUrl]);

      final offlineRequests = <String>[];
      final offlineSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          offlineRequests.add(request.url.toString());
          throw const SocketException('offline');
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        offlineSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.noInternet,
          ),
        ),
      );
      expect(offlineRequests, [AppUpdateService.defaultManifestUrl]);

      final timeoutRequests = <String>[];
      final timeoutSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          timeoutRequests.add(request.url.toString());
          throw TimeoutException('timed out');
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        timeoutSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.timeout,
          ),
        ),
      );
      expect(timeoutRequests, [AppUpdateService.defaultManifestUrl]);

      final badRedirectRequests = <String>[];
      final badRedirectSvc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, _) async {
          badRedirectRequests.add(request.url.toString());
          return http.StreamedResponse(
            const Stream<List<int>>.empty(),
            302,
            headers: {
              'location':
                  'https://github.com/quocdv-cat/pawse-evil/releases/download/v2.1.0/app-release.apk',
            },
          );
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      await expectLater(
        badRedirectSvc.fetchManifest(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.invalidDownloadUrl,
          ),
        ),
      );
      expect(badRedirectRequests, [AppUpdateService.defaultManifestUrl]);

      // 6) Custom non-default manifest URL saved via setManifestUrl returning 404 fails closed cleanly
      const customManifestUrl =
          'https://raw.githubusercontent.com/quocdv-cat/pawse/staging/update/manifest.json';
      final customPrefRequests = <String>[];
      final customPrefSvc = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          customPrefRequests.add(request.url.toString());
          return http.Response('Not Found', 404);
        }),
        bridge: _SecurityFakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
        signatureVerifier: pawseBundle.verifier.asVerifier(),
        clock: () => fixedNow,
      );
      await customPrefSvc.setManifestUrl(customManifestUrl);
      try {
        await expectLater(
          customPrefSvc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.type,
              'type',
              UpdateErrorType.manifestNotFound,
            ),
          ),
        );
        expect(customPrefRequests, [customManifestUrl]);
      } finally {
        await customPrefSvc.resetManifestUrl();
      }
    });
  });

  group('6. Wave 1 OTA Hardening (P2-1, P2-2, P2-3, P2-4)', () {
    test('P2-1: MethodChannelAndroidUpdateBridge.getAppInfo fails closed when host info is unavailable', () async {
      final bridge = MethodChannelAndroidUpdateBridge();
      await expectLater(
        bridge.getAppInfo(),
        throwsA(isA<AppVersionUnavailableException>()),
      );
    });

    test('P2-2: OtaKeyRing.productionWithOverrides ignores --dart-define keys in release mode', () async {
      final ed25519 = Ed25519();
      final extraKeyPair = await ed25519.newKeyPair();
      final extraPub = await extraKeyPair.extractPublicKey();
      final extraPubB64 = base64Encode(extraPub.bytes);

      final releaseRing = OtaKeyRing.productionWithOverrides(
        isReleaseMode: true,
        primaryKeyId: 'injected-env-key',
        primaryPublicKeyB64: extraPubB64,
        secondaryKeyId: 'injected-env-key-2',
        secondaryPublicKeyB64: extraPubB64,
      );
      expect(releaseRing.keys.length, OtaKeyRing.pinnedProductionKeys.length);
      expect(
        releaseRing.resolveKey('injected-env-key').errorCode,
        'unknown_key_id',
      );
      expect(
        releaseRing.resolveKey(OtaKeyRing.pinnedProductionKeys.first.keyId).isFound,
        isTrue,
      );

      final debugRing = OtaKeyRing.productionWithOverrides(
        isReleaseMode: false,
        primaryKeyId: 'injected-env-key',
        primaryPublicKeyB64: extraPubB64,
      );
      expect(debugRing.resolveKey('injected-env-key').isFound, isTrue);
    });

    test('P2-3: AppUpdateService persists maxSeenVersionCode and rejects replayed lower manifest', () async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = await Directory.systemTemp.createTemp('paws_w1_rollback_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final sharedKp = await Ed25519().newKeyPair();
      final v16 = await signManifest(
        keyPair: sharedKp,
        keyId: 'wave1-rollback-key',
        unsignedJson: baseUnsignedManifest(
          versionCode: 16,
          versionName: '1.8.4',
        ),
        clock: () => fixedNow,
      );
      final v15Replay = await signManifest(
        keyPair: sharedKp,
        keyId: 'wave1-rollback-key',
        unsignedJson: baseUnsignedManifest(
          versionCode: 15,
          versionName: '1.8.3',
        ),
        clock: () => fixedNow,
      );

      var serveReplay = false;
      final bridge = _SecurityFakeAndroidUpdateBridge(
        appInfo: const AppVersionInfo(
          packageName: 'com.example.paws_music',
          versionName: '1.8.3',
          versionCode: 15,
        ),
      );

      final service = AppUpdateService(
        clientFactory: () => MockClient((request) async {
          final body = serveReplay ? v15Replay.signedMap : v16.signedMap;
          return http.Response(jsonEncode(body), 200);
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
        signatureVerifier: v16.verifier.asVerifier(),
        clock: () => fixedNow,
      );

      final firstCheck = await service.checkForUpdates();
      expect(firstCheck.hasUpdate, isTrue);
      expect(firstCheck.manifest.versionCode, 16);
      expect(await service.getMaxSeenVersionCode(), 16);

      // Replaying an older signed v15 manifest must fail closed
      serveReplay = true;
      await expectLater(
        service.checkForUpdates(),
        throwsA(
          isA<AppUpdateException>().having(
            (e) => e.type,
            'type',
            UpdateErrorType.invalidManifest,
          ),
        ),
      );
    });

    test('P2-4: api.github.com URLs are strictly scoped to dual-repo prefixes (/repos/quocdv-cat/pawse/ and /repos/quocdv-cat/paws_music/)', () {
      expect(
        UpdateManifest.allowedApiRepoPathPrefix,
        '/repos/quocdv-cat/paws_music/',
      );
      expect(
        UpdateManifest.pawseApiRepoPathPrefix,
        '/repos/quocdv-cat/pawse/',
      );
      expect(
        UpdateManifest.allowedApiRepoPathPrefixes,
        containsAll(const [
          '/repos/quocdv-cat/pawse/',
          '/repos/quocdv-cat/paws_music/',
        ]),
      );
      expect(
        UpdateManifest.isValidUpdateUrl(
          'https://api.github.com/repos/quocdv-cat/paws_music/releases/latest',
        ),
        isTrue,
      );
      expect(
        UpdateManifest.isValidUpdateUrl(
          'https://api.github.com/repos/quocdv-cat/pawse/releases/latest',
        ),
        isTrue,
      );
      for (final badApiUrl in const [
        'https://api.github.com/repos/quocdv-cat/pawse-evil/releases/latest',
        'https://api.github.com/repos/quocdv-cat/paws_music_evil/releases/latest',
        'https://api.github.com/repos/quocdv-cat/pawse/%2e%2e/attacker/releases/latest',
        'https://api.github.com/repos/attacker/evil/releases/latest',
        'https://api.github.com/repos/attacker/pawse/releases/latest',
        'https://api.github.com/users/someone',
      ]) {
        expect(
          UpdateManifest.isValidUpdateUrl(badApiUrl),
          isFalse,
          reason: 'Expected disallowed API URL to be rejected: $badApiUrl',
        );
      }
    });
  });
}
