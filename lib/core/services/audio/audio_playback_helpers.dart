import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../../models/song.dart';
import '../diagnostics/crash_reporter.dart';
import 'audio_player_models.dart';
import 'replay_gain_parser.dart';

typedef QueueSongHydrator = Future<Map<String, Song>> Function(
  List<String> songIds,
);

/// Result of decoding a persisted queue payload (v1 inline list or v2 compact).
@immutable
class DecodedQueuePayload {
  const DecodedQueuePayload({
    required this.songs,
    required this.savedIndex,
  });

  final List<Song> songs;
  final int savedIndex;
}

/// Pure, side-effect-free audio playback domain helpers extracted from
/// [AudioPlayerService] for direct unit testability and clarity.
abstract final class AudioPlaybackHelpers {
  static final RegExp _sensitiveQueryParamPattern = RegExp(
    r'([?&](?:sig|lsig|ip|expire|token|sapisid|key|auth)=)[^&\s]+',
    caseSensitive: false,
  );

  /// Scrubs credentials, headers, and signed stream query parameters from
  /// arbitrary playback error messages before logging or UI display.
  static String sanitizeError(Object error) {
    final text = error.toString();
    final scrubbed = CrashReporter.scrubSensitiveData(text);
    return scrubbed.replaceAllMapped(
      _sensitiveQueryParamPattern,
      (m) => '${m.group(1)}[REDACTED]',
    );
  }

  /// Converts a negative DSP auto-headroom attenuation in dB to a clamped
  /// linear gain multiplier in `[0.1, 1.0]`.
  static double headroomDbToLinear(double headroomDb) {
    if (headroomDb >= 0.0 || !headroomDb.isFinite) return 1.0;
    return math.pow(10.0, headroomDb / 20.0).toDouble().clamp(0.1, 1.0);
  }

  /// Computes the final linear player volume in `[0.0, 1.0]` combining user
  /// volume, ReplayGain multiplier, EQ headroom attenuation, and fade/duck
  /// envelopes.
  static double computeEffectivePlayerVolume({
    required double baseVolume,
    required ReplayGainMode replayGainMode,
    required double replayGainMultiplier,
    required double dspHeadroomLinear,
    required double crossfadeEnvelope,
    required double sleepFadeEnvelope,
    required double duckEnvelope,
  }) {
    final rgMultiplier =
        replayGainMode == ReplayGainMode.off ? 1.0 : replayGainMultiplier;
    final rawCombined = baseVolume * rgMultiplier * dspHeadroomLinear;
    final envelope =
        (crossfadeEnvelope * sleepFadeEnvelope * duckEnvelope).clamp(0.0, 1.0);
    return (rawCombined * envelope).clamp(0.0, 1.0);
  }

  /// Computes positive excess gain in dB to hand off to Android's
  /// `LoudnessEnhancer` when ReplayGain requests amplification above `1.0`.
  static ({double targetGainDb, bool shouldBoost}) computeLoudnessEnhancerGain({
    required double baseVolume,
    required ReplayGainMode replayGainMode,
    required double replayGainMultiplier,
    required double dspHeadroomLinear,
    required double crossfadeEnvelope,
    required double sleepFadeEnvelope,
    required double duckEnvelope,
  }) {
    final rawCombined =
        baseVolume *
        (replayGainMode == ReplayGainMode.off ? 1.0 : replayGainMultiplier) *
        dspHeadroomLinear;
    final baseExcessDb = (replayGainMode != ReplayGainMode.off &&
            rawCombined > 1.005)
        ? (20.0 * math.log(rawCombined) / math.ln10)
            .clamp(0.0, ReplayGainParser.maxGainDb)
            .toDouble()
        : 0.0;
    final fadeFactor =
        (crossfadeEnvelope * sleepFadeEnvelope * duckEnvelope).clamp(0.0, 1.0);
    final effectiveExcessDb = (baseExcessDb * fadeFactor)
        .clamp(0.0, ReplayGainParser.maxGainDb)
        .toDouble();
    final shouldBoost = effectiveExcessDb > 0.05;
    return (
      targetGainDb: shouldBoost ? effectiveExcessDb : 0.0,
      shouldBoost: shouldBoost,
    );
  }

  /// Resolves the logical previous and next queue indices around [activeIndex],
  /// honoring shuffle order and `RepeatMode.all` wrap-around.
  static ({int? prevIndex, int? nextIndex}) resolveNeighborIndices({
    required int queueLength,
    required int activeIndex,
    required RepeatMode repeatMode,
    required ShuffleMode shuffleMode,
    required List<int> shuffledIndices,
  }) {
    if (queueLength <= 1) {
      return (prevIndex: null, nextIndex: null);
    }
    final isRepeatAll = repeatMode == RepeatMode.all;

    if (shuffleMode == ShuffleMode.on && shuffledIndices.isNotEmpty) {
      final pos = shuffledIndices.indexOf(activeIndex);
      if (pos != -1) {
        final prevIdx = pos > 0
            ? shuffledIndices[pos - 1]
            : (isRepeatAll ? shuffledIndices.last : null);
        final nextIdx = pos + 1 < shuffledIndices.length
            ? shuffledIndices[pos + 1]
            : (isRepeatAll ? shuffledIndices.first : null);
        return (
          prevIndex: prevIdx == activeIndex ? null : prevIdx,
          nextIndex: nextIdx == activeIndex ? null : nextIdx,
        );
      }
    }

    final prevIdx = activeIndex > 0
        ? activeIndex - 1
        : (isRepeatAll ? queueLength - 1 : null);
    final nextIdx = activeIndex + 1 < queueLength
        ? activeIndex + 1
        : (isRepeatAll ? 0 : null);
    return (
      prevIndex: prevIdx == activeIndex ? null : prevIdx,
      nextIndex: nextIdx == activeIndex ? null : nextIdx,
    );
  }

  /// Computes the window of queue indices to preload into ExoPlayer's
  /// `ConcatenatingAudioSource` for gapless local runs or 3-slot neighbor
  /// preloading.
  static ({List<int> windowQueueIndices, int activeSlot, bool isContiguousLocal})
  computeGaplessWindowPlan({
    required List<Song> queue,
    required int index,
    required RepeatMode repeatMode,
    required ShuffleMode shuffleMode,
    required List<int> shuffledIndices,
    required bool gaplessPlayback,
    required bool crossfadeEnabled,
    required bool Function(Song) isGaplessEligible,
    int maxWindowLength = 20,
  }) {
    final useShuffleOrder =
        shuffleMode == ShuffleMode.on && shuffledIndices.isNotEmpty;
    final order = useShuffleOrder
        ? shuffledIndices
        : List<int>.generate(queue.length, (i) => i);
    final orderPos = useShuffleOrder ? shuffledIndices.indexOf(index) : index;

    final canCheckContiguous =
        gaplessPlayback &&
        !crossfadeEnabled &&
        queue.length > 1 &&
        index >= 0 &&
        index < queue.length &&
        isGaplessEligible(queue[index]) &&
        orderPos >= 0 &&
        orderPos < order.length;

    var hasAdjacentIneligible = false;
    if (canCheckContiguous) {
      final hasPrevIneligible =
          orderPos > 0 && !isGaplessEligible(queue[order[orderPos - 1]]);
      final hasNextIneligible =
          orderPos + 1 < order.length &&
          !isGaplessEligible(queue[order[orderPos + 1]]);
      hasAdjacentIneligible = hasPrevIneligible || hasNextIneligible;
    }

    if (canCheckContiguous && !hasAdjacentIneligible) {
      var runStart = orderPos;
      while (runStart > 0 && isGaplessEligible(queue[order[runStart - 1]])) {
        runStart--;
      }
      var runEnd = orderPos;
      while (runEnd + 1 < order.length &&
          isGaplessEligible(queue[order[runEnd + 1]])) {
        runEnd++;
      }

      final runLength = runEnd - runStart + 1;
      int winStart;
      int winEnd;
      if (runLength <= maxWindowLength) {
        winStart = runStart;
        winEnd = runEnd;
      } else {
        winStart = orderPos - (maxWindowLength ~/ 2);
        winEnd = winStart + maxWindowLength - 1;
        if (winStart < runStart) {
          winStart = runStart;
          winEnd = winStart + maxWindowLength - 1;
        } else if (winEnd > runEnd) {
          winEnd = runEnd;
          winStart = winEnd - maxWindowLength + 1;
        }
      }

      final indices = <int>[];
      var activeSlot = 0;
      for (var k = winStart; k <= winEnd; k++) {
        if (k == orderPos) {
          activeSlot = indices.length;
        }
        indices.add(order[k]);
      }
      return (
        windowQueueIndices: indices,
        activeSlot: activeSlot,
        isContiguousLocal: true,
      );
    }

    final neighbors = resolveNeighborIndices(
      queueLength: queue.length,
      activeIndex: index,
      repeatMode: repeatMode,
      shuffleMode: shuffleMode,
      shuffledIndices: shuffledIndices,
    );
    final slotIndices = <int>[];
    if (neighbors.prevIndex != null &&
        neighbors.prevIndex! >= 0 &&
        neighbors.prevIndex! < queue.length) {
      slotIndices.add(neighbors.prevIndex!);
    }
    final activeSlot = slotIndices.length;
    slotIndices.add(index);
    if (neighbors.nextIndex != null &&
        neighbors.nextIndex! >= 0 &&
        neighbors.nextIndex! < queue.length) {
      slotIndices.add(neighbors.nextIndex!);
    }
    return (
      windowQueueIndices: slotIndices,
      activeSlot: activeSlot,
      isContiguousLocal: false,
    );
  }

  /// Resolves a direct/local [Song.filePath] into an appropriate [Uri].
  static Uri resolveLocalOrDirectUri(Song song) {
    if (song.filePath.startsWith('content://') ||
        song.filePath.startsWith('http://') ||
        song.filePath.startsWith('https://')) {
      return Uri.parse(song.filePath);
    }
    return Uri.file(song.filePath);
  }

  /// Encodes a playback queue into the compact v2 persistence JSON format,
  /// storing only `songIds` for library tracks and inlining transient tracks.
  static String encodeQueuePayload(
    List<Song> queue, {
    required bool Function(Song) requiresInlineEntry,
  }) {
    final songIds = queue.map((s) => s.id).toList(growable: false);
    final inlineSongs = <String, Map<String, dynamic>>{};
    for (final song in queue) {
      if (requiresInlineEntry(song)) {
        inlineSongs[song.id] = song.toJson();
      }
    }
    return jsonEncode(<String, dynamic>{
      'version': 2,
      'songIds': songIds,
      if (inlineSongs.isNotEmpty) 'inlineSongs': inlineSongs,
    });
  }

  /// Decodes either a legacy v1 JSON list or compact v2 JSON payload.
  /// Returns `null` if the payload is empty, invalid, or requires deferred
  /// hydration (`missingIds.isNotEmpty && hydrator == null`).
  static Future<DecodedQueuePayload?> decodeQueuePayload(
    String rawJson, {
    required int rawSavedIndex,
    QueueSongHydrator? hydrator,
  }) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is List<dynamic>) {
      final list = decoded
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
      return DecodedQueuePayload(songs: list, savedIndex: rawSavedIndex);
    }
    if (decoded is! Map<String, dynamic>) {
      return null;
    }

    final songIds = (decoded['songIds'] as List<dynamic>? ?? const [])
        .whereType<String>()
        .toList(growable: false);
    if (songIds.isEmpty) return null;

    final inlineMap = <String, Song>{};
    final rawInline = decoded['inlineSongs'];
    if (rawInline is Map<String, dynamic>) {
      for (final entry in rawInline.entries) {
        final value = entry.value;
        if (value is Map<String, dynamic>) {
          try {
            inlineMap[entry.key] = Song.fromJson(value);
          } catch (_) {}
        }
      }
    }

    final missingIds = songIds
        .where((id) => !inlineMap.containsKey(id))
        .toSet()
        .toList(growable: false);
    if (missingIds.isNotEmpty && hydrator == null) {
      // Defer compact v2 hydration until App._runStartupTasks wires
      // queueSongHydrator so cold launches never silently drop the queue.
      return null;
    }

    var hydratedMap = const <String, Song>{};
    if (missingIds.isNotEmpty && hydrator != null) {
      try {
        hydratedMap = await hydrator(missingIds);
      } catch (_) {}
    }

    final list = <Song>[];
    var mappedIdx = 0;
    for (var i = 0; i < songIds.length; i++) {
      final id = songIds[i];
      final song = inlineMap[id] ?? hydratedMap[id];
      if (song != null) {
        if (i <= rawSavedIndex) {
          mappedIdx = list.length;
        }
        list.add(song);
      }
    }
    return DecodedQueuePayload(songs: list, savedIndex: mappedIdx);
  }
}
