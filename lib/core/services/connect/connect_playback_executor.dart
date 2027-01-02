import 'dart:math' as math;

import '../../../models/song.dart';
import '../audio/audio_player_service.dart';
import 'connect_models.dart';

typedef ConnectCounterpartLookup = Future<Song?> Function(
  ConnectTrack localTrack,
);

typedef ConnectLanStreamResolver = Future<Song?> Function(
  ConnectTrack localTrack,
  ConnectLanStreamDescriptor descriptor,
);

/// Executes all 10 Pawse Connect v1 remote commands and builds/resolves
/// playback snapshots and handoff queues against [AudioPlayerService].
class ConnectPlaybackExecutor {
  ConnectPlaybackExecutor();

  double _volumeBeforeMute = 1.0;
  bool _isMuted = false;

  bool get isMuted => _isMuted;

  static String repeatWire(RepeatMode mode) {
    return switch (mode) {
      RepeatMode.all => 'all',
      RepeatMode.one => 'one',
      RepeatMode.off => 'off',
    };
  }

  ({List<ConnectTrack> items, int offset}) windowedTracks(
    List<Song> queue,
    int currentIndex,
  ) {
    if (queue.length <= ConnectTrack.maxQueueItems) {
      return (
        items: queue.map(ConnectTrack.fromSong).toList(growable: false),
        offset: 0,
      );
    }
    final maxStart = queue.length - ConnectTrack.maxQueueItems;
    final start = (currentIndex - 50).clamp(0, maxStart);
    final slice = queue.sublist(start, start + ConnectTrack.maxQueueItems);
    return (
      items: slice.map(ConnectTrack.fromSong).toList(growable: false),
      offset: start,
    );
  }

  ConnectStateSnapshot buildSnapshot({
    required PlayerStateModel playerState,
    required int revision,
    required String activeDeviceId,
    required int capturedServerMs,
    required bool queueOmitted,
  }) {
    final windowed = windowedTracks(playerState.queue, playerState.currentIndex);
    final currentTrack = playerState.currentSong == null
        ? null
        : ConnectTrack.fromSong(playerState.currentSong!);
    final playbackState = playerState.lastError != null
        ? ConnectPlaybackState.error
        : playerState.currentSong == null
            ? ConnectPlaybackState.idle
            : playerState.isPlaying
                ? ConnectPlaybackState.playing
                : ConnectPlaybackState.paused;

    return ConnectStateSnapshot(
      revision: revision,
      activeDeviceId: activeDeviceId,
      playbackState: playbackState,
      positionMs: playerState.position.inMilliseconds.clamp(0, 86400000),
      capturedServerMs: capturedServerMs,
      playbackRate: playerState.speed,
      volume: playerState.volume,
      muted: _isMuted || playerState.volume <= 0.001,
      repeatMode: repeatWire(playerState.repeatMode),
      shuffleMode: playerState.shuffleMode == ShuffleMode.on ? 'on' : 'off',
      currentIndex: (playerState.currentIndex - windowed.offset)
          .clamp(0, math.max(0, windowed.items.length - 1)),
      queueHash: ConnectStateSnapshot.computeQueueHash(windowed.items),
      queueOmitted: queueOmitted,
      queueTotalCount: playerState.queue.length > ConnectTrack.maxQueueItems
          ? playerState.queue.length
          : null,
      queueWindowOffset: windowed.offset,
      currentTrack: currentTrack,
      queue: queueOmitted ? const <ConnectTrack>[] : windowed.items,
    );
  }

  Future<bool> applyCommandAction(
    AudioPlayerService audio,
    ConnectCommand cmd,
  ) async {
    final p = cmd.params;
    switch (cmd.action) {
      case ConnectCommandAction.play:
        final idx = p['index'] is num ? (p['index'] as num).toInt() : null;
        final vid = p['videoId'] is String ? p['videoId'] as String : null;
        final posMs =
            p['positionMs'] is num ? (p['positionMs'] as num).toInt() : null;
        if (idx != null && idx >= 0 && idx < audio.currentState.queue.length) {
          await audio.playIndex(idx);
        } else if (vid != null) {
          final found = audio.currentState.queue
              .indexWhere((s) => s.filePath == 'ytm://$vid');
          if (found >= 0) await audio.playIndex(found);
        }
        if (posMs != null && posMs >= 0) {
          await audio.seek(Duration(milliseconds: posMs));
        }
        await audio.play();
        return true;

      case ConnectCommandAction.pause:
        await audio.pause();
        return true;

      case ConnectCommandAction.seek:
        final posMs =
            p['positionMs'] is num ? (p['positionMs'] as num).toInt() : null;
        final deltaMs =
            p['deltaMs'] is num ? (p['deltaMs'] as num).toInt() : null;
        final curMs = audio.currentState.position.inMilliseconds;
        final targetMs = posMs ?? (deltaMs != null ? curMs + deltaMs : curMs);
        await audio.seek(Duration(milliseconds: math.max(0, targetMs)));
        return true;

      case ConnectCommandAction.next:
        final count =
            (p['count'] is num ? (p['count'] as num).toInt() : 1).clamp(1, 20);
        for (var i = 0; i < count; i++) {
          await audio.next();
        }
        return true;

      case ConnectCommandAction.prev:
        final forcePrev = p['forcePrevious'] == true;
        if (!forcePrev && audio.currentState.position.inMilliseconds > 3000) {
          await audio.seek(Duration.zero);
        } else {
          await audio.previous();
        }
        return true;

      case ConnectCommandAction.setVolume:
        final muted = p['muted'] is bool ? p['muted'] as bool : null;
        final vol = p['volume'] is num
            ? (p['volume'] as num).toDouble().clamp(0.0, 1.0)
            : null;
        if (muted == true) {
          if (!_isMuted && audio.currentState.volume > 0.01) {
            _volumeBeforeMute = audio.currentState.volume;
          }
          _isMuted = true;
          await audio.setVolume(0.0);
        } else if (muted == false) {
          _isMuted = false;
          await audio.setVolume(vol ?? _volumeBeforeMute);
        } else if (vol != null) {
          _isMuted = vol <= 0.001;
          if (vol > 0.01) _volumeBeforeMute = vol;
          await audio.setVolume(vol);
        }
        return true;

      case ConnectCommandAction.setQueue:
        final songs = _parsePlayableSongs(audio, p['tracks']);
        if (songs.isEmpty) return false;
        final startIdx =
            (p['startIndex'] is num ? (p['startIndex'] as num).toInt() : 0)
                .clamp(0, songs.length - 1);
        final startPosMs = p['startPositionMs'] is num
            ? (p['startPositionMs'] as num).toInt()
            : null;
        final autoplay = p['autoplay'] != false;
        await audio.setQueue(songs, startIndex: startIdx);
        if (startPosMs != null && startPosMs > 0) {
          await audio.seek(Duration(milliseconds: startPosMs));
        }
        if (autoplay) {
          await audio.play();
        } else {
          await audio.pause();
        }
        return true;

      case ConnectCommandAction.addToQueue:
        final songs = _parsePlayableSongs(audio, p['tracks']);
        if (songs.isEmpty) return false;
        final placement = p['placement'] == 'next' ? 'next' : 'end';
        if (placement == 'next') {
          for (final song in songs.reversed) {
            await audio.addNext(song);
          }
        } else {
          for (final song in songs) {
            await audio.addToQueue(song);
          }
        }
        return true;

      case ConnectCommandAction.setRepeat:
        final mode = switch (p['mode']) {
          'all' => RepeatMode.all,
          'one' => RepeatMode.one,
          _ => RepeatMode.off,
        };
        await audio.setRepeatMode(mode);
        return true;

      case ConnectCommandAction.setShuffle:
        final enabled = p['enabled'] == true;
        final target = enabled ? ShuffleMode.on : ShuffleMode.off;
        if (audio.currentState.shuffleMode != target) {
          await audio.toggleShuffle();
        }
        return true;
    }
  }

  List<Song> _parsePlayableSongs(AudioPlayerService audio, Object? rawTracks) {
    if (rawTracks is! List) return const <Song>[];
    final localById = <String, Song>{
      for (final s in audio.currentState.queue) s.id: s,
    };
    final out = <Song>[];
    for (final raw in rawTracks.take(ConnectTrack.maxQueueItems)) {
      final track = ConnectTrack.tryParse(raw);
      if (track == null) continue;
      if (track.isYtm) {
        final song = track.toYtmSong();
        if (song != null) out.add(song);
      } else if (localById.containsKey(track.trackId)) {
        out.add(localById[track.trackId]!);
      }
    }
    return out;
  }

  /// Resolves a transferred snapshot queue honoring [policy] for local tracks
  /// and optional verified E2EE LAN Direct Stream descriptors with graceful fallback.
  Future<({List<Song> songs, int startIndex})?> resolveHandoffQueue({
    required ConnectStateSnapshot snapshot,
    required ConnectLocalTrackPolicy policy,
    required ConnectCounterpartLookup counterpartLookup,
    ConnectLanStreamDescriptor? lanStream,
    ConnectLanStreamResolver? lanStreamResolver,
  }) async {
    final current = snapshot.currentTrack;
    final rawQueue = snapshot.queue.isNotEmpty
        ? snapshot.queue
        : (current != null ? <ConnectTrack>[current] : const <ConnectTrack>[]);
    if (rawQueue.isEmpty) return null;

    final startRawIdx = snapshot.currentIndex.clamp(0, rawQueue.length - 1);
    final activeTrack = current ?? rawQueue[startRawIdx];
    final effectiveLan = lanStream ?? snapshot.lanStream;

    if (activeTrack.isLocal) {
      if (effectiveLan != null && lanStreamResolver != null) {
        final lanSong = await lanStreamResolver(activeTrack, effectiveLan);
        if (lanSong != null) {
          final songs = <Song>[];
          var targetIdx = 0;
          for (var i = 0; i < rawQueue.length; i++) {
            if (i == startRawIdx) {
              targetIdx = songs.length;
              songs.add(lanSong);
            } else {
              final song = rawQueue[i].toYtmSong();
              if (song != null) songs.add(song);
            }
          }
          return (songs: songs, startIndex: targetIdx);
        }
      }

      switch (policy) {
        case ConnectLocalTrackPolicy.reject:
          return null;
        case ConnectLocalTrackPolicy.skipToNextYtm:
          return _skipLocalToNextYtm(rawQueue, startRawIdx);
        case ConnectLocalTrackPolicy.matchYtmCounterpart:
          return _matchLocalToYtm(
            rawQueue,
            startRawIdx,
            activeTrack,
            counterpartLookup,
          );
        case ConnectLocalTrackPolicy.lanStream:
          // Graceful fallback chain when LAN Direct Stream times out or fails:
          // 1) Try matching a YTM counterpart, 2) skip to next YTM track, 3) null.
          final matched = await _matchLocalToYtm(
            rawQueue,
            startRawIdx,
            activeTrack,
            counterpartLookup,
          );
          if (matched != null) return matched;
          return _skipLocalToNextYtm(rawQueue, startRawIdx);
      }
    }

    final ytmSongs = <Song>[];
    var targetIdx = 0;
    for (var i = 0; i < rawQueue.length; i++) {
      final song = rawQueue[i].toYtmSong();
      if (song == null) continue;
      if (i == startRawIdx) {
        targetIdx = ytmSongs.length;
      }
      ytmSongs.add(song);
    }
    if (ytmSongs.isEmpty) {
      final single = activeTrack.toYtmSong();
      if (single == null) return null;
      return (songs: <Song>[single], startIndex: 0);
    }
    return (songs: ytmSongs, startIndex: targetIdx);
  }

  ({List<Song> songs, int startIndex})? _skipLocalToNextYtm(
    List<ConnectTrack> rawQueue,
    int startRawIdx,
  ) {
    final ytmSongs = <Song>[];
    int? targetIdx;
    for (var i = 0; i < rawQueue.length; i++) {
      final song = rawQueue[i].toYtmSong();
      if (song != null) {
        if (targetIdx == null && i >= startRawIdx) {
          targetIdx = ytmSongs.length;
        }
        ytmSongs.add(song);
      }
    }
    if (ytmSongs.isEmpty) return null;
    return (songs: ytmSongs, startIndex: targetIdx ?? 0);
  }

  Future<({List<Song> songs, int startIndex})?> _matchLocalToYtm(
    List<ConnectTrack> rawQueue,
    int startRawIdx,
    ConnectTrack activeTrack,
    ConnectCounterpartLookup counterpartLookup,
  ) async {
    final matched = await counterpartLookup(activeTrack);
    if (matched == null) return null;
    final songs = <Song>[];
    var targetIdx = 0;
    for (var i = 0; i < rawQueue.length; i++) {
      if (i == startRawIdx) {
        targetIdx = songs.length;
        songs.add(matched);
      } else {
        final song = rawQueue[i].toYtmSong();
        if (song != null) songs.add(song);
      }
    }
    return (songs: songs, startIndex: targetIdx);
  }
}
