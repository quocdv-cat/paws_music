// ignore_for_file: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/utils/app_utils.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../repositories/search_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/song_list_tile.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounceTimer;
  String _selectedCategory = 'All';

  static const List<String> _categories = [
    'All',
    'Songs',
    'Artists',
    'Albums',
    'Playlists',
    'Genres',
    'YouTube',
  ];

  @override
  void initState() {
    super.initState();
    // Sync text controller with provider if already set
    final currentQuery = ref.read(searchQueryProvider);
    if (currentQuery.isNotEmpty) {
      _searchController.text = currentQuery;
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _searchController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      ref.read(searchQueryProvider.notifier).state = value;
      if (value.trim().isNotEmpty) {
        ref.read(recentSearchesProvider.notifier).addQuery(value.trim());
      }
    });
  }

  void _clearSearch() {
    _searchController.clear();
    _debounceTimer?.cancel();
    ref.read(searchQueryProvider.notifier).state = '';
  }

  void _applyRecentSearch(String query) {
    _searchController.text = query;
    _searchController.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    ref.read(searchQueryProvider.notifier).state = query;
    ref.read(recentSearchesProvider.notifier).addQuery(query);
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(searchQueryProvider);
    final searchResultsAsync = ref.watch(searchResultsProvider);
    final recentSearchesAsync = ref.watch(recentSearchesProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16.0),
          child: TextField(
            controller: _searchController,
            focusNode: _focusNode,
            autofocus: query.isEmpty,
            decoration: InputDecoration(
              hintText: 'Search songs, artists, albums...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: _clearSearch,
                    )
                  : null,
              filled: true,
              fillColor: theme.colorScheme.surfaceContainerHighest,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(28),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: _onSearchChanged,
          ),
        ),
      ),
      body: query.trim().isEmpty
          ? _buildDefaultView(context, recentSearchesAsync)
          : _buildSearchResultsView(context, searchResultsAsync, query),
    );
  }

  Widget _buildDefaultView(
    BuildContext context,
    AsyncValue<List<String>> recentSearchesAsync,
  ) {
    final genresAsync = ref.watch(genresListProvider);
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 16.0),
      children: [
        // Recent Searches
        recentSearchesAsync.when(
          data: (recentSearches) {
            if (recentSearches.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Recent Searches',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          ref.read(recentSearchesProvider.notifier).clearAll();
                        },
                        child: const Text('Clear all'),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: recentSearches.map((searchTerm) {
                      return InputChip(
                        label: Text(searchTerm),
                        avatar: const Icon(Icons.history_rounded, size: 18),
                        onPressed: () => _applyRecentSearch(searchTerm),
                        onDeleted: () {
                          ref
                              .read(recentSearchesProvider.notifier)
                              .removeQuery(searchTerm);
                        },
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            );
          },
          loading: () => const SizedBox.shrink(),
          error: (_, _) => const SizedBox.shrink(),
        ),

        // Quick Browse Genres
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
          child: Text(
            'Browse Genres',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        genresAsync.when(
          data: (genresMap) {
            if (genresMap.isEmpty) {
              return const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16.0),
                child: Text('No music genres in library yet.'),
              );
            }

            final genreColors = [
              Colors.teal,
              Colors.deepPurple,
              Colors.orange,
              Colors.indigo,
              Colors.pink,
              Colors.blueGrey,
              Colors.amber.shade800,
              Colors.cyan,
            ];

            return GridView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 2.4,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: genresMap.length,
              itemBuilder: (context, index) {
                final genre = genresMap.keys.elementAt(index);
                final count = genresMap[genre]!;
                final color = genreColors[index % genreColors.length];

                return InkWell(
                  onTap: () => _applyRecentSearch(genre),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          genre,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$count tracks',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
          loading: () => const Center(
            child: Padding(
              padding: EdgeInsets.all(24.0),
              child: CircularProgressIndicator(),
            ),
          ),
          error: (e, _) => Center(child: Text('Error: $e')),
        ),
      ],
    );
  }

  Widget _buildSearchResultsView(
    BuildContext context,
    AsyncValue<SearchResult> searchResultsAsync,
    String query,
  ) {
    return searchResultsAsync.when(
      loading: () => const SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: SongListSkeleton(itemCount: 8),
      ),
      error: (error, _) => Center(
        child: ErrorStateView(
          title: 'Search Error',
          message: error.toString(),
          onRetry: () => ref.invalidate(searchResultsProvider),
        ),
      ),
      data: (result) {
        if (result.isEmpty && _selectedCategory != 'YouTube') {
          return Column(
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Row(
                  children: _categories.map((category) {
                    final isSelected = _selectedCategory == category;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8.0),
                      child: ChoiceChip(
                        label: Text(category),
                        selected: isSelected,
                        onSelected: (_) {
                          setState(() {
                            _selectedCategory = category;
                          });
                          if (category == 'YouTube') {
                            ref.read(ytmSearchQueryProvider.notifier).setQuery(query.trim());
                          }
                        },
                      ),
                    );
                  }).toList(),
                ),
              ),
              Expanded(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: EmptyStateView.search(
                      query: query,
                      onClear: _clearSearch,
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        return Column(
          children: [
            // Category Filter Bar
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Row(
                children: _categories.map((category) {
                  final isSelected = _selectedCategory == category;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: ChoiceChip(
                      label: Text(category),
                      selected: isSelected,
                      onSelected: (_) {
                        setState(() {
                          _selectedCategory = category;
                        });
                        if (category == 'YouTube') {
                          ref.read(ytmSearchQueryProvider.notifier).setQuery(query.trim());
                        }
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const Divider(height: 1),

            // Filtered Content
            Expanded(
              child: _selectedCategory == 'YouTube'
                  ? _buildYouTubeSearchResults(query)
                  : ListView(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      children: _buildCategorySections(context, result),
                    ),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _buildCategorySections(BuildContext context, SearchResult result) {
    final widgets = <Widget>[];

    // Songs Section
    if ((_selectedCategory == 'All' || _selectedCategory == 'Songs') &&
        result.songs.isNotEmpty) {
      widgets.add(_buildSectionHeader('Songs (${result.songs.length})'));
      for (final song in result.songs) {
        widgets.add(
          SongListTile(
            song: song,
            showFavoriteButton: true,
            onTap: () {
              final playerService = ref.read(audioPlayerServiceProvider);
              final index = result.songs.indexOf(song);
              playerService.setQueue(result.songs, startIndex: index);
              playerService.play();
              context.push(AppRoutes.player);
            },
            onFavoriteToggle: () async {
              await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
              ref.invalidate(favoriteSongsProvider);
              ref.invalidate(searchResultsProvider);
            },
          ),
        );
      }
    }

    // Artists Section
    if ((_selectedCategory == 'All' || _selectedCategory == 'Artists') &&
        result.artists.isNotEmpty) {
      widgets.add(_buildSectionHeader('Artists (${result.artists.length})'));
      for (final artist in result.artists) {
        widgets.add(
          ListTile(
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
          ),
        );
      }
    }

    // Albums Section
    if ((_selectedCategory == 'All' || _selectedCategory == 'Albums') &&
        result.albums.isNotEmpty) {
      widgets.add(_buildSectionHeader('Albums (${result.albums.length})'));
      for (final album in result.albums) {
        widgets.add(
          ListTile(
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
          ),
        );
      }
    }

    // Playlists Section
    if ((_selectedCategory == 'All' || _selectedCategory == 'Playlists') &&
        result.playlists.isNotEmpty) {
      widgets.add(_buildSectionHeader('Playlists (${result.playlists.length})'));
      for (final playlist in result.playlists) {
        widgets.add(
          ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 50,
                height: 50,
                color: Theme.of(context).colorScheme.primaryContainer,
                child: const Icon(Icons.queue_music_rounded),
              ),
            ),
            title: Text(playlist.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(playlist.description.isNotEmpty ? playlist.description : 'Playlist'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              context.push('${AppRoutes.playlistDetail}?playlistId=${playlist.id}');
            },
          ),
        );
      }
    }

    // Genres Section
    if ((_selectedCategory == 'All' || _selectedCategory == 'Genres') &&
        result.genres.isNotEmpty) {
      widgets.add(_buildSectionHeader('Genres (${result.genres.length})'));
      for (final genre in result.genres) {
        widgets.add(
          ListTile(
            leading: const Icon(Icons.category_rounded),
            title: Text(genre, style: const TextStyle(fontWeight: FontWeight.w600)),
            trailing: const Icon(Icons.search_rounded),
            onTap: () => _applyRecentSearch(genre),
          ),
        );
      }
    }

    return widgets;
  }

  Widget _buildYouTubeSearchResults(String query) {
    final ytmAsync = ref.watch(ytmTracksProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);

    return ytmAsync.when(
      loading: () => const SongListSkeleton(itemCount: 6),
      error: (e, _) => ErrorStateView(
        title: 'YouTube Music Error',
        message: e.toString(),
        onRetry: () => ref.invalidate(ytmTracksProvider),
      ),
      data: (songs) {
        if (songs.isEmpty) {
          return Center(
            child: EmptyStateView.search(
              query: query,
              onClear: _clearSearch,
            ),
          );
        }
        return ListView.builder(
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
                '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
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
        );
      },
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }
}
