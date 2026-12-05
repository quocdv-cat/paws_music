import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/player_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/edit_song_tags_dialog.dart';
import '../../widgets/loading_skeletons.dart';

class SongDetailsScreen extends ConsumerStatefulWidget {
  const SongDetailsScreen({super.key, required this.songId});

  final String songId;

  @override
  ConsumerState<SongDetailsScreen> createState() => _SongDetailsScreenState();
}

class _SongDetailsData {
  const _SongDetailsData({
    required this.song,
    required this.fileExists,
    required this.isRemote,
    required this.isContentUri,
  });

  final Song? song;
  final bool fileExists;
  final bool isRemote;
  final bool isContentUri;
}

class _SongDetailsScreenState extends ConsumerState<SongDetailsScreen> {
  int _refreshTick = 0;
  late Future<_SongDetailsData> _detailsFuture;

  @override
  void initState() {
    super.initState();
    _detailsFuture = _loadSongDetails();
  }

  @override
  void didUpdateWidget(covariant SongDetailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songId != widget.songId) {
      _detailsFuture = _loadSongDetails();
    }
  }

  Future<_SongDetailsData> _loadSongDetails() async {
    final song = await ref.read(songRepositoryProvider).getSongById(widget.songId);
    if (song == null) {
      return const _SongDetailsData(
        song: null,
        fileExists: false,
        isRemote: false,
        isContentUri: false,
      );
    }
    final isContentUri = song.filePath.startsWith('content://');
    final isRemote = song.filePath.startsWith('ytm://') ||
        song.filePath.startsWith('http://') ||
        song.filePath.startsWith('https://');
    final fileExists =
        (isRemote || isContentUri) ? true : await File(song.filePath).exists();
    return _SongDetailsData(
      song: song,
      fileExists: fileExists,
      isRemote: isRemote,
      isContentUri: isContentUri,
    );
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        _refreshTick++;
        _detailsFuture = _loadSongDetails();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_SongDetailsData>(
      key: ValueKey('${widget.songId}_$_refreshTick'),
      future: _detailsFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            appBar: AppBar(title: const Text('Song Details')),
            body: const _SongDetailsSkeleton(),
          );
        }

        final data = snapshot.data;
        final song = data?.song;
        if (song == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Song Details')),
            body: const Center(child: Text('This song could not be found.')),
          );
        }

        final isRemote = data!.isRemote;
        final fileExists = data.fileExists;
        final theme = Theme.of(context);
        final playerSvc = ref.read(audioPlayerServiceProvider);
        final actionButtonStyle = OutlinedButton.styleFrom(
          minimumSize: const Size(0, kMinInteractiveDimension),
        );

        return Scaffold(
          appBar: AppBar(
            title: Text(song.title),
            actions: [
              IconButton(
                tooltip: 'Edit Tags',
                icon: const Icon(Icons.edit_rounded),
                onPressed: () async {
                  final updated = await showEditSongTagsDialog(context, ref, song);
                  if (updated) {
                    _refresh();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Song tags updated')),
                      );
                    }
                  }
                },
              ),
            ],
          ),
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        ArtworkImage(
                          artworkPath: song.artworkPath,
                          size: 96,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                song.title,
                                style: theme.textTheme.headlineSmall,
                              ),
                              const SizedBox(height: 8),
                              Text(song.artist, style: theme.textTheme.titleMedium),
                              const SizedBox(height: 8),
                              Text('${song.album} • ${AppUtils.formatDuration(song.duration)}'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, kMinInteractiveDimension),
                      ),
                      onPressed: () async {
                        await playerSvc.setQueue([song]);
                        await playerSvc.play();
                        if (context.mounted) {
                          context.push(AppRoutes.player);
                        }
                      },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Play'),
                    ),
                    OutlinedButton.icon(
                      style: actionButtonStyle,
                      onPressed: () async {
                        await playerSvc.addToQueue(song);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Added "${song.title}" to queue.')),
                          );
                        }
                      },
                      icon: const Icon(Icons.queue_music_rounded),
                      label: const Text('Add to Queue'),
                    ),
                    OutlinedButton.icon(
                      style: actionButtonStyle,
                      onPressed: () {
                        _showAddToPlaylistSheet(context, song);
                      },
                      icon: const Icon(Icons.playlist_add_rounded),
                      label: const Text('Add to Playlist'),
                    ),
                    OutlinedButton.icon(
                      style: actionButtonStyle,
                      onPressed: () async {
                        await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
                        if (!mounted) return;
                        ref.invalidate(isSongFavoriteProvider(song.id));
                        ref.invalidate(favoriteSongsProvider);
                        ref.invalidate(librarySongsProvider);
                        _refresh();
                      },
                      icon: Icon(song.isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded),
                      label: Text(song.isFavorite ? 'Favorite' : 'Add Favorite'),
                    ),
                    OutlinedButton.icon(
                      style: actionButtonStyle,
                      onPressed: () async {
                        if (!isRemote && !data.isContentUri && fileExists) {
                          await SharePlus.instance.share(
                            ShareParams(
                              files: [XFile(song.filePath)],
                              text: '${song.title} — ${song.artist}',
                            ),
                          );
                        } else {
                          await SharePlus.instance.share(
                            ShareParams(text: '${song.title} — ${song.artist}'),
                          );
                        }
                      },
                      icon: const Icon(Icons.share_rounded),
                      label: const Text('Share'),
                    ),
                    OutlinedButton.icon(
                      style: actionButtonStyle,
                      onPressed: () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Remove Song'),
                            content: Text('Remove "${song.title}" from your library?'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context, false),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('Remove'),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          await ref.read(songRepositoryProvider).deleteSong(song.id);
                          if (!mounted) return;
                          ref.invalidate(librarySongsProvider);
                          if (context.mounted) {
                            Navigator.of(context).pop();
                          }
                        }
                      },
                      icon: const Icon(Icons.delete_rounded),
                      label: const Text('Delete'),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text('Metadata', style: theme.textTheme.titleLarge),
                const SizedBox(height: 12),
                _InfoRow(
                  label: 'File',
                  value: isRemote
                      ? 'Online stream'
                      : (data.isContentUri
                          ? 'Local (MediaStore)'
                          : (fileExists ? 'Available' : 'Missing or deleted')),
                ),
                _InfoRow(label: 'Format', value: song.format),
                _InfoRow(label: 'Duration', value: AppUtils.formatDuration(song.duration)),
                _InfoRow(label: 'Artist', value: song.artist),
                _InfoRow(label: 'Album', value: song.album),
                _InfoRow(label: 'Album Artist', value: song.albumArtist),
                _InfoRow(label: 'Genre', value: song.genre),
                _InfoRow(label: 'Year', value: song.year == 0 ? 'Unknown' : song.year.toString()),
                _InfoRow(label: 'Track', value: song.trackNumber == 0 ? 'Unknown' : '#${song.trackNumber}'),
                _InfoRow(label: 'Disc', value: song.discNumber == 0 ? 'Unknown' : '#${song.discNumber}'),
                _InfoRow(label: 'Bitrate', value: song.bitrate == 0 ? 'Unknown' : '${song.bitrate} kbps'),
                _InfoRow(label: 'Sample Rate', value: song.sampleRate == 0 ? 'Unknown' : '${song.sampleRate} Hz'),
                _InfoRow(label: 'File Size', value: _formatFileSize(song.fileSize)),
                _InfoRow(label: 'Location', value: song.filePath),
              ],
            ),
          ),
        );
      },
    );
  }

  String _formatFileSize(int bytes) {
    if (bytes <= 0) {
      return 'Unknown';
    }
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index++;
    }
    return '${value.toStringAsFixed(1)} ${units[index]}';
  }

  void _showAddToPlaylistSheet(BuildContext context, Song song) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        return Consumer(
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
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: SongListSkeleton(count: 3),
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
                          itemBuilder: (_, index) {
                            final pl = playlists[index];
                            return ListTile(
                              leading: const Icon(Icons.playlist_play_rounded),
                              title: Text(pl.name),
                              onTap: () async {
                                await ref
                                    .read(playlistRepositoryProvider)
                                    .addSongToPlaylist(pl.id, song.id);
                                if (ctx.mounted) {
                                  ref.invalidate(playlistWithSongsProvider(pl.id));
                                  Navigator.pop(ctx);
                                }
                                if (context.mounted) {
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
        );
      },
    );
  }
}

class _SongDetailsSkeleton extends StatelessWidget {
  const _SongDetailsSkeleton();

  @override
  Widget build(BuildContext context) {
    return ShimmerSkeleton(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: const [
                    SkeletonBox(width: 96, height: 96, borderRadius: 16),
                    SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBox(width: 180, height: 22, borderRadius: 6),
                          SizedBox(height: 10),
                          SkeletonBox(width: 130, height: 16, borderRadius: 4),
                          SizedBox(height: 10),
                          SkeletonBox(width: 150, height: 14, borderRadius: 4),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SkeletonBox(width: 96, height: 48, borderRadius: 24),
                SkeletonBox(width: 132, height: 48, borderRadius: 24),
                SkeletonBox(width: 136, height: 48, borderRadius: 24),
                SkeletonBox(width: 124, height: 48, borderRadius: 24),
              ],
            ),
            const SizedBox(height: 24),
            const SkeletonBox(width: 110, height: 22, borderRadius: 6),
            const SizedBox(height: 12),
            for (var i = 0; i < 8; i++) ...[
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SkeletonBox(width: 96, height: 14, borderRadius: 4),
                    SizedBox(width: 24),
                    Expanded(
                      child: SkeletonBox(
                        width: double.infinity,
                        height: 14,
                        borderRadius: 4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: theme.textTheme.labelLarge),
          ),
          Expanded(
            child: Text(
              value,
              overflow: TextOverflow.ellipsis,
              maxLines: 3,
            ),
          ),
        ],
      ),
    );
  }
}
