import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/update/android_update_bridge.dart';
import 'package:paws_music/core/services/update/app_update_service.dart';
import 'package:paws_music/core/services/update/ota_manifest_verifier.dart';
import 'package:paws_music/core/services/update/update_models.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/providers/update_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAndroidUpdateBridge implements AndroidUpdateBridge {
  FakeAndroidUpdateBridge({
    this.appInfo = const AppVersionInfo(
      packageName: 'com.example.paws_music',
      versionName: '1.1.0',
      versionCode: 2,
    ),
    this.canInstall = true,
    this.availableBytes = 500 * 1024 * 1024,
    this.verificationResult,
    this.installSucceeds = true,
  });

  AppVersionInfo appInfo;
  bool canInstall;
  int? availableBytes;
  ApkVerificationResult? verificationResult;
  bool installSucceeds;
  bool openedSettings = false;
  String? installedPath;

  @override
  Future<AppVersionInfo> getAppInfo() async => appInfo;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> openUnknownSourcesSettings() async {
    openedSettings = true;
    return true;
  }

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
    installedPath = apkPath;
    return installSucceeds;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final sampleBytes = utf8.encode('FAKE_APK_BINARY_PAYLOAD_FOR_TESTING_1234567890');
  final sampleSha256 = sha256.convert(sampleBytes).toString().toUpperCase();

  Map<String, dynamic> validManifestJson({
    int versionCode = 3,
    String versionName = '1.2.0',
    int minSupported = 1,
    String? sha,
    int? fileSize,
    String? downloadUrl,
  }) {
    return {
      'versionCode': versionCode,
      'versionName': versionName,
      'minimumSupportedVersionCode': minSupported,
      'downloadUrl': downloadUrl ??
          'https://github.com/quocdv-cat/paws_music/releases/download/v1.2.0/app-release.apk',
      'sha256': sha ?? sampleSha256,
      'fileSize': fileSize ?? sampleBytes.length,
      'releaseDate': '2026-12-01',
      'changelog': ['Performance improvements', 'Bug fixes'],
    };
  }

  Future<({
    Map<String, dynamic> signedMap,
    Ed25519ManifestVerifier verifier,
  })> signManifestWithEphemeralKey(
    Map<String, dynamic> unsignedJson, {
    String keyId = 'ephemeral-app-update-key',
  }) async {
    final ed25519 = Ed25519();
    final keyPair = await ed25519.newKeyPair();
    final publicKey = await keyPair.extractPublicKey();
    final withMetadata = <String, dynamic>{
      ...unsignedJson,
      'signatureAlgorithm': 'ed25519',
      'signingKeyId': keyId,
    };
    final manifest = UpdateManifest.fromJson(withMetadata);
    final payload = OtaCanonicalPayload.encode(manifest);
    final signature = await ed25519.sign(payload, keyPair: keyPair);

    final signedMap = <String, dynamic>{
      ...withMetadata,
      'manifestSignature': base64Encode(signature.bytes),
    };
    final keyRing = OtaKeyRing(
      keys: [
        OtaSigningPublicKey(
          keyId: keyId,
          publicKeyBase64: base64Encode(publicKey.bytes),
        ),
      ],
    );
    return (
      signedMap: signedMap,
      verifier: Ed25519ManifestVerifier(keyRing: keyRing),
    );
  }

  group('UpdateManifest Validation & Version Comparison', () {
    test('parses valid manifest accurately', () {
      final manifest = UpdateManifest.fromJson(validManifestJson());
      expect(manifest.versionCode, 3);
      expect(manifest.versionName, '1.2.0');
      expect(manifest.minimumSupportedVersionCode, 1);
      expect(manifest.sha256, sampleSha256);
      expect(manifest.changelog.length, 2);
    });

    test('rejects insecure HTTP, shortened URLs, invalid SHA-256 and bad versionCodes', () {
      expect(
        () => UpdateManifest.fromJson(
          validManifestJson(downloadUrl: 'http://example.com/app.apk'),
        ),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(
          validManifestJson(downloadUrl: 'https://bit.ly/paws-apk'),
        ),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(validManifestJson(sha: 'not_a_sha256')),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(validManifestJson(versionCode: 0)),
        throwsFormatException,
      );
      expect(
        () => UpdateManifest.fromJson(
          validManifestJson(versionCode: 3, minSupported: 4),
        ),
        throwsFormatException,
      );
    });

    test('evaluates versionCode numerically and detects mandatory updates', () {
      const current = AppVersionInfo(
        packageName: 'com.example.paws_music',
        versionName: '1.9.0',
        versionCode: 9,
      );

      final sameOrOlder = UpdateManifest.fromJson(
        validManifestJson(versionCode: 9, versionName: '1.10.0', minSupported: 1),
      );
      expect(AppUpdateService.evaluateUpdate(current, sameOrOlder).hasUpdate, isFalse);

      final optionalUpdate = UpdateManifest.fromJson(
        validManifestJson(versionCode: 10, versionName: '1.10.0', minSupported: 9),
      );
      final optEval = AppUpdateService.evaluateUpdate(current, optionalUpdate);
      expect(optEval.hasUpdate, isTrue);
      expect(optEval.isMandatory, isFalse);

      final mandatoryUpdate = UpdateManifest.fromJson(
        validManifestJson(versionCode: 12, versionName: '2.0.0', minSupported: 10),
      );
      final mandEval = AppUpdateService.evaluateUpdate(current, mandatoryUpdate);
      expect(mandEval.hasUpdate, isTrue);
      expect(mandEval.isMandatory, isTrue);
    });
  });

  group('AppUpdateService Network, Download & Verification', () {
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('paws_update_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('maps network and manifest error cases accurately', () async {
      Future<void> expectError(
        http.Client Function() clientFactory,
        UpdateErrorType expectedType,
      ) async {
        final svc = AppUpdateService(
          clientFactory: clientFactory,
          bridge: FakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
        );
        await expectLater(
          svc.fetchManifest(),
          throwsA(
            isA<AppUpdateException>().having((e) => e.type, 'type', expectedType),
          ),
        );
      }

      await expectError(
        () => MockClient((_) async => throw const SocketException('offline')),
        UpdateErrorType.noInternet,
      );
      await expectError(
        () => MockClient((_) async => throw TimeoutException('slow')),
        UpdateErrorType.timeout,
      );
      await expectError(
        () => MockClient((_) async => http.Response('Not Found', 404)),
        UpdateErrorType.manifestNotFound,
      );
      await expectError(
        () => MockClient((_) async => http.Response('Server Error', 502)),
        UpdateErrorType.serverUnreachable,
      );
      await expectError(
        () => MockClient((_) async => http.Response('{invalid json', 200)),
        UpdateErrorType.invalidManifest,
      );
    });

    test('default AppUpdateService fails closed on unsigned and unpinned manifests', () async {
      final unsignedBody = jsonEncode(validManifestJson());
      final unsignedService = AppUpdateService(
        clientFactory: () => MockClient((_) async => http.Response(unsignedBody, 200)),
        bridge: FakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        unsignedService.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );

      final signed = await signManifestWithEphemeralKey(validManifestJson());
      final unpinnedService = AppUpdateService(
        clientFactory: () => MockClient(
          (_) async => http.Response(jsonEncode(signed.signedMap), 200),
        ),
        bridge: FakeAndroidUpdateBridge(),
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        unpinnedService.fetchManifest(),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.invalidManifest),
        ),
      );
    });

    test('downloads APK and passes SHA-256 + package verification', () async {
      final manifest = UpdateManifest.fromJson(validManifestJson());
      final bridge = FakeAndroidUpdateBridge();
      final svc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(sampleBytes),
            200,
            contentLength: sampleBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
      );

      var verifyingCalled = false;
      var lastReceived = 0;
      final apkPath = await svc.downloadAndVerifyApk(
        manifest: manifest,
        currentVersion: bridge.appInfo,
        onProgress: (received, total, speed) => lastReceived = received,
        onVerifying: () => verifyingCalled = true,
      );

      expect(verifyingCalled, isTrue);
      expect(lastReceived, sampleBytes.length);
      expect(await File(apkPath).exists(), isTrue);
    });

    test('deletes APK and throws checksumMismatch when SHA-256 mismatches', () async {
      final manifest = UpdateManifest.fromJson(
        validManifestJson(sha: 'A' * 64),
      );
      final bridge = FakeAndroidUpdateBridge();
      final svc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(sampleBytes),
            200,
            contentLength: sampleBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        svc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: bridge.appInfo,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.checksumMismatch),
        ),
      );

      final updatesDir = Directory('${tempDir.path}/updates');
      final leftover = await updatesDir.list().toList();
      expect(leftover, isEmpty);
    });

    test('deletes APK when package name or signature is incompatible', () async {
      final manifest = UpdateManifest.fromJson(validManifestJson());
      final bridge = FakeAndroidUpdateBridge(
        verificationResult: const ApkVerificationResult(
          isValid: false,
          packageName: 'com.other.app',
          versionCode: 3,
          packageNameMatches: false,
          signatureCompatible: false,
          errorReason: 'Package name mismatch',
        ),
      );
      final svc = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          return http.StreamedResponse(
            Stream.value(sampleBytes),
            200,
            contentLength: sampleBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        svc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: bridge.appInfo,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.incompatibleApk),
        ),
      );

      final updatesDir = Directory('${tempDir.path}/updates');
      final leftover = await updatesDir.list().toList();
      expect(leftover, isEmpty);
    });

    test('rejects download when available storage is insufficient', () async {
      final manifest = UpdateManifest.fromJson(validManifestJson());
      final bridge = FakeAndroidUpdateBridge(availableBytes: 1024);
      final svc = AppUpdateService(
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
      );

      await expectLater(
        svc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: bridge.appInfo,
          onProgress: (_, _, _) {},
        ),
        throwsA(
          isA<AppUpdateException>()
              .having((e) => e.type, 'type', UpdateErrorType.insufficientStorage),
        ),
      );
    });
  });

  group('UpdateNotifier Permission & Lifecycle Flow', () {
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('paws_notifier_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('handles awaitingPermission -> onAppResumed -> installing -> cancelled', () async {
      final signed = await signManifestWithEphemeralKey(validManifestJson());
      final bridge = FakeAndroidUpdateBridge(canInstall: false);
      final service = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          if (request.url.path.endsWith('manifest.json')) {
            final bytes = utf8.encode(jsonEncode(signed.signedMap));
            return http.StreamedResponse(Stream.value(bytes), 200);
          }
          return http.StreamedResponse(
            Stream.value(sampleBytes),
            200,
            contentLength: sampleBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
        signatureVerifier: signed.verifier.asVerifier(),
      );

      final container = ProviderContainer(
        overrides: [appUpdateServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(updateStateProvider.notifier);
      final shouldShow = await notifier.checkForUpdates(isManual: true);
      expect(shouldShow, isTrue);
      expect(container.read(updateStateProvider).status, UpdateStatus.updateAvailable);

      await notifier.startDownloadAndInstall();
      expect(container.read(updateStateProvider).status, UpdateStatus.awaitingPermission);
      expect(container.read(updateStateProvider).verifiedApkPath, isNotNull);

      // Simulate user granting permission in Android settings and returning to app
      bridge.canInstall = true;
      await notifier.onAppResumed();
      expect(container.read(updateStateProvider).status, UpdateStatus.installing);
      expect(bridge.installedPath, isNotNull);

      // Simulate user cancelling Android system installer and returning
      await notifier.onAppResumed();
      expect(container.read(updateStateProvider).status, UpdateStatus.updateCancelled);
      expect(container.read(updateStateProvider).verifiedApkPath, isNotNull);
    });

    test('tracks download progress, supports cancellation, and re-verifies in installReadyApk', () async {
      final signed = await signManifestWithEphemeralKey(validManifestJson());
      final bridge = FakeAndroidUpdateBridge(canInstall: false);
      final chunk1 = sampleBytes.sublist(0, 20);
      final chunk2 = sampleBytes.sublist(20);
      final gate = Completer<void>();

      final service = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          if (request.url.path.endsWith('manifest.json')) {
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode(signed.signedMap))),
              200,
            );
          }
          Stream<List<int>> slowChunks() async* {
            yield chunk1;
            await gate.future;
            yield chunk2;
          }
          return http.StreamedResponse(
            slowChunks(),
            200,
            contentLength: sampleBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
        signatureVerifier: signed.verifier.asVerifier(),
      );

      final container = ProviderContainer(
        overrides: [appUpdateServiceProvider.overrideWithValue(service)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(updateStateProvider.notifier);
      expect(await notifier.checkForUpdates(isManual: true), isTrue);

      // Cancel mid-download
      final downloadFuture = notifier.startDownloadAndInstall();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(container.read(updateStateProvider).status, UpdateStatus.downloading);
      notifier.cancelDownload();
      if (!gate.isCompleted) {
        gate.complete();
      }
      await downloadFuture;
      expect(container.read(updateStateProvider).status, UpdateStatus.updateCancelled);

      // Complete a full download and verify installReadyApk invokes verifyPreparedApk
      final fullService = AppUpdateService(
        clientFactory: () => MockClient.streaming((request, bodyStream) async {
          if (request.url.path.endsWith('manifest.json')) {
            return http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode(signed.signedMap))),
              200,
            );
          }
          return http.StreamedResponse(
            Stream.value(sampleBytes),
            200,
            contentLength: sampleBytes.length,
          );
        }),
        bridge: bridge,
        cacheDirProvider: () async => tempDir,
        signatureVerifier: signed.verifier.asVerifier(),
      );

      final container2 = ProviderContainer(
        overrides: [appUpdateServiceProvider.overrideWithValue(fullService)],
      );
      addTearDown(container2.dispose);

      final notifier2 = container2.read(updateStateProvider.notifier);
      expect(await notifier2.checkForUpdates(isManual: true), isTrue);
      await notifier2.startDownloadAndInstall();
      expect(container2.read(updateStateProvider).status, UpdateStatus.awaitingPermission);
      final preparedPath = container2.read(updateStateProvider).verifiedApkPath!;
      expect(await File(preparedPath).exists(), isTrue);

      // With availableUpdate != null and valid APK, granting permission & installReadyApk verifies and installs
      bridge.canInstall = true;
      await notifier2.installReadyApk();
      expect(container2.read(updateStateProvider).status, UpdateStatus.installing);
      expect(bridge.installedPath, preparedPath);
    });
  });

  group('Update UI Widget Tests', () {
    late AppDatabase db;
    late SettingsRepository settingsRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      final songRepo = SongRepository(db);
      settingsRepo = SettingsRepository(
        database: db,
        songRepository: songRepo,
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
      );
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets('SettingsScreen displays App Update section', (tester) async {
      final service = AppUpdateService(bridge: FakeAndroidUpdateBridge());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            appUpdateServiceProvider.overrideWithValue(service),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.text('App Update'), 300);
      expect(find.text('App Update'), findsOneWidget);
      expect(find.text('Check for Updates'), findsWidgets);
    });

    testWidgets('AppUpdateDialog renders mandatory update without Later button',
        (tester) async {
      final container = await tester.runAsync(() async {
        final signed = await signManifestWithEphemeralKey(
          validManifestJson(versionCode: 5, versionName: '2.0.0', minSupported: 4),
        );
        final bridge = FakeAndroidUpdateBridge(
          appInfo: const AppVersionInfo(
            packageName: 'com.example.paws_music',
            versionName: '1.1.0',
            versionCode: 2,
          ),
        );
        final service = AppUpdateService(
          clientFactory: () => MockClient(
            (_) async => http.Response(jsonEncode(signed.signedMap), 200),
          ),
          bridge: bridge,
          signatureVerifier: signed.verifier.asVerifier(),
        );

        final c = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            appUpdateServiceProvider.overrideWithValue(service),
          ],
        );
        await c.read(updateStateProvider.notifier).checkForUpdates(isManual: true);
        return c;
      });
      addTearDown(container!.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: AppUpdateDialog())),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Required Update'), findsOneWidget);
      expect(find.text('Update Now'), findsOneWidget);
      expect(find.text('Later'), findsNothing);
      expect(find.text('Performance improvements'), findsOneWidget);
    });
  });
}
