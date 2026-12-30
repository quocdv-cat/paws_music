import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/animation/app_motion.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/audio_player_service.dart';
import '../../core/services/audio/notification_artwork_resolver.dart';
import '../../core/services/youtube/sponsorblock_service.dart';
import '../../core/services/youtube/youtube_backend.dart';
import '../../core/services/youtube/youtube_music_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/dynamic_artwork_palette.dart';
import '../../models/song.dart';
import '../../providers/database_provider.dart';
import '../../providers/download_progress_provider.dart';
import '../../providers/jam_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../repositories/settings_repository.dart';
import '../../widgets/animated_artwork_canvas.dart';
import '../../widgets/animated_play_pause_button.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/download_progress_pill.dart';
import '../../widgets/error_state_view.dart';
import '../../widgets/glass_container.dart';
import '../../widgets/jam_session_sheet.dart';
import 'tabs/player_credits_tab.dart';
import 'tabs/player_effects_tab.dart';
import 'tabs/player_lyrics_tab.dart';
import 'tabs/player_queue_tab.dart';
import 'widgets/music_video_overlay.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({
    super.key,
    this.videoStreamResolver,
    this.videoControllerFactory,
    this.videoSurfaceBuilder,
    this.onEnterPip,
    this.pipSupportedOverride,
  });

  @visibleForTesting
  static bool forceRenderBackdropInTest = false;

  @visibleForTesting
  static double resolveBackdropBlurSigma(
    double backgroundBlurIntensity, {
    required bool reduceMotion,
  }) {
    return AppMotion.resolveBackgroundBlur(
      backgroundBlurIntensity,
      baseBlur: 18.0,
      reduceMotion: reduceMotion,
    ).clamp(0.0, 27.0);
  }

  final VideoStreamResolver? videoStreamResolver;
  final VideoControllerFactory? videoControllerFactory;
  final VideoSurfaceBuilder? videoSurfaceBuilder;
  final EnterPipCallback? onEnterPip;
  final bool? pipSupportedOverride;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');
  static const Color _defaultWarmBackdrop =
      DynamicArtworkPalette.defaultWarmBackdrop;

  static String _friendlyError(Object error, bool isVi) {
    if (error is SocketException) {
      return isVi
          ? 'Không có kết nối mạng. Vui lòng kiểm tra và thử lại.'
          : 'No internet connection. Please check your network and try again.';
    }
    if (error is TimeoutException) {
      return isVi
          ? 'Yêu cầu quá thời gian chờ. Vui lòng thử lại.'
          : 'Request timed out. Please try again.';
    }
    return isVi
        ? 'Đã xảy ra lỗi. Vui lòng thử lại.'
        : 'Something went wrong. Please try again.';
  }

  static String _sanitizePlaybackError(String raw, bool isVi) {
    final firstLine = raw.split('\n').first.trim();
    if (firstLine.isEmpty ||
        firstLine.contains('Exception:') ||
        firstLine.contains('StackTrace') ||
        firstLine.length > 140) {
      return isVi
          ? 'Không thể phát bài hát này. Vui lòng thử lại.'
          : 'Unable to play this track. Please try again.';
    }
    return isVi ? 'Lỗi phát nhạc: $firstLine' : 'Playback error: $firstLine';
  }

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

  static final Set<String> _upgradedOfflineArtIds = <String>{};
  final Set<String> _persistedDurationSongIds = <String>{};
  int _artworkRefreshVersion = 0;
  int _activeTabIndex = 0;
  bool _isVideoMode = false;
  String? _lastPaletteRequestKey;
  Color? _dynamicAccent;
  Color _dominantBackdropColor = DynamicArtworkPalette.defaultWarmBackdrop;
  double _dismissDragOffsetY = 0.0;
  bool _isDraggingDismiss = false;
  int _seekIndicatorDelta = 0;
  Timer? _seekIndicatorTimer;

  @override
  void dispose() {
    _seekIndicatorTimer?.cancel();
    super.dispose();
  }

  Future<void> _maybeUpgradeOfflineArtwork(Song song) async {
    if (_isTestEnv) return;
    if (!song.id.startsWith('local_ytm_')) return;
    if (!_upgradedOfflineArtIds.add(song.id)) return;
    try {
      final upgraded =
          await YouTubeBackend.instance.upgradeExistingOfflineArtwork(song);
      if (upgraded && mounted) {
        final artPath = song.artworkPath?.trim();
        if (artPath != null && artPath.isNotEmpty) {
          await FileImage(File(artPath)).evict();
          NotificationArtworkResolver.instance.invalidate(artPath);
        }
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        ref.read(dynamicArtworkPaletteServiceProvider).clearCache();
        _lastPaletteRequestKey = null;
        if (mounted) {
          setState(() => _artworkRefreshVersion++);
        }
      }
    } catch (_) {
      _upgradedOfflineArtIds.remove(song.id);
    }
  }

  Future<void> _resolveDynamicPalette(
    DynamicArtworkPaletteService paletteService,
    String? artworkPath,
  ) async {
    final normalized = artworkPath?.trim() ?? '';
    final targetKey = '$normalized|${Brightness.dark.name}';
    if (normalized.isEmpty) {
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

    final palette = await paletteService.resolvePalette(
      normalized,
      Brightness.dark,
    );
    if (!mounted || _lastPaletteRequestKey != targetKey) return;
    if (palette == null) {
      if (_dynamicAccent != null ||
          _dominantBackdropColor != _defaultWarmBackdrop) {
        setState(() {
          _dynamicAccent = null;
          _dominantBackdropColor = _defaultWarmBackdrop;
        });
      }
      return;
    }
    if (_dynamicAccent != palette.accentColor ||
        _dominantBackdropColor != palette.backdropColor) {
      setState(() {
        _dynamicAccent = palette.accentColor;
        _dominantBackdropColor = palette.backdropColor;
      });
    }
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

  void _handleVerticalDragStart(DragStartDetails details) {
    if (!_isDraggingDismiss) {
      setState(() => _isDraggingDismiss = true);
    }
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final next = (_dismissDragOffsetY + details.delta.dy).clamp(0.0, 260.0);
    if (next != _dismissDragOffsetY) {
      setState(() {
        _isDraggingDismiss = true;
        _dismissDragOffsetY = next;
      });
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0.0;
    final shouldDismiss = velocity > 420.0 || _dismissDragOffsetY >= 100.0;
    if (shouldDismiss) {
      setState(() {
        _isDraggingDismiss = false;
        _dismissDragOffsetY = 0.0;
      });
      _handleDismiss(context);
      return;
    }
    if (_isDraggingDismiss || _dismissDragOffsetY != 0.0) {
      setState(() {
        _isDraggingDismiss = false;
        _dismissDragOffsetY = 0.0;
      });
    }
  }

  void _handleVerticalDragCancel() {
    if (_isDraggingDismiss || _dismissDragOffsetY != 0.0) {
      setState(() {
        _isDraggingDismiss = false;
        _dismissDragOffsetY = 0.0;
      });
    }
  }

  void _handleDoubleTapSeek({
    required AudioPlayerService playerSvc,
    required Song song,
    required int deltaSeconds,
  }) {
    final state = playerSvc.currentState;
    final currentPos = state.position;
    final knownDuration = state.duration > Duration.zero
        ? state.duration
        : (song.duration > 0
            ? Duration(milliseconds: song.duration)
            : Duration.zero);

    var target = currentPos + Duration(seconds: deltaSeconds);
    if (target < Duration.zero) {
      target = Duration.zero;
    }
    if (knownDuration > Duration.zero && target > knownDuration) {
      target = knownDuration;
    }

    HapticFeedback.selectionClick();
    playerSvc.seek(target);

    _seekIndicatorTimer?.cancel();
    setState(() {
      final sameDirection = (_seekIndicatorDelta < 0 && deltaSeconds < 0) ||
          (_seekIndicatorDelta > 0 && deltaSeconds > 0);
      _seekIndicatorDelta =
          sameDirection ? (_seekIndicatorDelta + deltaSeconds) : deltaSeconds;
    });
    _seekIndicatorTimer = Timer(const Duration(milliseconds: 750), () {
      if (!mounted) return;
      setState(() => _seekIndicatorDelta = 0);
    });
  }

  void _pushRoute(BuildContext context, String route) {
    HapticFeedback.selectionClick();
    GoRouter.maybeOf(context)?.push(route);
  }

  void _selectTab(int index) {
    if (_activeTabIndex == index) return;
    HapticFeedback.selectionClick();
    setState(() => _activeTabIndex = index);
  }

  void _toggleVideoMode(Song song) {
    if (!YouTubeMusicService.isYouTubeSong(song)) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isVideoMode = !_isVideoMode;
      if (_isVideoMode) {
        _activeTabIndex = 0;
      }
    });
  }

  void _closeVideoMode() {
    if (!_isVideoMode) return;
    HapticFeedback.selectionClick();
    setState(() => _isVideoMode = false);
  }

  Widget _buildMusicVideoOverlay({
    required Song song,
    required Color accentColor,
    required bool reduceMotion,
    bool compact = false,
  }) {
    return MusicVideoOverlay(
      key: ValueKey('player_video_overlay_${song.id}'),
      song: song,
      accentColor: accentColor,
      onCloseVideo: _closeVideoMode,
      reduceMotion: reduceMotion,
      compact: compact,
      videoStreamResolver: widget.videoStreamResolver,
      videoControllerFactory: widget.videoControllerFactory,
      videoSurfaceBuilder: widget.videoSurfaceBuilder,
      onEnterPip: widget.onEnterPip,
      pipSupportedOverride: widget.pipSupportedOverride,
    );
  }

  void _handleHorizontalSwipe(
    DragEndDetails details,
    AudioPlayerService playerSvc,
  ) {
    final velocity = details.primaryVelocity;
    if (velocity == null) return;
    if (velocity < -300) {
      HapticFeedback.lightImpact();
      playerSvc.next();
    } else if (velocity > 300) {
      HapticFeedback.lightImpact();
      playerSvc.previous();
    }
  }

  String _headerTitleForTab(Song? song, AppStrings strings) {
    if (song == null) return strings.nowPlaying;
    return switch (_activeTabIndex) {
      1 => strings.lyricsTabTitle,
      2 => strings.queueTabTitle,
      3 => strings.effectsTabTitle,
      4 => strings.creditsTabTitle,
      _ => song.album.trim().isNotEmpty
          ? song.album.trim()
          : strings.nowPlaying,
    };
  }

  Widget _buildActiveTabContent(
    BuildContext context, {
    required Song song,
    required Color accentColor,
    required AppearanceSettings appearance,
    required bool reduceMotion,
  }) {
    return switch (_activeTabIndex) {
      1 => KeyedSubtree(
          key: const ValueKey('player_tab_lyrics'),
          child: PlayerLyricsTab(
            song: song,
            accentColor: accentColor,
            onOpenFullLyrics: () => _pushRoute(context, AppRoutes.lyrics),
            enableAnimation: appearance.enableLyricsAnimation,
            reduceMotion: reduceMotion,
            glowIntensity: appearance.glowIntensity,
            animationSpeed: appearance.lyricsAnimationSpeed,
          ),
        ),
      2 => KeyedSubtree(
          key: const ValueKey('player_tab_queue'),
          child: PlayerQueueTab(currentSong: song),
        ),
      3 => KeyedSubtree(
          key: const ValueKey('player_tab_effects'),
          child: PlayerEffectsTab(
            accentColor: accentColor,
            onOpenEqualizer: () => _pushRoute(context, AppRoutes.equalizer),
          ),
        ),
      4 => KeyedSubtree(
          key: const ValueKey('player_tab_credits'),
          child: PlayerCreditsTab(song: song),
        ),
      _ => (_isVideoMode && YouTubeMusicService.isYouTubeSong(song))
          ? Padding(
              key: const ValueKey('player_tab_video'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: _buildMusicVideoOverlay(
                song: song,
                accentColor: accentColor,
                reduceMotion: reduceMotion,
              ),
            )
          : _buildHeroGestureOverlay(
              song: song,
              reduceMotion: reduceMotion,
            ),
    };
  }

  Widget _buildHeroGestureOverlay({
    required Song song,
    required bool reduceMotion,
  }) {
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final showSeekIndicator = _seekIndicatorDelta != 0;
    final isBackward = _seekIndicatorDelta < 0;
    final seekLabel =
        isBackward ? '${_seekIndicatorDelta}s' : '+${_seekIndicatorDelta}s';

    return Stack(
      key: const ValueKey('player_tab_artwork'),
      fit: StackFit.expand,
      children: [
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                key: const ValueKey('player_seek_backward_zone'),
                behavior: HitTestBehavior.translucent,
                onDoubleTap: () => _handleDoubleTapSeek(
                  playerSvc: playerSvc,
                  song: song,
                  deltaSeconds: -10,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            Expanded(
              child: GestureDetector(
                key: const ValueKey('player_seek_forward_zone'),
                behavior: HitTestBehavior.translucent,
                onDoubleTap: () => _handleDoubleTapSeek(
                  playerSvc: playerSvc,
                  song: song,
                  deltaSeconds: 10,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ],
        ),
        IgnorePointer(
          child: Align(
            alignment:
                isBackward ? Alignment.centerLeft : Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: AnimatedOpacity(
                opacity: showSeekIndicator ? 1.0 : 0.0,
                duration: AppMotion.resolveDuration(
                  AppMotion.fast,
                  reduceMotion: reduceMotion,
                ),
                child: showSeekIndicator
                    ? Container(
                        key: const ValueKey('player_seek_indicator'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isBackward
                                  ? Icons.replay_10_rounded
                                  : Icons.forward_10_rounded,
                              color: Colors.white,
                              size: 22,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              seekLabel,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentSongAsync = ref.watch(currentSongProvider);
    final strings = ref.watch(appStringsProvider);
    final appearance = ref.watch(
          appearanceSettingsProvider.select((s) => s.value),
        ) ??
        const AppearanceSettings();
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final isVi = strings.language == AppLanguage.vi;
    ref.listen<AsyncValue<PlayerStateModel>>(playerStateStreamProvider,
        (prev, next) {
      final prevErr = prev?.asData?.value.lastError;
      final nextErr = next.asData?.value.lastError;
      if (nextErr != null && nextErr != prevErr && mounted) {
        final safeMsg = _sanitizePlaybackError(nextErr, isVi);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(safeMsg)),
        );
      }
      final nextState = next.asData?.value;
      final activeSong = nextState?.currentSong;
      final resolvedDurMs = nextState?.duration.inMilliseconds ?? 0;
      if (!_isTestEnv &&
          activeSong != null &&
          activeSong.duration <= 0 &&
          resolvedDurMs > 0 &&
          !YouTubeMusicService.isYouTubeSong(activeSong) &&
          _persistedDurationSongIds.add(activeSong.id)) {
        final updatedSong = activeSong.copyWith(duration: resolvedDurMs);
        playerSvc.updateSongMetadata(updatedSong);
        unawaited(() async {
          try {
            await ref
                .read(songRepositoryProvider)
                .updateSongDuration(activeSong.id, resolvedDurMs);
            if (mounted) {
              ref.invalidate(downloadedSongsProvider);
              ref.invalidate(librarySongsProvider);
            }
          } catch (_) {
            _persistedDurationSongIds.remove(activeSong.id);
          }
        }());
      }
    });

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: currentSongAsync.when(
          data: (song) {
            final paletteService =
                ref.read(dynamicArtworkPaletteServiceProvider);
            final rawArtworkPath = song?.artworkPath?.trim();
            final paletteKey =
                '${rawArtworkPath ?? ''}|${Brightness.dark.name}';
            final cachedPalette =
                (rawArtworkPath != null && rawArtworkPath.isNotEmpty)
                    ? paletteService.getCached(rawArtworkPath, Brightness.dark)
                    : null;

            if (cachedPalette != null) {
              _lastPaletteRequestKey = paletteKey;
              _dynamicAccent = cachedPalette.accentColor;
              _dominantBackdropColor = cachedPalette.backdropColor;
            } else if (paletteKey != _lastPaletteRequestKey) {
              _lastPaletteRequestKey = paletteKey;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _resolveDynamicPalette(paletteService, rawArtworkPath);
                }
              });
            }

            final effectiveAccentColor =
                _dynamicAccent ?? theme.colorScheme.primary;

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
                        accentColor: effectiveAccentColor,
                        reduceMotion: reduceMotion,
                      ),
                      Expanded(
                        child: _buildEmptyPlayerState(
                          context,
                          isDark: isDark,
                          accentColor: effectiveAccentColor,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }

            final heroArtworkPath = _upgradeArtworkUrl(song.artworkPath);
            if (!_isTestEnv &&
                song.id.startsWith('local_ytm_') &&
                !_upgradedOfflineArtIds.contains(song.id)) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) unawaited(_maybeUpgradeOfflineArtwork(song));
              });
            }
            final hasArtwork = heroArtworkPath != null;
            final bgBlurSigma = PlayerScreen.resolveBackdropBlurSigma(
              appearance.backgroundBlurIntensity,
              reduceMotion: reduceMotion,
            );
            final showVideoMode =
                _isVideoMode && YouTubeMusicService.isYouTubeSong(song);
            final showHeroArtwork = _activeTabIndex == 0 && !showVideoMode;
            final paletteTransitionDuration = AppMotion.resolveDuration(
              AppMotion.expressive,
              reduceMotion: reduceMotion,
            );
            final backdropTop = Color.lerp(
                  _dominantBackdropColor,
                  Colors.black,
                  0.45,
                ) ??
                Colors.black;
            final backdropBottom = Color.lerp(
                  _dominantBackdropColor,
                  Colors.black,
                  0.78,
                ) ??
                Colors.black;

            return LayoutBuilder(
              builder: (context, constraints) {
                final screenHeight = constraints.maxHeight;
                final screenWidth = constraints.maxWidth;
                final isTwoColumn = screenWidth >= 600 ||
                    (screenWidth > screenHeight && screenHeight < 520);
                final isCompact = screenHeight < 650;
                final isLandscapeCompact = isTwoColumn && screenHeight < 520;
                final heroHeight = screenHeight * (isCompact ? 0.46 : 0.60);

                return TweenAnimationBuilder<double>(
                  tween: Tween<double>(
                    end: reduceMotion ? 0.0 : _dismissDragOffsetY,
                  ),
                  duration: (_isDraggingDismiss || reduceMotion)
                      ? Duration.zero
                      : AppMotion.fast,
                  curve: AppMotion.standard,
                  builder: (context, dragOffsetY, child) {
                    return Transform.translate(
                      offset: Offset(0, dragOffsetY),
                      child: child,
                    );
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Isolated atmospheric backdrop (single capped blur pass
                      // in RepaintBoundary; no stacked BackdropFilter layers).
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Positioned.fill(
                                child: AnimatedContainer(
                                  duration: paletteTransitionDuration,
                                  curve: AppMotion.standard,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [backdropTop, backdropBottom],
                                    ),
                                  ),
                                ),
                              ),
                              if (hasArtwork &&
                                  (!_isTestEnv ||
                                      PlayerScreen.forceRenderBackdropInTest))
                                Positioned.fill(
                                  child: bgBlurSigma >
                                          GlassContainer.minActiveBlurSigma
                                      ? ImageFiltered(
                                          key: const ValueKey(
                                            'player_backdrop_blur_filter',
                                          ),
                                          imageFilter: ImageFilter.blur(
                                            sigmaX: bgBlurSigma,
                                            sigmaY: bgBlurSigma,
                                            tileMode: TileMode.clamp,
                                          ),
                                          child: AnimatedArtworkSwitcher(
                                            artworkKey: ValueKey(
                                              'backdrop_art_${song.id}_${heroArtworkPath}_$_artworkRefreshVersion',
                                            ),
                                            artworkPath: heroArtworkPath,
                                            width: double.infinity,
                                            height: double.infinity,
                                            fit: BoxFit.cover,
                                            maxCacheDimension: 192,
                                            duration: AppMotion.resolveDuration(
                                              AppMotion.slow,
                                              reduceMotion: reduceMotion,
                                            ),
                                          ),
                                        )
                                      : AnimatedArtworkSwitcher(
                                          artworkKey: ValueKey(
                                            'backdrop_art_${song.id}_${heroArtworkPath}_$_artworkRefreshVersion',
                                          ),
                                          artworkPath: heroArtworkPath,
                                          width: double.infinity,
                                          height: double.infinity,
                                          fit: BoxFit.cover,
                                          maxCacheDimension: 192,
                                          duration: AppMotion.resolveDuration(
                                            AppMotion.slow,
                                            reduceMotion: reduceMotion,
                                          ),
                                        ),
                                ),
                              if (appearance.animatedArtwork && !reduceMotion)
                                Positioned.fill(
                                  child: Consumer(
                                    builder: (context, ref, _) {
                                      final playing = ref
                                              .watch(isPlayingProvider)
                                              .asData
                                              ?.value ??
                                          false;
                                      return AnimatedArtworkCanvas(
                                        accentColor: effectiveAccentColor,
                                        backdropColor: _dominantBackdropColor,
                                        isPlaying: playing,
                                        enabled: appearance.animatedArtwork,
                                        reduceMotion: reduceMotion,
                                      );
                                    },
                                  ),
                                ),
                              Positioned.fill(
                                child: AnimatedContainer(
                                  duration: AppMotion.resolveDuration(
                                    AppMotion.medium,
                                    reduceMotion: reduceMotion,
                                  ),
                                  curve: AppMotion.standard,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: const [0.0, 0.55, 1.0],
                                      colors: (showHeroArtwork && !isTwoColumn)
                                          ? [
                                              Colors.black
                                                  .withValues(alpha: 0.12),
                                              Colors.black
                                                  .withValues(alpha: 0.44),
                                              Colors.black
                                                  .withValues(alpha: 0.54),
                                            ]
                                          : [
                                              Colors.black
                                                  .withValues(alpha: 0.28),
                                              Colors.black
                                                  .withValues(alpha: 0.46),
                                              Colors.black
                                                  .withValues(alpha: 0.58),
                                            ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                    if (!isTwoColumn) ...[
                    // Full-bleed Hero Artwork on upper half (Tab 0), smoothly fading out on Tabs 1..4
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      height: heroHeight,
                      child: IgnorePointer(
                        ignoring: !showHeroArtwork,
                        child: AnimatedOpacity(
                          opacity: showHeroArtwork ? 1.0 : 0.0,
                          duration: AppMotion.resolveDuration(
                            AppMotion.medium,
                            reduceMotion: reduceMotion,
                          ),
                          curve: AppMotion.standard,
                          child: AnimatedScale(
                            scale: showHeroArtwork ? 1.0 : 0.94,
                            duration: AppMotion.resolveDuration(
                              AppMotion.medium,
                              reduceMotion: reduceMotion,
                            ),
                            curve: AppMotion.standard,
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
                                child: Consumer(
                                  builder: (context, ref, _) {
                                    final playing =
                                        (appearance.animatedArtwork &&
                                                !reduceMotion)
                                            ? (ref
                                                    .watch(isPlayingProvider)
                                                    .asData
                                                    ?.value ??
                                                false)
                                            : false;
                                    return AnimatedArtworkMotionWrapper(
                                      isPlaying: playing,
                                      enabled: appearance.animatedArtwork,
                                      reduceMotion: reduceMotion,
                                      child: AnimatedArtworkSwitcher(
                                        artworkKey: ValueKey(
                                          'hero_art_${song.id}_${heroArtworkPath ?? ''}_$_artworkRefreshVersion',
                                        ),
                                        artworkPath: heroArtworkPath,
                                        width: double.infinity,
                                        height: heroHeight,
                                        fit: BoxFit.cover,
                                        maxCacheDimension: 1200,
                                        iconSize: isCompact ? 72 : 96,
                                        duration: AppMotion.resolveDuration(
                                          AppMotion.pageTransition,
                                          reduceMotion: reduceMotion,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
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
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.52),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    ],

                    // Foreground controls layout
                    SafeArea(
                      child: isTwoColumn
                          ? _buildTwoColumnPlayerLayout(
                              context,
                              song: song,
                              heroArtworkPath: heroArtworkPath,
                              strings: strings,
                              playerSvc: playerSvc,
                              accentColor: effectiveAccentColor,
                              appearance: appearance,
                              isCompact: isCompact,
                              isLandscapeCompact: isLandscapeCompact,
                              reduceMotion: reduceMotion,
                              transitionDuration: paletteTransitionDuration,
                            )
                          : Column(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onVerticalDragStart: _handleVerticalDragStart,
                            onVerticalDragUpdate: _handleVerticalDragUpdate,
                            onVerticalDragEnd: _handleVerticalDragEnd,
                            onVerticalDragCancel: _handleVerticalDragCancel,
                            child: _buildImmersiveTopHeader(
                              context,
                              song: song,
                              strings: strings,
                              playerSvc: playerSvc,
                              accentColor: effectiveAccentColor,
                              reduceMotion: reduceMotion,
                            ),
                          ),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onHorizontalDragEnd: showHeroArtwork
                                  ? (d) => _handleHorizontalSwipe(d, playerSvc)
                                  : null,
                              onVerticalDragStart: showHeroArtwork
                                  ? _handleVerticalDragStart
                                  : null,
                              onVerticalDragUpdate: showHeroArtwork
                                  ? _handleVerticalDragUpdate
                                  : null,
                              onVerticalDragEnd: showHeroArtwork
                                  ? _handleVerticalDragEnd
                                  : null,
                              onVerticalDragCancel: showHeroArtwork
                                  ? _handleVerticalDragCancel
                                  : null,
                              child: AnimatedSwitcher(
                                duration: AppMotion.resolveDuration(
                                  AppMotion.medium,
                                  reduceMotion: reduceMotion,
                                ),
                                reverseDuration: AppMotion.resolveDuration(
                                  AppMotion.fast,
                                  reduceMotion: reduceMotion,
                                ),
                                switchInCurve: AppMotion.standard,
                                switchOutCurve: AppMotion.accelerate,
                                transitionBuilder: (child, animation) {
                                  if (reduceMotion) return child;
                                  final curved = CurvedAnimation(
                                    parent: animation,
                                    curve: AppMotion.standard,
                                  );
                                  return FadeTransition(
                                    opacity: curved,
                                    child: SlideTransition(
                                      position: Tween<Offset>(
                                        begin: const Offset(0, 0.04),
                                        end: Offset.zero,
                                      ).animate(curved),
                                      child: ScaleTransition(
                                        scale: Tween<double>(
                                          begin: 0.98,
                                          end: 1.0,
                                        ).animate(curved),
                                        child: child,
                                      ),
                                    ),
                                  );
                                },
                                child: _buildActiveTabContent(
                                  context,
                                  song: song,
                                  accentColor: effectiveAccentColor,
                                  appearance: appearance,
                                  reduceMotion: reduceMotion,
                                ),
                              ),
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onHorizontalDragEnd: (d) =>
                                _handleHorizontalSwipe(d, playerSvc),
                            onVerticalDragStart: _handleVerticalDragStart,
                            onVerticalDragUpdate: _handleVerticalDragUpdate,
                            onVerticalDragEnd: _handleVerticalDragEnd,
                            onVerticalDragCancel: _handleVerticalDragCancel,
                            child: _buildTrackInfoPill(
                              context,
                              song: song,
                              strings: strings,
                              playerSvc: playerSvc,
                              accentColor: effectiveAccentColor,
                              isCompact: isCompact,
                              transitionDuration: paletteTransitionDuration,
                            ),
                          ),
                          SizedBox(height: isCompact ? 8 : 14),
                          const RepaintBoundary(
                            child: PlayerProgressBar(
                              immersiveLight: true,
                              accentColor: Colors.white,
                            ),
                          ),
                          SizedBox(height: isCompact ? 4 : 10),
                          _buildImmersiveTransportBar(
                            context,
                            playerSvc: playerSvc,
                            isCompact: isCompact,
                            isVi: isVi,
                          ),
                          SizedBox(height: isCompact ? 10 : 18),
                          const DownloadProgressPill(),
                          _buildBottomModePillBar(
                            context,
                            strings: strings,
                            accentColor: effectiveAccentColor,
                            isCompact: isCompact,
                            reduceMotion: reduceMotion,
                            transitionDuration: paletteTransitionDuration,
                          ),
                          SizedBox(height: isCompact ? 10 : 16),
                        ],
                      ),
                    ),
                  ],
                ),
              );
              },
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, st) => ErrorStateView(
            title: isVi ? 'Lỗi phát nhạc' : 'Playback Error',
            message: _friendlyError(e, isVi),
            onRetry: () => ref.invalidate(playerStateStreamProvider),
          ),
        ),
      ),
    );
  }

  Widget _buildTwoColumnPlayerLayout(
    BuildContext context, {
    required Song song,
    required String? heroArtworkPath,
    required AppStrings strings,
    required AudioPlayerService playerSvc,
    required Color accentColor,
    required AppearanceSettings appearance,
    required bool isCompact,
    required bool isLandscapeCompact,
    required bool reduceMotion,
    required Duration transitionDuration,
  }) {
    final effectiveSideTab = _activeTabIndex == 0 ? 1 : _activeTabIndex;
    final compactControls = isCompact || isLandscapeCompact;

    Widget buildSideTabContent() {
      return switch (effectiveSideTab) {
        2 => KeyedSubtree(
            key: const ValueKey('player_tab_queue'),
            child: PlayerQueueTab(currentSong: song),
          ),
        3 => KeyedSubtree(
            key: const ValueKey('player_tab_effects'),
            child: PlayerEffectsTab(
              accentColor: accentColor,
              onOpenEqualizer: () => _pushRoute(context, AppRoutes.equalizer),
            ),
          ),
        4 => KeyedSubtree(
            key: const ValueKey('player_tab_credits'),
            child: PlayerCreditsTab(song: song),
          ),
        _ => KeyedSubtree(
            key: const ValueKey('player_tab_lyrics'),
            child: PlayerLyricsTab(
              song: song,
              accentColor: accentColor,
              onOpenFullLyrics: () => _pushRoute(context, AppRoutes.lyrics),
              enableAnimation: appearance.enableLyricsAnimation,
              reduceMotion: reduceMotion,
              glowIntensity: appearance.glowIntensity,
              animationSpeed: appearance.lyricsAnimationSpeed,
            ),
          ),
      };
    }

    return Row(
      key: const ValueKey('player_two_column_layout'),
      children: [
        Expanded(
          flex: 5,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragStart: _handleVerticalDragStart,
                onVerticalDragUpdate: _handleVerticalDragUpdate,
                onVerticalDragEnd: _handleVerticalDragEnd,
                onVerticalDragCancel: _handleVerticalDragCancel,
                child: _buildImmersiveTopHeader(
                  context,
                  song: song,
                  strings: strings,
                  playerSvc: playerSvc,
                  accentColor: accentColor,
                  reduceMotion: reduceMotion,
                  compact: isLandscapeCompact,
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: (d) =>
                      _handleHorizontalSwipe(d, playerSvc),
                  onVerticalDragStart: _handleVerticalDragStart,
                  onVerticalDragUpdate: _handleVerticalDragUpdate,
                  onVerticalDragEnd: _handleVerticalDragEnd,
                  onVerticalDragCancel: _handleVerticalDragCancel,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isLandscapeCompact ? 20 : 28,
                      vertical: isLandscapeCompact ? 6 : 16,
                    ),
                    child: LayoutBuilder(
                      builder: (context, artBox) {
                        final showVideoInLeft = _isVideoMode &&
                            YouTubeMusicService.isYouTubeSong(song);
                        if (showVideoInLeft) {
                          return Center(
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: _buildMusicVideoOverlay(
                                song: song,
                                accentColor: accentColor,
                                reduceMotion: reduceMotion,
                                compact: isLandscapeCompact,
                              ),
                            ),
                          );
                        }
                        final artSide = math
                            .min(artBox.maxWidth, artBox.maxHeight)
                            .clamp(0.0, 440.0);
                        if (artSide <= 0) {
                          return const SizedBox.shrink();
                        }
                        final radius =
                            BorderRadius.circular(isLandscapeCompact ? 16 : 24);
                        return Center(
                          child: SizedBox(
                            width: artSide,
                            height: artSide,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: radius,
                                  child: Hero(
                                    tag: 'artwork-${song.id}',
                                    child: Consumer(
                                      builder: (context, ref, _) {
                                        final playing =
                                            (appearance.animatedArtwork &&
                                                    !reduceMotion)
                                                ? (ref
                                                        .watch(
                                                          isPlayingProvider,
                                                        )
                                                        .asData
                                                        ?.value ??
                                                    false)
                                                : false;
                                        return AnimatedArtworkMotionWrapper(
                                          isPlaying: playing,
                                          enabled: appearance.animatedArtwork,
                                          reduceMotion: reduceMotion,
                                          child: AnimatedArtworkSwitcher(
                                            artworkKey: ValueKey(
                                              'hero_art_2col_${song.id}_${heroArtworkPath ?? ''}_$_artworkRefreshVersion',
                                            ),
                                            artworkPath: heroArtworkPath,
                                            width: artSide,
                                            height: artSide,
                                            fit: BoxFit.cover,
                                            maxCacheDimension: 1200,
                                            iconSize:
                                                (artSide * 0.36).clamp(32, 96),
                                            borderRadius: radius,
                                            duration:
                                                AppMotion.resolveDuration(
                                              AppMotion.pageTransition,
                                              reduceMotion: reduceMotion,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                                _buildHeroGestureOverlay(
                                  song: song,
                                  reduceMotion: reduceMotion,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              _buildTrackInfoPill(
                context,
                song: song,
                strings: strings,
                playerSvc: playerSvc,
                accentColor: accentColor,
                isCompact: compactControls,
                transitionDuration: transitionDuration,
              ),
              SizedBox(height: isLandscapeCompact ? 2 : 10),
              RepaintBoundary(
                child: PlayerProgressBar(
                  immersiveLight: true,
                  accentColor: Colors.white,
                  compact: isLandscapeCompact,
                ),
              ),
              SizedBox(height: isLandscapeCompact ? 0 : 8),
              _buildImmersiveTransportBar(
                context,
                playerSvc: playerSvc,
                isCompact: compactControls,
                isVi: strings.language == AppLanguage.vi,
              ),
              SizedBox(height: isLandscapeCompact ? 6 : 16),
            ],
          ),
        ),
        Container(
          width: 1,
          margin: EdgeInsets.symmetric(
            vertical: isLandscapeCompact ? 10 : 18,
          ),
          color: Colors.white.withValues(alpha: 0.12),
        ),
        Expanded(
          flex: 5,
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  isLandscapeCompact ? 4 : 12,
                  16,
                  isLandscapeCompact ? 4 : 8,
                ),
                child: _buildSidePanelModeBar(
                  context,
                  strings: strings,
                  accentColor: accentColor,
                  activeSideTab: effectiveSideTab,
                  reduceMotion: reduceMotion,
                  transitionDuration: transitionDuration,
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: AppMotion.resolveDuration(
                    AppMotion.medium,
                    reduceMotion: reduceMotion,
                  ),
                  reverseDuration: AppMotion.resolveDuration(
                    AppMotion.fast,
                    reduceMotion: reduceMotion,
                  ),
                  switchInCurve: AppMotion.standard,
                  switchOutCurve: AppMotion.accelerate,
                  child: buildSideTabContent(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSidePanelModeBar(
    BuildContext context, {
    required AppStrings strings,
    required Color accentColor,
    required int activeSideTab,
    required bool reduceMotion,
    required Duration transitionDuration,
  }) {
    final tabDuration = AppMotion.resolveDuration(
      AppMotion.fast,
      reduceMotion: reduceMotion,
    );
    Color tabColor(int index) => activeSideTab == index
        ? Colors.white
        : Colors.white.withValues(alpha: 0.72);

    return _ImmersiveFrostedSurface(
      key: const ValueKey('player_side_panel_tab_bar'),
      borderRadius: BorderRadius.circular(28),
      accentTint: accentColor,
      transitionDuration: transitionDuration,
      padding: const EdgeInsets.all(4),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            Expanded(
              child: _BottomModeTab(
                key: const ValueKey('player_mode_tab_1'),
                tooltip: strings.lyricsTabTitle,
                isActive: activeSideTab == 1,
                duration: tabDuration,
                onTap: () => _selectTab(1),
                child: Text(
                  'Aa',
                  style: TextStyle(
                    color: tabColor(1),
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ),
            Expanded(
              child: _BottomModeTab(
                key: const ValueKey('player_mode_tab_2'),
                tooltip: strings.queueTabTitle,
                isActive: activeSideTab == 2,
                duration: tabDuration,
                onTap: () => _selectTab(2),
                child: Icon(
                  Icons.playlist_play_rounded,
                  size: 22,
                  color: tabColor(2),
                ),
              ),
            ),
            Expanded(
              child: _BottomModeTab(
                key: const ValueKey('player_mode_tab_3'),
                tooltip: strings.effectsTabTitle,
                isActive: activeSideTab == 3,
                duration: tabDuration,
                onTap: () => _selectTab(3),
                child: Icon(
                  Icons.tune_rounded,
                  size: 20,
                  color: tabColor(3),
                ),
              ),
            ),
            Expanded(
              child: _BottomModeTab(
                key: const ValueKey('player_mode_tab_4'),
                tooltip: strings.creditsTabTitle,
                isActive: activeSideTab == 4,
                duration: tabDuration,
                onTap: () => _selectTab(4),
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 20,
                  color: tabColor(4),
                ),
              ),
            ),
          ],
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
    required bool reduceMotion,
    bool compact = false,
  }) {
    final headerLabel = _headerTitleForTab(song, strings);
    final btnSize = compact ? 38.0 : 44.0;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 16,
        compact ? 2 : 8,
        compact ? 12 : 16,
        compact ? 0 : 4,
      ),
      child: Row(
        children: [
          _ImmersiveCircleButton(
            icon: Icons.keyboard_arrow_down_rounded,
            tooltip: strings.close,
            size: btnSize,
            fillColor: Colors.black.withValues(alpha: 0.36),
            borderColor: Colors.white.withValues(alpha: 0.22),
            onPressed: () => _handleDismiss(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: AnimatedSwitcher(
              duration: AppMotion.resolveDuration(
                AppMotion.fast,
                reduceMotion: reduceMotion,
              ),
              child: Text(
                headerLabel,
                key: ValueKey('header_${_activeTabIndex}_$headerLabel'),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontSize: compact ? 13.5 : 15,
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
          ),
          const SizedBox(width: 4),
          if (song != null && YouTubeMusicService.isYouTubeSong(song)) ...[
            _ImmersiveCircleButton(
              key: const ValueKey('player_video_mode_toggle'),
              icon: _isVideoMode
                  ? Icons.album_rounded
                  : Icons.videocam_rounded,
              tooltip: strings.language == AppLanguage.vi
                  ? (_isVideoMode ? 'Chuyển sang âm thanh' : 'Xem video nhạc')
                  : (_isVideoMode ? 'Switch to audio' : 'Watch music video'),
              size: btnSize,
              fillColor: _isVideoMode
                  ? accentColor.withValues(alpha: 0.34)
                  : Colors.black.withValues(alpha: 0.36),
              borderColor: _isVideoMode
                  ? accentColor.withValues(alpha: 0.85)
                  : Colors.white.withValues(alpha: 0.22),
              onPressed: () => _toggleVideoMode(song),
            ),
            const SizedBox(width: 2),
          ],
          Consumer(
            builder: (ctx, jamRef, _) {
              final isJamActive = jamRef.watch(
                jamProvider.select((s) => s.isActive),
              );
              return _ImmersiveCircleButton(
                icon: Icons.group_rounded,
                tooltip: 'Jam',
                size: btnSize,
                fillColor: isJamActive
                    ? accentColor.withValues(alpha: 0.34)
                    : Colors.black.withValues(alpha: 0.36),
                borderColor: isJamActive
                    ? accentColor.withValues(alpha: 0.85)
                    : Colors.white.withValues(alpha: 0.22),
                onPressed: () => showJamSessionSheet(context),
              );
            },
          ),
          const SizedBox(width: 2),
          _ImmersiveCircleButton(
            icon: Icons.more_horiz_rounded,
            tooltip: strings.language == AppLanguage.vi
                ? 'Tùy chọn khác'
                : 'More options',
            size: btnSize,
            fillColor: Colors.black.withValues(alpha: 0.36),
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
    required Duration transitionDuration,
  }) {
    final theme = Theme.of(context);
    final isYtm = YouTubeMusicService.isYouTubeSong(song);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: _ImmersiveFrostedSurface(
        borderRadius: BorderRadius.circular(28),
        accentTint: accentColor,
        transitionDuration: transitionDuration,
        padding: EdgeInsets.fromLTRB(
          18,
          isCompact ? 9 : 12,
          4,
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
            const SizedBox(width: 4),
            _ImmersiveCircleButton(
              icon: Icons.sensors_rounded,
              tooltip: strings.startRadio,
              size: isCompact ? 38 : 42,
              iconSize: isCompact ? 18 : 20,
              fillColor: Colors.white.withValues(alpha: 0.08),
              borderColor: Colors.white.withValues(alpha: 0.14),
              onPressed: () {
                HapticFeedback.selectionClick();
                if (isYtm || YtmLikedStateNotifier.videoIdForSong(song) != null) {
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
            Consumer(
              builder: (context, ref, _) {
                final playlistIds =
                    ref.watch(songPlaylistIdsProvider(song.id)).asData?.value ??
                        const <String>{};
                final inAnyPlaylist = playlistIds.isNotEmpty;
                return _ImmersiveCircleButton(
                  key: const ValueKey('player_add_to_playlist_button'),
                  icon: inAnyPlaylist
                      ? Icons.check_rounded
                      : Icons.add_rounded,
                  tooltip: strings.addToPlaylist,
                  size: isCompact ? 38 : 42,
                  iconSize: isCompact ? 20 : 22,
                  iconColor: inAnyPlaylist
                      ? const Color(0xFF1DB954)
                      : Colors.white,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                  borderColor: Colors.white.withValues(alpha: 0.14),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    _showAddToPlaylistBottomSheet(
                      context,
                      ref,
                      song,
                      accentColor: accentColor,
                    );
                  },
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
    required AudioPlayerService playerSvc,
    required bool isCompact,
    required bool isVi,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Consumer(
            builder: (context, ref, _) {
              final shuffleMode = ref.watch(
                shuffleModeProvider.select(
                  (s) => s.asData?.value ?? ShuffleMode.off,
                ),
              );
              return _TransportAccessoryButton(
                icon: Icons.shuffle_rounded,
                tooltip: isVi ? 'Phát ngẫu nhiên' : 'Shuffle',
                isActive: shuffleMode == ShuffleMode.on,
                onPressed: () {
                  HapticFeedback.selectionClick();
                  playerSvc.toggleShuffle();
                },
              );
            },
          ),
          _ImmersiveCircleButton(
            icon: Icons.skip_previous_rounded,
            tooltip: isVi ? 'Bài trước' : 'Previous song',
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
            child: Consumer(
              builder: (context, ref, _) {
                final isPlaying = ref.watch(
                  isPlayingProvider.select((s) => s.asData?.value ?? false),
                );
                return AnimatedPlayPauseButton(
                  isPlaying: isPlaying,
                  size: isCompact ? 32 : 38,
                  iconSize: isCompact ? 34 : 40,
                  showBackground: false,
                  iconColor: Colors.white,
                  tooltip: isVi
                      ? (isPlaying ? 'Tạm dừng' : 'Phát')
                      : (isPlaying ? 'Pause' : 'Play'),
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    isPlaying ? playerSvc.pause() : playerSvc.play();
                  },
                );
              },
            ),
          ),
          _ImmersiveCircleButton(
            icon: Icons.skip_next_rounded,
            tooltip: isVi ? 'Bài tiếp theo' : 'Next song',
            size: isCompact ? 50 : 60,
            iconSize: isCompact ? 28 : 34,
            fillColor: Colors.white.withValues(alpha: 0.14),
            borderColor: Colors.white.withValues(alpha: 0.08),
            onPressed: () {
              HapticFeedback.lightImpact();
              playerSvc.next();
            },
          ),
          Consumer(
            builder: (context, ref, _) {
              final repeatMode = ref.watch(
                repeatModeProvider.select(
                  (s) => s.asData?.value ?? RepeatMode.off,
                ),
              );
              return _TransportAccessoryButton(
                icon: repeatMode == RepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                tooltip: isVi ? 'Lặp lại' : 'Repeat',
                isActive: repeatMode != RepeatMode.off,
                onPressed: () {
                  HapticFeedback.selectionClick();
                  final nextMode = switch (repeatMode) {
                    RepeatMode.off => RepeatMode.all,
                    RepeatMode.all => RepeatMode.one,
                    RepeatMode.one => RepeatMode.off,
                  };
                  playerSvc.setRepeatMode(nextMode);
                },
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildBottomModePillBar(
    BuildContext context, {
    required AppStrings strings,
    required Color accentColor,
    required bool isCompact,
    required bool reduceMotion,
    required Duration transitionDuration,
  }) {
    final pillHeight = isCompact ? 56.0 : 60.0;
    final tabDuration = AppMotion.resolveDuration(
      AppMotion.fast,
      reduceMotion: reduceMotion,
    );
    Color tabColor(int index) => _activeTabIndex == index
        ? Colors.white
        : Colors.white.withValues(alpha: 0.72);

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 24 : 36),
      child: _ImmersiveFrostedSurface(
        borderRadius: BorderRadius.circular(30),
        accentTint: accentColor,
        transitionDuration: transitionDuration,
        padding: const EdgeInsets.all(4),
        child: SizedBox(
          height: pillHeight - 8,
          child: Row(
            children: [
              // Tab 0: Now Playing Artwork
              Expanded(
                child: _BottomModeTab(
                  key: const ValueKey('player_mode_tab_0'),
                  tooltip: strings.nowPlaying,
                  isActive: _activeTabIndex == 0,
                  duration: tabDuration,
                  onTap: () => _selectTab(0),
                  child: Icon(
                    Icons.album_rounded,
                    size: 20,
                    color: tabColor(0),
                  ),
                ),
              ),
              // Tab 1: Lyrics (Aa)
              Expanded(
                child: _BottomModeTab(
                  key: const ValueKey('player_mode_tab_1'),
                  tooltip: strings.lyricsTabTitle,
                  isActive: _activeTabIndex == 1,
                  duration: tabDuration,
                  onTap: () => _selectTab(1),
                  child: Text(
                    'Aa',
                    style: TextStyle(
                      color: tabColor(1),
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              ),
              // Tab 2: Queue
              Expanded(
                child: _BottomModeTab(
                  key: const ValueKey('player_mode_tab_2'),
                  tooltip: strings.queueTabTitle,
                  isActive: _activeTabIndex == 2,
                  duration: tabDuration,
                  onTap: () => _selectTab(2),
                  child: Icon(
                    Icons.playlist_play_rounded,
                    size: 22,
                    color: tabColor(2),
                  ),
                ),
              ),
              // Tab 3: Effects (Speed, Pitch, Reverb, Lyrics Delay, Sleep Timer, EQ)
              Expanded(
                child: _BottomModeTab(
                  key: const ValueKey('player_mode_tab_3'),
                  tooltip: strings.effectsTabTitle,
                  isActive: _activeTabIndex == 3,
                  duration: tabDuration,
                  onTap: () => _selectTab(3),
                  child: Icon(
                    Icons.tune_rounded,
                    size: 20,
                    color: tabColor(3),
                  ),
                ),
              ),
              // Tab 4: Credits & Song Metadata
              Expanded(
                child: _BottomModeTab(
                  key: const ValueKey('player_mode_tab_4'),
                  tooltip: strings.creditsTabTitle,
                  isActive: _activeTabIndex == 4,
                  duration: tabDuration,
                  onTap: () => _selectTab(4),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 20,
                    color: tabColor(4),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showLiquidGlassCenterDialog({
    required BuildContext context,
    required Key glassKey,
    Color? accentColor,
    required WidgetBuilder builder,
  }) {
    final appearance = ref.read(appearanceSettingsProvider).asData?.value;
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final baseTheme = Theme.of(context);
    final darkBase = baseTheme.brightness == Brightness.dark
        ? baseTheme
        : AppTheme.darkTheme;
    final dialogTheme = accentColor == null
        ? darkBase
        : darkBase.copyWith(
            colorScheme: darkBase.colorScheme.copyWith(primary: accentColor),
          );
    final glassTint = accentColor != null
        ? Color.alphaBlend(
            accentColor.withValues(alpha: 0.14),
            const Color(0xFF14151C),
          )
        : const Color(0xFF14151C);

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black.withValues(alpha: 0.44),
      transitionDuration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        if (reduceMotion) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        final maxHeight = MediaQuery.sizeOf(dialogContext).height * 0.76;
        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 420,
                  maxHeight: maxHeight,
                ),
                child: Theme(
                  data: dialogTheme,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.36),
                          blurRadius: 32,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: GlassContainer(
                      key: glassKey,
                      borderRadius: BorderRadius.circular(28),
                      tintColor: glassTint,
                      child: Material(
                        type: MaterialType.transparency,
                        child: builder(dialogContext),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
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
    final ytmVideoId = YtmLikedStateNotifier.videoIdForSong(song);
    final hasYtmOrigin = isYtm || ytmVideoId != null;

    _showLiquidGlassCenterDialog(
      context: context,
      glassKey: const ValueKey('player_more_glass_dialog'),
      accentColor: accentColor,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 14),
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
              trailing: IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: strings.close,
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
            Divider(height: 12, color: Colors.white.withValues(alpha: 0.12)),
            ListTile(
              leading: Icon(Icons.high_quality_rounded, color: accentColor),
              title: Text(strings.audioQuality),
              subtitle: Text(_formatQualityBadge(song)),
              onTap: () {
                Navigator.pop(ctx);
                _showQualitySheet(context, playerSvc, song);
              },
            ),
            Consumer(
              builder: (_, favRef, _) {
                final isVi = strings.language == AppLanguage.vi;
                final ytmSession =
                    favRef.watch(ytmAccountProvider).asData?.value;
                final isYtmSignedIn =
                    hasYtmOrigin && ytmSession != null && ytmSession.isValid;
                final bool isFavorite;
                if (isYtmSignedIn) {
                  isFavorite = ytmVideoId != null &&
                      favRef.watch(ytmLikedStatusProvider).contains(ytmVideoId);
                } else {
                  isFavorite =
                      favRef.watch(isSongFavoriteProvider(song.id)).value ??
                          false;
                }
                return ListTile(
                  leading: Icon(
                    isFavorite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: isFavorite ? const Color(0xFF1DB954) : null,
                  ),
                  title: Text(
                    isFavorite
                        ? (isVi ? 'Đã thích' : 'Liked')
                        : strings.favorites,
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _toggleFavorite(song);
                  },
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_rounded),
              title: Text(strings.addToPlaylist),
              onTap: () {
                Navigator.pop(ctx);
                _showAddToPlaylistBottomSheet(
                  context,
                  ref,
                  song,
                  accentColor: accentColor,
                );
              },
            ),
            if (hasYtmOrigin)
              Consumer(
                builder: (_, dlRef, _) {
                  final isVi = strings.language == AppLanguage.vi;
                  final downloadedIds = _isTestEnv
                      ? const <String>{}
                      : (dlRef.watch(downloadedSongIdsProvider).asData?.value ??
                          const <String>{});
                  final isDownloaded = !isYtm ||
                      downloadedIds.contains(song.id) ||
                      (ytmVideoId != null &&
                          downloadedIds.contains('local_ytm_$ytmVideoId'));
                  return ListTile(
                    leading: Icon(
                      isDownloaded
                          ? Icons.check_circle_rounded
                          : Icons.download_rounded,
                      color: isDownloaded ? const Color(0xFF1DB954) : null,
                    ),
                    title: Text(
                      isDownloaded
                          ? (isVi ? 'Đã tải xuống' : 'Downloaded')
                          : strings.downloadLocal,
                    ),
                    onTap: isDownloaded
                        ? null
                        : () {
                            Navigator.pop(ctx);
                            unawaited(_downloadCurrentSong(context, song));
                          },
                  );
                },
              ),
            if (hasYtmOrigin) ...[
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
            Consumer(
              builder: (_, jamRef, _) {
                final jamSummary = jamRef.watch(
                  jamProvider.select(
                    (s) => (
                      isActive: s.isActive,
                      code: s.displayRoomCode,
                      count: s.participantCount,
                    ),
                  ),
                );
                final isVi = strings.language == AppLanguage.vi;
                return ListTile(
                  leading: Icon(
                    Icons.group_rounded,
                    color: jamSummary.isActive ? accentColor : null,
                  ),
                  title: Text(
                    isVi ? 'Nghe cùng nhau (Jam)' : 'Listen Together (Jam)',
                  ),
                  subtitle: jamSummary.isActive && jamSummary.code != null
                      ? Text(
                          isVi
                              ? 'Phòng ${jamSummary.code} · ${jamSummary.count} người nghe'
                              : 'Room ${jamSummary.code} · ${jamSummary.count} listeners',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        )
                      : Text(
                          isVi
                              ? 'Đồng bộ phát nhạc theo thời gian thực'
                              : 'Sync playback in real time',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                  onTap: () {
                    Navigator.pop(ctx);
                    showJamSessionSheet(context);
                  },
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.info_outline_rounded),
              title: Text(
                strings.language == AppLanguage.vi
                    ? 'Chi tiết bài hát'
                    : 'Song Details',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _pushRoute(
                  context,
                  '${AppRoutes.songDetails}?songId=${Uri.encodeComponent(song.id)}',
                );
              },
            ),
          ],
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
    final semantic = AppSemanticColors.of(context);
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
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
                color: semantic.surfaceElevated,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: isDark
                      ? semantic.borderSubtle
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
              isVi ? 'Chưa có bài hát nào' : 'Nothing Playing',
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              isVi
                  ? 'Chọn một bài hát từ Trang chủ hoặc Thư viện để bắt đầu nghe.'
                  : 'Pick a track from Home or Library to start listening.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            FilledButton.tonalIcon(
              onPressed: () => _handleDismiss(context),
              icon: const Icon(Icons.library_music_rounded, size: 18),
              label: Text(isVi ? 'Khám phá nhạc' : 'Browse Music'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadCurrentSong(BuildContext context, Song song) async {
    if (!YouTubeMusicService.isYouTubeSong(song)) return;
    final strings = ref.read(appStringsProvider);
    final messenger = ScaffoldMessenger.of(context);
    final localSong = await ref
        .read(downloadProgressProvider.notifier)
        .enqueueTrackDownload(song);
    if (!mounted) return;
    if (localSong != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            strings.downloadedToLibrary.replaceFirst('{title}', song.title),
          ),
        ),
      );
    }
  }

  Future<void> _toggleFavorite(Song song) async {
    HapticFeedback.lightImpact();
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final isYtm = YouTubeMusicService.isYouTubeSong(song);
    final ytmSession = ref.read(ytmAccountProvider).asData?.value;
    if (isYtm && ytmSession != null && ytmSession.isValid) {
      try {
        final liked =
            await ref.read(ytmLikedStatusProvider.notifier).toggleLike(song);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                liked
                    ? (isVi
                        ? 'Đã thêm "${song.title}" vào Nhạc đã thích'
                        : 'Added "${song.title}" to Liked Music')
                    : (isVi
                        ? 'Đã xóa "${song.title}" khỏi Nhạc đã thích'
                        : 'Removed "${song.title}" from Liked Music'),
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                isVi
                    ? 'Không thể cập nhật trạng thái thích. ${_friendlyError(e, true)}'
                    : 'Could not update YouTube Music like. ${_friendlyError(e, false)}',
              ),
            ),
          );
        }
      }
      return;
    }

    await ref.read(favoritesRepositoryProvider).toggleFavorite(song.id);
    ref.invalidate(isSongFavoriteProvider(song.id));
    ref.invalidate(favoriteSongsProvider);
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
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final videoId = YtmLikedStateNotifier.videoIdForSong(song);
    if (videoId == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isVi
              ? 'Đang tạo hàng đợi Radio từ các bài tương tự...'
              : 'Building radio queue from similar tracks...',
        ),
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
            content: Text(
              isVi
                  ? 'Đã thêm ${related.length} bài hát Radio vào hàng đợi'
                  : 'Added ${related.length} radio tracks to queue',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isVi
                  ? 'Radio hiện không khả dụng. ${_friendlyError(e, true)}'
                  : 'Radio unavailable. ${_friendlyError(e, false)}',
            ),
          ),
        );
      }
    }
  }

  void _showRelatedTracksSheet(
    BuildContext context,
    AudioPlayerService playerSvc,
    Song song,
  ) {
    final videoId = YtmLikedStateNotifier.videoIdForSong(song);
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
                    error: (e, _) => Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _friendlyError(
                            e,
                            strings.language == AppLanguage.vi,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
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

  Future<void> _ensureSongPersisted(WidgetRef ref, Song song) async {
    final songRepo = ref.read(songRepositoryProvider);
    final existing = await songRepo.getSongById(song.id);
    if (existing == null) {
      await songRepo.upsertSongs([song]);
    }
  }

  void _showAddToPlaylistBottomSheet(
    BuildContext context,
    WidgetRef ref,
    Song song, {
    Color? accentColor,
  }) {
    final rootContext = context;
    final videoId = YtmLikedStateNotifier.videoIdForSong(song);
    final busyIds = <String>{};

    _showLiquidGlassCenterDialog(
      context: context,
      glassKey: const ValueKey('player_playlist_glass_dialog'),
      accentColor: accentColor,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            return Consumer(
              builder: (sheetContext, ref, child) {
                final strings = ref.watch(appStringsProvider);
                final isVi = strings.language == AppLanguage.vi;
                final playlistsAsync = ref.watch(playlistsProvider);
                final localMemberIds =
                    ref.watch(songPlaylistIdsProvider(song.id)).asData?.value ??
                        const <String>{};
                final ytmSession = ref.watch(ytmAccountProvider).asData?.value;
                final showYtmSection = videoId != null &&
                    ytmSession != null &&
                    ytmSession.isValid;
                final theme = Theme.of(sheetContext);
                const checkedColor = Color(0xFF1DB954);

                Widget buildLocalSection() {
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (showYtmSection) ...[
                        Divider(
                          height: 16,
                          color: Colors.white.withValues(alpha: 0.12),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                          child: Text(
                            isVi ? 'Playlist trên máy' : 'Local Playlists',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                      ListTile(
                        leading: Icon(
                          Icons.add_circle_outline_rounded,
                          color: theme.colorScheme.primary,
                        ),
                        title: Text(
                          isVi
                              ? 'Tạo playlist trên máy'
                              : 'Create Local Playlist',
                        ),
                        subtitle: Text(
                          isVi
                              ? 'Tạo playlist mới và thêm bài này'
                              : 'Create a new playlist and add this track',
                        ),
                        onTap: () => _showCreateLocalPlaylistAndAddDialog(
                          sheetContext,
                          rootContext,
                          ref,
                          song,
                        ),
                      ),
                      playlistsAsync.when(
                        loading: () => const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Center(child: CircularProgressIndicator()),
                        ),
                        error: (e, _) => Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: Text(
                            _friendlyError(e, isVi),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        data: (playlists) {
                          if (playlists.isEmpty) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              child: Text(
                                isVi
                                    ? 'Chưa có playlist trên máy nào.'
                                    : 'No local playlists found.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            );
                          }
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final playlist in playlists)
                                ListTile(
                                  leading: const Icon(Icons.playlist_play),
                                  title: Text(
                                    playlist.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  trailing: busyIds
                                          .contains('local_${playlist.id}')
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : (localMemberIds.contains(playlist.id)
                                          ? Icon(
                                              Icons.check_circle_rounded,
                                              key: ValueKey(
                                                'playlist_checked_${playlist.id}',
                                              ),
                                              color: checkedColor,
                                            )
                                          : Icon(
                                              Icons.add_circle_outline_rounded,
                                              color: theme
                                                  .colorScheme.onSurfaceVariant,
                                            )),
                                  onTap: () async {
                                    final busyKey = 'local_${playlist.id}';
                                    if (busyIds.contains(busyKey)) return;
                                    final isInPlaylist =
                                        localMemberIds.contains(playlist.id);
                                    setSheetState(() => busyIds.add(busyKey));
                                    try {
                                      final playlistRepo =
                                          ref.read(playlistRepositoryProvider);
                                      if (isInPlaylist) {
                                        await playlistRepo
                                            .removeSongFromPlaylistByIds(
                                          playlist.id,
                                          [
                                            song.id,
                                            ...alternateSongIdsFor(song.id),
                                          ],
                                        );
                                      } else {
                                        await _ensureSongPersisted(ref, song);
                                        await playlistRepo.addSongToPlaylist(
                                          playlist.id,
                                          song.id,
                                        );
                                      }
                                      ref.invalidate(
                                        songPlaylistIdsProvider(song.id),
                                      );
                                      ref.invalidate(
                                        playlistWithSongsProvider(playlist.id),
                                      );
                                      ref.invalidate(
                                        playlistSongCountProvider(playlist.id),
                                      );
                                      if (rootContext.mounted) {
                                        ScaffoldMessenger.of(rootContext)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              isInPlaylist
                                                  ? (isVi
                                                      ? 'Đã xóa khỏi "${playlist.name}"'
                                                      : 'Removed from "${playlist.name}"')
                                                  : (isVi
                                                      ? 'Đã thêm vào "${playlist.name}"'
                                                      : 'Added to "${playlist.name}"'),
                                            ),
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      if (rootContext.mounted) {
                                        ScaffoldMessenger.of(rootContext)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              _friendlyError(e, isVi),
                                            ),
                                          ),
                                        );
                                      }
                                    } finally {
                                      if (sheetContext.mounted) {
                                        setSheetState(
                                          () => busyIds.remove(busyKey),
                                        );
                                      }
                                    }
                                  },
                                ),
                            ],
                          );
                        },
                      ),
                    ],
                  );
                }

                return SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                isVi ? 'Thêm vào playlist' : 'Add to Playlist',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(sheetContext).pop(),
                              child: Text(isVi ? 'Xong' : 'Done'),
                            ),
                          ],
                        ),
                      ),
                          if (showYtmSection) ...[
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                              child: Text(
                                isVi
                                    ? 'Playlist YouTube Music'
                                    : 'YouTube Music Playlists',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ),
                            ListTile(
                              leading: Icon(
                                Icons.add_circle_outline_rounded,
                                color: theme.colorScheme.primary,
                              ),
                              title: Text(
                                isVi
                                    ? 'Tạo playlist YTM'
                                    : 'Create YTM Playlist',
                              ),
                              subtitle: Text(
                                isVi
                                    ? 'Tạo playlist mới và thêm bài này'
                                    : 'Create a new playlist and add this track',
                              ),
                              onTap: () {
                                Navigator.of(sheetContext).pop();
                                _showCreateYtmPlaylistAndAddDialog(
                                  rootContext,
                                  ref,
                                  song,
                                  videoId,
                                );
                              },
                            ),
                            ref.watch(ytmUserPlaylistsProvider).when(
                                  loading: () => const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 16),
                                    child: Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  ),
                                  error: (e, _) => Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    child: Text(
                                      _friendlyError(e, isVi),
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: theme.colorScheme.error,
                                      ),
                                    ),
                                  ),
                                  data: (ytmPlaylists) {
                                    final editable = ytmPlaylists
                                        .where((p) => p.isEditable)
                                        .toList(growable: false);
                                    if (editable.isEmpty) {
                                      return Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 8,
                                        ),
                                        child: Text(
                                          isVi
                                              ? 'Không có playlist YouTube Music nào có thể chỉnh sửa.'
                                              : 'No editable YouTube Music playlists found.',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                            color: theme
                                                .colorScheme.onSurfaceVariant,
                                          ),
                                        ),
                                      );
                                    }
                                    return Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        for (final ytmPlaylist in editable)
                                          Consumer(
                                            builder: (rowCtx, rowRef, _) {
                                              final tracksAsync = rowRef.watch(
                                                ytmPlaylistTracksProvider(
                                                  ytmPlaylist.browseId,
                                                ),
                                              );
                                              final tracks =
                                                  tracksAsync.asData?.value;
                                              final isInYtmPlaylist = tracks !=
                                                      null &&
                                                  tracks.any(
                                                    (t) =>
                                                        YtmLikedStateNotifier
                                                            .videoIdForSong(
                                                          t,
                                                        ) ==
                                                        videoId,
                                                  );
                                              final busyKey =
                                                  'ytm_${ytmPlaylist.id}';
                                              final isBusy =
                                                  busyIds.contains(busyKey);
                                              Widget trailing;
                                              if (isBusy) {
                                                trailing = const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                );
                                              } else if (isInYtmPlaylist) {
                                                trailing = Icon(
                                                  Icons.check_circle_rounded,
                                                  key: ValueKey(
                                                    'ytm_playlist_checked_${ytmPlaylist.id}',
                                                  ),
                                                  color: checkedColor,
                                                );
                                              } else if (tracksAsync
                                                      .isLoading &&
                                                  tracks == null) {
                                                trailing = const SizedBox(
                                                  width: 16,
                                                  height: 16,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 1.5,
                                                  ),
                                                );
                                              } else {
                                                trailing = Icon(
                                                  Icons
                                                      .add_circle_outline_rounded,
                                                  color: theme.colorScheme
                                                      .onSurfaceVariant,
                                                );
                                              }
                                              return ListTile(
                                                leading: ArtworkImage(
                                                  artworkPath:
                                                      ytmPlaylist.thumbnailUrl,
                                                  size: 40,
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                title: Text(
                                                  ytmPlaylist.title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                subtitle: (ytmPlaylist
                                                                .songCountText ??
                                                            ytmPlaylist
                                                                .subtitle)
                                                        .isNotEmpty
                                                    ? Text(
                                                        ytmPlaylist
                                                                .songCountText ??
                                                            ytmPlaylist
                                                                .subtitle,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      )
                                                    : null,
                                                trailing: trailing,
                                                onTap: () async {
                                                  if (isBusy) return;
                                                  setSheetState(
                                                    () => busyIds.add(busyKey),
                                                  );
                                                  try {
                                                    final actions = rowRef.read(
                                                      ytmLibraryActionsProvider,
                                                    );
                                                    if (isInYtmPlaylist) {
                                                      await actions
                                                          .removeTrackFromYtmPlaylist(
                                                        playlistId:
                                                            ytmPlaylist.id,
                                                        videoId: videoId,
                                                      );
                                                    } else {
                                                      await actions
                                                          .addTracksToYtmPlaylist(
                                                        playlistId:
                                                            ytmPlaylist.id,
                                                        videoIds: [videoId],
                                                      );
                                                    }
                                                    rowRef.invalidate(
                                                      ytmPlaylistTracksProvider(
                                                        ytmPlaylist.browseId,
                                                      ),
                                                    );
                                                    if (rootContext.mounted) {
                                                      ScaffoldMessenger.of(
                                                        rootContext,
                                                      ).showSnackBar(
                                                        SnackBar(
                                                          content: Text(
                                                            isInYtmPlaylist
                                                                ? (isVi
                                                                    ? 'Đã xóa khỏi "${ytmPlaylist.title}"'
                                                                    : 'Removed from "${ytmPlaylist.title}"')
                                                                : (isVi
                                                                    ? 'Đã thêm vào "${ytmPlaylist.title}"'
                                                                    : 'Added to "${ytmPlaylist.title}"'),
                                                          ),
                                                        ),
                                                      );
                                                    }
                                                  } catch (e) {
                                                    if (rootContext.mounted) {
                                                      ScaffoldMessenger.of(
                                                        rootContext,
                                                      ).showSnackBar(
                                                        SnackBar(
                                                          content: Text(
                                                            isInYtmPlaylist
                                                                ? (isVi
                                                                    ? 'Không thể xóa khỏi "${ytmPlaylist.title}". ${_friendlyError(e, true)}'
                                                                    : 'Could not remove from "${ytmPlaylist.title}". ${_friendlyError(e, false)}')
                                                                : (isVi
                                                                    ? 'Không thể thêm vào "${ytmPlaylist.title}". ${_friendlyError(e, true)}'
                                                                    : 'Could not add to "${ytmPlaylist.title}". ${_friendlyError(e, false)}'),
                                                          ),
                                                        ),
                                                      );
                                                    }
                                                  } finally {
                                                    if (sheetContext.mounted) {
                                                      setSheetState(
                                                        () => busyIds
                                                            .remove(busyKey),
                                                      );
                                                    }
                                                  }
                                                },
                                              );
                                            },
                                          ),
                                      ],
                                    );
                                  },
                                ),
                          ],
                          buildLocalSection(),
                        ],
                      ),
                    );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _showCreateLocalPlaylistAndAddDialog(
    BuildContext sheetContext,
    BuildContext rootContext,
    WidgetRef ref,
    Song song,
  ) async {
    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final nameController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var isSubmitting = false;

    try {
      await showDialog<void>(
        context: sheetContext,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              title: Text(
                isVi ? 'Tạo playlist trên máy' : 'Create Local Playlist',
              ),
              content: Form(
                key: formKey,
                child: TextFormField(
                  controller: nameController,
                  autofocus: true,
                  enabled: !isSubmitting,
                  decoration: InputDecoration(
                    labelText: isVi ? 'Tên playlist' : 'Playlist Name',
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return isVi
                          ? 'Vui lòng nhập tên playlist'
                          : 'Please enter a playlist name';
                    }
                    return null;
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: Text(isVi ? 'Hủy' : 'Cancel'),
                ),
                FilledButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          setDialogState(() => isSubmitting = true);
                          final name = nameController.text.trim();
                          try {
                            await _ensureSongPersisted(ref, song);
                            final playlistRepo =
                                ref.read(playlistRepositoryProvider);
                            final id =
                                await playlistRepo.createPlaylist(name: name);
                            await playlistRepo.addSongToPlaylist(id, song.id);
                            ref.invalidate(playlistsProvider);
                            ref.invalidate(songPlaylistIdsProvider(song.id));
                            ref.invalidate(playlistWithSongsProvider(id));
                            ref.invalidate(playlistSongCountProvider(id));
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop();
                            }
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isVi
                                        ? 'Đã tạo "$name" và thêm "${song.title}"'
                                        : 'Created "$name" and added "${song.title}"',
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (dialogContext.mounted) {
                              setDialogState(() => isSubmitting = false);
                            }
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(
                                SnackBar(
                                  content: Text(_friendlyError(e, isVi)),
                                ),
                              );
                            }
                          }
                        },
                  child: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(isVi ? 'Tạo' : 'Create'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      nameController.dispose();
    }
  }

  Future<void> _showCreateYtmPlaylistAndAddDialog(
    BuildContext rootContext,
    WidgetRef ref,
    Song song,
    String videoId,
  ) async {
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    var isSubmitting = false;

    try {
      await showDialog<void>(
        context: rootContext,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              title: const Text('Create YTM Playlist'),
              content: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: nameController,
                        autofocus: true,
                        enabled: !isSubmitting,
                        decoration: const InputDecoration(labelText: 'Title'),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter a playlist title';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: descriptionController,
                        enabled: !isSubmitting,
                        decoration: const InputDecoration(
                          labelText: 'Description (Optional)',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          if (!formKey.currentState!.validate()) return;
                          setDialogState(() => isSubmitting = true);
                          final title = nameController.text.trim();
                          final description = descriptionController.text.trim();
                          try {
                            await ref
                                .read(ytmLibraryActionsProvider)
                                .createYtmPlaylist(
                                  title: title,
                                  description: description,
                                  videoIds: [videoId],
                                );
                            if (dialogContext.mounted) {
                              Navigator.of(dialogContext).pop();
                            }
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Created "$title" and added "${song.title}"',
                                  ),
                                ),
                              );
                            }
                          } catch (e) {
                            if (dialogContext.mounted) {
                              setDialogState(() => isSubmitting = false);
                            }
                            if (rootContext.mounted) {
                              final isVi =
                                  ref.read(appStringsProvider).language ==
                                      AppLanguage.vi;
                              ScaffoldMessenger.of(rootContext).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    isVi
                                        ? 'Không thể tạo playlist YTM. ${_friendlyError(e, true)}'
                                        : 'Could not create YTM playlist. ${_friendlyError(e, false)}',
                                  ),
                                ),
                              );
                            }
                          }
                        },
                  child: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Create'),
                ),
              ],
            );
          },
        ),
      );
    } finally {
      nameController.dispose();
      descriptionController.dispose();
    }
  }
}

class _ImmersiveFrostedSurface extends StatelessWidget {
  const _ImmersiveFrostedSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    this.padding = EdgeInsets.zero,
    this.accentTint,
    this.transitionDuration = Duration.zero,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry padding;
  final Color? accentTint;
  final Duration transitionDuration;

  @override
  Widget build(BuildContext context) {
    final tint = accentTint ?? Colors.white;
    final topColor = Color.alphaBlend(
      tint.withValues(alpha: 0.10),
      Colors.white.withValues(alpha: 0.13),
    );
    final bottomColor = Color.alphaBlend(
      tint.withValues(alpha: 0.08),
      Colors.black.withValues(alpha: 0.24),
    );
    final borderColor = Color.lerp(
          Colors.white.withValues(alpha: 0.18),
          tint.withValues(alpha: 0.34),
          0.35,
        ) ??
        Colors.white.withValues(alpha: 0.20);

    return ClipRRect(
      borderRadius: borderRadius,
      child: AnimatedContainer(
        duration: transitionDuration,
        curve: AppMotion.standard,
        padding: padding,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [topColor, bottomColor],
          ),
          borderRadius: borderRadius,
          border: Border.all(
            color: borderColor,
            width: 1,
          ),
        ),
        child: child,
      ),
    );
  }
}

class _ImmersiveCircleButton extends StatelessWidget {
  const _ImmersiveCircleButton({
    super.key,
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
    final hitSize = math.max(48.0, size);
    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: hitSize,
              height: hitSize,
              child: Center(
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: fillColor ?? Colors.white.withValues(alpha: 0.14),
                    border: Border.all(
                      color:
                          borderColor ?? Colors.white.withValues(alpha: 0.18),
                    ),
                  ),
                  child: Icon(icon, size: iconSize, color: iconColor),
                ),
              ),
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
    super.key,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.isActive = false,
    this.duration = const Duration(milliseconds: 140),
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final bool isActive;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isActive,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: onTap,
            child: AnimatedContainer(
              duration: duration,
              curve: AppMotion.standard,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              decoration: BoxDecoration(
                color: isActive
                    ? Colors.white.withValues(alpha: 0.24)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(24),
                border: isActive
                    ? Border.all(
                        color: Colors.white.withValues(alpha: 0.24),
                        width: 0.9,
                      )
                    : null,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  child,
                  const SizedBox(height: 3),
                  AnimatedContainer(
                    duration: duration,
                    curve: AppMotion.standard,
                    width: isActive ? 14 : 4,
                    height: 3,
                    decoration: BoxDecoration(
                      color: isActive ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(2),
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

/// Isolated widget for rendering playback scrubber and timestamps.
/// Only this widget listens to 5Hz position ticks, keeping the rest of PlayerScreen static.
class PlayerProgressBar extends ConsumerStatefulWidget {
  const PlayerProgressBar({
    super.key,
    this.accentColor,
    this.immersiveLight = false,
    this.compact = false,
  });

  final Color? accentColor;
  final bool immersiveLight;
  final bool compact;

  @override
  ConsumerState<PlayerProgressBar> createState() => _PlayerProgressBarState();
}

class _PlayerProgressBarState extends ConsumerState<PlayerProgressBar> {
  bool _isDragging = false;
  double _dragValue = 0.0;

  @override
  Widget build(BuildContext context) {
    final progressAsync = ref.watch(playbackProgressProvider);
    final abLoop = ref.watch(abLoopProvider).asData?.value ?? const ABLoopState();
    final sponsorSegments =
        ref.watch(currentSponsorSegmentsProvider).asData?.value ?? const [];
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final activeTrackColor = widget.immersiveLight
        ? Colors.white
        : (widget.accentColor ??
            (isDark ? Colors.white : theme.colorScheme.primary));
    final inactiveTrackColor = widget.immersiveLight
        ? Colors.white.withValues(alpha: 0.24)
        : theme.colorScheme.onSurface.withValues(alpha: 0.14);
    final timestampColor = widget.immersiveLight
        ? Colors.white.withValues(alpha: 0.74)
        : theme.colorScheme.onSurfaceVariant;

    final position = progressAsync.asData?.value.position ?? Duration.zero;
    final duration = progressAsync.asData?.value.duration ?? Duration.zero;

    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 0;
    final posMs = position.inMilliseconds.clamp(0, maxMs).toDouble();
    final durMs =
        duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;

    final sliderValue =
        (_isDragging ? _dragValue : posMs).clamp(0.0, durMs).toDouble();
    final displayedPosition = _isDragging
        ? Duration(milliseconds: sliderValue.round())
        : position;

    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: widget.immersiveLight ? 3.5 : 4,
        activeTrackColor: activeTrackColor,
        inactiveTrackColor: inactiveTrackColor,
        thumbColor: activeTrackColor,
        overlayColor: activeTrackColor.withValues(alpha: 0.16),
        thumbShape: RoundSliderThumbShape(
          enabledThumbRadius: widget.immersiveLight
              ? (widget.compact ? 6.0 : 7.0)
              : 6.5,
        ),
        overlayShape: RoundSliderOverlayShape(
          overlayRadius: widget.compact ? 11 : 15,
        ),
        trackShape: const RoundedRectSliderTrackShape(),
      ),
      child: Slider(
        value: sliderValue,
        max: durMs,
        onChangeStart: (v) {
          setState(() {
            _isDragging = true;
            _dragValue = v;
          });
        },
        onChanged: (v) {
          setState(() {
            _isDragging = true;
            _dragValue = v;
          });
        },
        onChangeEnd: (v) {
          final target = Duration(milliseconds: v.round());
          setState(() {
            _isDragging = false;
            _dragValue = v;
          });
          playerSvc.seek(target);
        },
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: widget.compact ? 16.0 : 20.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              widget.compact ? SizedBox(height: 28, child: slider) : slider,
              if (duration > Duration.zero &&
                  (sponsorSegments.isNotEmpty || abLoop.hasStart))
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _ProgressOverlayPainter(
                        durationMs: durMs,
                        trackHeight: widget.immersiveLight ? 3.5 : 4.0,
                        horizontalInset: widget.compact ? 11.0 : 15.0,
                        sponsorSegments: sponsorSegments,
                        abLoop: abLoop,
                        abColor: activeTrackColor,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatDuration(displayedPosition),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: FontWeight.w600,
                    color: timestampColor,
                  ),
                ),
                if (abLoop.hasStart)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => abLoop.isActive
                        ? playerSvc.clearABLoop()
                        : playerSvc.toggleABLoopStep(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: activeTrackColor.withValues(alpha: 0.22),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: activeTrackColor.withValues(alpha: 0.55),
                          width: 0.8,
                        ),
                      ),
                      child: Text(
                        abLoop.isActive
                            ? 'A ${_formatDuration(abLoop.start!)} – B ${_formatDuration(abLoop.end!)}'
                            : 'A ${_formatDuration(abLoop.start!)}…',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: activeTrackColor,
                        ),
                      ),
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

class _ProgressOverlayPainter extends CustomPainter {
  const _ProgressOverlayPainter({
    required this.durationMs,
    required this.trackHeight,
    required this.horizontalInset,
    required this.sponsorSegments,
    required this.abLoop,
    required this.abColor,
  });

  final double durationMs;
  final double trackHeight;
  final double horizontalInset;
  final List<SponsorSegment> sponsorSegments;
  final ABLoopState abLoop;
  final Color abColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (durationMs <= 0) return;
    final trackWidth = size.width - (horizontalInset * 2);
    if (trackWidth <= 0) return;
    final centerY = size.height / 2;
    final halfH = trackHeight / 2;

    if (sponsorSegments.isNotEmpty) {
      final sponsorPaint = Paint()
        ..color = Colors.amberAccent.withValues(alpha: 0.65)
        ..style = PaintingStyle.fill;
      for (final seg in sponsorSegments) {
        final startFrac = (seg.start.inMilliseconds / durationMs).clamp(0.0, 1.0);
        final endFrac = (seg.end.inMilliseconds / durationMs).clamp(0.0, 1.0);
        if (endFrac <= startFrac) continue;
        final rect = Rect.fromLTRB(
          horizontalInset + (trackWidth * startFrac),
          centerY - halfH,
          horizontalInset + (trackWidth * endFrac),
          centerY + halfH,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(halfH)),
          sponsorPaint,
        );
      }
    }

    if (abLoop.hasStart) {
      final startFrac =
          (abLoop.start!.inMilliseconds / durationMs).clamp(0.0, 1.0);
      final startX = horizontalInset + (trackWidth * startFrac);
      final tickPaint = Paint()
        ..color = abColor
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round;

      if (abLoop.isActive) {
        final endFrac =
            (abLoop.end!.inMilliseconds / durationMs).clamp(0.0, 1.0);
        final endX = horizontalInset + (trackWidth * endFrac);
        final spanPaint = Paint()
          ..color = abColor.withValues(alpha: 0.45)
          ..style = PaintingStyle.fill;
        canvas.drawRect(
          Rect.fromLTRB(startX, centerY - (halfH + 1.5), endX, centerY + (halfH + 1.5)),
          spanPaint,
        );
        canvas.drawLine(
          Offset(endX, centerY - (halfH + 5)),
          Offset(endX, centerY + (halfH + 5)),
          tickPaint,
        );
      }

      canvas.drawLine(
        Offset(startX, centerY - (halfH + 5)),
        Offset(startX, centerY + (halfH + 5)),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProgressOverlayPainter oldDelegate) {
    return oldDelegate.durationMs != durationMs ||
        oldDelegate.abLoop != abLoop ||
        oldDelegate.sponsorSegments != sponsorSegments ||
        oldDelegate.abColor != abColor;
  }
}
