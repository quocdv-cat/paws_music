import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../core/animation/app_motion.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../core/services/audio/audio_player_service.dart';
import '../../../core/services/diagnostics/app_logger.dart';
import '../../../core/services/youtube/youtube_music_service.dart';
import '../../../core/services/youtube/youtube_stream_proxy.dart';
import '../../../models/song.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';

/// Seam interface wrapping video playback so widget tests can substitute a
/// deterministic fake without requiring a native platform texture view.
abstract class VideoOverlayController {
  Future<void> initialize();
  Future<void> setVolume(double volume);
  Future<void> setLooping(bool looping);
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(Duration position);
  Duration get position;
  bool get isPlaying;
  bool get isInitialized;
  double get aspectRatio;
  Widget buildView(BuildContext context);
  Future<void> dispose();
}

typedef VideoStreamResolver = Future<ResolvedVideoStream?> Function(
  String videoId,
);
typedef VideoStreamResolverWithHeight = Future<ResolvedVideoStream?> Function(
  String videoId, {
  int maxHeight,
  bool forceRefresh,
});
typedef VideoControllerFactory = VideoOverlayController Function(
  ResolvedVideoStream stream,
);
typedef VideoSurfaceBuilder = Widget Function(
  BuildContext context,
  VideoOverlayController controller,
);
typedef EnterPipCallback = Future<bool> Function();

class _PlatformVideoOverlayController implements VideoOverlayController {
  _PlatformVideoOverlayController(
    Uri uri, {
    Map<String, String> httpHeaders = const {},
  }) : _controller = VideoPlayerController.networkUrl(
          uri,
          httpHeaders: httpHeaders,
          viewType: Platform.isAndroid
              ? VideoViewType.platformView
              : VideoViewType.textureView,
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
        );

  final VideoPlayerController _controller;

  @override
  Future<void> initialize() => _controller.initialize();

  @override
  Future<void> setVolume(double volume) => _controller.setVolume(volume);

  @override
  Future<void> setLooping(bool looping) => _controller.setLooping(looping);

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> seekTo(Duration position) => _controller.seekTo(position);

  @override
  Duration get position => _controller.value.position;

  @override
  bool get isPlaying => _controller.value.isPlaying;

  @override
  bool get isInitialized => _controller.value.isInitialized;

  @override
  double get aspectRatio {
    final ratio = _controller.value.aspectRatio;
    return (ratio.isFinite && ratio > 0) ? ratio : (16 / 9);
  }

  @override
  Widget buildView(BuildContext context) {
    final size = _controller.value.size;
    if (size.width > 0 && size.height > 0) {
      return FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: VideoPlayer(_controller),
        ),
      );
    }
    return AspectRatio(
      aspectRatio: aspectRatio,
      child: VideoPlayer(_controller),
    );
  }

  @override
  Future<void> dispose() => _controller.dispose();
}

enum _VideoOverlayStatus { loading, playing, error }

/// In-place muted music video overlay synced to [AudioPlayerService].
///
/// Audio playback remains solely owned by [AudioPlayerService] so queue, EQ,
/// DSP effects, SponsorBlock, and background audio continue uninterrupted.
class MusicVideoOverlay extends ConsumerStatefulWidget {
  const MusicVideoOverlay({
    super.key,
    required this.song,
    required this.accentColor,
    required this.onCloseVideo,
    this.reduceMotion = false,
    this.compact = false,
    this.videoStreamResolver,
    this.fallbackVideoStreamResolver,
    this.videoControllerFactory,
    this.videoSurfaceBuilder,
    this.onEnterPip,
    this.pipSupportedOverride,
    this.audioPlayerServiceOverride,
  });

  final Song song;
  final Color accentColor;
  final VoidCallback onCloseVideo;
  final bool reduceMotion;
  final bool compact;
  final VideoStreamResolver? videoStreamResolver;
  final VideoStreamResolverWithHeight? fallbackVideoStreamResolver;
  final VideoControllerFactory? videoControllerFactory;
  final VideoSurfaceBuilder? videoSurfaceBuilder;
  final EnterPipCallback? onEnterPip;
  final bool? pipSupportedOverride;
  final AudioPlayerService? audioPlayerServiceOverride;

  static const MethodChannel _deviceInfoChannel =
      MethodChannel('com.example.paws_music/device_info');
  static const Duration syncDriftThreshold = Duration(milliseconds: 800);
  static const Duration syncCheckInterval = Duration(seconds: 1);

  @override
  ConsumerState<MusicVideoOverlay> createState() => _MusicVideoOverlayState();
}

class _MusicVideoOverlayState extends ConsumerState<MusicVideoOverlay>
    with SingleTickerProviderStateMixin {
  _VideoOverlayStatus _status = _VideoOverlayStatus.loading;
  String? _errorDetail;
  VideoOverlayController? _controller;
  YouTubeCancelToken? _cancelToken;
  StreamSubscription<PlayerStateModel>? _playerSub;
  Timer? _syncTimer;
  Timer? _controlsHideTimer;
  bool _controlsVisible = true;
  bool _isSyncSeeking = false;
  bool _pipSupported = false;
  bool _isDisposed = false;
  int _loadGeneration = 0;

  late final AnimationController _shimmerController;

  AudioPlayerService get _playerService =>
      widget.audioPlayerServiceOverride ?? ref.read(audioPlayerServiceProvider);

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    if (!widget.reduceMotion) {
      _shimmerController.repeat(reverse: true);
    }
    _checkPipSupport();
    _bindPlayerStream();
    _loadVideoForCurrentSong();
  }

  @override
  void didUpdateWidget(covariant MusicVideoOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reduceMotion != widget.reduceMotion) {
      if (widget.reduceMotion) {
        _shimmerController.stop();
        _shimmerController.value = 0.35;
      } else if (_status == _VideoOverlayStatus.loading) {
        _shimmerController.repeat(reverse: true);
      }
    }
    if (oldWidget.pipSupportedOverride != widget.pipSupportedOverride) {
      _checkPipSupport();
    }
    if (oldWidget.audioPlayerServiceOverride !=
        widget.audioPlayerServiceOverride) {
      _bindPlayerStream();
    }
    if (oldWidget.song.id != widget.song.id ||
        oldWidget.song.filePath != widget.song.filePath) {
      _loadVideoForCurrentSong();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _loadGeneration++;
    _cancelToken?.cancel();
    _cancelToken = null;
    _syncTimer?.cancel();
    _syncTimer = null;
    _controlsHideTimer?.cancel();
    _controlsHideTimer = null;
    _playerSub?.cancel();
    _playerSub = null;
    _shimmerController.dispose();
    _disposeController();
    super.dispose();
  }

  Future<void> _checkPipSupport() async {
    final override = widget.pipSupportedOverride;
    if (override != null) {
      if (mounted && _pipSupported != override) {
        setState(() => _pipSupported = override);
      } else {
        _pipSupported = override;
      }
      return;
    }
    try {
      final supported = await MusicVideoOverlay._deviceInfoChannel
              .invokeMethod<bool>('isPictureInPictureSupported') ??
          false;
      if (mounted && !_isDisposed && _pipSupported != supported) {
        setState(() => _pipSupported = supported);
      }
    } catch (_) {
      if (mounted && !_isDisposed && _pipSupported) {
        setState(() => _pipSupported = false);
      }
    }
  }

  void _bindPlayerStream() {
    _playerSub?.cancel();
    try {
      _playerSub = _playerService.stateStream.listen(_handlePlayerState);
    } catch (_) {
      _playerSub = null;
    }
  }

  void _handlePlayerState(PlayerStateModel state) {
    final ctrl = _controller;
    if (ctrl == null ||
        !ctrl.isInitialized ||
        _status != _VideoOverlayStatus.playing) {
      return;
    }
    if (state.currentSong != null && state.currentSong!.id != widget.song.id) {
      return;
    }
    if (state.isPlaying && !ctrl.isPlaying) {
      unawaited(ctrl.play());
      _scheduleControlsAutoHide();
    } else if (!state.isPlaying && ctrl.isPlaying) {
      unawaited(ctrl.pause());
      _controlsHideTimer?.cancel();
      if (mounted && !_controlsVisible) {
        setState(() => _controlsVisible = true);
      }
    }
  }

  void _disposeController() {
    final prev = _controller;
    _controller = null;
    if (prev != null) {
      unawaited(prev.dispose().catchError((_) {}));
    }
  }

  void _startSyncTimer() {
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(MusicVideoOverlay.syncCheckInterval, (_) {
      unawaited(_syncPositionWithAudio());
    });
  }

  Future<void> _syncPositionWithAudio() async {
    final ctrl = _controller;
    if (_isDisposed ||
        _isSyncSeeking ||
        ctrl == null ||
        !ctrl.isInitialized ||
        _status != _VideoOverlayStatus.playing) {
      return;
    }
    PlayerStateModel audioState;
    try {
      audioState = _playerService.currentState;
    } catch (_) {
      return;
    }
    final audioPos = (audioState.duration == Duration.zero && !audioState.isPlaying)
        ? Duration.zero
        : audioState.position;
    final videoPos = ctrl.position;
    final drift = (videoPos - audioPos).abs();
    if (drift > MusicVideoOverlay.syncDriftThreshold) {
      _isSyncSeeking = true;
      try {
        await ctrl.seekTo(audioPos);
      } catch (_) {
        // Ignore transient seek errors while buffering.
      } finally {
        _isSyncSeeking = false;
      }
    }
  }

  Future<void> _loadVideoForCurrentSong({
    bool forceRefresh = false,
    int maxHeight = 720,
    bool allowDecoderFallback = true,
  }) async {
    final generation = ++_loadGeneration;
    _cancelToken?.cancel();
    final token = YouTubeCancelToken();
    _cancelToken = token;
    _syncTimer?.cancel();
    _controlsHideTimer?.cancel();
    _disposeController();

    final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
    final videoId = YouTubeMusicService.extractVideoId(widget.song.filePath);
    if (videoId == null) {
      if (mounted && !_isDisposed && generation == _loadGeneration) {
        setState(() {
          _status = _VideoOverlayStatus.error;
          _errorDetail = isVi
              ? 'Bài hát này không hỗ trợ phát video.'
              : 'Music video is only available for YouTube Music tracks.';
          _controlsVisible = true;
        });
      }
      return;
    }

    if (mounted && !_isDisposed) {
      setState(() {
        _status = _VideoOverlayStatus.loading;
        _errorDetail = null;
        _controlsVisible = true;
      });
    }
    if (!widget.reduceMotion && !_shimmerController.isAnimating) {
      _shimmerController.repeat(reverse: true);
    }

    try {
      final resolver = widget.videoStreamResolver;
      final fallbackResolver = widget.fallbackVideoStreamResolver;
      Future<ResolvedVideoStream?> resolveStream({
        required int targetMaxHeight,
        required bool refresh,
        YouTubeCancelToken? requestCancelToken,
      }) {
        if (targetMaxHeight <= 360 && fallbackResolver != null) {
          return fallbackResolver(
            videoId,
            maxHeight: targetMaxHeight,
            forceRefresh: refresh,
          );
        }
        if (resolver != null) {
          return resolver(videoId);
        }
        if (fallbackResolver != null) {
          return fallbackResolver(
            videoId,
            maxHeight: targetMaxHeight,
            forceRefresh: refresh,
          );
        }
        return YouTubeMusicService.instance.resolveVideoStreamUrl(
          videoId,
          cancelToken: requestCancelToken,
          maxHeight: targetMaxHeight,
          forceRefresh: refresh,
        );
      }

      final resolved = await resolveStream(
        targetMaxHeight: maxHeight,
        refresh: forceRefresh,
        requestCancelToken: token,
      );

      if (_isDisposed || token.isCancelled || generation != _loadGeneration) {
        return;
      }

      if (resolved == null || resolved.url.trim().isEmpty) {
        setState(() {
          _status = _VideoOverlayStatus.error;
          _errorDetail = isVi
              ? 'Không tìm thấy luồng video cho bài hát này.'
              : 'Video stream is unavailable for this track.';
          _controlsVisible = true;
        });
        _shimmerController.stop();
        return;
      }

      final factory = widget.videoControllerFactory;
      final VideoOverlayController ctrl;
      if (factory != null) {
        ctrl = factory(resolved);
      } else {
        Uri playbackUri = Uri.parse(resolved.url);
        Map<String, String> playbackHeaders = resolved.headers;
        if (!Platform.environment.containsKey('FLUTTER_TEST')) {
          ResolvedAudioStream toProxiedStream(ResolvedVideoStream video) {
            final mime = video.mimeType.trim().isNotEmpty
                ? video.mimeType.trim()
                : 'video/mp4';
            return ResolvedAudioStream(
              url: video.url,
              format: mime == 'video/webm' ? 'webm' : 'mp4',
              bitrateKbps: 0,
              headers: video.headers,
              contentLength: video.contentLength ?? 0,
              mimeType: mime,
              requiresProxy: true,
              expiresAt: video.expiresAt,
            );
          }

          playbackUri = await YouTubeStreamProxy.instance.registerStream(
            key: 'video_$videoId',
            stream: toProxiedStream(resolved),
            onRefreshStream: (_) async {
              if (_isDisposed || token.isCancelled) return null;
              final refreshed = await resolveStream(
                targetMaxHeight: maxHeight,
                refresh: true,
              );
              if (refreshed == null || refreshed.url.trim().isEmpty) {
                return null;
              }
              return toProxiedStream(refreshed);
            },
          );
          playbackHeaders = const {};
        }

        if (_isDisposed || token.isCancelled || generation != _loadGeneration) {
          return;
        }

        ctrl = _PlatformVideoOverlayController(
          playbackUri,
          httpHeaders: playbackHeaders,
        );
      }

      try {
        await ctrl.initialize();
      } on PlatformException catch (e) {
        await ctrl.dispose().catchError((_) {});
        if (allowDecoderFallback &&
            maxHeight > 360 &&
            !_isDisposed &&
            !token.isCancelled &&
            generation == _loadGeneration) {
          unawaited(
            AppLogger.w(
              'Decoder init failed for $videoId at ${maxHeight}p '
              '(${e.code}: ${e.message}); retrying at 360p',
              tag: 'MusicVideoOverlay',
            ),
          );
          if (resolver == null && fallbackResolver == null) {
            YouTubeMusicService.instance.invalidateVideoStreamCache(videoId);
          }
          await _loadVideoForCurrentSong(
            forceRefresh: true,
            maxHeight: 360,
            allowDecoderFallback: false,
          );
          return;
        }
        rethrow;
      }

      if (_isDisposed || token.isCancelled || generation != _loadGeneration) {
        await ctrl.dispose().catchError((_) {});
        return;
      }

      await ctrl.setVolume(0.0);
      await ctrl.setLooping(false);

      PlayerStateModel? audioState;
      try {
        audioState = _playerService.currentState;
      } catch (_) {
        audioState = null;
      }

      final initialPos = (audioState != null &&
              !(audioState.duration == Duration.zero && !audioState.isPlaying) &&
              audioState.position > Duration.zero)
          ? audioState.position
          : Duration.zero;
      if (initialPos > Duration.zero) {
        await ctrl.seekTo(initialPos);
      }
      if (audioState?.isPlaying ?? false) {
        await ctrl.play();
      } else {
        await ctrl.pause();
      }

      if (_isDisposed || token.isCancelled || generation != _loadGeneration) {
        await ctrl.dispose().catchError((_) {});
        return;
      }

      _controller = ctrl;
      _shimmerController.stop();
      setState(() {
        _status = _VideoOverlayStatus.playing;
        _errorDetail = null;
        _controlsVisible = true;
      });
      _startSyncTimer();
      if (audioState?.isPlaying ?? false) {
        _scheduleControlsAutoHide();
      }
    } on YouTubeCancelledException {
      return;
    } catch (e) {
      if (_isDisposed || token.isCancelled || generation != _loadGeneration) {
        return;
      }
      if (widget.videoStreamResolver == null &&
          widget.fallbackVideoStreamResolver == null) {
        YouTubeMusicService.instance.invalidateVideoStreamCache(videoId);
      }
      unawaited(
        AppLogger.w(
          'Failed to load video $videoId (${e.runtimeType})',
          tag: 'MusicVideoOverlay',
        ),
      );
      _shimmerController.stop();
      setState(() {
        _status = _VideoOverlayStatus.error;
        _errorDetail = isVi
            ? 'Không thể tải video nhạc. Vui lòng thử lại.'
            : 'Unable to load music video. Please try again.';
        _controlsVisible = true;
      });
    }
  }

  void _toggleControls() {
    HapticFeedback.selectionClick();
    final nextVisible = !_controlsVisible;
    setState(() => _controlsVisible = nextVisible);
    if (nextVisible) {
      final isPlaying = _controller?.isPlaying ?? false;
      if (isPlaying) {
        _scheduleControlsAutoHide();
      }
    } else {
      _controlsHideTimer?.cancel();
    }
  }

  void _scheduleControlsAutoHide() {
    _controlsHideTimer?.cancel();
    _controlsHideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!mounted || _isDisposed || _status != _VideoOverlayStatus.playing) {
        return;
      }
      if (_controller?.isPlaying ?? false) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  Future<void> _handleEnterPip() async {
    HapticFeedback.selectionClick();
    final callback = widget.onEnterPip;
    try {
      final entered = callback != null
          ? await callback()
          : (await MusicVideoOverlay._deviceInfoChannel
                  .invokeMethod<bool>('enterPictureInPicture') ??
              false);
      if (!entered && mounted) {
        final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isVi
                  ? 'Thiết bị không hỗ trợ Picture-in-Picture.'
                  : 'Picture-in-Picture is unavailable on this device.',
            ),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      final isVi = ref.read(appStringsProvider).language == AppLanguage.vi;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isVi
                ? 'Không thể mở Picture-in-Picture.'
                : 'Could not enter Picture-in-Picture mode.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final borderRadius = BorderRadius.circular(widget.compact ? 16 : 22);

    return ClipRRect(
      key: const ValueKey('music_video_overlay'),
      borderRadius: borderRadius,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0A0A0C),
          borderRadius: borderRadius,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 1,
          ),
        ),
        child: switch (_status) {
          _VideoOverlayStatus.loading => _buildLoadingState(isVi),
          _VideoOverlayStatus.error => _buildErrorState(isVi),
          _VideoOverlayStatus.playing => _buildPlayingState(context, isVi),
        },
      ),
    );
  }

  Widget _buildLoadingState(bool isVi) {
    return Stack(
      key: const ValueKey('music_video_loading'),
      fit: StackFit.expand,
      children: [
        AnimatedBuilder(
          animation: _shimmerController,
          builder: (context, _) {
            final t = widget.reduceMotion ? 0.35 : _shimmerController.value;
            final c1 = Color.lerp(
              const Color(0xFF141418),
              const Color(0xFF23232B),
              t,
            )!;
            final c2 = Color.lerp(
              const Color(0xFF1D1D24),
              const Color(0xFF101014),
              t,
            )!;
            return DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [c1, c2],
                ),
              ),
            );
          },
        ),
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: widget.accentColor,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  isVi ? 'Đang tải video nhạc…' : 'Loading music video…',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: _OverlayIconButton(
            key: const ValueKey('music_video_loading_close_button'),
            icon: Icons.album_rounded,
            label: isVi ? 'Quay lại âm thanh' : 'Back to audio',
            onPressed: widget.onCloseVideo,
          ),
        ),
      ],
    );
  }

  Widget _buildErrorState(bool isVi) {
    return Container(
      key: const ValueKey('music_video_error'),
      color: const Color(0xFF111115),
      padding: EdgeInsets.all(widget.compact ? 14 : 24),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.videocam_off_rounded,
                color: Colors.white70,
                size: 36,
              ),
              const SizedBox(height: 10),
              Text(
                _errorDetail ??
                    (isVi
                        ? 'Video không khả dụng cho bài hát này.'
                        : 'Video is unavailable for this track.'),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  SizedBox(
                    height: 48,
                    child: FilledButton.icon(
                      key: const ValueKey('music_video_retry_button'),
                      onPressed: () =>
                          _loadVideoForCurrentSong(forceRefresh: true),
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: Text(isVi ? 'Thử lại' : 'Retry'),
                    ),
                  ),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton.icon(
                      key: const ValueKey('music_video_back_to_audio_button'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.34),
                        ),
                      ),
                      onPressed: widget.onCloseVideo,
                      icon: const Icon(Icons.album_rounded, size: 18),
                      label: Text(isVi ? 'Âm thanh' : 'Back to Audio'),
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

  Widget _buildPlayingState(BuildContext context, bool isVi) {
    final ctrl = _controller;
    if (ctrl == null) return _buildErrorState(isVi);

    final surface = widget.videoSurfaceBuilder != null
        ? widget.videoSurfaceBuilder!(context, ctrl)
        : ctrl.buildView(context);

    final animDuration = AppMotion.resolveDuration(
      AppMotion.fast,
      reduceMotion: widget.reduceMotion,
    );

    return GestureDetector(
      key: const ValueKey('music_video_surface_tap'),
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: Stack(
        key: const ValueKey('music_video_playing'),
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: Colors.black,
            child: Center(child: surface),
          ),
          IgnorePointer(
            ignoring: !_controlsVisible,
            child: AnimatedOpacity(
              opacity: _controlsVisible ? 1.0 : 0.0,
              duration: animDuration,
              curve: AppMotion.standard,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.35, 1.0],
                    colors: [
                      Colors.black.withValues(alpha: 0.62),
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.25),
                    ],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Row(
                      children: [
                        Container(
                          key: const ValueKey('music_video_sync_badge'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.22),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: widget.accentColor,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isVi ? 'ĐỒNG BỘ' : 'LIVE SYNC',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        if (_pipSupported)
                          _OverlayIconButton(
                            key: const ValueKey('music_video_pip_button'),
                            icon: Icons.picture_in_picture_alt_rounded,
                            label: isVi
                                ? 'Picture-in-Picture'
                                : 'Picture-in-Picture',
                            onPressed: _handleEnterPip,
                          ),
                        if (_pipSupported) const SizedBox(width: 4),
                        _OverlayIconButton(
                          key: const ValueKey('music_video_audio_toggle_button'),
                          icon: Icons.album_rounded,
                          label: isVi
                              ? 'Chuyển sang âm thanh'
                              : 'Switch to audio',
                          onPressed: widget.onCloseVideo,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OverlayIconButton extends StatelessWidget {
  const _OverlayIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 48,
              height: 48,
              child: Center(
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withValues(alpha: 0.72),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.24),
                    ),
                  ),
                  child: Icon(icon, size: 20, color: Colors.white),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
