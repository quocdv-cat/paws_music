import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as dart_crypto;
import 'package:cryptography/cryptography.dart';

/// Cryptographic error raised while authenticating or decrypting a
/// Pawse Connect v1 frame or pairing URI.
class ConnectCryptoException implements Exception {
  const ConnectCryptoException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ConnectCryptoException($code): $message';
}

/// Derived deterministic Hub identity from `K_master` (Patch 1).
class DerivedHubKeys {
  const DerivedHubKeys({
    required this.hubId,
    required this.seed,
    required this.keyPair,
    required this.pkHubBytes,
    required this.pkHubB64,
  });

  final String hubId;
  final Uint8List seed;
  final SimpleKeyPair keyPair;
  final Uint8List pkHubBytes;
  final String pkHubB64;

  @override
  String toString() => 'DerivedHubKeys(hubId=$hubId, <redacted>)';
}

/// Parsed and cryptographically verified `pawse://connect?v=1&...` pairing URI.
class ConnectPairingUri {
  const ConnectPairingUri({
    required this.hubId,
    required this.kMaster,
    required this.relayOrigin,
    required this.e2eeEnabled,
    this.expiresAtSec,
  });

  final String hubId;
  final Uint8List kMaster;
  final String relayOrigin;
  final bool e2eeEnabled;
  final int? expiresAtSec;

  String encode() {
    final params = <String, String>{
      'v': '1',
      'hub': hubId,
      'secret': ConnectCrypto.base64UrlNoPadEncode(kMaster),
      'relay': relayOrigin,
      'enc': e2eeEnabled ? '1' : '0',
      if (expiresAtSec != null) 'exp': '$expiresAtSec',
    };
    return Uri(
      scheme: 'pawse',
      host: 'connect',
      queryParameters: params,
    ).toString();
  }

  /// Parses and cryptographically validates a `pawse://connect?v=1&...` URI,
  /// returning `null` on any validation failure without logging secrets.
  static Future<ConnectPairingUri?> tryParse(
    String? raw, {
    int? nowSec,
  }) async {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      return await ConnectCrypto.parsePairingUri(raw, nowSec: nowSec);
    } catch (_) {
      return null;
    }
  }

  /// Never leaks `kMaster` into logs or crash dumps.
  @override
  String toString() =>
      'ConnectPairingUri(hubId=$hubId, relay=$relayOrigin, enc=$e2eeEnabled)';
}

/// Result of sealing an envelope body with AES-256-GCM (or Base64URL JSON for
/// `enc == "none"`), HMAC-SHA256, and Ed25519 signature.
class SealedEnvelopeResult {
  const SealedEnvelopeResult({
    required this.canonicalAad,
    required this.signingInput,
    required this.enc,
    required this.iv,
    required this.body,
    required this.mac,
    required this.sig,
  });

  final String canonicalAad;
  final String signingInput;
  final String enc;
  final String? iv;
  final String body;
  final String mac;
  final String sig;
}

/// Pawse Connect v1 cryptographic primitives with byte-for-byte parity across
/// Dart (`package:cryptography`), Cloudflare Workers (`WebCrypto`), and Rust.
class ConnectCrypto {
  const ConnectCrypto._();

  static const int protocolVersion = 1;
  static const int keyBytes = 32;
  static const int ivBytes = 12;
  static const int gcmTagBytes = 16;
  static const int pairingSkewToleranceSec = 30;

  static const String hubSeedSalt = 'pawse-connect-v1-hub-seed';
  static const String hubSeedInfo = 'pawse-connect-v1/hub-ed25519-seed';
  static const String hubIdPrefix = 'pawse-hub-id-v1|';
  static const String mdnsHubHashPrefix = 'pawse-mdns-hub-v1|';
  static const String lanStreamHmacPrefix = 'LAN-STREAM|';
  static const String macKeyInfo = 'pawse-connect-v1/frame-hmac-sha256';
  static const String e2eeKeyInfoPrefix = 'pawse-connect-v1/payload-aes256gcm|';

  static final RegExp _base64UrlRe = RegExp(r'^[A-Za-z0-9_-]+$');
  static final RegExp _hubIdRe = RegExp(r'^[A-Za-z0-9_-]{22}$');
  static final RegExp _deviceIdRe = RegExp(r'^[A-Za-z0-9_-]{4,64}$');
  static final RegExp _controlCharsRe = RegExp(r'[\u0000-\u001F\u007F]');

  static final Ed25519 _ed25519 = Ed25519();
  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Hmac _hmacSha256 = Hmac.sha256();
  static final Hkdf _hkdfSha256 = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static bool isValidHubId(String? raw) =>
      raw != null && _hubIdRe.hasMatch(raw);

  static bool isValidDeviceId(String? raw) =>
      raw != null && _deviceIdRe.hasMatch(raw);

  /// Encodes [bytes] as unpadded URL-safe Base64 (RFC 4648 §5).
  static String base64UrlNoPadEncode(List<int> bytes) {
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  /// Decodes unpadded URL-safe Base64 strictly; returns `null` on invalid input.
  static Uint8List? base64UrlNoPadDecode(String? input) {
    if (input == null || input.isEmpty) return null;
    if (!_base64UrlRe.hasMatch(input)) return null;
    final rem = input.length % 4;
    if (rem == 1) return null;
    final padded = rem == 0 ? input : '$input${'=' * (4 - rem)}';
    try {
      return Uint8List.fromList(base64Url.decode(padded));
    } catch (_) {
      return null;
    }
  }

  /// Constant-time equality check over equal-length byte buffers.
  static bool constantTimeBytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= (a[i] ^ b[i]);
    }
    return diff == 0;
  }

  /// Generates [length] cryptographically secure random bytes.
  static Uint8List randomBytes(int length, {Random? random}) {
    final rng = random ?? Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  /// Generates a random 32-byte `K_master`.
  static Uint8List generateMasterSecret({Random? random}) =>
      randomBytes(keyBytes, random: random);

  /// Generates a new Ed25519 device seed (32 bytes) and keypair.
  static Future<({Uint8List seed, SimpleKeyPair keyPair, Uint8List pkBytes, String pkB64})>
      generateDeviceKeyPair({Random? random}) async {
    final seed = randomBytes(keyBytes, random: random);
    return deriveEd25519FromSeed(seed);
  }

  /// Reconstructs an Ed25519 keypair from a 32-byte [seed].
  static Future<({Uint8List seed, SimpleKeyPair keyPair, Uint8List pkBytes, String pkB64})>
      deriveEd25519FromSeed(Uint8List seed) async {
    if (seed.length != keyBytes) {
      throw const ConnectCryptoException(
        'INVALID_KEY',
        'Ed25519 seed must be 32 bytes',
      );
    }
    final kp = await _ed25519.newKeyPairFromSeed(seed);
    final pub = await kp.extractPublicKey();
    final pkBytes = Uint8List.fromList(pub.bytes);
    return (
      seed: Uint8List.fromList(seed),
      keyPair: kp,
      pkBytes: pkBytes,
      pkB64: base64UrlNoPadEncode(pkBytes),
    );
  }

  /// Patch 1: Self-certifying `hubId = base64url_no_pad(SHA-256("pawse-hub-id-v1|" || pkHub)[0..16])`.
  static String computeHubId(Uint8List pkHubBytes) {
    if (pkHubBytes.length != keyBytes) {
      throw const ConnectCryptoException(
        'INVALID_KEY',
        'pkHub must be 32 bytes',
      );
    }
    final prefix = utf8.encode(hubIdPrefix);
    final input = Uint8List(prefix.length + pkHubBytes.length)
      ..setAll(0, prefix)
      ..setAll(prefix.length, pkHubBytes);
    final digest = dart_crypto.sha256.convert(input).bytes;
    return base64UrlNoPadEncode(digest.sublist(0, 16));
  }

  /// Patch 1: Derives `(sk_hub, pk_hub)` and self-certifying `hubId` from `K_master`.
  static Future<DerivedHubKeys> deriveHubKeys(Uint8List kMaster) async {
    if (kMaster.length != keyBytes) {
      throw const ConnectCryptoException(
        'INVALID_KEY',
        'K_master must be 32 bytes',
      );
    }
    final seedSecret = await _hkdfSha256.deriveKey(
      secretKey: SecretKey(kMaster),
      nonce: utf8.encode(hubSeedSalt),
      info: utf8.encode(hubSeedInfo),
    );
    final seedBytes = Uint8List.fromList(await seedSecret.extractBytes());
    final derived = await deriveEd25519FromSeed(seedBytes);
    final hubId = computeHubId(derived.pkBytes);
    return DerivedHubKeys(
      hubId: hubId,
      seed: seedBytes,
      keyPair: derived.keyPair,
      pkHubBytes: derived.pkBytes,
      pkHubB64: derived.pkB64,
    );
  }

  /// Derives hub-scoped `K_mac` (32B) via HKDF-SHA256.
  static Future<Uint8List> deriveMacKey(Uint8List kMaster, String hubId) async {
    final key = await _hkdfSha256.deriveKey(
      secretKey: SecretKey(kMaster),
      nonce: utf8.encode(hubId),
      info: utf8.encode(macKeyInfo),
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// Phase 3: Privacy-preserving 11-char mDNS `hh` TXT hash derived from `hubId`.
  /// `hh = base64UrlNoPad(SHA-256("pawse-mdns-hub-v1|" || hubId)[0..8])`.
  static String computeMdnsHubHash(String hubId) {
    final digest =
        dart_crypto.sha256.convert(utf8.encode('$mdnsHubHashPrefix$hubId')).bytes;
    return base64UrlNoPadEncode(digest.sublist(0, 8));
  }

  /// Phase 3: Computes the single-session LAN Direct Stream HMAC token with
  /// exact Rust ↔ Dart parity:
  /// `base64UrlNoPad(HMAC-SHA256(K_mac, UTF8("LAN-STREAM|" + hubId + "|" + sessionNonce + "|" + trackId + "|" + expMs)))`.
  static Future<String> computeLanStreamHmacToken({
    required Uint8List kMac,
    required String hubId,
    required String sessionNonce,
    required String trackId,
    required int expMs,
  }) async {
    if (kMac.length != keyBytes) {
      throw const ConnectCryptoException(
        'INVALID_KEY',
        'K_mac must be 32 bytes',
      );
    }
    final payload = '$lanStreamHmacPrefix$hubId|$sessionNonce|$trackId|$expMs';
    final macObj = await _hmacSha256.calculateMac(
      utf8.encode(payload),
      secretKey: SecretKey(kMac),
    );
    return base64UrlNoPadEncode(macObj.bytes);
  }

  /// Phase 3: Constant-time verification of a LAN Direct Stream HMAC token.
  static Future<bool> verifyLanStreamHmacToken({
    required Uint8List kMac,
    required String hubId,
    required String sessionNonce,
    required String trackId,
    required int expMs,
    required String providedToken,
  }) async {
    if (kMac.length != keyBytes) return false;
    final providedBytes = base64UrlNoPadDecode(providedToken);
    if (providedBytes == null || providedBytes.length != 32) return false;
    final payload = '$lanStreamHmacPrefix$hubId|$sessionNonce|$trackId|$expMs';
    final expected = await _hmacSha256.calculateMac(
      utf8.encode(payload),
      secretKey: SecretKey(kMac),
    );
    return constantTimeBytesEqual(providedBytes, expected.bytes);
  }

  /// Patch 2: Derives per-sender `K_e2ee_dev` (32B) via HKDF-SHA256.
  static Future<Uint8List> deriveDeviceE2eeKey(
    Uint8List kMaster,
    String hubId,
    String fromDeviceId,
  ) async {
    final key = await _hkdfSha256.deriveKey(
      secretKey: SecretKey(kMaster),
      nonce: utf8.encode(hubId),
      info: utf8.encode('$e2eeKeyInfoPrefix$fromDeviceId'),
    );
    return Uint8List.fromList(await key.extractBytes());
  }

  /// Patch 3: Canonical AAD bound to `sessionId` to prevent false replay after reconnect/hibernation.
  static String buildCanonicalAad({
    required String sessionId,
    required String type,
    required String id,
    required String hubId,
    required String from,
    String? to,
    required int epoch,
    required int seq,
    required int ts,
    required String enc,
  }) {
    final target = (to != null && to.isNotEmpty) ? to : '*';
    return 'v1|$sessionId|$type|$id|$hubId|$from|$target|$epoch|$seq|$ts|$enc';
  }

  static String buildSigningInput({
    required String canonicalAad,
    String? iv,
    required String body,
  }) {
    return '$canonicalAad|${iv ?? ''}|$body';
  }

  static Future<String> signEd25519String(
    SimpleKeyPair keyPair,
    String message,
  ) async {
    final sig = await _ed25519.sign(utf8.encode(message), keyPair: keyPair);
    return base64UrlNoPadEncode(sig.bytes);
  }

  static Future<bool> verifyEd25519String(
    Uint8List publicKeyBytes,
    String message,
    String signatureB64,
  ) async {
    if (publicKeyBytes.length != keyBytes) return false;
    final sigBytes = base64UrlNoPadDecode(signatureB64);
    if (sigBytes == null || sigBytes.length != 64) return false;
    final pubKey = SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519);
    return _ed25519.verify(
      utf8.encode(message),
      signature: Signature(sigBytes, publicKey: pubKey),
    );
  }

  static Future<String> signCreateHubProof({
    required SimpleKeyPair hubKeyPair,
    required String hubId,
    required int ts,
  }) {
    return signEd25519String(hubKeyPair, 'CREATE|$hubId|$ts');
  }

  static Future<String> signDeviceCert({
    required SimpleKeyPair hubKeyPair,
    required String hubId,
    required String deviceId,
    required String pkDevB64,
    required int certIssuedAtMs,
  }) {
    return signEd25519String(
      hubKeyPair,
      'PAWSE-CERT-V1|$hubId|$deviceId|$pkDevB64|$certIssuedAtMs',
    );
  }

  static Future<({String hubProof, String sig})> signHello({
    required SimpleKeyPair hubKeyPair,
    required SimpleKeyPair deviceKeyPair,
    required String hubId,
    required String deviceId,
    required String nonce,
    required int ts,
  }) async {
    final payload = 'HELLO|$hubId|$deviceId|$nonce|$ts';
    final hubProof = await signEd25519String(hubKeyPair, payload);
    final sig = await signEd25519String(deviceKeyPair, payload);
    return (hubProof: hubProof, sig: sig);
  }

  static Future<String> signRevokeHub({
    required SimpleKeyPair hubKeyPair,
    required String hubId,
    required String msgId,
    required int ts,
  }) {
    return signEd25519String(hubKeyPair, 'REVOKE|$hubId|$msgId|$ts');
  }

  /// Seals [bodyPayload] into wire-ready `body`, optional `iv`, `mac`, and `sig`.
  static Future<SealedEnvelopeResult> sealEnvelope({
    required Uint8List kMaster,
    required SimpleKeyPair deviceKeyPair,
    required String sessionId,
    required String type,
    required String id,
    required String hubId,
    required String from,
    String? to,
    required int epoch,
    required int seq,
    required int ts,
    required bool e2eeEnabled,
    required Map<String, dynamic> bodyPayload,
    Uint8List? ivOverride,
  }) async {
    final enc = e2eeEnabled ? 'aes-256-gcm' : 'none';
    final canonicalAad = buildCanonicalAad(
      sessionId: sessionId,
      type: type,
      id: id,
      hubId: hubId,
      from: from,
      to: to,
      epoch: epoch,
      seq: seq,
      ts: ts,
      enc: enc,
    );
    final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(bodyPayload)));

    String? ivB64;
    String bodyB64;

    if (e2eeEnabled) {
      final iv = ivOverride ?? randomBytes(ivBytes);
      if (iv.length != ivBytes) {
        throw const ConnectCryptoException(
          'INVALID_IV',
          'AES-256-GCM IV must be 12 bytes',
        );
      }
      final kE2ee = await deriveDeviceE2eeKey(kMaster, hubId, from);
      final secretBox = await _aesGcm.encrypt(
        plaintext,
        secretKey: SecretKey(kE2ee),
        nonce: iv,
        aad: utf8.encode(canonicalAad),
      );
      final combined = Uint8List(
        secretBox.cipherText.length + secretBox.mac.bytes.length,
      )
        ..setAll(0, secretBox.cipherText)
        ..setAll(secretBox.cipherText.length, secretBox.mac.bytes);
      ivB64 = base64UrlNoPadEncode(iv);
      bodyB64 = base64UrlNoPadEncode(combined);
    } else {
      bodyB64 = base64UrlNoPadEncode(plaintext);
    }

    final signingInput = buildSigningInput(
      canonicalAad: canonicalAad,
      iv: ivB64,
      body: bodyB64,
    );
    final signingBytes = utf8.encode(signingInput);
    final kMac = await deriveMacKey(kMaster, hubId);
    final macObj = await _hmacSha256.calculateMac(
      signingBytes,
      secretKey: SecretKey(kMac),
    );
    final macB64 = base64UrlNoPadEncode(macObj.bytes);
    final sigB64 = await signEd25519String(deviceKeyPair, signingInput);

    return SealedEnvelopeResult(
      canonicalAad: canonicalAad,
      signingInput: signingInput,
      enc: enc,
      iv: ivB64,
      body: bodyB64,
      mac: macB64,
      sig: sigB64,
    );
  }

  /// Verifies HMAC-SHA256 (constant-time), optional sender Ed25519 `sig`, and
  /// decrypts/decodes the envelope body.
  static Future<Map<String, dynamic>> openEnvelope({
    required Uint8List kMaster,
    required String sessionId,
    required String type,
    required String id,
    required String hubId,
    required String from,
    String? to,
    required int epoch,
    required int seq,
    required int ts,
    required String enc,
    String? iv,
    required String body,
    required String mac,
    String? sig,
    Uint8List? senderPkDev,
  }) async {
    if (enc != 'aes-256-gcm' && enc != 'none') {
      throw ConnectCryptoException(
        'PROTOCOL_UNSUPPORTED',
        'Unsupported enc mode: $enc',
      );
    }
    final canonicalAad = buildCanonicalAad(
      sessionId: sessionId,
      type: type,
      id: id,
      hubId: hubId,
      from: from,
      to: to,
      epoch: epoch,
      seq: seq,
      ts: ts,
      enc: enc,
    );
    final signingInput = buildSigningInput(
      canonicalAad: canonicalAad,
      iv: iv,
      body: body,
    );
    final signingBytes = utf8.encode(signingInput);

    final providedMacBytes = base64UrlNoPadDecode(mac);
    if (providedMacBytes == null || providedMacBytes.length != 32) {
      throw const ConnectCryptoException('INVALID_MAC', 'Malformed MAC');
    }
    final kMac = await deriveMacKey(kMaster, hubId);
    final expectedMac = await _hmacSha256.calculateMac(
      signingBytes,
      secretKey: SecretKey(kMac),
    );
    if (!constantTimeBytesEqual(providedMacBytes, expectedMac.bytes)) {
      throw const ConnectCryptoException(
        'INVALID_MAC',
        'Frame HMAC-SHA256 verification failed',
      );
    }

    if (senderPkDev != null) {
      if (sig == null ||
          !await verifyEd25519String(senderPkDev, signingInput, sig)) {
        throw const ConnectCryptoException(
          'INVALID_SIGNATURE',
          'Frame Ed25519 signature verification failed',
        );
      }
    }

    List<int> plaintextBytes;
    if (enc == 'aes-256-gcm') {
      final ivRaw = base64UrlNoPadDecode(iv);
      final combined = base64UrlNoPadDecode(body);
      if (ivRaw == null ||
          ivRaw.length != ivBytes ||
          combined == null ||
          combined.length < gcmTagBytes) {
        throw const ConnectCryptoException(
          'DECRYPT_FAILED',
          'Malformed AES-256-GCM ciphertext or IV',
        );
      }
      final ctLen = combined.length - gcmTagBytes;
      final secretBox = SecretBox(
        combined.sublist(0, ctLen),
        nonce: ivRaw,
        mac: Mac(combined.sublist(ctLen)),
      );
      final kE2ee = await deriveDeviceE2eeKey(kMaster, hubId, from);
      try {
        plaintextBytes = await _aesGcm.decrypt(
          secretBox,
          secretKey: SecretKey(kE2ee),
          aad: utf8.encode(canonicalAad),
        );
      } catch (_) {
        throw const ConnectCryptoException(
          'DECRYPT_FAILED',
          'AES-256-GCM decryption/authentication failed',
        );
      }
    } else {
      final decoded = base64UrlNoPadDecode(body);
      if (decoded == null) {
        throw const ConnectCryptoException(
          'DECRYPT_FAILED',
          'Invalid base64url plaintext body',
        );
      }
      plaintextBytes = decoded;
    }

    final Object? jsonObj;
    try {
      jsonObj = jsonDecode(utf8.decode(plaintextBytes));
    } catch (_) {
      throw const ConnectCryptoException(
        'DECRYPT_FAILED',
        'Decoded envelope body is not valid JSON',
      );
    }
    if (jsonObj is! Map) {
      throw const ConnectCryptoException(
        'DECRYPT_FAILED',
        'Decoded envelope body must be a JSON object',
      );
    }
    return Map<String, dynamic>.from(jsonObj);
  }

  /// Validates and normalizes a Pawse Connect relay origin.
  /// Allows `https://` and `wss://` globally; `http://` and `ws://` ONLY for loopback hosts.
  static String? validateRelayOrigin(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty ||
        trimmed.length > 512 ||
        _controlCharsRe.hasMatch(trimmed)) {
      return null;
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return null;
    if (uri.userInfo.isNotEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    final hostLower = uri.host.toLowerCase();
    final isLoopback = hostLower == 'localhost' ||
        hostLower == '127.0.0.1' ||
        hostLower == '::1';
    if (scheme == 'https' || scheme == 'wss') {
      // Allowed on any host.
    } else if ((scheme == 'http' || scheme == 'ws') && isLoopback) {
      // Loopback dev/test allowed.
    } else {
      return null;
    }
    final cleanedPath = uri.path.replaceAll(RegExp(r'/+$'), '');
    return Uri(
      scheme: scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: cleanedPath.isEmpty ? null : cleanedPath,
    ).toString();
  }

  /// Parses and cryptographically verifies `pawse://connect?v=1&hub=...&secret=...&relay=...`.
  static Future<ConnectPairingUri> parsePairingUri(
    String raw, {
    int? nowSec,
  }) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _controlCharsRe.hasMatch(trimmed)) {
      throw const ConnectCryptoException(
        'INVALID_PAIRING_URI',
        'Pairing link is empty or contains control characters',
      );
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'pawse' ||
        uri.host.toLowerCase() != 'connect') {
      throw const ConnectCryptoException(
        'INVALID_PAIRING_URI',
        'Expected pawse://connect pairing URI',
      );
    }
    final qp = uri.queryParameters;
    if (qp['v'] != '$protocolVersion') {
      throw const ConnectCryptoException(
        'PROTOCOL_UNSUPPORTED',
        'Unsupported Pawse Connect URI version',
      );
    }
    final hubId = qp['hub'];
    if (!isValidHubId(hubId)) {
      throw const ConnectCryptoException(
        'INVALID_PAIRING_URI',
        'Invalid hubId in pairing URI',
      );
    }
    final secretBytes = base64UrlNoPadDecode(qp['secret']);
    if (secretBytes == null || secretBytes.length != keyBytes) {
      throw const ConnectCryptoException(
        'INVALID_PAIRING_URI',
        'Invalid 32-byte secret in pairing URI',
      );
    }
    final relay = validateRelayOrigin(qp['relay']);
    if (relay == null) {
      throw const ConnectCryptoException(
        'INVALID_PAIRING_URI',
        'Relay origin must use https:// or wss:// (http/ws allowed for loopback only) without userinfo',
      );
    }
    final encRaw = qp['enc'] ?? '1';
    if (encRaw != '0' && encRaw != '1') {
      throw const ConnectCryptoException(
        'INVALID_PAIRING_URI',
        'Invalid enc flag in pairing URI',
      );
    }
    int? expSec;
    if (qp.containsKey('exp') && qp['exp']!.isNotEmpty) {
      expSec = int.tryParse(qp['exp']!);
      if (expSec == null || expSec <= 0) {
        throw const ConnectCryptoException(
          'INVALID_PAIRING_URI',
          'Invalid exp timestamp in pairing URI',
        );
      }
      final currentSec =
          nowSec ?? (DateTime.now().millisecondsSinceEpoch ~/ 1000);
      if (currentSec > expSec + pairingSkewToleranceSec) {
        throw const ConnectCryptoException(
          'PAIRING_EXPIRED',
          'Pairing link has expired',
        );
      }
    }

    // Patch 1 verification: hubId must match derived pk_hub hash.
    final derived = await deriveHubKeys(secretBytes);
    if (derived.hubId != hubId) {
      throw const ConnectCryptoException(
        'HUB_ID_MISMATCH',
        'Pairing URI hubId does not match derived hub public key',
      );
    }

    return ConnectPairingUri(
      hubId: hubId!,
      kMaster: secretBytes,
      relayOrigin: relay,
      e2eeEnabled: encRaw == '1',
      expiresAtSec: expSec,
    );
  }
}
