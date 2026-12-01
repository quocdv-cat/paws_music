import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/database/app_database.dart';
import '../repositories/song_repository.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final songRepositoryProvider = Provider<SongRepository>((ref) {
  return SongRepository(ref.watch(appDatabaseProvider));
});
