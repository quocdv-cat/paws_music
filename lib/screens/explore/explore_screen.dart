import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/online/online_sources_service.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(strings.exploreTitle),
          bottom: TabBar(
            tabs: [
              Tab(
                icon: const Icon(Icons.play_circle_outline_rounded),
                text: strings.tabYouTubeMusic,
              ),
              Tab(
                icon: const Icon(Icons.radio_rounded),
                text: strings.tabInternetRadio,
              ),
              Tab(
                icon: const Icon(Icons.dns_rounded),
                text: strings.tabSubsonic,
              ),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _YouTubeMusicTab(),
            _InternetRadioTab(),
            _SubsonicTab(),
          ],
        ),
      ),
    );
  }
}

class _YouTubeMusicTab extends ConsumerStatefulWidget {
  const _YouTubeMusicTab();

  @override
  ConsumerState<_YouTubeMusicTab> createState() => _YouTubeMusicTabState();
}

class _YouTubeMusicTabState extends ConsumerState<_YouTubeMusicTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  final Set<String> _downloadingIds = {};

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchSubmitted(String value) {
    _debounce?.cancel();
    ref.read(ytmSearchQueryProvider.notifier).setQuery(value.trim());
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 550), () {
      if (mounted) {
        ref.read(ytmSearchQueryProvider.notifier).setQuery(value.trim());
      }
    });
  }

  Future<void> _downloadSong(Song song) async {
    if (_downloadingIds.contains(song.id)) return;
    setState(() => _downloadingIds.add(song.id));

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Downloading "${song.title}"...')),
      );
    }

    try {
      final localSong = await YouTubeMusicService.instance.downloadTrackToLocal(song);
      await ref.read(songRepositoryProvider).upsertSongs([localSong]);
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(homeScreenDataProvider);
      ref.invalidate(storageStatsProvider);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Downloaded "${song.title}" to Library')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _downloadingIds.remove(song.id));
      }
    }
  }

  Future<void> _startRadio(Song song) async {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;
    final playerSvc = ref.read(audioPlayerServiceProvider);
    await playerSvc.setQueue([song], startIndex: 0);
    await playerSvc.play();

    try {
      final related = await YouTubeMusicService.instance.getRelatedSongs(videoId);
      for (final track in related) {
        await playerSvc.addToQueue(track);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Radio started with ${related.length + 1} tracks')),
        );
      }
    } catch (_) {}
  }

  Future<void> _addToPlaylist(Song song) async {
    // Ensure song exists in DB before linking to a playlist
    await ref.read(songRepositoryProvider).upsertSongs([song]);
    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final playlistsAsync = ref.watch(playlistsProvider);
          return SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'Add to Playlist',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: playlistsAsync.when(
                    loading: () => const Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                    error: (e, _) => Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Error: $e'),
                    ),
                    data: (playlists) {
                      if (playlists.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('No playlists yet. Create one in Playlists tab.'),
                        );
                      }
                      return ListView.builder(
                        shrinkWrap: true,
                        itemCount: playlists.length,
                        itemBuilder: (_, idx) {
                          final pl = playlists[idx];
                          return ListTile(
                            leading: const Icon(Icons.playlist_play_rounded),
                            title: Text(pl.name),
                            onTap: () async {
                              await ref
                                  .read(playlistRepositoryProvider)
                                  .addSongToPlaylist(pl.id, song.id);
                              ref.invalidate(playlistWithSongsProvider(pl.id));
                              if (ctx.mounted) Navigator.pop(ctx);
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Added to "${pl.name}"')),
                                );
                              }
                            },
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final strings = ref.watch(appStringsProvider);
    final selectedCategory = ref.watch(ytmCategoryProvider);
    final query = ref.watch(ytmSearchQueryProvider);
    final tracksAsync = ref.watch(ytmTracksProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onChanged: _onSearchChanged,
            onSubmitted: _onSearchSubmitted,
            decoration: InputDecoration(
              hintText: strings.ytmSearchHint,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchSubmitted('');
                        setState(() {});
                      },
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              isDense: true,
            ),
          ),
        ),
        if (query.isEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: YouTubeMusicService.quickPickQueries.keys.map((cat) {
                final selected = selectedCategory == cat;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(cat),
                    selected: selected,
                    onSelected: (_) {
                      ref.read(ytmCategoryProvider.notifier).setCategory(cat);
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        Expanded(
          child: tracksAsync.when(
            loading: () => const SongListSkeleton(itemCount: 7),
            error: (e, _) => ErrorStateView(
              title: 'YouTube Music Error',
              message: e.toString(),
              onRetry: () => ref.invalidate(ytmTracksProvider),
            ),
            data: (songs) {
              if (songs.isEmpty) {
                return const EmptyStateView(
                  icon: Icons.music_off_rounded,
                  title: 'No Results',
                  message: 'Try another search query on YouTube Music.',
                );
              }
              return RefreshIndicator(
                onRefresh: () async => ref.invalidate(ytmTracksProvider),
                child: ListView.builder(
                  itemCount: songs.length,
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    final isDownloading = _downloadingIds.contains(song.id);

                    return ListTile(
                      leading: ArtworkImage(
                        artworkPath: song.artworkPath,
                        size: 52,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      title: Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: isDownloading
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : PopupMenuButton<String>(
                              onSelected: (value) async {
                                switch (value) {
                                  case 'play':
                                    await playerSvc.setQueue(songs, startIndex: index);
                                    await playerSvc.play();
                                  case 'next':
                                    await playerSvc.addNext(song);
                                  case 'queue':
                                    await playerSvc.addToQueue(song);
                                  case 'radio':
                                    await _startRadio(song);
                                  case 'download':
                                    await _downloadSong(song);
                                  case 'playlist':
                                    await _addToPlaylist(song);
                                }
                              },
                              itemBuilder: (ctx) => [
                                PopupMenuItem(value: 'play', child: Text(strings.playNow)),
                                PopupMenuItem(value: 'next', child: Text(strings.playNext)),
                                PopupMenuItem(value: 'queue', child: Text(strings.addToQueue)),
                                PopupMenuItem(value: 'radio', child: Text(strings.startRadio)),
                                PopupMenuItem(value: 'download', child: Text(strings.downloadLocal)),
                                PopupMenuItem(value: 'playlist', child: Text(strings.addToPlaylist)),
                              ],
                            ),
                      onTap: () async {
                        await playerSvc.setQueue(songs, startIndex: index);
                        await playerSvc.play();
                        if (context.mounted) {
                          context.push(AppRoutes.player);
                        }
                      },
                    );
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _InternetRadioTab extends ConsumerWidget {
  const _InternetRadioTab();

  Future<void> _showAddStationDialog(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController();
    final genreCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final added = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Radio Station'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Station Name'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: genreCtrl,
                decoration: const InputDecoration(labelText: 'Genre'),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: urlCtrl,
                decoration: const InputDecoration(
                  labelText: 'Stream URL',
                  hintText: 'https://...',
                ),
                validator: (v) {
                  if (v == null || !v.trim().startsWith('http')) {
                    return 'Enter valid http(s) stream URL';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final station = RadioStation(
                id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
                name: nameCtrl.text.trim(),
                genre: genreCtrl.text.trim().isEmpty
                    ? 'Live Radio'
                    : genreCtrl.text.trim(),
                streamUrl: urlCtrl.text.trim(),
                isCustom: true,
              );
              await ref.read(onlineSourcesServiceProvider).addCustomStation(station);
              ref.invalidate(radioStationsProvider);
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );

    nameCtrl.dispose();
    genreCtrl.dispose();
    urlCtrl.dispose();

    if (added == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Radio station added')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stationsAsync = ref.watch(radioStationsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);

    return Scaffold(
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add Custom Radio',
        onPressed: () => _showAddStationDialog(context, ref),
        child: const Icon(Icons.add_rounded),
      ),
      body: stationsAsync.when(
        loading: () => const SongListSkeleton(itemCount: 5),
        error: (e, _) => Center(child: Text('Error: $e')),
        data: (stations) {
          return ListView.builder(
            padding: const EdgeInsets.only(bottom: 80),
            itemCount: stations.length,
            itemBuilder: (context, index) {
              final station = stations[index];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                  child: Icon(
                    Icons.radio_rounded,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
                title: Text(station.name),
                subtitle: Text(station.genre),
                trailing: station.isCustom
                    ? IconButton(
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () async {
                          await ref
                              .read(onlineSourcesServiceProvider)
                              .removeCustomStation(station.id);
                          ref.invalidate(radioStationsProvider);
                        },
                      )
                    : const Icon(Icons.play_arrow_rounded),
                onTap: () async {
                  await playerSvc.setQueue([station.toSong()], startIndex: 0);
                  await playerSvc.play();
                  if (context.mounted) {
                    context.push(AppRoutes.player);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _SubsonicTab extends ConsumerStatefulWidget {
  const _SubsonicTab();

  @override
  ConsumerState<_SubsonicTab> createState() => _SubsonicTabState();
}

class _SubsonicTabState extends ConsumerState<_SubsonicTab> {
  final _urlCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();
  bool _testing = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    final config = SubsonicConfig(
      serverUrl: _urlCtrl.text.trim(),
      username: _userCtrl.text.trim(),
      password: _passCtrl.text,
    );
    if (!config.isConfigured) return;

    setState(() => _testing = true);
    final svc = ref.read(onlineSourcesServiceProvider);
    final ok = await svc.testConnection(config);
    if (ok) {
      await svc.saveSubsonicConfig(config);
      ref.invalidate(subsonicConfigProvider);
      ref.invalidate(subsonicTracksProvider);
    }
    if (mounted) {
      setState(() => _testing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ok
              ? 'Connected to Subsonic / Navidrome server!'
              : 'Connection failed. Check URL and credentials.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final configAsync = ref.watch(subsonicConfigProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);

    return configAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (config) {
        if (config == null || !config.isConfigured) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Connect Navidrome / Subsonic',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Stream your self-hosted lossless library securely via Subsonic API.',
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _urlCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Server URL',
                        hintText: 'https://music.example.com',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _userCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Username',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passCtrl,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'Password',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _testing ? null : _connect,
                      icon: _testing
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.link_rounded),
                      label: const Text('Test & Connect'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final tracksAsync = ref.watch(subsonicTracksProvider);

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      textInputAction: TextInputAction.search,
                      onSubmitted: (v) =>
                          ref.read(subsonicQueryProvider.notifier).setQuery(v),
                      decoration: InputDecoration(
                        hintText: 'Search Subsonic library...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Disconnect server',
                    icon: const Icon(Icons.logout_rounded),
                    onPressed: () async {
                      await ref.read(onlineSourcesServiceProvider).clearSubsonicConfig();
                      ref.invalidate(subsonicConfigProvider);
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: tracksAsync.when(
                loading: () => const SongListSkeleton(itemCount: 6),
                error: (e, _) => ErrorStateView(
                  title: 'Subsonic Error',
                  message: e.toString(),
                  onRetry: () => ref.invalidate(subsonicTracksProvider),
                ),
                data: (songs) {
                  if (songs.isEmpty) {
                    return const EmptyStateView(
                      icon: Icons.dns_rounded,
                      title: 'No Tracks Found',
                      message: 'Try searching or pull to refresh.',
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: () async => ref.invalidate(subsonicTracksProvider),
                    child: ListView.builder(
                      itemCount: songs.length,
                      itemBuilder: (context, index) {
                        final song = songs[index];
                        return ListTile(
                          leading: ArtworkImage(
                            artworkPath: song.artworkPath,
                            size: 48,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${song.artist} • ${song.format}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () async {
                            await playerSvc.setQueue(songs, startIndex: index);
                            await playerSvc.play();
                            if (context.mounted) {
                              context.push(AppRoutes.player);
                            }
                          },
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
