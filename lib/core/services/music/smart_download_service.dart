import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/song.dart';
import '../youtube/youtube_music_service.dart';

@immutable
class SmartDownloadConfig {
  const SmartDownloadConfig({
    this.enabled = false,
    this.maxTracks = 25,
    this.maxQuotaMb = 512,
  });

  final bool enabled;
  final int maxTracks;
  final int maxQuotaMb;

  int get maxQuotaBytes => maxQuotaMb * 1024 * 1024;

  SmartDownloadConfig copyWith({
    bool? enabled,
    int? maxTracks,
    int? maxQuotaMb,
  }) {
    return SmartDownloadConfig(
      enabled: enabled ?? this.enabled,
      maxTracks: (maxTracks ?? this.maxTracks).clamp(5, 200),
      maxQuotaMb: (maxQuotaMb ?? this.maxQuotaMb).clamp(64, 4096),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SmartDownloadConfig &&
          runtimeType == other.runtimeType &&
          enabled == other.enabled &&
          maxTracks == other.maxTracks &&
          maxQuotaMb == other.maxQuotaMb;

  @override
  int get hashCode => Object.hash(enabled, maxTracks, maxQuotaMb);
}

@immutable
class SmartDownloadCandidate {
  const SmartDownloadCandidate({
    required this.song,
    required this.score,
  });

  final Song song;
  final double score;
}

@immutable
class SmartDownloadSyncResult {
  const SmartDownloadSyncResult({
    this.downloadedCount = 0,
    this.evictedCount = 0,
    this.skippedCount = 0,
    this.managedIds = const {},
  });

  final int downloadedCount;
  final int evictedCount;
  final int skippedCount;
  final Set<String> managedIds;
}

/// Pure scoring and eviction planner for Smart Auto-Downloads.
class SmartDownloadScorer {
  const SmartDownloadScorer._();

  static String? extractDownloadedVideoId(Song song) {
    if (song.id.startsWith('local_ytm_') && song.id.length > 10) {
      return song.id.substring(10);
    }
    final ytmId = YouTubeMusicService.extractVideoId(song.filePath);
    if (ytmId != null && ytmId.isNotEmpty) return ytmId;
    return null;
  }

  /// Scores a track using play count, favorite bonus, and recency decay.
  static double scoreTrack(Song song, {required DateTime now}) {
    final playScore = song.playCount * 2.5;
    final favoriteScore = song.isFavorite ? 6.0 : 0.0;
    double recencyScore = 0.0;
    if (song.lastPlayed != null) {
      final hours = now.difference(song.lastPlayed!).inHours;
      final days = math.max(0.0, hours / 24.0);
      recencyScore = 8.0 * math.exp(-days / 14.0);
    }
    return playScore + favoriteScore + recencyScore;
  }

  /// Selects top [maxTracks] YouTube tracks with positive engagement.
  static List<SmartDownloadCandidate> selectTopCandidates(
    Iterable<Song> songs, {
    required DateTime now,
    int maxTracks = 25,
  }) {
    if (maxTracks <= 0) return const [];

    final bestByVideoId = <String, SmartDownloadCandidate>{};
    for (final song in songs) {
      if (!YouTubeMusicService.isYouTubeSong(song)) continue;
      if (song.playCount <= 0 && !song.isFavorite) continue;
      final videoId = YouTubeMusicService.extractVideoId(song.filePath);
      if (videoId == null || videoId.isEmpty) continue;

      final candidate = SmartDownloadCandidate(
        song: song,
        score: scoreTrack(song, now: now),
      );
      final existing = bestByVideoId[videoId];
      if (existing == null || candidate.score > existing.score) {
        bestByVideoId[videoId] = candidate;
      }
    }

    final sorted = bestByVideoId.values.toList()
      ..sort((a, b) {
        final byScore = b.score.compareTo(a.score);
        if (byScore != 0) return byScore;
        final aPlayed = a.song.lastPlayed ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bPlayed = b.song.lastPlayed ?? DateTime.fromMillisecondsSinceEpoch(0);
        final byRecent = bPlayed.compareTo(aPlayed);
        if (byRecent != 0) return byRecent;
        return a.song.id.compareTo(b.song.id);
      });

    return sorted.length > maxTracks ? sorted.sublist(0, maxTracks) : sorted;
  }

  /// Determines which managed smart downloads should be evicted.
  /// Never returns manual (non-managed) downloads.
  static List<Song> selectEvictionCandidates({
    required List<Song> currentManagedDownloads,
    required Set<String> desiredVideoIds,
    required int maxQuotaBytes,
    int reserveBytes = 0,
  }) {
    final toEvict = <Song>[];
    final kept = <Song>[];

    for (final song in currentManagedDownloads) {
      final videoId = extractDownloadedVideoId(song);
      if (videoId == null || !desiredVideoIds.contains(videoId)) {
        toEvict.add(song);
      } else {
        kept.add(song);
      }
    }

    kept.sort((a, b) {
      final byPlays = a.playCount.compareTo(b.playCount);
      if (byPlays != 0) return byPlays;
      final aPlayed = a.lastPlayed ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bPlayed = b.lastPlayed ?? DateTime.fromMillisecondsSinceEpoch(0);
      final byDate = aPlayed.compareTo(bPlayed);
      if (byDate != 0) return byDate;
      return a.id.compareTo(b.id);
    });

    var remainingBytes = kept.fold<int>(
      0,
      (sum, s) => sum + (s.fileSize > 0 ? s.fileSize : 0),
    );
    while (kept.isNotEmpty && remainingBytes + reserveBytes > maxQuotaBytes) {
      final victim = kept.removeAt(0);
      remainingBytes -= victim.fileSize > 0 ? victim.fileSize : 0;
      toEvict.add(victim);
    }

    return toEvict;
  }
}

/// Manages automatic caching and safe quota eviction of frequently played
/// YouTube Music tracks without ever touching manually downloaded tracks.
class SmartDownloadService {
  SmartDownloadService({
    required this.loadAllSongs,
    required this.loadDownloadedSongs,
    required this.downloadTrack,
    required this.deleteDownloadedTrack,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const String keyEnabled = 'smart_dl_enabled';
  static const String keyMaxTracks = 'smart_dl_max_tracks';
  static const String keyMaxQuotaMb = 'smart_dl_quota_mb';
  static const String keyManagedIds = 'smart_dl_managed_ids';

  final Future<List<Song>> Function() loadAllSongs;
  final Future<List<Song>> Function() loadDownloadedSongs;
  final Future<Song> Function(Song song) downloadTrack;
  final Future<void> Function(Song song) deleteDownloadedTrack;
  final DateTime Function() _clock;

  bool _syncing = false;

  Future<Set<String>> getManagedIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = prefs.getStringList(keyManagedIds) ?? const <String>[];
      return list.toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> _saveManagedIds(Set<String> ids) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(keyManagedIds, ids.toList(growable: false));
    } catch (_) {}
  }

  Future<SmartDownloadSyncResult> syncNow({
    required SmartDownloadConfig config,
  }) async {
    if (_syncing) {
      return SmartDownloadSyncResult(managedIds: await getManagedIds());
    }
    final managedIds = await getManagedIds();
    if (!config.enabled) {
      return SmartDownloadSyncResult(managedIds: managedIds);
    }

    _syncing = true;
    var downloadedCount = 0;
    var evictedCount = 0;
    var skippedCount = 0;

    try {
      final now = _clock();
      final allSongs = await loadAllSongs();
      final downloadedSongs = await loadDownloadedSongs();

      final downloadedVideoIds = <String>{};
      final managedDownloaded = <Song>[];
      for (final s in downloadedSongs) {
        final vid = SmartDownloadScorer.extractDownloadedVideoId(s);
        if (vid != null) downloadedVideoIds.add(vid);
        if (managedIds.contains(s.id)) {
          managedDownloaded.add(s);
        }
      }

      final topCandidates = SmartDownloadScorer.selectTopCandidates(
        allSongs,
        now: now,
        maxTracks: config.maxTracks,
      );
      final desiredVideoIds = <String>{
        for (final c in topCandidates)
          if (YouTubeMusicService.extractVideoId(c.song.filePath) != null)
            YouTubeMusicService.extractVideoId(c.song.filePath)!,
      };

      final evictions = SmartDownloadScorer.selectEvictionCandidates(
        currentManagedDownloads: managedDownloaded,
        desiredVideoIds: desiredVideoIds,
        maxQuotaBytes: config.maxQuotaBytes,
      );

      for (final victim in evictions) {
        try {
          await deleteDownloadedTrack(victim);
          managedIds.remove(victim.id);
          final vid = SmartDownloadScorer.extractDownloadedVideoId(victim);
          if (vid != null) downloadedVideoIds.remove(vid);
          evictedCount++;
        } catch (_) {}
      }

      var currentManagedBytes = managedDownloaded
          .where((s) => managedIds.contains(s.id))
          .fold<int>(0, (sum, s) => sum + (s.fileSize > 0 ? s.fileSize : 0));

      for (final candidate in topCandidates) {
        final vid = YouTubeMusicService.extractVideoId(candidate.song.filePath);
        if (vid == null || downloadedVideoIds.contains(vid)) {
          skippedCount++;
          continue;
        }
        if (currentManagedBytes >= config.maxQuotaBytes) {
          skippedCount++;
          continue;
        }

        try {
          final saved = await downloadTrack(candidate.song);
          final savedSize = saved.fileSize > 0 ? saved.fileSize : 0;
          if (currentManagedBytes + savedSize > config.maxQuotaBytes &&
              downloadedCount > 0) {
            await deleteDownloadedTrack(saved);
            skippedCount++;
            continue;
          }
          managedIds.add(saved.id);
          downloadedVideoIds.add(vid);
          currentManagedBytes += savedSize;
          downloadedCount++;
        } catch (_) {
          skippedCount++;
        }
      }

      await _saveManagedIds(managedIds);
      return SmartDownloadSyncResult(
        downloadedCount: downloadedCount,
        evictedCount: evictedCount,
        skippedCount: skippedCount,
        managedIds: Set<String>.unmodifiable(managedIds),
      );
    } finally {
      _syncing = false;
    }
  }
}
