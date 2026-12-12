import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/update/app_update_service.dart';
import '../core/services/update/ota_manifest_verifier.dart';
import '../core/services/update/update_models.dart';

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  final service = AppUpdateService(
    signatureVerifier: Ed25519ManifestVerifier(
      keyRing: OtaKeyRing.production(),
      requireExpiresAt: true,
    ).asVerifier(),
    requireManifestSignature: true,
  );
  ref.onDispose(service.cancelActiveDownload);
  return service;
});

final updateManifestUrlProvider = FutureProvider<String>((ref) async {
  return ref.watch(appUpdateServiceProvider).getManifestUrl();
});

class UpdateNotifier extends Notifier<UpdateState> {
  bool _initialized = false;

  @override
  UpdateState build() {
    if (!_initialized) {
      _initialized = true;
      _loadInitialInfo();
    }
    return const UpdateState();
  }

  AppUpdateService get _service => ref.read(appUpdateServiceProvider);

  Future<void> _loadInitialInfo() async {
    try {
      final info = await _service.getCurrentVersionInfo();
      final lastChecked = await _service.getLastCheckedAt();
      if (!ref.mounted) return;
      state = state.copyWith(
        currentVersion: info,
        lastCheckedAt: lastChecked,
      );
    } catch (_) {}
  }

  /// Checks for updates. Returns `true` if a prompt dialog should be shown.
  Future<bool> checkForUpdates({bool isManual = false}) async {
    if (state.isBusy) return false;

    state = state.copyWith(
      status: UpdateStatus.checking,
      clearError: true,
    );

    try {
      final result = await _service.checkForUpdates();
      if (!ref.mounted) return false;
      if (!result.hasUpdate) {
        state = state.copyWith(
          status: UpdateStatus.upToDate,
          currentVersion: result.currentVersion,
          clearAvailableUpdate: true,
          isMandatory: false,
          lastCheckedAt: result.checkedAt,
          clearError: true,
        );
        return false;
      }

      state = state.copyWith(
        status: UpdateStatus.updateAvailable,
        currentVersion: result.currentVersion,
        availableUpdate: result.manifest,
        isMandatory: result.isMandatory,
        lastCheckedAt: result.checkedAt,
        clearError: true,
      );

      if (isManual || result.isMandatory) {
        return true;
      }

      final dismissed = await _service.isVersionDismissed(result.manifest.versionCode);
      return !dismissed;
    } on AppUpdateException catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorType: e.type,
        errorMessage: e.message,
        canRetry: true,
      );
      return false;
    } catch (e) {
      if (!ref.mounted) return false;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorType: UpdateErrorType.unknown,
        errorMessage: e.toString(),
        canRetry: true,
      );
      return false;
    }
  }

  Future<void> startDownloadAndInstall() async {
    final manifest = state.availableUpdate;
    if (manifest == null || state.isBusy) return;

    // If already downloaded and verified, go straight to install
    final existingPath = state.verifiedApkPath;
    if (existingPath != null && await File(existingPath).exists()) {
      await installReadyApk();
      return;
    }

    if (!ref.mounted) return;
    // Mark downloading immediately before async version lookup to prevent concurrent starts.
    state = state.copyWith(
      status: UpdateStatus.downloading,
      downloadedBytes: 0,
      totalBytes: manifest.fileSize,
      bytesPerSecond: 0.0,
      clearVerifiedApkPath: true,
      clearError: true,
    );

    try {
      final currentVersion =
          state.currentVersion ?? await _service.getCurrentVersionInfo();
      if (!ref.mounted) return;

      final verifiedPath = await _service.downloadAndVerifyApk(
        manifest: manifest,
        currentVersion: currentVersion,
        onProgress: (received, total, speed) {
          if (ref.mounted && state.status == UpdateStatus.downloading) {
            state = state.copyWith(
              downloadedBytes: received,
              totalBytes: total,
              bytesPerSecond: speed,
            );
          }
        },
        onVerifying: () {
          if (ref.mounted) {
            state = state.copyWith(
              status: UpdateStatus.verifying,
              downloadedBytes: state.totalBytes,
            );
          }
        },
      );

      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        verifiedApkPath: verifiedPath,
        clearError: true,
      );

      await installReadyApk();
    } on AppUpdateException catch (e) {
      if (!ref.mounted) return;
      if (e.type == UpdateErrorType.installCancelled) {
        state = state.copyWith(
          status: UpdateStatus.updateCancelled,
          clearVerifiedApkPath: true,
          clearError: true,
        );
      } else {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorType: e.type,
          errorMessage: e.message,
          clearVerifiedApkPath: true,
          canRetry: true,
        );
      }
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorType: UpdateErrorType.unknown,
        errorMessage: e.toString(),
        clearVerifiedApkPath: true,
        canRetry: true,
      );
    }
  }

  void cancelDownload() {
    if (state.isMandatory) return;
    unawaited(_service.cancelDownload(verifiedApkPath: state.verifiedApkPath));
    state = state.copyWith(
      status: UpdateStatus.updateCancelled,
      downloadedBytes: 0,
      bytesPerSecond: 0.0,
      clearVerifiedApkPath: true,
      clearError: true,
    );
  }

  Future<void> deferUpdate() async {
    if (state.isMandatory) return;
    final manifest = state.availableUpdate;
    if (manifest != null) {
      await _service.dismissVersion(manifest.versionCode);
    }
  }

  Future<void> installReadyApk() async {
    final apkPath = state.verifiedApkPath;
    if (apkPath == null || !await File(apkPath).exists()) {
      state = state.copyWith(
        status: UpdateStatus.error,
        errorType: UpdateErrorType.downloadInterrupted,
        errorMessage: 'Verified APK file is no longer available. Please download again.',
        clearVerifiedApkPath: true,
        canRetry: true,
      );
      return;
    }

    final hasPermission = await _service.bridge.canRequestPackageInstalls();
    if (!ref.mounted) return;
    if (!hasPermission) {
      state = state.copyWith(
        status: UpdateStatus.awaitingPermission,
        clearError: true,
      );
      return;
    }

    final availableUpdate = state.availableUpdate;
    if (availableUpdate != null) {
      try {
        final currentVersion =
            state.currentVersion ?? await _service.getCurrentVersionInfo();
        if (!ref.mounted) return;
        await _service.verifyPreparedApk(
          apkPath: apkPath,
          manifest: availableUpdate,
          currentVersion: currentVersion,
        );
        if (!ref.mounted) return;
      } on AppUpdateException catch (e) {
        if (!ref.mounted) return;
        state = state.copyWith(
          status: UpdateStatus.error,
          errorType: e.type,
          errorMessage: e.message,
          clearVerifiedApkPath: true,
          canRetry: true,
        );
        return;
      } catch (e) {
        if (!ref.mounted) return;
        state = state.copyWith(
          status: UpdateStatus.error,
          errorType: UpdateErrorType.unknown,
          errorMessage: 'Failed to verify APK before installation: $e',
          clearVerifiedApkPath: true,
          canRetry: true,
        );
        return;
      }
    }

    state = state.copyWith(
      status: UpdateStatus.installing,
      clearError: true,
    );

    try {
      final launched = await _service.bridge.installApk(apkPath);
      if (!ref.mounted) return;
      if (!launched) {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorType: UpdateErrorType.unknown,
          errorMessage: 'Unable to open Android Package Installer.',
          canRetry: true,
        );
      }
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        status: UpdateStatus.error,
        errorType: UpdateErrorType.unknown,
        errorMessage: 'Failed to launch installer: $e',
        canRetry: true,
      );
    }
  }

  Future<void> openUnknownSourcesSettings() async {
    await _service.bridge.openUnknownSourcesSettings();
  }

  Future<void> onAppResumed() async {
    if (state.status == UpdateStatus.awaitingPermission) {
      final hasPermission = await _service.bridge.canRequestPackageInstalls();
      if (!ref.mounted) return;
      if (hasPermission &&
          state.verifiedApkPath != null &&
          await File(state.verifiedApkPath!).exists()) {
        if (!ref.mounted) return;
        await installReadyApk();
      }
    } else if (state.status == UpdateStatus.installing) {
      // User returned to the app without completing the Android installer
      state = state.copyWith(
        status: UpdateStatus.updateCancelled,
        clearError: true,
      );
    }
  }
}

final updateStateProvider = NotifierProvider<UpdateNotifier, UpdateState>(
  UpdateNotifier.new,
);
