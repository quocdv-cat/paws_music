import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/update/ota_manifest_verifier.dart';
import 'package:paws_music/core/services/update/update_models.dart';

final RegExp _keyIdPattern = RegExp(r'^[a-zA-Z0-9._-]{3,64}$');

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.contains('--help') || args.contains('-h')) {
    _printUsage();
    exit(0);
  }

  final command = args.first;
  final rest = args.sublist(1);

  try {
    final parsed = _parseOptions(rest);
    switch (command) {
      case 'generate-key':
        await _handleGenerateKey(parsed);
      case 'sign':
        await _handleSign(parsed);
      case 'verify':
        await _handleVerify(parsed);
      default:
        stderr.writeln('Unknown command: $command');
        _printUsage();
        exitCode = 64;
    }
  } on _CliUsageException catch (e) {
    stderr.writeln('Error: ${e.message}');
    _printUsage();
    exitCode = 64;
  } catch (e) {
    stderr.writeln('Error: $e');
    exitCode = 1;
  }
}

class _CliUsageException implements Exception {
  const _CliUsageException(this.message);
  final String message;
}

void _printUsage() {
  stdout.writeln('''
Paws Music OTA Manifest Ed25519 Signing Tool (offline)

Usage:
  dart run tool/sign_ota_manifest.dart <command> [options]

Commands:
  generate-key   Generate an Ed25519 signing key pair outside the repository.
    --out-dir <dir>        Directory outside the git repository for the private seed
    --key-id <id>          Key identifier (3-64 chars: a-zA-Z0-9._-)

  sign           Sign an OTA manifest JSON file with a private Ed25519 seed.
    --manifest <path>      Path to input manifest.json
    --private-key <path>   Path to .ed25519.key file containing Base64 32-byte seed
    --key-id <id>          Key identifier matching the signing key
    [--expires-at <utc>]   Optional UTC expiry timestamp (YYYY-MM-DDTHH:MM:SSZ, max 90 days; defaults to +90d from releaseDate)
    [--out <path>]         Optional output path (defaults to overwriting --manifest)

  verify         Verify a signed OTA manifest JSON file against a public key.
    --manifest <path>      Path to signed manifest.json
    --public-key <base64>  Base64-encoded 32-byte Ed25519 public key
    --key-id <id>          Expected signing key identifier
''');
}

Map<String, String> _parseOptions(List<String> args) {
  final options = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--')) {
      throw _CliUsageException('Unexpected positional argument: $arg');
    }
    final eqIdx = arg.indexOf('=');
    if (eqIdx != -1) {
      final key = arg.substring(2, eqIdx);
      final value = arg.substring(eqIdx + 1);
      options[key] = value;
      continue;
    }
    final key = arg.substring(2);
    if (i + 1 >= args.length) {
      throw _CliUsageException('Missing value for --$key');
    }
    options[key] = args[++i];
  }
  return options;
}

String _requireOption(Map<String, String> options, String name) {
  final value = options[name]?.trim();
  if (value == null || value.isEmpty) {
    throw _CliUsageException('Missing required option --$name');
  }
  return value;
}

void _validateKeyId(String keyId) {
  if (!_keyIdPattern.hasMatch(keyId)) {
    throw const _CliUsageException(
      'Invalid --key-id: must match ^[a-zA-Z0-9._-]{3,64}\$',
    );
  }
}

/// Resolves [targetPath] to a canonical path even if the leaf directory does
/// not exist yet, by resolving symlinks on the deepest existing ancestor.
String _canonicalizeTargetPath(String targetPath) {
  final absolute = p.normalize(p.absolute(targetPath));
  var cursor = Directory(absolute);
  final trailingSegments = <String>[];

  while (!cursor.existsSync()) {
    final parent = cursor.parent;
    if (parent.path == cursor.path) {
      break;
    }
    trailingSegments.insert(0, p.basename(cursor.path));
    cursor = parent;
  }

  final resolvedBase =
      cursor.existsSync() ? cursor.resolveSymbolicLinksSync() : cursor.path;
  return p.normalize(p.joinAll(<String>[resolvedBase, ...trailingSegments]));
}

String _normalizeCaseForComparison(String path) {
  return Platform.isWindows ? path.toLowerCase() : path;
}

bool _isSameOrInside(String parentDir, String candidateDir) {
  final normParent = _normalizeCaseForComparison(p.normalize(parentDir));
  final normCandidate = _normalizeCaseForComparison(p.normalize(candidateDir));
  return normParent == normCandidate || p.isWithin(normParent, normCandidate);
}

void _assertOutsideRepository(String outDirPath) {
  final canonicalOutDir = _canonicalizeTargetPath(outDirPath);

  // Check if any ancestor of the target directory contains a .git entry.
  var dir = Directory(canonicalOutDir);
  while (true) {
    final gitEntry = FileSystemEntity.typeSync(p.join(dir.path, '.git'));
    if (gitEntry != FileSystemEntityType.notFound) {
      throw StateError(
        'Refusing to write private key inside git repository ($canonicalOutDir is inside ${dir.path}).',
      );
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      break;
    }
    dir = parent;
  }

  // Also check against the current workspace / script repository root.
  final rootsToCheck = <String>{
    _canonicalizeTargetPath(Directory.current.path),
    _canonicalizeTargetPath(p.dirname(p.dirname(Platform.script.toFilePath()))),
  };

  for (final startRoot in rootsToCheck) {
    var probe = Directory(startRoot);
    while (true) {
      final hasGit =
          FileSystemEntity.typeSync(p.join(probe.path, '.git')) !=
              FileSystemEntityType.notFound;
      final hasPubspec =
          File(p.join(probe.path, 'pubspec.yaml')).existsSync();
      if (hasGit || hasPubspec) {
        if (_isSameOrInside(probe.path, canonicalOutDir)) {
          throw StateError(
            'Refusing to write private key inside repository root ${probe.path}.',
          );
        }
      }
      final parent = probe.parent;
      if (parent.path == probe.path) {
        break;
      }
      probe = parent;
    }
  }
}

Future<void> _handleGenerateKey(Map<String, String> options) async {
  final outDirPath = _requireOption(options, 'out-dir');
  final keyId = _requireOption(options, 'key-id');
  _validateKeyId(keyId);

  _assertOutsideRepository(outDirPath);

  final outDir = Directory(_canonicalizeTargetPath(outDirPath));
  if (!outDir.existsSync()) {
    outDir.createSync(recursive: true);
  }

  final keyFile = File(p.join(outDir.path, '$keyId.ed25519.key'));
  if (keyFile.existsSync()) {
    throw StateError('Private key file already exists: ${keyFile.path}');
  }

  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPair();
  final seed = await keyPair.extractPrivateKeyBytes();
  final publicKey = await keyPair.extractPublicKey();

  if (seed.length != 32) {
    throw StateError('Unexpected Ed25519 seed length: ${seed.length}');
  }
  if (publicKey.bytes.length != 32) {
    throw StateError(
      'Unexpected Ed25519 public key length: ${publicKey.bytes.length}',
    );
  }

  await keyFile.writeAsString('${base64Encode(seed)}\n');
  final publicKeyB64 = base64Encode(publicKey.bytes);

  stdout.writeln('Generated Ed25519 key pair.');
  stdout.writeln('Private seed written to: ${keyFile.path}');
  stdout.writeln('Public key (Base64): $publicKeyB64');
  stdout.writeln('');
  stdout.writeln('OtaSigningPublicKey snippet:');
  stdout.writeln('''OtaSigningPublicKey(
  keyId: '$keyId',
  publicKeyBase64: '$publicKeyB64',
)''');
}

Future<void> _handleSign(Map<String, String> options) async {
  final manifestPath = _requireOption(options, 'manifest');
  final privateKeyPath = _requireOption(options, 'private-key');
  final keyId = _requireOption(options, 'key-id');
  final expiresAt = options['expires-at']?.trim();
  final outPath = options['out']?.trim();
  _validateKeyId(keyId);

  final manifestFile = File(manifestPath);
  if (!manifestFile.existsSync()) {
    throw StateError('Manifest file not found: $manifestPath');
  }

  final privateKeyFile = File(privateKeyPath);
  if (!privateKeyFile.existsSync()) {
    throw StateError('Private key file not found: $privateKeyPath');
  }

  final rawSeed = await privateKeyFile.readAsString();
  final seedB64 = rawSeed.replaceAll(RegExp(r'[\s\u0000\uFEFF]+'), '');
  final List<int> seedBytes;
  try {
    seedBytes = base64Decode(seedB64);
  } on FormatException {
    throw FormatException(
      'Private key file is not valid Base64 (length=${seedB64.length}).',
    );
  }
  if (seedBytes.length != 32) {
    throw FormatException(
      'Private key must decode to a 32-byte Ed25519 seed (got ${seedBytes.length} bytes).',
    );
  }

  final decoded = jsonDecode(await manifestFile.readAsString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Manifest JSON root must be an object.');
  }

  final workingJson = Map<String, dynamic>.from(decoded)
    ..remove('keyId')
    ..remove('signature')
    ..remove('manifestSignature')
    ..['signingKeyId'] = keyId
    ..['signatureAlgorithm'] = 'ed25519';

  if (expiresAt != null && expiresAt.isNotEmpty) {
    workingJson['expiresAt'] = expiresAt;
  } else if (workingJson['expiresAt'] == null) {
    final rawReleaseDate = workingJson['releaseDate']?.toString().trim() ?? '';
    final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(rawReleaseDate);
    if (match != null) {
      final releaseUtc = DateTime.utc(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
      workingJson['expiresAt'] = OtaCanonicalPayload.formatCanonicalUtc(
        releaseUtc.add(UpdateManifest.maxManifestValidity),
      );
    }
  }

  final unsignedManifest = UpdateManifest.fromJson(workingJson);
  final payloadBytes = OtaCanonicalPayload.encode(unsignedManifest);

  final algorithm = Ed25519();
  final keyPair = await algorithm.newKeyPairFromSeed(seedBytes);
  final publicKey = await keyPair.extractPublicKey();
  final signature = await algorithm.sign(payloadBytes, keyPair: keyPair);
  final signatureB64 = base64Encode(signature.bytes);

  final signedJson = Map<String, dynamic>.from(unsignedManifest.toJson())
    ..['signatureAlgorithm'] = 'ed25519'
    ..['signingKeyId'] = keyId
    ..['manifestSignature'] = signatureB64;

  final signedManifest = UpdateManifest.fromJson(signedJson);
  final verifier = Ed25519ManifestVerifier(
    requireExpiresAt: true,
    keyRing: OtaKeyRing(
      keys: <OtaSigningPublicKey>[
        OtaSigningPublicKey(
          keyId: keyId,
          publicKeyBase64: base64Encode(publicKey.bytes),
        ),
      ],
    ),
  );
  final selfCheck =
      await verifier.verifyManifest(signedManifest, rawJson: signedJson);
  if (!selfCheck.isValid) {
    throw StateError(
      'Self-verification failed (${selfCheck.errorCode}): ${selfCheck.failureReason}',
    );
  }

  final targetFile = File(
    (outPath != null && outPath.isNotEmpty) ? outPath : manifestPath,
  );
  if (!targetFile.parent.existsSync()) {
    targetFile.parent.createSync(recursive: true);
  }
  const encoder = JsonEncoder.withIndent('  ');
  await targetFile.writeAsString('${encoder.convert(signedJson)}\n');

  stdout.writeln(
    'Signed manifest written to ${targetFile.path} (keyId=$keyId, versionCode=${signedManifest.versionCode}).',
  );
}

Future<void> _handleVerify(Map<String, String> options) async {
  final manifestPath = _requireOption(options, 'manifest');
  final publicKeyB64 = _requireOption(options, 'public-key');
  final keyId = _requireOption(options, 'key-id');
  _validateKeyId(keyId);

  final manifestFile = File(manifestPath);
  if (!manifestFile.existsSync()) {
    throw StateError('Manifest file not found: $manifestPath');
  }

  final decoded = jsonDecode(await manifestFile.readAsString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Manifest JSON root must be an object.');
  }

  final manifest = UpdateManifest.fromJson(decoded);
  final verifier = Ed25519ManifestVerifier(
    keyRing: OtaKeyRing(
      keys: <OtaSigningPublicKey>[
        OtaSigningPublicKey(
          keyId: keyId,
          publicKeyBase64: publicKeyB64,
        ),
      ],
    ),
  );

  final result = await verifier.verifyManifest(manifest, rawJson: decoded);
  if (!result.isValid) {
    stderr.writeln(
      'Verification FAILED [${result.errorCode}]: ${result.failureReason}',
    );
    exitCode = 1;
    return;
  }

  stdout.writeln(
    'Verification PASSED (keyId=$keyId, versionCode=${manifest.versionCode}, versionName=${manifest.versionName}).',
  );
}
