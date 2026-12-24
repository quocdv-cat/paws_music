import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:just_audio/just_audio.dart' show ProcessingState;

import '../../../models/song.dart';
import '../diagnostics/app_logger.dart';
import '../lyrics/instrumental_filter.dart';
import 'audio_player_service.dart';
import 'notification_artwork_resolver.dart';

/// Lightweight playlist descriptor exposed to Android Auto browse trees.
@immutable
class PawsBrowsePlaylist {
  const PawsBrowsePlaylist({
    required this.id,
    required this.name,
    this.songCount = 0,
  });

  final String id;
  final String name;
  final int songCount;
}

/// Repository bridge powering Android Auto [PawsAudioHandler.getChildren],
/// [PawsAudioHandler.playFromMediaId], [PawsAudioHandler.search], and
/// [PawsAudioHandler.playFromSearch].
abstract class PawsMediaBrowseDelegate {
  Future<List<Song>> getRecentSongs({int limit = 25});
  Future<List<Song>> getFavoriteSongs({int limit = 50});
  Future<List<Song>> getLocalSongs({int limit = 50});
  Future<List<PawsBrowsePlaylist>> getPlaylists();
  Future<List<Song>> getPlaylistSongs(String playlistId);
  Future<List<Song>> searchSongs(String query, {int limit = 25});
  Future<Song?> getSongById(String songId);
}

/// Singleton lifecycle wrapper that initializes Android [AudioService] /
/// `MediaSessionCompat` once and binds it to [PawsAudioHandler].
class PawsMediaSessionService {
  PawsMediaSessionService._();

  static const String notificationChannelId = 'com.paws_music.channel.audio';
  static const String notificationChannelName = 'Pawse Playback';
  static const String notificationChannelDescription =
      'Music playback, lock screen, and Bluetooth media controls';
  static const Color notificationAccentColor = Color(0xFF65E9D4);

  static PawsAudioHandler? _handler;
  static PawsMediaBrowseDelegate? _pendingBrowseDelegate;
  static Future<void>? _initFuture;

  static PawsAudioHandler? get handler => _handler;
  static bool get isInitialized => _handler != null;

  static void attachBrowseDelegate(PawsMediaBrowseDelegate delegate) {
    _pendingBrowseDelegate = delegate;
    _handler?.setBrowseDelegate(delegate);
  }

  /// Initializes the single [AudioService] instance for Paws Music.
  ///
  /// Safe to call multiple times; subsequent calls await the same future and
  /// never spawn duplicate MediaSessions or Foreground Services.
  static Future<void> init({
    AudioPlayerService? playerService,
    NotificationArtworkResolver? artworkResolver,
  }) async {
    if (_handler != null) return;
    final inflight = _initFuture;
    if (inflight != null) {
      await inflight;
      return;
    }

    final future = _initInternal(
      playerService: playerService,
      artworkResolver: artworkResolver,
    );
    _initFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initFuture, future)) {
        _initFuture = null;
      }
    }
  }

  static Future<void> _initInternal({
    AudioPlayerService? playerService,
    NotificationArtworkResolver? artworkResolver,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    try {
      final service = playerService ?? AudioPlayerService.instance;
      final resolver = artworkResolver ?? NotificationArtworkResolver.instance;
      _handler = await AudioService.init(
        builder: () => PawsAudioHandler(
          playerService: service,
          artworkResolver: resolver,
          browseDelegate: _pendingBrowseDelegate,
        ),
        config: const AudioServiceConfig(
          androidNotificationChannelId: notificationChannelId,
          androidNotificationChannelName: notificationChannelName,
          androidNotificationChannelDescription: notificationChannelDescription,
          androidNotificationIcon: 'drawable/ic_stat_pawse',
          notificationColor: notificationAccentColor,
          androidNotificationOngoing: false,
          androidStopForegroundOnPause: true,
          androidNotificationClickStartsActivity: true,
          androidResumeOnClick: true,
          artDownscaleWidth: 512,
          artDownscaleHeight: 512,
          fastForwardInterval: Duration(seconds: 10),
          rewindInterval: Duration(seconds: 10),
        ),
      );
    } catch (e, st) {
      unawaited(
        AppLogger.e(
          'AudioService.init failed',
          tag: 'PawsMediaSession',
          error: e,
          stackTrace: st,
        ),
      );
    }
  }
}

/// Authoritative bridge between Android's system MediaSession (`audio_service`)
/// and Paws Music's [AudioPlayerService].
///
/// Enforces a single source of truth:
/// - External Media Notification, Lock Screen, and Bluetooth commands forward
///   directly into [AudioPlayerService].
/// - Every state/metadata/artwork/queue/settings change in [AudioPlayerService]
///   updates MediaSession without emitting redundant position IPC traffic.
class PawsAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  static const String browseRootRecent = 'paws_root_recent';
  static const String browseRootFavorites = 'paws_root_favorites';
  static const String browseRootPlaylists = 'paws_root_playlists';
  static const String browseRootLibrary = 'paws_root_library';
  static const String browsePlaylistPrefix = 'paws_playlist:';
  static const String browseTrackPrefix = 'paws_track:';

  PawsAudioHandler({
    AudioPlayerService? playerService,
    NotificationArtworkResolver? artworkResolver,
    PawsMediaBrowseDelegate? browseDelegate,
    this.fastForwardInterval = const Duration(seconds: 10),
    this.rewindInterval = const Duration(seconds: 10),
    this.maxQueueWindow = 50,
    DateTime Function()? clock,
  })  : _playerService = playerService ?? AudioPlayerService.instance,
        _artworkResolver =
            artworkResolver ?? NotificationArtworkResolver.instance,
        _clock = clock ?? DateTime.now {
    _browseDelegate = browseDelegate;
    _bindStreams();
  }

  final AudioPlayerService _playerService;
  final NotificationArtworkResolver _artworkResolver;
  PawsMediaBrowseDelegate? _browseDelegate;
  final Duration fastForwardInterval;

  void setBrowseDelegate(PawsMediaBrowseDelegate? delegate) {
    _browseDelegate = delegate;
  }
  final Duration rewindInterval;
  final int maxQueueWindow;
  final DateTime Function() _clock;

  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  bool _enableNotification = true;
  bool _disposed = false;

  String? _lastMediaIdentity;
  int _artworkRequestGen = 0;

  String? _liveLyricLine;
  String? _originalArtistForLiveLyric;
  String? _liveLyricSongId;

  String? _lastQueueSignature;
  int _queueWindowOffset = 0;

  PlaybackState? _lastBroadcastPlaybackState;
  DateTime? _lastPlaybackBroadcastAt;
  bool _lastNotificationVisible = false;

  void _bindStreams() {
    _enableNotification = _playerService.enableNotification;
    _subscriptions.add(
      _playerService.stateStream.listen(_handlePlayerState),
    );
    _subscriptions.add(
      _playerService.enableNotificationStream.listen((enabled) {
        if (_disposed || _enableNotification == enabled) return;
        _enableNotification = enabled;
        if (!enabled) {
          clearLiveLyricLine();
        }
        _lastMediaIdentity = null;
        _lastQueueSignature = null;
        _handlePlayerState(_playerService.currentState, forcePlaybackSync: true);
      }),
    );
    _handlePlayerState(_playerService.currentState, forcePlaybackSync: true);
  }

  /// Synchronizes [mediaItem], bounded [queue], and throttled [playbackState]
  /// with the current [AudioPlayerService] snapshot.
  void _handlePlayerState(
    PlayerStateModel state, {
    bool forcePlaybackSync = false,
  }) {
    if (_disposed) return;

    final song = state.currentSong;
    if (song == null || state.queue.isEmpty) {
      _emitClearedState();
      return;
    }

    final hidePausedNotification =
        !_enableNotification && !state.isPlaying && !state.isTransitioningTrack;
    _syncQueueWindow(state);
    _syncMediaItem(song, state.duration);

    if (!state.isPlaying && !state.isTransitioningTrack) {
      clearLiveLyricLine();
    }

    if (hidePausedNotification) {
      _emitHiddenIdleState();
      return;
    }

    _syncPlaybackState(state, force: forcePlaybackSync);
  }

  void _emitClearedState() {
    ++_artworkRequestGen;
    _lastMediaIdentity = null;
    _liveLyricLine = null;
    _originalArtistForLiveLyric = null;
    _liveLyricSongId = null;
    if (_lastQueueSignature != null || queue.value.isNotEmpty) {
      _lastQueueSignature = null;
      _queueWindowOffset = 0;
      queue.add(const <MediaItem>[]);
    }
    if (mediaItem.valueOrNull != null) {
      mediaItem.add(null);
    }
    _emitHiddenIdleState();
  }

  void _emitHiddenIdleState() {
    final current = playbackState.valueOrNull ?? PlaybackState();
    if (!_lastNotificationVisible &&
        current.processingState == AudioProcessingState.idle &&
        !current.playing) {
      return;
    }
    _lastNotificationVisible = false;
    final idleState = PlaybackState(
      controls: const <MediaControl>[],
      systemActions: const <MediaAction>{},
      androidCompactActionIndices: const <int>[],
      processingState: AudioProcessingState.idle,
      playing: false,
      updatePosition: Duration.zero,
      bufferedPosition: Duration.zero,
      speed: 1.0,
      repeatMode: _mapRepeatMode(_playerService.currentState.repeatMode),
      shuffleMode: _mapShuffleMode(_playerService.currentState.shuffleMode),
    );
    _lastBroadcastPlaybackState = idleState;
    _lastPlaybackBroadcastAt = _clock();
    playbackState.add(idleState);
  }

  MediaItem _toMediaItem(
    Song song, {
    Duration? durationOverride,
    ResolvedNotificationArtwork? artwork,
  }) {
    final resolvedDuration = song.duration > 0
        ? Duration(milliseconds: song.duration)
        : (durationOverride != null && durationOverride > Duration.zero
            ? durationOverride
            : null);

    if (!_enableNotification) {
      return MediaItem(
        id: song.id,
        title: 'Pawse',
        duration: resolvedDuration,
      );
    }

    final cleanArtist =
        song.artist.trim().isNotEmpty ? song.artist.trim() : null;
    final cleanAlbum =
        song.album.trim().isNotEmpty ? song.album.trim() : null;

    return MediaItem(
      id: song.id,
      title: song.title.trim().isNotEmpty ? song.title.trim() : 'Pawse',
      artist: cleanArtist,
      album: cleanAlbum,
      duration: resolvedDuration,
      artUri: artwork?.artUri,
      extras: (artwork != null && artwork.extras.isNotEmpty)
          ? artwork.extras
          : null,
    );
  }

  void _syncMediaItem(Song song, Duration playerDuration) {
    final effectiveDurationMs = song.duration > 0
        ? song.duration
        : (playerDuration > Duration.zero ? playerDuration.inMilliseconds : 0);

    final identity = [
      _enableNotification ? '1' : '0',
      song.id,
      song.filePath,
      song.title,
      song.artist,
      song.album,
      song.artworkPath ?? '',
      effectiveDurationMs.toString(),
    ].join('\u0000');

    if (identity == _lastMediaIdentity) {
      return;
    }
    _lastMediaIdentity = identity;

    if (_liveLyricSongId != song.id) {
      _liveLyricLine = null;
      _originalArtistForLiveLyric = null;
      _liveLyricSongId = null;
    }

    if (!_enableNotification) {
      _liveLyricLine = null;
      _originalArtistForLiveLyric = null;
      _liveLyricSongId = null;
      ++_artworkRequestGen;
      mediaItem.add(_toMediaItem(song, durationOverride: playerDuration));
      return;
    }

    final syncArt = _artworkResolver.resolveCachedSync(song);
    final immediateItem = _toMediaItem(
      song,
      durationOverride: playerDuration,
      artwork: syncArt,
    );
    // Publish metadata synchronously first so old track metadata/art never
    // lingers in the notification while async disk/network art resolves.
    mediaItem.add(immediateItem);

    final reqGen = ++_artworkRequestGen;
    unawaited(
      _resolveAndPublishArtwork(
        song: song,
        baseItem: immediateItem,
        requestGen: reqGen,
      ),
    );
  }

  Future<void> _resolveAndPublishArtwork({
    required Song song,
    required MediaItem baseItem,
    required int requestGen,
  }) async {
    final resolved = await _artworkResolver.resolve(song);
    if (_disposed ||
        requestGen != _artworkRequestGen ||
        !_enableNotification ||
        _playerService.currentState.currentSong?.id != song.id) {
      return;
    }

    final currentArtUri = mediaItem.valueOrNull?.artUri;
    final currentExtras = mediaItem.valueOrNull?.extras;
    final nextExtras =
        resolved.extras.isNotEmpty ? resolved.extras : null;
    if (currentArtUri == resolved.artUri &&
        _mapsEqual(currentExtras, nextExtras)) {
      return;
    }

    final effectiveArtist =
        (_liveLyricSongId == song.id && _liveLyricLine != null)
            ? _liveLyricLine
            : baseItem.artist;

    mediaItem.add(
      MediaItem(
        id: baseItem.id,
        title: baseItem.title,
        artist: effectiveArtist,
        album: baseItem.album,
        duration: baseItem.duration,
        artUri: resolved.artUri,
        extras: nextExtras,
      ),
    );
  }

  // ==================== Opt-In Live Lyrics in Notification ====================

  /// Updates the active lyric line shown in the media notification's artist
  /// slot only when the text actually changes (zero per-frame IPC spam).
  ///
  /// Skips empty or instrumental placeholder lines and automatically clears
  /// when playback is not active or notifications are disabled.
  void updateLiveLyricLine(String? line) {
    if (_disposed || !_enableNotification) {
      clearLiveLyricLine();
      return;
    }

    final state = _playerService.currentState;
    final song = state.currentSong;
    if (song == null || (!state.isPlaying && !state.isTransitioningTrack)) {
      clearLiveLyricLine();
      return;
    }

    final trimmed = line?.trim();
    if (trimmed == null ||
        trimmed.isEmpty ||
        InstrumentalFilter.isPlaceholder(trimmed)) {
      clearLiveLyricLine();
      return;
    }

    if (_liveLyricSongId == song.id && _liveLyricLine == trimmed) {
      return;
    }

    final currentItem = mediaItem.valueOrNull;
    if (currentItem == null || currentItem.id != song.id) {
      return;
    }

    if (_liveLyricSongId != song.id || _liveLyricLine == null) {
      final cleanArtist = song.artist.trim();
      _originalArtistForLiveLyric = cleanArtist.isNotEmpty ? cleanArtist : null;
    }

    _liveLyricSongId = song.id;
    _liveLyricLine = trimmed;

    mediaItem.add(
      MediaItem(
        id: currentItem.id,
        title: currentItem.title,
        artist: trimmed,
        album: currentItem.album,
        duration: currentItem.duration,
        artUri: currentItem.artUri,
        extras: currentItem.extras,
      ),
    );
  }

  /// Immediately restores the original track artist in the media notification
  /// when live lyrics are toggled off, paused, stopped, or unavailable.
  void clearLiveLyricLine() {
    if (_liveLyricLine == null && _liveLyricSongId == null) {
      return;
    }

    final targetSongId = _liveLyricSongId;
    final originalArtist = _originalArtistForLiveLyric;
    _liveLyricLine = null;
    _originalArtistForLiveLyric = null;
    _liveLyricSongId = null;

    if (_disposed) return;

    final currentItem = mediaItem.valueOrNull;
    if (currentItem == null) return;
    if (targetSongId != null && currentItem.id != targetSongId) return;
    if (currentItem.artist == originalArtist) return;

    mediaItem.add(
      MediaItem(
        id: currentItem.id,
        title: currentItem.title,
        artist: originalArtist,
        album: currentItem.album,
        duration: currentItem.duration,
        artUri: currentItem.artUri,
        extras: currentItem.extras,
      ),
    );
  }

  void _syncQueueWindow(PlayerStateModel state) {
    final fullQueue = state.queue;
    if (fullQueue.isEmpty) {
      if (_lastQueueSignature != null) {
        _lastQueueSignature = null;
        _queueWindowOffset = 0;
        queue.add(const <MediaItem>[]);
      }
      return;
    }

    final windowSize = maxQueueWindow.clamp(1, fullQueue.length);
    final currentIdx = state.currentIndex.clamp(0, fullQueue.length - 1);

    int start = 0;
    int end = fullQueue.length;
    if (fullQueue.length > windowSize) {
      start = currentIdx - (windowSize ~/ 2);
      if (start < 0) start = 0;
      end = start + windowSize;
      if (end > fullQueue.length) {
        end = fullQueue.length;
        start = math.max(0, end - windowSize);
      }
    }

    final buffer = StringBuffer('${_enableNotification ? 1 : 0}:$start:$end:');
    for (var i = start; i < end; i++) {
      final s = fullQueue[i];
      buffer
        ..write(s.id)
        ..write('|')
        ..write(s.title)
        ..write('|')
        ..write(s.artist)
        ..write(';');
    }
    final sig = buffer.toString();
    if (sig == _lastQueueSignature) {
      return;
    }
    _lastQueueSignature = sig;
    _queueWindowOffset = start;

    final windowItems = List<MediaItem>.generate(
      end - start,
      (offset) => _toMediaItem(fullQueue[start + offset]),
      growable: false,
    );
    queue.add(windowItems);
  }

  void _syncPlaybackState(
    PlayerStateModel state, {
    bool force = false,
  }) {
    final isTransitioning = state.isTransitioningTrack;
    final hasNext = _playerService.hasNextTrack;
    final rawProcessingState = _mapProcessingState(state.processingState);
    // Keep Android's foreground service and wakelock alive across automatic
    // track handoffs (completed -> loading/buffering -> ready/playing) by
    // reporting active buffering + playing: true instead of a transient
    // completed/paused drop that triggers stopForeground(false).
    final processingState = isTransitioning &&
            (rawProcessingState == AudioProcessingState.completed ||
                rawProcessingState == AudioProcessingState.idle)
        ? AudioProcessingState.buffering
        : rawProcessingState;
    final playing = isTransitioning ||
        (state.isPlaying &&
            processingState != AudioProcessingState.idle &&
            processingState != AudioProcessingState.completed);

    final controls = <MediaControl>[
      MediaControl.skipToPrevious,
      if (playing) MediaControl.pause else MediaControl.play,
      if (hasNext) MediaControl.skipToNext,
      MediaControl.stop,
    ];
    final compactIndices = hasNext ? const <int>[0, 1, 2] : const <int>[0, 1];
    final repeatMode = _mapRepeatMode(state.repeatMode);
    final shuffleMode = _mapShuffleMode(state.shuffleMode);
    final maxWindowIdx = math.max(0, queue.value.length - 1);
    final mappedQueueIdx =
        (state.currentIndex - _queueWindowOffset).clamp(0, maxWindowIdx);
    final now = _clock();

    final prev = _lastBroadcastPlaybackState;
    if (!force && prev != null && _lastNotificationVisible) {
      final nonPositionUnchanged = prev.processingState == processingState &&
          prev.playing == playing &&
          _controlsEqual(prev.controls, controls) &&
          prev.speed == state.speed &&
          prev.repeatMode == repeatMode &&
          prev.shuffleMode == shuffleMode &&
          prev.queueIndex == mappedQueueIdx;

      if (nonPositionUnchanged) {
        final elapsedMs = _lastPlaybackBroadcastAt == null
            ? 0
            : now.difference(_lastPlaybackBroadcastAt!).inMilliseconds;
        final expectedPosMs = prev.playing
            ? prev.updatePosition.inMilliseconds +
                (elapsedMs * prev.speed).round()
            : prev.updatePosition.inMilliseconds;
        final posDeltaMs = (state.position.inMilliseconds - expectedPosMs).abs();
        final bufferedDeltaMs =
            (state.bufferedPosition - prev.bufferedPosition).inMilliseconds.abs();

        // While paused, propagate discrete position changes (e.g. cold-start
        // queue/position restore or manual seek) immediately; only throttle
        // continuous 5Hz position ticks during active playback.
        final isDiscretePausedPositionUpdate =
            !playing && !prev.playing && posDeltaMs > 0;

        // Suppress continuous 5Hz Binder position updates unless user sought /
        // playback jumped (>=1200ms skew) or 5s periodic drift anchor elapsed.
        if (!isDiscretePausedPositionUpdate &&
            posDeltaMs < 1200 &&
            bufferedDeltaMs < 2000 &&
            elapsedMs < 5000) {
          return;
        }
      }
    }

    final nextState = PlaybackState(
      controls: controls,
      systemActions: const <MediaAction>{
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.setRepeatMode,
        MediaAction.setShuffleMode,
      },
      androidCompactActionIndices: compactIndices,
      processingState: processingState,
      playing: playing,
      updatePosition: state.position,
      bufferedPosition: state.bufferedPosition,
      speed: state.speed,
      updateTime: now,
      repeatMode: repeatMode,
      shuffleMode: shuffleMode,
      queueIndex: mappedQueueIdx,
    );

    _lastNotificationVisible = processingState != AudioProcessingState.idle;
    _lastBroadcastPlaybackState = nextState;
    _lastPlaybackBroadcastAt = now;
    playbackState.add(nextState);
  }

  static AudioProcessingState _mapProcessingState(ProcessingState state) {
    return switch (state) {
      ProcessingState.idle => AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    };
  }

  static AudioServiceRepeatMode _mapRepeatMode(RepeatMode mode) {
    return switch (mode) {
      RepeatMode.off => AudioServiceRepeatMode.none,
      RepeatMode.one => AudioServiceRepeatMode.one,
      RepeatMode.all => AudioServiceRepeatMode.all,
    };
  }

  static RepeatMode _toPlayerRepeatMode(AudioServiceRepeatMode mode) {
    return switch (mode) {
      AudioServiceRepeatMode.none => RepeatMode.off,
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group =>
        RepeatMode.all,
    };
  }

  static AudioServiceShuffleMode _mapShuffleMode(ShuffleMode mode) {
    return mode == ShuffleMode.on
        ? AudioServiceShuffleMode.all
        : AudioServiceShuffleMode.none;
  }

  static bool _controlsEqual(List<MediaControl> a, List<MediaControl> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].action != b[i].action) return false;
    }
    return true;
  }

  static bool _mapsEqual(
    Map<String, dynamic>? a,
    Map<String, dynamic>? b,
  ) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (b[entry.key] != entry.value) return false;
    }
    return true;
  }

  // ==================== Android Auto Media Browse & Voice Search ====================

  MediaItem _toBrowseTrackItem(Song song, String contextId) {
    final duration = song.duration > 0
        ? Duration(milliseconds: song.duration)
        : null;
    final artPath = song.artworkPath?.trim();
    Uri? artUri;
    if (artPath != null && artPath.isNotEmpty) {
      if (artPath.startsWith('http://') ||
          artPath.startsWith('https://') ||
          artPath.startsWith('content://')) {
        artUri = Uri.tryParse(artPath);
      } else {
        artUri = Uri.file(artPath);
      }
    }
    return MediaItem(
      id: '$browseTrackPrefix$contextId:${song.id}',
      title: song.title,
      artist: song.artist,
      album: song.album,
      duration: duration,
      artUri: artUri,
      playable: true,
    );
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async {
    final delegate = _browseDelegate;
    if (parentMediaId == AudioService.recentRootId) {
      if (delegate == null) return const <MediaItem>[];
      final recent = await delegate.getRecentSongs(limit: 15);
      return recent
          .map((s) => _toBrowseTrackItem(s, 'recent'))
          .toList(growable: false);
    }

    if (parentMediaId == AudioService.browsableRootId) {
      return const <MediaItem>[
        MediaItem(
          id: browseRootRecent,
          title: 'Recent',
          playable: false,
        ),
        MediaItem(
          id: browseRootFavorites,
          title: 'Favorites',
          playable: false,
        ),
        MediaItem(
          id: browseRootPlaylists,
          title: 'Playlists',
          playable: false,
        ),
        MediaItem(
          id: browseRootLibrary,
          title: 'Library',
          playable: false,
        ),
      ];
    }

    if (delegate == null) return const <MediaItem>[];

    switch (parentMediaId) {
      case browseRootRecent:
        final songs = await delegate.getRecentSongs();
        return songs
            .map((s) => _toBrowseTrackItem(s, 'recent'))
            .toList(growable: false);
      case browseRootFavorites:
        final songs = await delegate.getFavoriteSongs();
        return songs
            .map((s) => _toBrowseTrackItem(s, 'favorites'))
            .toList(growable: false);
      case browseRootLibrary:
        final songs = await delegate.getLocalSongs();
        return songs
            .map((s) => _toBrowseTrackItem(s, 'library'))
            .toList(growable: false);
      case browseRootPlaylists:
        final playlists = await delegate.getPlaylists();
        return playlists
            .map(
              (pl) => MediaItem(
                id: '$browsePlaylistPrefix${pl.id}',
                title: pl.name,
                displaySubtitle: '${pl.songCount} songs',
                playable: false,
              ),
            )
            .toList(growable: false);
    }

    if (parentMediaId.startsWith(browsePlaylistPrefix)) {
      final playlistId = parentMediaId.substring(browsePlaylistPrefix.length);
      final songs = await delegate.getPlaylistSongs(playlistId);
      return songs
          .map((s) => _toBrowseTrackItem(s, 'playlist:$playlistId'))
          .toList(growable: false);
    }

    return const <MediaItem>[];
  }

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async {
    final delegate = _browseDelegate;
    if (delegate == null) return;

    String context = 'library';
    String songId = mediaId;
    if (mediaId.startsWith(browseTrackPrefix)) {
      final rest = mediaId.substring(browseTrackPrefix.length);
      if (rest.startsWith('playlist:')) {
        final parts = rest.split(':');
        if (parts.length >= 3) {
          context = '${parts[0]}:${parts[1]}';
          songId = parts.sublist(2).join(':');
        }
      } else {
        final sep = rest.indexOf(':');
        if (sep > 0) {
          context = rest.substring(0, sep);
          songId = rest.substring(sep + 1);
        }
      }
    }

    List<Song> songs;
    if (context == 'recent') {
      songs = await delegate.getRecentSongs();
    } else if (context == 'favorites') {
      songs = await delegate.getFavoriteSongs();
    } else if (context.startsWith('playlist:')) {
      final playlistId = context.substring('playlist:'.length);
      songs = await delegate.getPlaylistSongs(playlistId);
    } else {
      songs = await delegate.getLocalSongs();
    }

    final idx = songs.indexWhere((s) => s.id == songId);
    if (idx >= 0) {
      await _playerService.playQueue(songs, startIndex: idx);
      return;
    }

    final fallback = await delegate.getSongById(songId);
    if (fallback != null) {
      await _playerService.playQueue(<Song>[fallback]);
    }
  }

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final delegate = _browseDelegate;
    if (delegate == null) return const <MediaItem>[];
    final trimmed = query.trim();
    final songs = trimmed.isEmpty
        ? await delegate.getRecentSongs()
        : await delegate.searchSongs(trimmed);
    return songs
        .map((s) => _toBrowseTrackItem(s, 'search'))
        .toList(growable: false);
  }

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async {
    final delegate = _browseDelegate;
    if (delegate == null) return;
    final trimmed = query.trim();
    List<Song> songs;
    if (trimmed.isEmpty) {
      songs = await delegate.getRecentSongs();
      if (songs.isEmpty) {
        songs = await delegate.getLocalSongs();
      }
    } else {
      songs = await delegate.searchSongs(trimmed);
    }
    if (songs.isNotEmpty) {
      await _playerService.playQueue(songs);
    }
  }

  // ==================== External MediaSession Commands ====================

  @override
  Future<void> play() async {
    if (_playerService.currentState.currentSong == null) return;
    await _playerService.play();
  }

  @override
  Future<void> pause() async {
    await _playerService.pause();
  }

  @override
  Future<void> stop() async {
    clearLiveLyricLine();
    await _playerService.stop();
    // Ensure MediaSession transitions explicitly to idle so AudioService cancels
    // notification & foreground mode without disposing just_audio's AudioPlayer.
    _emitHiddenIdleState();
  }

  @override
  Future<void> skipToNext() async {
    await _playerService.next();
  }

  @override
  Future<void> skipToPrevious() async {
    await _playerService.previous();
  }

  @override
  Future<void> seek(Duration position) async {
    final dur = _playerService.currentState.duration;
    var clamped = position < Duration.zero ? Duration.zero : position;
    if (dur > Duration.zero && clamped > dur) {
      clamped = dur;
    }
    await _playerService.seek(clamped);
    if (!_disposed && _playerService.currentState.currentSong != null) {
      _syncPlaybackState(
        _playerService.currentState.copyWith(position: clamped),
        force: true,
      );
    }
  }

  @override
  Future<void> fastForward() => _seekByOffset(fastForwardInterval);

  @override
  Future<void> rewind() => _seekByOffset(-rewindInterval);

  Future<void> _seekByOffset(Duration offset) async {
    final s = _playerService.currentState;
    if (s.currentSong == null) return;
    await seek(s.position + offset);
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    final realIndex = _queueWindowOffset + index;
    if (realIndex < 0 || realIndex >= _playerService.currentState.queue.length) {
      return;
    }
    await _playerService.playIndex(realIndex);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    await _playerService.setRepeatMode(_toPlayerRepeatMode(repeatMode));
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final wantShuffle = shuffleMode != AudioServiceShuffleMode.none;
    final isShuffling =
        _playerService.currentState.shuffleMode == ShuffleMode.on;
    if (wantShuffle != isShuffling) {
      await _playerService.toggleShuffle();
    }
  }

  @override
  Future<void> setSpeed(double speed) async {
    await _playerService.setSpeed(speed);
  }

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        if (_playerService.currentState.isPlaying) {
          await pause();
        } else {
          await play();
        }
        break;
      case MediaButton.next:
        await skipToNext();
        break;
      case MediaButton.previous:
        await skipToPrevious();
        break;
    }
  }

  @override
  Future<void> onNotificationDeleted() async {
    await stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    final current = _playerService.currentState;
    if (!current.isPlaying && !current.isTransitioningTrack) {
      await stop();
    }
  }

  /// Releases internal stream subscriptions cleanly (primarily for unit tests).
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
  }
}
