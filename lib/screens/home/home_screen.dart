import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/youtube/youtube_auth_service.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../repositories/playback_position_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  String? _selectedMood;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(playbackTrackerProvider);
    });
  }

  Future<void> _playSong(Song song, List<Song> queue) async {
    HapticFeedback.lightImpact();
    final playerService = ref.read(audioPlayerServiceProvider);
    final startIndex = queue.indexWhere((s) => s.id == song.id);
    await playerService.playQueue(
      queue,
      startIndex: startIndex >= 0 ? startIndex : 0,
    );
  }

  Future<void> _resumeSong(SongWithPosition item) async {
    HapticFeedback.lightImpact();
    final playerService = ref.read(audioPlayerServiceProvider);
    final songRepo = ref.read(songRepositoryProvider);
    final song = await songRepo.getSongById(item.songId);

    if (song != null) {
      await playerService.playQueue([song]);
      await playerService.seek(Duration(milliseconds: item.position));
    }
  }

  void _selectMood(String key) {
    HapticFeedback.selectionClick();
    final next = _selectedMood == key ? null : key;
    setState(() => _selectedMood = next);
    ref.read(ytmCategoryProvider.notifier).setCategory(next ?? 'Top Hits');
  }

  String _initialsFromName(String? name) {
    if (name == null || name.trim().isEmpty) return '';
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Future<void> _openYtmAccountQuickSheet(
    YouTubeAccountSession? session,
    AppStrings strings,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.ytmAccountSection,
                style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 12),
              if (session != null && session.isValid) ...[
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _ProfileAvatar(
                    session: session,
                    initials: _initialsFromName(session.accountName),
                    size: 46,
                  ),
                  title: Text(
                    session.accountName ?? 'YouTube Music',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(session.accountHandle ?? strings.ytmSignedInAs),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          context.go(AppRoutes.explore);
                        },
                        icon: const Icon(Icons.library_music_outlined),
                        label: Text(strings.tabYtmLibrary),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await ref.read(ytmAccountProvider.notifier).signOut();
                        },
                        icon: const Icon(Icons.logout_rounded),
                        label: Text(strings.ytmSignOut),
                      ),
                    ),
                  ],
                ),
              ] else ...[
                Text(
                  strings.ytmSignInSubtitle,
                  style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      try {
                        await ref
                            .read(ytmAccountProvider.notifier)
                            .signInWithWebView();
                      } catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('$e')),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.login_rounded),
                    label: Text(strings.ytmSignIn),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _openPlaylistSheet(YtmPlaylistInfo playlist) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _HomePlaylistSheet(
        playlist: playlist,
        onPlayQueue: (songs, index, {shuffle = false}) {
          Navigator.pop(ctx);
          final q = shuffle ? (List<Song>.from(songs)..shuffle()) : songs;
          ref.read(audioPlayerServiceProvider).playQueue(
                q,
                startIndex: shuffle ? 0 : index,
              );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final homeDataAsync = ref.watch(homeScreenDataProvider);
    final strings = ref.watch(appStringsProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;

    final likedAsync =
        _isTestEnv ? const AsyncData(<Song>[]) : ref.watch(ytmLikedSongsProvider);
    final personalizedAsync = _isTestEnv
        ? const AsyncData(<Song>[])
        : ref.watch(ytmPersonalizedHomeProvider);
    final picksAsync =
        _isTestEnv ? const AsyncData(<Song>[]) : ref.watch(ytmTracksProvider);
    final playlistsAsync = _isTestEnv
        ? const AsyncData(<YtmPlaylistInfo>[])
        : ref.watch(ytmUserPlaylistsProvider);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(homeScreenDataProvider);
          if (!_isTestEnv) {
            ref.invalidate(ytmTracksProvider);
            ref.invalidate(ytmPersonalizedHomeProvider);
            ref.invalidate(ytmLikedSongsProvider);
            ref.invalidate(ytmUserPlaylistsProvider);
          }
        },
        child: homeDataAsync.when(
          loading: () => CustomScrollView(
            slivers: [
              _buildEditorialHeader(strings, ytmAccount),
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: SongListSkeleton(itemCount: 6),
                ),
              ),
            ],
          ),
          error: (error, _) => CustomScrollView(
            slivers: [
              _buildEditorialHeader(strings, ytmAccount),
              SliverFillRemaining(
                child: ErrorStateView(
                  title: 'Unable to Load Home',
                  message: error.toString(),
                  onRetry: () => ref.invalidate(homeScreenDataProvider),
                ),
              ),
            ],
          ),
          data: (data) {
            final likedSongs = likedAsync.asData?.value ?? const <Song>[];
            final personalized =
                personalizedAsync.asData?.value ?? const <Song>[];
            final quickPicks = picksAsync.asData?.value ?? const <Song>[];
            final playlists =
                playlistsAsync.asData?.value ?? const <YtmPlaylistInfo>[];

            // Build merged "Listen again" list (local recently played + YTM liked/personalized/picks)
            final listenAgain = _mergeUniqueSongs([
              ...data.recentlyPlayed,
              ...likedSongs,
              ...personalized,
              ...quickPicks,
            ]).take(16).toList();

            // Build "Music for you" list driven by selected mood or personalized feed
            final musicForYou = _selectedMood != null
                ? quickPicks
                : _mergeUniqueSongs([
                    ...quickPicks,
                    ...personalized,
                  ]).take(16).toList();

            final isYtmLoading = !_isTestEnv &&
                (picksAsync.isLoading || personalizedAsync.isLoading) &&
                listenAgain.isEmpty &&
                musicForYou.isEmpty;

            return CustomScrollView(
              slivers: [
                _buildEditorialHeader(strings, ytmAccount),
                _buildMoodPills(strings),
                if (isYtmLoading)
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: SongListSkeleton(itemCount: 4),
                    ),
                  ),
                if (listenAgain.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _buildYtmArtworkShelf(
                      eyebrow: (ytmAccount?.isValid == true &&
                              (ytmAccount!.accountName?.trim().isNotEmpty ??
                                  false))
                          ? ytmAccount.accountName!.toUpperCase()
                          : 'YOUTUBE MUSIC',
                      title: strings.listenAgain,
                      songs: listenAgain,
                      cardWidth: 144,
                      artworkSize: 144,
                      borderRadius: 16,
                    ),
                  ),
                if (playlists.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _buildYtmPlaylistsShelf(
                      title: strings.ytmYourPlaylists,
                      playlists: playlists,
                    ),
                  ),
                if (musicForYou.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _buildYtmArtworkShelf(
                      title: strings.musicForYou,
                      songs: musicForYou,
                      cardWidth: 164,
                      artworkSize: 164,
                      borderRadius: 18,
                      onSeeAll: () => context.go(AppRoutes.explore),
                    ),
                  ),
                if (data.continueListening.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _buildContinueListening(
                      data.continueListening,
                      strings,
                    ),
                  ),
                if (data.recentlyAdded.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _buildYtmArtworkShelf(
                      title: strings.onThisDevice,
                      songs: data.recentlyAdded,
                      cardWidth: 142,
                      artworkSize: 142,
                      borderRadius: 14,
                      onSeeAll: () => context.go(AppRoutes.library),
                    ),
                  ),
                if (!_isTestEnv &&
                    listenAgain.isEmpty &&
                    musicForYou.isEmpty &&
                    data.recentlyAdded.isEmpty &&
                    !isYtmLoading)
                  SliverToBoxAdapter(
                    child: _buildFallbackActionsCard(strings),
                  ),
                const SliverToBoxAdapter(
                  child: SizedBox(height: 185),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  SliverToBoxAdapter _buildEditorialHeader(
    AppStrings strings,
    YouTubeAccountSession? ytmAccount,
  ) {
    final theme = Theme.of(context);
    final isSignedIn = ytmAccount != null && ytmAccount.isValid;
    final sourceLabel = isSignedIn
        ? 'YouTube Music · ${ytmAccount.accountName ?? strings.ytmSignedInAs}'
        : 'YouTube Music · ${strings.notSignedIn}';
    final initials = _initialsFromName(ytmAccount?.accountName);

    return SliverToBoxAdapter(
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => _openYtmAccountQuickSheet(ytmAccount, strings),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.play_circle_outline_rounded,
                        size: 15,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          sourceLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.swap_horiz_rounded,
                        size: 15,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  ClipOval(
                    child: Image.asset(
                      'assets/images/app_logo.png',
                      width: 42,
                      height: 42,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      strings.appTitle,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.4,
                      ),
                    ),
                  ),
                  InkWell(
                    key: const Key('profile_settings_button'),
                    borderRadius: BorderRadius.circular(24),
                    onTap: () {
                      HapticFeedback.lightImpact();
                      context.push(AppRoutes.settings);
                    },
                    child: Semantics(
                      label: strings.settingsTitle,
                      button: true,
                      child: _ProfileAvatar(
                        session: ytmAccount,
                        initials: initials,
                        size: 42,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  SliverToBoxAdapter _buildMoodPills(AppStrings strings) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final moods = <(String, String)>[
      ('Workout', strings.moodWorkout),
      ('Relax', strings.moodRelax),
      ('Energize', strings.moodEnergize),
      ('Party', strings.moodParty),
      ('Focus', strings.moodFocus),
      ('V-Pop', 'V-Pop'),
    ];

    return SliverToBoxAdapter(
      child: SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: moods.length,
          separatorBuilder: (_, _) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final (key, label) = moods[index];
            final selected = _selectedMood == key;
            return ChoiceChip(
              label: Text(label),
              selected: selected,
              showCheckmark: false,
              backgroundColor: isDark
                  ? const Color(0xFF1A1A22)
                  : theme.colorScheme.surfaceContainerHigh,
              selectedColor: theme.colorScheme.primaryContainer,
              side: BorderSide(
                color: selected
                    ? theme.colorScheme.primary.withValues(alpha: 0.6)
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(22),
              ),
              onSelected: (_) => _selectMood(key),
            );
          },
        ),
      ),
    );
  }

  Widget _buildYtmArtworkShelf({
    String? eyebrow,
    required String title,
    required List<Song> songs,
    required double cardWidth,
    required double artworkSize,
    required double borderRadius,
    VoidCallback? onSeeAll,
  }) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (eyebrow != null && eyebrow.isNotEmpty) ...[
                      Text(
                        eyebrow,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          letterSpacing: 1.2,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      title,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (onSeeAll != null)
                TextButton(
                  onPressed: onSeeAll,
                  child: Text(ref.watch(appStringsProvider).seeAll),
                ),
            ],
          ),
        ),
        SizedBox(
          height: artworkSize + 54,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: songs.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final song = songs[index];
              return SizedBox(
                width: cardWidth,
                child: InkWell(
                  borderRadius: BorderRadius.circular(borderRadius),
                  onTap: () => _playSong(song, songs),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        artworkPath: song.artworkPath,
                        width: cardWidth,
                        height: artworkSize,
                        borderRadius: BorderRadius.circular(borderRadius),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildYtmPlaylistsShelf({
    required String title,
    required List<YtmPlaylistInfo> playlists,
  }) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 12),
          child: Text(
            title,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
        ),
        SizedBox(
          height: 218,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: playlists.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final pl = playlists[index];
              return SizedBox(
                width: 164,
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () => _openPlaylistSheet(pl),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        artworkPath: pl.thumbnailUrl,
                        width: 164,
                        height: 164,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        pl.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        pl.subtitle.isNotEmpty ? pl.subtitle : 'YouTube Music',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildContinueListening(
    List<SongWithPosition> items,
    AppStrings strings,
  ) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 10),
          child: Text(
            strings.continueListening,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        SizedBox(
          height: 92,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return Container(
                width: 264,
                margin: const EdgeInsets.symmetric(horizontal: 4),
                child: Card(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _resumeSong(item),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          ArtworkImage(
                            artworkPath: item.artworkPath,
                            size: 64,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  item.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                                const Spacer(),
                                LinearProgressIndicator(
                                  value: item.progress,
                                  backgroundColor:
                                      theme.colorScheme.surfaceContainerHighest,
                                  color: theme.colorScheme.primary,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            Icons.play_circle_fill_rounded,
                            color: theme.colorScheme.primary,
                            size: 30,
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
      ],
    );
  }

  Widget _buildFallbackActionsCard(AppStrings strings) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Icon(
                Icons.music_note_rounded,
                size: 40,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 12),
              Text(
                strings.homeSubtitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => context.go(AppRoutes.explore),
                    icon: const Icon(Icons.explore_rounded),
                    label: Text(strings.tabYouTubeMusic),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => context.go(AppRoutes.library),
                    icon: const Icon(Icons.library_music_outlined),
                    label: Text(strings.scanLocalMusic),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Song> _mergeUniqueSongs(List<Song> source) {
    final seen = <String>{};
    final result = <Song>[];
    for (final s in source) {
      if (seen.add(s.id)) {
        result.add(s);
      }
    }
    return result;
  }
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({
    required this.session,
    required this.initials,
    required this.size,
  });

  final YouTubeAccountSession? session;
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final avatarUrl = session?.avatarUrl;
    final hasUrl = avatarUrl != null &&
        avatarUrl.trim().isNotEmpty &&
        !Platform.environment.containsKey('FLUTTER_TEST');

    if (hasUrl) {
      return ClipOval(
        child: Image.network(
          avatarUrl,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackCircle(theme),
        ),
      );
    }
    return _fallbackCircle(theme);
  }

  Widget _fallbackCircle(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark
            ? const Color(0xFF23232B)
            : theme.colorScheme.surfaceContainerHighest,
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      alignment: Alignment.center,
      child: initials.isNotEmpty
          ? Text(
              initials,
              style: TextStyle(
                fontSize: size * 0.36,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
              ),
            )
          : Icon(
              Icons.person_rounded,
              size: size * 0.52,
              color: theme.colorScheme.onSurfaceVariant,
            ),
    );
  }
}

class _HomePlaylistSheet extends ConsumerWidget {
  const _HomePlaylistSheet({
    required this.playlist,
    required this.onPlayQueue,
  });

  final YtmPlaylistInfo playlist;
  final void Function(List<Song> songs, int index, {bool shuffle}) onPlayQueue;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracksAsync = ref.watch(ytmPlaylistTracksProvider(playlist.browseId));
    final strings = ref.watch(appStringsProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.94,
      builder: (ctx, scrollCtrl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: Row(
              children: [
                ArtworkImage(
                  artworkPath: playlist.thumbnailUrl,
                  size: 54,
                  borderRadius: BorderRadius.circular(12),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        playlist.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                      Text(
                        playlist.subtitle.isNotEmpty
                            ? playlist.subtitle
                            : 'YouTube Music',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (tracksAsync.asData?.value.isNotEmpty == true) ...[
                  IconButton(
                    icon: const Icon(Icons.shuffle_rounded),
                    tooltip: strings.shuffleAll,
                    onPressed: () =>
                        onPlayQueue(tracksAsync.asData!.value, 0, shuffle: true),
                  ),
                  FilledButton.icon(
                    onPressed: () => onPlayQueue(tracksAsync.asData!.value, 0),
                    icon: const Icon(Icons.play_arrow_rounded),
                    label: Text(strings.playAll),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: tracksAsync.when(
              loading: () => const SongListSkeleton(itemCount: 6),
              error: (e, _) => ErrorStateView(
                title: 'Playlist Error',
                message: e.toString(),
                onRetry: () => ref
                    .invalidate(ytmPlaylistTracksProvider(playlist.browseId)),
              ),
              data: (songs) => ListView.builder(
                controller: scrollCtrl,
                itemCount: songs.length,
                itemBuilder: (_, idx) {
                  final song = songs[idx];
                  return ListTile(
                    leading: ArtworkImage(
                      artworkPath: song.artworkPath,
                      size: 48,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    title: Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => onPlayQueue(songs, idx),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
