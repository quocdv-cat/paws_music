import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/music/music_library_service.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/player_provider.dart';
import '../../repositories/album_repository.dart';
import '../../repositories/artist_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/song_list_tile.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _isGridView = false;
  String _selectedFilter = 'All Songs';
  String? _selectedGenreFilter;
  bool _isScanning = false;
  String? _errorMessage;

  static const List<String> _filters = ['All Songs', 'Albums', 'Artists', 'Genres'];

  @override
  Widget build(BuildContext context) {
    final songsAsync = ref.watch(librarySongsProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(_selectedGenreFilter != null ? 'Genre: $_selectedGenreFilter' : 'Library'),
        leading: _selectedGenreFilter != null
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  setState(() {
                    _selectedGenreFilter = null;
                  });
                },
              )
            : null,
        actions: [
          IconButton(
            tooltip: 'Favorites',
            onPressed: () => context.push(AppRoutes.favorites),
            icon: const Icon(Icons.favorite_outline_rounded),
          ),
          IconButton(
            tooltip: 'Add Music',
            onPressed: () async {
              await _importMusic();
            },
            icon: const Icon(Icons.library_add_rounded),
          ),
          IconButton(
            tooltip: 'Scan Device',
            onPressed: () async {
              await _scanDevice();
            },
            icon: const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_selectedGenreFilter == null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _filters.map((filter) {
                  final isSelected = _selectedFilter == filter;
                  return ChoiceChip(
                    label: Text(filter),
                    selected: isSelected,
                    onSelected: (_) {
                      setState(() {
                        _selectedFilter = filter;
                      });
                    },
                  );
                }).toList(),
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  ActionChip(
                    avatar: const Icon(Icons.playlist_play_rounded, size: 17),
                    label: const Text('Playlists'),
                    onPressed: () => context.push(AppRoutes.playlists),
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.favorite_outline_rounded, size: 17),
                    label: const Text('Favorites'),
                    onPressed: () => context.push(AppRoutes.favorites),
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.play_circle_outline_rounded, size: 17),
                    label: const Text('YouTube Music'),
                    onPressed: () => context.go(AppRoutes.explore),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _isScanning ? 'Scanning Music...' : _getHeaderSubtitle(songsAsync),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (_selectedFilter != 'Genres')
                    SegmentedButton<bool>(
                      selected: {_isGridView},
                      onSelectionChanged: (selection) {
                        setState(() {
                          _isGridView = selection.first;
                        });
                      },
                      segments: const <ButtonSegment<bool>>[
                        ButtonSegment<bool>(value: false, icon: Icon(Icons.view_list_rounded), label: Text('List')),
                        ButtonSegment<bool>(value: true, icon: Icon(Icons.grid_view_rounded), label: Text('Grid')),
                      ],
                    ),
                ],
              ),
            ),
          ],
          if (_errorMessage != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    _errorMessage!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: _buildBodyContent(context),
          ),
        ],
      ),
    );
  }

  String _getHeaderSubtitle(AsyncValue<List<Song>> songsAsync) {
    return songsAsync.maybeWhen(
      data: (songs) => 'Songs found: ${songs.length}',
      orElse: () => '',
    );
  }

  Widget _buildBodyContent(BuildContext context) {
    if (_selectedGenreFilter != null) {
      final genreSongsAsync = ref.watch(genreSongsProvider(_selectedGenreFilter!));
      return genreSongsAsync.when(
        loading: () => const SongListSkeleton(itemCount: 8),
        error: (e, _) => ErrorStateView(
          title: 'Genre Error',
          message: e.toString(),
          onRetry: () => ref.invalidate(genreSongsProvider(_selectedGenreFilter!)),
        ),
        data: (songs) => _buildSongsView(context, songs, _isGridView),
      );
    }

    switch (_selectedFilter) {
      case 'Albums':
        return _buildAlbumsView(context);
      case 'Artists':
        return _buildArtistsView(context);
      case 'Genres':
        return _buildGenresView(context);
      case 'All Songs':
      default:
        final songsAsync = ref.watch(librarySongsProvider);
        return songsAsync.when(
          loading: () => _isGridView ? const CardGridSkeleton(itemCount: 8) : const SongListSkeleton(itemCount: 8),
          error: (error, _) => ErrorStateView(
            title: 'Library Error',
            message: error.toString(),
            onRetry: () => ref.invalidate(librarySongsProvider),
          ),
          data: (songs) => _buildSongsView(context, songs, _isGridView),
        );
    }
  }

  Widget _buildAlbumsView(BuildContext context) {
    final albumsAsync = ref.watch(albumsListProvider);

    return albumsAsync.when(
      loading: () => _isGridView ? const CardGridSkeleton(itemCount: 8) : const SongListSkeleton(itemCount: 8),
      error: (e, _) => ErrorStateView(
        title: 'Albums Error',
        message: e.toString(),
        onRetry: () => ref.invalidate(albumsListProvider),
      ),
      data: (albums) {
        if (albums.isEmpty) {
          return const EmptyStateView(
            icon: Icons.album_rounded,
            title: 'No Albums Found',
            message: 'Your music albums will appear here once audio files are added to your library.',
          );
        }

        if (_isGridView) {
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 220,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: albums.length,
            itemBuilder: (context, index) {
              final album = albums[index];
              return _buildAlbumCard(context, album);
            },
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: albums.length,
          itemBuilder: (context, index) {
            final album = albums[index];
            return ListTile(
              leading: ArtworkImage(
                artworkPath: album.artworkPath,
                size: 50,
                borderRadius: BorderRadius.circular(8),
              ),
              title: Text(album.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${album.artist}${album.year > 0 ? ' • ${album.year}' : ''} • ${album.songCount} songs'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                context.push('${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}');
              },
            );
          },
        );
      },
    );
  }

  Widget _buildAlbumCard(BuildContext context, AlbumInfo album) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () {
        context.push('${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}');
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ArtworkImage(
                artworkPath: album.artworkPath,
                width: double.infinity,
                height: double.infinity,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              album.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              '${album.artist} • ${album.songCount} songs',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildArtistsView(BuildContext context) {
    final artistsAsync = ref.watch(artistsListProvider);

    return artistsAsync.when(
      loading: () => _isGridView ? const CardGridSkeleton(itemCount: 8) : const SongListSkeleton(itemCount: 8),
      error: (e, _) => ErrorStateView(
        title: 'Artists Error',
        message: e.toString(),
        onRetry: () => ref.invalidate(artistsListProvider),
      ),
      data: (artists) {
        if (artists.isEmpty) {
          return const EmptyStateView(
            icon: Icons.person_rounded,
            title: 'No Artists Found',
            message: 'Artists with tagged audio tracks will be listed here.',
          );
        }

        if (_isGridView) {
          return GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisExtent: 190,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: artists.length,
            itemBuilder: (context, index) {
              final artist = artists[index];
              return _buildArtistCard(context, artist);
            },
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: artists.length,
          itemBuilder: (context, index) {
            final artist = artists[index];
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                backgroundImage: artist.artworkPath != null && artist.artworkPath!.isNotEmpty
                    ? FileImage(File(artist.artworkPath!))
                    : null,
                child: artist.artworkPath == null || artist.artworkPath!.isEmpty
                    ? const Icon(Icons.person_rounded)
                    : null,
              ),
              title: Text(artist.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${artist.songCount} songs • ${artist.albumCount} albums'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                context.push('${AppRoutes.artist}?artistName=${Uri.encodeComponent(artist.name)}');
              },
            );
          },
        );
      },
    );
  }

  Widget _buildArtistCard(BuildContext context, ArtistInfo artist) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () {
        context.push('${AppRoutes.artist}?artistName=${Uri.encodeComponent(artist.name)}');
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 42,
              backgroundColor: theme.colorScheme.primaryContainer,
              backgroundImage: artist.artworkPath != null && artist.artworkPath!.isNotEmpty
                  ? FileImage(File(artist.artworkPath!))
                  : null,
              child: artist.artworkPath == null || artist.artworkPath!.isEmpty
                  ? Icon(Icons.person_rounded, size: 42, color: theme.colorScheme.onPrimaryContainer)
                  : null,
            ),
            const SizedBox(height: 10),
            Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              '${artist.songCount} songs',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGenresView(BuildContext context) {
    final genresAsync = ref.watch(genresListProvider);

    return genresAsync.when(
      loading: () => const SongListSkeleton(itemCount: 8),
      error: (e, _) => ErrorStateView(
        title: 'Genres Error',
        message: e.toString(),
        onRetry: () => ref.invalidate(genresListProvider),
      ),
      data: (genresMap) {
        if (genresMap.isEmpty) {
          return const EmptyStateView(
            icon: Icons.category_rounded,
            title: 'No Genres Found',
            message: 'Music genres will appear here once audio tracks are loaded.',
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemCount: genresMap.length,
          itemBuilder: (context, index) {
            final genre = genresMap.keys.elementAt(index);
            final count = genresMap[genre]!;

            return ListTile(
              leading: const CircleAvatar(
                child: Icon(Icons.category_rounded),
              ),
              title: Text(genre, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('$count songs'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                setState(() {
                  _selectedGenreFilter = genre;
                });
              },
            );
          },
        );
      },
    );
  }

  Widget _buildSongsView(BuildContext context, List<Song> songs, bool isGridView) {
    if (songs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: EmptyStateView.library(
            onAction: () => _importMusic(),
          ),
        ),
      );
    }

    if (isGridView) {
      return GridView.builder(
        padding: const EdgeInsets.all(16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisExtent: 220,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemCount: songs.length,
        itemBuilder: (context, index) {
          final song = songs[index];
          return _SongGridTile(
            song: song,
            onTap: () => _playSong(songs, index),
            onFavorite: () => _toggleFavorite(song),
            onAddToQueue: () => _addToQueue(song),
            onDetails: () => _openSongDetails(context, song),
            onDelete: () => _deleteSong(song),
          );
        },
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemExtent: 72.0,
      itemCount: songs.length,
      itemBuilder: (context, index) {
        final song = songs[index];
        return SongListTile(
          song: song,
          onTap: () => _playSong(songs, index),
          showFavoriteButton: true,
          onFavoriteToggle: () => _toggleFavorite(song),
          trailing: PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'play':
                  _playSong(songs, index);
                case 'addToQueue':
                  _addToQueue(song);
                case 'addNext':
                  _addNext(song);
                case 'details':
                  _openSongDetails(context, song);
                case 'delete':
                  _deleteSong(song);
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'play', child: Text('Play')),
              PopupMenuItem(value: 'addToQueue', child: Text('Add to Queue')),
              PopupMenuItem(value: 'addNext', child: Text('Play Next')),
              PopupMenuItem(value: 'details', child: Text('Song Details')),
              PopupMenuDivider(),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        );
      },
    );
  }

  Future<void> _scanDevice() async {
    setState(() {
      _isScanning = true;
      _errorMessage = null;
    });

    try {
      final repository = ref.read(songRepositoryProvider);
      final service = MusicLibraryService(repository);
      await service.scanDevice();
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
    } on MusicLibraryException catch (error) {
      setState(() {
        _errorMessage = error.message;
      });
    } catch (error) {
      setState(() {
        _errorMessage = 'Unable to scan device music: $error';
      });
    } finally {
      setState(() {
        _isScanning = false;
      });
    }
  }

  Future<void> _importMusic() async {
    try {
      final repository = ref.read(songRepositoryProvider);
      final service = MusicLibraryService(repository);
      await service.importSelectedFiles();
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      setState(() {
        _errorMessage = null;
      });
    } on MusicLibraryException catch (error) {
      setState(() {
        _errorMessage = error.message;
      });
    } catch (error) {
      setState(() {
        _errorMessage = 'Import failed: $error';
      });
    }
  }

  void _playSong(List<Song> songs, int index) {
    final playerSvc = ref.read(audioPlayerServiceProvider);
    playerSvc.setQueue(songs, startIndex: index);
    playerSvc.play();
    context.push(AppRoutes.player);
  }

  void _addToQueue(Song song) {
    ref.read(audioPlayerServiceProvider).addToQueue(song);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Added "${song.title}" to queue')),
    );
  }

  void _addNext(Song song) {
    ref.read(audioPlayerServiceProvider).addNext(song);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('"${song.title}" will play next')),
    );
  }

  Future<void> _toggleFavorite(Song song) async {
    await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
    ref.invalidate(librarySongsProvider);
    ref.invalidate(favoriteSongsProvider);
  }

  Future<void> _deleteSong(Song song) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Song'),
        content: Text('Remove "${song.title}" from your library?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(songRepositoryProvider).deleteSong(song.id);
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted "${song.title}"')),
        );
      }
    }
  }

  void _openSongDetails(BuildContext context, Song song) {
    context.push('${AppRoutes.songDetails}?songId=${song.id}');
  }
}

class _SongGridTile extends StatelessWidget {
  const _SongGridTile({
    required this.song,
    required this.onTap,
    required this.onFavorite,
    required this.onAddToQueue,
    required this.onDetails,
    required this.onDelete,
  });

  final Song song;
  final VoidCallback onTap;
  final VoidCallback onFavorite;
  final VoidCallback onAddToQueue;
  final VoidCallback onDetails;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ArtworkImage(
                artworkPath: song.artworkPath,
                width: double.infinity,
                height: double.infinity,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 2),
            Text(
              '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
