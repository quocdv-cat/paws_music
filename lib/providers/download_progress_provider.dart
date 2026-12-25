import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/youtube/youtube_music_service.dart';
import '../core/utils/user_friendly_error.dart';
import '../models/song.dart';
import 'database_provider.dart';
import 'discovery_provider.dart';
import 'library_provider.dart';
import 'music_library_provider.dart';
import 'online_music_provider.dart';
import 'player_provider.dart';
import 'settings_provider.dart';

/// SharedPreferences key controlling Material You dynamic wallpaper color.
const String kUseDynamicColorPrefKey = 'use_dynamic_color';

const MethodChannel _deviceInfoChannel =
    MethodChannel('com.example.paws_music/device_info');

/// Persisted preference controlling whether Material You dynamic colors from
/// the device wallpaper (Android 12+ / API 31+) are applied to the theme.
class UseDynamicColorNotifier extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(kUseDynamicColorPrefKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = AsyncData(enabled);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kUseDynamicColorPrefKey, enabled);
    } catch (_) {
      // Ignore persistence errors in restricted test environments.
    }
  }

  Future<void> toggle() => setEnabled(!(state.value ?? true));
}

final useDynamicColorProvider =
    AsyncNotifierProvider<UseDynamicColorNotifier, bool>(
  UseDynamicColorNotifier.new,
);

/// Reads the Android 12+ Material You ARGB seed color via the native
/// `com.example.paws_music/device_info` MethodChannel.
///
/// Returns `null` on Android < 12, non-Android platforms, web, errors, or
/// inside `FLUTTER_TEST`.
final materialYouSeedColorProvider = FutureProvider<Color?>((ref) async {
  if (kIsWeb ||
      Platform.environment.containsKey('FLUTTER_TEST') ||
      !Platform.isAndroid) {
    return null;
  }
  try {
    final seedArgb =
        await _deviceInfoChannel.invokeMethod<int>('getMaterialYouSeedColor');
    if (seedArgb == null) return null;
    return Color(seedArgb);
  } catch (_) {
    return null;
  }
});

/// Snapshot of an active, completed, or failed track download shown in
/// `DownloadProgressPill`.
@immutable
class DownloadProgressItem {
  const DownloadProgressItem({
    required this.songId,
    required this.title,
    this.progress,
    this.isCompleted = false,
    this.error,
  });

  final String songId;
  final String title;

  /// Normalized progress in `0.0..1.0`, or `null` when indeterminate.
  final double? progress;
  final bool isCompleted;
  final String? error;

  bool get hasError => error != null && error!.isNotEmpty;

  DownloadProgressItem copyWith({
    String? title,
    Object? progress = _unset,
    bool? isCompleted,
    Object? error = _unset,
  }) {
    return DownloadProgressItem(
      songId: songId,
      title: title ?? this.title,
      progress: identical(progress, _unset) ? this.progress : progress as double?,
      isCompleted: isCompleted ?? this.isCompleted,
      error: identical(error, _unset) ? this.error : error as String?,
    );
  }

  static const Object _unset = Object();

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is DownloadProgressItem &&
            other.songId == songId &&
            other.title == title &&
            other.progress == progress &&
            other.isCompleted == isCompleted &&
            other.error == error);
  }

  @override
  int get hashCode => Object.hash(songId, title, progress, isCompleted, error);
}

/// Manages active downloads rendered by `DownloadProgressPill`.
///
/// Download execution lives here on the provider's app-scoped [Ref] (never a
/// screen's [WidgetRef]) so downloads complete, persist to SQLite, and refresh
/// the Library even if the user navigates away from Player/Playlist/Explore.
class DownloadProgressNotifier extends Notifier<List<DownloadProgressItem>> {
  final Map<String, Timer> _dismissTimers = <String, Timer>{};
  final Map<String, YouTubeCancelToken> _activeTokens =
      <String, YouTubeCancelToken>{};
  final Map<String, Future<Song?>> _inFlightTracks = <String, Future<Song?>>{};
  final Map<String, YouTubeCancelToken> _activePlaylistTokens =
      <String, YouTubeCancelToken>{};

  @override
  List<DownloadProgressItem> build() {
    ref.onDispose(() {
      for (final timer in _dismissTimers.values) {
        timer.cancel();
      }
      _dismissTimers.clear();
      for (final token in _activeTokens.values) {
        token.cancel();
      }
      _activeTokens.clear();
      for (final token in _activePlaylistTokens.values) {
        token.cancel();
      }
      _activePlaylistTokens.clear();
      _inFlightTracks.clear();
    });
    return const <DownloadProgressItem>[];
  }

  bool isPlaylistDownloading(String playlistKey) =>
      _activePlaylistTokens.containsKey(playlistKey);

  void cancelPlaylistDownload(String playlistKey) {
    _activePlaylistTokens.remove(playlistKey)?.cancel();
  }

  /// Downloads a single YouTube Music track to local storage, persists it to
  /// SQLite, and invalidates Library/Home/Storage providers.
  ///
  /// Safe to fire-and-forget from any screen: closing the screen does not
  /// dispose this notifier or abort persistence.
  Future<Song?> enqueueTrackDownload(Song song) {
    if (!YouTubeMusicService.isYouTubeSong(song)) {
      return Future<Song?>.value(null);
    }
    final existing = _inFlightTracks[song.id];
    if (existing != null) return existing;

    final token = YouTubeCancelToken();
    _activeTokens[song.id] = token;
    startDownload(song.id, song.title);

    final future = _runTrackDownload(song, token);
    _inFlightTracks[song.id] = future;
    return future;
  }

  Future<Song?> _runTrackDownload(Song song, YouTubeCancelToken token) async {
    try {
      final quality = ref.read(audioPlayerServiceProvider).streamQuality;
      final localSong = await ref.read(youtubeBackendProvider).downloadToLocal(
            song,
            quality: quality,
            cancelToken: token,
            onProgress: (p) => updateProgress(song.id, p),
          );
      await ref.read(songRepositoryProvider).upsertSongs([localSong]);
      _invalidateLibraryAfterDownload();
      completeDownload(song.id);
      return localSong;
    } on YouTubeCancelledException {
      _removeItemOnly(song.id);
      return null;
    } catch (e) {
      final language = ref.read(appStringsProvider).language;
      final friendly = UserFriendlyError.format(e, language: language);
      failDownload(song.id, friendly);
      return null;
    } finally {
      if (identical(_activeTokens[song.id], token)) {
        _activeTokens.remove(song.id);
      }
      _inFlightTracks.remove(song.id);
    }
  }

  /// Downloads all not-yet-downloaded YouTube Music tracks in [songs]
  /// sequentially under [playlistKey]. Survives leaving the playlist screen;
  /// cancel via [cancelPlaylistDownload] or tapping dismiss on the pill.
  Future<({int done, int total, int skipped, bool cancelled})>
      enqueuePlaylistDownload(
    List<Song> songs, {
    required String playlistKey,
  }) async {
    if (_activePlaylistTokens.containsKey(playlistKey)) {
      return (done: 0, total: 0, skipped: 0, cancelled: false);
    }
    final songRepo = ref.read(songRepositoryProvider);
    final dbDownloadedIds = await songRepo.getDownloadedSongIds();

    bool isAlreadyDownloaded(Song s) {
      if (!YouTubeMusicService.isYouTubeSong(s)) return true;
      if (dbDownloadedIds.contains(s.id)) return true;
      final vid = YouTubeMusicService.extractVideoId(s.filePath) ??
          (s.id.startsWith('ytm_') && s.id.length > 4
              ? s.id.substring(4)
              : null);
      return vid != null &&
          vid.isNotEmpty &&
          dbDownloadedIds.contains('local_ytm_$vid');
    }

    final toDownload = songs
        .where((s) => !isAlreadyDownloaded(s))
        .toList(growable: false);
    final skipped = songs.length - toDownload.length;
    if (toDownload.isEmpty) {
      return (done: 0, total: 0, skipped: skipped, cancelled: false);
    }

    final cancelToken = YouTubeCancelToken();
    _activePlaylistTokens[playlistKey] = cancelToken;
    var done = 0;
    var cancelled = false;

    try {
      final backend = ref.read(youtubeBackendProvider);
      final quality = ref.read(audioPlayerServiceProvider).streamQuality;
      for (final track in toDownload) {
        if (cancelToken.isCancelled) {
          cancelled = true;
          break;
        }
        _activeTokens[track.id] = cancelToken;
        startDownload(track.id, track.title);
        try {
          final localSong = await backend.downloadToLocal(
            track,
            quality: quality,
            cancelToken: cancelToken,
            onProgress: (p) => updateProgress(track.id, p),
          );
          await songRepo.upsertSongs([localSong]);
          done++;
          _invalidateLibraryAfterDownload();
          completeDownload(track.id);
        } on YouTubeCancelledException {
          _removeItemOnly(track.id);
          cancelled = true;
          break;
        } catch (e) {
          final language = ref.read(appStringsProvider).language;
          final friendly = UserFriendlyError.format(e, language: language);
          failDownload(track.id, friendly);
          // Continue remaining tracks even if one fails.
        } finally {
          if (identical(_activeTokens[track.id], cancelToken)) {
            _activeTokens.remove(track.id);
          }
        }
      }
      return (
        done: done,
        total: toDownload.length,
        skipped: skipped,
        cancelled: cancelled,
      );
    } finally {
      if (identical(_activePlaylistTokens[playlistKey], cancelToken)) {
        _activePlaylistTokens.remove(playlistKey);
      }
    }
  }

  void _invalidateLibraryAfterDownload() {
    ref.invalidate(librarySongsProvider);
    ref.invalidate(paginatedLibrarySongsProvider);
    ref.invalidate(localSongCountProvider);
    ref.invalidate(downloadedSongsProvider);
    ref.invalidate(downloadedSongCountProvider);
    ref.invalidate(downloadedSongIdsProvider);
    ref.invalidate(albumsListProvider);
    ref.invalidate(artistsListProvider);
    ref.invalidate(homeScreenDataProvider);
    ref.invalidate(storageStatsProvider);
  }

  void startDownload(
    String songId,
    String title, {
    double? initialProgress,
  }) {
    _cancelTimer(songId);
    final normalized = initialProgress?.clamp(0.0, 1.0);
    final item = DownloadProgressItem(
      songId: songId,
      title: title,
      progress: normalized,
    );
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx >= 0) {
      final next = [...state];
      next[idx] = item;
      state = next;
    } else {
      state = [...state, item];
    }
  }

  void updateProgress(String songId, double? progress) {
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx < 0) return;
    final current = state[idx];
    if (current.isCompleted || current.hasError) return;
    final normalized = progress == null
        ? null
        : (progress.isFinite ? progress.clamp(0.0, 1.0) : null);
    if (current.progress == normalized) return;
    final next = [...state];
    next[idx] = current.copyWith(progress: normalized);
    state = next;
  }

  void completeDownload(
    String songId, {
    Duration autoDismissAfter = const Duration(seconds: 2),
  }) {
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(
      progress: 1.0,
      isCompleted: true,
      error: null,
    );
    state = next;
    _scheduleDismiss(songId, autoDismissAfter);
  }

  void failDownload(
    String songId,
    String error, {
    Duration autoDismissAfter = const Duration(seconds: 4),
  }) {
    final idx = state.indexWhere((e) => e.songId == songId);
    if (idx < 0) return;
    final next = [...state];
    next[idx] = next[idx].copyWith(
      isCompleted: false,
      error: error,
    );
    state = next;
    _scheduleDismiss(songId, autoDismissAfter);
  }

  void _removeItemOnly(String songId) {
    _cancelTimer(songId);
    final next = state.where((e) => e.songId != songId).toList(growable: false);
    if (next.length != state.length) {
      state = next;
    }
  }

  void dismiss(String songId) {
    _activeTokens.remove(songId)?.cancel();
    _removeItemOnly(songId);
  }

  void clearAll() {
    for (final timer in _dismissTimers.values) {
      timer.cancel();
    }
    _dismissTimers.clear();
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    for (final token in _activePlaylistTokens.values) {
      token.cancel();
    }
    _activePlaylistTokens.clear();
    if (state.isNotEmpty) {
      state = const <DownloadProgressItem>[];
    }
  }

  void _scheduleDismiss(String songId, Duration delay) {
    _cancelTimer(songId);
    _dismissTimers[songId] = Timer(delay, () {
      _dismissTimers.remove(songId);
      dismiss(songId);
    });
  }

  void _cancelTimer(String songId) {
    _dismissTimers.remove(songId)?.cancel();
  }
}

final downloadProgressProvider =
    NotifierProvider<DownloadProgressNotifier, List<DownloadProgressItem>>(
  DownloadProgressNotifier.new,
);
