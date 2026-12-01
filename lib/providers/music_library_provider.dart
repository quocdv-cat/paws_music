import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/song.dart';
import 'database_provider.dart';

final librarySongsProvider = FutureProvider<List<Song>>((ref) async {
  final songRepository = ref.watch(songRepositoryProvider);
  return songRepository.getAllSongs();
});
