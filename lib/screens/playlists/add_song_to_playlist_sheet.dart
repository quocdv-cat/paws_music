import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';

class AddSongToPlaylistSheet extends ConsumerStatefulWidget {
  final String playlistId;
  final List<String> addedSongIds;

  const AddSongToPlaylistSheet({
    super.key,
    required this.playlistId,
    required this.addedSongIds,
  });

  @override
  ConsumerState<AddSongToPlaylistSheet> createState() => _AddSongToPlaylistSheetState();
}

class _AddSongToPlaylistSheetState extends ConsumerState<AddSongToPlaylistSheet> {
  String _searchQuery = '';
  late List<String> _currentAddedIds;

  @override
  void initState() {
    super.initState();
    _currentAddedIds = List.from(widget.addedSongIds);
  }

  @override
  Widget build(BuildContext context) {
    final paginatedState = ref.watch(paginatedLibrarySongsProvider);
    final query = _searchQuery.trim();

    Widget buildSongsList(
      ScrollController scrollController,
      List<Song> songs, {
      bool isLoadingMore = false,
    }) {
      if (songs.isEmpty) {
        return const Center(child: Text('No songs found'));
      }

      return NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (query.isEmpty &&
              notification.metrics.pixels >=
                  notification.metrics.maxScrollExtent - 300) {
            ref.read(paginatedLibrarySongsProvider.notifier).loadMore();
          }
          return false;
        },
        child: ListView.builder(
          controller: scrollController,
          itemCount: songs.length + (isLoadingMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= songs.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            final song = songs[index];
            final isAdded = _currentAddedIds.contains(song.id);

            return ListTile(
              title: Text(song.title),
              subtitle: Text(song.artist),
              trailing: isAdded
                  ? const Icon(Icons.check, color: Colors.green)
                  : IconButton(
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () async {
                        final repo = ref.read(playlistRepositoryProvider);
                        await repo.addSongToPlaylist(widget.playlistId, song.id);
                        setState(() {
                          _currentAddedIds.add(song.id);
                        });
                        ref.invalidate(playlistWithSongsProvider(widget.playlistId));
                        ref.invalidate(playlistsProvider);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Added ${song.title} to playlist'),
                              duration: const Duration(seconds: 1),
                            ),
                          );
                        }
                      },
                    ),
            );
          },
        ),
      );
    }

    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      maxChildSize: 0.9,
      minChildSize: 0.5,
      builder: (context, scrollController) {
        return Container(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Add Songs',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: TextField(
                  decoration: const InputDecoration(
                    labelText: 'Search songs',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (value) {
                    setState(() {
                      _searchQuery = value.toLowerCase();
                    });
                  },
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: query.isEmpty
                    ? (paginatedState.isLoadingInitial &&
                            paginatedState.songs.isEmpty
                        ? const Center(child: CircularProgressIndicator())
                        : paginatedState.error != null &&
                                paginatedState.songs.isEmpty
                            ? Center(child: Text('Error: ${paginatedState.error}'))
                            : buildSongsList(
                                scrollController,
                                paginatedState.songs,
                                isLoadingMore: paginatedState.isLoadingMore,
                              ))
                    : FutureBuilder<List<Song>>(
                        future: ref.read(songRepositoryProvider).searchSongsPage(
                              query: query,
                              limit: 100,
                              offset: 0,
                            ),
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                                  ConnectionState.waiting &&
                              !snapshot.hasData) {
                            return const Center(
                              child: CircularProgressIndicator(),
                            );
                          }
                          if (snapshot.hasError) {
                            return Center(child: Text('Error: ${snapshot.error}'));
                          }
                          return buildSongsList(
                            scrollController,
                            snapshot.data ?? const <Song>[],
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
