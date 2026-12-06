import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/metadata/song_credits_service.dart';
import '../models/song.dart';

final songCreditsServiceProvider = Provider<SongCreditsService>((ref) {
  final service = SongCreditsService();
  ref.onDispose(service.close);
  return service;
});

final songCreditsProvider =
    FutureProvider.family<SongCredits, Song>((ref, song) async {
  return ref.watch(songCreditsServiceProvider).resolveCredits(song);
});
