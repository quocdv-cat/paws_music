import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/lyrics/lrc_parser.dart';
import '../models/song.dart';
import '../repositories/lyrics_repository.dart';
import 'player_provider.dart';

final lyricsRepositoryProvider = Provider<LyricsRepository>((ref) {
  final repo = LyricsRepository();
  ref.onDispose(repo.close);
  return repo;
});

class LyricsDelayNotifier extends Notifier<int> {
  bool _hasLocalOverride = false;

  @override
  int build() {
    _hasLocalOverride = false;
    _loadSaved();
    return 0;
  }

  Future<void> _loadSaved() async {
    try {
      final saved = await ref.read(lyricsRepositoryProvider).getLyricsDelayMs();
      if (!ref.mounted || _hasLocalOverride) return;
      state = saved;
    } catch (_) {}
  }

  Future<void> setDelay(int ms) async {
    _hasLocalOverride = true;
    final next = ms.clamp(-3000, 3000);
    state = next;
    await ref.read(lyricsRepositoryProvider).setLyricsDelayMs(next);
  }

  Future<void> adjust(int deltaMs) async {
    _hasLocalOverride = true;
    final next = (state + deltaMs).clamp(-3000, 3000);
    state = next;
    await ref.read(lyricsRepositoryProvider).setLyricsDelayMs(next);
  }

  Future<void> reset() async {
    _hasLocalOverride = true;
    state = 0;
    await ref.read(lyricsRepositoryProvider).setLyricsDelayMs(0);
  }
}

final lyricsDelayMsProvider = NotifierProvider<LyricsDelayNotifier, int>(
  LyricsDelayNotifier.new,
);

final songLyricsProvider =
    FutureProvider.family<ParsedLyrics?, Song>((ref, song) async {
  final repository = ref.watch(lyricsRepositoryProvider);
  return repository.getLyricsForSong(song);
});

final currentSongLyricsProvider =
    FutureProvider<ParsedLyrics?>((ref) async {
  final currentSong = ref.watch(
    currentSongProvider.select((async) => async.asData?.value),
  );
  if (currentSong == null) return null;

  final repository = ref.watch(lyricsRepositoryProvider);
  return repository.getLyricsForSong(currentSong);
});

final activeLyricIndexProvider = Provider<int>((ref) {
  final progress = ref.watch(
    playbackProgressProvider.select((async) => async.asData?.value),
  );
  final lyrics = ref.watch(
    currentSongLyricsProvider.select((async) => async.asData?.value),
  );
  final delayMs = ref.watch(lyricsDelayMsProvider);

  if (progress == null || lyrics == null || !lyrics.isSynced) {
    return -1;
  }

  return lyrics.findActiveLineIndex(progress.position, extraOffsetMs: delayMs);
});
