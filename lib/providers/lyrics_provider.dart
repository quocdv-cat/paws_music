import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/lyrics/lrc_parser.dart';
import '../models/song.dart';
import '../repositories/lyrics_repository.dart';
import 'player_provider.dart';

final lyricsRepositoryProvider = Provider<LyricsRepository>((ref) {
  return LyricsRepository();
});

class LyricsDelayNotifier extends Notifier<int> {
  @override
  int build() {
    _loadSaved();
    return 0;
  }

  Future<void> _loadSaved() async {
    try {
      final saved = await ref.read(lyricsRepositoryProvider).getLyricsDelayMs();
      state = saved;
    } catch (_) {}
  }

  Future<void> adjust(int deltaMs) async {
    final next = (state + deltaMs).clamp(-3000, 3000);
    state = next;
    await ref.read(lyricsRepositoryProvider).setLyricsDelayMs(next);
  }

  Future<void> reset() async {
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
  final currentSong = ref.watch(currentSongProvider).asData?.value;
  if (currentSong == null) return null;

  final repository = ref.watch(lyricsRepositoryProvider);
  return repository.getLyricsForSong(currentSong);
});

final activeLyricIndexProvider = Provider<int>((ref) {
  final progress = ref.watch(playbackProgressProvider).asData?.value;
  final lyrics = ref.watch(currentSongLyricsProvider).asData?.value;
  final delayMs = ref.watch(lyricsDelayMsProvider);

  if (progress == null || lyrics == null || !lyrics.isSynced) {
    return -1;
  }

  return lyrics.findActiveLineIndex(progress.position, extraOffsetMs: delayMs);
});
