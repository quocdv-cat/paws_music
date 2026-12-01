import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/animation/smooth_playback_position.dart';
import '../../../core/l10n/app_strings.dart';
import '../../../models/song.dart';
import '../../../providers/lyrics_provider.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../lyrics/widgets/lyrics_motion_engine.dart';

/// Embedded lyrics tab inside [PlayerScreen], matching the translucent frosted
/// karaoke layout with vertical edge fade and stacked quick-action pills.
class PlayerLyricsTab extends ConsumerStatefulWidget {
  const PlayerLyricsTab({
    super.key,
    required this.song,
    required this.accentColor,
    required this.onOpenFullLyrics,
    this.enableAnimation = true,
    this.reduceMotion = false,
    this.glowIntensity = 0.75,
    this.animationSpeed = 1.0,
  });

  final Song song;
  final Color accentColor;
  final VoidCallback onOpenFullLyrics;
  final bool enableAnimation;
  final bool reduceMotion;
  final double glowIntensity;
  final double animationSpeed;

  @override
  ConsumerState<PlayerLyricsTab> createState() => _PlayerLyricsTabState();
}

class _PlayerLyricsTabState extends ConsumerState<PlayerLyricsTab> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  bool _karaokeFocusMode = true;
  bool _isFetchingOnline = false;

  Future<void> _fetchFromLrcLib(bool isVi) async {
    if (_isFetchingOnline) return;
    HapticFeedback.selectionClick();
    setState(() => _isFetchingOnline = true);
    try {
      final repo = ref.read(lyricsRepositoryProvider);
      final parsed = await repo.fetchAndCacheFromLrcLib(widget.song);
      ref.invalidate(songLyricsProvider(widget.song));
      ref.invalidate(currentSongLyricsProvider);
      if (!mounted) return;
      final message = parsed != null
          ? (isVi
              ? 'Đã tải lời bài hát từ LrcLib (${parsed.isSynced ? 'Đồng bộ' : 'Thường'})'
              : 'Lyrics loaded from LrcLib (${parsed.isSynced ? 'Synced' : 'Plain'})')
          : (isVi
              ? 'Không tìm thấy lời cho "${widget.song.title}"'
              : 'No lyrics found on LrcLib for "${widget.song.title}"');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('LrcLib error: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isFetchingOnline = false);
      }
    }
  }

  void _toggleFocusMode() {
    HapticFeedback.selectionClick();
    setState(() => _karaokeFocusMode = !_karaokeFocusMode);
  }

  @override
  Widget build(BuildContext context) {
    final lyricsAsync = ref.watch(songLyricsProvider(widget.song));
    final delayMs = ref.watch(lyricsDelayMsProvider);
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final effectiveReduceMotion =
        widget.reduceMotion || MediaQuery.disableAnimationsOf(context);

    return Stack(
      fit: StackFit.expand,
      children: [
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            return const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: [0.0, 0.10, 0.86, 1.0],
              colors: [
                Colors.transparent,
                Colors.white,
                Colors.white,
                Colors.transparent,
              ],
            ).createShader(bounds);
          },
          child: lyricsAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(
                color: Colors.white70,
                strokeWidth: 2.5,
              ),
            ),
            error: (e, _) => _buildEmptyOrError(
              context,
              isVi: isVi,
              message: isVi
                  ? 'Không thể tải lời bài hát'
                  : 'Unable to load lyrics',
            ),
            data: (lyrics) {
              if (lyrics == null || lyrics.isEmpty) {
                return _buildEmptyOrError(
                  context,
                  isVi: isVi,
                  message: isVi
                      ? 'Chưa có lời bài hát'
                      : 'No lyrics available yet',
                );
              }

              return SmoothPlaybackPositionScope(
                builder: (context, positionController) {
                  return LyricsMotionEngine(
                    lyrics: lyrics,
                    positionController: positionController,
                    delayMs: delayMs,
                    trackDuration: widget.song.duration > 0
                        ? Duration(milliseconds: widget.song.duration)
                        : null,
                    accentColor: widget.accentColor,
                    enableAnimation: widget.enableAnimation,
                    reduceMotion: effectiveReduceMotion,
                    glowIntensity: widget.glowIntensity,
                    animationSpeed: widget.animationSpeed,
                    karaokeFocusMode: _karaokeFocusMode,
                    immersiveLightText: true,
                    padding: const EdgeInsets.fromLTRB(24, 34, 78, 84),
                    syncPillLabel: isVi ? 'Đồng bộ' : 'Sync',
                    syncPillBottomOffset: 16,
                    syncPillAlignment: Alignment.bottomLeft,
                    onTapLine: lyrics.isSynced
                        ? (line) {
                            ref
                                .read(audioPlayerServiceProvider)
                                .seek(line.timestamp);
                          }
                        : null,
                  );
                },
              );
            },
          ),
        ),

        // Stacked circular frosted quick buttons anchored near bottom-right
        Positioned(
          right: 16,
          bottom: 14,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _FrostedActionCircle(
                icon: _isFetchingOnline
                    ? Icons.hourglass_top_rounded
                    : Icons.format_quote_rounded,
                tooltip: isVi ? 'Tìm lời từ LrcLib' : 'Refetch from LrcLib',
                isActive: _isFetchingOnline,
                enableBlur:
                    !_isTestEnv && widget.enableAnimation && !effectiveReduceMotion,
                onTap: _isFetchingOnline ? null : () => _fetchFromLrcLib(isVi),
              ),
              const SizedBox(height: 10),
              _FrostedActionCircle(
                icon: Icons.translate_rounded,
                tooltip: isVi
                    ? 'Đổi chế độ hiển thị lời'
                    : 'Toggle karaoke focus view',
                isActive: !_karaokeFocusMode,
                enableBlur:
                    !_isTestEnv && widget.enableAnimation && !effectiveReduceMotion,
                onTap: _toggleFocusMode,
              ),
              const SizedBox(height: 10),
              _FrostedActionCircle(
                icon: Icons.mic_none_rounded,
                tooltip: isVi ? 'Mở toàn màn hình lời' : 'Open full lyrics',
                enableBlur:
                    !_isTestEnv && widget.enableAnimation && !effectiveReduceMotion,
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onOpenFullLyrics();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyOrError(
    BuildContext context, {
    required bool isVi,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 78, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 40,
              color: Colors.white.withValues(alpha: 0.65),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 14),
            FilledButton.tonalIcon(
              onPressed:
                  _isFetchingOnline ? null : () => _fetchFromLrcLib(isVi),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.16),
                foregroundColor: Colors.white,
              ),
              icon: _isFetchingOnline
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.cloud_download_outlined, size: 18),
              label: Text(
                _isFetchingOnline
                    ? (isVi ? 'Đang tìm...' : 'Searching...')
                    : (isVi ? 'Tìm trên LrcLib' : 'Search LrcLib'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrostedActionCircle extends StatelessWidget {
  const _FrostedActionCircle({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isActive = false,
    this.enableBlur = true,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool isActive;
  final bool enableBlur;

  @override
  Widget build(BuildContext context) {
    Widget circle = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isActive
            ? Colors.white.withValues(alpha: 0.28)
            : Colors.white.withValues(alpha: 0.16),
        border: Border.all(
          color: isActive
              ? Colors.white.withValues(alpha: 0.45)
              : Colors.white.withValues(alpha: 0.22),
          width: 0.9,
        ),
      ),
      child: Icon(
        icon,
        size: 20,
        color: Colors.white.withValues(alpha: onTap == null ? 0.55 : 0.95),
      ),
    );

    if (enableBlur) {
      circle = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: circle,
      );
    }

    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: ClipOval(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: circle,
            ),
          ),
        ),
      ),
    );
  }
}
