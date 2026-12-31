import 'dart:collection';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'spotify_track_matcher.dart';
import 'spotify_transfer_models.dart';

/// Result of FIFO `carry_over` diffing between saved sync entries and freshly
/// fetched Spotify playlist tracks.
class SpotifySyncDiff {
  const SpotifySyncDiff({
    required this.carriedOverEntries,
    required this.newTracks,
  });

  /// Previously seen entries that remain in the playlist (preserving their
  /// prior `addedVideoId` / status so manual user edits are respected).
  final List<SpotifySyncedTrackEntry> carriedOverEntries;

  /// Genuinely new tracks added to the Spotify playlist since the last sync.
  final List<SpotifyTrack> newTracks;
}

/// Persists `Keep synced` Spotify playlist link records in `SharedPreferences`
/// under key `'spotify_synced_playlists_v1'` (zero database schema changes).
class SpotifySyncStore {
  const SpotifySyncStore({
    this.prefsKey = storageKey,
  });

  static const String storageKey = 'spotify_synced_playlists_v1';

  final String prefsKey;

  Future<List<SpotifySyncedPlaylist>> loadAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefsKey);
    if (raw == null || raw.isEmpty) return const [];

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) return const [];
      final records = <SpotifySyncedPlaylist>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final record = SpotifySyncedPlaylist.fromJson(item);
        if (record.localPlaylistId.isNotEmpty &&
            record.spotifyPlaylistId.isNotEmpty) {
          records.add(record);
        }
      }
      return List<SpotifySyncedPlaylist>.unmodifiable(records);
    } catch (_) {
      return const [];
    }
  }

  Future<SpotifySyncedPlaylist?> getByLocalPlaylistId(
    String localPlaylistId,
  ) async {
    final all = await loadAll();
    for (final record in all) {
      if (record.localPlaylistId == localPlaylistId) return record;
    }
    return null;
  }

  Future<void> upsert(SpotifySyncedPlaylist record) async {
    final existing = List<SpotifySyncedPlaylist>.from(await loadAll());
    final idx = existing.indexWhere(
      (r) => r.localPlaylistId == record.localPlaylistId,
    );
    if (idx >= 0) {
      existing[idx] = record;
    } else {
      existing.insert(0, record);
    }
    await _saveAll(existing);
  }

  Future<void> removeByLocalPlaylistId(String localPlaylistId) async {
    final existing = List<SpotifySyncedPlaylist>.from(await loadAll());
    existing.removeWhere((r) => r.localPlaylistId == localPlaylistId);
    await _saveAll(existing);
  }

  Future<void> _saveAll(List<SpotifySyncedPlaylist> records) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      records.map((r) => r.toJson()).toList(growable: false),
    );
    await prefs.setString(prefsKey, encoded);
  }

  /// FIFO `carry_over` diffing:
  /// Matches freshly fetched [currentTracks] against [previousEntries] by
  /// `spotifyId` first, then by normalized `title|artists|durationSec`.
  /// Uses FIFO queues per key so duplicate copies of the same track are tracked
  /// individually without false positives.
  static SpotifySyncDiff diffNewTracks({
    required List<SpotifySyncedTrackEntry> previousEntries,
    required List<SpotifyTrack> currentTracks,
  }) {
    final byId = <String, Queue<SpotifySyncedTrackEntry>>{};
    final byLabel = <String, Queue<SpotifySyncedTrackEntry>>{};

    for (final entry in previousEntries) {
      final id = entry.spotifyId.trim();
      if (id.isNotEmpty) {
        byId.putIfAbsent(id, Queue<SpotifySyncedTrackEntry>.new).add(entry);
      }
      final label = _labelKey(
        title: entry.title,
        artists: entry.artists,
        durationSeconds: entry.durationSeconds,
      );
      byLabel
          .putIfAbsent(label, Queue<SpotifySyncedTrackEntry>.new)
          .add(entry);
    }

    final consumed = Set<SpotifySyncedTrackEntry>.identity();
    final carried = <SpotifySyncedTrackEntry>[];
    final newTracks = <SpotifyTrack>[];

    SpotifySyncedTrackEntry? popUnconsumed(
      Queue<SpotifySyncedTrackEntry>? queue,
    ) {
      if (queue == null) return null;
      while (queue.isNotEmpty) {
        final candidate = queue.removeFirst();
        if (consumed.add(candidate)) {
          return candidate;
        }
      }
      return null;
    }

    for (final track in currentTracks) {
      SpotifySyncedTrackEntry? matched;
      final id = track.spotifyId.trim();
      if (id.isNotEmpty) {
        matched = popUnconsumed(byId[id]);
      }
      if (matched == null) {
        final label = _labelKey(
          title: track.title,
          artists: track.artists,
          durationSeconds: track.durationSeconds,
        );
        matched = popUnconsumed(byLabel[label]);
      }

      if (matched != null) {
        carried.add(matched);
      } else {
        newTracks.add(track);
      }
    }

    return SpotifySyncDiff(
      carriedOverEntries: List<SpotifySyncedTrackEntry>.unmodifiable(carried),
      newTracks: List<SpotifyTrack>.unmodifiable(newTracks),
    );
  }

  static String _labelKey({
    required String title,
    required List<String> artists,
    required int durationSeconds,
  }) {
    final normTitle = SpotifyTrackMatcher.normalize(title);
    final normArtists = artists
        .map(SpotifyTrackMatcher.normalize)
        .where((a) => a.isNotEmpty)
        .join(',');
    return '$normTitle|$normArtists|$durationSeconds';
  }
}
