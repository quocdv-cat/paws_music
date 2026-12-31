import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'android_update_bridge.dart';
import 'ota_manifest_verifier.dart';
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
    ManifestSignatureVerifier? signatureVerifier,
    bool requireManifestSignature = true,
    DateTime Function()? clock,
  })  : _clientFactory = clientFactory ?? http.Client.new,
        _bridge = bridge ?? MethodChannelAndroidUpdateBridge(),
        _cacheDirProvider = cacheDirProvider ?? getTemporaryDirectory,
        _clock = clock ?? DateTime.now,
        requireManifestSignature =
            kReleaseMode ? true : requireManifestSignature {
    if (signatureVerifier != null) {
      this.signatureVerifier = signatureVerifier;
      _defaultManifestVerifier = null;
    } else if (this.requireManifestSignature) {
      final defaultVerifier = Ed25519ManifestVerifier(
        keyRing: OtaKeyRing.production(),
        clock: _clock,
      );
      _defaultManifestVerifier = defaultVerifier;
      this.signatureVerifier = defaultVerifier.asVerifier();
    } else {
      _defaultManifestVerifier = null;
      this.signatureVerifier = null;
    }
  }

  static const String defaultManifestUrl =
      'https://raw.githubusercontent.com/quocdv-cat/paws_music/main/update/manifest.json';
  static const String migratedManifestUrl =
      'https://raw.githubusercontent.com/quocdv-cat/pawse/main/update/manifest.json';

  static const String _keyManifestUrl = 'app_update_manifest_url';
  static const String _keyLastCheckedAt = 'app_update_last_checked_at';
  static const String _keyDismissedVersionCode =
      'app_update_dismissed_version_code';
  static const String _keyMaxSeenVersionCode =
      'app_update_max_seen_version_code';

  static const int _extraStorageBufferBytes = 20 * 1024 * 1024; // 20 MB
  static const int maxManifestBytes = 256 * 1024; // 256 KB
  static const int maxApkSizeBytes = 250 * 1024 * 1024; // 250 MB
  static const int maxRedirects = 5;
  static const Set<String> _allowedRequestHeaders = {
    'accept',
    'cache-control',
    'user-agent',
  };

  final http.Client Function() _clientFactory;
  final AndroidUpdateBridge _bridge;
  final Future<Directory> Function() _cacheDirProvider;
  final DateTime Function() _clock;
  late final ManifestSignatureVerifier? signatureVerifier;
  late final Ed25519ManifestVerifier? _defaultManifestVerifier;
  final bool requireManifestSignature;

  http.Client? _activeDownloadClient;
  File? _activeStagingFile;
  bool _cancelRequested = false;

  AndroidUpdateBridge get bridge => _bridge;

  Future<AppVersionInfo> getCurrentVersionInfo() => _bridge.getAppInfo();

  Future<String> getManifestUrl() async {
    if (kReleaseMode) return defaultManifestUrl;
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_keyManifestUrl);
    if (saved != null && UpdateManifest.isValidUpdateUrl(saved)) {
      return saved;
    }
    return defaultManifestUrl;
  }

  Future<void> setManifestUrl(String url) async {
    if (kReleaseMode) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Custom manifest URLs are disabled in release builds.',
      );
    }
    final trimmed = url.trim();
    if (!UpdateManifest.isValidUpdateUrl(trimmed)) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Manifest URL must be a valid direct HTTPS GitHub link.',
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

  Future<int?> getMaxSeenVersionCode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keyMaxSeenVersionCode);
  }

  Future<void> _updateMaxSeenVersionCode(int versionCode) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = prefs.getInt(_keyMaxSeenVersionCode);
    if (existing == null || versionCode > existing) {
      await prefs.setInt(_keyMaxSeenVersionCode, versionCode);
    }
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

  static bool _isRedirectStatus(int statusCode) {
    return statusCode == HttpStatus.movedPermanently ||
        statusCode == HttpStatus.found ||
        statusCode == HttpStatus.seeOther ||
        statusCode == HttpStatus.temporaryRedirect ||
        statusCode == HttpStatus.permanentRedirect;
  }

  Future<http.StreamedResponse> _sendGetWithValidatedRedirects(
    http.Client client,
    Uri initialUri, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final safeHeaders = <String, String>{
      for (final entry in headers.entries)
        if (_allowedRequestHeaders.contains(entry.key.toLowerCase()))
          entry.key: entry.value,
    };

    var currentUri = initialUri;
    var hops = 0;
    final visitedUris = <String>{};

    while (true) {
      if (!UpdateManifest.isValidUpdateUrl(currentUri.toString())) {
        throw AppUpdateException(
          UpdateErrorType.invalidDownloadUrl,
          'URL is invalid or not an allowed HTTPS GitHub host: ${currentUri.host}',
        );
      }

      visitedUris.add(currentUri.toString());

      final request = http.Request('GET', currentUri)
        ..followRedirects = false
        ..maxRedirects = 0
        ..headers.addAll(safeHeaders);

      final response = await client.send(request).timeout(timeout);
      if (!_isRedirectStatus(response.statusCode)) {
        return response;
      }

      await response.stream.drain<void>().catchError((_) {});

      final location = response.headers['location']?.trim();
      if (location == null || location.isEmpty) {
        throw AppUpdateException(
          UpdateErrorType.downloadFailed,
          'Redirect response (${response.statusCode}) missing Location header.',
        );
      }

      final nextUri = currentUri.resolve(location);
      if (!UpdateManifest.isValidUpdateUrl(nextUri.toString())) {
        throw AppUpdateException(
          UpdateErrorType.invalidDownloadUrl,
          'Redirect target URL is not allowed: ${nextUri.host}',
        );
      }

      if (visitedUris.contains(nextUri.toString())) {
        throw const AppUpdateException(
          UpdateErrorType.downloadFailed,
          'Redirect loop detected while contacting update server.',
        );
      }

      hops++;
      if (hops > maxRedirects) {
        throw const AppUpdateException(
          UpdateErrorType.downloadFailed,
          'Too many HTTP redirects while contacting update server.',
        );
      }

      currentUri = nextUri;
    }
  }

  Future<UpdateManifest> fetchManifest({String? urlOverride}) async {
    final primaryUrl = urlOverride ?? await getManifestUrl();
    try {
      return await _fetchManifestFromUrl(primaryUrl);
    } on AppUpdateException catch (e) {
      final shouldFallbackToMigratedRepo = urlOverride == null &&
          primaryUrl == defaultManifestUrl &&
          e.type == UpdateErrorType.manifestNotFound;
      if (!shouldFallbackToMigratedRepo) {
        rethrow;
      }
      return _fetchManifestFromUrl(migratedManifestUrl);
    }
  }

  Future<UpdateManifest> _fetchManifestFromUrl(String targetUrl) async {
    if (!UpdateManifest.isValidUpdateUrl(targetUrl)) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Update manifest URL is invalid or not an allowed HTTPS GitHub host.',
      );
    }

    final client = _clientFactory();
    try {
      final streamed = await _sendGetWithValidatedRedirects(
        client,
        Uri.parse(targetUrl),
        headers: const {
          'Accept': 'application/json',
          'Cache-Control': 'no-cache',
          'User-Agent': 'PawsMusic-Updater/1.0',
        },
        timeout: const Duration(seconds: 12),
      );

      if (streamed.statusCode == 404) {
        await streamed.stream.drain<void>().catchError((_) {});
        throw const AppUpdateException(
          UpdateErrorType.manifestNotFound,
          'Update manifest was not found on the server (HTTP 404).',
        );
      }
      if (streamed.statusCode >= 500) {
        await streamed.stream.drain<void>().catchError((_) {});
        throw AppUpdateException(
          UpdateErrorType.serverUnreachable,
          'GitHub update server returned HTTP ${streamed.statusCode}.',
        );
      }
      if (streamed.statusCode != 200) {
        await streamed.stream.drain<void>().catchError((_) {});
        throw AppUpdateException(
          UpdateErrorType.serverUnreachable,
          'Unexpected server response (HTTP ${streamed.statusCode}).',
        );
      }

      if (streamed.contentLength != null &&
          streamed.contentLength! > maxManifestBytes) {
        await streamed.stream.drain<void>().catchError((_) {});
        throw const AppUpdateException(
          UpdateErrorType.invalidManifest,
          'Update manifest exceeds maximum allowed size.',
        );
      }

      final bytesBuilder = BytesBuilder(copy: false);
      await for (final chunk
          in streamed.stream.timeout(const Duration(seconds: 12))) {
        if (bytesBuilder.length + chunk.length > maxManifestBytes) {
          throw const AppUpdateException(
            UpdateErrorType.invalidManifest,
            'Update manifest exceeds maximum allowed size.',
          );
        }
        bytesBuilder.add(chunk);
      }

      final rawBody = utf8.decode(bytesBuilder.takeBytes());
      final decoded = jsonDecode(rawBody);
      if (decoded is! Map<String, dynamic>) {
        throw const AppUpdateException(
          UpdateErrorType.invalidManifest,
          'Manifest JSON root must be an object.',
        );
      }

      final manifest = UpdateManifest.fromJson(decoded);

      if (manifest.expiresAt != null &&
          _clock().toUtc().isAfter(manifest.expiresAt!)) {
        throw const AppUpdateException(
          UpdateErrorType.invalidManifest,
          'Update manifest has expired.',
        );
      }

      final defaultVerifier = _defaultManifestVerifier;
      final verifier = signatureVerifier;
      if (defaultVerifier != null) {
        final sigResult = await defaultVerifier.verifyManifest(
          manifest,
          rawJson: decoded,
        );
        if (!sigResult.isValid) {
          throw AppUpdateException(
            UpdateErrorType.invalidManifest,
            sigResult.failureReason ??
                'Manifest cryptographic signature verification failed.',
          );
        }
      } else if (verifier != null) {
        final sigValid = await verifier(
          rawBody,
          manifest,
          decoded,
        );
        if (!sigValid) {
          throw const AppUpdateException(
            UpdateErrorType.invalidManifest,
            'Manifest cryptographic signature verification failed.',
          );
        }
      } else if (requireManifestSignature) {
        throw const AppUpdateException(
          UpdateErrorType.invalidManifest,
          'Manifest signature verifier is required but not configured.',
        );
      }

      return manifest;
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
    } on http.ClientException catch (e) {
      throw AppUpdateException(
        UpdateErrorType.serverUnreachable,
        'Network client error while checking for updates: ${e.message}',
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
    final AppVersionInfo current;
    try {
      current = await getCurrentVersionInfo();
    } on AppVersionUnavailableException catch (e) {
      throw AppUpdateException(UpdateErrorType.unknown, e.message);
    }
    final manifest = await fetchManifest(urlOverride: urlOverride);
    final maxSeen = await getMaxSeenVersionCode();
    if (maxSeen != null && manifest.versionCode < maxSeen) {
      throw AppUpdateException(
        UpdateErrorType.invalidManifest,
        'Update manifest versionCode (${manifest.versionCode}) is older than previously verified versionCode ($maxSeen); rollback rejected.',
      );
    }
    final highWater = manifest.versionCode > current.versionCode
        ? manifest.versionCode
        : current.versionCode;
    await _updateMaxSeenVersionCode(highWater);

    final now = _clock();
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

  Future<void> _cleanupStaleStagingFiles(Directory updatesDir) async {
    try {
      if (!await updatesDir.exists()) return;
      await for (final entity in updatesDir.list()) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (name.endsWith('.staging.apk') || name.endsWith('.part')) {
            await _safeDelete(entity);
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _cleanupObsoleteApkFiles(
    Directory updatesDir, {
    required String keepPath,
  }) async {
    try {
      if (!await updatesDir.exists()) return;
      await for (final entity in updatesDir.list()) {
        if (entity is File && !p.equals(entity.path, keepPath)) {
          await _safeDelete(entity);
        }
      }
    } catch (_) {}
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

  Future<void> cleanupOldDownloads() => cleanupUpdateFiles();

  Future<void> cancelDownload({String? verifiedApkPath}) async {
    _cancelRequested = true;
    _activeDownloadClient?.close();
    _activeDownloadClient = null;
    final stagingFile = _activeStagingFile;
    _activeStagingFile = null;
    if (stagingFile != null) {
      await _safeDelete(stagingFile);
    }
    if (verifiedApkPath != null && verifiedApkPath.isNotEmpty) {
      await _safeDelete(File(verifiedApkPath));
    }
  }

  void cancelActiveDownload() {
    unawaited(cancelDownload());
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

  Future<void> _verifyApkChecksumAndPackage({
    required File file,
    required UpdateManifest manifest,
    required AppVersionInfo currentVersion,
    bool checkCancellation = false,
  }) async {
    final actualSha256 = await computeFileSha256(file.path);
    if (checkCancellation && _cancelRequested) {
      await _safeDelete(file);
      throw const AppUpdateException(
        UpdateErrorType.installCancelled,
        'Download cancelled by user.',
      );
    }
    if (actualSha256.toUpperCase() != manifest.sha256.toUpperCase()) {
      await _safeDelete(file);
      throw const AppUpdateException(
        UpdateErrorType.checksumMismatch,
        'SHA-256 verification failed. The downloaded APK was deleted for your safety.',
      );
    }

    final pkgVerify = await _bridge.verifyApkPackage(file.path);
    if (checkCancellation && _cancelRequested) {
      await _safeDelete(file);
      throw const AppUpdateException(
        UpdateErrorType.installCancelled,
        'Download cancelled by user.',
      );
    }
    if (!pkgVerify.isValid ||
        !pkgVerify.packageNameMatches ||
        !pkgVerify.signatureCompatible) {
      await _safeDelete(file);
      throw AppUpdateException(
        UpdateErrorType.incompatibleApk,
        pkgVerify.errorReason ??
            'APK package identity or signature is incompatible with the installed app.',
      );
    }

    if (pkgVerify.versionCode == null ||
        pkgVerify.versionCode! <= currentVersion.versionCode ||
        pkgVerify.versionCode! != manifest.versionCode) {
      await _safeDelete(file);
      throw AppUpdateException(
        UpdateErrorType.incompatibleApk,
        'APK versionCode (${pkgVerify.versionCode}) does not match expected update version (${manifest.versionCode}).',
      );
    }
  }

  Future<void> verifyPreparedApk({
    required String apkPath,
    required UpdateManifest manifest,
    required AppVersionInfo currentVersion,
  }) async {
    final file = File(apkPath);
    if (!await file.exists()) {
      throw const AppUpdateException(
        UpdateErrorType.downloadInterrupted,
        'Prepared APK file is missing. Please download the update again.',
      );
    }

    final actualSize = await file.length();
    if (actualSize <= 0 || actualSize != manifest.fileSize) {
      await _safeDelete(file);
      throw const AppUpdateException(
        UpdateErrorType.downloadInterrupted,
        'Prepared APK size does not match manifest. Please download again.',
      );
    }

    await _verifyApkChecksumAndPackage(
      file: file,
      manifest: manifest,
      currentVersion: currentVersion,
    );
  }

  Future<String> downloadAndVerifyApk({
    required UpdateManifest manifest,
    required AppVersionInfo currentVersion,
    required void Function(int receivedBytes, int totalBytes, double bytesPerSec)
        onProgress,
    void Function()? onVerifying,
  }) async {
    if (manifest.versionCode <= currentVersion.versionCode) {
      throw AppUpdateException(
        UpdateErrorType.incompatibleApk,
        'Update versionCode (${manifest.versionCode}) is not newer than installed version (${currentVersion.versionCode}).',
      );
    }

    if (!UpdateManifest.isValidUpdateUrl(manifest.downloadUrl)) {
      throw const AppUpdateException(
        UpdateErrorType.invalidDownloadUrl,
        'Download URL is invalid or not an allowed HTTPS GitHub host.',
      );
    }

    if (manifest.fileSize <= 0 || manifest.fileSize > maxApkSizeBytes) {
      throw const AppUpdateException(
        UpdateErrorType.downloadFailed,
        'Update APK size exceeds the maximum allowed limit (250 MB).',
      );
    }

    final updatesDir = await _getUpdatesDirectory();

    // Clean only stale staging/partial downloads BEFORE checking available storage
    await _cleanupStaleStagingFiles(updatesDir);

    // Fail-closed storage check
    final availableBytes = await _bridge.getAvailableStorageBytes(updatesDir.path);
    if (availableBytes == null ||
        availableBytes < manifest.fileSize + _extraStorageBufferBytes) {
      throw const AppUpdateException(
        UpdateErrorType.insufficientStorage,
        'Not enough free storage space to download and install this update.',
      );
    }

    final stagingFile = File(
      p.join(
        updatesDir.path,
        'paws_music_v${manifest.versionCode}_${_clock().microsecondsSinceEpoch}.staging.apk',
      ),
    );
    final finalApkFile = File(
      p.join(updatesDir.path, 'paws_music_v${manifest.versionCode}.apk'),
    );

    _cancelRequested = false;
    _activeStagingFile = stagingFile;
    final client = _clientFactory();
    _activeDownloadClient = client;

    IOSink? fileSink;
    try {
      final response = await _sendGetWithValidatedRedirects(
        client,
        Uri.parse(manifest.downloadUrl),
        headers: const {'User-Agent': 'PawsMusic-Updater/1.0'},
        timeout: const Duration(seconds: 20),
      );

      if (response.statusCode != 200) {
        await response.stream.drain<void>().catchError((_) {});
        throw AppUpdateException(
          UpdateErrorType.downloadFailed,
          'Download failed with HTTP ${response.statusCode}.',
        );
      }

      if (response.contentLength != null &&
          response.contentLength! > maxApkSizeBytes) {
        await response.stream.drain<void>().catchError((_) {});
        throw const AppUpdateException(
          UpdateErrorType.downloadFailed,
          'Download response exceeds the maximum allowed APK size (250 MB).',
        );
      }

      final totalBytes =
          (response.contentLength != null && response.contentLength! > 0)
              ? response.contentLength!
              : manifest.fileSize;

      fileSink = stagingFile.openWrite();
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
        if (receivedBytes + chunk.length > maxApkSizeBytes ||
            receivedBytes + chunk.length > manifest.fileSize) {
          throw const AppUpdateException(
            UpdateErrorType.downloadFailed,
            'APK download exceeded the expected or maximum allowed size limit.',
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

      if (!await stagingFile.exists()) {
        throw const AppUpdateException(
          UpdateErrorType.downloadInterrupted,
          'Downloaded file is missing.',
        );
      }

      final actualSize = await stagingFile.length();
      if (actualSize <= 0 || actualSize != manifest.fileSize) {
        await _safeDelete(stagingFile);
        throw const AppUpdateException(
          UpdateErrorType.downloadInterrupted,
          'Download was incomplete or corrupted.',
        );
      }

      // Verification Phase (on stagingFile BEFORE touching finalApkFile)
      onVerifying?.call();

      await _verifyApkChecksumAndPackage(
        file: stagingFile,
        manifest: manifest,
        currentVersion: currentVersion,
        checkCancellation: true,
      );

      // Promote verified stagingFile -> finalApkFile
      if (await finalApkFile.exists()) {
        await finalApkFile.delete();
      }
      await stagingFile.rename(finalApkFile.path);
      await _cleanupObsoleteApkFiles(updatesDir, keepPath: finalApkFile.path);

      return finalApkFile.path;
    } on AppUpdateException {
      await _safeCloseSink(fileSink);
      await _safeDelete(stagingFile);
      rethrow;
    } on SocketException {
      await _safeCloseSink(fileSink);
      await _safeDelete(stagingFile);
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
      await _safeDelete(stagingFile);
      throw const AppUpdateException(
        UpdateErrorType.timeout,
        'Download timed out.',
      );
    } on http.ClientException catch (e) {
      await _safeCloseSink(fileSink);
      await _safeDelete(stagingFile);
      if (_cancelRequested) {
        throw const AppUpdateException(
          UpdateErrorType.installCancelled,
          'Download cancelled by user.',
        );
      }
      throw AppUpdateException(
        UpdateErrorType.downloadInterrupted,
        'Network client error during download: ${e.message}',
      );
    } catch (e) {
      await _safeCloseSink(fileSink);
      await _safeDelete(stagingFile);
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
      _activeStagingFile = null;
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
