import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/song_list_tile.dart';
import '../../core/utils/app_utils.dart';
import 'add_song_to_playlist_sheet.dart';
import '../../models/song.dart';

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  final String playlistId;
  const PlaylistDetailScreen({super.key, required this.playlistId});

  @override
  ConsumerState<PlaylistDetailScreen> createState() => _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  void _playAll(List<Song> songs) {
    if (songs.isEmpty) return;
    final playerService = ref.read(audioPlayerServiceProvider);
    playerService.setQueue(songs, startIndex: 0);
    playerService.play();
  }

  void _shufflePlay(List<Song> songs) {
    if (songs.isEmpty) return;
    final playerService = ref.read(audioPlayerServiceProvider);
    final shuffled = List<Song>.from(songs)..shuffle();
    playerService.setQueue(shuffled, startIndex: 0);
    playerService.play();
  }

  void _showAddSongsSheet(List<Song> currentSongs) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        return AddSongToPlaylistSheet(
          playlistId: widget.playlistId,
          addedSongIds: currentSongs.map((s) => s.id).toList(),
        );
      },
    );
  }

  void _showEditDialog(dynamic playlist) {
    final nameController = TextEditingController(text: playlist.name);
    final descriptionController = TextEditingController(text: playlist.description);
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Playlist'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) return 'Required';
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: descriptionController,
                  decoration: const InputDecoration(labelText: 'Description (Optional)'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                if (formKey.currentState!.validate()) {
                  final repo = ref.read(playlistRepositoryProvider);
                  await repo.updatePlaylist(
                    playlist.id,
                    nameController.text.trim(),
                    descriptionController.text.trim(),
                  );
                  ref.invalidate(playlistWithSongsProvider(playlist.id));
                  ref.invalidate(playlistsProvider);
                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  void _showDeleteDialog(dynamic playlist) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete Playlist'),
          content: Text('Are you sure you want to delete "${playlist.name}"?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () async {
                final repo = ref.read(playlistRepositoryProvider);
                await repo.deletePlaylist(playlist.id);
                ref.invalidate(playlistsProvider);
                if (context.mounted) {
                  Navigator.pop(context);
                  context.pop();
                }
              },
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlistAsync = ref.watch(playlistWithSongsProvider(widget.playlistId));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Playlist'),
        actions: playlistAsync.maybeWhen(
          data: (playlist) {
            if (playlist == null) return [];
            return [
              IconButton(
                icon: const Icon(Icons.add),
                tooltip: 'Add songs',
                onPressed: () => _showAddSongsSheet(playlist.songs),
              ),
              PopupMenuButton<String>(
                onSelected: (value) {
                  if (value == 'edit') {
                    _showEditDialog(playlist);
                  } else if (value == 'delete') {
                    _showDeleteDialog(playlist);
                  }
                },
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: 'edit',
                    child: Text('Edit'),
                  ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Text('Delete'),
                  ),
                ],
              ),
            ];
          },
          orElse: () => [],
        ),
      ),
      body: playlistAsync.when(
        data: (playlist) {
          if (playlist == null) {
            return const Center(child: Text('Playlist not found'));
          }

          final totalDurationMs = playlist.songs.fold<int>(
            0, (sum, song) => sum + song.duration,
          );
          final totalDuration = AppUtils.formatDuration(totalDurationMs);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  children: [
                    const Icon(Icons.queue_music, size: 80, color: Colors.grey),
                    const SizedBox(height: 16),
                    Text(playlist.name, style: Theme.of(context).textTheme.headlineMedium),
                    if (playlist.description.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(playlist.description, style: Theme.of(context).textTheme.bodyMedium),
                    ],
                    const SizedBox(height: 8),
                    Text('${playlist.songs.length} songs • $totalDuration', style: Theme.of(context).textTheme.bodySmall),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: playlist.songs.isEmpty ? null : () => _playAll(playlist.songs),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Play'),
                        ),
                        const SizedBox(width: 16),
                        FilledButton.tonalIcon(
                          onPressed: playlist.songs.isEmpty ? null : () => _shufflePlay(playlist.songs),
                          icon: const Icon(Icons.shuffle),
                          label: const Text('Shuffle'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: playlist.songs.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text('No songs in this playlist'),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: () => _showAddSongsSheet(playlist.songs),
                              child: const Text('Add Songs'),
                            ),
                          ],
                        ),
                      )
                    : ReorderableListView.builder(
                        itemCount: playlist.songs.length,
                        // ignore: deprecated_member_use
                        onReorder: (oldIndex, newIndex) async {
                          if (newIndex > oldIndex) newIndex -= 1;
                          final song = playlist.songs[oldIndex];
                          final repo = ref.read(playlistRepositoryProvider);
                          await repo.reorderPlaylistSong(playlist.id, song.id, newIndex);
                          ref.invalidate(playlistWithSongsProvider(widget.playlistId));
                        },
                        itemBuilder: (context, index) {
                          final song = playlist.songs[index];
                          return SongListTile(
                            key: ValueKey(song.id),
                            song: song,
                            showFavoriteButton: false,
                            onTap: () {
                              final playerService = ref.read(audioPlayerServiceProvider);
                              playerService.setQueue(playlist.songs, startIndex: index);
                              playerService.play();
                            },
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline),
                                  onPressed: () async {
                                    final repo = ref.read(playlistRepositoryProvider);
                                    await repo.removeSongFromPlaylist(playlist.id, song.id);
                                    ref.invalidate(playlistWithSongsProvider(widget.playlistId));
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Song removed')),
                                      );
                                    }
                                  },
                                ),
                                ReorderableDragStartListener(
                                  index: index,
                                  child: const Icon(Icons.drag_handle),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(child: Text('Error: $error')),
      ),
    );
  }
}
