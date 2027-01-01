import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import '../../../models/song.dart';
import '../../../repositories/playlist_repository.dart';
import '../../../repositories/song_repository.dart';
import '../youtube/youtube_auth_service.dart';
import '../youtube/youtube_innertube_service.dart';
import 'spotify_public_playlist_service.dart';
import 'spotify_sync_store.dart';
import 'spotify_track_matcher.dart';
import 'spotify_transfer_models.dart';

/// Cooperative Pause / Resume / Cancel gate for background Spotify transfers.
class SpotifyTransferGate {
  bool _paused = false;
  bool _cancelled = false;
  int _resumeEpoch = 0;
  Completer<void>? _resumeCompleter;
  final Completer<void> _cancelCompleter = Completer<void>();

  bool get isPaused => _paused;
  bool get isCancelled => _cancelled;
  int get resumeEpoch => _resumeEpoch;

  void pause() {
    if (_cancelled || _paused) return;
    _paused = true;
    _resumeCompleter ??= Completer<void>();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _resumeEpoch++;
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void cancel() {
    _cancelled = true;
    _paused = false;
    if (!_cancelCompleter.isCompleted) {
      _cancelCompleter.complete();
    }
    final completer = _resumeCompleter;
    _resumeCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  /// Suspends execution while paused; returns `false` if cancelled.
  Future<bool> waitIfPaused() async {
    if (_cancelled) return false;
    while (_paused && !_cancelled) {
      final completer = _resumeCompleter;
      if (completer == null) break;
      await completer.future;
    }
    return !_cancelled;
  }

  /// Waits for [duration] unless cancelled early; returns `false` if cancelled.
  Future<bool> waitCancellable(
    Duration duration,
    Future<void> Function(Duration) delayFn,
  ) async {
    if (_cancelled) return false;
    if (duration <= Duration.zero) return !_cancelled;
    await Future.any<void>([
      delayFn(duration),
      _cancelCompleter.future,
    ]);
    return !_cancelled;
  }
}

/// Result of creating a playlist from reviewed transfer items.
class SpotifyCreatePlaylistResult {
  const SpotifyCreatePlaylistResult({
    required this.createdPlaylistId,
    required this.addedCount,
    required this.videoIdDuplicatesCount,
    required this.skippedInReviewCount,
    required this.notFoundCount,
    required this.notAddedItems,
    required this.syncedEntries,
  });

  final String createdPlaylistId;
  final int addedCount;
  final int videoIdDuplicatesCount;
  final int skippedInReviewCount;
  final int notFoundCount;
  final List<SpotifyTransferTrackItem> notAddedItems;
  final List<SpotifySyncedTrackEntry> syncedEntries;
}

/// Orchestrates 2-pass bounded-concurrency YTM matching, manual search,
/// FK-safe local & private YTM playlist creation, and incremental `Keep synced`
/// synchronization.
class SpotifyTransferService {
  SpotifyTransferService({
    required this.spotifyService,
    required this.innerTubeService,
    required this.songRepository,
    required this.playlistRepository,
    required this.syncStore,
    DateTime Function()? nowFn,
    Future<void> Function(Duration)? delayFn,
    this.pass1Concurrency = 4,
    this.pass2Concurrency = 3,
  })  : _nowFn = nowFn ?? DateTime.now,
        _delayFn = delayFn ?? Future<void>.delayed;

  static const int rateLimitPauseThreshold = 3;
  static const int maxRateLimitRetriesPerTrack = 2;
  static const Duration maxRateLimitBackoff = Duration(seconds: 8);
  static const List<Duration> rateLimitBackoffDelays = [
    Duration(milliseconds: 1200),
    Duration(milliseconds: 2800),
  ];

  final SpotifyPublicPlaylistService spotifyService;
  final YouTubeInnerTubeService innerTubeService;
  final SongRepository songRepository;
  final PlaylistRepository playlistRepository;
  final SpotifySyncStore syncStore;
  final DateTime Function() _nowFn;
  final Future<void> Function(Duration) _delayFn;
  final int pass1Concurrency;
  final int pass2Concurrency;

  static Duration _computeRateLimitBackoff({
    required int attempt,
    Duration? retryAfter,
  }) {
    if (retryAfter != null) {
      if (retryAfter <= Duration.zero) return Duration.zero;
      return retryAfter > maxRateLimitBackoff
          ? maxRateLimitBackoff
          : retryAfter;
    }
    final idx = attempt.clamp(0, rateLimitBackoffDelays.length - 1);
    return rateLimitBackoffDelays[idx];
  }

  /// Builds a playable Paws Music [Song] from a [SpotifyMatchCandidate].
  /// Plays anonymously via `ytm://<videoId>` without requiring YTM sign-in.
  static Song buildPlayableYtmSong(
    SpotifyMatchCandidate candidate, {
    DateTime? now,
  }) {
    final videoId = candidate.videoId.trim();
    final artistLine = candidate.artistLine.trim().isNotEmpty
        ? candidate.artistLine.trim()
        : 'YouTube Music';
    final album = candidate.album.trim().isNotEmpty
        ? candidate.album.trim()
        : 'YouTube Music';
    return Song(
      id: 'ytm_$videoId',
      title: candidate.title.trim().isNotEmpty
          ? candidate.title.trim()
          : candidate.song.title,
      artist: artistLine,
      album: album,
      albumArtist: artistLine,
      genre: 'YouTube Music',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: candidate.durationMs > 0
          ? candidate.durationMs
          : candidate.song.duration,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: candidate.artworkUrl ?? candidate.song.artworkPath,
      dateAdded: now ?? DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  /// Runs 2-pass bounded-concurrency YTM search across [items]:
  /// - **Pass 1**: Songs-only search (primary query, plus secondary query if
  ///   not yet a high-confidence `matched`).
  /// - **Pass 2**: For remaining `needsReview` / `notFound` tracks, searches
  ///   Songs + Videos (up to 5 Songs + 3 Videos, capped at 7 total), promoting
  ///   to `matched` if a fresh studio Song hit satisfies strict confidence rules.
  Future<List<SpotifyTransferTrackItem>> matchTracks({
    required List<SpotifyTransferTrackItem> initialItems,
    required SpotifyTransferGate gate,
    YouTubeAccountSession? ytmSession,
    required void Function(SpotifyTransferTrackItem updatedItem) onItemUpdated,
    void Function(int completedCount)? onPass1Progress,
    void Function()? onPass2Started,
    void Function(YtmRateLimitException error)? onRateLimited,
    bool pauseOnRateLimit = true,
  }) async {
    final results = List<SpotifyTransferTrackItem>.from(initialItems);
    if (results.isEmpty) return const [];

    var consecutiveRateLimits = 0;
    var lastResumeEpoch = gate.resumeEpoch;
    YtmRateLimitException? fatalRateLimit;

    // -------------------- Pass 1: Songs-only --------------------
    final pass1Queue = Queue<int>.from([
      for (var i = 0; i < results.length; i++)
        if (!results[i].isResolved) i,
    ]);
    var pass1Completed = results.where((i) => i.isResolved).length;

    Future<void> pass1Worker() async {
      while (!gate.isCancelled && !gate.isPaused && fatalRateLimit == null) {
        if (pass1Queue.isEmpty) return;
        final idx = pass1Queue.removeFirst();
        final item = results[idx];
        var rateLimitAttempts = 0;

        while (!gate.isCancelled && fatalRateLimit == null) {
          if (gate.isPaused) {
            pass1Queue.addFirst(idx);
            if (results[idx].status != SpotifyMatchStatus.pending) {
              final reverted = item.copyWith(status: SpotifyMatchStatus.pending);
              results[idx] = reverted;
              onItemUpdated(reverted);
            }
            return;
          }

          final searching = item.copyWith(status: SpotifyMatchStatus.searching);
          results[idx] = searching;
          onItemUpdated(searching);

          try {
            final outcome = await _searchSingleTrackPass1(
              item.spotifyTrack,
              session: ytmSession,
            );
            if (gate.isCancelled) return;
            consecutiveRateLimits = 0;
            final updated = item.copyWith(
              status: outcome.status,
              candidates: outcome.candidates,
              selectedCandidateIndex: outcome.selectedCandidateIndex,
              clearSelectedCandidate: outcome.selectedCandidateIndex == null,
            );
            results[idx] = updated;
            pass1Completed++;
            onItemUpdated(updated);
            onPass1Progress?.call(pass1Completed);
            break;
          } on YtmRateLimitException catch (e) {
            if (gate.isCancelled) return;
            consecutiveRateLimits++;
            rateLimitAttempts++;

            // Keep throttled track pending so it is never misclassified as notFound.
            final reverted = item.copyWith(status: SpotifyMatchStatus.pending);
            results[idx] = reverted;
            onItemUpdated(reverted);

            final shouldPause =
                consecutiveRateLimits >= rateLimitPauseThreshold ||
                    rateLimitAttempts > maxRateLimitRetriesPerTrack;
            if (shouldPause || gate.isPaused) {
              pass1Queue.addFirst(idx);
              if (!pauseOnRateLimit) {
                fatalRateLimit = e;
                return;
              }
              if (!gate.isPaused) {
                gate.pause();
                onRateLimited?.call(e);
              }
              return;
            }

            final backoff = _computeRateLimitBackoff(
              attempt: rateLimitAttempts - 1,
              retryAfter: e.retryAfter,
            );
            if (!await gate.waitCancellable(backoff, _delayFn)) return;
          }
        }
      }
    }

    while (!gate.isCancelled &&
        pass1Queue.isNotEmpty &&
        fatalRateLimit == null) {
      if (!await gate.waitIfPaused()) break;
      if (gate.resumeEpoch != lastResumeEpoch) {
        lastResumeEpoch = gate.resumeEpoch;
        consecutiveRateLimits = 0;
      }
      final p1Workers = math.min(
        pass1Concurrency.clamp(1, 6),
        pass1Queue.length,
      );
      await Future.wait([for (var w = 0; w < p1Workers; w++) pass1Worker()]);
    }

    if (fatalRateLimit != null) {
      throw SpotifyPublicPlaylistException(
        SpotifyFetchErrorCode.rateLimited,
        fatalRateLimit!.message,
      );
    }
    if (gate.isCancelled) {
      return List<SpotifyTransferTrackItem>.unmodifiable(results);
    }

    // -------------------- Pass 2: Songs + Videos for uncertain/missing --------------------
    final pass2Queue = Queue<int>.from([
      for (var i = 0; i < results.length; i++)
        if (results[i].status == SpotifyMatchStatus.needsReview ||
            results[i].status == SpotifyMatchStatus.notFound)
          i,
    ]);

    if (pass2Queue.isNotEmpty) {
      onPass2Started?.call();

      Future<void> pass2Worker() async {
        while (!gate.isCancelled && !gate.isPaused && fatalRateLimit == null) {
          if (pass2Queue.isEmpty) return;
          final idx = pass2Queue.removeFirst();
          final current = results[idx];
          var rateLimitAttempts = 0;

          while (!gate.isCancelled && fatalRateLimit == null) {
            if (gate.isPaused) {
              pass2Queue.addFirst(idx);
              return;
            }

            try {
              final outcome = await _searchSingleTrackPass2(
                current.spotifyTrack,
                existingCandidates: current.candidates,
                session: ytmSession,
              );
              if (gate.isCancelled) return;
              consecutiveRateLimits = 0;
              final updated = current.copyWith(
                status: outcome.status,
                candidates: outcome.candidates,
                selectedCandidateIndex: outcome.selectedCandidateIndex,
                clearSelectedCandidate: outcome.selectedCandidateIndex == null,
              );
              results[idx] = updated;
              onItemUpdated(updated);
              break;
            } on YtmRateLimitException catch (e) {
              if (gate.isCancelled) return;
              consecutiveRateLimits++;
              rateLimitAttempts++;

              if (current.status == SpotifyMatchStatus.notFound) {
                final pending =
                    current.copyWith(status: SpotifyMatchStatus.pending);
                results[idx] = pending;
                onItemUpdated(pending);
              }

              final shouldPause =
                  consecutiveRateLimits >= rateLimitPauseThreshold ||
                      rateLimitAttempts > maxRateLimitRetriesPerTrack;
              if (shouldPause || gate.isPaused) {
                pass2Queue.addFirst(idx);
                if (!pauseOnRateLimit) {
                  fatalRateLimit = e;
                  return;
                }
                if (!gate.isPaused) {
                  gate.pause();
                  onRateLimited?.call(e);
                }
                return;
              }

              final backoff = _computeRateLimitBackoff(
                attempt: rateLimitAttempts - 1,
                retryAfter: e.retryAfter,
              );
              if (!await gate.waitCancellable(backoff, _delayFn)) return;
            }
          }
        }
      }

      while (!gate.isCancelled &&
          pass2Queue.isNotEmpty &&
          fatalRateLimit == null) {
        if (!await gate.waitIfPaused()) break;
        if (gate.resumeEpoch != lastResumeEpoch) {
          lastResumeEpoch = gate.resumeEpoch;
          consecutiveRateLimits = 0;
        }
        final p2Workers = math.min(
          pass2Concurrency.clamp(1, 4),
          pass2Queue.length,
        );
        await Future.wait([for (var w = 0; w < p2Workers; w++) pass2Worker()]);
      }

      if (fatalRateLimit != null) {
        throw SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.rateLimited,
          fatalRateLimit!.message,
        );
      }
    }

    return List<SpotifyTransferTrackItem>.unmodifiable(results);
  }

  Future<SpotifyTrackMatchOutcome> _searchSingleTrackPass1(
    SpotifyTrack track, {
    YouTubeAccountSession? session,
  }) async {
    final primaryQuery = SpotifyTrackMatcher.buildPrimaryQuery(track);
    final collected = <YtmMatchCandidate>[];

    if (primaryQuery.isNotEmpty) {
      try {
        final hits = await innerTubeService.searchSpotifyCandidates(
          primaryQuery,
          session: session,
          includeVideos: false,
          songLimit: 5,
          videoLimit: 0,
          hl: 'en',
        );
        collected.addAll(hits);
      } on YtmRateLimitException {
        rethrow;
      } catch (_) {
        // Handled cleanly below; Pass 2 or fallback query may still succeed.
      }
    }

    var outcome = SpotifyTrackMatcher.rankAndClassify(
      track,
      collected,
      maxSongs: 5,
      maxVideos: 0,
      maxTotal: 5,
    );

    if (outcome.status != SpotifyMatchStatus.matched) {
      final secondaryQuery = SpotifyTrackMatcher.buildSecondaryQuery(track);
      if (secondaryQuery != null && secondaryQuery.isNotEmpty) {
        try {
          final moreHits = await innerTubeService.searchSpotifyCandidates(
            secondaryQuery,
            session: session,
            includeVideos: false,
            songLimit: 5,
            videoLimit: 0,
            hl: 'en',
          );
          collected.addAll(moreHits);
          outcome = SpotifyTrackMatcher.rankAndClassify(
            track,
            collected,
            maxSongs: 5,
            maxVideos: 0,
            maxTotal: 5,
          );
        } on YtmRateLimitException {
          rethrow;
        } catch (_) {
          // Retain primary candidates.
        }
      }
    }

    return outcome;
  }

  Future<SpotifyTrackMatchOutcome> _searchSingleTrackPass2(
    SpotifyTrack track, {
    required List<SpotifyMatchCandidate> existingCandidates,
    YouTubeAccountSession? session,
  }) async {
    final query = SpotifyTrackMatcher.buildPrimaryQuery(track);
    final combined = <YtmMatchCandidate>[
      for (final c in existingCandidates)
        YtmMatchCandidate(
          song: c.song,
          videoId: c.videoId,
          title: c.title,
          artists: c.artists,
          album: c.album,
          durationMs: c.durationMs,
          artworkUrl: c.artworkUrl,
          isMusicVideo: c.isMusicVideo,
        ),
    ];

    if (query.isNotEmpty) {
      try {
        final broadHits = await innerTubeService.searchSpotifyCandidates(
          query,
          session: session,
          includeVideos: true,
          songLimit: 5,
          videoLimit: 3,
          hl: 'en',
        );
        combined.addAll(broadHits);
      } on YtmRateLimitException {
        rethrow;
      } catch (_) {
        // Keep existing candidates if Pass 2 lookup fails.
      }
    }

    return SpotifyTrackMatcher.rankAndClassify(
      track,
      combined,
      maxSongs: 5,
      maxVideos: 3,
      maxTotal: 7,
    );
  }

  /// Manual YTM search helper for Stage 3 Review (returns ranked Songs + Videos
  /// up to 7 candidates).
  Future<List<SpotifyMatchCandidate>> manualSearch({
    required SpotifyTrack track,
    required String query,
    YouTubeAccountSession? ytmSession,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final hits = await innerTubeService.searchSpotifyCandidates(
      trimmed,
      session: ytmSession,
      includeVideos: true,
      songLimit: 5,
      videoLimit: 3,
      hl: 'en',
    );
    final outcome = SpotifyTrackMatcher.rankAndClassify(
      track,
      hits,
      maxSongs: 5,
      maxVideos: 3,
      maxTotal: 7,
    );
    return outcome.candidates;
  }

  /// Creates the destination playlist (`pawsLocal` or `ytmPrivate`), persists
  /// tracks in FK-safe order, and builds sync entries.
  Future<SpotifyCreatePlaylistResult> createDestinationPlaylist({
    required SpotifyTransferDestination destination,
    required String playlistName,
    String? coverUrl,
    required String spotifyCanonicalUrl,
    required List<SpotifyTransferTrackItem> items,
    YouTubeAccountSession? ytmSession,
  }) async {
    final selectedCandidates = <SpotifyMatchCandidate>[];
    final notAddedItems = <SpotifyTransferTrackItem>[];
    var skippedInReview = 0;
    var notFoundCount = 0;

    final syncEntries = <SpotifySyncedTrackEntry>[];

    for (final item in items) {
      final candidate = item.selectedCandidate;
      if (item.skipped) {
        skippedInReview++;
        notAddedItems.add(item);
        syncEntries.add(
          SpotifySyncedTrackEntry(
            spotifyId: item.spotifyTrack.spotifyId,
            uri: item.spotifyTrack.uri,
            title: item.spotifyTrack.title,
            artists: item.spotifyTrack.artists,
            durationMs: item.spotifyTrack.durationMs,
            addedVideoId: null,
            status: item.status,
          ),
        );
      } else if (candidate == null ||
          item.status == SpotifyMatchStatus.notFound) {
        notFoundCount++;
        notAddedItems.add(item);
        syncEntries.add(
          SpotifySyncedTrackEntry(
            spotifyId: item.spotifyTrack.spotifyId,
            uri: item.spotifyTrack.uri,
            title: item.spotifyTrack.title,
            artists: item.spotifyTrack.artists,
            durationMs: item.spotifyTrack.durationMs,
            addedVideoId: null,
            status: SpotifyMatchStatus.notFound,
          ),
        );
      } else {
        selectedCandidates.add(candidate);
        syncEntries.add(
          SpotifySyncedTrackEntry(
            spotifyId: item.spotifyTrack.spotifyId,
            uri: item.spotifyTrack.uri,
            title: item.spotifyTrack.title,
            artists: item.spotifyTrack.artists,
            durationMs: item.spotifyTrack.durationMs,
            addedVideoId: candidate.videoId,
            status: item.status,
          ),
        );
      }
    }

    final deduped = SpotifyTrackMatcher.deduplicateByVideoId(selectedCandidates);
    final uniqueCandidates = deduped.unique;

    final String createdId;
    if (destination == SpotifyTransferDestination.ytmPrivate) {
      if (ytmSession == null || !ytmSession.isValid) {
        throw const SpotifyPublicPlaylistException(
          SpotifyFetchErrorCode.unexpected,
          'YouTube Music sign-in is required to create a private YTM playlist.',
        );
      }
      final videoIds =
          uniqueCandidates.map((c) => c.videoId).toList(growable: false);
      // Create playlist with first batch (up to 100), then append any remainder
      // using addTracksToPlaylist (which auto-chunks at 200).
      final initialBatch =
          videoIds.length > 100 ? videoIds.sublist(0, 100) : videoIds;
      createdId = await innerTubeService.createPlaylist(
        ytmSession,
        playlistName,
        description: 'Imported from $spotifyCanonicalUrl',
        privacyStatus: 'PRIVATE',
        videoIds: initialBatch,
      );
      if (videoIds.length > 100) {
        await innerTubeService.addTracksToPlaylist(
          ytmSession,
          createdId,
          videoIds.sublist(100),
        );
      }
    } else {
      final now = _nowFn();
      final songs = uniqueCandidates
          .map((c) => buildPlayableYtmSong(c, now: now))
          .toList(growable: false);

      // CRITICAL FK ORDER: upsert songs into `music_songs` BEFORE inserting
      // rows into `playlist_entries`.
      if (songs.isNotEmpty) {
        await songRepository.upsertSongs(songs);
      }

      createdId = await playlistRepository.createPlaylist(
        name: playlistName,
        description: 'Imported from $spotifyCanonicalUrl',
        cover: coverUrl,
      );

      for (final song in songs) {
        await playlistRepository.addSongToPlaylist(createdId, song.id);
      }
    }

    return SpotifyCreatePlaylistResult(
      createdPlaylistId: createdId,
      addedCount: uniqueCandidates.length,
      videoIdDuplicatesCount: deduped.duplicateCount,
      skippedInReviewCount: skippedInReview,
      notFoundCount: notFoundCount,
      notAddedItems: List<SpotifyTransferTrackItem>.unmodifiable(notAddedItems),
      syncedEntries: List<SpotifySyncedTrackEntry>.unmodifiable(syncEntries),
    );
  }

  /// Incrementally synchronizes a `Keep synced` playlist:
  /// 1. Re-fetches the public Spotify playlist (never wipes if 0 tracks).
  /// 2. Diffs via FIFO `carry_over` so only genuinely new tracks are searched.
  /// 3. Deduplicates matched videoIds against already-present playlist songs.
  /// 4. Appends newly matched songs (FK-safe `upsertSongs` -> `addSongToPlaylist`
  ///    for local playlists, or `addTracksToPlaylist` for private YTM).
  /// 5. Updates the persisted [SpotifySyncedPlaylist] record in [syncStore].
  Future<SpotifySyncResult> syncPlaylist(
    SpotifySyncedPlaylist record, {
    YouTubeAccountSession? ytmSession,
  }) async {
    try {
      final fetched = await spotifyService.fetchFullPlaylist(record.canonicalUrl);
      if (fetched.tracks.isEmpty) {
        return const SpotifySyncResult(
          errorCode: SpotifyFetchErrorCode.emptyPlaylist,
        );
      }

      // Deduplicate raw fetched tracks before diffing so duplicate entries
      // already collapsed during initial import are never re-searched as "new".
      final dedupedFetched =
          SpotifyTrackMatcher.deduplicateSpotifyTracks(fetched.tracks);

      final diff = SpotifySyncStore.diffNewTracks(
        previousEntries: record.entries,
        currentTracks: dedupedFetched.uniqueTracks,
      );

      if (diff.newTracks.isEmpty) {
        final updatedRecord = record.copyWith(
          coverUrl: fetched.coverUrl ?? record.coverUrl,
          lastSyncedAt: _nowFn().toUtc(),
          lastAddedCount: 0,
          consecutiveFailures: 0,
          entries: diff.carriedOverEntries,
        );
        await syncStore.upsert(updatedRecord);
        return const SpotifySyncResult(alreadyUpToDate: true);
      }

      // Deduplicate newly added Spotify tracks before searching.
      final dedupedNew =
          SpotifyTrackMatcher.deduplicateSpotifyTracks(diff.newTracks);

      final gate = SpotifyTransferGate();
      final pendingItems = [
        for (var i = 0; i < dedupedNew.uniqueTracks.length; i++)
          SpotifyTransferTrackItem(
            index: i,
            spotifyTrack: dedupedNew.uniqueTracks[i],
          ),
      ];

      final matchedItems = await matchTracks(
        initialItems: pendingItems,
        gate: gate,
        ytmSession: ytmSession,
        onItemUpdated: (_) {},
        pauseOnRateLimit: false,
      );

      // Collect existing videoIds already present in destination playlist to
      // guarantee zero duplicates.
      final existingVideoIds = <String>{
        for (final entry in diff.carriedOverEntries)
          if (entry.addedVideoId != null && entry.addedVideoId!.isNotEmpty)
            entry.addedVideoId!,
      };

      if (record.destination == SpotifyTransferDestination.pawsLocal) {
        final existingPlaylist = await playlistRepository.getPlaylistWithSongs(
          record.localPlaylistId,
        );
        if (existingPlaylist != null) {
          for (final song in existingPlaylist.songs) {
            if (song.id.startsWith('ytm_') && song.id.length > 4) {
              existingVideoIds.add(song.id.substring(4));
            } else if (song.filePath.startsWith('ytm://') &&
                song.filePath.length > 6) {
              existingVideoIds.add(song.filePath.substring(6));
            }
          }
        }
      }

      final candidatesToAdd = <SpotifyMatchCandidate>[];
      final newEntries = <SpotifySyncedTrackEntry>[];
      var needsReviewCount = 0;

      for (final item in matchedItems) {
        final candidate = item.selectedCandidate;
        if (item.status == SpotifyMatchStatus.matched && candidate != null) {
          final isNewVideo = existingVideoIds.add(candidate.videoId);
          if (isNewVideo) {
            candidatesToAdd.add(candidate);
          }
          newEntries.add(
            SpotifySyncedTrackEntry(
              spotifyId: item.spotifyTrack.spotifyId,
              uri: item.spotifyTrack.uri,
              title: item.spotifyTrack.title,
              artists: item.spotifyTrack.artists,
              durationMs: item.spotifyTrack.durationMs,
              addedVideoId: candidate.videoId,
              status: SpotifyMatchStatus.matched,
            ),
          );
        } else {
          if (item.status == SpotifyMatchStatus.needsReview) {
            needsReviewCount++;
          }
          newEntries.add(
            SpotifySyncedTrackEntry(
              spotifyId: item.spotifyTrack.spotifyId,
              uri: item.spotifyTrack.uri,
              title: item.spotifyTrack.title,
              artists: item.spotifyTrack.artists,
              durationMs: item.spotifyTrack.durationMs,
              addedVideoId: null,
              status: item.status,
            ),
          );
        }
      }

      if (candidatesToAdd.isNotEmpty) {
        if (record.destination == SpotifyTransferDestination.ytmPrivate) {
          if (ytmSession == null || !ytmSession.isValid) {
            throw const SpotifyPublicPlaylistException(
              SpotifyFetchErrorCode.unexpected,
              'YouTube Music sign-in is required to sync this YTM playlist.',
            );
          }
          await innerTubeService.addTracksToPlaylist(
            ytmSession,
            record.localPlaylistId,
            candidatesToAdd.map((c) => c.videoId).toList(growable: false),
          );
        } else {
          final now = _nowFn();
          final songs = candidatesToAdd
              .map((c) => buildPlayableYtmSong(c, now: now))
              .toList(growable: false);
          await songRepository.upsertSongs(songs);
          for (final song in songs) {
            await playlistRepository.addSongToPlaylist(
              record.localPlaylistId,
              song.id,
            );
          }
        }
      }

      final updatedRecord = record.copyWith(
        coverUrl: fetched.coverUrl ?? record.coverUrl,
        lastSyncedAt: _nowFn().toUtc(),
        lastAddedCount: candidatesToAdd.length,
        consecutiveFailures: 0,
        entries: List<SpotifySyncedTrackEntry>.unmodifiable([
          ...diff.carriedOverEntries,
          ...newEntries,
        ]),
      );
      await syncStore.upsert(updatedRecord);

      return SpotifySyncResult(
        addedCount: candidatesToAdd.length,
        needsReviewCount: needsReviewCount,
        alreadyUpToDate: candidatesToAdd.isEmpty && needsReviewCount == 0,
      );
    } on SpotifyPublicPlaylistException catch (e) {
      await syncStore.upsert(
        record.copyWith(consecutiveFailures: record.consecutiveFailures + 1),
      );
      return SpotifySyncResult(errorCode: e.code);
    } catch (_) {
      await syncStore.upsert(
        record.copyWith(consecutiveFailures: record.consecutiveFailures + 1),
      );
      return const SpotifySyncResult(
        errorCode: SpotifyFetchErrorCode.unexpected,
      );
    }
  }
}
