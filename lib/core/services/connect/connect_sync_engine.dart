import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/song.dart';
import '../database/app_database.dart';
import 'connect_sync_models.dart';

export 'connect_sync_models.dart';

class SyncStamp {
  const SyncStamp({required this.updatedAtMs, required this.originDeviceId});

  final int updatedAtMs;
  final String originDeviceId;
}

/// SharedPreferences-backed sync metadata (watermarks, favorite/playlist LWW
/// stamps, and 30-day playlist tombstones) — preserves `AppDatabase.schemaVersion = 4`.
class ConnectSyncMetadataStore {
  ConnectSyncMetadataStore();

  static const int tombstoneRetentionMs = 30 * 24 * 60 * 60 * 1000;
  static const String _keyWatermarks = 'pawse_connect_sync_v1_watermarks';
  static const String _keyFavMeta = 'pawse_connect_sync_v1_fav_meta';
  static const String _keyPlaylistMeta = 'pawse_connect_sync_v1_playlist_meta';
  static const String _keyPlaylistTombstones =
      'pawse_connect_sync_v1_playlist_tombstones';
  static const String _keyPositionMeta = 'pawse_connect_sync_v1_position_meta';

  Future<int> getPeerWatermarkMs(String hubId, String peerDeviceId) async {
    final map = await _readIntMap(_keyWatermarks);
    return map['$hubId|$peerDeviceId'] ?? 0;
  }

  Future<void> setPeerWatermarkMs(
    String hubId,
    String peerDeviceId,
    int watermarkMs,
  ) async {
    final map = await _readIntMap(_keyWatermarks);
    final key = '$hubId|$peerDeviceId';
    map[key] = math.max(map[key] ?? 0, watermarkMs);
    await _writeJsonMap(_keyWatermarks, map);
  }

  Future<Map<String, SyncStamp>> readFavoriteStamps() =>
      _readStampMap(_keyFavMeta);

  Future<void> saveFavoriteStamp(
    String songKey,
    int updatedAtMs,
    String originDeviceId,
  ) async {
    final map = await readFavoriteStamps();
    map[songKey] =
        SyncStamp(updatedAtMs: updatedAtMs, originDeviceId: originDeviceId);
    await _writeStampMap(_keyFavMeta, map);
  }

  Future<Map<String, SyncStamp>> readPlaylistStamps() =>
      _readStampMap(_keyPlaylistMeta);

  Future<void> savePlaylistStamp(
    String playlistId,
    int updatedAtMs,
    String originDeviceId,
  ) async {
    final map = await readPlaylistStamps();
    map[playlistId] =
        SyncStamp(updatedAtMs: updatedAtMs, originDeviceId: originDeviceId);
    await _writeStampMap(_keyPlaylistMeta, map);
  }

  Future<Map<String, SyncStamp>> readPlaylistTombstones({int? pruneNowMs}) async {
    final map = await _readStampMap(_keyPlaylistTombstones);
    if (pruneNowMs != null) {
      final before = map.length;
      map.removeWhere(
        (_, s) => pruneNowMs - s.updatedAtMs > tombstoneRetentionMs,
      );
      if (map.length != before) {
        await _writeStampMap(_keyPlaylistTombstones, map);
      }
    }
    return map;
  }

  Future<void> recordPlaylistTombstone(
    String playlistId,
    int deletedAtMs,
    String originDeviceId,
  ) async {
    final map = await readPlaylistTombstones();
    map[playlistId] =
        SyncStamp(updatedAtMs: deletedAtMs, originDeviceId: originDeviceId);
    await _writeStampMap(_keyPlaylistTombstones, map);
  }

  Future<void> removePlaylistTombstone(String playlistId) async {
    final map = await readPlaylistTombstones();
    if (map.remove(playlistId) != null) {
      await _writeStampMap(_keyPlaylistTombstones, map);
    }
  }

  Future<Map<String, int>> readPositionStamps() => _readIntMap(_keyPositionMeta);

  Future<void> savePositionStamp(String songId, int updatedAtMs) async {
    final map = await readPositionStamps();
    map[songId] = math.max(map[songId] ?? 0, updatedAtMs);
    await _writeJsonMap(_keyPositionMeta, map);
  }

  Future<Map<String, int>> _readIntMap(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return <String, int>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, int>{};
      return <String, int>{
        for (final e in decoded.entries)
          if (e.key is String && syncAsInt(e.value) != null)
            e.key as String: syncAsInt(e.value)!,
      };
    } catch (_) {
      return <String, int>{};
    }
  }

  Future<Map<String, SyncStamp>> _readStampMap(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return <String, SyncStamp>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, SyncStamp>{};
      final out = <String, SyncStamp>{};
      for (final e in decoded.entries) {
        if (e.key is String && e.value is Map) {
          final m = e.value as Map;
          final ts = syncAsInt(m['t']) ?? 0;
          final origin = m['d'] is String ? m['d'] as String : '';
          out[e.key as String] =
              SyncStamp(updatedAtMs: ts, originDeviceId: origin);
        }
      }
      return out;
    } catch (_) {
      return <String, SyncStamp>{};
    }
  }

  Future<void> _writeStampMap(String key, Map<String, SyncStamp> map) async {
    final encoded = <String, Map<String, dynamic>>{
      for (final e in map.entries)
        e.key: <String, dynamic>{
          't': e.value.updatedAtMs,
          'd': e.value.originDeviceId,
        },
    };
    await _writeJsonMap(key, encoded);
  }

  Future<void> _writeJsonMap(String key, Map<String, dynamic> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(map));
  }
}

class SyncApplyReport {
  const SyncApplyReport({
    this.favoritesUpdated = 0,
    this.playlistsUpserted = 0,
    this.playlistsDeleted = 0,
    this.playlistsTombstoneBlocked = 0,
    this.historyInserted = 0,
    this.positionsUpdated = 0,
    this.unmatchedLocalTracks = 0,
    this.newWatermarkMs = 0,
  });

  final int favoritesUpdated;
  final int playlistsUpserted;
  final int playlistsDeleted;
  final int playlistsTombstoneBlocked;
  final int historyInserted;
  final int positionsUpdated;
  final int unmatchedLocalTracks;
  final int newWatermarkMs;
}

/// Incremental E2EE Delta Sync engine compatible with SQLite v4 and Backup v3.
class ConnectSyncEngine {
  ConnectSyncEngine({
    required this.database,
    ConnectSyncMetadataStore? metadataStore,
    this.maxHistoryEntries = 500,
  }) : metadataStore = metadataStore ?? ConnectSyncMetadataStore();

  final AppDatabase database;
  final ConnectSyncMetadataStore metadataStore;
  final int maxHistoryEntries;

  int _applyDepth = 0;
  bool get isApplyingRemoteDelta => _applyDepth > 0;

  /// Deterministic LWW comparator with lexicographic `originDeviceId` tie-break.
  static bool isRemoteNewer({
    required int remoteUpdatedAtMs,
    required String remoteOriginDeviceId,
    required int localUpdatedAtMs,
    required String localOriginDeviceId,
  }) {
    if (remoteUpdatedAtMs != localUpdatedAtMs) {
      return remoteUpdatedAtMs > localUpdatedAtMs;
    }
    return remoteOriginDeviceId.compareTo(localOriginDeviceId) > 0;
  }

  /// Cross-device local track fallback matcher:
  /// `(trim_lower(fileName), trim_lower(title), trim_lower(artist), |durA - durB| <= 2000)`.
  static Song? matchLocalTrackFallback(
    SyncTrackRef ref,
    List<Song> localSongs,
  ) {
    if (!ref.isLocal) return null;
    final targetFile = (ref.fileName ?? '').trim().toLowerCase();
    final targetTitle = ref.title.trim().toLowerCase();
    final targetArtist = ref.artist.trim().toLowerCase();
    for (final song in localSongs) {
      if (song.filePath.startsWith('ytm://')) continue;
      final songFile =
          (syncSanitizeBasename(song.fileName) ?? '').trim().toLowerCase();
      if (songFile != targetFile) continue;
      if (song.title.trim().toLowerCase() != targetTitle) continue;
      if (song.artist.trim().toLowerCase() != targetArtist) continue;
      if ((song.duration - ref.durationMs).abs() <= 2000) {
        return song;
      }
    }
    return null;
  }

  static String favoriteMetaKey(Song song) {
    if (song.filePath.startsWith('ytm://')) {
      return 'ytm:${song.filePath.substring(6).trim()}';
    }
    return song.id;
  }

  /// Builds chunked outbound `SYNC_DELTA` frames since [sinceMs].
  Future<List<ConnectSyncDelta>> buildOutboundDeltas({
    required String syncId,
    required String localDeviceId,
    int sinceMs = 0,
    List<String> wantScopes = ConnectSyncRequest.defaultScopes,
    int maxChunkBytes = ConnectSyncChunker.defaultMaxChunkBytes,
    int? nowMs,
  }) async {
    final generatedAt = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final songs = (await database.select(database.musicSongs).get())
        .map(Song.fromDriftRow)
        .toList(growable: false);
    final songById = <String, Song>{for (final s in songs) s.id: s};

    final favStamps = await metadataStore.readFavoriteStamps();
    final plStamps = await metadataStore.readPlaylistStamps();
    final tombstones =
        await metadataStore.readPlaylistTombstones(pruneNowMs: generatedAt);
    final posStamps = await metadataStore.readPositionStamps();

    final favDeltas = <SyncFavoriteDelta>[];
    if (wantScopes.contains('favorites')) {
      for (final song in songs) {
        final key = favoriteMetaKey(song);
        final stamp = favStamps[key];
        final favUpdatedMs = stamp?.updatedAtMs ??
            (song.isFavorite ? song.dateAdded.millisecondsSinceEpoch : 0);
        final lastPlayedMs = song.lastPlayed?.millisecondsSinceEpoch ?? 0;
        final relevant = song.isFavorite ||
            song.playCount > 0 ||
            lastPlayedMs > 0 ||
            stamp != null;
        if (!relevant) continue;
        final maxTouch = math.max(favUpdatedMs, lastPlayedMs);
        if (sinceMs > 0 && maxTouch < sinceMs) continue;
        favDeltas.add(
          SyncFavoriteDelta(
            track: SyncTrackRef.fromSong(song),
            isFavorite: song.isFavorite,
            favoriteUpdatedAtMs: favUpdatedMs,
            playCount: song.playCount,
            lastPlayedAtMs: lastPlayedMs,
            originDeviceId: stamp?.originDeviceId ?? localDeviceId,
          ),
        );
      }
    }

    final playlistDeltas = <SyncPlaylistDelta>[];
    if (wantScopes.contains('playlists')) {
      final playlists = await database.select(database.playlists).get();
      final allEntries = await database.select(database.playlistEntries).get();
      final entriesByPl = <String, List<PlaylistEntry>>{};
      for (final e in allEntries) {
        entriesByPl.putIfAbsent(e.playlistId, () => <PlaylistEntry>[]).add(e);
      }
      for (final pl in playlists) {
        final stamp = plStamps[pl.id];
        final createdMs = pl.createdAt.millisecondsSinceEpoch;
        final updatedMs = stamp?.updatedAtMs ?? createdMs;
        if (sinceMs > 0 && updatedMs < sinceMs) continue;
        final plEntries = (entriesByPl[pl.id] ?? const <PlaylistEntry>[])
          ..sort((a, b) => a.position.compareTo(b.position));
        final wireEntries = <SyncPlaylistEntryDelta>[
          for (final e in plEntries)
            if (songById[e.songId] != null)
              SyncPlaylistEntryDelta(
                position: e.position,
                track: SyncTrackRef.fromSong(songById[e.songId]!),
              ),
        ];
        playlistDeltas.add(
          SyncPlaylistDelta(
            id: pl.id,
            name: pl.name,
            description: pl.description,
            cover: pl.cover,
            createdAtMs: createdMs,
            updatedAtMs: updatedMs,
            deleted: false,
            entries: wireEntries,
            originDeviceId: stamp?.originDeviceId ?? localDeviceId,
          ),
        );
      }
      for (final entry in tombstones.entries) {
        final deletedAtMs = entry.value.updatedAtMs;
        if (sinceMs > 0 && deletedAtMs < sinceMs) continue;
        playlistDeltas.add(
          SyncPlaylistDelta(
            id: entry.key,
            name: '',
            createdAtMs: 0,
            updatedAtMs: deletedAtMs,
            deleted: true,
            deletedAtMs: deletedAtMs,
            originDeviceId: entry.value.originDeviceId.isEmpty
                ? localDeviceId
                : entry.value.originDeviceId,
          ),
        );
      }
    }

    final historyDeltas = <SyncHistoryDelta>[];
    if (wantScopes.contains('history')) {
      final rows = await (database.select(database.recentlyPlayedHistory)
            ..orderBy([
              (t) =>
                  OrderingTerm(expression: t.playedAt, mode: OrderingMode.desc),
            ])
            ..limit(maxHistoryEntries))
          .get();
      for (final h in rows) {
        final song = songById[h.songId];
        if (song == null) continue;
        final playedMs = h.playedAt.millisecondsSinceEpoch;
        if (sinceMs > 0 && playedMs < sinceMs) continue;
        historyDeltas.add(
          SyncHistoryDelta(
            track: SyncTrackRef.fromSong(song),
            playedAtMs: playedMs,
          ),
        );
      }
    }

    final positionDeltas = <SyncPositionDelta>[];
    if (wantScopes.contains('positions')) {
      final rows = await database.select(database.playbackPositions).get();
      for (final p in rows) {
        if (p.positionMs <= 0) continue;
        final song = songById[p.songId];
        if (song == null) continue;
        final updatedMs =
            posStamps[p.songId] ?? p.lastUpdated.millisecondsSinceEpoch;
        if (sinceMs > 0 && updatedMs < sinceMs) continue;
        positionDeltas.add(
          SyncPositionDelta(
            track: SyncTrackRef.fromSong(song),
            positionMs: p.positionMs,
            updatedAtMs: updatedMs,
          ),
        );
      }
    }

    return ConnectSyncChunker.splitIntoChunks(
      syncId: syncId,
      generatedAtMs: generatedAt,
      watermarkMs: generatedAt,
      favorites: favDeltas,
      playlists: playlistDeltas,
      history: historyDeltas,
      positions: positionDeltas,
      maxChunkBytes: maxChunkBytes,
    );
  }

  /// Applies a reassembled remote `SYNC_DELTA` atomically with echo suppression.
  Future<SyncApplyReport> applyDelta(
    ConnectSyncDelta delta, {
    required String hubId,
    required String localDeviceId,
    String? peerDeviceId,
    int? nowMs,
  }) async {
    _applyDepth++;
    try {
      final effectiveNow = nowMs ?? DateTime.now().millisecondsSinceEpoch;
      final favStamps = await metadataStore.readFavoriteStamps();
      final plStamps = await metadataStore.readPlaylistStamps();
      final tombstones =
          await metadataStore.readPlaylistTombstones(pruneNowMs: effectiveNow);
      final posStamps = await metadataStore.readPositionStamps();

      var favoritesUpdated = 0;
      var playlistsUpserted = 0;
      var playlistsDeleted = 0;
      var playlistsTombstoneBlocked = 0;
      var historyInserted = 0;
      var positionsUpdated = 0;
      var unmatchedLocal = 0;

      final favStampsToSave = <String, SyncStamp>{};
      final plStampsToSave = <String, SyncStamp>{};
      final tombstonesToSave = <String, SyncStamp>{};
      final tombstonesToRemove = <String>{};
      final posStampsToSave = <String, int>{};

      await database.transaction(() async {
        final existingRows = await database.select(database.musicSongs).get();
        final songsById = <String, Song>{
          for (final r in existingRows) r.id: Song.fromDriftRow(r),
        };
        final songsByYtmPath = <String, Song>{
          for (final s in songsById.values)
            if (s.filePath.startsWith('ytm://')) s.filePath: s,
        };
        final localSongs = songsById.values
            .where((s) => !s.filePath.startsWith('ytm://'))
            .toList(growable: false);

        Future<Song?> resolveTrack(SyncTrackRef ref) async {
          if (ref.isYtm && ref.videoId != null) {
            final vid = ref.videoId!;
            final found = songsById['ytm_$vid'] ?? songsByYtmPath['ytm://$vid'];
            if (found != null) return found;
            final created = ref.toYtmSong();
            if (created == null) return null;
            await database.into(database.musicSongs).insert(
                  created.toCompanion(),
                  mode: InsertMode.insertOrIgnore,
                );
            songsById[created.id] = created;
            songsByYtmPath[created.filePath] = created;
            return created;
          }
          return matchLocalTrackFallback(ref, localSongs);
        }

        // 1. Favorites & stats
        for (final fav in delta.favorites) {
          final song = await resolveTrack(fav.track);
          if (song == null) {
            unmatchedLocal++;
            continue;
          }
          final metaKey = favoriteMetaKey(song);
          final localStamp = favStampsToSave[metaKey] ?? favStamps[metaKey];
          final localFavTs = localStamp?.updatedAtMs ??
              (song.isFavorite ? song.dateAdded.millisecondsSinceEpoch : 0);
          final localFavOrigin = localStamp?.originDeviceId ?? localDeviceId;

          final remoteFavWins = isRemoteNewer(
            remoteUpdatedAtMs: fav.favoriteUpdatedAtMs,
            remoteOriginDeviceId: fav.originDeviceId,
            localUpdatedAtMs: localFavTs,
            localOriginDeviceId: localFavOrigin,
          );
          final nextFav = remoteFavWins ? fav.isFavorite : song.isFavorite;
          final nextPlayCount = math.max(song.playCount, fav.playCount);
          final localLastPlayedMs = song.lastPlayed?.millisecondsSinceEpoch ?? 0;
          final nextLastPlayedMs =
              math.max(localLastPlayedMs, fav.lastPlayedAtMs);
          final nextLastPlayed = nextLastPlayedMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(nextLastPlayedMs)
              : song.lastPlayed;

          if (remoteFavWins) {
            favStampsToSave[metaKey] = SyncStamp(
              updatedAtMs: fav.favoriteUpdatedAtMs,
              originDeviceId: fav.originDeviceId,
            );
          }

          if (nextFav != song.isFavorite ||
              nextPlayCount != song.playCount ||
              nextLastPlayedMs != localLastPlayedMs) {
            await (database.update(database.musicSongs)
                  ..where((t) => t.id.equals(song.id)))
                .write(
              MusicSongsCompanion(
                isFavorite: Value(nextFav),
                playCount: Value(nextPlayCount),
                lastPlayed: Value(nextLastPlayed),
              ),
            );
            songsById[song.id] = song.copyWith(
              isFavorite: nextFav,
              playCount: nextPlayCount,
              lastPlayed: nextLastPlayed,
            );
            favoritesUpdated++;
          }
        }

        // 2. Playlists + Tombstones
        final existingPlaylists = <String, Playlist>{
          for (final p in await database.select(database.playlists).get())
            p.id: p,
        };
        for (final pl in delta.playlists) {
          final existingPl = existingPlaylists[pl.id];
          final localLiveStamp = plStampsToSave[pl.id] ?? plStamps[pl.id];
          final localLiveTs = localLiveStamp?.updatedAtMs ??
              (existingPl?.createdAt.millisecondsSinceEpoch ?? 0);
          final localLiveOrigin =
              localLiveStamp?.originDeviceId ?? localDeviceId;
          final tomb = tombstonesToRemove.contains(pl.id)
              ? null
              : (tombstonesToSave[pl.id] ?? tombstones[pl.id]);

          if (pl.deleted) {
            final deleteTs = pl.deletedAtMs ?? pl.updatedAtMs;
            final shouldDelete = existingPl == null
                ? (tomb == null ||
                    isRemoteNewer(
                      remoteUpdatedAtMs: deleteTs,
                      remoteOriginDeviceId: pl.originDeviceId,
                      localUpdatedAtMs: tomb.updatedAtMs,
                      localOriginDeviceId: tomb.originDeviceId,
                    ))
                : isRemoteNewer(
                    remoteUpdatedAtMs: deleteTs,
                    remoteOriginDeviceId: pl.originDeviceId,
                    localUpdatedAtMs: localLiveTs,
                    localOriginDeviceId: localLiveOrigin,
                  );
            if (shouldDelete) {
              if (existingPl != null) {
                await (database.delete(database.playlistEntries)
                      ..where((e) => e.playlistId.equals(pl.id)))
                    .go();
                await (database.delete(database.playlists)
                      ..where((p) => p.id.equals(pl.id)))
                    .go();
                existingPlaylists.remove(pl.id);
                playlistsDeleted++;
              }
              tombstonesToRemove.remove(pl.id);
              tombstonesToSave[pl.id] = SyncStamp(
                updatedAtMs: deleteTs,
                originDeviceId: pl.originDeviceId,
              );
            }
            continue;
          }

          if (tomb != null) {
            if (!isRemoteNewer(
              remoteUpdatedAtMs: pl.updatedAtMs,
              remoteOriginDeviceId: pl.originDeviceId,
              localUpdatedAtMs: tomb.updatedAtMs,
              localOriginDeviceId: tomb.originDeviceId,
            )) {
              playlistsTombstoneBlocked++;
              continue;
            }
            tombstonesToRemove.add(pl.id);
            tombstonesToSave.remove(pl.id);
          }

          if (existingPl != null &&
              !isRemoteNewer(
                remoteUpdatedAtMs: pl.updatedAtMs,
                remoteOriginDeviceId: pl.originDeviceId,
                localUpdatedAtMs: localLiveTs,
                localOriginDeviceId: localLiveOrigin,
              )) {
            continue;
          }

          final createdAt = pl.createdAtMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(pl.createdAtMs)
              : (existingPl?.createdAt ??
                  DateTime.fromMillisecondsSinceEpoch(effectiveNow));
          await database.into(database.playlists).insertOnConflictUpdate(
                PlaylistsCompanion(
                  id: Value(pl.id),
                  name: Value(pl.name),
                  description: Value(pl.description),
                  cover: Value(pl.cover),
                  createdAt: Value(createdAt),
                ),
              );
          await (database.delete(database.playlistEntries)
                ..where((e) => e.playlistId.equals(pl.id)))
              .go();

          final sortedEntries = List<SyncPlaylistEntryDelta>.from(pl.entries)
            ..sort((a, b) => a.position.compareTo(b.position));
          final seenSongIds = <String>{};
          var posIdx = 0;
          for (final entry in sortedEntries) {
            final song = await resolveTrack(entry.track);
            if (song == null) {
              unmatchedLocal++;
              continue;
            }
            if (!seenSongIds.add(song.id)) continue;
            await database.into(database.playlistEntries).insert(
                  PlaylistEntriesCompanion(
                    playlistId: Value(pl.id),
                    songId: Value(song.id),
                    position: Value(posIdx++),
                  ),
                  mode: InsertMode.insertOrIgnore,
                );
          }
          plStampsToSave[pl.id] = SyncStamp(
            updatedAtMs: pl.updatedAtMs,
            originDeviceId: pl.originDeviceId,
          );
          playlistsUpserted++;
        }

        // 3. History union deduped on (songId, playedAtMs ~/ 1000), cap 500
        if (delta.history.isNotEmpty) {
          final existingHist =
              await database.select(database.recentlyPlayedHistory).get();
          final existingKeys = <String>{
            for (final h in existingHist)
              '${h.songId}|${h.playedAt.millisecondsSinceEpoch ~/ 1000}',
          };
          for (final item in delta.history) {
            final song = await resolveTrack(item.track);
            if (song == null) {
              unmatchedLocal++;
              continue;
            }
            if (!existingKeys.add('${song.id}|${item.playedAtMs ~/ 1000}')) {
              continue;
            }
            await database.into(database.recentlyPlayedHistory).insert(
                  RecentlyPlayedHistoryCompanion(
                    songId: Value(song.id),
                    playedAt: Value(
                      DateTime.fromMillisecondsSinceEpoch(item.playedAtMs),
                    ),
                  ),
                );
            historyInserted++;
          }
          if (maxHistoryEntries > 0) {
            await database.customStatement(
              'DELETE FROM recently_played_history '
              'WHERE id NOT IN ('
              '  SELECT id FROM recently_played_history '
              '  ORDER BY played_at DESC, id DESC '
              '  LIMIT ?'
              ')',
              <Object>[maxHistoryEntries],
            );
          }
        }

        // 4. Playback positions LWW on updatedAtMs (positionMs > 0)
        if (delta.positions.isNotEmpty) {
          final existingPosRows = <String, PlaybackPosition>{
            for (final p
                in await database.select(database.playbackPositions).get())
              p.songId: p,
          };
          for (final pos in delta.positions) {
            if (pos.positionMs <= 0) continue;
            final song = await resolveTrack(pos.track);
            if (song == null) {
              unmatchedLocal++;
              continue;
            }
            final localPosTs = posStampsToSave[song.id] ??
                posStamps[song.id] ??
                (existingPosRows[song.id]?.lastUpdated.millisecondsSinceEpoch ??
                    0);
            if (pos.updatedAtMs > localPosTs) {
              await database
                  .into(database.playbackPositions)
                  .insertOnConflictUpdate(
                    PlaybackPositionsCompanion(
                      songId: Value(song.id),
                      positionMs: Value(pos.positionMs),
                      lastUpdated: Value(
                        DateTime.fromMillisecondsSinceEpoch(pos.updatedAtMs),
                      ),
                    ),
                  );
              posStampsToSave[song.id] = pos.updatedAtMs;
              positionsUpdated++;
            }
          }
        }
      });

      for (final e in favStampsToSave.entries) {
        await metadataStore.saveFavoriteStamp(
          e.key,
          e.value.updatedAtMs,
          e.value.originDeviceId,
        );
      }
      for (final e in plStampsToSave.entries) {
        await metadataStore.savePlaylistStamp(
          e.key,
          e.value.updatedAtMs,
          e.value.originDeviceId,
        );
      }
      for (final id in tombstonesToRemove) {
        await metadataStore.removePlaylistTombstone(id);
      }
      for (final e in tombstonesToSave.entries) {
        await metadataStore.recordPlaylistTombstone(
          e.key,
          e.value.updatedAtMs,
          e.value.originDeviceId,
        );
      }
      for (final e in posStampsToSave.entries) {
        await metadataStore.savePositionStamp(e.key, e.value);
      }

      final nextWatermark = math.max(delta.watermarkMs, delta.generatedAtMs);
      final peer = peerDeviceId ?? delta.fromDeviceId ?? 'hub';
      if (nextWatermark > 0) {
        await metadataStore.setPeerWatermarkMs(hubId, peer, nextWatermark);
      }

      return SyncApplyReport(
        favoritesUpdated: favoritesUpdated,
        playlistsUpserted: playlistsUpserted,
        playlistsDeleted: playlistsDeleted,
        playlistsTombstoneBlocked: playlistsTombstoneBlocked,
        historyInserted: historyInserted,
        positionsUpdated: positionsUpdated,
        unmatchedLocalTracks: unmatchedLocal,
        newWatermarkMs: nextWatermark,
      );
    } finally {
      _applyDepth--;
    }
  }
}
