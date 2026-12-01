// ignore_for_file: deprecated_member_use
import 'dart:io';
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
import '../../widgets/animated_play_pause_button.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/error_state_view.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');
  static const Color _defaultWarmBackdrop = Color(0xFF2B241E);

  static String? _upgradeArtworkUrl(String? path) {
    if (path == null) return null;
    final trimmed = path.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains('googleusercontent.com') ||
        trimmed.contains('ggpht.com')) {
      return trimmed.replaceFirst(
        RegExp(r'=w\d+-h\d+[^&\s]*'),
        '=w1200-h1200-l90-rj',
      );
    }
    return trimmed;
  }

  bool _isDrivingMode = false;
  String? _lastArtworkPath;
  Color? _dynamicAccent;
  Color _dominantBackdropColor = _defaultWarmBackdrop;

  Future<void> _updateDynamicAccent(
    String? artworkPath,
    Brightness brightness,
  ) async {
    if (artworkPath == _lastArtworkPath) return;
    _lastArtworkPath = artworkPath;
    if (artworkPath == null || artworkPath.isEmpty) {
      if (mounted &&
          (_dynamicAccent != null ||
              _dominantBackdropColor != _defaultWarmBackdrop)) {
        setState(() {
          _dynamicAccent = null;
          _dominantBackdropColor = _defaultWarmBackdrop;
        });
      }
      return;
    }

    final isNetwork =
        artworkPath.startsWith('http://') || artworkPath.startsWith('https://');
    if (isNetwork && _isTestEnv) {
      return;
    }
    if (!isNetwork && !File(artworkPath).existsSync()) {
      if (mounted &&
          (_dynamicAccent != null ||
              _dominantBackdropColor != _defaultWarmBackdrop)) {
        setState(() {
          _dynamicAccent = null;
          _dominantBackdropColor = _defaultWarmBackdrop;
        });
      }
      return;
    }

    try {
      final ImageProvider provider = isNetwork
          ? NetworkImage(artworkPath)
          : FileImage(File(artworkPath));
      final scheme = await ColorScheme.fromImageProvider(
        provider: provider,
        brightness: Brightness.dark,
      );
      if (mounted && _lastArtworkPath == artworkPath) {
        setState(() {
          _dynamicAccent = scheme.primary;
          _dominantBackdropColor = Color.lerp(
                scheme.primaryContainer,
                scheme.surface,
                0.35,
              ) ??
              _defaultWarmBackdrop;
        });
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

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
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

            if (song == null) {
              return Container(
                color: isDark ? Colors.black : theme.scaffoldBackgroundColor,
                child: SafeArea(
                  child: Column(
                    children: [
                      _buildImmersiveTopHeader(
                        context,
                        song: null,
                        strings: strings,
                        playerSvc: playerSvc,
                        accentColor: accentColor,
                      ),
                      Expanded(
                        child: _buildEmptyPlayerState(
                          context,
                          isDark: isDark,
                          accentColor: accentColor,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            final heroArtworkPath = _upgradeArtworkUrl(song.artworkPath);
            final hasArtwork = heroArtworkPath != null;
            final backdropTop = Color.lerp(
                  _dominantBackdropColor,
                  const Color(0xFF1A1613),
                  0.45,
                ) ??
                const Color(0xFF241E19);
            final backdropBottom = Color.lerp(
                  _dominantBackdropColor,
                  Colors.black,
                  0.72,
                ) ??
                const Color(0xFF100E0C);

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
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final screenHeight = constraints.maxHeight;
                  final isCompact = screenHeight < 650;
                  final heroHeight = screenHeight * (isCompact ? 0.46 : 0.60);

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      // Atmospheric base tinted from dominant artwork colors
                      Positioned.fill(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 500),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [backdropTop, backdropBottom],
                            ),
                          ),
                        ),
                      ),

                      // Blurred full-bleed atmospheric artwork backdrop
                      if (hasArtwork && !_isTestEnv)
                        Positioned.fill(
                          child: ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: 48,
                              sigmaY: 48,
                            ),
                            child: ArtworkImage(
                              artworkPath: heroArtworkPath,
                              width: double.infinity,
                              height: double.infinity,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),

                      // Subtle dark scrim to keep frosted controls crisp
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.55, 1.0],
                              colors: [
                                Colors.black.withValues(alpha: 0.12),
                                Colors.black.withValues(alpha: 0.44),
                                Colors.black.withValues(alpha: 0.54),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Full-bleed Hero Artwork on upper half, smoothly feathered downward
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: heroHeight,
                        child: ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (bounds) {
                            return LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: const [0.0, 0.70, 0.90, 1.0],
                              colors: [
                                Colors.white,
                                Colors.white,
                                Colors.white.withValues(alpha: 0.25),
                                Colors.transparent,
                              ],
                            ).createShader(bounds);
                          },
                          child: Hero(
                            tag: 'artwork-${song.id}',
                            child: ArtworkImage(
                              artworkPath: heroArtworkPath,
                              width: double.infinity,
                              height: heroHeight,
                              fit: BoxFit.cover,
                              iconSize: isCompact ? 72 : 96,
                            ),
                          ),
                        ),
                      ),

                      // Top legibility gradient over status bar & header controls
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: isCompact ? 88 : 116,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.36),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),

                      // Foreground controls layout
                      SafeArea(
                        child: Column(
                          children: [
                            _buildImmersiveTopHeader(
                              context,
                              song: song,
                              strings: strings,
                              playerSvc: playerSvc,
                              accentColor: accentColor,
                            ),
                            const Spacer(),
                            _buildTrackInfoPill(
                              context,
                              song: song,
                              strings: strings,
                              playerSvc: playerSvc,
                              accentColor: accentColor,
                              isCompact: isCompact,
                            ),
                            SizedBox(height: isCompact ? 8 : 14),
                            const PlayerProgressBar(
                              immersiveLight: true,
                              accentColor: Colors.white,
                            ),
                            SizedBox(height: isCompact ? 4 : 10),
                            _buildImmersiveTransportBar(
                              context,
                              isPlaying: isPlaying,
                              shuffleMode: shuffleMode,
                              repeatMode: repeatMode,
                              playerSvc: playerSvc,
                              isCompact: isCompact,
                            ),
                            SizedBox(height: isCompact ? 10 : 18),
                            _buildBottomModePillBar(
                              context,
                              song: song,
                              strings: strings,
                              playerSvc: playerSvc,
                              accentColor: accentColor,
                              isCompact: isCompact,
                            ),
                            SizedBox(height: isCompact ? 10 : 16),
                          ],
                        ),
                      ),
                    ],
                  );
                },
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
      ),
    );
  }

  Widget _buildImmersiveTopHeader(
    BuildContext context, {
    required Song? song,
    required AppStrings strings,
    required AudioPlayerService playerSvc,
    required Color accentColor,
  }) {
    final headerLabel = (song != null && song.album.trim().isNotEmpty)
        ? song.album.trim()
        : strings.nowPlaying;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Row(
        children: [
          _ImmersiveCircleButton(
            icon: Icons.keyboard_arrow_down_rounded,
            tooltip: strings.close,
            fillColor: Colors.black.withValues(alpha: 0.24),
            borderColor: Colors.white.withValues(alpha: 0.22),
            onPressed: () => _handleDismiss(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              headerLabel,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    shadows: const [
                      Shadow(
                        blurRadius: 8,
                        color: Colors.black54,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
            ),
          ),
          const SizedBox(width: 12),
          _ImmersiveCircleButton(
            icon: Icons.smart_display_outlined,
            tooltip: 'More options',
            fillColor: Colors.black.withValues(alpha: 0.24),
            borderColor: Colors.white.withValues(alpha: 0.22),
            onPressed: song == null
                ? () {}
                : () => _showTrackMoreSheet(
                      context,
                      song,
                      strings,
                      playerSvc,
                      accentColor,
                    ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackInfoPill(
    BuildContext context, {
    required Song song,
    required AppStrings strings,
    required AudioPlayerService playerSvc,
    required Color accentColor,
    required bool isCompact,
  }) {
    final theme = Theme.of(context);
    final isYtm = YouTubeMusicService.isYouTubeSong(song);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: _ImmersiveFrostedSurface(
        borderRadius: BorderRadius.circular(28),
        enableBlur: !_isTestEnv,
        padding: EdgeInsets.fromLTRB(
          18,
          isCompact ? 9 : 12,
          10,
          isCompact ? 9 : 12,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontSize: isCompact ? 16 : 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: Colors.white.withValues(alpha: 0.74),
                      fontSize: isCompact ? 12.5 : 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _ImmersiveCircleButton(
              icon: Icons.sensors_rounded,
              tooltip: strings.startRadio,
              size: isCompact ? 38 : 42,
              iconSize: isCompact ? 18 : 20,
              fillColor: Colors.white.withValues(alpha: 0.08),
              borderColor: Colors.white.withValues(alpha: 0.14),
              onPressed: () {
                HapticFeedback.selectionClick();
                if (isYtm) {
                  _startRadioFromSong(context, playerSvc, song);
                } else {
                  _showTrackMoreSheet(
                    context,
                    song,
                    strings,
                    playerSvc,
                    accentColor,
                  );
                }
              },
            ),
            const SizedBox(width: 8),
            Consumer(
              builder: (context, ref, _) {
                final isFavorite =
                    ref.watch(isSongFavoriteProvider(song.id)).value ?? false;
                return _ImmersiveCircleButton(
                  icon: isFavorite ? Icons.check_rounded : Icons.add_rounded,
                  tooltip: strings.favorites,
                  size: isCompact ? 38 : 42,
                  iconSize: isCompact ? 20 : 22,
                  iconColor:
                      isFavorite ? const Color(0xFF22C55E) : Colors.white,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                  borderColor: Colors.white.withValues(alpha: 0.14),
                  onPressed: () => _toggleFavorite(song),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImmersiveTransportBar(
    BuildContext context, {
    required bool isPlaying,
    required ShuffleMode shuffleMode,
    required RepeatMode repeatMode,
    required AudioPlayerService playerSvc,
    required bool isCompact,
  }) {
    final shuffleActive = shuffleMode == ShuffleMode.on;
    final repeatActive = repeatMode != RepeatMode.off;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _TransportAccessoryButton(
            icon: Icons.shuffle_rounded,
            tooltip: 'Shuffle',
            isActive: shuffleActive,
            onPressed: () {
              HapticFeedback.selectionClick();
              playerSvc.toggleShuffle();
            },
          ),
          _ImmersiveCircleButton(
            icon: Icons.skip_previous_rounded,
            tooltip: 'Previous song',
            size: isCompact ? 50 : 60,
            iconSize: isCompact ? 28 : 34,
            fillColor: Colors.white.withValues(alpha: 0.14),
            borderColor: Colors.white.withValues(alpha: 0.08),
            onPressed: () {
              HapticFeedback.lightImpact();
              playerSvc.previous();
            },
          ),
          Container(
            width: isCompact ? 62 : 76,
            height: isCompact ? 62 : 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.16),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 1,
              ),
            ),
            child: AnimatedPlayPauseButton(
              isPlaying: isPlaying,
              size: isCompact ? 32 : 38,
              iconSize: isCompact ? 34 : 40,
              showBackground: false,
              iconColor: Colors.white,
              tooltip: isPlaying ? 'Pause' : 'Play',
              onPressed: () {
                HapticFeedback.lightImpact();
                isPlaying ? playerSvc.pause() : playerSvc.play();
              },
            ),
          ),
          _ImmersiveCircleButton(
            icon: Icons.skip_next_rounded,
            tooltip: 'Next song',
            size: isCompact ? 50 : 60,
            iconSize: isCompact ? 28 : 34,
            fillColor: Colors.white.withValues(alpha: 0.14),
            borderColor: Colors.white.withValues(alpha: 0.08),
            onPressed: () {
              HapticFeedback.lightImpact();
              playerSvc.next();
            },
          ),
          _TransportAccessoryButton(
            icon: repeatMode == RepeatMode.one
                ? Icons.repeat_one_rounded
                : Icons.repeat_rounded,
            tooltip: 'Repeat',
            isActive: repeatActive,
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

  Widget _buildBottomModePillBar(
    BuildContext context, {
    required Song song,
    required AppStrings strings,
    required AudioPlayerService playerSvc,
    required Color accentColor,
    required bool isCompact,
  }) {
    final pillHeight = isCompact ? 46.0 : 52.0;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 24 : 36),
      child: _ImmersiveFrostedSurface(
        borderRadius: BorderRadius.circular(28),
        enableBlur: !_isTestEnv,
        padding: const EdgeInsets.all(4),
        child: SizedBox(
          height: pillHeight - 8,
          child: Row(
            children: [
              // Tab 1: Active Now Playing View
              Expanded(
                child: _BottomModeTab(
                  tooltip: strings.nowPlaying,
                  isActive: true,
                  onTap: () => HapticFeedback.selectionClick(),
                  child: const Icon(
                    Icons.album_rounded,
                    size: 20,
                    color: Colors.white,
                  ),
                ),
              ),
              // Tab 2: Lyrics (Aa)
              Expanded(
                child: _BottomModeTab(
                  tooltip: strings.lyrics,
                  onTap: () => _pushRoute(context, AppRoutes.lyrics),
                  child: Text(
                    'Aa',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.78),
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              ),
              // Tab 3: Queue
              Expanded(
                child: _BottomModeTab(
                  tooltip: strings.upNext,
                  onTap: () => _pushRoute(context, AppRoutes.queue),
                  child: Icon(
                    Icons.playlist_play_rounded,
                    size: 22,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ),
              // Tab 4: Audio Controls (EQ, Speed/Pitch, Sleep Timer, Driving)
              Expanded(
                child: _BottomModeTab(
                  tooltip: 'Audio Controls',
                  onTap: () => _showAudioControlsSheet(
                    context,
                    ref,
                    song,
                    strings,
                    accentColor,
                  ),
                  child: Icon(
                    Icons.tune_rounded,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ),
              // Tab 5: Song Info & More
              Expanded(
                child: _BottomModeTab(
                  tooltip: 'Info & More',
                  onTap: () => _showTrackMoreSheet(
                    context,
                    song,
                    strings,
                    playerSvc,
                    accentColor,
                  ),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAudioControlsSheet(
    BuildContext context,
    WidgetRef ref,
    Song song,
    AppStrings strings,
    Color accentColor,
  ) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Text(
                  'Audio Controls',
                  style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
              ListTile(
                leading: Icon(Icons.equalizer_rounded, color: accentColor),
                title: const Text('Equalizer'),
                subtitle: const Text('5-band EQ & Bass Boost'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(ctx);
                  _pushRoute(context, AppRoutes.equalizer);
                },
              ),
              ListTile(
                leading: const Icon(Icons.speed_rounded),
                title: Text(strings.speedAndPitch),
                subtitle: const Text('Normal, Slowed, Nightcore'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(ctx);
                  _showSpeedAndPitchSheet(context, ref);
                },
              ),
              Consumer(
                builder: (ctx, ref, _) {
                  final remaining = ref.watch(sleepTimerRemainingProvider).value;
                  final hasTimer = remaining != null && remaining > Duration.zero;
                  return ListTile(
                    leading: Icon(
                      Icons.timer_outlined,
                      color: hasTimer ? accentColor : null,
                    ),
                    title: Text(strings.sleepTimer),
                    subtitle: Text(
                      hasTimer
                          ? '${remaining.inMinutes}:${remaining.inSeconds.remainder(60).toString().padLeft(2, '0')} remaining'
                          : 'Auto-pause with fade out',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () {
                      Navigator.pop(ctx);
                      _showSleepTimerSheet(context, ref);
                    },
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.directions_car_rounded),
                title: Text(strings.drivingMode),
                subtitle: const Text('Large simplified touch controls'),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _isDrivingMode = true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showTrackMoreSheet(
    BuildContext context,
    Song song,
    AppStrings strings,
    AudioPlayerService playerSvc,
    Color accentColor,
  ) {
    HapticFeedback.selectionClick();
    final isYtm = YouTubeMusicService.isYouTubeSong(song);

    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: ArtworkImage(
                  artworkPath: song.artworkPath,
                  size: 48,
                  borderRadius: BorderRadius.circular(10),
                ),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  '${song.artist} · ${_formatQualityBadge(song)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Divider(height: 12),
              ListTile(
                leading: Icon(Icons.high_quality_rounded, color: accentColor),
                title: Text(strings.audioQuality),
                subtitle: Text(_formatQualityBadge(song)),
                onTap: () {
                  Navigator.pop(ctx);
                  _showQualitySheet(context, playerSvc, song);
                },
              ),
              ListTile(
                leading: const Icon(Icons.playlist_add_rounded),
                title: Text(strings.addToPlaylist),
                onTap: () {
                  Navigator.pop(ctx);
                  _showAddToPlaylistBottomSheet(context, ref, song);
                },
              ),
              if (isYtm) ...[
                ListTile(
                  leading: const Icon(Icons.radio_rounded),
                  title: Text(strings.startRadio),
                  onTap: () {
                    Navigator.pop(ctx);
                    _startRadioFromSong(context, playerSvc, song);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.auto_awesome_rounded),
                  title: Text(strings.relatedTracks),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showRelatedTracksSheet(context, playerSvc, song);
                  },
                ),
              ],
              ListTile(
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Song Details'),
                onTap: () {
                  Navigator.pop(ctx);
                  _pushRoute(
                    context,
                    '${AppRoutes.songDetails}?songId=${Uri.encodeComponent(song.id)}',
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.directions_car_rounded),
                title: Text(strings.drivingMode),
                onTap: () {
                  Navigator.pop(ctx);
                  setState(() => _isDrivingMode = true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyPlayerState(
    BuildContext context, {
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
              width: 136,
              height: 136,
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
                size: 56,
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
                            content: Text('Sleep timer set for $mins minutes'),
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

class _ImmersiveFrostedSurface extends StatelessWidget {
  const _ImmersiveFrostedSurface({
    required this.child,
    required this.borderRadius,
    this.padding = EdgeInsets.zero,
    this.enableBlur = true,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    final surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.11),
        borderRadius: borderRadius,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 1,
        ),
      ),
      child: child,
    );

    if (!enableBlur) {
      return ClipRRect(borderRadius: borderRadius, child: surface);
    }

    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: surface,
      ),
    );
  }
}

class _ImmersiveCircleButton extends StatelessWidget {
  const _ImmersiveCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
    this.iconSize = 21,
    this.iconColor = Colors.white,
    this.fillColor,
    this.borderColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final double size;
  final double iconSize;
  final Color iconColor;
  final Color? fillColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: fillColor ?? Colors.white.withValues(alpha: 0.14),
          shape: CircleBorder(
            side: BorderSide(
              color: borderColor ?? Colors.white.withValues(alpha: 0.18),
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: size,
              height: size,
              child: Icon(icon, size: iconSize, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransportAccessoryButton extends StatelessWidget {
  const _TransportAccessoryButton({
    required this.icon,
    required this.tooltip,
    required this.isActive,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool isActive;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          IconButton(
            icon: Icon(icon),
            iconSize: 22,
            color: isActive
                ? Colors.white
                : Colors.white.withValues(alpha: 0.65),
            tooltip: tooltip,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: onPressed,
          ),
          if (isActive)
            Positioned(
              bottom: 6,
              child: Container(
                width: 4,
                height: 4,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BottomModeTab extends StatelessWidget {
  const _BottomModeTab({
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.isActive = false,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: isActive
            ? Colors.white.withValues(alpha: 0.18)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onTap,
          child: Center(child: child),
        ),
      ),
    );
  }
}

/// Isolated widget for rendering playback scrubber and timestamps.
/// Only this widget listens to 5Hz position ticks, keeping the rest of PlayerScreen static.
class PlayerProgressBar extends ConsumerWidget {
  const PlayerProgressBar({
    super.key,
    this.accentColor,
    this.immersiveLight = false,
  });

  final Color? accentColor;
  final bool immersiveLight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progressAsync = ref.watch(playbackProgressProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeTrackColor = immersiveLight
        ? Colors.white
        : (accentColor ?? (isDark ? Colors.white : theme.colorScheme.primary));
    final inactiveTrackColor = immersiveLight
        ? Colors.white.withValues(alpha: 0.24)
        : theme.colorScheme.onSurface.withValues(alpha: 0.14);
    final timestampColor = immersiveLight
        ? Colors.white.withValues(alpha: 0.74)
        : theme.colorScheme.onSurfaceVariant;

    final position = progressAsync.asData?.value.position ?? Duration.zero;
    final duration = progressAsync.asData?.value.duration ?? Duration.zero;

    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 0;
    final posMs = position.inMilliseconds.clamp(0, maxMs).toDouble();
    final durMs =
        duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: immersiveLight ? 3.5 : 4,
              activeTrackColor: activeTrackColor,
              inactiveTrackColor: inactiveTrackColor,
              thumbColor: activeTrackColor,
              overlayColor: activeTrackColor.withValues(alpha: 0.16),
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: immersiveLight ? 7.0 : 6.5,
              ),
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
                    color: timestampColor,
                  ),
                ),
                Text(
                  _formatDuration(duration),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    color: timestampColor,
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
    final mm = d.inMinutes.remainder(60).toString();
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${mm.padLeft(2, '0')}:$ss';
    }
    return '$mm:$ss';
  }
}
