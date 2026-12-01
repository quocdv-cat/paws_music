// ignore_for_file: deprecated_member_use
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/audio_player_service.dart';
import '../../core/services/audio/sleep_timer_service.dart';
import '../../core/services/youtube/youtube_backend.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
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
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  bool _isDrivingMode = false;
  String? _lastArtworkPath;
  Color? _dynamicAccent;

  Future<void> _updateDynamicAccent(
    String? artworkPath,
    Brightness brightness,
  ) async {
    if (artworkPath == _lastArtworkPath) return;
    _lastArtworkPath = artworkPath;
    if (artworkPath == null || artworkPath.isEmpty) {
      if (mounted && _dynamicAccent != null) {
        setState(() => _dynamicAccent = null);
      }
      return;
    }

    final isNetwork =
        artworkPath.startsWith('http://') || artworkPath.startsWith('https://');
    if (isNetwork && _isTestEnv) {
      return;
    }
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

  void _handleDismiss(BuildContext context) {
    HapticFeedback.lightImpact();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    GoRouter.maybeOf(context)?.go(AppRoutes.home);
  }

  void _pushRoute(BuildContext context, String route) {
    HapticFeedback.selectionClick();
    GoRouter.maybeOf(context)?.push(route);
  }

  @override
  Widget build(BuildContext context) {
    final currentSongAsync = ref.watch(currentSongProvider);
    final isPlaying = ref.watch(isPlayingProvider).asData?.value ?? false;
    final shuffleMode =
        ref.watch(shuffleModeProvider).asData?.value ?? ShuffleMode.off;
    final repeatMode =
        ref.watch(repeatModeProvider).asData?.value ?? RepeatMode.off;
    final strings = ref.watch(appStringsProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final appearance = ref.watch(appearanceSettingsProvider).value;
    final usePureBlack = (appearance?.usePureBlack ?? false) && isDark;
    final accentColor = _dynamicAccent ?? theme.colorScheme.primary;

    ref.listen<AsyncValue<PlayerStateModel>>(playerStateStreamProvider,
        (prev, next) {
      final prevErr = prev?.asData?.value.lastError;
      final nextErr = next.asData?.value.lastError;
      if (nextErr != null && nextErr != prevErr && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Playback error: $nextErr')),
        );
      }
    });

    return Scaffold(
      backgroundColor: isDark ? Colors.black : theme.scaffoldBackgroundColor,
      body: currentSongAsync.when(
        data: (song) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _updateDynamicAccent(song?.artworkPath, theme.brightness);
            }
          });

          if (_isDrivingMode) {
            return _buildDrivingMode(
              context,
              song,
              isPlaying,
              playerSvc,
              accentColor,
              strings,
            );
          }

          final hasArtwork =
              song != null && (song.artworkPath?.trim().isNotEmpty ?? false);

          return GestureDetector(
            onHorizontalDragEnd: (details) {
              final velocity = details.primaryVelocity;
              if (velocity == null) return;
              if (velocity < -300) {
                HapticFeedback.lightImpact();
                playerSvc.next();
              } else if (velocity > 300) {
                HapticFeedback.lightImpact();
                playerSvc.previous();
              }
            },
            child: Stack(
              children: [
                // Square dark-OLED / clean light ambient canvas
                Positioned.fill(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 500),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: const [0.0, 0.55, 1.0],
                        colors: isDark
                            ? [
                                accentColor.withValues(
                                  alpha: usePureBlack ? 0.16 : 0.24,
                                ),
                                Colors.black,
                                Colors.black,
                              ]
                            : [
                                accentColor.withValues(alpha: 0.15),
                                theme.scaffoldBackgroundColor,
                                theme.scaffoldBackgroundColor,
                              ],
                      ),
                    ),
                  ),
                ),
                // Optional subtle blurred artwork ambiance when not in pure black OLED mode
                if (hasArtwork && !usePureBlack && !_isTestEnv) ...[
                  Positioned.fill(
                    child: Opacity(
                      opacity: isDark ? 0.22 : 0.10,
                      child: ArtworkImage(
                        artworkPath: song.artworkPath,
                        fit: BoxFit.cover,
                        size: 400,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 36.0, sigmaY: 36.0),
                      child: Container(
                        color: isDark
                            ? Colors.black.withValues(alpha: 0.55)
                            : theme.scaffoldBackgroundColor
                                .withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                ],
                SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final availableHeight = constraints.maxHeight;
                      final availableWidth = constraints.maxWidth;
                      final isCompact = availableHeight < 650;
                      final maxArtworkSide =
                          math.max(112.0, math.min(availableWidth - 48, 336.0));
                      final rawArtworkSide = isCompact
                          ? availableHeight * 0.29
                          : availableHeight * 0.37;
                      final artworkSize =
                          rawArtworkSide.clamp(112.0, maxArtworkSide);
                      final artworkRadius =
                          BorderRadius.circular(isCompact ? 20 : 28);

                      return Column(
                        children: [
                          _buildTopHeader(
                            context,
                            song: song,
                            strings: strings,
                            playerSvc: playerSvc,
                            isDark: isDark,
                          ),
                          if (song == null)
                            Expanded(
                              child: _buildEmptyPlayerState(
                                context,
                                isCompact: isCompact,
                                isDark: isDark,
                                accentColor: accentColor,
                              ),
                            )
                          else ...[
                            const Spacer(),
                            // Hero Artwork with subtle ambient glow
                            AnimatedScale(
                              scale: isPlaying ? 1.0 : 0.94,
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeOutCubic,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: artworkRadius,
                                  boxShadow: [
                                    BoxShadow(
                                      color: accentColor.withValues(
                                        alpha: isDark ? 0.34 : 0.22,
                                      ),
                                      blurRadius: isCompact ? 26 : 44,
                                      spreadRadius: isCompact ? 0 : 2,
                                      offset: Offset(0, isCompact ? 8 : 14),
                                    ),
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: isDark ? 0.55 : 0.14,
                                      ),
                                      blurRadius: 24,
                                      offset: const Offset(0, 10),
                                    ),
                                  ],
                                ),
                                child: Hero(
                                  tag: 'artwork-${song.id}',
                                  child: ArtworkImage(
                                    artworkPath: song.artworkPath,
                                    size: artworkSize,
                                    borderRadius: artworkRadius,
                                  ),
                                ),
                              ),
                            ),
                            SizedBox(height: isCompact ? 10 : 20),
                            // Bold Google Sans Track Info + Quality Badge + Favorite
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 24.0),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          song.title,
                                          style: theme.textTheme.headlineSmall
                                              ?.copyWith(
                                            fontSize: isCompact ? 19 : 23,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.4,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        const SizedBox(height: 3),
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                song.artist,
                                                style: theme
                                                    .textTheme.bodyMedium
                                                    ?.copyWith(
                                                  fontSize:
                                                      isCompact ? 13 : 14.5,
                                                  fontWeight: FontWeight.w500,
                                                  color: theme.colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (song.album.isNotEmpty)
                                              Flexible(
                                                child: Text(
                                                  ' · ${song.album}',
                                                  style: theme
                                                      .textTheme.bodyMedium
                                                      ?.copyWith(
                                                    fontSize:
                                                        isCompact ? 13 : 14.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: theme.colorScheme
                                                        .onSurfaceVariant
                                                        .withValues(alpha: 0.75),
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                          ],
                                        ),
                                        if (!isCompact) ...[
                                          const SizedBox(height: 8),
                                          _buildQualityBadge(
                                            context,
                                            playerSvc,
                                            song,
                                            accentColor,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Consumer(
                                    builder: (context, ref, _) {
                                      final isFavorite = ref
                                              .watch(
                                                isSongFavoriteProvider(song.id),
                                              )
                                              .value ??
                                          false;
                                      return AnimatedFavoriteButton(
                                        isFavorite: isFavorite,
                                        size: isCompact ? 24 : 26,
                                        onToggle: () => _toggleFavorite(song),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            if (isCompact) ...[
                              const SizedBox(height: 4),
                              _buildQualityBadge(
                                context,
                                playerSvc,
                                song,
                                accentColor,
                              ),
                            ],
                            const Spacer(),
                            if (!isCompact)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4.0),
                                child: AudioVisualizerBars(
                                  isPlaying: isPlaying,
                                  height: 18,
                                  color: accentColor,
                                ),
                              ),
                            // Isolated Progress Bar
                            PlayerProgressBar(accentColor: accentColor),
                            SizedBox(height: isCompact ? 4 : 8),
                            // Main Transport Bar
                            _buildTransportBar(
                              context,
                              isPlaying: isPlaying,
                              shuffleMode: shuffleMode,
                              repeatMode: repeatMode,
                              playerSvc: playerSvc,
                              accentColor: accentColor,
                              isCompact: isCompact,
                              isDark: isDark,
                            ),
                            SizedBox(height: isCompact ? 6 : 12),
                            // Quick Action Strip (Lyrics, Queue, EQ, Speed & Pitch, Sleep Timer, Driving Mode, Favorite)
                            _buildQuickActionStrip(
                              context,
                              song: song,
                              strings: strings,
                              playerSvc: playerSvc,
                              isCompact: isCompact,
                              isDark: isDark,
                              accentColor: accentColor,
                            ),
                            SizedBox(height: isCompact ? 6 : 12),
                          ],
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

  Widget _buildTopHeader(
    BuildContext context, {
    required Song? song,
    required AppStrings strings,
    required AudioPlayerService playerSvc,
    required bool isDark,
  }) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Row(
        children: [
          _SquareCircleIconButton(
            icon: Icons.keyboard_arrow_down_rounded,
            tooltip: strings.close,
            onPressed: () => _handleDismiss(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  strings.nowPlaying.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (song != null && YouTubeMusicService.isYouTubeSong(song)) ...[
            _SquareCircleIconButton(
              icon: Icons.radio_rounded,
              tooltip: strings.startRadio,
              onPressed: () => _startRadioFromSong(context, playerSvc, song),
            ),
            const SizedBox(width: 8),
          ],
          if (song != null) ...[
            _SquareCircleIconButton(
              icon: Icons.playlist_add_rounded,
              tooltip: strings.addToPlaylist,
              onPressed: () =>
                  _showAddToPlaylistBottomSheet(context, ref, song),
            ),
            const SizedBox(width: 8),
          ],
          _SquareCircleIconButton(
            icon: Icons.directions_car_rounded,
            tooltip: strings.drivingMode,
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _isDrivingMode = true);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyPlayerState(
    BuildContext context, {
    required bool isCompact,
    required bool isDark,
    required Color accentColor,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: isCompact ? 96 : 136,
              height: isCompact ? 96 : 136,
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF16161B)
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Icon(
                Icons.music_note_rounded,
                size: isCompact ? 42 : 56,
                color: accentColor,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Nothing Playing',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Pick a track from Home or Library to start listening.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.tonalIcon(
              onPressed: () => _handleDismiss(context),
              icon: const Icon(Icons.library_music_rounded, size: 18),
              label: const Text('Browse Music'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportBar(
    BuildContext context, {
    required bool isPlaying,
    required ShuffleMode shuffleMode,
    required RepeatMode repeatMode,
    required AudioPlayerService playerSvc,
    required Color accentColor,
    required bool isCompact,
    required bool isDark,
  }) {
    final theme = Theme.of(context);
    final inactiveColor = theme.colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.shuffle_rounded),
            iconSize: 22,
            color: shuffleMode == ShuffleMode.on ? accentColor : inactiveColor,
            tooltip: 'Shuffle',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              HapticFeedback.selectionClick();
              playerSvc.toggleShuffle();
            },
          ),
          IconButton(
            icon: const Icon(Icons.skip_previous_rounded),
            iconSize: isCompact ? 32 : 36,
            color: theme.colorScheme.onSurface,
            tooltip: 'Previous song',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              HapticFeedback.lightImpact();
              playerSvc.previous();
            },
          ),
          AnimatedPlayPauseButton(
            isPlaying: isPlaying,
            size: isCompact ? 32 : 36,
            iconSize: isCompact ? 30 : 34,
            showBackground: true,
            backgroundColor: isDark ? Colors.white : accentColor,
            iconColor: isDark ? Colors.black : theme.colorScheme.onPrimary,
            tooltip: isPlaying ? 'Pause' : 'Play',
            onPressed: () {
              HapticFeedback.lightImpact();
              isPlaying ? playerSvc.pause() : playerSvc.play();
            },
          ),
          IconButton(
            icon: const Icon(Icons.skip_next_rounded),
            iconSize: isCompact ? 32 : 36,
            color: theme.colorScheme.onSurface,
            tooltip: 'Next song',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              HapticFeedback.lightImpact();
              playerSvc.next();
            },
          ),
          IconButton(
            icon: Icon(
              repeatMode == RepeatMode.one
                  ? Icons.repeat_one_rounded
                  : Icons.repeat_rounded,
            ),
            iconSize: 22,
            color: repeatMode != RepeatMode.off ? accentColor : inactiveColor,
            tooltip: 'Repeat',
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () {
              HapticFeedback.selectionClick();
              final nextMode = switch (repeatMode) {
                RepeatMode.off => RepeatMode.all,
                RepeatMode.all => RepeatMode.one,
                RepeatMode.one => RepeatMode.off,
              };
              playerSvc.setRepeatMode(nextMode);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionStrip(
    BuildContext context, {
    required Song song,
    required AppStrings strings,
    required AudioPlayerService playerSvc,
    required bool isCompact,
    required bool isDark,
    required Color accentColor,
  }) {
    return SizedBox(
      height: isCompact ? 42 : 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          _QuickActionPill(
            icon: Icons.lyrics_outlined,
            label: strings.lyrics,
            onTap: () => _pushRoute(context, AppRoutes.lyrics),
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.queue_music_rounded,
            label: strings.upNext,
            onTap: () => _pushRoute(context, AppRoutes.queue),
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.equalizer_rounded,
            label: 'Equalizer',
            onTap: () => _pushRoute(context, AppRoutes.equalizer),
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.speed_rounded,
            label: strings.speedAndPitch,
            onTap: () => _showSpeedAndPitchSheet(context, ref),
          ),
          const SizedBox(width: 8),
          Consumer(
            builder: (context, ref, _) {
              final remaining = ref.watch(sleepTimerRemainingProvider).value;
              final hasTimer = remaining != null && remaining > Duration.zero;
              final label = hasTimer
                  ? '${remaining.inMinutes}:${remaining.inSeconds.remainder(60).toString().padLeft(2, '0')}'
                  : strings.sleepTimer;
              return _QuickActionPill(
                icon: Icons.timer_outlined,
                label: label,
                isActive: hasTimer,
                accentColor: accentColor,
                onTap: () => _showSleepTimerSheet(context, ref),
              );
            },
          ),
          const SizedBox(width: 8),
          _QuickActionPill(
            icon: Icons.directions_car_rounded,
            label: strings.drivingMode,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _isDrivingMode = true);
            },
          ),
          const SizedBox(width: 8),
          Consumer(
            builder: (context, ref, _) {
              final isFavorite =
                  ref.watch(isSongFavoriteProvider(song.id)).value ?? false;
              return _QuickActionPill(
                icon: isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                label: strings.favorites,
                isActive: isFavorite,
                accentColor: Colors.redAccent,
                onTap: () => _toggleFavorite(song),
              );
            },
          ),
          if (YouTubeMusicService.isYouTubeSong(song)) ...[
            const SizedBox(width: 8),
            _QuickActionPill(
              icon: Icons.auto_awesome_rounded,
              label: strings.relatedTracks,
              onTap: () => _showRelatedTracksSheet(context, playerSvc, song),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _toggleFavorite(Song song) async {
    HapticFeedback.lightImpact();
    await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
    ref.invalidate(isSongFavoriteProvider(song.id));
    ref.invalidate(favoriteSongsProvider);
  }

  Widget _buildDrivingMode(
    BuildContext context,
    Song? song,
    bool isPlaying,
    AudioPlayerService playerSvc,
    Color accentColor,
    AppStrings strings,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return SafeArea(
      child: GestureDetector(
        onHorizontalDragEnd: (details) {
          final velocity = details.primaryVelocity;
          if (velocity == null) return;
          if (velocity < -250) {
            playerSvc.next();
          } else if (velocity > 250) {
            playerSvc.previous();
          }
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isCompact = constraints.maxHeight < 620;
            return Container(
              color: isDark ? Colors.black : theme.scaffoldBackgroundColor,
              padding: EdgeInsets.all(isCompact ? 16 : 24),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isDark
                                    ? const Color(0xFF1A1A22)
                                    : theme.colorScheme.surfaceContainerHighest,
                              ),
                              child: Icon(
                                Icons.directions_car_rounded,
                                color: accentColor,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                strings.drivingMode,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonalIcon(
                        onPressed: () =>
                            setState(() => _isDrivingMode = false),
                        icon: const Icon(Icons.close_rounded),
                        label: const Text('Exit'),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    song?.title ?? 'No Song Selected',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 10),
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
                  PlayerProgressBar(accentColor: accentColor),
                  SizedBox(height: isCompact ? 12 : 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      IconButton.filledTonal(
                        iconSize: isCompact ? 38 : 48,
                        padding: EdgeInsets.all(isCompact ? 14 : 20),
                        icon: const Icon(Icons.skip_previous_rounded),
                        tooltip: 'Previous song',
                        onPressed: () => playerSvc.previous(),
                      ),
                      AnimatedPlayPauseButton(
                        isPlaying: isPlaying,
                        size: isCompact ? 42 : 52,
                        iconSize: isCompact ? 40 : 50,
                        showBackground: true,
                        backgroundColor: isDark ? Colors.white : accentColor,
                        iconColor:
                            isDark ? Colors.black : theme.colorScheme.onPrimary,
                        onPressed: () =>
                            isPlaying ? playerSvc.pause() : playerSvc.play(),
                      ),
                      IconButton.filledTonal(
                        iconSize: isCompact ? 38 : 48,
                        padding: EdgeInsets.all(isCompact ? 14 : 20),
                        icon: const Icon(Icons.skip_next_rounded),
                        tooltip: 'Next song',
                        onPressed: () => playerSvc.next(),
                      ),
                    ],
                  ),
                  const Spacer(),
                ],
              ),
            );
          },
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
      if (song.sampleRate > 0)
        '${(song.sampleRate / 1000).toStringAsFixed(1)} kHz',
      if (song.bitrate > 0) '${song.bitrate} kbps',
    ];
    return parts.join(' · ');
  }

  Widget _buildQualityBadge(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
    Color accentColor,
  ) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: () => _showQualitySheet(context, playerSvc, song),
      child: GlassContainer(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        borderRadius: BorderRadius.circular(999),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.high_quality_rounded,
              size: 13,
              color: accentColor,
            ),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                _formatQualityBadge(song),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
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
      const SnackBar(
        content: Text('Building radio queue from similar tracks...'),
      ),
    );
    try {
      final related = await YouTubeBackend.instance.getRelatedTracks(videoId);
      for (final track in related) {
        await playerSvc.addToQueue(track);
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Added ${related.length} radio tracks to queue'),
          ),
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

  void _showRelatedTracksSheet(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
  ) {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Consumer(
        builder: (ctx, ref, _) {
          final relatedAsync = ref.watch(ytmRelatedTracksProvider(videoId));
          final strings = ref.watch(appStringsProvider);

          return DraggableScrollableSheet(
            initialChildSize: 0.65,
            minChildSize: 0.4,
            maxChildSize: 0.9,
            expand: false,
            builder: (_, scrollController) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${strings.relatedTracks} · ${song.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                        ),
                      ),
                      if (relatedAsync.asData?.value.isNotEmpty ?? false)
                        TextButton.icon(
                          onPressed: () async {
                            for (final t in relatedAsync.asData!.value) {
                              await playerSvc.addToQueue(t);
                            }
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          icon:
                              const Icon(Icons.playlist_add_rounded, size: 18),
                          label: Text(strings.addToQueue),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: relatedAsync.when(
                    loading: () =>
                        const Center(child: CircularProgressIndicator()),
                    error: (e, _) => Center(child: Text('Error: $e')),
                    data: (tracks) {
                      if (tracks.isEmpty) {
                        return const Center(
                          child: Text('No related tracks found.'),
                        );
                      }
                      return ListView.builder(
                        controller: scrollController,
                        itemCount: tracks.length,
                        itemBuilder: (_, idx) {
                          final track = tracks[idx];
                          return ListTile(
                            leading: ArtworkImage(
                              artworkPath: track.artworkPath,
                              size: 48,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.add_to_queue_rounded),
                              tooltip: strings.addToQueue,
                              onPressed: () {
                                playerSvc.addToQueue(track);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Queued "${track.title}"'),
                                  ),
                                );
                              },
                            ),
                            onTap: () async {
                              await playerSvc.setQueue(
                                tracks,
                                startIndex: idx,
                              );
                              await playerSvc.play();
                              if (ctx.mounted) Navigator.pop(ctx);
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
      ),
    );
  }

  void _showQualitySheet(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
  ) {
    final isYtm = YouTubeMusicService.isYouTubeSong(song);
    showModalBottomSheet<void>(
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
                    style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                  const SizedBox(height: 12),
                  Text('Format: ${song.format}'),
                  if (song.bitrate > 0) Text('Bitrate: ${song.bitrate} kbps'),
                  if (song.sampleRate > 0)
                    Text('Sample Rate: ${song.sampleRate} Hz'),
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
                        ButtonSegment(
                          value: StreamQuality.low,
                          label: Text('Low'),
                        ),
                        ButtonSegment(
                          value: StreamQuality.medium,
                          label: Text('Medium'),
                        ),
                        ButtonSegment(
                          value: StreamQuality.high,
                          label: Text('High'),
                        ),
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
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) {
        return Consumer(
          builder: (ctx, ref, _) {
            final speed = ref.watch(playbackSpeedProvider).asData?.value ?? 1.0;
            final pitch = ref.watch(playbackPitchProvider).asData?.value ?? 1.0;

            Future<void> applyPreset(
              double targetSpeed,
              double targetPitch,
            ) async {
              await playerSvc.setSpeed(targetSpeed);
              await playerSvc.setPitch(targetPitch);
            }

            return SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            ref.watch(appStringsProvider).speedAndPitch,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                        ),
                        const SizedBox(width: 8),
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
                        const Text(
                          'Speed',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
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
                        const Text(
                          'Pitch',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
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
    showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Set Sleep Timer',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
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
                        SleepTimerService.instance
                            .setTimer(Duration(minutes: mins));
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content:
                                Text('Sleep timer set for $mins minutes'),
                          ),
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
                      const SnackBar(
                        content: Text(
                          'Playback will stop after current song finishes',
                        ),
                      ),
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
          ),
        );
      },
    );
  }

  void _showAddToPlaylistBottomSheet(
    BuildContext context,
    WidgetRef ref,
    Song song,
  ) {
    showModalBottomSheet<void>(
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
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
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
                              await ref
                                  .read(playlistRepositoryProvider)
                                  .addSongToPlaylist(playlist.id, song.id);
                              ref.invalidate(
                                playlistWithSongsProvider(playlist.id),
                              );
                              if (context.mounted) {
                                Navigator.of(context).pop();
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Added to ${playlist.name}'),
                                  ),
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
              loading: () => const SizedBox(
                height: 200,
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (e, st) => SizedBox(
                height: 200,
                child: Center(child: Text('Error: $e')),
              ),
            );
          },
        );
      },
    );
  }
}

class _SquareCircleIconButton extends StatelessWidget {
  const _SquareCircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: isDark
              ? const Color(0xFF1A1A22)
              : theme.colorScheme.surfaceContainerHighest,
          shape: CircleBorder(
            side: BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                icon,
                size: 21,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickActionPill extends StatelessWidget {
  const _QuickActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isActive = false,
    this.accentColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool isActive;
  final Color? accentColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeTint = accentColor ?? theme.colorScheme.primary;

    final bgColor = isActive
        ? activeTint.withValues(alpha: isDark ? 0.22 : 0.14)
        : (isDark
            ? const Color(0xFF1A1A22)
            : theme.colorScheme.surfaceContainerHighest);
    final borderColor = isActive
        ? activeTint.withValues(alpha: 0.55)
        : (isDark
            ? Colors.white.withValues(alpha: 0.08)
            : theme.colorScheme.outlineVariant.withValues(alpha: 0.45));
    final fgColor = isActive ? activeTint : theme.colorScheme.onSurface;

    return Material(
      color: bgColor,
      shape: StadiumBorder(
        side: BorderSide(color: borderColor, width: 0.9),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: fgColor),
              const SizedBox(width: 7),
              Text(
                label,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: fgColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Isolated widget for rendering playback scrubber and timestamps.
/// Only this widget listens to 5Hz position ticks, keeping the rest of PlayerScreen static.
class PlayerProgressBar extends ConsumerWidget {
  const PlayerProgressBar({super.key, this.accentColor});

  final Color? accentColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progressAsync = ref.watch(playbackProgressProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeTrackColor =
        accentColor ?? (isDark ? Colors.white : theme.colorScheme.primary);

    final position = progressAsync.asData?.value.position ?? Duration.zero;
    final duration = progressAsync.asData?.value.duration ?? Duration.zero;

    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 0;
    final posMs = position.inMilliseconds.clamp(0, maxMs).toDouble();
    final durMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: activeTrackColor,
              inactiveTrackColor:
                  theme.colorScheme.onSurface.withValues(alpha: 0.14),
              thumbColor: activeTrackColor,
              overlayColor: activeTrackColor.withValues(alpha: 0.16),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 15),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: posMs.clamp(0.0, durMs),
              max: durMs,
              onChanged: (v) =>
                  playerSvc.seek(Duration(milliseconds: v.round())),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatDuration(position),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  _formatDuration(duration),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$mm:$ss';
    }
    return '$mm:$ss';
  }
}
