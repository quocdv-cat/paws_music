import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
    final librarySongsAsync = ref.watch(librarySongsProvider);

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
                child: librarySongsAsync.when(
                  data: (songs) {
                    final filteredSongs = songs.where((song) {
                      return song.title.toLowerCase().contains(_searchQuery) ||
                             song.artist.toLowerCase().contains(_searchQuery);
                    }).toList();

                    if (filteredSongs.isEmpty) {
                      return const Center(child: Text('No songs found'));
                    }

                    return ListView.builder(
                      controller: scrollController,
                      itemCount: filteredSongs.length,
                      itemBuilder: (context, index) {
                        final song = filteredSongs[index];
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
                    );
                  },
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (error, stack) => Center(child: Text('Error: $error')),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
