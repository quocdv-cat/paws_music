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

/// Exception thrown when the host platform cannot reliably determine the
/// installed application package/version metadata.
class AppVersionUnavailableException implements Exception {
  const AppVersionUnavailableException(this.message);

  final String message;

  @override
  String toString() => message;
}

class UpdateManifest {
  const UpdateManifest({
    this.schemaVersion = 1,
    required this.versionCode,
    required this.versionName,
    required this.minimumSupportedVersionCode,
    required this.downloadUrl,
    required this.sha256,
    required this.fileSize,
    required this.releaseDate,
    this.expiresAt,
    required this.changelog,
    this.signatureAlgorithm,
    this.signingKeyId,
    this.manifestSignature,
  });

  final int schemaVersion;
  final int versionCode;
  final String versionName;
  final int minimumSupportedVersionCode;
  final String downloadUrl;
  final String sha256;
  final int fileSize;
  final String releaseDate;
  final DateTime? expiresAt;
  final List<String> changelog;
  final String? signatureAlgorithm;
  final String? signingKeyId;
  final String? manifestSignature;

  static const int maxApkSizeBytes = 250 * 1024 * 1024;
  static const int maxManifestValidityDays = 90;
  static const Duration maxManifestValidity =
      Duration(days: maxManifestValidityDays);
  static const String allowedRepoPathPrefix = '/quocdv-cat/paws_music/';
  static const String pawseRepoPathPrefix = '/quocdv-cat/pawse/';
  static const Set<String> allowedRepoPathPrefixes = {
    pawseRepoPathPrefix,
    allowedRepoPathPrefix,
  };
  static const String allowedApiRepoPathPrefix =
      '/repos/quocdv-cat/paws_music/';
  static const String pawseApiRepoPathPrefix = '/repos/quocdv-cat/pawse/';
  static const Set<String> allowedApiRepoPathPrefixes = {
    pawseApiRepoPathPrefix,
    allowedApiRepoPathPrefix,
  };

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

  static const Set<String> _allowedManifestKeys = {
    'schemaVersion',
    'versionCode',
    'versionName',
    'minimumSupportedVersionCode',
    'downloadUrl',
    'sha256',
    'fileSize',
    'releaseDate',
    'expiresAt',
    'changelog',
    'signatureAlgorithm',
    'signingKeyId',
    'keyId',
    'manifestSignature',
    'signature',
  };

  static final RegExp _whitespaceOrControlRegex = RegExp(r'[\s\x00-\x1F\x7F]');
  static final RegExp _controlCharsRegex = RegExp(r'[\x00-\x1F\x7F]');
  static final RegExp _sha256Regex = RegExp(r'^[a-fA-F0-9]{64}$');
  static final RegExp _versionNameRegex =
      RegExp(r'^[0-9]+(\.[0-9]+){1,3}([+-][0-9A-Za-z.-]+)?$');
  static final RegExp _releaseDateRegex =
      RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
  static final RegExp _expiresAtRegex = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?Z$',
  );
  static final RegExp _keyIdRegex = RegExp(r'^[a-zA-Z0-9._-]{3,64}$');

  static bool isValidUpdateUrl(String rawUrl) {
    if (rawUrl.isEmpty || _whitespaceOrControlRegex.hasMatch(rawUrl)) {
      return false;
    }

    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !uri.hasScheme ||
        uri.scheme.toLowerCase() != 'https') {
      return false;
    }
    if (uri.userInfo.isNotEmpty) return false;
    if (uri.hasPort && uri.port != 443) return false;

    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (_blockedShorteners.contains(host)) return false;
    if (!allowedHosts.contains(host)) return false;

    if (uri.pathSegments.isEmpty ||
        uri.pathSegments.every((segment) => segment.isEmpty)) {
      return false;
    }

    final rawPath = uri.path;
    final lowerRawPath = rawPath.toLowerCase();
    if (lowerRawPath.contains('%2e') ||
        lowerRawPath.contains('%2f') ||
        lowerRawPath.contains('%5c') ||
        rawPath.contains('\\')) {
      return false;
    }

    for (final rawSegment in rawPath.split('/')) {
      if (rawSegment == '.' || rawSegment == '..') {
        return false;
      }
      try {
        final decoded = Uri.decodeComponent(rawSegment);
        if (decoded == '.' || decoded == '..') {
          return false;
        }
      } on ArgumentError {
        return false;
      }
    }

    for (final segment in uri.pathSegments) {
      if (segment == '.' || segment == '..') {
        return false;
      }
    }

    if ((host == 'github.com' || host == 'raw.githubusercontent.com') &&
        !allowedRepoPathPrefixes.any(lowerRawPath.startsWith)) {
      return false;
    }

    if (host == 'api.github.com' &&
        !allowedApiRepoPathPrefixes.any(lowerRawPath.startsWith)) {
      return false;
    }

    return true;
  }

  factory UpdateManifest.fromJson(Map<String, dynamic> json) {
    for (final key in json.keys) {
      if (!_allowedManifestKeys.contains(key)) {
        throw FormatException('Unexpected field in manifest: $key');
      }
    }

    if (json.containsKey('manifestSignature') &&
        json.containsKey('signature')) {
      throw const FormatException(
        'Ambiguous manifest: both manifestSignature and signature are present',
      );
    }
    if (json.containsKey('signingKeyId') && json.containsKey('keyId')) {
      throw const FormatException(
        'Ambiguous manifest: both signingKeyId and keyId are present',
      );
    }

    final int schemaVersion;
    if (json.containsKey('schemaVersion')) {
      final rawSchemaVersion = json['schemaVersion'];
      if (rawSchemaVersion is! int || rawSchemaVersion != 1) {
        throw const FormatException('Invalid or unsupported schemaVersion');
      }
      schemaVersion = rawSchemaVersion;
    } else {
      schemaVersion = 1;
    }

    final rawVersionCode = json['versionCode'];
    if (rawVersionCode is! int ||
        rawVersionCode <= 0 ||
        rawVersionCode > 2147483647) {
      throw const FormatException('Invalid or missing versionCode');
    }
    final versionCode = rawVersionCode;

    final rawVersionName = json['versionName'];
    if (rawVersionName is! String) {
      throw const FormatException('Missing or invalid versionName');
    }
    final versionName = rawVersionName.trim();
    if (versionName.isEmpty ||
        versionName.length > 64 ||
        !_versionNameRegex.hasMatch(versionName)) {
      throw const FormatException('Invalid versionName format');
    }

    final int minSupported;
    if (json.containsKey('minimumSupportedVersionCode')) {
      final rawMinSupported = json['minimumSupportedVersionCode'];
      if (rawMinSupported is! int ||
          rawMinSupported < 1 ||
          rawMinSupported > versionCode) {
        throw const FormatException('Invalid minimumSupportedVersionCode');
      }
      minSupported = rawMinSupported;
    } else {
      minSupported = 1;
    }

    final rawDownloadUrl = json['downloadUrl'];
    if (rawDownloadUrl is! String) {
      throw const FormatException('Missing or invalid downloadUrl');
    }
    final downloadUrl = rawDownloadUrl.trim();
    if (!isValidUpdateUrl(downloadUrl)) {
      throw const FormatException(
        'Invalid or untrusted downloadUrl (HTTPS GitHub host required)',
      );
    }

    final rawSha256 = json['sha256'];
    if (rawSha256 is! String) {
      throw const FormatException('Missing or invalid sha256');
    }
    final sha256 = rawSha256.trim().toUpperCase();
    if (!_sha256Regex.hasMatch(sha256)) {
      throw const FormatException('Invalid SHA-256 checksum format in manifest');
    }

    final rawFileSize = json['fileSize'];
    if (rawFileSize is! int ||
        rawFileSize <= 0 ||
        rawFileSize > maxApkSizeBytes) {
      throw const FormatException('Invalid or missing fileSize');
    }
    final fileSize = rawFileSize;

    final rawReleaseDate = json['releaseDate'];
    if (rawReleaseDate is! String) {
      throw const FormatException('Missing or invalid releaseDate');
    }
    final releaseDate = rawReleaseDate.trim();
    final releaseDateMatch = _releaseDateRegex.firstMatch(releaseDate);
    if (releaseDateMatch == null) {
      throw const FormatException(
        'Invalid releaseDate format (expected YYYY-MM-DD)',
      );
    }
    final releaseYear = int.parse(releaseDateMatch.group(1)!);
    final releaseMonth = int.parse(releaseDateMatch.group(2)!);
    final releaseDay = int.parse(releaseDateMatch.group(3)!);
    final releaseDateUtc = DateTime.utc(releaseYear, releaseMonth, releaseDay);
    if (releaseDateUtc.year != releaseYear ||
        releaseDateUtc.month != releaseMonth ||
        releaseDateUtc.day != releaseDay) {
      throw const FormatException('Invalid calendar date in releaseDate');
    }

    DateTime? expiresAt;
    final rawExpiresAt = json['expiresAt'];
    if (rawExpiresAt != null) {
      if (rawExpiresAt is! String) {
        throw const FormatException('Invalid expiresAt type');
      }
      final trimmedExpiresAt = rawExpiresAt.trim();
      final expiresMatch = _expiresAtRegex.firstMatch(trimmedExpiresAt);
      if (expiresMatch == null) {
        throw const FormatException(
          'Invalid expiresAt format (expected UTC ISO-8601 Z)',
        );
      }
      final expYear = int.parse(expiresMatch.group(1)!);
      final expMonth = int.parse(expiresMatch.group(2)!);
      final expDay = int.parse(expiresMatch.group(3)!);
      final expHour = int.parse(expiresMatch.group(4)!);
      final expMinute = int.parse(expiresMatch.group(5)!);
      final expSecond = int.parse(expiresMatch.group(6)!);
      final parsedExpiresAt = DateTime.parse(trimmedExpiresAt).toUtc();
      if (parsedExpiresAt.year != expYear ||
          parsedExpiresAt.month != expMonth ||
          parsedExpiresAt.day != expDay ||
          parsedExpiresAt.hour != expHour ||
          parsedExpiresAt.minute != expMinute ||
          parsedExpiresAt.second != expSecond) {
        throw const FormatException('Invalid calendar date/time in expiresAt');
      }
      if (parsedExpiresAt.isBefore(releaseDateUtc)) {
        throw const FormatException('expiresAt cannot be before releaseDate');
      }
      if (parsedExpiresAt.difference(releaseDateUtc) > maxManifestValidity) {
        throw const FormatException(
          'expiresAt exceeds maximum allowed validity of $maxManifestValidityDays days from releaseDate',
        );
      }
      expiresAt = parsedExpiresAt;
    }

    final List<String> changelog;
    if (json.containsKey('changelog')) {
      final rawChangelog = json['changelog'];
      if (rawChangelog is! List) {
        throw const FormatException('Invalid changelog: expected a List');
      }
      if (rawChangelog.length > 50) {
        throw const FormatException(
          'Invalid changelog: exceeds maximum 50 items',
        );
      }
      changelog = <String>[];
      for (final entry in rawChangelog) {
        if (entry is! String) {
          throw const FormatException(
            'Invalid changelog item: expected String',
          );
        }
        final trimmedEntry = entry.trim();
        if (trimmedEntry.isEmpty ||
            trimmedEntry.length > 500 ||
            _controlCharsRegex.hasMatch(trimmedEntry)) {
          throw const FormatException('Invalid changelog item content');
        }
        changelog.add(trimmedEntry);
      }
    } else {
      changelog = const <String>[];
    }

    String? signatureAlgorithm;
    final rawAlgorithm = json['signatureAlgorithm'];
    if (rawAlgorithm != null) {
      if (rawAlgorithm is! String) {
        throw const FormatException('Invalid signatureAlgorithm');
      }
      final normalizedAlgorithm = rawAlgorithm.trim().toLowerCase();
      if (normalizedAlgorithm != 'ed25519') {
        throw const FormatException('Unsupported signatureAlgorithm');
      }
      signatureAlgorithm = 'ed25519';
    }

    String? signingKeyId;
    final rawKeyId = json.containsKey('signingKeyId')
        ? json['signingKeyId']
        : json['keyId'];
    if (rawKeyId != null) {
      if (rawKeyId is! String) {
        throw const FormatException('Invalid signingKeyId');
      }
      final trimmedKeyId = rawKeyId.trim();
      if (!_keyIdRegex.hasMatch(trimmedKeyId)) {
        throw const FormatException('Invalid signingKeyId format');
      }
      signingKeyId = trimmedKeyId;
    }

    String? manifestSignature;
    final rawSig = json.containsKey('manifestSignature')
        ? json['manifestSignature']
        : json['signature'];
    if (rawSig != null) {
      if (rawSig is! String) {
        throw const FormatException('Invalid manifestSignature');
      }
      final trimmedSig = rawSig.trim();
      if (trimmedSig.isEmpty) {
        throw const FormatException('Empty manifestSignature');
      }
      manifestSignature = trimmedSig;
    }

    return UpdateManifest(
      schemaVersion: schemaVersion,
      versionCode: versionCode,
      versionName: versionName,
      minimumSupportedVersionCode: minSupported,
      downloadUrl: downloadUrl,
      sha256: sha256,
      fileSize: fileSize,
      releaseDate: releaseDate,
      expiresAt: expiresAt,
      changelog: changelog,
      signatureAlgorithm: signatureAlgorithm,
      signingKeyId: signingKeyId,
      manifestSignature: manifestSignature,
    );
  }

  static String _formatCanonicalUtc(DateTime dt) {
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

  Map<String, dynamic> toUnsignedJson() => {
        'schemaVersion': schemaVersion,
        'versionCode': versionCode,
        'versionName': versionName,
        'minimumSupportedVersionCode': minimumSupportedVersionCode,
        'downloadUrl': downloadUrl,
        'sha256': sha256,
        'fileSize': fileSize,
        'releaseDate': releaseDate,
        if (expiresAt != null) 'expiresAt': _formatCanonicalUtc(expiresAt!),
        'changelog': changelog,
      };

  Map<String, dynamic> toJson() => {
        ...toUnsignedJson(),
        if (signatureAlgorithm != null)
          'signatureAlgorithm': signatureAlgorithm,
        if (signingKeyId != null) 'signingKeyId': signingKeyId,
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
