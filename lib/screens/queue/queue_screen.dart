import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';

class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  Future<void> _saveQueueAsPlaylist(
    BuildContext context,
    WidgetRef ref,
    List<Song> queue,
  ) async {
    if (queue.isEmpty) return;
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save Queue as Playlist'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Playlist Name',
              hintText: 'e.g. Evening Mix',
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Please enter a name' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (name == null || name.isEmpty) return;

    final repo = ref.read(playlistRepositoryProvider);
    final playlistId = await repo.createPlaylist(name: name);
    for (final song in queue) {
      await repo.addSongToPlaylist(playlistId, song.id);
    }
    ref.invalidate(playlistsProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved ${queue.length} songs to "$name"')),
      );
    }
  }

  Future<void> _confirmClearQueue(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Queue'),
        content: const Text('Remove all songs from the current playback queue?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(audioPlayerServiceProvider).clearQueue();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playerStateAsync = ref.watch(playerStateStreamProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);

    return playerStateAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(
        appBar: AppBar(title: const Text('Playback Queue')),
        body: Center(child: Text('Error loading queue: $e')),
      ),
      data: (state) {
        final queue = state.queue;
        final currentIndex = state.currentIndex;

        return Scaffold(
          appBar: AppBar(
            title: Text('Queue (${queue.length})'),
            actions: [
              if (queue.isNotEmpty) ...[
                IconButton(
                  tooltip: 'Save as Playlist',
                  icon: const Icon(Icons.playlist_add_rounded),
                  onPressed: () => _saveQueueAsPlaylist(context, ref, queue),
                ),
                IconButton(
                  tooltip: 'Clear Queue',
                  icon: const Icon(Icons.delete_sweep_rounded),
                  onPressed: () => _confirmClearQueue(context, ref),
                ),
              ],
            ],
          ),
          body: queue.isEmpty
              ? const EmptyStateView(
                  icon: Icons.queue_music_rounded,
                  title: 'Queue is Empty',
                  message: 'Play a song or add tracks to your queue to see them here.',
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: queue.length,
                  onReorderItem: (oldIndex, newIndex) {
                    playerSvc.reorderQueue(oldIndex, newIndex);
                  },
                  itemBuilder: (context, index) {
                    final song = queue[index];
                    final isCurrent = index == currentIndex;

                    return Dismissible(
                      key: ValueKey('queue_${song.id}_$index'),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        color: theme.colorScheme.errorContainer,
                        child: Icon(
                          Icons.delete_outline_rounded,
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                      onDismissed: (_) => playerSvc.removeFromQueueAt(index),
                      child: ListTile(
                        selected: isCurrent,
                        selectedTileColor:
                            theme.colorScheme.primaryContainer.withValues(alpha: 0.35),
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: Icon(
                                Icons.drag_handle_rounded,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 8),
                            ArtworkImage(
                              artworkPath: song.artworkPath,
                              size: 46,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ],
                        ),
                        title: Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                            color: isCurrent ? theme.colorScheme.primary : null,
                          ),
                        ),
                        subtitle: Text(
                          '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isCurrent)
                              Icon(
                                state.isPlaying
                                    ? Icons.equalizer_rounded
                                    : Icons.pause_rounded,
                                color: theme.colorScheme.primary,
                              ),
                            IconButton(
                              tooltip: 'Remove from queue',
                              icon: const Icon(Icons.close_rounded, size: 20),
                              onPressed: () => playerSvc.removeFromQueueAt(index),
                            ),
                          ],
                        ),
                        onTap: () => playerSvc.playIndex(index),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
