import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../repositories/album_repository.dart';
import '../../repositories/artist_repository.dart';
import '../../repositories/search_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/song_list_tile.dart';

enum _SearchFilter { all, songs, youtubeMusic, artists, albums }

enum _TopResultKind { artist, album, song }

class _TopResultEntry {
  const _TopResultEntry.artist(this.artist)
      : kind = _TopResultKind.artist,
        album = null,
        song = null;

  const _TopResultEntry.album(this.album)
      : kind = _TopResultKind.album,
        artist = null,
        song = null;

  const _TopResultEntry.song(this.song)
      : kind = _TopResultKind.song,
        artist = null,
        album = null;

  final _TopResultKind kind;
  final ArtistInfo? artist;
  final AlbumInfo? album;
  final Song? song;
}

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  Timer? _debounceTimer;
  _SearchFilter _selectedFilter = _SearchFilter.all;
  SearchResult? _cachedResult;
  String _cachedResultQuery = '';

  @override
  void initState() {
    super.initState();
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
      if (!mounted) return;
      final trimmed = value.trim();
      ref.read(searchQueryProvider.notifier).setQuery(value);
      if (trimmed.isNotEmpty) {
        ref.read(recentSearchesProvider.notifier).addQuery(trimmed);
        if (_selectedFilter == _SearchFilter.youtubeMusic) {
          ref.read(ytmSearchQueryProvider.notifier).setQuery(trimmed);
        }
      } else if (_selectedFilter == _SearchFilter.youtubeMusic) {
        ref.read(ytmSearchQueryProvider.notifier).setQuery('');
      }
    });
  }

  void _clearSearch() {
    _searchController.clear();
    _debounceTimer?.cancel();
    _cachedResult = null;
    _cachedResultQuery = '';
    ref.read(searchQueryProvider.notifier).clear();
    ref.read(ytmSearchQueryProvider.notifier).setQuery('');
  }

  void _applySearchQuery(String query) {
    _debounceTimer?.cancel();
    _searchController.text = query;
    _searchController.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    ref.read(searchQueryProvider.notifier).setQuery(query);
    final trimmed = query.trim();
    if (trimmed.isNotEmpty) {
      ref.read(recentSearchesProvider.notifier).addQuery(trimmed);
      if (_selectedFilter == _SearchFilter.youtubeMusic) {
        ref.read(ytmSearchQueryProvider.notifier).setQuery(trimmed);
      }
    } else if (_selectedFilter == _SearchFilter.youtubeMusic) {
      ref.read(ytmSearchQueryProvider.notifier).setQuery('');
    }
  }

  void _selectFilter(_SearchFilter filter, String currentQuery) {
    HapticFeedback.selectionClick();
    setState(() => _selectedFilter = filter);
    if (filter == _SearchFilter.youtubeMusic) {
      final controllerText = _searchController.text.trim();
      final activeQuery =
          controllerText.isNotEmpty ? controllerText : currentQuery.trim();
      if (activeQuery.isNotEmpty) {
        if (_searchController.text != activeQuery) {
          _searchController.text = activeQuery;
          _searchController.selection = TextSelection.fromPosition(
            TextPosition(offset: activeQuery.length),
          );
        }
        ref.read(ytmSearchQueryProvider.notifier).setQuery(activeQuery);
      } else {
        final ytmQuery = ref.read(ytmSearchQueryProvider).trim();
        if (ytmQuery.isNotEmpty) {
          _searchController.text = ytmQuery;
          _searchController.selection = TextSelection.fromPosition(
            TextPosition(offset: ytmQuery.length),
          );
          ref.read(searchQueryProvider.notifier).setQuery(ytmQuery);
        } else {
          _searchController.clear();
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(ytmSearchQueryProvider, (prev, next) {
      if (_selectedFilter != _SearchFilter.youtubeMusic || !mounted) return;
      final trimmedNext = next.trim();
      if (trimmedNext.isEmpty) {
        if (_searchController.text.isNotEmpty ||
            ref.read(searchQueryProvider).isNotEmpty) {
          _searchController.clear();
          ref.read(searchQueryProvider.notifier).clear();
        }
      } else if (_searchController.text.trim() != trimmedNext) {
        _searchController.text = trimmedNext;
        _searchController.selection = TextSelection.fromPosition(
          TextPosition(offset: trimmedNext.length),
        );
        ref.read(searchQueryProvider.notifier).setQuery(trimmedNext);
      }
    });

    final query = ref.watch(searchQueryProvider);
    final searchResultsAsync = ref.watch(searchResultsProvider);
    final recentSearchesAsync = ref.watch(recentSearchesProvider);
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final filters = <(_SearchFilter, String)>[
      (_SearchFilter.all, strings.filterAll),
      (_SearchFilter.songs, strings.filterSongs),
      (_SearchFilter.youtubeMusic, strings.filterYouTubeMusic),
      (_SearchFilter.artists, strings.filterArtists),
      (_SearchFilter.albums, strings.filterAlbums),
    ];

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Square Bold Header
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Text(
                strings.searchTitle,
                style: theme.textTheme.headlineLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
            ),

            // Pill Search Bar (keeps TextField for widget tests)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: semantic.surfaceElevated,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: isDark
                        ? semantic.borderSubtle
                        : theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.45),
                  ),
                ),
                child: TextField(
                  controller: _searchController,
                  focusNode: _focusNode,
                  autofocus: false,
                  textInputAction: TextInputAction.search,
                  onChanged: _onSearchChanged,
                  onSubmitted: _applySearchQuery,
                  decoration: InputDecoration(
                    hintText: strings.searchHint,
                    hintStyle: TextStyle(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 14,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    suffixIcon: query.isNotEmpty
                        ? Semantics(
                            button: true,
                            label: isVi ? 'Xóa tìm kiếm' : 'Clear search',
                            excludeSemantics: true,
                            child: IconButton(
                              icon: const Icon(Icons.close_rounded, size: 20),
                              tooltip: strings.cancel,
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              onPressed: _clearSearch,
                            ),
                          )
                        : null,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                  ),
                ),
              ),
            ),

            // Horizontal Filter Pills
            const SizedBox(height: 8),
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: filters.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final (filter, label) = filters[index];
                  final isSelected = _selectedFilter == filter;
                  return Semantics(
                    button: true,
                    selected: isSelected,
                    label: label,
                    excludeSemantics: true,
                    child: ChoiceChip(
                      label: Text(label),
                      selected: isSelected,
                      showCheckmark: false,
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      backgroundColor: semantic.surfaceElevated,
                      selectedColor: theme.colorScheme.onSurface,
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: isSelected
                            ? theme.colorScheme.surface
                            : theme.colorScheme.onSurface,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      side: BorderSide(
                        color: isSelected
                            ? Colors.transparent
                            : (isDark
                                ? semantic.borderSubtle
                                : theme.colorScheme.outlineVariant
                                    .withValues(alpha: 0.4)),
                      ),
                      onSelected: (_) => _selectFilter(filter, query),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 4),

            // Body
            Expanded(
              child: query.trim().isEmpty
                  ? _buildDefaultView(context, recentSearchesAsync, strings)
                  : _buildSearchResultsView(
                      context,
                      searchResultsAsync,
                      query,
                      strings,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDefaultView(
    BuildContext context,
    AsyncValue<List<String>> recentSearchesAsync,
    AppStrings strings,
  ) {
    final genresAsync = ref.watch(genresListProvider);
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isVi = strings.language == AppLanguage.vi;
    final isDark = theme.brightness == Brightness.dark;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 185),
      children: [
        // Recent Searches
        recentSearchesAsync.when(
          data: (recentSearches) {
            if (recentSearches.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      strings.recentSearches,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        ref.read(recentSearchesProvider.notifier).clearAll();
                      },
                      child: Text(strings.clearAll),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: recentSearches.map((searchTerm) {
                    return InputChip(
                      label: Text(searchTerm),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      avatar: Icon(
                        Icons.history_rounded,
                        size: 16,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      backgroundColor: semantic.surfaceElevated,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      side: BorderSide(
                        color: isDark
                            ? semantic.borderSubtle
                            : theme.colorScheme.outlineVariant
                                .withValues(alpha: 0.4),
                      ),
                      onPressed: () => _applySearchQuery(searchTerm),
                      onDeleted: () {
                        ref
                            .read(recentSearchesProvider.notifier)
                            .removeQuery(searchTerm);
                      },
                    );
                  }).toList(),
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
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(
            strings.browseGenres,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        genresAsync.when(
          data: (genresMap) {
            if (genresMap.isEmpty) {
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isDark
                        ? semantic.borderSubtle
                        : theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.library_music_outlined,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        strings.noGenresYet,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }

            const genreAccents = [
              Color(0xFF1DB954),
              Color(0xFF38BDF8),
              Color(0xFFA78BFA),
              Color(0xFFF59E0B),
              Color(0xFFF472B6),
              Color(0xFF2DD4BF),
              Color(0xFFFB7185),
              Color(0xFF60A5FA),
            ];

            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                childAspectRatio: 2.3,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
              ),
              itemCount: genresMap.length,
              itemBuilder: (context, index) {
                final genre = genresMap.keys.elementAt(index);
                final count = genresMap[genre]!;
                final accent = genreAccents[index % genreAccents.length];

                return Material(
                  color: theme.colorScheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    onTap: () => _applySearchQuery(genre),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isDark
                              ? semantic.borderSubtle
                              : theme.colorScheme.outlineVariant
                                  .withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 36,
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  genre,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$count ${strings.filterSongs.toLowerCase()}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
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
          error: (_, _) => Center(
            child: Text(
              isVi
                  ? 'Không thể tải danh sách thể loại.'
                  : 'Unable to load genres right now.',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchResultsView(
    BuildContext context,
    AsyncValue<SearchResult> searchResultsAsync,
    String query,
    AppStrings strings,
  ) {
    if (_selectedFilter == _SearchFilter.youtubeMusic) {
      return _buildYouTubeSearchResults(query);
    }

    final isVi = strings.language == AppLanguage.vi;
    final hasFreshData = searchResultsAsync.hasValue;
    if (hasFreshData) {
      _cachedResult = searchResultsAsync.value;
      _cachedResultQuery = query;
    }

    final isLoading = searchResultsAsync.isLoading ||
        searchResultsAsync.isRefreshing;
    final retainedResult =
        searchResultsAsync.value ?? _cachedResult;
    final retainedQuery = hasFreshData ? query : _cachedResultQuery;

    if (searchResultsAsync.hasError && retainedResult == null) {
      final error = searchResultsAsync.error;
      return Center(
        child: ErrorStateView(
          title: isVi ? 'Lỗi tìm kiếm' : 'Search Error',
          message: error is SocketException
              ? (isVi
                  ? 'Không có kết nối mạng. Vui lòng thử lại.'
                  : 'You appear to be offline. Check your connection and try again.')
              : (isVi
                  ? 'Không thể thực hiện tìm kiếm lúc này. Vui lòng thử lại.'
                  : 'Unable to complete your search right now. Please try again.'),
          onRetry: () => ref.invalidate(searchResultsProvider),
        ),
      );
    }

    if (retainedResult == null) {
      return const SingleChildScrollView(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: SongListSkeleton(itemCount: 8),
      );
    }

    final sections = _buildCategorySections(
      context,
      retainedResult,
      strings,
      query: retainedQuery.isNotEmpty ? retainedQuery : query,
    );

    Widget content;
    if (retainedResult.isEmpty || sections.isEmpty) {
      content = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 185),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyStateView.search(
                query: query,
                onClear: _clearSearch,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const ValueKey('search_ytm_cta_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: () =>
                    _selectFilter(_SearchFilter.youtubeMusic, query),
                icon: const Icon(Icons.travel_explore_rounded, size: 20),
                label: Text(
                  isVi
                      ? 'Tìm trên YouTube Music'
                      : 'Search on YouTube Music',
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      content = ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 185),
        children: sections,
      );
    }

    return Column(
      children: [
        if (isLoading)
          const LinearProgressIndicator(
            key: ValueKey('search_loading_indicator'),
            minHeight: 2,
          ),
        Expanded(child: content),
      ],
    );
  }

  _TopResultEntry? _resolveTopResult(SearchResult result, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return null;

    // 1. Exact/prefix Artist match
    for (final a in result.artists) {
      if (a.name.toLowerCase() == q) return _TopResultEntry.artist(a);
    }
    for (final a in result.artists) {
      if (a.name.toLowerCase().startsWith(q)) return _TopResultEntry.artist(a);
    }

    // 2. Exact/prefix Album match
    for (final al in result.albums) {
      if (al.name.toLowerCase() == q) return _TopResultEntry.album(al);
    }
    for (final al in result.albums) {
      if (al.name.toLowerCase().startsWith(q)) return _TopResultEntry.album(al);
    }

    // 3. Exact/prefix Song match
    for (final s in result.songs) {
      if (s.title.toLowerCase() == q) return _TopResultEntry.song(s);
    }
    for (final s in result.songs) {
      if (s.title.toLowerCase().startsWith(q)) return _TopResultEntry.song(s);
    }

    // 4. Fallback priority: Artist -> Album -> Song
    if (result.artists.isNotEmpty) {
      return _TopResultEntry.artist(result.artists.first);
    }
    if (result.albums.isNotEmpty) {
      return _TopResultEntry.album(result.albums.first);
    }
    if (result.songs.isNotEmpty) {
      return _TopResultEntry.song(result.songs.first);
    }
    return null;
  }

  Widget _buildTopResultCard(
    BuildContext context,
    _TopResultEntry entry,
    SearchResult result,
    AppStrings strings,
  ) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isVi = strings.language == AppLanguage.vi;

    final Widget leading;
    final String title;
    final String subtitle;
    final IconData actionIcon;
    final String actionTooltip;
    final VoidCallback onOpen;

    switch (entry.kind) {
      case _TopResultKind.artist:
        final artist = entry.artist!;
        leading = _buildArtistAvatar(
          context: context,
          artworkPath: artist.artworkPath,
          backgroundColor: isDark
              ? theme.colorScheme.surfaceContainerHighest
              : theme.colorScheme.primaryContainer,
          radius: 30,
        );
        title = artist.name;
        subtitle =
            '${isVi ? 'Nghệ sĩ' : 'Artist'} • ${artist.songCount} ${strings.filterSongs.toLowerCase()}';
        actionIcon = Icons.arrow_forward_rounded;
        actionTooltip = isVi ? 'Mở nghệ sĩ' : 'Open artist';
        onOpen = () => context.push(
              '${AppRoutes.artist}?artistName=${Uri.encodeComponent(artist.name)}',
            );
        break;
      case _TopResultKind.album:
        final album = entry.album!;
        leading = ArtworkImage(
          artworkPath: album.artworkPath,
          size: 60,
          borderRadius: BorderRadius.circular(14),
        );
        title = album.name;
        subtitle =
            '${isVi ? 'Album' : 'Album'} • ${album.artist}';
        actionIcon = Icons.arrow_forward_rounded;
        actionTooltip = isVi ? 'Mở album' : 'Open album';
        onOpen = () => context.push(
              '${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}',
            );
        break;
      case _TopResultKind.song:
        final song = entry.song!;
        leading = ArtworkImage(
          artworkPath: song.artworkPath,
          size: 60,
          borderRadius: BorderRadius.circular(14),
        );
        title = song.title;
        subtitle =
            '${isVi ? 'Bài hát' : 'Song'} • ${song.artist}';
        actionIcon = Icons.play_arrow_rounded;
        actionTooltip = isVi ? 'Phát ngay' : 'Play';
        onOpen = () {
          final playerService = ref.read(audioPlayerServiceProvider);
          final index = result.songs.indexWhere((s) => s.id == song.id);
          playerService.playQueue(
            result.songs,
            startIndex: index >= 0 ? index : 0,
          );
          context.push(AppRoutes.player);
        };
        break;
    }

    return Material(
      key: const ValueKey('search_top_result_card'),
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isDark
                  ? semantic.borderSubtle
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                button: true,
                label: actionTooltip,
                excludeSemantics: true,
                child: Tooltip(
                  message: actionTooltip,
                  child: Material(
                    color: theme.colorScheme.primary,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onOpen,
                      child: SizedBox(
                        width: kMinInteractiveDimension,
                        height: kMinInteractiveDimension,
                        child: Icon(
                          actionIcon,
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildCategorySections(
    BuildContext context,
    SearchResult result,
    AppStrings strings, {
    String query = '',
  }) {
    final widgets = <Widget>[];
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isVi = strings.language == AppLanguage.vi;

    final topResult = _selectedFilter == _SearchFilter.all
        ? _resolveTopResult(result, query)
        : null;

    if (topResult != null) {
      widgets.add(
        _buildSectionHeader(isVi ? 'Kết quả hàng đầu' : 'Top Result'),
      );
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: _buildTopResultCard(context, topResult, result, strings),
        ),
      );
    }

    final remainingSongs = (topResult?.kind == _TopResultKind.song)
        ? result.songs.where((s) => s.id != topResult!.song!.id).toList()
        : result.songs;
    final remainingArtists = (topResult?.kind == _TopResultKind.artist)
        ? result.artists
            .where((a) => a.name != topResult!.artist!.name)
            .toList()
        : result.artists;
    final remainingAlbums = (topResult?.kind == _TopResultKind.album)
        ? result.albums
            .where((al) => al.name != topResult!.album!.name)
            .toList()
        : result.albums;

    // Songs Section
    if ((_selectedFilter == _SearchFilter.all ||
            _selectedFilter == _SearchFilter.songs) &&
        remainingSongs.isNotEmpty) {
      widgets.add(
        _buildSectionHeader('${strings.filterSongs} (${remainingSongs.length})'),
      );
      for (final song in remainingSongs) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SongListTile(
                  song: song,
                  showFavoriteButton: true,
                  onTap: () {
                    final playerService = ref.read(audioPlayerServiceProvider);
                    final index = result.songs.indexOf(song);
                    playerService.playQueue(
                      result.songs,
                      startIndex: index >= 0 ? index : 0,
                    );
                    context.push(AppRoutes.player);
                  },
                  onFavoriteToggle: () async {
                    await ref
                        .read(favoritesRepositoryProvider)
                        .toggleFavorite(song.id);
                    ref.invalidate(favoriteSongsProvider);
                    ref.invalidate(searchResultsProvider);
                  },
                ),
              ),
            ),
          ),
        );
      }
    }

    // Artists Section
    if ((_selectedFilter == _SearchFilter.all ||
            _selectedFilter == _SearchFilter.artists) &&
        remainingArtists.isNotEmpty) {
      widgets.add(
        _buildSectionHeader(
          '${strings.filterArtists} (${remainingArtists.length})',
        ),
      );
      for (final artist in remainingArtists) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SquareResultCard(
              isDark: isDark,
              leading: _buildArtistAvatar(
                context: context,
                artworkPath: artist.artworkPath,
                backgroundColor: isDark
                    ? theme.colorScheme.surfaceContainerHighest
                    : theme.colorScheme.primaryContainer,
              ),
              title: artist.name,
              subtitle:
                  '${artist.songCount} ${strings.filterSongs.toLowerCase()} • ${artist.albumCount} ${strings.filterAlbums.toLowerCase()}',
              onTap: () {
                context.push(
                  '${AppRoutes.artist}?artistName=${Uri.encodeComponent(artist.name)}',
                );
              },
            ),
          ),
        );
      }
    }

    // Albums Section
    if ((_selectedFilter == _SearchFilter.all ||
            _selectedFilter == _SearchFilter.albums) &&
        remainingAlbums.isNotEmpty) {
      widgets.add(
        _buildSectionHeader('${strings.filterAlbums} (${remainingAlbums.length})'),
      );
      for (final album in remainingAlbums) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SquareResultCard(
              isDark: isDark,
              leading: ArtworkImage(
                artworkPath: album.artworkPath,
                size: 50,
                borderRadius: BorderRadius.circular(12),
              ),
              title: album.name,
              subtitle:
                  '${album.artist}${album.year > 0 ? ' • ${album.year}' : ''} • ${album.songCount} ${strings.filterSongs.toLowerCase()}',
              onTap: () {
                context.push(
                  '${AppRoutes.album}?albumName=${Uri.encodeComponent(album.name)}',
                );
              },
            ),
          ),
        );
      }
    }

    // Playlists Section (under All)
    if (_selectedFilter == _SearchFilter.all && result.playlists.isNotEmpty) {
      widgets.add(
        _buildSectionHeader(
          '${strings.filterPlaylists} (${result.playlists.length})',
        ),
      );
      for (final playlist in result.playlists) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SquareResultCard(
              isDark: isDark,
              leading: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: isDark
                      ? theme.colorScheme.surfaceContainerHighest
                      : theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.queue_music_rounded),
              ),
              title: playlist.name,
              subtitle: playlist.description.isNotEmpty
                  ? playlist.description
                  : 'Playlist',
              onTap: () {
                context.push(
                  '${AppRoutes.playlistDetail}?playlistId=${playlist.id}',
                );
              },
            ),
          ),
        );
      }
    }

    // Genres Section (under All)
    if (_selectedFilter == _SearchFilter.all && result.genres.isNotEmpty) {
      widgets.add(
        _buildSectionHeader('${strings.browseGenres} (${result.genres.length})'),
      );
      for (final genre in result.genres) {
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _SquareResultCard(
              isDark: isDark,
              leading: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isDark
                      ? theme.colorScheme.surfaceContainerHighest
                      : theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.category_rounded, size: 20),
              ),
              title: genre,
              subtitle: strings.browseGenres,
              trailingIcon: Icons.search_rounded,
              onTap: () => _applySearchQuery(genre),
            ),
          ),
        );
      }
    }

    return widgets;
  }

  Widget _buildYouTubeSearchResults(String query) {
    final ytmAsync = _isTestEnv
        ? const AsyncData(<Song>[])
        : ref.watch(ytmSearchResultsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ytmAsync.when(
      loading: () => const SongListSkeleton(itemCount: 6),
      error: (e, _) => ErrorStateView(
        title: isVi
            ? 'YouTube Music không khả dụng'
            : 'YouTube Music Unavailable',
        message: e is SocketException
            ? (isVi
                ? 'Bạn đang ngoại tuyến. Hãy kiểm tra kết nối mạng và thử lại.'
                : 'You appear to be offline. Check your connection and try again.')
            : (isVi
                ? 'Không thể tải kết quả YouTube Music lúc này. Hãy thử lại hoặc đăng nhập trong Cài đặt.'
                : 'Unable to load YouTube Music results right now. Try again or sign in under Settings.'),
        onRetry: () => ref.invalidate(ytmSearchResultsProvider),
      ),
      data: (songs) {
        if (songs.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 185),
              child: EmptyStateView.search(
                query: query,
                onClear: _clearSearch,
              ),
            ),
          );
        }
        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 185),
          itemCount: songs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final song = songs[index];
            return _SquareResultCard(
              isDark: isDark,
              leading: ArtworkImage(
                artworkPath: song.artworkPath,
                size: 50,
                borderRadius: BorderRadius.circular(12),
              ),
              title: song.title,
              subtitle:
                  '${song.artist} • ${AppUtils.formatDuration(song.duration)}',
              trailingIcon: Icons.play_arrow_rounded,
              onTap: () {
                unawaited(playerSvc.playQueue(songs, startIndex: index));
                context.push(AppRoutes.player);
              },
            );
          },
        );
      },
    );
  }

  Widget _buildArtistAvatar({
    required BuildContext context,
    required String? artworkPath,
    required Color backgroundColor,
    double radius = 24,
  }) {
    final trimmed = artworkPath?.trim();
    ImageProvider? imageProvider;
    if (trimmed != null && trimmed.isNotEmpty) {
      final pixelRatio = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      final cachePx = ((radius * 2) * pixelRatio).round().clamp(64, 256);
      final ImageProvider baseProvider =
          (trimmed.startsWith('http://') || trimmed.startsWith('https://'))
              ? NetworkImage(trimmed)
              : FileImage(File(trimmed));
      imageProvider = ResizeImage(baseProvider, width: cachePx, height: cachePx);
    }

    return CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor,
      backgroundImage: imageProvider,
      onBackgroundImageError: imageProvider != null ? (_, _) {} : null,
      child: imageProvider == null ? const Icon(Icons.person_rounded) : null,
    );
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: Theme.of(context).colorScheme.primary,
            ),
      ),
    );
  }
}

class _SquareResultCard extends StatelessWidget {
  const _SquareResultCard({
    required this.isDark,
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.trailingIcon = Icons.chevron_right_rounded,
  });

  final bool isDark;
  final Widget leading;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final IconData trailingIcon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark
                  ? semantic.borderSubtle
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                trailingIcon,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
