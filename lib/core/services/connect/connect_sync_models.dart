import 'dart:convert';
import 'dart:math' as math;

import '../../../models/song.dart';
import '../jam/jam_client.dart';

/// Privacy-safe wire reference to a track inside `SYNC_DELTA` frames.
///
/// NEVER contains raw OS filesystem paths; `fileName` is always sanitized to a
/// pure basename.
class SyncTrackRef {
  const SyncTrackRef({
    required this.source,
    this.videoId,
    required this.title,
    required this.artist,
    this.album,
    this.durationMs = 0,
    this.artworkUrl,
    this.fileName,
    this.fileSize,
  });

  final String source; // "ytm" | "local"
  final String? videoId;
  final String title;
  final String artist;
  final String? album;
  final int durationMs;
  final String? artworkUrl;
  final String? fileName;
  final int? fileSize;

  bool get isYtm => source == 'ytm' && JamClient.isValidVideoId(videoId);
  bool get isLocal => source == 'local';

  Map<String, dynamic> toJson() => <String, dynamic>{
        'source': source,
        if (videoId != null && videoId!.isNotEmpty) 'videoId': videoId,
        'title': title,
        'artist': artist,
        if (album != null && album!.isNotEmpty) 'album': album,
        'durationMs': durationMs,
        if (artworkUrl != null && artworkUrl!.isNotEmpty)
          'artworkUrl': artworkUrl,
        if (fileName != null && fileName!.isNotEmpty) 'fileName': fileName,
        if (fileSize != null && fileSize! > 0) 'fileSize': fileSize,
      };

  static SyncTrackRef fromSong(Song song) {
    const prefix = 'ytm://';
    if (song.filePath.startsWith(prefix)) {
      final vid = song.filePath.substring(prefix.length).trim();
      if (JamClient.isValidVideoId(vid)) {
        return SyncTrackRef(
          source: 'ytm',
          videoId: vid,
          title: syncCleanText(song.title, 'Unknown Title', 200),
          artist: syncCleanText(song.artist, 'Unknown Artist', 200),
          album: syncCleanOptText(song.album, 200),
          durationMs: song.duration.clamp(0, JamClient.maxPosMs),
          artworkUrl: JamClient.sanitizeArtworkUrl(song.artworkPath),
        );
      }
    }
    return SyncTrackRef(
      source: 'local',
      title: syncCleanText(song.title, 'Unknown Title', 200),
      artist: syncCleanText(song.artist, 'Unknown Artist', 200),
      album: syncCleanOptText(song.album, 200),
      durationMs: song.duration.clamp(0, JamClient.maxPosMs),
      fileName: syncSanitizeBasename(song.fileName),
      fileSize: song.fileSize > 0 ? song.fileSize : null,
    );
  }

  Song? toYtmSong() {
    if (!isYtm || videoId == null) return null;
    final vid = videoId!;
    return Song(
      id: 'ytm_$vid',
      title: title,
      artist: artist,
      album: (album != null && album!.isNotEmpty) ? album! : 'YouTube Music',
      albumArtist: artist,
      genre: 'YouTube Music',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: durationMs,
      filePath: 'ytm://$vid',
      fileName: '$vid.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: artworkUrl,
      dateAdded: DateTime.fromMillisecondsSinceEpoch(0),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  static SyncTrackRef? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final source = raw['source'] == 'local' ? 'local' : 'ytm';
    if (source == 'ytm') {
      final vid = raw['videoId'];
      if (vid is! String || !JamClient.isValidVideoId(vid)) return null;
      return SyncTrackRef(
        source: 'ytm',
        videoId: vid,
        title: syncCleanText(raw['title'], 'Unknown Title', 200),
        artist: syncCleanText(raw['artist'], 'Unknown Artist', 200),
        album: syncCleanOptText(raw['album'], 200),
        durationMs:
            (syncAsInt(raw['durationMs']) ?? 0).clamp(0, JamClient.maxPosMs),
        artworkUrl: JamClient.sanitizeArtworkUrl(
          raw['artworkUrl'] is String ? raw['artworkUrl'] as String : null,
        ),
      );
    }
    return SyncTrackRef(
      source: 'local',
      title: syncCleanText(raw['title'], 'Unknown Title', 200),
      artist: syncCleanText(raw['artist'], 'Unknown Artist', 200),
      album: syncCleanOptText(raw['album'], 200),
      durationMs:
          (syncAsInt(raw['durationMs']) ?? 0).clamp(0, JamClient.maxPosMs),
      fileName: syncSanitizeBasename(
        raw['fileName'] is String ? raw['fileName'] as String : null,
      ),
      fileSize: syncAsInt(raw['fileSize']),
    );
  }
}

class SyncFavoriteDelta {
  const SyncFavoriteDelta({
    required this.track,
    required this.isFavorite,
    required this.favoriteUpdatedAtMs,
    required this.playCount,
    required this.lastPlayedAtMs,
    required this.originDeviceId,
  });

  final SyncTrackRef track;
  final bool isFavorite;
  final int favoriteUpdatedAtMs;
  final int playCount;
  final int lastPlayedAtMs;
  final String originDeviceId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'track': track.toJson(),
        'isFavorite': isFavorite,
        'favoriteUpdatedAtMs': favoriteUpdatedAtMs,
        'playCount': playCount,
        'lastPlayedAtMs': lastPlayedAtMs,
        'originDeviceId': originDeviceId,
      };

  static SyncFavoriteDelta? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final track = SyncTrackRef.tryParse(raw['track']);
    if (track == null) return null;
    return SyncFavoriteDelta(
      track: track,
      isFavorite: raw['isFavorite'] == true,
      favoriteUpdatedAtMs:
          (syncAsInt(raw['favoriteUpdatedAtMs'] ?? raw['updatedAtMs']) ?? 0)
              .clamp(0, 1 << 53),
      playCount: (syncAsInt(raw['playCount']) ?? 0).clamp(0, 1 << 30),
      lastPlayedAtMs: (syncAsInt(raw['lastPlayedAtMs']) ?? 0).clamp(0, 1 << 53),
      originDeviceId: syncCleanText(raw['originDeviceId'], '', 64),
    );
  }
}

class SyncPlaylistEntryDelta {
  const SyncPlaylistEntryDelta({
    required this.position,
    required this.track,
  });

  final int position;
  final SyncTrackRef track;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'position': position,
        'track': track.toJson(),
      };

  static SyncPlaylistEntryDelta? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final track = SyncTrackRef.tryParse(raw['track']);
    if (track == null) return null;
    return SyncPlaylistEntryDelta(
      position: (syncAsInt(raw['position']) ?? 0).clamp(0, 100000),
      track: track,
    );
  }
}

class SyncPlaylistDelta {
  const SyncPlaylistDelta({
    required this.id,
    required this.name,
    this.description = '',
    this.cover,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.deleted = false,
    this.deletedAtMs,
    this.entries = const <SyncPlaylistEntryDelta>[],
    required this.originDeviceId,
  });

  final String id;
  final String name;
  final String description;
  final String? cover;
  final int createdAtMs;
  final int updatedAtMs;
  final bool deleted;
  final int? deletedAtMs;
  final List<SyncPlaylistEntryDelta> entries;
  final String originDeviceId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        if (cover != null && cover!.isNotEmpty) 'cover': cover,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'deleted': deleted,
        if (deletedAtMs != null) 'deletedAtMs': deletedAtMs,
        'entries': entries.map((e) => e.toJson()).toList(growable: false),
        'originDeviceId': originDeviceId,
      };

  static SyncPlaylistDelta? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || id.trim().isEmpty || id.length > 128) return null;
    final entries = <SyncPlaylistEntryDelta>[];
    if (raw['entries'] is List) {
      for (final item in (raw['entries'] as List)) {
        final parsed = SyncPlaylistEntryDelta.tryParse(item);
        if (parsed != null) entries.add(parsed);
      }
    }
    return SyncPlaylistDelta(
      id: id.trim(),
      name: syncCleanText(raw['name'], 'Playlist', 200),
      description: syncCleanText(raw['description'], '', 500),
      cover: JamClient.sanitizeArtworkUrl(
        raw['cover'] is String ? raw['cover'] as String : null,
      ),
      createdAtMs: (syncAsInt(raw['createdAtMs']) ?? 0).clamp(0, 1 << 53),
      updatedAtMs: (syncAsInt(raw['updatedAtMs']) ?? 0).clamp(0, 1 << 53),
      deleted: raw['deleted'] == true,
      deletedAtMs: syncAsInt(raw['deletedAtMs']),
      entries: List<SyncPlaylistEntryDelta>.unmodifiable(entries),
      originDeviceId: syncCleanText(raw['originDeviceId'], '', 64),
    );
  }
}

class SyncHistoryDelta {
  const SyncHistoryDelta({
    required this.track,
    required this.playedAtMs,
  });

  final SyncTrackRef track;
  final int playedAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'track': track.toJson(),
        'playedAtMs': playedAtMs,
      };

  static SyncHistoryDelta? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final track = SyncTrackRef.tryParse(raw['track']);
    final playedAtMs = syncAsInt(raw['playedAtMs']);
    if (track == null || playedAtMs == null || playedAtMs <= 0) return null;
    return SyncHistoryDelta(track: track, playedAtMs: playedAtMs);
  }
}

class SyncPositionDelta {
  const SyncPositionDelta({
    required this.track,
    required this.positionMs,
    required this.updatedAtMs,
  });

  final SyncTrackRef track;
  final int positionMs;
  final int updatedAtMs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'track': track.toJson(),
        'positionMs': positionMs,
        'updatedAtMs': updatedAtMs,
      };

  static SyncPositionDelta? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final track = SyncTrackRef.tryParse(raw['track']);
    final positionMs = syncAsInt(raw['positionMs']);
    final updatedAtMs = syncAsInt(raw['updatedAtMs']);
    if (track == null ||
        positionMs == null ||
        positionMs <= 0 ||
        updatedAtMs == null ||
        updatedAtMs <= 0) {
      return null;
    }
    return SyncPositionDelta(
      track: track,
      positionMs: positionMs.clamp(1, JamClient.maxPosMs),
      updatedAtMs: updatedAtMs,
    );
  }
}

class ConnectSyncRequest {
  const ConnectSyncRequest({
    required this.syncId,
    this.schemaVersion = 1,
    this.sinceMs = 0,
    this.wantScopes = defaultScopes,
    this.maxChunkBytes = ConnectSyncChunker.defaultMaxChunkBytes,
    this.fromDeviceId,
  });

  static const String wireType = 'SYNC_REQUEST';
  static const List<String> defaultScopes = <String>[
    'favorites',
    'playlists',
    'history',
    'positions',
  ];

  final String syncId;
  final int schemaVersion;
  final int sinceMs;
  final List<String> wantScopes;
  final int maxChunkBytes;
  final String? fromDeviceId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'pawseSyncType': wireType,
        'syncId': syncId,
        'schemaVersion': schemaVersion,
        'sinceMs': sinceMs,
        'wantScopes': wantScopes,
        'maxChunkBytes': maxChunkBytes,
      };

  static ConnectSyncRequest? tryParse(
    Map<String, dynamic> raw, {
    String? fromDeviceId,
  }) {
    final syncType = raw['pawseSyncType'];
    if (syncType != null && syncType != wireType) return null;
    final syncId = raw['syncId'];
    if (syncId is! String || syncId.trim().isEmpty) return null;
    final scopes = <String>[];
    if (raw['wantScopes'] is List) {
      for (final s in raw['wantScopes'] as List) {
        if (s is String && defaultScopes.contains(s)) scopes.add(s);
      }
    }
    return ConnectSyncRequest(
      syncId: syncId.trim(),
      schemaVersion: (syncAsInt(raw['schemaVersion']) ?? 1).clamp(1, 16),
      sinceMs: (syncAsInt(raw['sinceMs']) ?? 0).clamp(0, 1 << 53),
      wantScopes: scopes.isEmpty ? defaultScopes : scopes,
      maxChunkBytes:
          (syncAsInt(raw['maxChunkBytes']) ?? ConnectSyncChunker.defaultMaxChunkBytes)
              .clamp(
                ConnectSyncChunker.minChunkBytes,
                ConnectSyncChunker.defaultMaxChunkBytes,
              ),
      fromDeviceId: fromDeviceId,
    );
  }
}

class ConnectSyncDelta {
  const ConnectSyncDelta({
    required this.syncId,
    this.schemaVersion = 1,
    this.chunkIndex = 0,
    this.totalChunks = 1,
    required this.generatedAtMs,
    required this.watermarkMs,
    this.favorites = const <SyncFavoriteDelta>[],
    this.playlists = const <SyncPlaylistDelta>[],
    this.history = const <SyncHistoryDelta>[],
    this.positions = const <SyncPositionDelta>[],
    this.fromDeviceId,
  });

  static const String wireType = 'SYNC_DELTA';

  final String syncId;
  final int schemaVersion;
  final int chunkIndex;
  final int totalChunks;
  final int generatedAtMs;
  final int watermarkMs;
  final List<SyncFavoriteDelta> favorites;
  final List<SyncPlaylistDelta> playlists;
  final List<SyncHistoryDelta> history;
  final List<SyncPositionDelta> positions;
  final String? fromDeviceId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'pawseSyncType': wireType,
        'syncId': syncId,
        'schemaVersion': schemaVersion,
        'chunkIndex': chunkIndex,
        'totalChunks': totalChunks,
        'generatedAtMs': generatedAtMs,
        'watermarkMs': watermarkMs,
        'favorites': favorites.map((f) => f.toJson()).toList(growable: false),
        'playlists': playlists.map((p) => p.toJson()).toList(growable: false),
        'history': history.map((h) => h.toJson()).toList(growable: false),
        'positions': positions.map((p) => p.toJson()).toList(growable: false),
      };

  static ConnectSyncDelta? tryParse(
    Map<String, dynamic> raw, {
    String? fromDeviceId,
  }) {
    final syncType = raw['pawseSyncType'];
    if (syncType != null && syncType != wireType) return null;
    final syncId = raw['syncId'];
    if (syncId is! String || syncId.trim().isEmpty) return null;
    final totalChunks = (syncAsInt(raw['totalChunks']) ?? 1).clamp(1, 256);
    final chunkIndex =
        (syncAsInt(raw['chunkIndex']) ?? 0).clamp(0, totalChunks - 1);

    List<T> parseList<T>(Object? field, T? Function(Object?) parser) {
      if (field is! List) return <T>[];
      final out = <T>[];
      for (final item in field) {
        final v = parser(item);
        if (v != null) out.add(v);
      }
      return out;
    }

    return ConnectSyncDelta(
      syncId: syncId.trim(),
      schemaVersion: (syncAsInt(raw['schemaVersion']) ?? 1).clamp(1, 16),
      chunkIndex: chunkIndex,
      totalChunks: totalChunks,
      generatedAtMs: (syncAsInt(raw['generatedAtMs']) ?? 0).clamp(0, 1 << 53),
      watermarkMs: (syncAsInt(raw['watermarkMs']) ?? 0).clamp(0, 1 << 53),
      favorites: parseList(raw['favorites'], SyncFavoriteDelta.tryParse),
      playlists: parseList(raw['playlists'], SyncPlaylistDelta.tryParse),
      history: parseList(raw['history'], SyncHistoryDelta.tryParse),
      positions: parseList(raw['positions'], SyncPositionDelta.tryParse),
      fromDeviceId: fromDeviceId,
    );
  }
}

/// Auto-chunks `SYNC_DELTA` payloads so every chunk's UTF-8 JSON plaintext is
/// strictly `<= maxChunkBytes` (default `49152` bytes / 48 KiB).
class ConnectSyncChunker {
  const ConnectSyncChunker._();

  static const int defaultMaxChunkBytes = 49152;
  static const int minChunkBytes = 2048;

  static List<ConnectSyncDelta> splitIntoChunks({
    required String syncId,
    required int generatedAtMs,
    required int watermarkMs,
    List<SyncFavoriteDelta> favorites = const <SyncFavoriteDelta>[],
    List<SyncPlaylistDelta> playlists = const <SyncPlaylistDelta>[],
    List<SyncHistoryDelta> history = const <SyncHistoryDelta>[],
    List<SyncPositionDelta> positions = const <SyncPositionDelta>[],
    int maxChunkBytes = defaultMaxChunkBytes,
  }) {
    final budget = maxChunkBytes.clamp(minChunkBytes, defaultMaxChunkBytes);
    final drafts = <({
      List<SyncFavoriteDelta> favs,
      List<SyncPlaylistDelta> pls,
      List<SyncHistoryDelta> hist,
      List<SyncPositionDelta> pos,
    })>[];

    var curFavs = <SyncFavoriteDelta>[];
    var curPls = <SyncPlaylistDelta>[];
    var curHist = <SyncHistoryDelta>[];
    var curPos = <SyncPositionDelta>[];

    int measureChunk() {
      final probe = ConnectSyncDelta(
        syncId: syncId,
        chunkIndex: 999,
        totalChunks: 999,
        generatedAtMs: generatedAtMs,
        watermarkMs: watermarkMs,
        favorites: curFavs,
        playlists: curPls,
        history: curHist,
        positions: curPos,
      );
      return utf8.encode(jsonEncode(probe.toJson())).length;
    }

    bool currentHasItems() =>
        curFavs.isNotEmpty ||
        curPls.isNotEmpty ||
        curHist.isNotEmpty ||
        curPos.isNotEmpty;

    void flushDraft() {
      if (!currentHasItems()) return;
      drafts.add((favs: curFavs, pls: curPls, hist: curHist, pos: curPos));
      curFavs = <SyncFavoriteDelta>[];
      curPls = <SyncPlaylistDelta>[];
      curHist = <SyncHistoryDelta>[];
      curPos = <SyncPositionDelta>[];
    }

    void addItem<T>(List<T> Function() bucket, T item) {
      final target = bucket();
      target.add(item);
      if (measureChunk() <= budget) return;
      target.removeLast();
      if (currentHasItems()) {
        flushDraft();
        bucket().add(item);
      } else {
        target.add(item);
        flushDraft();
      }
    }

    for (final f in favorites) {
      addItem(() => curFavs, f);
    }
    for (final p in playlists) {
      addItem(() => curPls, p);
    }
    for (final h in history) {
      addItem(() => curHist, h);
    }
    for (final pos in positions) {
      addItem(() => curPos, pos);
    }
    flushDraft();

    if (drafts.isEmpty) {
      return <ConnectSyncDelta>[
        ConnectSyncDelta(
          syncId: syncId,
          chunkIndex: 0,
          totalChunks: 1,
          generatedAtMs: generatedAtMs,
          watermarkMs: watermarkMs,
        ),
      ];
    }

    final total = drafts.length;
    return <ConnectSyncDelta>[
      for (var i = 0; i < total; i++)
        ConnectSyncDelta(
          syncId: syncId,
          chunkIndex: i,
          totalChunks: total,
          generatedAtMs: generatedAtMs,
          watermarkMs: watermarkMs,
          favorites: drafts[i].favs,
          playlists: drafts[i].pls,
          history: drafts[i].hist,
          positions: drafts[i].pos,
        ),
    ];
  }
}

class _ReassemblyBucket {
  _ReassemblyBucket({required this.totalChunks, required this.createdAtMs});

  final int totalChunks;
  final int createdAtMs;
  final Map<int, ConnectSyncDelta> chunks = <int, ConnectSyncDelta>{};
}

/// Reassembles multi-chunk `SYNC_DELTA` transmissions with bounded memory & TTL.
class ConnectSyncReassembler {
  ConnectSyncReassembler({
    this.ttlMs = 60 * 1000,
    this.maxPendingSyncs = 8,
  });

  final int ttlMs;
  final int maxPendingSyncs;
  final Map<String, _ReassemblyBucket> _buckets = <String, _ReassemblyBucket>{};

  ConnectSyncDelta? addChunk(ConnectSyncDelta chunk, {required int nowMs}) {
    _buckets.removeWhere((_, b) => nowMs - b.createdAtMs > ttlMs);
    if (chunk.totalChunks <= 1) return chunk;

    final key = '${chunk.fromDeviceId ?? ''}|${chunk.syncId}';
    var bucket = _buckets[key];
    if (bucket == null || bucket.totalChunks != chunk.totalChunks) {
      while (_buckets.length >= maxPendingSyncs) {
        _buckets.remove(_buckets.keys.first);
      }
      bucket = _ReassemblyBucket(
        totalChunks: chunk.totalChunks,
        createdAtMs: nowMs,
      );
      _buckets[key] = bucket;
    }
    bucket.chunks[chunk.chunkIndex] = chunk;
    if (bucket.chunks.length < bucket.totalChunks) return null;

    _buckets.remove(key);
    final favs = <SyncFavoriteDelta>[];
    final pls = <SyncPlaylistDelta>[];
    final hist = <SyncHistoryDelta>[];
    final pos = <SyncPositionDelta>[];
    var maxWatermark = chunk.watermarkMs;
    var maxGenerated = chunk.generatedAtMs;

    for (var i = 0; i < bucket.totalChunks; i++) {
      final c = bucket.chunks[i];
      if (c == null) return null;
      favs.addAll(c.favorites);
      pls.addAll(c.playlists);
      hist.addAll(c.history);
      pos.addAll(c.positions);
      maxWatermark = math.max(maxWatermark, c.watermarkMs);
      maxGenerated = math.max(maxGenerated, c.generatedAtMs);
    }

    return ConnectSyncDelta(
      syncId: chunk.syncId,
      schemaVersion: chunk.schemaVersion,
      chunkIndex: 0,
      totalChunks: 1,
      generatedAtMs: maxGenerated,
      watermarkMs: maxWatermark,
      favorites: favs,
      playlists: pls,
      history: hist,
      positions: pos,
      fromDeviceId: chunk.fromDeviceId,
    );
  }
}

String? syncSanitizeBasename(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final normalized = trimmed.replaceAll(r'\', '/');
  final slashIdx = normalized.lastIndexOf('/');
  final base = slashIdx >= 0 ? normalized.substring(slashIdx + 1) : normalized;
  final cleaned = base.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '').trim();
  if (cleaned.isEmpty) return null;
  return cleaned.length > 200 ? cleaned.substring(0, 200) : cleaned;
}

String syncCleanText(Object? v, String fallback, int maxLen) {
  if (v is! String) return fallback;
  final t = v.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ').trim();
  if (t.isEmpty) return fallback;
  return t.length > maxLen ? t.substring(0, maxLen) : t;
}

String? syncCleanOptText(Object? v, int maxLen) {
  if (v is! String) return null;
  final t = v.replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ').trim();
  if (t.isEmpty) return null;
  return t.length > maxLen ? t.substring(0, maxLen) : t;
}

int? syncAsInt(Object? v) {
  if (v is int) return v;
  if (v is num && v.isFinite) return v.toInt();
  return null;
}
