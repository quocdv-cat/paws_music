import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../models/song.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/audio_visualizer_bars.dart';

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
    required this.category,
    required this.icon,
    required this.accentColor,
    this.searchQuery,
  });

  final String id;
  final String title;
  final String subtitle;
  final String category;
  final IconData icon;
  final Color accentColor;
  final String? searchQuery;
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

class _RadioScreenState extends ConsumerState<RadioScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  List<RadioStation> _customStations = const [];
  String? _selectedMixId;
  String? _loadingMixId;

  static const List<_RadioMixPreset> _mixPresets = [
    _RadioMixPreset(
      id: 'mix_focus',
      title: 'Focus & Lo-Fi',
      subtitle: 'Lo-Fi Chill Radio',
      category: 'Lo-Fi Chill',
      icon: Icons.headphones_rounded,
      accentColor: Color(0xFF4ADE80),
    ),
    _RadioMixPreset(
      id: 'mix_vpop',
      title: 'V-Pop Essentials',
      subtitle: 'Artist & Hit Mix',
      category: 'V-Pop',
      icon: Icons.graphic_eq_rounded,
      accentColor: Color(0xFF38BDF8),
    ),
    _RadioMixPreset(
      id: 'mix_energize',
      title: 'Energize Boost',
      subtitle: 'Upbeat & EDM',
      category: 'EDM',
      icon: Icons.bolt_rounded,
      accentColor: Color(0xFFF59E0B),
    ),
    _RadioMixPreset(
      id: 'mix_acoustic',
      title: 'Late Night Acoustic',
      subtitle: 'Unplugged & Calm',
      category: 'Acoustic',
      icon: Icons.nightlight_round,
      accentColor: Color(0xFFA78BFA),
    ),
    _RadioMixPreset(
      id: 'mix_indie_artist',
      title: 'Hoang Dung Radio',
      subtitle: 'Artist Mix',
      category: 'V-Pop',
      searchQuery: 'Hoàng Dũng Radio Mix',
      icon: Icons.person_pin_circle_rounded,
      accentColor: Color(0xFFF472B6),
    ),
    _RadioMixPreset(
      id: 'mix_top_hits',
      title: 'Global Top Hits',
      subtitle: 'Trending Mix',
      category: 'Top Hits',
      icon: Icons.trending_up_rounded,
      accentColor: Color(0xFF1DB954),
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadCustomStations();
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

  Future<void> _startMix(_RadioMixPreset mix) async {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedMixId = mix.id;
      _loadingMixId = _isTestEnv ? null : mix.id;
    });

    if (_isTestEnv) return;

    ref.read(ytmCategoryProvider.notifier).setCategory(mix.category);
    try {
      final backend = ref.read(youtubeBackendProvider);
      final session = ref.read(ytmAccountProvider).asData?.value;
      final songs = mix.searchQuery != null
          ? await backend.searchTracks(mix.searchQuery!)
          : await backend.getHomeFeed(
              session: session,
              category: mix.category,
            );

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
          SnackBar(content: Text('Unable to start mix: $e')),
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

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final currentSong = ref.watch(currentSongProvider).asData?.value;
    final isPlaying = ref.watch(isPlayingProvider).asData?.value ?? false;
    final ytmTracksAsync = _isTestEnv
        ? const AsyncData(<Song>[])
        : ref.watch(ytmTracksProvider);

    final allStations = [..._customStations, ...RadioScreen.builtInStations];

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            strings.radioTitle,
                            style: theme.textTheme.headlineLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            strings.radioSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    _SquareCircleAction(
                      key: const Key('radio_add_stream_button'),
                      icon: Icons.add_rounded,
                      tooltip: strings.addCustomStream,
                      isDark: isDark,
                      onTap: () => _openAddStreamDialog(strings),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Section 1: Quick YouTube Music Mood / Artist Radio Mixes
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
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    strings.ytmRadioMixesSub,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 156,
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
                    isSelected: isSelected,
                    isLoading: isLoading,
                    isDark: isDark,
                    onTap: () => _startMix(mix),
                  );
                },
              ),
            ),
          ),

          // Active YTM quick-picks preview (non-test or overridden)
          ytmTracksAsync.when(
            loading: () => const SliverToBoxAdapter(child: SizedBox.shrink()),
            error: (_, _) =>
                const SliverToBoxAdapter(child: SizedBox.shrink()),
            data: (tracks) {
              if (tracks.isEmpty) {
                return const SliverToBoxAdapter(child: SizedBox.shrink());
              }
              final preview = tracks.take(8).toList();
              return SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
                      child: Text(
                        strings.ytmQuickPicks,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 168,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        itemCount: preview.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 12),
                        itemBuilder: (context, idx) {
                          final song = preview[idx];
                          return SizedBox(
                            width: 118,
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () async {
                                await ref
                                    .read(audioPlayerServiceProvider)
                                    .playQueue(preview, startIndex: idx);
                                if (context.mounted) {
                                  context.push(AppRoutes.player);
                                }
                              },
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ArtworkImage(
                                    artworkPath: song.artworkPath,
                                    size: 118,
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall?.copyWith(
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
                ),
              );
            },
          ),

          // Section 2: Live Internet Radio Stations
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.liveInternetRadio,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _openAddStreamDialog(strings),
                    icon: const Icon(Icons.add_link_rounded, size: 18),
                    label: Text(strings.addCustomStream),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                    ),
                  ),
                ],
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
                  isDark: isDark,
                  strings: strings,
                  onTap: () => _playStation(station),
                  onDelete: station.isCustom
                      ? () => _removeCustomStation(station.id)
                      : null,
                );
              },
            ),
          ),

          // 185px bottom clearance for floating MiniPlayer + Bottom Nav Bar
          const SliverToBoxAdapter(
            child: SizedBox(height: 185),
          ),
        ],
      ),
    );
  }
}

class _SquareCircleAction extends StatelessWidget {
  const _SquareCircleAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.isDark,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: tooltip,
        button: true,
        child: Material(
          color: isDark
              ? const Color(0xFF1A1A22)
              : theme.colorScheme.surfaceContainerHigh,
          shape: const CircleBorder(),
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 48,
              height: 48,
              child: Icon(
                icon,
                size: 22,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MixCard extends StatelessWidget {
  const _MixCard({
    required this.mix,
    required this.isSelected,
    required this.isLoading,
    required this.isDark,
    required this.onTap,
  });

  final _RadioMixPreset mix;
  final bool isSelected;
  final bool isLoading;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseBg = isDark
        ? const Color(0xFF14141A)
        : theme.colorScheme.surfaceContainerHigh;

    return SizedBox(
      width: 148,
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
                  mix.accentColor.withValues(alpha: isDark ? 0.24 : 0.18),
                  baseBg,
                ],
              ),
              border: Border.all(
                color: isSelected
                    ? mix.accentColor
                    : (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : theme.colorScheme.outlineVariant
                            .withValues(alpha: 0.45)),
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
                        color: mix.accentColor.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: isLoading
                          ? Padding(
                              padding: const EdgeInsets.all(10),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: mix.accentColor,
                              ),
                            )
                          : Icon(
                              mix.icon,
                              color: mix.accentColor,
                              size: 22,
                            ),
                    ),
                    const Spacer(),
                    Icon(
                      Icons.play_circle_fill_rounded,
                      color: isSelected
                          ? mix.accentColor
                          : theme.colorScheme.onSurface.withValues(alpha: 0.7),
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
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  mix.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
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
    required this.isDark,
    required this.strings,
    required this.onTap,
    this.onDelete,
  });

  final RadioStation station;
  final bool isCurrent;
  final bool isStreaming;
  final bool isDark;
  final AppStrings strings;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final cardColor = isDark
        ? (isCurrent ? const Color(0xFF1A221E) : const Color(0xFF14141A))
        : (isCurrent
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
            : theme.colorScheme.surfaceContainerLow);

    return Material(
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
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.07)
                      : theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.4)),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF1E1E28)
                      : theme.colorScheme.surfaceContainerHighest,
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
                              : theme.colorScheme.onSurfaceVariant,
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
                              color: isCurrent ? accent : null,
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
                        color: theme.colorScheme.onSurfaceVariant,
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
                  color: isCurrent
                      ? accent
                      : theme.colorScheme.onSurface.withValues(alpha: 0.85),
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
