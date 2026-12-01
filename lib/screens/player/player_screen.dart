// ignore_for_file: deprecated_member_use
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/services/audio/audio_player_service.dart';
import '../../core/services/audio/sleep_timer_service.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../models/song.dart';
import '../../widgets/animated_favorite_button.dart';
import '../../widgets/animated_play_pause_button.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/audio_visualizer_bars.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/glass_container.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  bool _isDrivingMode = false;
  String? _lastArtworkPath;
  Color? _dynamicAccent;

  Future<void> _updateDynamicAccent(String? artworkPath, Brightness brightness) async {
    if (artworkPath == _lastArtworkPath) return;
    _lastArtworkPath = artworkPath;
    if (artworkPath == null || artworkPath.isEmpty) {
      if (mounted && _dynamicAccent != null) {
        setState(() => _dynamicAccent = null);
      }
      return;
    }

    final isNetwork = artworkPath.startsWith('http://') || artworkPath.startsWith('https://');
    if (!isNetwork && !File(artworkPath).existsSync()) {
      if (mounted && _dynamicAccent != null) {
        setState(() => _dynamicAccent = null);
      }
      return;
    }

    try {
      final ImageProvider provider = isNetwork
          ? NetworkImage(artworkPath)
          : FileImage(File(artworkPath));
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: brightness,
      );
      if (mounted && _lastArtworkPath == artworkPath) {
        setState(() => _dynamicAccent = scheme.primary);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final currentSongAsync = ref.watch(currentSongProvider);
    final isPlaying = ref.watch(isPlayingProvider).asData?.value ?? false;
    final shuffleMode = ref.watch(shuffleModeProvider).asData?.value ?? ShuffleMode.off;
    final repeatMode = ref.watch(repeatModeProvider).asData?.value ?? RepeatMode.off;
    final strings = ref.watch(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final accentColor = _dynamicAccent ?? theme.colorScheme.primary;

    return Scaffold(
      body: currentSongAsync.when(
        data: (song) {
          _updateDynamicAccent(song?.artworkPath, theme.brightness);

          if (_isDrivingMode) {
            return _buildDrivingMode(context, song, isPlaying, playerSvc, accentColor);
          }

          return GestureDetector(
            onHorizontalDragEnd: (details) {
              if (details.primaryVelocity == null) return;
              if (details.primaryVelocity! < -300) {
                playerSvc.next();
              } else if (details.primaryVelocity! > 300) {
                playerSvc.previous();
              }
            },
            child: Stack(
              children: [
                // blurred artwork background
                if (song != null && song.artworkPath != null && song.artworkPath!.isNotEmpty) ...[
                  Positioned.fill(
                    child: ArtworkImage(
                      artworkPath: song.artworkPath,
                      fit: BoxFit.cover,
                      size: 400,
                    ),
                  ),
                  Positioned.fill(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 24.0, sigmaY: 24.0),
                      child: Container(color: Colors.black.withOpacity(0.4)),
                    ),
                  ),
                ],
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final availableHeight = constraints.maxHeight;
                      final artworkSize = (availableHeight * 0.28).clamp(120.0, 260.0);

                      return Column(
                        children: [
                          AppBar(
                            title: Text(strings.nowPlaying),
                            backgroundColor: Colors.transparent,
                            elevation: 0,
                            actions: [
                              if (song != null && YouTubeMusicService.isYouTubeSong(song))
                                IconButton(
                                  icon: const Icon(Icons.radio_rounded),
                                  tooltip: strings.startRadio,
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () => _startRadioFromSong(context, playerSvc, song),
                                ),
                              IconButton(
                                icon: const Icon(Icons.lyrics_outlined),
                                tooltip: strings.lyrics,
                                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                onPressed: () => context.push(AppRoutes.lyrics),
                              ),
                              IconButton(
                                icon: const Icon(Icons.speed_rounded),
                                tooltip: strings.speedAndPitch,
                                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                onPressed: () => _showSpeedAndPitchSheet(context, ref),
                              ),
                              IconButton(
                                icon: const Icon(Icons.equalizer_rounded),
                                tooltip: 'Equalizer',
                                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                onPressed: () => context.push(AppRoutes.equalizer),
                              ),
                              IconButton(
                                icon: const Icon(Icons.directions_car_rounded),
                                tooltip: strings.drivingMode,
                                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                onPressed: () => setState(() => _isDrivingMode = true),
                              ),
                            ],
                          ),
                          const Spacer(),
                          if (song != null) ...[
                            Hero(
                              tag: 'artwork-${song.id}',
                              child: ArtworkImage(
                                artworkPath: song.artworkPath,
                                size: artworkSize,
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24.0),
                              child: Column(
                                children: [
                                  Text(
                                    song.title,
                                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    song.artist,
                                    style: Theme.of(context).textTheme.bodyMedium,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                  ),
                                  if (song.album.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      song.album,
                                      style: Theme.of(context).textTheme.bodySmall,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                    ),
                                  ],
                                  const SizedBox(height: 6),
                                  _buildQualityBadge(context, playerSvc, song),
                                ],
                              ),
                            ),
                          ],
                          const Spacer(),
                          if (song != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4.0),
                              child: AudioVisualizerBars(
                                isPlaying: isPlaying,
                                height: 22,
                                color: accentColor,
                              ),
                            ),
                          // Isolated Progress Bar - only this widget rebuilds on position ticks!
                          const PlayerProgressBar(),
                          // Controls
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.shuffle),
                                  color: shuffleMode == ShuffleMode.on ? Theme.of(context).colorScheme.primary : null,
                                  tooltip: 'Shuffle',
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () => playerSvc.toggleShuffle(),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.skip_previous_rounded),
                                  iconSize: 32,
                                  tooltip: 'Previous song',
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () => playerSvc.previous(),
                                ),
                                AnimatedPlayPauseButton(
                                  isPlaying: isPlaying,
                                  size: 64,
                                  iconSize: 34,
                                  tooltip: isPlaying ? 'Pause' : 'Play',
                                  onPressed: () => isPlaying ? playerSvc.pause() : playerSvc.play(),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.skip_next_rounded),
                                  iconSize: 32,
                                  tooltip: 'Next song',
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () => playerSvc.next(),
                                ),
                                IconButton(
                                  icon: Icon(
                                    repeatMode == RepeatMode.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                                  ),
                                  color: repeatMode != RepeatMode.off ? Theme.of(context).colorScheme.primary : null,
                                  tooltip: 'Repeat',
                                  constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                  onPressed: () {
                                    RepeatMode nextMode;
                                    if (repeatMode == RepeatMode.off) {
                                      nextMode = RepeatMode.all;
                                    } else if (repeatMode == RepeatMode.all) {
                                      nextMode = RepeatMode.one;
                                    } else {
                                      nextMode = RepeatMode.off;
                                    }
                                    playerSvc.setRepeatMode(nextMode);
                                  },
                                ),
                              ],
                            ),
                          ),
                          // Secondary actions
                          if (song != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 16.0),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                children: [
                                  Consumer(
                                    builder: (context, ref, child) {
                                      final isFavoriteAsync = ref.watch(isSongFavoriteProvider(song.id));
                                      final isFavorite = isFavoriteAsync.value ?? false;
                                      return AnimatedFavoriteButton(
                                        isFavorite: isFavorite,
                                        size: 28,
                                        onToggle: () async {
                                          await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
                                          ref.invalidate(isSongFavoriteProvider(song.id));
                                          ref.invalidate(favoriteSongsProvider);
                                        },
                                      );
                                    },
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.queue_music_rounded),
                                    tooltip: 'Queue',
                                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                    onPressed: () => context.push(AppRoutes.queue),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.playlist_add_rounded),
                                    tooltip: 'Add to Playlist',
                                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                    onPressed: () => _showAddToPlaylistBottomSheet(context, ref, song),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.equalizer_rounded),
                                    tooltip: 'Equalizer',
                                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                    onPressed: () => context.push(AppRoutes.equalizer),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.timer_outlined),
                                    tooltip: 'Sleep Timer',
                                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                                    onPressed: () => _showSleepTimerSheet(context, ref),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, st) => ErrorStateView(
          title: 'Playback Error',
          message: e.toString(),
          onRetry: () => ref.invalidate(playerStateStreamProvider),
        ),
      ),
    );
  }

  Widget _buildDrivingMode(
    BuildContext context,
    Song? song,
    bool isPlaying,
    AudioPlayerService playerSvc,
    Color accentColor,
  ) {
    final theme = Theme.of(context);
    return SafeArea(
      child: GestureDetector(
        onHorizontalDragEnd: (details) {
          if (details.primaryVelocity == null) return;
          if (details.primaryVelocity! < -250) {
            playerSvc.next();
          } else if (details.primaryVelocity! > 250) {
            playerSvc.previous();
          }
        },
        child: Container(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.directions_car_rounded),
                      SizedBox(width: 8),
                      Text(
                        'Driving Mode',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () => setState(() => _isDrivingMode = false),
                    icon: const Icon(Icons.close_rounded),
                    label: const Text('Exit'),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                song?.title ?? 'No Song Selected',
                style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              Text(
                song?.artist ?? '',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const Spacer(),
              const PlayerProgressBar(),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton.filledTonal(
                    iconSize: 48,
                    padding: const EdgeInsets.all(20),
                    icon: const Icon(Icons.skip_previous_rounded),
                    onPressed: () => playerSvc.previous(),
                  ),
                  AnimatedPlayPauseButton(
                    isPlaying: isPlaying,
                    size: 96,
                    iconSize: 52,
                    color: accentColor,
                    iconColor: theme.colorScheme.onPrimary,
                    onPressed: () => isPlaying ? playerSvc.pause() : playerSvc.play(),
                  ),
                  IconButton.filledTonal(
                    iconSize: 48,
                    padding: const EdgeInsets.all(20),
                    icon: const Icon(Icons.skip_next_rounded),
                    onPressed: () => playerSvc.next(),
                  ),
                ],
              ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }

  String _formatQualityBadge(Song song) {
    if (song.format.toUpperCase() == 'RADIO') {
      return 'RADIO · LIVE';
    }
    final parts = <String>[
      if (YouTubeMusicService.isYouTubeSong(song)) 'YTM',
      song.format.toUpperCase(),
      if (song.sampleRate > 0) '${(song.sampleRate / 1000).toStringAsFixed(1)} kHz',
      if (song.bitrate > 0) '${song.bitrate} kbps',
    ];
    return parts.join(' · ');
  }

  Widget _buildQualityBadge(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
  ) {
    return GestureDetector(
      onTap: () => _showQualitySheet(context, playerSvc, song),
      child: GlassContainer(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        borderRadius: BorderRadius.circular(20),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.high_quality_rounded,
              size: 14,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 6),
            Text(
              _formatQualityBadge(song),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                  ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startRadioFromSong(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
  ) async {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Building radio queue from similar tracks...')),
    );
    try {
      final related = await YouTubeMusicService.instance.getRelatedSongs(videoId);
      for (final track in related) {
        await playerSvc.addToQueue(track);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added ${related.length} radio tracks to queue')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Radio unavailable: $e')),
        );
      }
    }
  }

  void _showQualitySheet(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
  ) {
    final isYtm = YouTubeMusicService.isYouTubeSong(song);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final currentQuality = playerSvc.streamQuality;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ref.read(appStringsProvider).audioQuality,
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Text('Format: ${song.format}'),
                  if (song.bitrate > 0) Text('Bitrate: ${song.bitrate} kbps'),
                  if (song.sampleRate > 0) Text('Sample Rate: ${song.sampleRate} Hz'),
                  if (isYtm) ...[
                    const SizedBox(height: 16),
                    const Text(
                      'YouTube Music Stream Quality',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<StreamQuality>(
                      selected: {currentQuality},
                      onSelectionChanged: (selection) async {
                        await playerSvc.setStreamQuality(selection.first);
                        setSheetState(() {});
                      },
                      segments: const [
                        ButtonSegment(value: StreamQuality.low, label: Text('Low')),
                        ButtonSegment(value: StreamQuality.medium, label: Text('Medium')),
                        ButtonSegment(value: StreamQuality.high, label: Text('High')),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showSpeedAndPitchSheet(BuildContext context, WidgetRef ref) {
    final playerSvc = ref.read(audioPlayerServiceProvider);
    showModalBottomSheet(
      context: context,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, ref, _) {
            final speed = ref.watch(playbackSpeedProvider).asData?.value ?? 1.0;
            final pitch = ref.watch(playbackPitchProvider).asData?.value ?? 1.0;

            Future<void> applyPreset(double targetSpeed, double targetPitch) async {
              await playerSvc.setSpeed(targetSpeed);
              await playerSvc.setPitch(targetPitch);
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          ref.watch(appStringsProvider).speedAndPitch,
                          style: Theme.of(ctx).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        TextButton(
                          onPressed: () => applyPreset(1.0, 1.0),
                          child: const Text('Reset'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          label: const Text('Normal'),
                          onPressed: () => applyPreset(1.0, 1.0),
                        ),
                        ActionChip(
                          label: const Text('Slowed'),
                          onPressed: () => applyPreset(0.85, 0.88),
                        ),
                        ActionChip(
                          label: const Text('Deep Slowed'),
                          onPressed: () => applyPreset(0.78, 0.80),
                        ),
                        ActionChip(
                          label: const Text('Nightcore'),
                          onPressed: () => applyPreset(1.25, 1.22),
                        ),
                        ActionChip(
                          label: const Text('Fast 1.5x'),
                          onPressed: () => applyPreset(1.50, 1.0),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Speed', style: TextStyle(fontWeight: FontWeight.w600)),
                        Text('${speed.toStringAsFixed(2)}x'),
                      ],
                    ),
                    Slider(
                      value: speed.clamp(0.5, 2.0),
                      min: 0.5,
                      max: 2.0,
                      divisions: 30,
                      onChanged: (v) => playerSvc.setSpeed(v),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Pitch', style: TextStyle(fontWeight: FontWeight.w600)),
                        Text('${pitch.toStringAsFixed(2)}x'),
                      ],
                    ),
                    Slider(
                      value: pitch.clamp(0.5, 1.5),
                      min: 0.5,
                      max: 1.5,
                      divisions: 20,
                      onChanged: (v) => playerSvc.setPitch(v),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showSleepTimerSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Set Sleep Timer',
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [15, 30, 45, 60, 90].map((mins) {
                  return ActionChip(
                    label: Text('$mins min'),
                    onPressed: () {
                      SleepTimerService.instance.setTimer(Duration(minutes: mins));
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Sleep timer set for $mins minutes')),
                      );
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.music_off_rounded),
                title: const Text('Stop after current song'),
                onTap: () {
                  SleepTimerService.instance.setStopAfterCurrentSong();
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Playback will stop after current song finishes')),
                  );
                },
              ),
              if (SleepTimerService.instance.isActive) ...[
                const SizedBox(height: 8),
                FilledButton.tonal(
                  onPressed: () {
                    SleepTimerService.instance.cancel();
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Sleep timer canceled')),
                    );
                  },
                  child: const Text('Cancel Timer'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _showAddToPlaylistBottomSheet(BuildContext context, WidgetRef ref, Song song) {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return Consumer(
          builder: (context, ref, child) {
            final playlistsAsync = ref.watch(playlistsProvider);
            return playlistsAsync.when(
              data: (playlists) {
                if (playlists.isEmpty) {
                  return const SizedBox(
                    height: 200,
                    child: Center(child: Text('No playlists found.')),
                  );
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(16.0),
                      child: Text(
                        'Add to Playlist',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: playlists.length,
                        itemBuilder: (context, index) {
                          final playlist = playlists[index];
                          return ListTile(
                            leading: const Icon(Icons.playlist_play),
                            title: Text(playlist.name),
                            onTap: () async {
                              await ref.read(playlistRepositoryProvider).addSongToPlaylist(playlist.id, song.id);
                              ref.invalidate(playlistWithSongsProvider(playlist.id));
                              if (context.mounted) {
                                Navigator.of(context).pop();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('Added to ${playlist.name}')),
                                );
                              }
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
              loading: () => const SizedBox(height: 200, child: Center(child: CircularProgressIndicator())),
              error: (e, st) => SizedBox(height: 200, child: Center(child: Text('Error: $e'))),
            );
          },
        );
      },
    );
  }
}

/// Isolated widget for rendering playback scrubber and timestamps.
/// Only this widget listens to 5Hz position ticks, keeping the rest of PlayerScreen static.
class PlayerProgressBar extends ConsumerWidget {
  const PlayerProgressBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progressAsync = ref.watch(playbackProgressProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);

    final position = progressAsync.asData?.value.position ?? Duration.zero;
    final duration = progressAsync.asData?.value.duration ?? Duration.zero;

    final posMs = position.inMilliseconds.clamp(0, duration.inMilliseconds > 0 ? duration.inMilliseconds : 0).toDouble();
    final durMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        children: [
          Slider(
            value: posMs.clamp(0.0, durMs),
            max: durMs,
            onChanged: (v) => playerSvc.seek(Duration(milliseconds: v.round())),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(_formatDuration(position)),
              Text(_formatDuration(duration)),
            ],
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mm:$ss';
  }
}

