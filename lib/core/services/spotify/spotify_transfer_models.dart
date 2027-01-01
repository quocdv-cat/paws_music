import '../../../models/song.dart';

/// Parsed and validated public Spotify playlist link.
class SpotifyPlaylistLink {
  const SpotifyPlaylistLink({
    required this.playlistId,
    required this.canonicalUrl,
  });

  final String playlistId;
  final String canonicalUrl;

  String get uri => 'spotify:playlist:$playlistId';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SpotifyPlaylistLink &&
          other.playlistId == playlistId &&
          other.canonicalUrl == canonicalUrl;

  @override
  int get hashCode => Object.hash(playlistId, canonicalUrl);
}

/// Normalized track metadata extracted from a public Spotify playlist.
class SpotifyTrack {
  const SpotifyTrack({
    required this.spotifyId,
    required this.uri,
    required this.title,
    required this.artists,
    this.album = '',
    this.durationMs = 0,
    this.artworkUrl,
    this.isrc,
    this.isLocal = false,
  });

  final String spotifyId;
  final String uri;
  final String title;
  final List<String> artists;
  final String album;
  final int durationMs;
  final String? artworkUrl;
  final String? isrc;
  final bool isLocal;

  String get leadArtist => artists.isNotEmpty ? artists.first : '';
  String get artistLine => artists.join(', ');
  int get durationSeconds => durationMs > 0 ? (durationMs + 500) ~/ 1000 : 0;

  Map<String, dynamic> toJson() => {
        'spotifyId': spotifyId,
        'uri': uri,
        'title': title,
        'artists': artists,
        'album': album,
        'durationMs': durationMs,
        'artworkUrl': artworkUrl,
        'isrc': isrc,
        'isLocal': isLocal,
      };

  factory SpotifyTrack.fromJson(Map<String, dynamic> json) {
    final rawArtists = json['artists'] as List<dynamic>? ?? const [];
    return SpotifyTrack(
      spotifyId: (json['spotifyId'] as String? ?? '').trim(),
      uri: (json['uri'] as String? ?? '').trim(),
      title: (json['title'] as String? ?? '').trim(),
      artists: List<String>.unmodifiable(
        rawArtists
            .whereType<String>()
            .map((a) => a.trim())
            .where((a) => a.isNotEmpty),
      ),
      album: (json['album'] as String? ?? '').trim(),
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      artworkUrl: json['artworkUrl'] as String?,
      isrc: json['isrc'] as String?,
      isLocal: json['isLocal'] as bool? ?? false,
    );
  }
}

/// Metadata and tracks fetched from a public Spotify playlist (preview or full).
class SpotifyPublicPlaylist {
  const SpotifyPublicPlaylist({
    required this.playlistId,
    required this.canonicalUrl,
    required this.name,
    required this.owner,
    this.coverUrl,
    required this.totalCount,
    this.tracks = const [],
    this.skippedNonTrackCount = 0,
    this.usedEmbedFallback = false,
  });

  final String playlistId;
  final String canonicalUrl;
  final String name;
  final String owner;
  final String? coverUrl;
  final int totalCount;
  final List<SpotifyTrack> tracks;
  final int skippedNonTrackCount;
  final bool usedEmbedFallback;

  SpotifyPublicPlaylist copyWith({
    String? playlistId,
    String? canonicalUrl,
    String? name,
    String? owner,
    String? coverUrl,
    bool clearCoverUrl = false,
    int? totalCount,
    List<SpotifyTrack>? tracks,
    int? skippedNonTrackCount,
    bool? usedEmbedFallback,
  }) {
    return SpotifyPublicPlaylist(
      playlistId: playlistId ?? this.playlistId,
      canonicalUrl: canonicalUrl ?? this.canonicalUrl,
      name: name ?? this.name,
      owner: owner ?? this.owner,
      coverUrl: clearCoverUrl ? null : (coverUrl ?? this.coverUrl),
      totalCount: totalCount ?? this.totalCount,
      tracks: tracks ?? this.tracks,
      skippedNonTrackCount: skippedNonTrackCount ?? this.skippedNonTrackCount,
      usedEmbedFallback: usedEmbedFallback ?? this.usedEmbedFallback,
    );
  }
}

/// Typed error codes surfaced by Spotify fetch, transfer, and sync operations.
enum SpotifyFetchErrorCode {
  invalidUrl,
  unsupportedResource,
  privateOrNotFound,
  rateLimited,
  networkError,
  timeout,
  emptyPlaylist,
  cancelled,
  unexpected,
}

class SpotifyPublicPlaylistException implements Exception {
  const SpotifyPublicPlaylistException(this.code, [this.detail = '']);

  final SpotifyFetchErrorCode code;
  final String detail;

  @override
  String toString() =>
      detail.isEmpty ? 'SpotifyPublicPlaylistException($code)' : '$code: $detail';
}

enum SpotifyMatchStatus {
  pending,
  searching,
  matched,
  needsReview,
  notFound,
}

/// Scored YouTube Music candidate for a [SpotifyTrack].
class SpotifyMatchCandidate {
  const SpotifyMatchCandidate({
    required this.song,
    required this.videoId,
    required this.title,
    required this.artists,
    this.album = '',
    this.durationMs = 0,
    this.artworkUrl,
    required this.isMusicVideo,
    required this.score,
  });

  final Song song;
  final String videoId;
  final String title;
  final List<String> artists;
  final String album;
  final int durationMs;
  final String? artworkUrl;
  final bool isMusicVideo;
  final int score;

  String get artistLine =>
      artists.isNotEmpty ? artists.join(', ') : song.artist;
  int get durationSeconds => durationMs > 0 ? (durationMs + 500) ~/ 1000 : 0;

  SpotifyMatchCandidate copyWith({
    Song? song,
    String? videoId,
    String? title,
    List<String>? artists,
    String? album,
    int? durationMs,
    String? artworkUrl,
    bool? isMusicVideo,
    int? score,
  }) {
    return SpotifyMatchCandidate(
      song: song ?? this.song,
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      artists: artists ?? this.artists,
      album: album ?? this.album,
      durationMs: durationMs ?? this.durationMs,
      artworkUrl: artworkUrl ?? this.artworkUrl,
      isMusicVideo: isMusicVideo ?? this.isMusicVideo,
      score: score ?? this.score,
    );
  }
}

/// Per-track state across Stage 2 (Matching) and Stage 3 (Review).
class SpotifyTransferTrackItem {
  const SpotifyTransferTrackItem({
    required this.index,
    required this.spotifyTrack,
    this.status = SpotifyMatchStatus.pending,
    this.candidates = const [],
    this.selectedCandidateIndex,
    this.skipped = false,
    this.isDuplicateOfIndex,
    this.manualQuery,
  });

  final int index;
  final SpotifyTrack spotifyTrack;
  final SpotifyMatchStatus status;
  final List<SpotifyMatchCandidate> candidates;
  final int? selectedCandidateIndex;
  final bool skipped;
  final int? isDuplicateOfIndex;
  final String? manualQuery;

  SpotifyMatchCandidate? get selectedCandidate {
    final idx = selectedCandidateIndex;
    if (idx == null || idx < 0 || idx >= candidates.length) return null;
    return candidates[idx];
  }

  bool get isResolved =>
      status == SpotifyMatchStatus.matched ||
      status == SpotifyMatchStatus.needsReview ||
      status == SpotifyMatchStatus.notFound;

  SpotifyTransferTrackItem copyWith({
    int? index,
    SpotifyTrack? spotifyTrack,
    SpotifyMatchStatus? status,
    List<SpotifyMatchCandidate>? candidates,
    int? selectedCandidateIndex,
    bool clearSelectedCandidate = false,
    bool? skipped,
    int? isDuplicateOfIndex,
    bool clearDuplicateOf = false,
    String? manualQuery,
    bool clearManualQuery = false,
  }) {
    return SpotifyTransferTrackItem(
      index: index ?? this.index,
      spotifyTrack: spotifyTrack ?? this.spotifyTrack,
      status: status ?? this.status,
      candidates: candidates ?? this.candidates,
      selectedCandidateIndex: clearSelectedCandidate
          ? null
          : (selectedCandidateIndex ?? this.selectedCandidateIndex),
      skipped: skipped ?? this.skipped,
      isDuplicateOfIndex: clearDuplicateOf
          ? null
          : (isDuplicateOfIndex ?? this.isDuplicateOfIndex),
      manualQuery:
          clearManualQuery ? null : (manualQuery ?? this.manualQuery),
    );
  }
}

enum SpotifyTransferStage {
  input,
  running,
  review,
  summary,
}

enum SpotifyTransferStep {
  readSpotify,
  searchYtm,
  reviewSuspicious,
  createPlaylist,
}

enum SpotifyTransferDestination {
  pawsLocal,
  ytmPrivate,
}

enum SpotifyTransferFilter {
  all,
  matched,
  needsReview,
  notFound,
}

/// Final Stage 4 completion summary.
class SpotifyTransferSummary {
  const SpotifyTransferSummary({
    required this.destination,
    required this.createdPlaylistId,
    required this.playlistName,
    this.coverUrl,
    required this.addedCount,
    required this.duplicatesCount,
    required this.skippedInReviewCount,
    required this.notFoundCount,
    required this.elapsedSeconds,
    required this.synced,
    this.notAddedItems = const [],
  });

  final SpotifyTransferDestination destination;
  final String createdPlaylistId;
  final String playlistName;
  final String? coverUrl;
  final int addedCount;
  final int duplicatesCount;
  final int skippedInReviewCount;
  final int notFoundCount;
  final int elapsedSeconds;
  final bool synced;
  final List<SpotifyTransferTrackItem> notAddedItems;
}

/// Persisted track entry for `Keep synced` incremental diffing.
class SpotifySyncedTrackEntry {
  const SpotifySyncedTrackEntry({
    required this.spotifyId,
    required this.uri,
    required this.title,
    required this.artists,
    required this.durationMs,
    this.addedVideoId,
    this.status = SpotifyMatchStatus.matched,
  });

  final String spotifyId;
  final String uri;
  final String title;
  final List<String> artists;
  final int durationMs;
  final String? addedVideoId;
  final SpotifyMatchStatus status;

  int get durationSeconds => durationMs > 0 ? (durationMs + 500) ~/ 1000 : 0;

  Map<String, dynamic> toJson() => {
        'spotifyId': spotifyId,
        'uri': uri,
        'title': title,
        'artists': artists,
        'durationMs': durationMs,
        'addedVideoId': addedVideoId,
        'status': status.name,
      };

  factory SpotifySyncedTrackEntry.fromJson(Map<String, dynamic> json) {
    final rawArtists = json['artists'] as List<dynamic>? ?? const [];
    final rawStatus = json['status'] as String?;
    final parsedStatus = SpotifyMatchStatus.values.firstWhere(
      (s) => s.name == rawStatus,
      orElse: () => SpotifyMatchStatus.matched,
    );
    return SpotifySyncedTrackEntry(
      spotifyId: (json['spotifyId'] as String? ?? '').trim(),
      uri: (json['uri'] as String? ?? '').trim(),
      title: (json['title'] as String? ?? '').trim(),
      artists: List<String>.unmodifiable(
        rawArtists
            .whereType<String>()
            .map((a) => a.trim())
            .where((a) => a.isNotEmpty),
      ),
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      addedVideoId: json['addedVideoId'] as String?,
      status: parsedStatus,
    );
  }
}

/// Persisted `Keep synced` link record stored in `SharedPreferences`.
class SpotifySyncedPlaylist {
  const SpotifySyncedPlaylist({
    required this.localPlaylistId,
    required this.spotifyPlaylistId,
    required this.canonicalUrl,
    required this.playlistName,
    this.coverUrl,
    this.destination = SpotifyTransferDestination.pawsLocal,
    required this.lastSyncedAt,
    this.lastAddedCount = 0,
    this.consecutiveFailures = 0,
    this.entries = const [],
  });

  final String localPlaylistId;
  final String spotifyPlaylistId;
  final String canonicalUrl;
  final String playlistName;
  final String? coverUrl;
  final SpotifyTransferDestination destination;
  final DateTime lastSyncedAt;
  final int lastAddedCount;
  final int consecutiveFailures;
  final List<SpotifySyncedTrackEntry> entries;

  SpotifySyncedPlaylist copyWith({
    String? localPlaylistId,
    String? spotifyPlaylistId,
    String? canonicalUrl,
    String? playlistName,
    String? coverUrl,
    bool clearCoverUrl = false,
    SpotifyTransferDestination? destination,
    DateTime? lastSyncedAt,
    int? lastAddedCount,
    int? consecutiveFailures,
    List<SpotifySyncedTrackEntry>? entries,
  }) {
    return SpotifySyncedPlaylist(
      localPlaylistId: localPlaylistId ?? this.localPlaylistId,
      spotifyPlaylistId: spotifyPlaylistId ?? this.spotifyPlaylistId,
      canonicalUrl: canonicalUrl ?? this.canonicalUrl,
      playlistName: playlistName ?? this.playlistName,
      coverUrl: clearCoverUrl ? null : (coverUrl ?? this.coverUrl),
      destination: destination ?? this.destination,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      lastAddedCount: lastAddedCount ?? this.lastAddedCount,
      consecutiveFailures: consecutiveFailures ?? this.consecutiveFailures,
      entries: entries ?? this.entries,
    );
  }

  Map<String, dynamic> toJson() => {
        'localPlaylistId': localPlaylistId,
        'spotifyPlaylistId': spotifyPlaylistId,
        'canonicalUrl': canonicalUrl,
        'playlistName': playlistName,
        'coverUrl': coverUrl,
        'destination': destination.name,
        'lastSyncedAt': lastSyncedAt.toUtc().toIso8601String(),
        'lastAddedCount': lastAddedCount,
        'consecutiveFailures': consecutiveFailures,
        'entries': entries.map((e) => e.toJson()).toList(growable: false),
      };

  factory SpotifySyncedPlaylist.fromJson(Map<String, dynamic> json) {
    final rawDest = json['destination'] as String?;
    final parsedDest = SpotifyTransferDestination.values.firstWhere(
      (d) => d.name == rawDest,
      orElse: () => SpotifyTransferDestination.pawsLocal,
    );
    final rawEntries = json['entries'] as List<dynamic>? ?? const [];
    return SpotifySyncedPlaylist(
      localPlaylistId: (json['localPlaylistId'] as String? ?? '').trim(),
      spotifyPlaylistId: (json['spotifyPlaylistId'] as String? ?? '').trim(),
      canonicalUrl: (json['canonicalUrl'] as String? ?? '').trim(),
      playlistName: (json['playlistName'] as String? ?? '').trim(),
      coverUrl: json['coverUrl'] as String?,
      destination: parsedDest,
      lastSyncedAt:
          DateTime.tryParse(json['lastSyncedAt'] as String? ?? '')?.toUtc() ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lastAddedCount: (json['lastAddedCount'] as num?)?.toInt() ?? 0,
      consecutiveFailures: (json['consecutiveFailures'] as num?)?.toInt() ?? 0,
      entries: List<SpotifySyncedTrackEntry>.unmodifiable(
        rawEntries
            .whereType<Map<String, dynamic>>()
            .map(SpotifySyncedTrackEntry.fromJson),
      ),
    );
  }
}

/// Outcome of an incremental `Sync now` invocation.
class SpotifySyncResult {
  const SpotifySyncResult({
    this.addedCount = 0,
    this.needsReviewCount = 0,
    this.alreadyUpToDate = false,
    this.errorCode,
  });

  final int addedCount;
  final int needsReviewCount;
  final bool alreadyUpToDate;
  final SpotifyFetchErrorCode? errorCode;

  bool get isSuccess => errorCode == null;
}

/// Root immutable Riverpod state for the 4-stage Spotify playlist transfer flow.
class SpotifyTransferState {
  const SpotifyTransferState({
    this.stage = SpotifyTransferStage.input,
    this.inputUrl = '',
    this.isLoadingPreview = false,
    this.preview,
    this.previewErrorCode,
    this.targetPlaylistName = '',
    this.keepSynced = false,
    this.destination = SpotifyTransferDestination.pawsLocal,
    this.isPaused = false,
    this.rateLimitedNotice = false,
    this.isCancelling = false,
    this.currentStep = SpotifyTransferStep.readSpotify,
    this.spotifyReadElapsedMs = 0,
    this.totalRawTracks = 0,
    this.duplicatesRemoved = 0,
    this.items = const [],
    this.completedCount = 0,
    this.estimatedRemainingSeconds = 0,
    this.activeFilter = SpotifyTransferFilter.all,
    this.activeReviewIndex = 0,
    this.reviewTabShowsMatched = false,
    this.isManualSearching = false,
    this.manualSearchErrorCode,
    this.isCreatingPlaylist = false,
    this.createErrorCode,
    this.summary,
    this.activeSyncPlaylistId,
    this.lastSyncMessageCode,
    this.usedEmbedFallback = false,
  });

  final SpotifyTransferStage stage;
  final String inputUrl;
  final bool isLoadingPreview;
  final SpotifyPublicPlaylist? preview;
  final SpotifyFetchErrorCode? previewErrorCode;
  final String targetPlaylistName;
  final bool keepSynced;
  final SpotifyTransferDestination destination;
  final bool isPaused;
  final bool rateLimitedNotice;
  final bool isCancelling;
  final SpotifyTransferStep currentStep;
  final int spotifyReadElapsedMs;
  final int totalRawTracks;
  final int duplicatesRemoved;
  final List<SpotifyTransferTrackItem> items;
  final int completedCount;
  final int estimatedRemainingSeconds;
  final SpotifyTransferFilter activeFilter;
  final int activeReviewIndex;
  final bool reviewTabShowsMatched;
  final bool isManualSearching;
  final SpotifyFetchErrorCode? manualSearchErrorCode;
  final bool isCreatingPlaylist;
  final SpotifyFetchErrorCode? createErrorCode;
  final SpotifyTransferSummary? summary;
  final String? activeSyncPlaylistId;
  final SpotifyFetchErrorCode? lastSyncMessageCode;
  final bool usedEmbedFallback;

  // Derived convenience getters for UI views & banners.
  int get totalTracks => items.length;

  int get matchedCount =>
      items.where((i) => i.status == SpotifyMatchStatus.matched).length;

  int get needsReviewCount =>
      items.where((i) => i.status == SpotifyMatchStatus.needsReview).length;

  int get notFoundCount =>
      items.where((i) => i.status == SpotifyMatchStatus.notFound).length;

  bool get isTransferActive =>
      stage == SpotifyTransferStage.running ||
      isCreatingPlaylist ||
      activeSyncPlaylistId != null;

  bool get isSearchFinished =>
      stage == SpotifyTransferStage.running &&
      (currentStep == SpotifyTransferStep.reviewSuspicious ||
          currentStep == SpotifyTransferStep.createPlaylist) &&
      items.isNotEmpty &&
      !isCancelling;

  double get progressFraction {
    if (items.isEmpty) return 0.0;
    return (completedCount / items.length).clamp(0.0, 1.0);
  }

  List<SpotifyTransferTrackItem> get filteredItems {
    switch (activeFilter) {
      case SpotifyTransferFilter.all:
        return items;
      case SpotifyTransferFilter.matched:
        return items
            .where((i) => i.status == SpotifyMatchStatus.matched)
            .toList(growable: false);
      case SpotifyTransferFilter.needsReview:
        return items
            .where((i) => i.status == SpotifyMatchStatus.needsReview)
            .toList(growable: false);
      case SpotifyTransferFilter.notFound:
        return items
            .where((i) => i.status == SpotifyMatchStatus.notFound)
            .toList(growable: false);
    }
  }

  /// Indices into [items] for the currently active Stage 3 review tab.
  List<int> get reviewQueueIndices {
    final targetStatus = reviewTabShowsMatched
        ? SpotifyMatchStatus.matched
        : SpotifyMatchStatus.needsReview;
    return [
      for (var i = 0; i < items.length; i++)
        if (items[i].status == targetStatus) i,
    ];
  }

  SpotifyTransferTrackItem? get currentReviewItem {
    final queue = reviewQueueIndices;
    if (queue.isEmpty) return null;
    final clamped = activeReviewIndex.clamp(0, queue.length - 1);
    return items[queue[clamped]];
  }

  SpotifyTransferState copyWith({
    SpotifyTransferStage? stage,
    String? inputUrl,
    bool? isLoadingPreview,
    SpotifyPublicPlaylist? preview,
    bool clearPreview = false,
    SpotifyFetchErrorCode? previewErrorCode,
    bool clearPreviewError = false,
    String? targetPlaylistName,
    bool? keepSynced,
    SpotifyTransferDestination? destination,
    bool? isPaused,
    bool? rateLimitedNotice,
    bool? isCancelling,
    SpotifyTransferStep? currentStep,
    int? spotifyReadElapsedMs,
    int? totalRawTracks,
    int? duplicatesRemoved,
    List<SpotifyTransferTrackItem>? items,
    int? completedCount,
    int? estimatedRemainingSeconds,
    SpotifyTransferFilter? activeFilter,
    int? activeReviewIndex,
    bool? reviewTabShowsMatched,
    bool? isManualSearching,
    SpotifyFetchErrorCode? manualSearchErrorCode,
    bool clearManualSearchError = false,
    bool? isCreatingPlaylist,
    SpotifyFetchErrorCode? createErrorCode,
    bool clearCreateError = false,
    SpotifyTransferSummary? summary,
    bool clearSummary = false,
    String? activeSyncPlaylistId,
    bool clearActiveSyncPlaylistId = false,
    SpotifyFetchErrorCode? lastSyncMessageCode,
    bool clearLastSyncMessageCode = false,
    bool? usedEmbedFallback,
  }) {
    return SpotifyTransferState(
      stage: stage ?? this.stage,
      inputUrl: inputUrl ?? this.inputUrl,
      isLoadingPreview: isLoadingPreview ?? this.isLoadingPreview,
      preview: clearPreview ? null : (preview ?? this.preview),
      previewErrorCode: clearPreviewError
          ? null
          : (previewErrorCode ?? this.previewErrorCode),
      targetPlaylistName: targetPlaylistName ?? this.targetPlaylistName,
      keepSynced: keepSynced ?? this.keepSynced,
      destination: destination ?? this.destination,
      isPaused: isPaused ?? this.isPaused,
      rateLimitedNotice: rateLimitedNotice ?? this.rateLimitedNotice,
      isCancelling: isCancelling ?? this.isCancelling,
      currentStep: currentStep ?? this.currentStep,
      spotifyReadElapsedMs: spotifyReadElapsedMs ?? this.spotifyReadElapsedMs,
      totalRawTracks: totalRawTracks ?? this.totalRawTracks,
      duplicatesRemoved: duplicatesRemoved ?? this.duplicatesRemoved,
      items: items ?? this.items,
      completedCount: completedCount ?? this.completedCount,
      estimatedRemainingSeconds:
          estimatedRemainingSeconds ?? this.estimatedRemainingSeconds,
      activeFilter: activeFilter ?? this.activeFilter,
      activeReviewIndex: activeReviewIndex ?? this.activeReviewIndex,
      reviewTabShowsMatched:
          reviewTabShowsMatched ?? this.reviewTabShowsMatched,
      isManualSearching: isManualSearching ?? this.isManualSearching,
      manualSearchErrorCode: clearManualSearchError
          ? null
          : (manualSearchErrorCode ?? this.manualSearchErrorCode),
      isCreatingPlaylist: isCreatingPlaylist ?? this.isCreatingPlaylist,
      createErrorCode: clearCreateError
          ? null
          : (createErrorCode ?? this.createErrorCode),
      summary: clearSummary ? null : (summary ?? this.summary),
      activeSyncPlaylistId: clearActiveSyncPlaylistId
          ? null
          : (activeSyncPlaylistId ?? this.activeSyncPlaylistId),
      lastSyncMessageCode: clearLastSyncMessageCode
          ? null
          : (lastSyncMessageCode ?? this.lastSyncMessageCode),
      usedEmbedFallback: usedEmbedFallback ?? this.usedEmbedFallback,
    );
  }
}
