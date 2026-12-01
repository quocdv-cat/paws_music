import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/update/app_update_service.dart';
import '../core/services/update/update_models.dart';

final appUpdateServiceProvider = Provider<AppUpdateService>((ref) {
  return AppUpdateService();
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
      state = state.copyWith(
        status: UpdateStatus.error,
        errorType: e.type,
        errorMessage: e.message,
        canRetry: true,
      );
      return false;
    } catch (e) {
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

    final currentVersion =
        state.currentVersion ?? await _service.getCurrentVersionInfo();

    // If already downloaded and verified, go straight to install
    final existingPath = state.verifiedApkPath;
    if (existingPath != null && await File(existingPath).exists()) {
      await installReadyApk();
      return;
    }

    state = state.copyWith(
      status: UpdateStatus.downloading,
      downloadedBytes: 0,
      totalBytes: manifest.fileSize,
      bytesPerSecond: 0.0,
      clearVerifiedApkPath: true,
      clearError: true,
    );

    try {
      final verifiedPath = await _service.downloadAndVerifyApk(
        manifest: manifest,
        currentVersion: currentVersion,
        onProgress: (received, total, speed) {
          if (state.status == UpdateStatus.downloading) {
            state = state.copyWith(
              downloadedBytes: received,
              totalBytes: total,
              bytesPerSecond: speed,
            );
          }
        },
        onVerifying: () {
          state = state.copyWith(
            status: UpdateStatus.verifying,
            downloadedBytes: state.totalBytes,
          );
        },
      );

      state = state.copyWith(
        status: UpdateStatus.readyToInstall,
        verifiedApkPath: verifiedPath,
        clearError: true,
      );

      await installReadyApk();
    } on AppUpdateException catch (e) {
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
    _service.cancelActiveDownload();
    state = state.copyWith(
      status: UpdateStatus.updateCancelled,
      downloadedBytes: 0,
      bytesPerSecond: 0.0,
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
    if (!hasPermission) {
      state = state.copyWith(
        status: UpdateStatus.awaitingPermission,
        clearError: true,
      );
      return;
    }

    state = state.copyWith(
      status: UpdateStatus.installing,
      clearError: true,
    );

    try {
      final launched = await _service.bridge.installApk(apkPath);
      if (!launched) {
        state = state.copyWith(
          status: UpdateStatus.error,
          errorType: UpdateErrorType.unknown,
          errorMessage: 'Unable to open Android Package Installer.',
          canRetry: true,
        );
      }
    } catch (e) {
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
      if (hasPermission &&
          state.verifiedApkPath != null &&
          await File(state.verifiedApkPath!).exists()) {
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
