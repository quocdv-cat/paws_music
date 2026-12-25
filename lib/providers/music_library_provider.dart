import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/youtube/youtube_music_service.dart';
import '../models/song.dart';
import 'database_provider.dart';

final librarySongsProvider = FutureProvider<List<Song>>((ref) async {
  final songRepository = ref.watch(songRepositoryProvider);
  return songRepository.getAllSongs();
});

final localSongCountProvider = FutureProvider<int>((ref) async {
  final songRepository = ref.watch(songRepositoryProvider);
  return songRepository.getLocalDeviceSongCount();
});

final localDurationProberProvider =
    Provider<Future<int> Function(String path)?>((ref) => null);

final downloadedSongsProvider = FutureProvider<List<Song>>((ref) async {
  final songRepository = ref.watch(songRepositoryProvider);
  final proberOverride = ref.watch(localDurationProberProvider);
  final songs = await songRepository.getDownloadedSongs();
  final hasMissing = songs.any(
    (s) => s.duration <= 0 && s.filePath.trim().isNotEmpty,
  );
  if (!hasMissing) return songs;

  final probed = await YouTubeMusicService.probeLocalDurationsBatch(
    songs,
    proberOverride: proberOverride,
  );
  if (probed.isEmpty) return songs;

  final updated = <Song>[];
  for (final song in songs) {
    final dur = probed[song.id];
    if (dur != null && dur > 0) {
      await songRepository.updateSongDuration(song.id, dur);
      updated.add(song.copyWith(duration: dur));
    } else {
      updated.add(song);
    }
  }
  return updated;
});

final downloadedSongCountProvider = FutureProvider<int>((ref) async {
  final songRepository = ref.watch(songRepositoryProvider);
  return songRepository.getDownloadedSongCount();
});

final downloadedSongIdsProvider = FutureProvider<Set<String>>((ref) async {
  final songRepository = ref.watch(songRepositoryProvider);
  return songRepository.getDownloadedSongIds();
});

/// Invalidates all library song list and count providers together so tag edits,
/// scans, deletes, favorites, and offline downloads never leave stale views.
void invalidateLibrarySongLists(WidgetRef ref) {
  ref.invalidate(librarySongsProvider);
  ref.invalidate(paginatedLibrarySongsProvider);
  ref.invalidate(localSongCountProvider);
  ref.invalidate(downloadedSongsProvider);
  ref.invalidate(downloadedSongCountProvider);
  ref.invalidate(downloadedSongIdsProvider);
}

class PaginatedSongsState {
  const PaginatedSongsState({
    this.songs = const [],
    this.totalCount = 0,
    this.isLoadingInitial = false,
    this.isLoadingMore = false,
    this.hasMore = true,
    this.sortBy = 'dateAdded',
    this.ascending = false,
    this.error,
  });

  final List<Song> songs;
  final int totalCount;
  final bool isLoadingInitial;
  final bool isLoadingMore;
  final bool hasMore;
  final String sortBy;
  final bool ascending;
  final Object? error;

  PaginatedSongsState copyWith({
    List<Song>? songs,
    int? totalCount,
    bool? isLoadingInitial,
    bool? isLoadingMore,
    bool? hasMore,
    String? sortBy,
    bool? ascending,
    Object? error,
    bool clearError = false,
  }) {
    return PaginatedSongsState(
      songs: songs ?? this.songs,
      totalCount: totalCount ?? this.totalCount,
      isLoadingInitial: isLoadingInitial ?? this.isLoadingInitial,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      sortBy: sortBy ?? this.sortBy,
      ascending: ascending ?? this.ascending,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class PaginatedLibrarySongsNotifier extends Notifier<PaginatedSongsState> {
  static const int pageSize = 200;

  int _generation = 0;
  bool _hasStartedInitialLoad = false;

  @override
  PaginatedSongsState build() {
    ref.watch(songRepositoryProvider);
    _generation++;
    _hasStartedInitialLoad = false;
    unawaited(
      Future.microtask(() {
        if (ref.mounted && !_hasStartedInitialLoad) {
          refresh();
        }
      }),
    );
    return const PaginatedSongsState(isLoadingInitial: true);
  }

  Future<void> refresh({String? sortBy, bool? ascending}) async {
    _hasStartedInitialLoad = true;
    final nextSortBy = sortBy ?? state.sortBy;
    final nextAscending = ascending ?? state.ascending;
    final gen = ++_generation;

    state = state.copyWith(
      isLoadingInitial: true,
      isLoadingMore: false,
      sortBy: nextSortBy,
      ascending: nextAscending,
      clearError: true,
    );

    try {
      final repo = ref.read(songRepositoryProvider);
      final results = await Future.wait<dynamic>([
        repo.getSongCount(),
        repo.getSongsPage(
          limit: pageSize,
          offset: 0,
          sortBy: nextSortBy,
          ascending: nextAscending,
        ),
      ]);
      if (!ref.mounted || gen != _generation) return;

      final total = results[0] as int;
      final firstPage = results[1] as List<Song>;
      state = state.copyWith(
        songs: firstPage,
        totalCount: total,
        isLoadingInitial: false,
        isLoadingMore: false,
        hasMore: firstPage.length >= pageSize && firstPage.length < total,
        clearError: true,
      );
    } catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        isLoadingInitial: false,
        isLoadingMore: false,
        error: error,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.isLoadingInitial || state.isLoadingMore || !state.hasMore) {
      return;
    }
    final gen = _generation;
    final offset = state.songs.length;
    final sortBy = state.sortBy;
    final ascending = state.ascending;

    state = state.copyWith(isLoadingMore: true, clearError: true);

    try {
      final repo = ref.read(songRepositoryProvider);
      final nextPage = await repo.getSongsPage(
        limit: pageSize,
        offset: offset,
        sortBy: sortBy,
        ascending: ascending,
      );
      if (!ref.mounted || gen != _generation) return;

      final existingIds = state.songs.map((s) => s.id).toSet();
      final merged = [
        ...state.songs,
        ...nextPage.where((s) => existingIds.add(s.id)),
      ];
      final hasMore = nextPage.length >= pageSize && merged.length < state.totalCount;
      state = state.copyWith(
        songs: merged,
        isLoadingMore: false,
        hasMore: hasMore,
        clearError: true,
      );
    } catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        isLoadingMore: false,
        error: error,
      );
    }
  }

  Future<void> setSort(String sortBy, bool ascending) async {
    if (state.sortBy == sortBy &&
        state.ascending == ascending &&
        !state.isLoadingInitial &&
        state.error == null) {
      return;
    }
    await refresh(sortBy: sortBy, ascending: ascending);
  }
}

final paginatedLibrarySongsProvider =
    NotifierProvider<PaginatedLibrarySongsNotifier, PaginatedSongsState>(
  PaginatedLibrarySongsNotifier.new,
);
