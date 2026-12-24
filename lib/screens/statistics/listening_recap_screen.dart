import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/animation/app_motion.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../models/song.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/settings_provider.dart';
import '../../repositories/history_repository.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/error_state_view.dart';
import 'statistics_screen.dart';

class ListeningRecapScreen extends ConsumerStatefulWidget {
  const ListeningRecapScreen({super.key});

  static const int totalCards = 5;

  @override
  ConsumerState<ListeningRecapScreen> createState() =>
      _ListeningRecapScreenState();
}

class _ListeningRecapScreenState extends ConsumerState<ListeningRecapScreen> {
  final PageController _pageController = PageController();
  final GlobalKey _shareCardKey = GlobalKey();
  int _currentIndex = 0;
  bool _isSharing = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int target, {required bool reduceMotion}) {
    final clamped = target.clamp(0, ListeningRecapScreen.totalCards - 1);
    if (clamped == _currentIndex) return;
    HapticFeedback.selectionClick();
    if (reduceMotion) {
      _pageController.jumpToPage(clamped);
    } else {
      _pageController.animateToPage(
        clamped,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _handleTapUp(
    TapUpDetails details, {
    required double width,
    required bool reduceMotion,
  }) {
    if (details.localPosition.dx < width * 0.35) {
      _goToPage(_currentIndex - 1, reduceMotion: reduceMotion);
    } else {
      _goToPage(_currentIndex + 1, reduceMotion: reduceMotion);
    }
  }

  Future<void> _shareSummaryCard(AppStrings strings) async {
    if (_isSharing) return;
    setState(() => _isSharing = true);
    try {
      final boundary = _shareCardKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        throw StateError('Recap card preview is not ready yet.');
      }

      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        throw StateError('Failed to encode PNG bytes.');
      }

      final bytes = byteData.buffer.asUint8List();
      final tempDir = await getTemporaryDirectory();
      final file = File(
        p.join(
          tempDir.path,
          'pawse_recap_${DateTime.now().millisecondsSinceEpoch}.png',
        ),
      );
      await file.writeAsBytes(bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: strings.recapShareText,
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(strings.recapShareError),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSharing = false);
      }
    }
  }

  String _findArtistArtwork(DetailedStatistics stats, String? artistName) {
    if (artistName == null || artistName.isEmpty) return '';
    final normalized = artistName.trim().toLowerCase();
    for (final song in stats.rankedSongs) {
      if (song.artist.trim().toLowerCase() == normalized &&
          song.artworkPath != null &&
          song.artworkPath!.isNotEmpty) {
        return song.artworkPath!;
      }
    }
    return '';
  }

  int _totalPlays(DetailedStatistics stats, ListeningInsights insights) {
    final fromSongs =
        stats.rankedSongs.fold<int>(0, (sum, song) => sum + song.playCount);
    return fromSongs >= insights.totalPlaysInPeriod
        ? fromSongs
        : insights.totalPlaysInPeriod;
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final semantic = AppSemanticColors.of(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final appearance = ref.watch(
      appearanceSettingsProvider.select((s) => s.asData?.value),
    );
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);

    final statsAsync = ref.watch(detailedStatisticsProvider);
    final insightsAsync = ref.watch(listeningInsightsProvider);

    return Scaffold(
      backgroundColor: semantic.surfaceBase,
      body: statsAsync.when(
        loading: () => _RecapScaffoldChrome(
          semantic: semantic,
          strings: strings,
          currentIndex: 0,
          reduceMotion: reduceMotion,
          showProgress: false,
          onClose: () => Navigator.of(context).maybePop(),
          child: Center(
            child: CircularProgressIndicator(color: theme.colorScheme.primary),
          ),
        ),
        error: (error, _) => _RecapScaffoldChrome(
          semantic: semantic,
          strings: strings,
          currentIndex: 0,
          reduceMotion: reduceMotion,
          showProgress: false,
          onClose: () => Navigator.of(context).maybePop(),
          child: ErrorStateView(
            title: strings.recapScreenTitle,
            message: error.toString(),
            onRetry: () {
              ref.invalidate(detailedStatisticsProvider);
              ref.invalidate(listeningInsightsProvider);
            },
          ),
        ),
        data: (stats) {
          final insights = insightsAsync.asData?.value ??
              const ListeningInsights(
                currentStreakDays: 0,
                longestStreakDays: 0,
                dailyActivity: [],
                totalPlaysInPeriod: 0,
                totalTimeMsInPeriod: 0,
              );

          final totalPlays = _totalPlays(stats, insights);
          final totalTimeMs = stats.totalListeningTimeMs > 0
              ? stats.totalListeningTimeMs
              : insights.totalTimeMsInPeriod;
          final hasData = totalTimeMs > 0 ||
              totalPlays > 0 ||
              stats.mostPlayedSong != null ||
              stats.mostPlayedArtist != null;

          if (!hasData) {
            return _RecapEmptyState(
              semantic: semantic,
              strings: strings,
              onClose: () => Navigator.of(context).maybePop(),
            );
          }

          final palette = _RecapCardPalette.forIndex(
            _currentIndex,
            isDark: isDark,
            isOled: semantic.isOled,
            primary: theme.colorScheme.primary,
          );
          final topArtistArtwork =
              _findArtistArtwork(stats, stats.mostPlayedArtist?.key);
          final totalMinutes = (totalTimeMs / 60000).round();
          final useHours = totalMinutes >= 120;
          final timeValue = useHours
              ? (totalTimeMs / (1000 * 60 * 60)).toStringAsFixed(1)
              : '$totalMinutes';
          final timeUnit = useHours
              ? strings.recapTotalHoursUnit
              : strings.recapTotalMinutesUnit;

          return AnimatedContainer(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [palette.bgTop, palette.bgBottom],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  _RecapHeaderBar(
                    currentIndex: _currentIndex,
                    totalCards: ListeningRecapScreen.totalCards,
                    fgPrimary: palette.fgPrimary,
                    fgMuted: palette.fgSecondary,
                    reduceMotion: reduceMotion,
                    closeTooltip: strings.close,
                    privateLabel: strings.recapPrivateBadge,
                    onClose: () => Navigator.of(context).maybePop(),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTapUp: (details) => _handleTapUp(
                            details,
                            width: constraints.maxWidth,
                            reduceMotion: reduceMotion,
                          ),
                          child: PageView(
                            controller: _pageController,
                            onPageChanged: (index) {
                              if (index != _currentIndex) {
                                setState(() => _currentIndex = index);
                              }
                            },
                            children: [
                              _IntroStoryCard(
                                key: const ValueKey('recap_card_intro'),
                                palette: _RecapCardPalette.forIndex(
                                  0,
                                  isDark: isDark,
                                  isOled: semantic.isOled,
                                  primary: theme.colorScheme.primary,
                                ),
                                strings: strings,
                                timeValue: timeValue,
                                timeUnit: timeUnit,
                                totalPlays: totalPlays,
                              ),
                              _TopArtistStoryCard(
                                key: const ValueKey('recap_card_artist'),
                                palette: _RecapCardPalette.forIndex(
                                  1,
                                  isDark: isDark,
                                  isOled: semantic.isOled,
                                  primary: theme.colorScheme.primary,
                                ),
                                strings: strings,
                                artistName: stats.mostPlayedArtist?.key ?? '--',
                                playCount: stats.mostPlayedArtist?.value ?? 0,
                                artworkPath: topArtistArtwork,
                              ),
                              _TopTrackStoryCard(
                                key: const ValueKey('recap_card_track'),
                                palette: _RecapCardPalette.forIndex(
                                  2,
                                  isDark: isDark,
                                  isOled: semantic.isOled,
                                  primary: theme.colorScheme.primary,
                                ),
                                strings: strings,
                                song: stats.mostPlayedSong,
                              ),
                              _ListeningRhythmStoryCard(
                                key: const ValueKey('recap_card_rhythm'),
                                palette: _RecapCardPalette.forIndex(
                                  3,
                                  isDark: isDark,
                                  isOled: semantic.isOled,
                                  primary: theme.colorScheme.primary,
                                ),
                                strings: strings,
                                insights: insights,
                              ),
                              _ShareSummaryStoryCard(
                                key: const ValueKey('recap_card_summary'),
                                shareCardKey: _shareCardKey,
                                palette: _RecapCardPalette.forIndex(
                                  4,
                                  isDark: isDark,
                                  isOled: semantic.isOled,
                                  primary: theme.colorScheme.primary,
                                ),
                                strings: strings,
                                timeValue: timeValue,
                                timeUnit: timeUnit,
                                totalPlays: totalPlays,
                                topArtist: stats.mostPlayedArtist?.key ?? '--',
                                topTrack: stats.mostPlayedSong?.title ?? '--',
                                peakHour: insights.formattedPeakHour,
                                activeDays: insights.activeDaysCount,
                                isSharing: _isSharing,
                                onShare: () => _shareSummaryCard(strings),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Row(
                      children: [
                        Semantics(
                          button: true,
                          label: strings.recapPreviousTooltip,
                          child: IconButton(
                            tooltip: strings.recapPreviousTooltip,
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: _currentIndex > 0
                                ? () => _goToPage(
                                      _currentIndex - 1,
                                      reduceMotion: reduceMotion,
                                    )
                                : null,
                            color: palette.fgPrimary,
                            disabledColor:
                                palette.fgSecondary.withValues(alpha: 0.35),
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            strings.recapTapHint,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: palette.fgSecondary,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: strings.recapNextTooltip,
                          child: IconButton(
                            tooltip: strings.recapNextTooltip,
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed:
                                _currentIndex < ListeningRecapScreen.totalCards - 1
                                    ? () => _goToPage(
                                          _currentIndex + 1,
                                          reduceMotion: reduceMotion,
                                        )
                                    : null,
                            color: palette.fgPrimary,
                            disabledColor:
                                palette.fgSecondary.withValues(alpha: 0.35),
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _RecapScaffoldChrome extends StatelessWidget {
  const _RecapScaffoldChrome({
    required this.semantic,
    required this.strings,
    required this.currentIndex,
    required this.reduceMotion,
    required this.showProgress,
    required this.onClose,
    required this.child,
  });

  final AppSemanticColors semantic;
  final AppStrings strings;
  final int currentIndex;
  final bool reduceMotion;
  final bool showProgress;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          if (showProgress)
            _RecapHeaderBar(
              currentIndex: currentIndex,
              totalCards: ListeningRecapScreen.totalCards,
              fgPrimary: semantic.textPrimary,
              fgMuted: semantic.textSecondary,
              reduceMotion: reduceMotion,
              closeTooltip: strings.close,
              privateLabel: strings.recapPrivateBadge,
              onClose: onClose,
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      strings.recapScreenTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: semantic.textPrimary,
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  IconButton(
                    tooltip: strings.close,
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    color: semantic.textPrimary,
                    onPressed: onClose,
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _RecapHeaderBar extends StatelessWidget {
  const _RecapHeaderBar({
    required this.currentIndex,
    required this.totalCards,
    required this.fgPrimary,
    required this.fgMuted,
    required this.reduceMotion,
    required this.closeTooltip,
    required this.privateLabel,
    required this.onClose,
  });

  final int currentIndex;
  final int totalCards;
  final Color fgPrimary;
  final Color fgMuted;
  final bool reduceMotion;
  final String closeTooltip;
  final String privateLabel;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                for (var i = 0; i < totalCards; i++) ...[
                  Expanded(
                    child: _ProgressSegment(
                      fillFraction: i <= currentIndex ? 1.0 : 0.0,
                      activeColor: fgPrimary,
                      trackColor: fgPrimary.withValues(alpha: 0.22),
                      reduceMotion: reduceMotion,
                    ),
                  ),
                  if (i != totalCards - 1) const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.lock_outline_rounded,
                size: 15,
                color: fgMuted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  privateLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: fgMuted,
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              IconButton(
                key: const ValueKey('recap_close_button'),
                tooltip: closeTooltip,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                color: fgPrimary,
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProgressSegment extends StatelessWidget {
  const _ProgressSegment({
    required this.fillFraction,
    required this.activeColor,
    required this.trackColor,
    required this.reduceMotion,
  });

  final double fillFraction;
  final Color activeColor;
  final Color trackColor;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 3.5,
        color: trackColor,
        alignment: Alignment.centerLeft,
        child: AnimatedFractionallySizedBox(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          widthFactor: fillFraction,
          child: Container(
            height: 3.5,
            decoration: BoxDecoration(
              color: activeColor,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      ),
    );
  }
}

class _StoryScrollFrame extends StatelessWidget {
  const _StoryScrollFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (constraints.maxHeight - 32).clamp(0.0, double.infinity),
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
    );
  }
}

class _IntroStoryCard extends StatelessWidget {
  const _IntroStoryCard({
    super.key,
    required this.palette,
    required this.strings,
    required this.timeValue,
    required this.timeUnit,
    required this.totalPlays,
  });

  final _RecapCardPalette palette;
  final AppStrings strings;
  final String timeValue;
  final String timeUnit;
  final int totalPlays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _StoryScrollFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: palette.chipBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(
              Icons.headphones_rounded,
              size: 28,
              color: palette.accent,
            ),
          ),
          const SizedBox(height: 28),
          Text(
            strings.recapStoryIntroHeadline,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: palette.fgPrimary,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 28),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 10,
            runSpacing: 4,
            children: [
              Text(
                timeValue,
                style: theme.textTheme.displayLarge?.copyWith(
                  color: palette.accent,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -2.0,
                  height: 0.98,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  timeUnit,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: palette.fgPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: palette.chipBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.play_arrow_rounded, size: 20, color: palette.accent),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '$totalPlays · ${strings.recapTotalPlaysLabel}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: palette.fgPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text(
            strings.recapStoryIntroSub,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: palette.fgSecondary,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _TopArtistStoryCard extends StatelessWidget {
  const _TopArtistStoryCard({
    super.key,
    required this.palette,
    required this.strings,
    required this.artistName,
    required this.playCount,
    required this.artworkPath,
  });

  final _RecapCardPalette palette;
  final AppStrings strings;
  final String artistName;
  final int playCount;
  final String artworkPath;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final playsLabel = strings.recapPlaysCountTemplate
        .replaceAll('{count}', '$playCount');

    return _StoryScrollFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  offset: const Offset(0, 14),
                  blurRadius: 32,
                ),
              ],
            ),
            child: ClipOval(
              child: artworkPath.isNotEmpty
                  ? ArtworkImage(
                      artworkPath: artworkPath,
                      size: 132,
                      borderRadius: BorderRadius.circular(999),
                      enableFrameFade: false,
                      placeholder: _artistPlaceholder(palette),
                    )
                  : _artistPlaceholder(palette),
            ),
          ),
          const SizedBox(height: 30),
          Text(
            strings.recapStoryArtistTitle,
            style: theme.textTheme.titleMedium?.copyWith(
              color: palette.fgSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            artistName,
            style: theme.textTheme.displaySmall?.copyWith(
              color: palette.fgPrimary,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.9,
              height: 1.12,
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: palette.chipBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.graphic_eq_rounded, size: 18, color: palette.accent),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    playsLabel,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: palette.fgPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            strings.recapStoryArtistSub,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: palette.fgSecondary,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _artistPlaceholder(_RecapCardPalette palette) {
    return Container(
      width: 132,
      height: 132,
      decoration: BoxDecoration(
        color: palette.chipBg,
        shape: BoxShape.circle,
        border: Border.all(
          color: palette.accent.withValues(alpha: 0.35),
          width: 1.5,
        ),
      ),
      child: Icon(
        Icons.person_rounded,
        size: 58,
        color: palette.accent,
      ),
    );
  }
}

class _TopTrackStoryCard extends StatelessWidget {
  const _TopTrackStoryCard({
    super.key,
    required this.palette,
    required this.strings,
    required this.song,
  });

  final _RecapCardPalette palette;
  final AppStrings strings;
  final Song? song;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final playsLabel = strings.recapPlaysCountTemplate
        .replaceAll('{count}', '${song?.playCount ?? 0}');

    return _StoryScrollFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.30),
                  offset: const Offset(0, 16),
                  blurRadius: 34,
                ),
              ],
            ),
            child: ArtworkImage(
              artworkPath: song?.artworkPath,
              size: 156,
              borderRadius: BorderRadius.circular(22),
              enableFrameFade: false,
              placeholder: Container(
                width: 156,
                height: 156,
                decoration: BoxDecoration(
                  color: palette.chipBg,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Icon(
                  Icons.music_note_rounded,
                  size: 62,
                  color: palette.accent,
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          Text(
            strings.recapStoryTrackTitle,
            style: theme.textTheme.titleMedium?.copyWith(
              color: palette.fgSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            song?.title ?? '--',
            style: theme.textTheme.headlineMedium?.copyWith(
              color: palette.fgPrimary,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          if (song != null) ...[
            const SizedBox(height: 6),
            Text(
              song!.artist,
              style: theme.textTheme.titleMedium?.copyWith(
                color: palette.fgSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: palette.chipBg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.repeat_rounded, size: 18, color: palette.accent),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    playsLabel,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: palette.fgPrimary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(
            strings.recapStoryTrackSub,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: palette.fgSecondary,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _ListeningRhythmStoryCard extends StatelessWidget {
  const _ListeningRhythmStoryCard({
    super.key,
    required this.palette,
    required this.strings,
    required this.insights,
  });

  final _RecapCardPalette palette;
  final AppStrings strings;
  final ListeningInsights insights;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activity = insights.dailyActivity;
    final maxPlays = activity.fold<int>(
      1,
      (maxVal, day) => day.playCount > maxVal ? day.playCount : maxVal,
    );

    return _StoryScrollFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: palette.chipBg,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Icon(
              Icons.schedule_rounded,
              size: 28,
              color: palette.accent,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            strings.recapStoryRhythmTitle,
            style: theme.textTheme.headlineMedium?.copyWith(
              color: palette.fgPrimary,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              height: 1.15,
            ),
          ),
          const SizedBox(height: 24),
          Text(
            insights.formattedPeakHour,
            style: theme.textTheme.displayMedium?.copyWith(
              color: palette.accent,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            strings.recapStoryPeakHourLabel,
            style: theme.textTheme.titleSmall?.copyWith(
              color: palette.fgSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 26),
          _RhythmMetricRow(
            icon: Icons.calendar_today_rounded,
            label: strings.recapStoryActiveDaysLabel,
            value: '${insights.activeDaysCount} ${strings.recapStoryDaysUnit}',
            palette: palette,
          ),
          const SizedBox(height: 12),
          _RhythmMetricRow(
            icon: Icons.local_fire_department_rounded,
            label: strings.recapStoryStreakLabel,
            value:
                '${insights.currentStreakDays} ${strings.recapStoryDaysUnit}',
            palette: palette,
          ),
          if (activity.isNotEmpty) ...[
            const SizedBox(height: 26),
            SizedBox(
              height: 52,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < activity.length; i++) ...[
                    Expanded(
                      child: Container(
                        height: 8.0 +
                            42.0 * (activity[i].playCount / maxPlays),
                        decoration: BoxDecoration(
                          color: activity[i].playCount > 0
                              ? palette.accent.withValues(alpha: 0.88)
                              : palette.fgPrimary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                    if (i != activity.length - 1) const SizedBox(width: 4),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RhythmMetricRow extends StatelessWidget {
  const _RhythmMetricRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.palette,
  });

  final IconData icon;
  final String label;
  final String value;
  final _RecapCardPalette palette;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: palette.chipBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 19, color: palette.accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: palette.fgSecondary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              color: palette.fgPrimary,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _ShareSummaryStoryCard extends StatelessWidget {
  const _ShareSummaryStoryCard({
    super.key,
    required this.shareCardKey,
    required this.palette,
    required this.strings,
    required this.timeValue,
    required this.timeUnit,
    required this.totalPlays,
    required this.topArtist,
    required this.topTrack,
    required this.peakHour,
    required this.activeDays,
    required this.isSharing,
    required this.onShare,
  });

  final GlobalKey shareCardKey;
  final _RecapCardPalette palette;
  final AppStrings strings;
  final String timeValue;
  final String timeUnit;
  final int totalPlays;
  final String topArtist;
  final String topTrack;
  final String peakHour;
  final int activeDays;
  final bool isSharing;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final baseFont = theme.textTheme.headlineSmall?.fontFamily;

    return _StoryScrollFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          RepaintBoundary(
            key: shareCardKey,
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [palette.cardTop, palette.cardBottom],
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: palette.fgPrimary.withValues(alpha: 0.14),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.30),
                    offset: const Offset(0, 14),
                    blurRadius: 30,
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    strings.recapStorySummaryTitle,
                    style: TextStyle(
                      fontFamily: baseFont,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.4,
                      color: palette.fgPrimary,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.end,
                    spacing: 6,
                    runSpacing: 2,
                    children: [
                      Text(
                        timeValue,
                        style: TextStyle(
                          fontFamily: baseFont,
                          fontSize: 40,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.4,
                          height: 1.0,
                          color: palette.accent,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                          timeUnit,
                          style: TextStyle(
                            fontFamily: baseFont,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: palette.fgPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '$totalPlays · ${strings.recapTotalPlaysLabel}',
                    style: TextStyle(
                      fontFamily: baseFont,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: palette.fgSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Divider(
                    height: 1,
                    color: palette.fgPrimary.withValues(alpha: 0.12),
                  ),
                  const SizedBox(height: 16),
                  _SummaryStatLine(
                    label: strings.recapStoryArtistTitle,
                    value: topArtist,
                    palette: palette,
                    fontFamily: baseFont,
                  ),
                  const SizedBox(height: 10),
                  _SummaryStatLine(
                    label: strings.recapStoryTrackTitle,
                    value: topTrack,
                    palette: palette,
                    fontFamily: baseFont,
                  ),
                  const SizedBox(height: 10),
                  _SummaryStatLine(
                    label: strings.recapStoryPeakHourLabel,
                    value: '$peakHour · $activeDays ${strings.recapStoryDaysUnit}',
                    palette: palette,
                    fontFamily: baseFont,
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: Image.asset(
                          'assets/images/app_logo.png',
                          width: 18,
                          height: 18,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.pets_rounded,
                            size: 16,
                            color: palette.fgSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'Pawse',
                        style: TextStyle(
                          fontFamily: baseFont,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                          color: palette.fgSecondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            height: 52,
            child: FilledButton.icon(
              key: const ValueKey('recap_share_button'),
              onPressed: isSharing ? null : onShare,
              style: FilledButton.styleFrom(
                backgroundColor: palette.accent,
                foregroundColor: palette.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              icon: isSharing
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: palette.onAccent,
                      ),
                    )
                  : const Icon(Icons.share_rounded, size: 19),
              label: Text(
                isSharing
                    ? strings.recapSharingLabel
                    : strings.recapShareButton,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryStatLine extends StatelessWidget {
  const _SummaryStatLine({
    required this.label,
    required this.value,
    required this.palette,
    required this.fontFamily,
  });

  final String label;
  final String value;
  final _RecapCardPalette palette;
  final String? fontFamily;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: palette.fgSecondary,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            color: palette.fgPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _RecapEmptyState extends StatelessWidget {
  const _RecapEmptyState({
    required this.semantic,
    required this.strings,
    required this.onClose,
  });

  final AppSemanticColors semantic;
  final AppStrings strings;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _RecapScaffoldChrome(
      semantic: semantic,
      strings: strings,
      currentIndex: 0,
      reduceMotion: true,
      showProgress: false,
      onClose: onClose,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.graphic_eq_rounded,
                  size: 34,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 20),
              Text(
                strings.recapEmptyTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: semantic.textPrimary,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                strings.recapEmptyMessage,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: semantic.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: FilledButton(
                  onPressed: onClose,
                  child: Text(strings.recapEmptyAction),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecapCardPalette {
  const _RecapCardPalette({
    required this.bgTop,
    required this.bgBottom,
    required this.cardTop,
    required this.cardBottom,
    required this.fgPrimary,
    required this.fgSecondary,
    required this.accent,
    required this.onAccent,
    required this.chipBg,
  });

  final Color bgTop;
  final Color bgBottom;
  final Color cardTop;
  final Color cardBottom;
  final Color fgPrimary;
  final Color fgSecondary;
  final Color accent;
  final Color onAccent;
  final Color chipBg;

  static _RecapCardPalette forIndex(
    int index, {
    required bool isDark,
    required bool isOled,
    required Color primary,
  }) {
    final seed = switch (index) {
      0 => primary,
      1 => const Color(0xFF8B7CFF),
      2 => const Color(0xFF14B8A6),
      3 => const Color(0xFFF59E0B),
      _ => primary,
    };

    if (isDark) {
      final base = isOled ? Colors.black : const Color(0xFF0B0C10);
      final bgTop = Color.lerp(base, seed, isOled ? 0.20 : 0.26)!;
      final bgBottom = Color.lerp(base, seed, isOled ? 0.06 : 0.10)!;
      final cardTop = Color.lerp(const Color(0xFF151720), seed, 0.24)!;
      final cardBottom = Color.lerp(const Color(0xFF0D0E14), seed, 0.10)!;
      final fgPrimary = const Color(0xFFF7F8FC);
      final fgSecondary = Color.lerp(fgPrimary, seed, 0.16)!
          .withValues(alpha: 0.84);
      final accent = Color.lerp(seed, Colors.white, 0.30)!;
      final onAccent = const Color(0xFF0A0D10);
      return _RecapCardPalette(
        bgTop: bgTop,
        bgBottom: bgBottom,
        cardTop: cardTop,
        cardBottom: cardBottom,
        fgPrimary: fgPrimary,
        fgSecondary: fgSecondary,
        accent: accent,
        onAccent: onAccent,
        chipBg: fgPrimary.withValues(alpha: 0.10),
      );
    }

    final bgTop = Color.lerp(const Color(0xFFF7F8FB), seed, 0.16)!;
    final bgBottom = Color.lerp(const Color(0xFFFFFFFF), seed, 0.06)!;
    final cardTop = Color.lerp(Colors.white, seed, 0.10)!;
    final cardBottom = Color.lerp(const Color(0xFFF5F6FA), seed, 0.06)!;
    final fgPrimary = const Color(0xFF13151B);
    final fgSecondary = Color.lerp(const Color(0xFF393E4A), seed, 0.18)!;
    final accent = Color.lerp(seed, const Color(0xFF0B0E14), 0.32)!;
    return _RecapCardPalette(
      bgTop: bgTop,
      bgBottom: bgBottom,
      cardTop: cardTop,
      cardBottom: cardBottom,
      fgPrimary: fgPrimary,
      fgSecondary: fgSecondary,
      accent: accent,
      onAccent: Colors.white,
      chipBg: fgPrimary.withValues(alpha: 0.07),
    );
  }
}
