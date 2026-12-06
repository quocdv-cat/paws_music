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

  static const AppVersionInfo _fallbackInfo = AppVersionInfo(
    packageName: 'com.example.paws_music',
    versionName: '1.8.2',
    versionCode: 14,
  );

  bool get _isAndroid => !kIsWeb && Platform.isAndroid;

  @override
  Future<AppVersionInfo> getAppInfo() async {
    if (!_isAndroid) return _fallbackInfo;
    try {
      final result = await _channel.invokeMethod<Map<Object?, Object?>>('getAppInfo');
      if (result == null) return _fallbackInfo;
      return AppVersionInfo(
        packageName: result['packageName'] as String? ?? _fallbackInfo.packageName,
        versionName: result['versionName'] as String? ?? _fallbackInfo.versionName,
        versionCode: (result['versionCode'] as num?)?.toInt() ?? _fallbackInfo.versionCode,
      );
    } catch (_) {
      return _fallbackInfo;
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
