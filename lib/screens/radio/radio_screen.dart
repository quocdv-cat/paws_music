import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../models/song.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/audio_visualizer_bars.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/loading_skeletons.dart';
import '../../widgets/ytm_feed_widgets.dart';

class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.genre,
    required this.streamUrl,
    this.logoUrl,
    this.isCustom = false,
  });

  final String id;
  final String name;
  final String genre;
  final String streamUrl;
  final String? logoUrl;
  final bool isCustom;

  Song toSong() {
    return Song(
      id: 'radio_$id',
      title: name,
      artist: genre,
      album: 'Internet Radio',
      albumArtist: 'Live Stream',
      genre: genre,
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: 0,
      filePath: streamUrl,
      fileName: '$id.stream',
      format: 'RADIO',
      bitrate: 128,
      sampleRate: 44100,
      fileSize: 0,
      artworkPath: logoUrl,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'genre': genre,
        'streamUrl': streamUrl,
        'logoUrl': logoUrl,
        'isCustom': isCustom,
      };

  factory RadioStation.fromJson(Map<String, dynamic> json) {
    return RadioStation(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Radio Station',
      genre: json['genre'] as String? ?? 'Live Radio',
      streamUrl: json['streamUrl'] as String? ?? '',
      logoUrl: json['logoUrl'] as String?,
      isCustom: json['isCustom'] as bool? ?? true,
    );
  }
}

class _RadioMixPreset {
  const _RadioMixPreset({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.searchQuery,
    required this.icon,
  });

  final String id;
  final String title;
  final String subtitle;
  final String searchQuery;
  final IconData icon;
}

class RadioScreen extends ConsumerStatefulWidget {
  const RadioScreen({super.key});

  static const String customStationsPrefsKey = 'custom_radio_stations';

  static const List<RadioStation> builtInStations = [
    RadioStation(
      id: 'somafm_groovesalad',
      name: 'SomaFM: Groove Salad',
      genre: 'Ambient / Chillout',
      streamUrl: 'https://ice1.somafm.com/groovesalad-128-mp3',
    ),
    RadioStation(
      id: 'somafm_dronezone',
      name: 'SomaFM: Drone Zone',
      genre: 'Atmospheric Ambient',
      streamUrl: 'https://ice1.somafm.com/dronezone-128-mp3',
    ),
    RadioStation(
      id: 'somafm_defcon',
      name: 'SomaFM: DEF CON Radio',
      genre: 'Electronic / Focus',
      streamUrl: 'https://ice1.somafm.com/defcon-128-mp3',
    ),
    RadioStation(
      id: 'nightride_synthwave',
      name: 'Nightride FM',
      genre: 'Synthwave / Retrowave',
      streamUrl: 'https://stream.nightride.fm/nightride.m4a',
    ),
    RadioStation(
      id: 'radioparadise_main',
      name: 'Radio Paradise Main Mix',
      genre: 'Eclectic Rock / Indie',
      streamUrl: 'https://stream.radioparadise.com/aac-320',
    ),
  ];

  @override
  ConsumerState<RadioScreen> createState() => _RadioScreenState();
}

class _RadioScreenState extends ConsumerState<RadioScreen>
    with WidgetsBindingObserver {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final ScrollController _scrollController = ScrollController();
  final GlobalKey _liveRadioSectionKey = GlobalKey();
  double _lastScrollOffset = 0;

  List<RadioStation> _customStations = const [];
  String? _selectedMixId;
  String? _loadingMixId;

  static const List<_RadioMixPreset> _mixPresets = [
    _RadioMixPreset(
      id: 'mix_focus',
      title: 'Focus & Lo-Fi',
      subtitle: 'Lo-Fi Chill Radio',
      searchQuery: 'Lo-Fi Chill Radio Mix',
      icon: Icons.headphones_rounded,
    ),
    _RadioMixPreset(
      id: 'mix_vpop',
      title: 'V-Pop Essentials',
      subtitle: 'Artist & Hit Mix',
      searchQuery: 'V-Pop Essentials Radio',
      icon: Icons.graphic_eq_rounded,
    ),
    _RadioMixPreset(
      id: 'mix_energize',
      title: 'Energize Boost',
      subtitle: 'Upbeat & EDM',
      searchQuery: 'Upbeat EDM Workout Mix',
      icon: Icons.bolt_rounded,
    ),
    _RadioMixPreset(
      id: 'mix_acoustic',
      title: 'Late Night Acoustic',
      subtitle: 'Unplugged & Calm',
      searchQuery: 'Late Night Acoustic Mix',
      icon: Icons.nightlight_round,
    ),
    _RadioMixPreset(
      id: 'mix_indie_chill',
      title: 'Indie Chill',
      subtitle: 'Relaxed Vibes',
      searchQuery: 'Indie Chill Radio Mix',
      icon: Icons.waves_rounded,
    ),
    _RadioMixPreset(
      id: 'mix_top_hits',
      title: 'Global Top Hits',
      subtitle: 'Trending Mix',
      searchQuery: 'Global Top Hits Mix',
      icon: Icons.trending_up_rounded,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
    });
    _loadCustomStations();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isTestEnv) {
      unawaited(
        ref
            .read(ytmRadioFeedProvider.notifier)
            .syncIfStale(maxAge: const Duration(minutes: 10)),
      );
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final pixels = pos.pixels;

    if (!_isTestEnv && pixels >= pos.maxScrollExtent - 420) {
      unawaited(ref.read(ytmRadioFeedProvider.notifier).loadMore());
    }

    final navCollapsed = ref.read(shellNavCollapsedProvider);
    if (pixels <= 40) {
      if (navCollapsed) {
        ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
      }
    } else if (pixels > 120 && pixels - _lastScrollOffset > 12) {
      if (!navCollapsed) {
        ref.read(shellNavCollapsedProvider.notifier).setCollapsed(true);
      }
    } else if (_lastScrollOffset - pixels > 24 && navCollapsed) {
      ref.read(shellNavCollapsedProvider.notifier).setCollapsed(false);
    }
    _lastScrollOffset = pixels;
  }

  Future<void> _loadCustomStations() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(RadioScreen.customStationsPrefsKey);
      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final loaded = <RadioStation>[];
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          final station = RadioStation.fromJson(item);
          if (station.streamUrl.trim().isNotEmpty) {
            loaded.add(station);
          }
        }
      }
      if (mounted) {
        setState(() => _customStations = loaded);
      }
    } catch (_) {
      // Ignore malformed prefs in storage.
    }
  }

  Future<void> _saveCustomStations(List<RadioStation> stations) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        RadioScreen.customStationsPrefsKey,
        jsonEncode(stations.map((s) => s.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _addCustomStation(RadioStation station) async {
    final updated = [station, ..._customStations];
    setState(() => _customStations = updated);
    await _saveCustomStations(updated);
  }

  Future<void> _removeCustomStation(String id) async {
    final updated = _customStations.where((s) => s.id != id).toList();
    setState(() => _customStations = updated);
    await _saveCustomStations(updated);
  }

  Future<void> _playStation(RadioStation station) async {
    HapticFeedback.lightImpact();
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final currentSong = ref.read(currentSongProvider).asData?.value;
    final isPlaying = ref.read(isPlayingProvider).asData?.value ?? false;

    if (currentSong?.id == 'radio_${station.id}') {
      if (isPlaying) {
        await playerSvc.pause();
      } else {
        await playerSvc.play();
      }
      return;
    }

    await playerSvc.playQueue([station.toSong()], startIndex: 0);
  }

  void _playSongAndOpenPlayer(Song song, List<Song> queue) {
    HapticFeedback.lightImpact();
    final playerService = ref.read(audioPlayerServiceProvider);
    final startIndex = queue.indexWhere((s) => s.id == song.id);
    unawaited(
      playerService.playQueue(
        queue,
        startIndex: startIndex >= 0 ? startIndex : 0,
      ),
    );
    context.push(AppRoutes.player);
  }

  void _openPlaylistDetail(YtmPlaylistInfo playlist) {
    HapticFeedback.lightImpact();
    context.push(AppRoutes.ytmPlaylist, extra: playlist);
  }

  Future<void> _startMix(_RadioMixPreset mix) async {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedMixId = mix.id;
      _loadingMixId = _isTestEnv ? null : mix.id;
    });

    if (_isTestEnv) return;

    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    try {
      final songs =
          await ref.read(youtubeBackendProvider).searchTracks(mix.searchQuery);
      if (!mounted) return;
      if (songs.isNotEmpty) {
        final shuffled = List<Song>.from(songs)..shuffle();
        await ref
            .read(audioPlayerServiceProvider)
            .playQueue(shuffled, startIndex: 0);
        if (mounted) {
          context.push(AppRoutes.player);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(formatYtmFeedError(e, isVi: isVi))),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _loadingMixId = null);
      }
    }
  }

  Future<void> _openAddStreamDialog(AppStrings strings) async {
    final result = await showDialog<RadioStation>(
      context: context,
      builder: (_) => _AddCustomStreamDialog(strings: strings),
    );
    if (result == null) return;
    await _addCustomStation(result);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${strings.radioStationAdded}: ${result.name}')),
      );
    }
  }

  Color _presetAccent(ThemeData theme, int index) {
    final scheme = theme.colorScheme;
    return switch (index % 4) {
      0 => scheme.primary,
      1 => scheme.secondary,
      2 => scheme.tertiary,
      _ => scheme.primaryContainer,
    };
  }

  void _scrollToLiveRadio() {
    HapticFeedback.selectionClick();
    final ctx = _liveRadioSectionKey.currentContext;
    if (ctx != null) {
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          alignment: 0.05,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final bgColor = semantic.surfaceBase;
    final topPad = MediaQuery.paddingOf(context).top;

    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final radioFeedAsync = ref.watch(ytmRadioFeedProvider);
    final currentSong = ref.watch(currentSongProvider).asData?.value;
    final isPlaying = ref.watch(isPlayingProvider).asData?.value ?? false;

    final radioFeed = radioFeedAsync.asData?.value;
    final categories = radioFeed?.categories ?? const <YtmMoodCategory>[];
    final shelves = radioFeed?.shelves ?? const <YtmHomeShelf>[];
    final selectedCat = radioFeed?.selectedCategory;
    final isInitialLoading = radioFeedAsync.isLoading && radioFeed == null;
    final isRefreshing = radioFeed?.isRefreshing ?? false;

    final allStations = [..._customStations, ...RadioScreen.builtInStations];
    final leadingShelves = shelves.length > 2 ? shelves.sublist(0, 2) : shelves;
    final trailingShelves =
        shelves.length > 2 ? shelves.sublist(2) : const <YtmHomeShelf>[];
    final textScaler = MediaQuery.textScalerOf(context);
    final mixCardHeight = (108.0 +
            textScaler.scale(14.0) * 2.5 +
            textScaler.scale(11.0) * 1.4)
        .ceilToDouble();

    return Scaffold(
      backgroundColor: bgColor,
      body: RefreshIndicator(
        color: theme.colorScheme.primary,
        backgroundColor: semantic.surfaceElevated,
        onRefresh: () =>
            ref.read(ytmRadioFeedProvider.notifier).refresh(force: true),
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: PinnedBrandHeaderDelegate(
                topPadding: topPad,
                backgroundColor: bgColor,
                appTitle: strings.radioTitle,
                uppercaseTitle: false,
                ytmAccount: ytmAccount,
                initials: ytmInitialsFromName(ytmAccount?.accountName),
                notSignedInLabel: strings.notSignedIn,
                signedInAsLabel: strings.ytmSignedInAs,
                settingsLabel: strings.settingsTitle,
                onAccountTap: () => showYtmAccountQuickSheet(
                  context,
                  session: ytmAccount,
                  strings: strings,
                ),
                onProfileTap: () {
                  HapticFeedback.lightImpact();
                  context.push(AppRoutes.settings);
                },
                trailingAction: Tooltip(
                  message: strings.addCustomStream,
                  child: Semantics(
                    label: strings.addCustomStream,
                    button: true,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: InkWell(
                        key: const Key('radio_add_stream_button'),
                        borderRadius: BorderRadius.circular(24),
                        onTap: () => _openAddStreamDialog(strings),
                        child: Center(
                          child: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: theme.colorScheme.surfaceContainerHigh,
                              border: Border.all(color: semantic.borderSubtle),
                            ),
                            child: Icon(
                              Icons.add_rounded,
                              size: 20,
                              color: semantic.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Live YTM Mood & Genre Chips Bar (+ quick jump to Live Radio)
            SliverToBoxAdapter(
              child: YtmFeedChipsBar(
                isLoading: isInitialLoading,
                items: [
                  ...categories.take(2).map(
                        (cat) => YtmFeedChipItem(
                          label: cat.title,
                          isSelected: selectedCat?.key == cat.key,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(
                              ref
                                  .read(ytmRadioFeedProvider.notifier)
                                  .selectMood(cat),
                            );
                          },
                        ),
                      ),
                  YtmFeedChipItem(
                    label: isVi ? 'Đài trực tiếp' : 'Live Radio',
                    isSelected: false,
                    onTap: _scrollToLiveRadio,
                  ),
                  ...categories.skip(2).map(
                        (cat) => YtmFeedChipItem(
                          label: cat.title,
                          isSelected: selectedCat?.key == cat.key,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            unawaited(
                              ref
                                  .read(ytmRadioFeedProvider.notifier)
                                  .selectMood(cat),
                            );
                          },
                        ),
                      ),
                ],
              ),
            ),
            if (isRefreshing)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),

            // Top Half: Live YTM Radio/Mood Shelves or fallback Mix Presets
            if (isInitialLoading)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: SongListSkeleton(itemCount: 4),
                ),
              )
            else if (radioFeedAsync.hasError && shelves.isEmpty)
              SliverToBoxAdapter(
                child: ErrorStateView(
                  title: isVi
                      ? 'Không thể tải Radio YouTube Music'
                      : 'Unable to Load YouTube Music Radio',
                  message: formatYtmFeedError(radioFeedAsync.error, isVi: isVi),
                  retryLabel: strings.retry,
                  onRetry: () => ref.invalidate(ytmRadioFeedProvider),
                ),
              )
            else if (leadingShelves.isNotEmpty)
              SliverList.builder(
                itemCount: leadingShelves.length,
                itemBuilder: (context, index) => buildYtmFeedShelf(
                  shelf: leadingShelves[index],
                  onSongTap: _playSongAndOpenPlayer,
                  onPlaylistTap: _openPlaylistDetail,
                ),
              )
            else ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.ytmRadioMixes,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: semantic.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        strings.ytmRadioMixesSub,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: mixCardHeight,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _mixPresets.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, index) {
                      final mix = _mixPresets[index];
                      final isSelected = _selectedMixId == mix.id;
                      final isLoading = _loadingMixId == mix.id;
                      return _MixCard(
                        mix: mix,
                        accentColor: _presetAccent(theme, index),
                        isSelected: isSelected,
                        isLoading: isLoading,
                        onTap: () => _startMix(mix),
                      );
                    },
                  ),
                ),
              ),
            ],

            // Live Internet Radio Stations (surfaced right after top 2 YTM shelves)
            SliverToBoxAdapter(
              key: _liveRadioSectionKey,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
                child: LayoutBuilder(
                  builder: (context, constraints) => Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: constraints.maxWidth),
                        child: Text(
                          strings.liveInternetRadio,
                          style: theme.textTheme.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: semantic.textPrimary,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _openAddStreamDialog(strings),
                        icon: const Icon(Icons.add_link_rounded, size: 18),
                        label: Text(strings.addCustomStream),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverList.separated(
                itemCount: allStations.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, index) {
                  final station = allStations[index];
                  final isCurrent = currentSong?.id == 'radio_${station.id}';
                  final isStreaming = isCurrent && isPlaying;

                  return _StationTile(
                    station: station,
                    isCurrent: isCurrent,
                    isStreaming: isStreaming,
                    strings: strings,
                    onTap: () => _playStation(station),
                    onDelete: station.isCustom
                        ? () => _removeCustomStation(station.id)
                        : null,
                  );
                },
              ),
            ),

            // Remaining YTM Radio/Mood browse shelves below Live Radio
            if (trailingShelves.isNotEmpty)
              SliverList.builder(
                itemCount: trailingShelves.length,
                itemBuilder: (context, index) => buildYtmFeedShelf(
                  shelf: trailingShelves[index],
                  onSongTap: _playSongAndOpenPlayer,
                  onPlaylistTap: _openPlaylistDetail,
                ),
              ),

            if (radioFeed?.isLoadingMore == true)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
              ),

            const SliverToBoxAdapter(
              child: SizedBox(height: kYtmFeedBottomClearance),
            ),
          ],
        ),
      ),
    );
  }
}

class _MixCard extends StatelessWidget {
  const _MixCard({
    required this.mix,
    required this.accentColor,
    required this.isSelected,
    required this.isLoading,
    required this.onTap,
  });

  final _RadioMixPreset mix;
  final Color accentColor;
  final bool isSelected;
  final bool isLoading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final resolvedAccent =
        accentColor == theme.colorScheme.primaryContainer
            ? theme.colorScheme.primary
            : accentColor;

    return SizedBox(
      width: 156,
      child: Semantics(
        label: '${mix.title}, ${mix.subtitle}',
        button: true,
        selected: isSelected,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    resolvedAccent.withValues(alpha: isDark ? 0.22 : 0.16),
                    semantic.surfaceElevated,
                  ],
                ),
                border: Border.all(
                  color: isSelected ? resolvedAccent : semantic.borderSubtle,
                  width: isSelected ? 1.5 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: resolvedAccent.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: isLoading
                            ? Padding(
                                padding: const EdgeInsets.all(10),
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: resolvedAccent,
                                ),
                              )
                            : Icon(
                                mix.icon,
                                color: resolvedAccent,
                                size: 22,
                              ),
                      ),
                      const Spacer(),
                      Icon(
                        Icons.play_circle_fill_rounded,
                        color: isSelected
                            ? resolvedAccent
                            : semantic.textSecondary,
                        size: 24,
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    mix.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                      color: semantic.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    mix.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: semantic.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StationTile extends StatelessWidget {
  const _StationTile({
    required this.station,
    required this.isCurrent,
    required this.isStreaming,
    required this.strings,
    required this.onTap,
    this.onDelete,
  });

  final RadioStation station;
  final bool isCurrent;
  final bool isStreaming;
  final AppStrings strings;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final accent = theme.colorScheme.primary;
    final cardColor = isCurrent
        ? accent.withValues(alpha: 0.12)
        : semantic.surfaceElevated;

    return Semantics(
      label: '${station.name}, ${station.genre}',
      button: true,
      child: Material(
        color: cardColor,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isCurrent
                    ? accent.withValues(alpha: 0.65)
                    : semantic.borderSubtle,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: isStreaming
                        ? AudioVisualizerBars(
                            isPlaying: true,
                            barCount: 4,
                            height: 22,
                            color: accent,
                          )
                        : Icon(
                            Icons.radio_rounded,
                            color: isCurrent
                                ? accent
                                : semantic.textSecondary,
                            size: 24,
                          ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              station.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: isCurrent
                                    ? accent
                                    : semantic.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: station.isCustom
                                  ? theme.colorScheme.secondaryContainer
                                  : accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              station.isCustom
                                  ? strings.customBadge
                                  : strings.liveBadge,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                                color: station.isCustom
                                    ? theme.colorScheme.onSecondaryContainer
                                    : accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        isStreaming
                            ? '${strings.nowStreaming} • ${station.genre}'
                            : station.genre,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: semantic.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onDelete != null)
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                    tooltip: strings.cancel,
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: onDelete,
                  ),
                IconButton(
                  icon: Icon(
                    isStreaming
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_fill_rounded,
                    size: 32,
                    color: isCurrent ? accent : semantic.textPrimary,
                  ),
                  tooltip: isStreaming ? 'Pause' : strings.playNow,
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: onTap,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddCustomStreamDialog extends StatefulWidget {
  const _AddCustomStreamDialog({required this.strings});

  final AppStrings strings;

  @override
  State<_AddCustomStreamDialog> createState() => _AddCustomStreamDialogState();
}

class _AddCustomStreamDialogState extends State<_AddCustomStreamDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _genreCtrl = TextEditingController();
  final _urlCtrl = TextEditingController();

  @override
  void dispose() {
    _nameCtrl.dispose();
    _genreCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final name = _nameCtrl.text.trim();
    final genre = _genreCtrl.text.trim().isEmpty
        ? 'Live Radio'
        : _genreCtrl.text.trim();
    final url = _urlCtrl.text.trim();

    Navigator.of(context).pop(
      RadioStation(
        id: 'custom_${DateTime.now().millisecondsSinceEpoch}',
        name: name,
        genre: genre,
        streamUrl: url,
        isCustom: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return AlertDialog(
      title: Text(strings.customStreamDialogTitle),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: strings.stationNameLabel,
                  hintText: 'Lofi Beats 24/7',
                ),
                validator: (value) {
                  if (value == null || value.trim().isEmpty) {
                    return strings.stationNameRequired;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _genreCtrl,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: strings.stationGenreLabel,
                  hintText: 'Chill / Electronic',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: strings.streamUrlLabel,
                  hintText: 'https://stream.example.com/live.mp3',
                ),
                validator: (value) {
                  final raw = value?.trim() ?? '';
                  final uri = Uri.tryParse(raw);
                  final isValid = uri != null &&
                      (uri.scheme == 'http' || uri.scheme == 'https') &&
                      uri.host.isNotEmpty;
                  if (!isValid) {
                    return strings.invalidStreamUrl;
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(strings.cancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(strings.addStationAction),
        ),
      ],
    );
  }
}
