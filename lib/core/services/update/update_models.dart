import 'dart:async';

enum UpdateStatus {
  idle,
  checking,
  upToDate,
  updateAvailable,
  downloading,
  downloadCompleted,
  verifying,
  readyToInstall,
  awaitingPermission,
  installing,
  updateCancelled,
  error,
}

enum UpdateErrorType {
  noInternet,
  timeout,
  serverUnreachable,
  manifestNotFound,
  invalidManifest,
  invalidDownloadUrl,
  downloadFailed,
  downloadInterrupted,
  insufficientStorage,
  checksumMismatch,
  incompatibleApk,
  permissionDenied,
  installCancelled,
  unknown,
}

typedef ManifestSignatureVerifier = FutureOr<bool> Function(
  String rawBody,
  UpdateManifest manifest,
  Map<String, dynamic> rawJson,
);

class UpdateManifest {
  const UpdateManifest({
    required this.versionCode,
    required this.versionName,
    required this.minimumSupportedVersionCode,
    required this.downloadUrl,
    required this.sha256,
    required this.fileSize,
    required this.releaseDate,
    required this.changelog,
    this.manifestSignature,
  });

  final int versionCode;
  final String versionName;
  final int minimumSupportedVersionCode;
  final String downloadUrl;
  final String sha256;
  final int fileSize;
  final String releaseDate;
  final List<String> changelog;
  final String? manifestSignature;

  static const Set<String> allowedHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'raw.githubusercontent.com',
    'api.github.com',
  };

  static const Set<String> _blockedShorteners = {
    'bit.ly',
    'tinyurl.com',
    't.co',
    'goo.gl',
    'ow.ly',
    'is.gd',
    'rb.gy',
    'cutt.ly',
    'shorturl.at',
    'tiny.cc',
  };

  static final RegExp _sha256Regex = RegExp(r'^[a-fA-F0-9]{64}$');

  static bool isValidUpdateUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.scheme.toLowerCase() != 'https') {
      return false;
    }
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (_blockedShorteners.contains(host)) return false;
    if (!allowedHosts.contains(host)) return false;
    return true;
  }

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    final rawVersionCode = json['versionCode'];
    final versionCode = rawVersionCode is int
        ? rawVersionCode
        : (rawVersionCode is num ? rawVersionCode.toInt() : -1);
    if (versionCode <= 0) {
      throw const FormatException('Invalid or missing versionCode');
    }

    final versionName = (json['versionName'] as String? ?? '').trim();
    if (versionName.isEmpty) {
      throw const FormatException('Missing versionName');
    }

    final rawMinSupported = json['minimumSupportedVersionCode'];
    final minSupported = rawMinSupported is int
        ? rawMinSupported
        : (rawMinSupported is num ? rawMinSupported.toInt() : 1);
    if (minSupported < 1 || minSupported > versionCode) {
      throw const FormatException('Invalid minimumSupportedVersionCode');
    }

    final downloadUrl = (json['downloadUrl'] as String? ?? '').trim();
    if (!isValidUpdateUrl(downloadUrl)) {
      throw const FormatException(
        'Invalid or untrusted downloadUrl (HTTPS GitHub host required)',
      );
    }

    final sha256 = (json['sha256'] as String? ?? '').trim().toUpperCase();
    if (!_sha256Regex.hasMatch(sha256)) {
      throw const FormatException('Invalid SHA-256 checksum format in manifest');
    }

    final rawFileSize = json['fileSize'];
    final fileSize = rawFileSize is int
        ? rawFileSize
        : (rawFileSize is num ? rawFileSize.toInt() : 0);
    if (fileSize <= 0) {
      throw const FormatException('Invalid or missing fileSize');
    }

    final releaseDate = (json['releaseDate'] as String? ?? '').trim();
    final rawChangelog = json['changelog'];
    final changelog = rawChangelog is List
        ? rawChangelog
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];

    final rawSig =
        (json['manifestSignature'] as String? ?? json['signature'] as String?)
            ?.trim();

    return UpdateManifest(
      versionCode: versionCode,
      versionName: versionName,
      minimumSupportedVersionCode: minSupported,
      downloadUrl: downloadUrl,
      sha256: sha256,
      fileSize: fileSize,
      releaseDate: releaseDate,
      changelog: changelog,
      manifestSignature: (rawSig != null && rawSig.isNotEmpty) ? rawSig : null,
    );
  }

  Map<String, dynamic> toUnsignedJson() => {
        'versionCode': versionCode,
        'versionName': versionName,
        'minimumSupportedVersionCode': minimumSupportedVersionCode,
        'downloadUrl': downloadUrl,
        'sha256': sha256,
        'fileSize': fileSize,
        'releaseDate': releaseDate,
        'changelog': changelog,
      };

  Map<String, dynamic> toJson() => {
        ...toUnsignedJson(),
        if (manifestSignature != null) 'manifestSignature': manifestSignature,
      };
}

class AppVersionInfo {
  const AppVersionInfo({
    required this.packageName,
    required this.versionName,
    required this.versionCode,
  });

  final String packageName;
  final String versionName;
  final int versionCode;

  String get displayVersion => '$versionName (Build $versionCode)';
}

class ApkVerificationResult {
  const ApkVerificationResult({
    required this.isValid,
    this.packageName,
    this.versionCode,
    this.versionName,
    required this.packageNameMatches,
    required this.signatureCompatible,
    this.errorReason,
  });

  final bool isValid;
  final String? packageName;
  final int? versionCode;
  final String? versionName;
  final bool packageNameMatches;
  final bool signatureCompatible;
  final String? errorReason;

  factory ApkVerificationResult.fromMap(Map<Object?, Object?> map) {
    return ApkVerificationResult(
      isValid: map['isValid'] as bool? ?? false,
      packageName: map['packageName'] as String?,
      versionCode: (map['versionCode'] as num?)?.toInt(),
      versionName: map['versionName'] as String?,
      packageNameMatches: map['packageNameMatches'] as bool? ?? false,
      signatureCompatible: map['signatureCompatible'] as bool? ?? false,
      errorReason: map['errorReason'] as String?,
    );
  }
}

class UpdateState {
  const UpdateState({
    this.status = UpdateStatus.idle,
    this.currentVersion,
    this.availableUpdate,
    this.isMandatory = false,
    this.lastCheckedAt,
    this.downloadedBytes = 0,
    this.totalBytes = 0,
    this.bytesPerSecond = 0.0,
    this.verifiedApkPath,
    this.errorType,
    this.errorMessage,
    this.canRetry = true,
  });

  final UpdateStatus status;
  final AppVersionInfo? currentVersion;
  final UpdateManifest? availableUpdate;
  final bool isMandatory;
  final DateTime? lastCheckedAt;
  final int downloadedBytes;
  final int totalBytes;
  final double bytesPerSecond;
  final String? verifiedApkPath;
  final UpdateErrorType? errorType;
  final String? errorMessage;
  final bool canRetry;

  double get progress {
    if (totalBytes <= 0) return 0.0;
    return (downloadedBytes / totalBytes).clamp(0.0, 1.0);
  }

  bool get isBusy =>
      status == UpdateStatus.checking ||
      status == UpdateStatus.downloading ||
      status == UpdateStatus.verifying ||
      status == UpdateStatus.installing;

  UpdateState copyWith({
    UpdateStatus? status,
    AppVersionInfo? currentVersion,
    UpdateManifest? availableUpdate,
    bool clearAvailableUpdate = false,
    bool? isMandatory,
    DateTime? lastCheckedAt,
    int? downloadedBytes,
    int? totalBytes,
    double? bytesPerSecond,
    String? verifiedApkPath,
    bool clearVerifiedApkPath = false,
    UpdateErrorType? errorType,
    bool clearError = false,
    String? errorMessage,
    bool? canRetry,
  }) {
    return UpdateState(
      status: status ?? this.status,
      currentVersion: currentVersion ?? this.currentVersion,
      availableUpdate: clearAvailableUpdate
          ? null
          : (availableUpdate ?? this.availableUpdate),
      isMandatory: isMandatory ?? this.isMandatory,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      verifiedApkPath: clearVerifiedApkPath
          ? null
          : (verifiedApkPath ?? this.verifiedApkPath),
      errorType: clearError ? null : (errorType ?? this.errorType),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      canRetry: canRetry ?? this.canRetry,
    );
  }
}
