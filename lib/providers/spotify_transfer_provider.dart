import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/spotify/spotify_public_playlist_service.dart';
import '../core/services/spotify/spotify_sync_store.dart';
import '../core/services/spotify/spotify_track_matcher.dart';
import '../core/services/spotify/spotify_transfer_models.dart';
import '../core/services/spotify/spotify_transfer_service.dart';
import '../core/services/youtube/youtube_auth_service.dart';
import 'database_provider.dart';
import 'library_provider.dart';
import 'music_library_provider.dart';
import 'online_music_provider.dart';
import 'settings_provider.dart';

// ==================== DI Service Providers ====================

final spotifyPublicPlaylistServiceProvider =
    Provider<SpotifyPublicPlaylistService>((ref) {
  final service = SpotifyPublicPlaylistService();
  ref.onDispose(service.close);
  return service;
});

final spotifySyncStoreProvider = Provider<SpotifySyncStore>((ref) {
  return const SpotifySyncStore();
});

final spotifyTransferServiceProvider = Provider<SpotifyTransferService>((ref) {
  return SpotifyTransferService(
    spotifyService: ref.watch(spotifyPublicPlaylistServiceProvider),
    innerTubeService: ref.watch(youtubeInnerTubeServiceProvider),
    songRepository: ref.watch(songRepositoryProvider),
    playlistRepository: ref.watch(playlistRepositoryProvider),
    syncStore: ref.watch(spotifySyncStoreProvider),
  );
});

// ==================== Synced Playlist Providers ====================

final spotifySyncedPlaylistsProvider =
    FutureProvider<List<SpotifySyncedPlaylist>>((ref) async {
  final store = ref.watch(spotifySyncStoreProvider);
  return store.loadAll();
});

final spotifySyncRecordProvider =
    FutureProvider.family<SpotifySyncedPlaylist?, String>(
        (ref, localPlaylistId) async {
  final all = await ref.watch(spotifySyncedPlaylistsProvider.future);
  for (final record in all) {
    if (record.localPlaylistId == localPlaylistId) return record;
  }
  return null;
});

// ==================== Main Transfer Controller ====================

/// Keeps background transfer state alive across screen pops/pushes (non-autoDispose
/// Riverpod 3 [NotifierProvider]).
final spotifyTransferProvider =
    NotifierProvider<SpotifyTransferNotifier, SpotifyTransferState>(
  SpotifyTransferNotifier.new,
);

class SpotifyTransferNotifier extends Notifier<SpotifyTransferState> {
  SpotifyTransferGate? _activeGate;
  int _previewGeneration = 0;
  int _transferGeneration = 0;
  DateTime? _transferStartedAt;
  DateTime? _searchStartedAt;

  @override
  SpotifyTransferState build() {
    ref.onDispose(() {
      _activeGate?.cancel();
      _activeGate = null;
    });
    return const SpotifyTransferState();
  }

  YouTubeAccountSession? get _ytmSession {
    final session = ref.read(ytmAccountProvider).asData?.value;
    if (session != null && session.isValid) return session;
    return null;
  }

  // -------------------- Stage 1: Input & Preview --------------------

  void setInputUrl(String url) {
    if (url.trim().isEmpty) {
      _previewGeneration++;
      state = state.copyWith(
        inputUrl: url,
        isLoadingPreview: false,
        clearPreview: true,
        clearPreviewError: true,
        targetPlaylistName: '',
        usedEmbedFallback: false,
      );
      return;
    }
    state = state.copyWith(inputUrl: url, clearPreviewError: true);
  }

  void setTargetPlaylistName(String name) =>
      state = state.copyWith(targetPlaylistName: name);

  void setKeepSynced(bool value) => state = state.copyWith(keepSynced: value);

  void setDestination(SpotifyTransferDestination destination) {
    if (destination == SpotifyTransferDestination.ytmPrivate &&
        _ytmSession == null) {
      return;
    }
    state = state.copyWith(destination: destination);
  }

  /// Validates the URL and fetches a fast Stage-1 preview (`limit=1`).
  Future<void> loadPreview(
    String rawUrl, {
    String? defaultNameTemplate,
  }) async {
    final trimmed = rawUrl.trim();
    final gen = ++_previewGeneration;

    if (trimmed.isEmpty) {
      state = state.copyWith(
        inputUrl: rawUrl,
        isLoadingPreview: false,
        clearPreview: true,
        clearPreviewError: true,
        targetPlaylistName: '',
        usedEmbedFallback: false,
      );
      return;
    }

    try {
      SpotifyPublicPlaylistService.parsePlaylistUrl(trimmed);
    } on SpotifyPublicPlaylistException catch (e) {
      state = state.copyWith(
        inputUrl: rawUrl,
        isLoadingPreview: false,
        clearPreview: true,
        previewErrorCode: e.code,
      );
      return;
    }

    state = state.copyWith(
      inputUrl: rawUrl,
      isLoadingPreview: true,
      clearPreviewError: true,
    );

    try {
      final service = ref.read(spotifyPublicPlaylistServiceProvider);
      final preview = await service.fetchPreview(
        trimmed,
        isCancelled: () => !ref.mounted || gen != _previewGeneration,
      );
      if (!ref.mounted || gen != _previewGeneration) return;

      final defaultName = defaultNameTemplate != null &&
              defaultNameTemplate.contains('{name}')
          ? defaultNameTemplate.replaceFirst('{name}', preview.name)
          : '${preview.name} from Spotify';

      final keepExistingCustomName = state.preview != null &&
          state.preview!.playlistId == preview.playlistId &&
          state.targetPlaylistName.trim().isNotEmpty;

      state = state.copyWith(
        isLoadingPreview: false,
        preview: preview,
        clearPreviewError: true,
        targetPlaylistName:
            keepExistingCustomName ? state.targetPlaylistName : defaultName,
        usedEmbedFallback: preview.usedEmbedFallback,
      );
    } on SpotifyPublicPlaylistException catch (e) {
      if (!ref.mounted || gen != _previewGeneration) return;
      if (e.code == SpotifyFetchErrorCode.cancelled) return;
      state = state.copyWith(
        isLoadingPreview: false,
        clearPreview: true,
        previewErrorCode: e.code,
      );
    } catch (_) {
      if (!ref.mounted || gen != _previewGeneration) return;
      state = state.copyWith(
        isLoadingPreview: false,
        clearPreview: true,
        previewErrorCode: SpotifyFetchErrorCode.unexpected,
      );
    }
  }

  // -------------------- Stage 2: Background Transfer --------------------

  /// Starts fetching the full public Spotify playlist and matching tracks on
  /// YouTube Music in the background (survives screen pop/push).
  Future<void> startTransfer() async {
    final url = state.preview?.canonicalUrl ?? state.inputUrl.trim();
    if (url.isEmpty) {
      state = state.copyWith(previewErrorCode: SpotifyFetchErrorCode.invalidUrl);
      return;
    }

    try {
      SpotifyPublicPlaylistService.parsePlaylistUrl(url);
    } on SpotifyPublicPlaylistException catch (e) {
      state = state.copyWith(previewErrorCode: e.code);
      return;
    }

    // Cancel any previous run before launching a new one.
    _activeGate?.cancel();
    final gate = SpotifyTransferGate();
    _activeGate = gate;
    final gen = ++_transferGeneration;
    _transferStartedAt = DateTime.now();
    _searchStartedAt = null;

    final effectiveDestination =
        (state.destination == SpotifyTransferDestination.ytmPrivate &&
                _ytmSession == null)
            ? SpotifyTransferDestination.pawsLocal
            : state.destination;

    state = state.copyWith(
      stage: SpotifyTransferStage.running,
      destination: effectiveDestination,
      isPaused: false,
      rateLimitedNotice: false,
      isCancelling: false,
      currentStep: SpotifyTransferStep.readSpotify,
      spotifyReadElapsedMs: 0,
      totalRawTracks: state.preview?.totalCount ?? 0,
      duplicatesRemoved: 0,
      items: const [],
      completedCount: 0,
      estimatedRemainingSeconds: 0,
      activeFilter: SpotifyTransferFilter.all,
      activeReviewIndex: 0,
      reviewTabShowsMatched: false,
      clearPreviewError: true,
      clearCreateError: true,
      clearManualSearchError: true,
      clearSummary: true,
    );

    final transferService = ref.read(spotifyTransferServiceProvider);
    final readStart = DateTime.now();

    try {
      final fullPlaylist = await transferService.spotifyService.fetchFullPlaylist(
        url,
        onProgress: (fetched, total) {
          if (!ref.mounted || gen != _transferGeneration || gate.isCancelled) {
            return;
          }
          state = state.copyWith(
            totalRawTracks: math.max(total, fetched),
          );
        },
        isCancelled: () =>
            !ref.mounted || gen != _transferGeneration || gate.isCancelled,
      );

      if (!ref.mounted || gen != _transferGeneration || gate.isCancelled) {
        return;
      }

      final readElapsedMs = DateTime.now().difference(readStart).inMilliseconds;
      final dedup = SpotifyTrackMatcher.deduplicateSpotifyTracks(
        fullPlaylist.tracks,
      );

      final initialItems = List<SpotifyTransferTrackItem>.generate(
        dedup.uniqueTracks.length,
        (i) => SpotifyTransferTrackItem(
          index: i,
          spotifyTrack: dedup.uniqueTracks[i],
        ),
      );

      final targetName = state.targetPlaylistName.trim().isNotEmpty
          ? state.targetPlaylistName.trim()
          : '${fullPlaylist.name} from Spotify';

      _searchStartedAt = DateTime.now();

      state = state.copyWith(
        preview: fullPlaylist,
        targetPlaylistName: targetName,
        currentStep: SpotifyTransferStep.searchYtm,
        spotifyReadElapsedMs: readElapsedMs,
        totalRawTracks: fullPlaylist.tracks.length,
        duplicatesRemoved: dedup.duplicatesRemoved,
        items: List<SpotifyTransferTrackItem>.unmodifiable(initialItems),
        completedCount: 0,
        estimatedRemainingSeconds:
            math.max(3, (initialItems.length / 4).ceil()),
        usedEmbedFallback: fullPlaylist.usedEmbedFallback,
      );

      final workingItems = List<SpotifyTransferTrackItem>.from(initialItems);

      final finalItems = await transferService.matchTracks(
        initialItems: initialItems,
        gate: gate,
        ytmSession: _ytmSession,
        onItemUpdated: (updated) {
          if (!ref.mounted ||
              gen != _transferGeneration ||
              gate.isCancelled ||
              state.stage != SpotifyTransferStage.running) {
            return;
          }
          if (updated.index >= 0 && updated.index < workingItems.length) {
            workingItems[updated.index] = updated;
          }
          final done = workingItems.where((i) => i.isResolved).length;
          state = state.copyWith(
            items: List<SpotifyTransferTrackItem>.unmodifiable(workingItems),
            completedCount: done,
            estimatedRemainingSeconds: _estimateRemainingSeconds(
              completed: done,
              total: workingItems.length,
            ),
          );
        },
        onRateLimited: (_) {
          if (!ref.mounted || gen != _transferGeneration || gate.isCancelled ||
              state.stage != SpotifyTransferStage.running) {
            return;
          }
          state = state.copyWith(isPaused: true, rateLimitedNotice: true);
        },
      );

      if (!ref.mounted ||
          gen != _transferGeneration ||
          gate.isCancelled ||
          state.stage != SpotifyTransferStage.running) {
        return;
      }

      final hasSuspicious = finalItems.any(
        (i) => i.status == SpotifyMatchStatus.needsReview,
      );

      state = state.copyWith(
        items: finalItems,
        completedCount: finalItems.length,
        estimatedRemainingSeconds: 0,
        isPaused: false,
        rateLimitedNotice: false,
        currentStep: hasSuspicious
            ? SpotifyTransferStep.reviewSuspicious
            : SpotifyTransferStep.createPlaylist,
      );
    } on SpotifyPublicPlaylistException catch (e) {
      if (!ref.mounted || gen != _transferGeneration) return;
      if (e.code == SpotifyFetchErrorCode.cancelled || gate.isCancelled) {
        _finishCancel();
        return;
      }
      state = state.copyWith(
        stage: SpotifyTransferStage.input,
        isPaused: false,
        rateLimitedNotice: false,
        isCancelling: false,
        previewErrorCode: e.code,
      );
    } catch (_) {
      if (!ref.mounted || gen != _transferGeneration) return;
      if (gate.isCancelled) {
        _finishCancel();
        return;
      }
      state = state.copyWith(
        stage: SpotifyTransferStage.input,
        isPaused: false,
        rateLimitedNotice: false,
        isCancelling: false,
        previewErrorCode: SpotifyFetchErrorCode.unexpected,
      );
    } finally {
      if (identical(_activeGate, gate)) {
        _activeGate = null;
      }
    }
  }

  int _estimateRemainingSeconds({required int completed, required int total}) {
    final remaining = total - completed;
    if (remaining <= 0) return 0;
    final started = _searchStartedAt;
    if (started == null || completed < 4) {
      return math.max(1, (remaining / 4).ceil());
    }
    final elapsedMs = DateTime.now().difference(started).inMilliseconds;
    if (elapsedMs < 500) return math.max(1, (remaining / 4).ceil());
    return math.max(1, ((remaining * (elapsedMs / completed)) / 1000).ceil());
  }

  void pause() {
    final gate = _activeGate;
    if (gate == null || gate.isCancelled || state.isPaused) return;
    gate.pause();
    state = state.copyWith(isPaused: true);
  }

  void resume() {
    final gate = _activeGate;
    if (gate == null || gate.isCancelled || !state.isPaused) return;
    gate.resume();
    state = state.copyWith(isPaused: false, rateLimitedNotice: false);
  }

  void cancel() {
    _transferGeneration++;
    _activeGate?.cancel();
    _activeGate = null;
    _finishCancel();
  }

  void _finishCancel() {
    state = state.copyWith(
      stage: SpotifyTransferStage.input,
      isPaused: false,
      rateLimitedNotice: false,
      isCancelling: false,
      currentStep: SpotifyTransferStep.readSpotify,
      items: const [],
      completedCount: 0,
      estimatedRemainingSeconds: 0,
      clearCreateError: true,
      clearManualSearchError: true,
      clearSummary: true,
    );
  }

  void setFilter(SpotifyTransferFilter filter) =>
      state = state.copyWith(activeFilter: filter);

  // -------------------- Stage 3: Review Suspicious Tracks --------------------

  /// Enters Stage 3 Review, optionally targeting a specific track index in
  /// `state.items` (e.g. when tapping a `needsReview` row in Stage 2).
  void openReview({int? trackIndex, bool? showMatched}) {
    if (state.stage == SpotifyTransferStage.running && !state.isSearchFinished) {
      return;
    }
    var tabMatched = showMatched ?? false;
    if (trackIndex != null &&
        trackIndex >= 0 &&
        trackIndex < state.items.length) {
      final item = state.items[trackIndex];
      if (item.status == SpotifyMatchStatus.matched) {
        tabMatched = true;
      } else if (item.status == SpotifyMatchStatus.needsReview) {
        tabMatched = false;
      }
    }

    final provisional = state.copyWith(
      stage: SpotifyTransferStage.review,
      currentStep: SpotifyTransferStep.reviewSuspicious,
      reviewTabShowsMatched: tabMatched,
      clearManualSearchError: true,
    );

    final queue = provisional.reviewQueueIndices;
    var activeIdx = 0;
    if (trackIndex != null) {
      final pos = queue.indexOf(trackIndex);
      if (pos >= 0) activeIdx = pos;
    }
    state = provisional.copyWith(activeReviewIndex: activeIdx);
  }

  void backToAllTracks() => state = state.copyWith(
        stage: SpotifyTransferStage.running,
        clearManualSearchError: true,
      );

  void setReviewTab({required bool showMatched}) => state = state.copyWith(
        reviewTabShowsMatched: showMatched,
        activeReviewIndex: 0,
        clearManualSearchError: true,
      );

  void selectCandidate(int candidateIndex) {
    final current = state.currentReviewItem;
    if (current == null) return;
    if (candidateIndex < 0 || candidateIndex >= current.candidates.length) {
      return;
    }
    final updatedItems = List<SpotifyTransferTrackItem>.from(state.items);
    updatedItems[current.index] = current.copyWith(
      selectedCandidateIndex: candidateIndex,
      skipped: false,
    );
    state = state.copyWith(
      items: List<SpotifyTransferTrackItem>.unmodifiable(updatedItems),
    );
  }

  Future<void> manualSearch(String query) async {
    final current = state.currentReviewItem;
    final trimmed = query.trim();
    if (current == null || trimmed.isEmpty) return;

    state = state.copyWith(
      isManualSearching: true,
      clearManualSearchError: true,
    );

    try {
      final service = ref.read(spotifyTransferServiceProvider);
      final candidates = await service.manualSearch(
        track: current.spotifyTrack,
        query: trimmed,
        ytmSession: _ytmSession,
      );
      if (!ref.mounted) return;

      final refreshed = state.currentReviewItem;
      if (refreshed == null || refreshed.index != current.index) {
        state = state.copyWith(isManualSearching: false);
        return;
      }

      final updatedItems = List<SpotifyTransferTrackItem>.from(state.items);
      updatedItems[refreshed.index] = refreshed.copyWith(
        candidates: candidates,
        selectedCandidateIndex: candidates.isNotEmpty ? 0 : null,
        clearSelectedCandidate: candidates.isEmpty,
        skipped: false,
        manualQuery: trimmed,
      );
      state = state.copyWith(
        isManualSearching: false,
        items: List<SpotifyTransferTrackItem>.unmodifiable(updatedItems),
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isManualSearching: false,
        manualSearchErrorCode: SpotifyFetchErrorCode.networkError,
      );
    }
  }

  Future<void> skipCurrent() => _markCurrentAndAdvance(skipped: true);

  Future<void> confirmCurrent() => _markCurrentAndAdvance(skipped: false);

  Future<void> _markCurrentAndAdvance({required bool skipped}) async {
    final current = state.currentReviewItem;
    if (current == null) return;
    final updatedItems = List<SpotifyTransferTrackItem>.from(state.items);
    updatedItems[current.index] = current.copyWith(skipped: skipped);
    final queue = state.reviewQueueIndices;
    final nextReviewIdx = state.activeReviewIndex + 1;
    state = state.copyWith(
      items: List<SpotifyTransferTrackItem>.unmodifiable(updatedItems),
      clearManualSearchError: true,
    );
    if (nextReviewIdx < queue.length) {
      state = state.copyWith(activeReviewIndex: nextReviewIdx);
    } else if (!state.reviewTabShowsMatched) {
      await createPlaylist();
    }
  }

  void previousReviewItem() {
    if (state.activeReviewIndex <= 0) return;
    state = state.copyWith(
      activeReviewIndex: state.activeReviewIndex - 1,
      clearManualSearchError: true,
    );
  }

  /// Accepts current selections for remaining unreviewed items and creates.
  Future<void> keepRestAndCreate() => createPlaylist();

  // -------------------- Stage 4: Create Playlist & Summary --------------------

  Future<void> createPlaylist() async {
    if (state.isCreatingPlaylist) return;

    state = state.copyWith(
      isCreatingPlaylist: true,
      currentStep: SpotifyTransferStep.createPlaylist,
      clearCreateError: true,
    );

    try {
      final service = ref.read(spotifyTransferServiceProvider);
      final preview = state.preview;
      final playlistName = state.targetPlaylistName.trim().isNotEmpty
          ? state.targetPlaylistName.trim()
          : (preview?.name ?? 'Spotify Playlist');
      final canonicalUrl = preview?.canonicalUrl ?? state.inputUrl.trim();
      final effectiveDest =
          (state.destination == SpotifyTransferDestination.ytmPrivate &&
                  _ytmSession == null)
              ? SpotifyTransferDestination.pawsLocal
              : state.destination;

      final result = await service.createDestinationPlaylist(
        destination: effectiveDest,
        playlistName: playlistName,
        coverUrl: preview?.coverUrl,
        spotifyCanonicalUrl: canonicalUrl,
        items: state.items,
        ytmSession: _ytmSession,
      );

      if (!ref.mounted) return;

      var syncedSaved = false;
      if (state.keepSynced && preview != null) {
        final syncRecord = SpotifySyncedPlaylist(
          localPlaylistId: result.createdPlaylistId,
          spotifyPlaylistId: preview.playlistId,
          canonicalUrl: preview.canonicalUrl,
          playlistName: playlistName,
          coverUrl: preview.coverUrl,
          destination: effectiveDest,
          lastSyncedAt: DateTime.now().toUtc(),
          lastAddedCount: result.addedCount,
          consecutiveFailures: 0,
          entries: result.syncedEntries,
        );
        await ref.read(spotifySyncStoreProvider).upsert(syncRecord);
        syncedSaved = true;
      }

      _invalidateLibraryAfterWrite(
        playlistId: result.createdPlaylistId,
        destination: effectiveDest,
      );

      final elapsedSeconds = _transferStartedAt != null
          ? math.max(
              1,
              DateTime.now().difference(_transferStartedAt!).inSeconds,
            )
          : 1;

      final summary = SpotifyTransferSummary(
        destination: effectiveDest,
        createdPlaylistId: result.createdPlaylistId,
        playlistName: playlistName,
        coverUrl: preview?.coverUrl,
        addedCount: result.addedCount,
        duplicatesCount:
            state.duplicatesRemoved + result.videoIdDuplicatesCount,
        skippedInReviewCount: result.skippedInReviewCount,
        notFoundCount: result.notFoundCount,
        elapsedSeconds: elapsedSeconds,
        synced: syncedSaved,
        notAddedItems: result.notAddedItems,
      );

      state = state.copyWith(
        stage: SpotifyTransferStage.summary,
        isCreatingPlaylist: false,
        summary: summary,
        clearCreateError: true,
      );
    } on SpotifyPublicPlaylistException catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isCreatingPlaylist: false,
        createErrorCode: e.code,
      );
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isCreatingPlaylist: false,
        createErrorCode: SpotifyFetchErrorCode.unexpected,
      );
    }
  }

  // -------------------- Keep Synced Operations --------------------

  Future<SpotifySyncResult> syncNow(String localPlaylistId) async {
    final store = ref.read(spotifySyncStoreProvider);
    final record = await store.getByLocalPlaylistId(localPlaylistId);
    if (record == null) {
      return const SpotifySyncResult(
        errorCode: SpotifyFetchErrorCode.privateOrNotFound,
      );
    }

    state = state.copyWith(
      activeSyncPlaylistId: localPlaylistId,
      clearLastSyncMessageCode: true,
    );

    try {
      final service = ref.read(spotifyTransferServiceProvider);
      final result = await service.syncPlaylist(
        record,
        ytmSession: _ytmSession,
      );
      if (!ref.mounted) return result;

      if (result.isSuccess) {
        _invalidateLibraryAfterWrite(
          playlistId: localPlaylistId,
          destination: record.destination,
        );
      } else {
        ref.invalidate(spotifySyncedPlaylistsProvider);
      }

      state = state.copyWith(
        clearActiveSyncPlaylistId: true,
        lastSyncMessageCode: result.errorCode,
      );
      return result;
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(
          clearActiveSyncPlaylistId: true,
          lastSyncMessageCode: SpotifyFetchErrorCode.unexpected,
        );
      }
      return const SpotifySyncResult(
        errorCode: SpotifyFetchErrorCode.unexpected,
      );
    }
  }

  Future<void> unlinkSync(String localPlaylistId) async {
    await ref.read(spotifySyncStoreProvider).removeByLocalPlaylistId(
          localPlaylistId,
        );
    if (!ref.mounted) return;
    ref.invalidate(spotifySyncedPlaylistsProvider);
    ref.invalidate(spotifySyncRecordProvider(localPlaylistId));
  }

  void reset() {
    _previewGeneration++;
    _transferGeneration++;
    _activeGate?.cancel();
    _activeGate = null;
    _transferStartedAt = null;
    _searchStartedAt = null;
    state = const SpotifyTransferState();
  }

  void _invalidateLibraryAfterWrite({
    required String playlistId,
    required SpotifyTransferDestination destination,
  }) {
    ref.invalidate(spotifySyncedPlaylistsProvider);
    ref.invalidate(spotifySyncRecordProvider(playlistId));

    if (destination == SpotifyTransferDestination.ytmPrivate) {
      ref.read(youtubeBackendProvider).invalidateUserCache();
      final vlId = playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
      ref.invalidate(ytmUserPlaylistsProvider);
      ref.invalidate(ytmPlaylistTracksProvider(playlistId));
      if (vlId != playlistId) {
        ref.invalidate(ytmPlaylistTracksProvider(vlId));
      }
      return;
    }

    // Local Paws Music playlist invalidations (mirroring invalidateLibrarySongLists
    // via Ref since Notifier holds Ref rather than WidgetRef).
    ref.invalidate(playlistsProvider);
    ref.invalidate(playlistWithSongsProvider(playlistId));
    ref.invalidate(playlistSongCountProvider(playlistId));
    ref.invalidate(storageStatsProvider);
    ref.invalidate(librarySongsProvider);
    ref.invalidate(paginatedLibrarySongsProvider);
    ref.invalidate(localSongCountProvider);
    ref.invalidate(downloadedSongsProvider);
    ref.invalidate(downloadedSongCountProvider);
    ref.invalidate(downloadedSongIdsProvider);
  }
}
