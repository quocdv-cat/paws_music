import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// ReplayGain normalization mode.
enum ReplayGainMode {
  off,
  track,
  album,
}

/// Parsed ReplayGain metadata extracted from audio tags.
@immutable
class ReplayGainData {
  const ReplayGainData({
    this.trackGainDb,
    this.albumGainDb,
    this.trackPeak,
    this.albumPeak,
  });

  static const ReplayGainData empty = ReplayGainData();

  final double? trackGainDb;
  final double? albumGainDb;
  final double? trackPeak;
  final double? albumPeak;

  bool get hasData =>
      trackGainDb != null ||
      albumGainDb != null ||
      trackPeak != null ||
      albumPeak != null;

  /// Returns the preferred gain in dB for [mode], falling back to the alternate
  /// tag if only track or album gain is present.
  double? selectGainDb(ReplayGainMode mode) {
    switch (mode) {
      case ReplayGainMode.off:
        return null;
      case ReplayGainMode.track:
        return trackGainDb ?? albumGainDb;
      case ReplayGainMode.album:
        return albumGainDb ?? trackGainDb;
    }
  }

  /// Returns the preferred peak amplitude for [mode], if available.
  double? selectPeak(ReplayGainMode mode) {
    switch (mode) {
      case ReplayGainMode.off:
        return null;
      case ReplayGainMode.track:
        return trackPeak ?? albumPeak;
      case ReplayGainMode.album:
        return albumPeak ?? trackPeak;
    }
  }

  @override
  bool operator ==(Object other) {
    return other is ReplayGainData &&
        other.trackGainDb == trackGainDb &&
        other.albumGainDb == albumGainDb &&
        other.trackPeak == trackPeak &&
        other.albumPeak == albumPeak;
  }

  @override
  int get hashCode =>
      Object.hash(trackGainDb, albumGainDb, trackPeak, albumPeak);

  @override
  String toString() {
    return 'ReplayGainData(trackGainDb: $trackGainDb, albumGainDb: $albumGainDb, '
        'trackPeak: $trackPeak, albumPeak: $albumPeak)';
  }
}

/// Safe, non-blocking ReplayGain tag parser and dB-to-linear gain calculator.
///
/// Supports:
/// - ID3v2 (`TXXX` / `TXX` frames for `REPLAYGAIN_*` and `R128_*`)
/// - FLAC (`VORBIS_COMMENT` metadata blocks)
/// - OGG Vorbis / Opus (`\x03vorbis` and `OpusTags` comment packets)
/// - M4A / MP4 (`moov/udta/meta/ilst/----` freeform atoms)
class ReplayGainParser {
  const ReplayGainParser._();

  static const double minGainDb = -15.0;
  static const double maxGainDb = 6.0;

  static const int _maxId3ReadBytes = 2 * 1024 * 1024;
  static const int _maxVorbisBlockBytes = 1024 * 1024;
  static const int _maxOggReadBytes = 256 * 1024;
  static const int _maxMp4ContainerBytes = 2 * 1024 * 1024;

  static final RegExp _gainDbPattern = RegExp(
    r'^\s*([+-]?\d+(?:\.\d+)?)\s*(?:d[bB])?\s*$',
  );

  /// Parses a ReplayGain dB string such as `"-6.45 dB"`, `"+2.1dB"`, or `"-3.0"`.
  static double? parseGainDb(String? raw) {
    if (raw == null) return null;
    final match = _gainDbPattern.firstMatch(raw);
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!);
    if (value == null || !value.isFinite) return null;
    return value;
  }

  /// Parses an R128 gain value (Q7.8 fixed-point relative to -23 LUFS, shifted
  /// by +5.0 dB to align with the -18 LUFS ReplayGain target, or explicit dB).
  static double? parseR128GainDb(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.toLowerCase().contains('db') || trimmed.contains('.')) {
      return parseGainDb(trimmed);
    }
    final q78 = int.tryParse(trimmed);
    if (q78 == null) return null;
    final value = (q78 / 256.0) + 5.0;
    return value.isFinite ? value : null;
  }

  /// Parses a peak amplitude value such as `"0.988123"`.
  static double? parsePeak(String? raw) {
    if (raw == null) return null;
    final value = double.tryParse(raw.trim());
    if (value == null || !value.isFinite || value <= 0.0 || value > 10.0) {
      return null;
    }
    return value;
  }

  /// Converts YouTube's `audioConfig.loudnessDb` (dB above -14 LUFS target)
  /// into a safely clamped ReplayGain dB adjustment.
  static double gainFromYouTubeLoudnessDb(
    double loudnessDb, {
    double minDb = minGainDb,
    double maxDb = maxGainDb,
  }) {
    if (!loudnessDb.isFinite) return 0.0;
    return clampGainDb(-loudnessDb, minDb: minDb, maxDb: maxDb);
  }

  /// Clamps a gain adjustment in dB to `[minDb, maxDb]`.
  static double clampGainDb(
    double gainDb, {
    double minDb = minGainDb,
    double maxDb = maxGainDb,
  }) {
    if (!gainDb.isFinite) return 0.0;
    final lo = math.min(minDb, maxDb);
    final hi = math.max(minDb, maxDb);
    return gainDb.clamp(lo, hi).toDouble();
  }

  /// Converts a dB gain (+ optional peak anti-clipping) into a linear volume
  /// multiplier. Negative dB produces `< 1.0`; positive dB produces `> 1.0`.
  static double dbToLinearMultiplier(
    double gainDb, {
    double? peak,
    double minDb = minGainDb,
    double maxDb = maxGainDb,
    bool preventClipping = true,
  }) {
    final clampedDb = clampGainDb(gainDb, minDb: minDb, maxDb: maxDb);
    var linear = math.pow(10.0, clampedDb / 20.0).toDouble();
    if (preventClipping && peak != null && peak.isFinite && peak > 0.0) {
      final maxNoClip = 1.0 / peak;
      if (linear > maxNoClip) {
        linear = maxNoClip;
      }
    }
    if (!linear.isFinite) return 1.0;
    return linear.clamp(0.05, 2.0).toDouble();
  }

  /// Combines user volume `[0..1]`, ReplayGain linear multiplier, crossfade
  /// envelope `[0..1]`, sleep fade envelope `[0..1]`, and ducking multiplier
  /// into a safe player volume `[0..1]`.
  static double combineWithVolumeAndEnvelope({
    required double userVolume,
    required double replayGainMultiplier,
    double crossfadeEnvelope = 1.0,
    double sleepFadeEnvelope = 1.0,
    double duckMultiplier = 1.0,
  }) {
    final safeUser = userVolume.isFinite ? userVolume.clamp(0.0, 1.0) : 1.0;
    final safeRg = replayGainMultiplier.isFinite
        ? replayGainMultiplier.clamp(0.05, 2.0)
        : 1.0;
    final safeCrossfade =
        crossfadeEnvelope.isFinite ? crossfadeEnvelope.clamp(0.0, 1.0) : 1.0;
    final safeSleep =
        sleepFadeEnvelope.isFinite ? sleepFadeEnvelope.clamp(0.0, 1.0) : 1.0;
    final safeDuck =
        duckMultiplier.isFinite ? duckMultiplier.clamp(0.0, 1.0) : 1.0;
    final combined =
        safeUser * safeRg * safeCrossfade * safeSleep * safeDuck;
    if (!combined.isFinite) return safeUser;
    return combined.clamp(0.0, 1.0).toDouble();
  }

  @visibleForTesting
  static Future<Uint8List?> Function(String uri)? contentHeaderReaderForTest;

  static const MethodChannel _mediaScannerChannel =
      MethodChannel('com.example.paws_music/media_scanner');

  /// Inspects a local audio file's metadata headers asynchronously without
  /// reading full audio frames or blocking the UI thread.
  static Future<ReplayGainData> parseFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('ytm://') ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      return ReplayGainData.empty;
    }

    if (trimmed.startsWith('content://')) {
      try {
        final slice = contentHeaderReaderForTest != null
            ? await contentHeaderReaderForTest!(trimmed)
            : await _mediaScannerChannel.invokeMethod<Uint8List>(
                'readContentHeader',
                <String, dynamic>{'uri': trimmed, 'maxBytes': 524288},
              );
        if (slice == null || slice.length < 12) return ReplayGainData.empty;
        return await _runIsolateParse(slice);
      } catch (_) {
        return ReplayGainData.empty;
      }
    }

    final file = File(trimmed);
    if (!await file.exists()) {
      return ReplayGainData.empty;
    }

    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.read);
      final fileLen = await raf.length();
      if (fileLen < 12) return ReplayGainData.empty;

      final header = await raf.read(12);
      if (header.length < 12) return ReplayGainData.empty;

      // 1. ID3v2
      if (header[0] == 0x49 && header[1] == 0x44 && header[2] == 0x33) {
        final tagSize = _readSynchsafeInt(header, 6);
        final totalBytes = math.min(fileLen, 10 + tagSize);
        if (totalBytes <= 10 || totalBytes > _maxId3ReadBytes + 10) {
          final bounded = math.min(totalBytes, _maxId3ReadBytes + 10);
          if (bounded <= 10) return ReplayGainData.empty;
          await raf.setPosition(0);
          final slice = await raf.read(bounded);
          return await _runIsolateParse(slice);
        }
        await raf.setPosition(0);
        final slice = await raf.read(totalBytes);
        return await _runIsolateParse(slice);
      }

      // 2. FLAC
      if (header[0] == 0x66 &&
          header[1] == 0x4C &&
          header[2] == 0x61 &&
          header[3] == 0x43) {
        return await _readFlacMetadata(raf, fileLen);
      }

      // 3. OGG (Vorbis / Opus)
      if (header[0] == 0x4F &&
          header[1] == 0x67 &&
          header[2] == 0x67 &&
          header[3] == 0x53) {
        final readLen = math.min(fileLen, _maxOggReadBytes);
        await raf.setPosition(0);
        final slice = await raf.read(readLen);
        return await _runIsolateParse(slice);
      }

      // 4. MP4 / M4A (`ftyp` at offset 4)
      if (header[4] == 0x66 &&
          header[5] == 0x74 &&
          header[6] == 0x79 &&
          header[7] == 0x70) {
        return await _readMp4Metadata(raf, fileLen);
      }

      return ReplayGainData.empty;
    } catch (_) {
      return ReplayGainData.empty;
    } finally {
      try {
        await raf?.close();
      } catch (_) {}
    }
  }

  static Future<ReplayGainData> _runIsolateParse(Uint8List bytes) {
    if (bytes.length < 4096) {
      return Future.value(parseBytes(bytes));
    }
    return Isolate.run(() => parseBytes(bytes));
  }

  static Future<ReplayGainData> _readFlacMetadata(
    RandomAccessFile raf,
    int fileLen,
  ) async {
    var offset = 4;
    var blocksVisited = 0;
    while (offset + 4 <= fileLen && blocksVisited < 64) {
      blocksVisited++;
      await raf.setPosition(offset);
      final blockHdr = await raf.read(4);
      if (blockHdr.length < 4) break;
      final isLast = (blockHdr[0] & 0x80) != 0;
      final blockType = blockHdr[0] & 0x7F;
      final blockLen =
          (blockHdr[1] << 16) | (blockHdr[2] << 8) | blockHdr[3];
      final dataStart = offset + 4;
      if (dataStart + blockLen > fileLen) break;

      if (blockType == 4 && blockLen > 0 && blockLen <= _maxVorbisBlockBytes) {
        final blockBytes = await raf.read(blockLen);
        final acc = _ReplayGainAccumulator();
        _parseVorbisComments(blockBytes, 0, blockBytes.length, acc);
        return acc.build();
      }

      offset = dataStart + blockLen;
      if (isLast) break;
    }
    return ReplayGainData.empty;
  }

  static Future<ReplayGainData> _readMp4Metadata(
    RandomAccessFile raf,
    int fileLen,
  ) async {
    final ilstSlice = await _findMp4IlstSlice(raf, 0, fileLen, 0);
    if (ilstSlice == null) return ReplayGainData.empty;
    final acc = _ReplayGainAccumulator();
    _parseMp4Ilst(ilstSlice, 0, ilstSlice.length, acc);
    return acc.build();
  }

  static Future<Uint8List?> _findMp4IlstSlice(
    RandomAccessFile raf,
    int start,
    int end,
    int depth,
  ) async {
    if (depth > 8) return null;
    var offset = start;
    var boxesVisited = 0;
    while (offset + 8 <= end && boxesVisited < 128) {
      boxesVisited++;
      await raf.setPosition(offset);
      final hdr = await raf.read(16);
      if (hdr.length < 8) break;
      var size = _readUint32BE(hdr, 0);
      final type = String.fromCharCodes(hdr.sublist(4, 8));
      var headerSize = 8;
      if (size == 1) {
        if (hdr.length < 16) break;
        size = _readUint64BE(hdr, 8);
        headerSize = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < headerSize || offset + size > end) break;

      final payloadStart = offset + headerSize;
      final payloadEnd = offset + size;

      if (type == 'ilst') {
        final len = payloadEnd - payloadStart;
        if (len <= 0 || len > _maxMp4ContainerBytes) return null;
        await raf.setPosition(payloadStart);
        return await raf.read(len);
      }

      if (type == 'moov' || type == 'udta') {
        final found = await _findMp4IlstSlice(
          raf,
          payloadStart,
          payloadEnd,
          depth + 1,
        );
        if (found != null) return found;
      } else if (type == 'meta') {
        // ISO BMFF `meta` box is a FullBox with 4-byte version/flags before children.
        final childStart =
            payloadStart + 4 <= payloadEnd ? payloadStart + 4 : payloadStart;
        final found = await _findMp4IlstSlice(
          raf,
          childStart,
          payloadEnd,
          depth + 1,
        );
        if (found != null) return found;
      }

      offset = payloadEnd;
    }
    return null;
  }

  /// Synchronously parses ReplayGain tags from an in-memory audio header buffer.
  static ReplayGainData parseBytes(Uint8List bytes) {
    if (bytes.length < 12) return ReplayGainData.empty;

    // ID3v2
    if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) {
      return _parseId3v2(bytes);
    }

    // FLAC
    if (bytes[0] == 0x66 &&
        bytes[1] == 0x4C &&
        bytes[2] == 0x61 &&
        bytes[3] == 0x43) {
      return _parseFlac(bytes);
    }

    // OGG
    if (bytes[0] == 0x4F &&
        bytes[1] == 0x67 &&
        bytes[2] == 0x67 &&
        bytes[3] == 0x53) {
      return _parseOgg(bytes);
    }

    // MP4 / M4A
    if (bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return _parseMp4(bytes);
    }

    return ReplayGainData.empty;
  }

  static ReplayGainData _parseId3v2(Uint8List bytes) {
    if (bytes.length < 10) return ReplayGainData.empty;
    final major = bytes[3];
    final flags = bytes[5];
    final tagSize = _readSynchsafeInt(bytes, 6);
    final end = math.min(bytes.length, 10 + tagSize);
    var offset = 10;

    if ((flags & 0x40) != 0 && offset + 4 <= end) {
      if (major == 4) {
        final extSize = _readSynchsafeInt(bytes, offset);
        if (extSize >= 6 && offset + extSize <= end) {
          offset += extSize;
        }
      } else if (major == 3) {
        final extSize = _readUint32BE(bytes, offset);
        if (offset + 4 + extSize <= end) {
          offset += 4 + extSize;
        }
      }
    }

    final acc = _ReplayGainAccumulator();

    if (major == 2) {
      while (offset + 6 <= end) {
        if (bytes[offset] == 0) break;
        final frameId = latin1.decode(bytes.sublist(offset, offset + 3));
        final frameSize = (bytes[offset + 3] << 16) |
            (bytes[offset + 4] << 8) |
            bytes[offset + 5];
        if (frameSize <= 0 || offset + 6 + frameSize > end) break;
        if (frameId == 'TXX') {
          _parseTxxxPayload(
            bytes.sublist(offset + 6, offset + 6 + frameSize),
            acc,
          );
        }
        offset += 6 + frameSize;
      }
      return acc.build();
    }

    if (major == 3 || major == 4) {
      while (offset + 10 <= end) {
        if (bytes[offset] == 0) break;
        final frameId = latin1.decode(bytes.sublist(offset, offset + 4));
        final frameSize = major == 4
            ? _readSynchsafeInt(bytes, offset + 4)
            : _readUint32BE(bytes, offset + 4);
        if (frameSize <= 0 || offset + 10 + frameSize > end) break;
        if (frameId == 'TXXX') {
          _parseTxxxPayload(
            bytes.sublist(offset + 10, offset + 10 + frameSize),
            acc,
          );
        }
        offset += 10 + frameSize;
      }
    }

    return acc.build();
  }

  static void _parseTxxxPayload(
    Uint8List payload,
    _ReplayGainAccumulator acc,
  ) {
    if (payload.length < 2) return;
    final encoding = payload[0];
    final body = payload.sublist(1);

    String description = '';
    String value = '';

    if (encoding == 0 || encoding == 3) {
      final zeroIdx = body.indexOf(0);
      if (zeroIdx < 0) return;
      final descBytes = body.sublist(0, zeroIdx);
      final valBytes = _trimTrailingZeros(body.sublist(zeroIdx + 1));
      if (encoding == 3) {
        description = utf8.decode(descBytes, allowMalformed: true);
        value = utf8.decode(valBytes, allowMalformed: true);
      } else {
        description = latin1.decode(descBytes, allowInvalid: true);
        value = latin1.decode(valBytes, allowInvalid: true);
      }
    } else if (encoding == 1 || encoding == 2) {
      var splitIdx = -1;
      for (var i = 0; i + 1 < body.length; i += 2) {
        if (body[i] == 0 && body[i + 1] == 0) {
          splitIdx = i;
          break;
        }
      }
      if (splitIdx < 0) return;
      final descBytes = body.sublist(0, splitIdx);
      final valBytes = body.sublist(splitIdx + 2);
      description = _decodeUtf16(descBytes, bigEndianDefault: encoding == 2);
      value = _decodeUtf16(valBytes, bigEndianDefault: encoding == 2);
    } else {
      return;
    }

    acc.applyTag(description, value);
  }

  static ReplayGainData _parseFlac(Uint8List bytes) {
    final acc = _ReplayGainAccumulator();
    var offset = 4;
    while (offset + 4 <= bytes.length) {
      final hdr = bytes[offset];
      final isLast = (hdr & 0x80) != 0;
      final blockType = hdr & 0x7F;
      final blockLen = (bytes[offset + 1] << 16) |
          (bytes[offset + 2] << 8) |
          bytes[offset + 3];
      final dataStart = offset + 4;
      final dataEnd = dataStart + blockLen;
      if (dataEnd > bytes.length) break;

      if (blockType == 4) {
        _parseVorbisComments(bytes, dataStart, dataEnd, acc);
        break;
      }
      offset = dataEnd;
      if (isLast) break;
    }
    return acc.build();
  }

  static ReplayGainData _parseOgg(Uint8List bytes) {
    final acc = _ReplayGainAccumulator();
    final packet = BytesBuilder(copy: false);
    var offset = 0;
    var pages = 0;

    while (offset + 27 <= bytes.length && pages < 24) {
      pages++;
      if (bytes[offset] != 0x4F ||
          bytes[offset + 1] != 0x67 ||
          bytes[offset + 2] != 0x67 ||
          bytes[offset + 3] != 0x53) {
        break;
      }
      final segCount = bytes[offset + 26];
      final segStart = offset + 27;
      var bodyStart = segStart + segCount;
      if (bodyStart > bytes.length) break;

      var bodyOffset = bodyStart;
      for (var i = 0; i < segCount; i++) {
        final segLen = bytes[segStart + i];
        if (bodyOffset + segLen > bytes.length) {
          return acc.build();
        }
        packet.add(bytes.sublist(bodyOffset, bodyOffset + segLen));
        bodyOffset += segLen;
        if (segLen < 255) {
          final pkt = packet.takeBytes();
          if (_tryParseOggCommentPacket(pkt, acc)) {
            return acc.build();
          }
        }
      }
      offset = bodyOffset;
    }

    if (packet.isNotEmpty) {
      _tryParseOggCommentPacket(packet.takeBytes(), acc);
    }
    return acc.build();
  }

  static bool _tryParseOggCommentPacket(
    Uint8List pkt,
    _ReplayGainAccumulator acc,
  ) {
    // Vorbis comment header: 0x03 + "vorbis"
    if (pkt.length > 7 &&
        pkt[0] == 0x03 &&
        pkt[1] == 0x76 &&
        pkt[2] == 0x6F &&
        pkt[3] == 0x72 &&
        pkt[4] == 0x62 &&
        pkt[5] == 0x69 &&
        pkt[6] == 0x73) {
      _parseVorbisComments(pkt, 7, pkt.length, acc);
      return true;
    }
    // Opus comment header: "OpusTags"
    if (pkt.length > 8 &&
        pkt[0] == 0x4F &&
        pkt[1] == 0x70 &&
        pkt[2] == 0x75 &&
        pkt[3] == 0x73 &&
        pkt[4] == 0x54 &&
        pkt[5] == 0x61 &&
        pkt[6] == 0x67 &&
        pkt[7] == 0x73) {
      _parseVorbisComments(pkt, 8, pkt.length, acc);
      return true;
    }
    return false;
  }

  static void _parseVorbisComments(
    Uint8List bytes,
    int start,
    int end,
    _ReplayGainAccumulator acc,
  ) {
    var offset = start;
    if (offset + 4 > end) return;
    final vendorLen = _readUint32LE(bytes, offset);
    offset += 4;
    if (vendorLen < 0 || offset + vendorLen + 4 > end) return;
    offset += vendorLen;

    final commentCount = _readUint32LE(bytes, offset);
    offset += 4;
    if (commentCount < 0) return;

    final safeCount = math.min(commentCount, 512);
    for (var i = 0; i < safeCount; i++) {
      if (offset + 4 > end) break;
      final len = _readUint32LE(bytes, offset);
      offset += 4;
      if (len < 0 || offset + len > end) break;
      final entry = utf8.decode(
        bytes.sublist(offset, offset + len),
        allowMalformed: true,
      );
      offset += len;
      final eq = entry.indexOf('=');
      if (eq > 0) {
        acc.applyTag(entry.substring(0, eq), entry.substring(eq + 1));
      }
    }
  }

  static ReplayGainData _parseMp4(Uint8List bytes) {
    final acc = _ReplayGainAccumulator();
    _walkMp4Container(bytes, 0, bytes.length, acc, 0);
    return acc.build();
  }

  static void _walkMp4Container(
    Uint8List bytes,
    int start,
    int end,
    _ReplayGainAccumulator acc,
    int depth,
  ) {
    if (depth > 8) return;
    var offset = start;
    while (offset + 8 <= end) {
      var size = _readUint32BE(bytes, offset);
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      var headerSize = 8;
      if (size == 1) {
        if (offset + 16 > end) break;
        size = _readUint64BE(bytes, offset + 8);
        headerSize = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < headerSize || offset + size > end) break;

      final payloadStart = offset + headerSize;
      final payloadEnd = offset + size;

      if (type == 'ilst') {
        _parseMp4Ilst(bytes, payloadStart, payloadEnd, acc);
      } else if (type == 'moov' || type == 'udta') {
        _walkMp4Container(bytes, payloadStart, payloadEnd, acc, depth + 1);
      } else if (type == 'meta') {
        final childStart =
            payloadStart + 4 <= payloadEnd ? payloadStart + 4 : payloadStart;
        _walkMp4Container(bytes, childStart, payloadEnd, acc, depth + 1);
      }
      offset = payloadEnd;
    }
  }

  static void _parseMp4Ilst(
    Uint8List bytes,
    int start,
    int end,
    _ReplayGainAccumulator acc,
  ) {
    var offset = start;
    while (offset + 8 <= end) {
      var size = _readUint32BE(bytes, offset);
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      var headerSize = 8;
      if (size == 1) {
        if (offset + 16 > end) break;
        size = _readUint64BE(bytes, offset + 8);
        headerSize = 16;
      } else if (size == 0) {
        size = end - offset;
      }
      if (size < headerSize || offset + size > end) break;

      final payloadStart = offset + headerSize;
      final payloadEnd = offset + size;
      if (type == '----') {
        _parseMp4FreeformAtom(bytes, payloadStart, payloadEnd, acc);
      }
      offset = payloadEnd;
    }
  }

  static void _parseMp4FreeformAtom(
    Uint8List bytes,
    int start,
    int end,
    _ReplayGainAccumulator acc,
  ) {
    String? name;
    String? value;
    var offset = start;
    while (offset + 8 <= end) {
      final size = _readUint32BE(bytes, offset);
      final type = String.fromCharCodes(bytes.sublist(offset + 4, offset + 8));
      if (size < 8 || offset + size > end) break;
      final payloadStart = offset + 8;
      final payloadEnd = offset + size;

      if (type == 'name' && payloadStart + 4 <= payloadEnd) {
        name = utf8.decode(
          bytes.sublist(payloadStart + 4, payloadEnd),
          allowMalformed: true,
        );
      } else if (type == 'data' && payloadStart + 8 <= payloadEnd) {
        value = utf8.decode(
          bytes.sublist(payloadStart + 8, payloadEnd),
          allowMalformed: true,
        );
      }
      offset = payloadEnd;
    }

    if (name != null && value != null) {
      acc.applyTag(name, value);
    }
  }

  static Uint8List _trimTrailingZeros(Uint8List bytes) {
    var end = bytes.length;
    while (end > 0 && bytes[end - 1] == 0) {
      end--;
    }
    return bytes.sublist(0, end);
  }

  static String _decodeUtf16(
    Uint8List bytes, {
    required bool bigEndianDefault,
  }) {
    if (bytes.length < 2) return '';
    var start = 0;
    var bigEndian = bigEndianDefault;
    if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
      bigEndian = true;
      start = 2;
    } else if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
      bigEndian = false;
      start = 2;
    }
    final codeUnits = <int>[];
    for (var i = start; i + 1 < bytes.length; i += 2) {
      final unit = bigEndian
          ? (bytes[i] << 8) | bytes[i + 1]
          : bytes[i] | (bytes[i + 1] << 8);
      if (unit == 0) break;
      codeUnits.add(unit);
    }
    return String.fromCharCodes(codeUnits);
  }

  static int _readSynchsafeInt(Uint8List bytes, int offset) {
    return ((bytes[offset] & 0x7F) << 21) |
        ((bytes[offset + 1] & 0x7F) << 14) |
        ((bytes[offset + 2] & 0x7F) << 7) |
        (bytes[offset + 3] & 0x7F);
  }

  static int _readUint32BE(Uint8List bytes, int offset) {
    return (bytes[offset] << 24) |
        (bytes[offset + 1] << 16) |
        (bytes[offset + 2] << 8) |
        bytes[offset + 3];
  }

  static int _readUint64BE(Uint8List bytes, int offset) {
    final hi = _readUint32BE(bytes, offset);
    final lo = _readUint32BE(bytes, offset + 4);
    return (hi << 32) | lo;
  }

  static int _readUint32LE(Uint8List bytes, int offset) {
    return bytes[offset] |
        (bytes[offset + 1] << 8) |
        (bytes[offset + 2] << 16) |
        (bytes[offset + 3] << 24);
  }
}

class _ReplayGainAccumulator {
  double? trackGainDb;
  double? albumGainDb;
  double? trackPeak;
  double? albumPeak;

  void applyTag(String rawKey, String rawValue) {
    final key = rawKey.trim().toUpperCase();
    final value = rawValue.trim();
    if (key.isEmpty || value.isEmpty) return;

    switch (key) {
      case 'REPLAYGAIN_TRACK_GAIN':
        trackGainDb ??= ReplayGainParser.parseGainDb(value);
      case 'REPLAYGAIN_ALBUM_GAIN':
        albumGainDb ??= ReplayGainParser.parseGainDb(value);
      case 'REPLAYGAIN_TRACK_PEAK':
        trackPeak ??= ReplayGainParser.parsePeak(value);
      case 'REPLAYGAIN_ALBUM_PEAK':
        albumPeak ??= ReplayGainParser.parsePeak(value);
      case 'R128_TRACK_GAIN':
        trackGainDb ??= ReplayGainParser.parseR128GainDb(value);
      case 'R128_ALBUM_GAIN':
        albumGainDb ??= ReplayGainParser.parseR128GainDb(value);
    }
  }

  ReplayGainData build() {
    if (trackGainDb == null &&
        albumGainDb == null &&
        trackPeak == null &&
        albumPeak == null) {
      return ReplayGainData.empty;
    }
    return ReplayGainData(
      trackGainDb: trackGainDb,
      albumGainDb: albumGainDb,
      trackPeak: trackPeak,
      albumPeak: albumPeak,
    );
  }
}
