import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_update_bridge.dart';
import 'update_models.dart';

class AppUpdateException implements Exception {
  const AppUpdateException(this.type, this.message);

  final UpdateErrorType type;
  final String message;

  @override
  String toString() => message;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.currentVersion,
    required this.manifest,
    required this.hasUpdate,
    required this.isMandatory,
    required this.checkedAt,
  });

  final AppVersionInfo currentVersion;
  final UpdateManifest manifest;
  final bool hasUpdate;
  final bool isMandatory;
  final DateTime checkedAt;
}

class _DigestAccumulator implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

class AppUpdateService {
  AppUpdateService({
    http.Client Function()? clientFactory,
    AndroidUpdateBridge? bridge,
    Future<Directory> Function()? cacheDirProvider,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _bridge = bridge ?? MethodChannelAndroidUpdateBridge(),
        _cacheDirProvider = cacheDirProvider ?? getTemporaryDirectory;

  static const String defaultManifestUrl =
      'https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json';

  static const String _keyManifestUrl = 'app_update_manifest_url';
  static const String _keyLastCheckedAt = 'app_update_last_checked_at';
  static const String _keyDismissedVersionCode = 'app_update_dismissed_version_code';

  static const int _extraStorageBufferBytes = 20 * 1024 * 1024; // 20 MB

  final http.Client Function() _clientFactory;
  final AndroidUpdateBridge _bridge;
  final Future<Directory> Function() _cacheDirProvider;

  http.Client? _activeDownloadClient;
  bool _cancelRequested = false;

  AndroidUpdateBridge get bridge => _bridge;

  Future<AppVersionInfo> getCurrentVersionInfo() => _bridge.getAppInfo();

  Future<String> getManifestUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_keyManifestUrl);
    if (saved != null && UpdateManifest.isValidUpdateUrl(saved)) {
      return saved;
    }
    return defaultManifestUrl;
  }

  Future<void> setManifestUrl(String url) async {
    final trimmed = url.trim();
    if (!UpdateManifest.isValidUpdateUrl(trimmed)) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Manifest URL must be a valid direct HTTPS link.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyManifestUrl, trimmed);
  }

  Future<void> resetManifestUrl() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyManifestUrl);
  }

  Future<DateTime?> getLastCheckedAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyLastCheckedAt);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  Future<void> _saveLastCheckedAt(DateTime time) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyLastCheckedAt, time.toIso8601String());
  }

  Future<bool> isVersionDismissed(int versionCode) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyDismissedVersionCode) == versionCode;
  }

  Future<void> dismissVersion(int versionCode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyDismissedVersionCode, versionCode);
  }

  /// Pure evaluation comparing numeric versionCode values.
  static ({bool hasUpdate, bool isMandatory}) evaluateUpdate(
    AppVersionInfo current,
    UpdateManifest manifest,
  ) {
    final hasUpdate = manifest.versionCode > current.versionCode;
    final isMandatory =
        hasUpdate && current.versionCode < manifest.minimumSupportedVersionCode;
    return (hasUpdate: hasUpdate, isMandatory: isMandatory);
  }

  Future<UpdateManifest> fetchManifest({String? urlOverride}) async {
    final targetUrl = urlOverride ?? await getManifestUrl();
    if (!UpdateManifest.isValidUpdateUrl(targetUrl)) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Update manifest URL is invalid or not HTTPS.',
      );
    }

    final client = _clientFactory();
    try {
      final response = await client
          .get(
            Uri.parse(targetUrl),
            headers: const {
              'Accept': 'application/json',
              'Cache-Control': 'no-cache',
              'User-Agent': 'PawsMusic-Updater/1.0',
            },
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode == 404) {
        throw const AppUpdateException(
          UpdateErrorType.manifestNotFound,
          'Update manifest was not found on the server (HTTP 404).',
        );
      }
      if (response.statusCode >= 500) {
        throw AppUpdateException(
          UpdateErrorType.serverUnreachable,
          'GitHub update server returned HTTP ${response.statusCode}.',
        );
      }
      if (response.statusCode != 200) {
        throw AppUpdateException(
          UpdateErrorType.serverUnreachable,
          'Unexpected server response (HTTP ${response.statusCode}).',
        );
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const AppUpdateException(
          UpdateErrorType.invalidManifest,
          'Manifest JSON root must be an object.',
        );
      }
      return UpdateManifest.fromJson(decoded);
    } on AppUpdateException {
      rethrow;
    } on SocketException {
      throw const AppUpdateException(
        UpdateErrorType.noInternet,
        'No internet connection. Please check your network and try again.',
      );
    } on TimeoutException {
      throw const AppUpdateException(
        UpdateErrorType.timeout,
        'Connection timed out while checking for updates.',
      );
    } on FormatException catch (e) {
      throw AppUpdateException(
        UpdateErrorType.invalidManifest,
        'Invalid update manifest: ${e.message}',
      );
    } catch (e) {
      throw AppUpdateException(
        UpdateErrorType.unknown,
        'Failed to check for updates: $e',
      );
    } finally {
      client.close();
    }
  }

  Future<UpdateCheckResult> checkForUpdates({String? urlOverride}) async {
    final current = await getCurrentVersionInfo();
    final manifest = await fetchManifest(urlOverride: urlOverride);
    final now = DateTime.now();
    await _saveLastCheckedAt(now);

    final evaluation = evaluateUpdate(current, manifest);
    return UpdateCheckResult(
      currentVersion: current,
      manifest: manifest,
      hasUpdate: evaluation.hasUpdate,
      isMandatory: evaluation.isMandatory,
      checkedAt: now,
    );
  }

  Future<Directory> _getUpdatesDirectory() async {
    final baseCache = await _cacheDirProvider();
    final dir = Directory(p.join(baseCache.path, 'updates'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> cleanupUpdateFiles() async {
    try {
      final dir = await _getUpdatesDirectory();
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  void cancelActiveDownload() {
    _cancelRequested = true;
    _activeDownloadClient?.close();
    _activeDownloadClient = null;
  }

  static Future<String> computeFileSha256(String filePath) async {
    return Isolate.run(() async {
      final accumulator = _DigestAccumulator();
      final sink = sha256.startChunkedConversion(accumulator);
      await for (final chunk in File(filePath).openRead()) {
        sink.add(chunk);
      }
      sink.close();
      return accumulator.value!.toString().toUpperCase();
    });
  }

  Future<String> downloadAndVerifyApk({
    required UpdateManifest manifest,
    required AppVersionInfo currentVersion,
    required void Function(int receivedBytes, int totalBytes, double bytesPerSec)
        onProgress,
    void Function()? onVerifying,
  }) async {
    if (!UpdateManifest.isValidUpdateUrl(manifest.downloadUrl)) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Download URL is invalid or does not use HTTPS.',
      );
    }

    final updatesDir = await _getUpdatesDirectory();

    // Check available storage before downloading
    final availableBytes = await _bridge.getAvailableStorageBytes(updatesDir.path);
    if (availableBytes != null &&
        availableBytes < manifest.fileSize + _extraStorageBufferBytes) {
      throw const AppUpdateException(
        UpdateErrorType.insufficientStorage,
        'Not enough free storage space to download and install this update.',
      );
    }

    // Clean old cached updates so only one APK exists at a time
    await cleanupUpdateFiles();

    final partFile = File(p.join(updatesDir.path, 'paws_music_v${manifest.versionCode}.apk.part'));
    final finalApkFile = File(p.join(updatesDir.path, 'paws_music_v${manifest.versionCode}.apk'));

    _cancelRequested = false;
    final client = _clientFactory();
    _activeDownloadClient = client;

    IOSink? fileSink;
    try {
      final request = http.Request('GET', Uri.parse(manifest.downloadUrl))
        ..headers['User-Agent'] = 'PawsMusic-Updater/1.0';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        throw AppUpdateException(
          UpdateErrorType.downloadFailed,
          'Download failed with HTTP ${response.statusCode}.',
        );
      }

      final totalBytes = (response.contentLength != null && response.contentLength! > 0)
          ? response.contentLength!
          : manifest.fileSize;

      fileSink = partFile.openWrite();
      var receivedBytes = 0;
      var lastSampleBytes = 0;
      var lastSampleTime = DateTime.now();
      var speedBps = 0.0;

      final stream = response.stream.timeout(const Duration(seconds: 25));
      await for (final chunk in stream) {
        if (_cancelRequested) {
          throw const AppUpdateException(
            UpdateErrorType.installCancelled,
            'Download cancelled by user.',
          );
        }
        fileSink.add(chunk);
        receivedBytes += chunk.length;

        final now = DateTime.now();
        final elapsedMs = now.difference(lastSampleTime).inMilliseconds;
        if (elapsedMs >= 300 || receivedBytes >= totalBytes) {
          if (elapsedMs > 0) {
            speedBps = ((receivedBytes - lastSampleBytes) * 1000.0) / elapsedMs;
          }
          lastSampleBytes = receivedBytes;
          lastSampleTime = now;
          onProgress(receivedBytes, totalBytes, speedBps);
        }
      }

      await fileSink.flush();
      await fileSink.close();
      fileSink = null;

      if (_cancelRequested) {
        throw const AppUpdateException(
          UpdateErrorType.installCancelled,
          'Download cancelled by user.',
        );
      }

      if (!await partFile.exists()) {
        throw const AppUpdateException(
          UpdateErrorType.downloadInterrupted,
          'Downloaded file is missing.',
        );
      }

      final actualSize = await partFile.length();
      if (actualSize <= 0 ||
          (manifest.fileSize > 0 && actualSize < (manifest.fileSize * 0.90).round())) {
        await _safeDelete(partFile);
        throw const AppUpdateException(
          UpdateErrorType.downloadInterrupted,
          'Download was incomplete or corrupted.',
        );
      }

      await partFile.rename(finalApkFile.path);

      // Verification Phase
      onVerifying?.call();

      final actualSha256 = await computeFileSha256(finalApkFile.path);
      if (actualSha256.toUpperCase() != manifest.sha256.toUpperCase()) {
        await _safeDelete(finalApkFile);
        throw const AppUpdateException(
          UpdateErrorType.checksumMismatch,
          'SHA-256 verification failed. The downloaded APK was deleted for your safety.',
        );
      }

      final pkgVerify = await _bridge.verifyApkPackage(finalApkFile.path);
      if (!pkgVerify.isValid ||
          !pkgVerify.packageNameMatches ||
          !pkgVerify.signatureCompatible) {
        await _safeDelete(finalApkFile);
        throw AppUpdateException(
          UpdateErrorType.incompatibleApk,
          pkgVerify.errorReason ??
              'APK package identity or signature is incompatible with the installed app.',
        );
      }

      if (pkgVerify.versionCode != null &&
          (pkgVerify.versionCode! <= currentVersion.versionCode ||
              pkgVerify.versionCode! != manifest.versionCode)) {
        await _safeDelete(finalApkFile);
        throw AppUpdateException(
          UpdateErrorType.incompatibleApk,
          'APK versionCode (${pkgVerify.versionCode}) does not match expected update version (${manifest.versionCode}).',
        );
      }

      return finalApkFile.path;
    } on AppUpdateException {
      await _safeCloseSink(fileSink);
      await _safeDelete(partFile);
      rethrow;
    } on SocketException {
      await _safeCloseSink(fileSink);
      await _safeDelete(partFile);
      if (_cancelRequested) {
        throw const AppUpdateException(
          UpdateErrorType.installCancelled,
          'Download cancelled by user.',
        );
      }
      throw const AppUpdateException(
        UpdateErrorType.downloadInterrupted,
        'Network connection lost during download.',
      );
    } on TimeoutException {
      await _safeCloseSink(fileSink);
      await _safeDelete(partFile);
      throw const AppUpdateException(
        UpdateErrorType.timeout,
        'Download timed out.',
      );
    } catch (e) {
      await _safeCloseSink(fileSink);
      await _safeDelete(partFile);
      if (_cancelRequested) {
        throw const AppUpdateException(
          UpdateErrorType.installCancelled,
          'Download cancelled by user.',
        );
      }
      throw AppUpdateException(
        UpdateErrorType.downloadFailed,
        'Failed to download APK: $e',
      );
    } finally {
      _activeDownloadClient = null;
      client.close();
    }
  }

  Future<void> _safeCloseSink(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {}
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
