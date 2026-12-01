import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/app_utils.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../repositories/smart_playlist_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  void _showCreatePlaylistDialog() {
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('New Playlist'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: nameController,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'Please enter a name';
                    }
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
                  await repo.createPlaylist(
                    name: nameController.text.trim(),
                    description: descriptionController.text.trim(),
                  );
                  ref.invalidate(playlistsProvider);
                  if (context.mounted) {
                    Navigator.pop(context);
                  }
                }
              },
              child: const Text('Create'),
            ),
          ],
        );
      },
    );
  }

  void _showRenameDialog(dynamic playlist) {
    final nameController = TextEditingController(text: playlist.name);
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rename Playlist'),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: nameController,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a name';
                }
                return null;
              },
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
                  await repo.renamePlaylist(
                    playlist.id,
                    nameController.text.trim(),
                  );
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
    final playlistsAsync = ref.watch(playlistsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Playlists'),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _showCreatePlaylistDialog,
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          _SmartPlaylistsSection(),
          Expanded(
            child: playlistsAsync.when(
              data: (playlists) {
                if (playlists.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: EmptyStateView.playlists(
                        onAction: _showCreatePlaylistDialog,
                      ),
                    ),
                  );
                }
                return ListView.builder(
                  itemCount: playlists.length,
                  itemBuilder: (context, index) {
                    final playlist = playlists[index];
                    return Consumer(
                      builder: (context, ref, child) {
                        final songCountAsync = ref.watch(playlistSongCountProvider(playlist.id));
                        final countText = songCountAsync.when(
                          data: (count) => '$count songs',
                          loading: () => 'Loading...',
                          error: (_, _) => '...',
                        );

                        return ListTile(
                          leading: const CircleAvatar(
                            child: Icon(Icons.queue_music),
                          ),
                          title: Text(playlist.name),
                          subtitle: Text(playlist.description.isNotEmpty
                              ? '${playlist.description}\n$countText'
                              : countText),
                          isThreeLine: playlist.description.isNotEmpty,
                          onTap: () {
                            context.push('/playlist-detail?playlistId=${playlist.id}');
                          },
                          onLongPress: () {
                            _showRenameDialog(playlist);
                          },
                          trailing: PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'rename') {
                                _showRenameDialog(playlist);
                              } else if (value == 'delete') {
                                _showDeleteDialog(playlist);
                              }
                            },
                            itemBuilder: (context) => [
                              const PopupMenuItem(
                                value: 'rename',
                                child: Text('Rename'),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete'),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                );
              },
              loading: () => const SongListSkeleton(itemCount: 6),
              error: (error, stack) => ErrorStateView(
                title: 'Playlists Error',
                message: error.toString(),
                onRetry: () => ref.invalidate(playlistsProvider),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SmartPlaylistsSection extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final smartAsync = ref.watch(smartPlaylistsProvider);
    final theme = Theme.of(context);

    return smartAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (smartPlaylists) {
        if (smartPlaylists.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'Smart Playlists',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            SizedBox(
              height: 112,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: smartPlaylists.length,
                itemBuilder: (context, index) {
                  final sp = smartPlaylists[index];
                  return Container(
                    width: 170,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    child: Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _showSmartPlaylistSheet(context, ref, sp),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Icon(sp.icon, color: theme.colorScheme.primary),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    sp.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    sp.subtitle,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 16),
          ],
        );
      },
    );
  }

  void _showSmartPlaylistSheet(
    BuildContext context,
    WidgetRef ref,
    SmartPlaylist sp,
  ) {
    final playerSvc = ref.read(audioPlayerServiceProvider);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        expand: false,
        builder: (ctx, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(
                children: [
                  Icon(sp.icon, size: 28, color: Theme.of(ctx).colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(sp.title, style: Theme.of(ctx).textTheme.titleLarge),
                        Text(sp.subtitle, style: Theme.of(ctx).textTheme.bodySmall),
                      ],
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () {
                      playerSvc.setQueue(sp.songs, startIndex: 0);
                      playerSvc.play();
                      Navigator.pop(ctx);
                    },
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: const Text('Play All'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: sp.songs.length,
                itemBuilder: (ctx, idx) {
                  final song = sp.songs[idx];
                  return ListTile(
                    leading: ArtworkImage(
                      artworkPath: song.artworkPath,
                      size: 44,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    title: Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                      '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      playerSvc.setQueue(sp.songs, startIndex: idx);
                      playerSvc.play();
                      Navigator.pop(ctx);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
