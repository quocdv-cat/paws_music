import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'update_models.dart';

abstract class AndroidUpdateBridge {
  Future<AppVersionInfo> getAppInfo();
  Future<bool> canRequestPackageInstalls();
  Future<bool> openUnknownSourcesSettings();
  Future<int?> getAvailableStorageBytes(String directoryPath);
  Future<ApkVerificationResult> verifyApkPackage(String apkPath);
  Future<bool> installApk(String apkPath);
}

class MethodChannelAndroidUpdateBridge implements AndroidUpdateBridge {
  static const MethodChannel _channel =
      MethodChannel('com.example.paws_music/app_updater');

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<AppVersionInfo> getAppInfo() async {
    if (!_isAndroid) {
      throw const AppVersionUnavailableException(
        'Installed application version metadata is only available on Android.',
      );
    }
    try {
      final result =
          await _channel.invokeMethod<Map<Object?, Object?>>('getAppInfo');
      if (result == null) {
        throw const AppVersionUnavailableException(
          'Android update bridge returned empty application version metadata.',
        );
      }
      final packageName = (result['packageName'] as String?)?.trim() ?? '';
      final versionName = (result['versionName'] as String?)?.trim() ?? '';
      final versionCode = (result['versionCode'] as num?)?.toInt() ?? 0;
      if (packageName.isEmpty || versionName.isEmpty || versionCode <= 0) {
        throw const AppVersionUnavailableException(
          'Android update bridge returned incomplete application version metadata.',
        );
      }
      return AppVersionInfo(
        packageName: packageName,
        versionName: versionName,
        versionCode: versionCode,
      );
    } on AppVersionUnavailableException {
      rethrow;
    } catch (e) {
      throw AppVersionUnavailableException(
        'Failed to query installed application version from Android: $e',
      );
    }
  }

  @override
  Future<bool> canRequestPackageInstalls() async {
    if (!_isAndroid) return true;
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> openUnknownSourcesSettings() async {
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('openUnknownSourcesSettings') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<int?> getAvailableStorageBytes(String directoryPath) async {
    if (!_isAndroid) return null;
    try {
      final bytes = await _channel.invokeMethod<num>(
        'getAvailableStorageBytes',
        {'path': directoryPath},
      );
      return bytes?.toInt();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<ApkVerificationResult> verifyApkPackage(String apkPath) async {
    if (!_isAndroid) {
      return const ApkVerificationResult(
        isValid: false,
        packageNameMatches: false,
        signatureCompatible: false,
        errorReason: 'APK verification is only supported on Android',
      );
    }
    try {
      final map = await _channel.invokeMethod<Map<Object?, Object?>>(
        'verifyApkPackage',
        {'apkPath': apkPath},
      );
      if (map == null) {
        return const ApkVerificationResult(
          isValid: false,
          packageNameMatches: false,
          signatureCompatible: false,
          errorReason: 'Empty verification response from Android',
        );
      }
      return ApkVerificationResult.fromMap(map);
    } catch (e) {
      return ApkVerificationResult(
        isValid: false,
        packageNameMatches: false,
        signatureCompatible: false,
        errorReason: e.toString(),
      );
    }
  }

  @override
  Future<bool> installApk(String apkPath) async {
    if (!_isAndroid) return false;
    return await _channel.invokeMethod<bool>('installApk', {'apkPath': apkPath}) ?? false;
  }
}
