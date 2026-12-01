import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/online/online_sources_service.dart';
import '../core/services/youtube/youtube_music_service.dart';
import '../models/song.dart';

final youtubeMusicServiceProvider = Provider<YouTubeMusicService>((ref) {
  return YouTubeMusicService.instance;
});

final onlineSourcesServiceProvider = Provider<OnlineSourcesService>((ref) {
  return OnlineSourcesService();
});

class YtmSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String q) => state = q;
}

final ytmSearchQueryProvider =
    NotifierProvider<YtmSearchQueryNotifier, String>(
  YtmSearchQueryNotifier.new,
);

class YtmCategoryNotifier extends Notifier<String> {
  @override
  String build() => 'Top Hits';

  void setCategory(String category) => state = category;
}

final ytmCategoryProvider =
    NotifierProvider<YtmCategoryNotifier, String>(
  YtmCategoryNotifier.new,
);

final ytmTracksProvider = FutureProvider<List<Song>>((ref) async {
  final service = ref.watch(youtubeMusicServiceProvider);
  final query = ref.watch(ytmSearchQueryProvider).trim();
  if (query.isNotEmpty) {
    return service.searchTracks(query);
  }
  final category = ref.watch(ytmCategoryProvider);
  return service.getQuickPicks(category);
});

final radioStationsProvider = FutureProvider<List<RadioStation>>((ref) async {
  return ref.watch(onlineSourcesServiceProvider).getAllRadioStations();
});

final subsonicConfigProvider = FutureProvider<SubsonicConfig?>((ref) async {
  return ref.watch(onlineSourcesServiceProvider).getSubsonicConfig();
});

class SubsonicQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String q) => state = q;
}

final subsonicQueryProvider =
    NotifierProvider<SubsonicQueryNotifier, String>(
  SubsonicQueryNotifier.new,
);

final subsonicTracksProvider = FutureProvider<List<Song>>((ref) async {
  final config = await ref.watch(subsonicConfigProvider.future);
  if (config == null || !config.isConfigured) return const [];

  final service = ref.watch(onlineSourcesServiceProvider);
  final query = ref.watch(subsonicQueryProvider).trim();
  if (query.isNotEmpty) {
    return service.searchSubsonic(config, query);
  }
  return service.getRandomSongs(config);
});
