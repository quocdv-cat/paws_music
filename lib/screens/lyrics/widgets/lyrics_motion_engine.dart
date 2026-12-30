import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/animation/app_motion.dart';
import '../../../core/animation/smooth_playback_position.dart';
import '../../../core/services/device/device_tier_service.dart';
import '../../../core/services/lyrics/lrc_parser.dart';
import '../../../providers/device_tier_provider.dart';
import '../../../providers/settings_provider.dart';
import '../../../repositories/settings_repository.dart';
import '../../../widgets/glass_container.dart';

/// Singing voice alignment parsed from duet markers such as `v2:`.
enum LyricVoice { primary, secondary }

/// Parsed visual representation of a lyric line supporting duet alignment
/// (`v2:` prefix) and parenthetical background vocals (`(...)`).
class ParsedLyricDisplay {
  const ParsedLyricDisplay({
    required this.voice,
    required this.mainText,
    this.backgroundVocals = const <String>[],
    this.isBackgroundOnly = false,
    this.hasPrefix = false,
  });

  final LyricVoice voice;
  final String mainText;
  final List<String> backgroundVocals;
  final bool isBackgroundOnly;
  final bool hasPrefix;

  bool get isDuetSecondary => voice == LyricVoice.secondary;
}

/// High-performance, 60fps synced lyrics motion engine.
///
/// - Scopes [ValueListenableBuilder<Duration>] strictly to the active line so
///   idle and scrolling lines do not rebuild every frame.
/// - Wraps each line in a [RepaintBoundary] to isolate rasterization.
/// - Supports both `<mm:ss.xx>` word-level timestamps (with per-letter spring
///   lift/scale/glow for long words) and smooth time-proportional word
///   progression for standard `[mm:ss.xx]` LRC.
/// - Implements smart auto-scroll that centers the active line, skips tiny
///   sub-threshold deltas, pauses during manual scroll, and displays a frosted
///   Sync pill to glide back.
class LyricsMotionEngine extends StatefulWidget {
  const LyricsMotionEngine({
    super.key,
    required this.lyrics,
    required this.positionController,
    this.delayMs = 0,
    this.trackDuration,
    this.accentColor = Colors.white,
    this.enableAnimation = true,
    this.reduceMotion = false,
    this.glowIntensity = 0.75,
    this.animationSpeed = 1.0,
    this.karaokeFocusMode = true,
    this.immersiveLightText = true,
    this.padding = const EdgeInsets.fromLTRB(24, 36, 24, 120),
    this.onTapLine,
    this.onLongPressLine,
    this.scrollController,
    this.showSyncPill = true,
    this.syncPillLabel = 'Sync',
    this.syncPillBottomOffset = 16,
    this.syncPillAlignment = Alignment.bottomLeft,
    this.secondaryLines,
  });

  final ParsedLyrics lyrics;
  final SmoothPlaybackPositionController positionController;
  final int delayMs;
  final Duration? trackDuration;
  final Color accentColor;
  final bool enableAnimation;
  final bool reduceMotion;
  final double glowIntensity;
  final double animationSpeed;
  final bool karaokeFocusMode;
  final bool immersiveLightText;
  final EdgeInsetsGeometry padding;
  final ValueChanged<LyricLine>? onTapLine;
  final ValueChanged<int>? onLongPressLine;
  final ScrollController? scrollController;
  final bool showSyncPill;
  final String syncPillLabel;
  final double syncPillBottomOffset;
  final AlignmentGeometry syncPillAlignment;
  final List<String?>? secondaryLines;

  static final RegExp _duetPrefixRegex = RegExp(
    r'^\s*(v[12])\s*:\s*',
    caseSensitive: false,
  );
  static final RegExp _standaloneBgRegex = RegExp(r'^\(([^()]+)\)$');
  static final RegExp _trailingBgRegex = RegExp(r'\s*\(([^()]+)\)\s*$');

  /// Parses duet voice markers (`v2:` -> secondary / right-aligned) and
  /// parenthetical background vocals (`(...)` at end or standalone).
  static ParsedLyricDisplay parseLyricDisplay(String rawText) {
    var working = rawText.trim();
    var voice = LyricVoice.primary;
    var hasPrefix = false;

    final prefixMatch = _duetPrefixRegex.firstMatch(working);
    if (prefixMatch != null) {
      hasPrefix = true;
      if (prefixMatch.group(1)!.toLowerCase() == 'v2') {
        voice = LyricVoice.secondary;
      }
      working = working.substring(prefixMatch.end).trim();
    }

    if (working.isEmpty) {
      return ParsedLyricDisplay(
        voice: voice,
        mainText: '',
        hasPrefix: hasPrefix,
      );
    }

    final standaloneMatch = _standaloneBgRegex.firstMatch(working);
    if (standaloneMatch != null) {
      final inner = standaloneMatch.group(1)!.trim();
      if (inner.isNotEmpty) {
        return ParsedLyricDisplay(
          voice: voice,
          mainText: '',
          backgroundVocals: <String>[inner],
          isBackgroundOnly: true,
          hasPrefix: hasPrefix,
        );
      }
    }

    final bgVocals = <String>[];
    var main = working;
    while (true) {
      final match = _trailingBgRegex.firstMatch(main);
      if (match == null) break;
      final before = main.substring(0, match.start).trim();
      final inner = match.group(1)!.trim();
      if (before.isEmpty || inner.isEmpty) break;
      bgVocals.insert(0, inner);
      main = before;
    }

    return ParsedLyricDisplay(
      voice: voice,
      mainText: main,
      backgroundVocals: bgVocals,
      isBackgroundOnly: false,
      hasPrefix: hasPrefix,
    );
  }

  @override
  State<LyricsMotionEngine> createState() => _LyricsMotionEngineState();
}

class _LyricsMotionEngineState extends State<LyricsMotionEngine> {
  static const double _minScrollDeltaPx = 6.0;
  static const double _estimatedLineExtent = 78.0;
  static const double _viewportTargetAlignment = 0.42;
  static const int _maxWordRangeCacheEntries = 128;
  static const int _maxPostFrameRefineAttempts = 3;
  static const Duration _autoResumeDelay = Duration(seconds: 4);

  late ScrollController _scrollController;
  late bool _ownsScrollController;
  late final ValueNotifier<int> _activeIndexNotifier;
  final Map<int, GlobalKey> _lineKeys = {};
  final Map<(int, String, int, int), List<LyricWord>> _wordRangeCache = {};
  ProviderContainer? _subscribedContainer;
  ProviderSubscription<AsyncValue<AppearanceSettings>>? _appearanceSub;
  AppearanceSettings? _appearance;

  bool _isUserScrolling = false;
  int _lastScrolledIndex = -1;
  bool _postFrameRefineScheduled = false;
  int _refineAttempts = 0;
  int _refineTargetIndex = -1;
  Timer? _userScrollResumeTimer;

  @override
  void initState() {
    super.initState();
    _ownsScrollController = widget.scrollController == null;
    _scrollController = widget.scrollController ?? ScrollController();
    _activeIndexNotifier = ValueNotifier<int>(_computeActiveIndex());
    widget.positionController.addListener(_onPositionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _activeIndexNotifier.value >= 0) {
        _scrollToLine(_activeIndexNotifier.value, force: true);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ProviderContainer? container;
    try {
      container = ProviderScope.containerOf(context, listen: false);
    } catch (_) {
      container = null;
    }

    if (!identical(container, _subscribedContainer)) {
      _appearanceSub?.close();
      _appearanceSub = null;
      _subscribedContainer = container;
      if (container != null) {
        _appearance = container.read(appearanceSettingsProvider).asData?.value;
        _appearanceSub = container.listen<AsyncValue<AppearanceSettings>>(
          appearanceSettingsProvider,
          (_, next) {
            final nextAppearance = next.asData?.value;
            if (!mounted || nextAppearance == _appearance) return;
            setState(() {
              _appearance = nextAppearance;
            });
          },
        );
      } else {
        _appearance = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant LyricsMotionEngine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.positionController != widget.positionController) {
      oldWidget.positionController.removeListener(_onPositionChanged);
      widget.positionController.addListener(_onPositionChanged);
    }
    if (oldWidget.scrollController != widget.scrollController) {
      if (_ownsScrollController) {
        _scrollController.dispose();
      }
      _ownsScrollController = widget.scrollController == null;
      _scrollController = widget.scrollController ?? ScrollController();
    }
    if (oldWidget.lyrics != widget.lyrics) {
      _lineKeys.clear();
      _wordRangeCache.clear();
      _lastScrolledIndex = -1;
      _isUserScrolling = false;
      _refineAttempts = 0;
      _refineTargetIndex = -1;
      _userScrollResumeTimer?.cancel();
      _userScrollResumeTimer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _activeIndexNotifier.value >= 0) {
          _scrollToLine(_activeIndexNotifier.value, force: true);
        }
      });
    }
    if (oldWidget.lyrics != widget.lyrics ||
        oldWidget.delayMs != widget.delayMs ||
        oldWidget.positionController != widget.positionController) {
      _onPositionChanged();
    }
  }

  @override
  void dispose() {
    _userScrollResumeTimer?.cancel();
    _userScrollResumeTimer = null;
    _appearanceSub?.close();
    _appearanceSub = null;
    _subscribedContainer = null;
    _wordRangeCache.clear();
    widget.positionController.removeListener(_onPositionChanged);
    _activeIndexNotifier.dispose();
    if (_ownsScrollController) {
      _scrollController.dispose();
    }
    super.dispose();
  }

  /// Memoizes parsed word-range lists in a bounded LRU map keyed by
  /// `(lineIndex, text, startMs, endMs)` so 60fps karaoke frames avoid
  /// re-running RegExp matching on every tick.
  List<LyricWord> resolveWordsForRange(
    int lineIndex,
    LyricLine line,
    Duration lineEnd,
  ) {
    final key = (
      lineIndex,
      line.text,
      line.timestamp.inMilliseconds,
      lineEnd.inMilliseconds,
    );
    final cached = _wordRangeCache.remove(key);
    if (cached != null) {
      _wordRangeCache[key] = cached;
      return cached;
    }
    final resolved = List<LyricWord>.unmodifiable(
      line.resolveWordsForRange(lineEnd),
    );
    if (_wordRangeCache.length >= _maxWordRangeCacheEntries) {
      _wordRangeCache.remove(_wordRangeCache.keys.first);
    }
    _wordRangeCache[key] = resolved;
    return resolved;
  }

  int _computeActiveIndex() {
    return widget.lyrics.findActiveLineIndex(
      widget.positionController.value,
      extraOffsetMs: widget.delayMs,
    );
  }

  void _onPositionChanged() {
    final nextIndex = _computeActiveIndex();
    if (nextIndex != _activeIndexNotifier.value) {
      _activeIndexNotifier.value = nextIndex;
      _scheduleAutoScroll(nextIndex);
    }
  }

  void _scheduleAutoScroll(int index) {
    if (_isUserScrolling || index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isUserScrolling) return;
      _scrollToLine(index);
    });
  }

  GlobalKey _keyForLine(int index) {
    return _lineKeys.putIfAbsent(index, GlobalKey.new);
  }

  void _scrollToLine(int index, {bool force = false}) {
    if (!mounted || !_scrollController.hasClients || index < 0) return;
    if (!force && _isUserScrolling) return;
    if (!force && index == _lastScrolledIndex) return;

    final position = _scrollController.position;
    if (!position.hasViewportDimension) return;

    final targetContext = _lineKeys[index]?.currentContext;
    double? targetOffset;

    if (targetContext != null) {
      final renderObject = targetContext.findRenderObject();
      if (renderObject != null && renderObject.attached) {
        final viewport = RenderAbstractViewport.maybeOf(renderObject);
        if (viewport != null) {
          targetOffset = viewport
              .getOffsetToReveal(renderObject, _viewportTargetAlignment)
              .offset;
        }
      }
    }

    if (targetOffset == null) {
      final viewportHeight = position.viewportDimension;
      final bias = viewportHeight * _viewportTargetAlignment;
      targetOffset = (index * _estimatedLineExtent) - bias;
      if (_refineTargetIndex != index) {
        _refineTargetIndex = index;
        _refineAttempts = 0;
      }
      if (!_postFrameRefineScheduled &&
          _refineAttempts < _maxPostFrameRefineAttempts) {
        _postFrameRefineScheduled = true;
        _refineAttempts++;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _postFrameRefineScheduled = false;
          if (mounted && !_isUserScrolling && _activeIndexNotifier.value == index) {
            _scrollToLine(index, force: true);
          }
        });
      }
    } else {
      _refineAttempts = 0;
      _refineTargetIndex = index;
    }

    final clamped = targetOffset.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final delta = (clamped - position.pixels).abs();
    _lastScrolledIndex = index;

    if (delta < _minScrollDeltaPx) {
      return;
    }

    final effectiveReduceMotion = widget.reduceMotion ||
        AppMotion.shouldReduceMotion(context, _appearance);
    if (!widget.enableAnimation || effectiveReduceMotion) {
      _scrollController.jumpTo(clamped);
      return;
    }

    final speedFactor = widget.animationSpeed.clamp(0.7, 1.4);
    final durationMs = (280 / speedFactor).round().clamp(160, 380);
    _scrollController.animateTo(
      clamped,
      duration: Duration(milliseconds: durationMs),
      curve: Curves.easeOutCubic,
    );
  }

  void _handleUserScrollNotification(ScrollNotification notification) {
    final isManualStart =
        notification is ScrollStartNotification && notification.dragDetails != null;
    final isManualDirection = notification is UserScrollNotification &&
        notification.direction != ScrollDirection.idle;

    if (isManualStart || isManualDirection) {
      _userScrollResumeTimer?.cancel();
      _userScrollResumeTimer = null;
      if (!_isUserScrolling) {
        setState(() => _isUserScrolling = true);
      }
      return;
    }

    if (notification is ScrollEndNotification && _isUserScrolling) {
      _userScrollResumeTimer?.cancel();
      _userScrollResumeTimer = Timer(_autoResumeDelay, () {
        if (!mounted || !_isUserScrolling) return;
        setState(() => _isUserScrolling = false);
        _lastScrolledIndex = -1;
        _scrollToLine(_activeIndexNotifier.value, force: true);
      });
    }
  }

  void _resyncToActiveLine() {
    _userScrollResumeTimer?.cancel();
    _userScrollResumeTimer = null;
    HapticFeedback.selectionClick();
    setState(() => _isUserScrolling = false);
    _lastScrolledIndex = -1;
    _scrollToLine(_activeIndexNotifier.value, force: true);
  }

  @override
  Widget build(BuildContext context) {
    final effectiveReduceMotion = widget.reduceMotion ||
        AppMotion.shouldReduceMotion(context, _appearance);
    final animate = widget.enableAnimation && !effectiveReduceMotion;

    if (!widget.lyrics.isSynced) {
      return _buildUnsyncedList(context);
    }

    return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            _handleUserScrollNotification(notification);
            return false;
          },
          child: ValueListenableBuilder<int>(
            valueListenable: _activeIndexNotifier,
            builder: (context, activeIndex, _) {
              return ListView.builder(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: widget.padding,
                itemCount: widget.lyrics.lines.length,
                itemBuilder: (context, index) {
                  final line = widget.lyrics.lines[index];
                  final distance = activeIndex >= 0
                      ? (index - activeIndex).abs()
                      : (index + 1);
                  final isActive = index == activeIndex;
                  final lineEnd = widget.lyrics.lineEndTimestamp(
                    index,
                    trackDuration: widget.trackDuration,
                  );

                  final secondaryText = (widget.secondaryLines != null &&
                          index < widget.secondaryLines!.length)
                      ? widget.secondaryLines![index]
                      : null;

                  return RepaintBoundary(
                    key: _keyForLine(index),
                    child: _LyricLineRow(
                      lineIndex: index,
                      line: line,
                      lineEnd: lineEnd,
                      resolveWords: resolveWordsForRange,
                      totalOffsetMs: widget.lyrics.offsetMs + widget.delayMs,
                      distance: distance,
                      isActive: isActive,
                      positionController: widget.positionController,
                      accentColor: widget.accentColor,
                      animate: animate,
                      glowIntensity: widget.glowIntensity.clamp(0.0, 1.0),
                      animationSpeed: widget.animationSpeed.clamp(0.7, 1.4),
                      karaokeFocusMode: widget.karaokeFocusMode,
                      immersiveLightText: widget.immersiveLightText,
                      secondaryText: secondaryText,
                      onTap: widget.onTapLine == null
                          ? null
                          : () {
                              _userScrollResumeTimer?.cancel();
                              _userScrollResumeTimer = null;
                              if (_isUserScrolling) {
                                setState(() => _isUserScrolling = false);
                              }
                              _lastScrolledIndex = -1;
                              widget.positionController.snapTo(line.timestamp);
                              widget.onTapLine!(line);
                            },
                      onLongPress: widget.onLongPressLine == null
                          ? null
                          : () => widget.onLongPressLine!(index),
                    ),
                  );
                },
              );
            },
          ),
        ),
        if (widget.showSyncPill)
          ValueListenableBuilder<int>(
            valueListenable: _activeIndexNotifier,
            builder: (context, activeIndex, _) {
              final visible = _isUserScrolling && activeIndex >= 0;
              return Positioned.fill(
                child: IgnorePointer(
                  ignoring: !visible,
                  child: Align(
                    alignment: widget.syncPillAlignment,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: 20,
                        right: 20,
                        bottom: widget.syncPillBottomOffset,
                      ),
                      child: AnimatedOpacity(
                        opacity: visible ? 1.0 : 0.0,
                        duration: animate
                            ? const Duration(milliseconds: 220)
                            : Duration.zero,
                        child: AnimatedScale(
                          scale: visible ? 1.0 : 0.92,
                          duration: animate
                              ? const Duration(milliseconds: 220)
                              : Duration.zero,
                          curve: Curves.easeOutCubic,
                          child: _FrostedSyncPill(
                            label: widget.syncPillLabel,
                            immersiveLightText: widget.immersiveLightText,
                            enableBlur: visible && animate,
                            onTap: _resyncToActiveLine,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildUnsyncedList(BuildContext context) {
    final theme = Theme.of(context);
    final baseColor = widget.immersiveLightText
        ? Colors.white
        : theme.colorScheme.onSurface;

    return ListView.builder(
      controller: _scrollController,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: widget.padding,
      itemCount: widget.lyrics.lines.length,
      itemBuilder: (context, index) {
        final line = widget.lyrics.lines[index];
        final secondaryText = (widget.secondaryLines != null &&
                index < widget.secondaryLines!.length)
            ? widget.secondaryLines![index]
            : null;
        final parsed = LyricsMotionEngine.parseLyricDisplay(line.text);
        final alignRight = parsed.isDuetSecondary;
        final textAlign = alignRight ? TextAlign.right : TextAlign.left;
        final crossAlign =
            alignRight ? CrossAxisAlignment.end : CrossAxisAlignment.start;
        final lineColor = alignRight
            ? (Color.lerp(baseColor, widget.accentColor, 0.22) ?? baseColor)
            : baseColor;

        final Widget mainWidget;
        if (parsed.isBackgroundOnly) {
          mainWidget = Text(
            '(${parsed.backgroundVocals.first})',
            textAlign: textAlign,
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w500,
              fontStyle: FontStyle.italic,
              height: 1.40,
              letterSpacing: -0.1,
              color: lineColor.withValues(alpha: 0.68),
            ),
          );
        } else {
          final primaryText = Text(
            parsed.mainText,
            textAlign: textAlign,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              height: 1.45,
              letterSpacing: -0.2,
              color: lineColor.withValues(alpha: 0.90),
            ),
          );
          if (parsed.backgroundVocals.isEmpty) {
            mainWidget = primaryText;
          } else {
            mainWidget = Column(
              crossAxisAlignment: crossAlign,
              mainAxisSize: MainAxisSize.min,
              children: [
                primaryText,
                const SizedBox(height: 2),
                for (final vocal in parsed.backgroundVocals)
                  Text(
                    '($vocal)',
                    textAlign: textAlign,
                    style: TextStyle(
                      fontSize: 15.0,
                      fontWeight: FontWeight.w500,
                      fontStyle: FontStyle.italic,
                      height: 1.32,
                      color: lineColor.withValues(alpha: 0.62),
                    ),
                  ),
              ],
            );
          }
        }

        final rowContent =
            (secondaryText != null && secondaryText.trim().isNotEmpty)
                ? Column(
                    crossAxisAlignment: crossAlign,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      mainWidget,
                      const SizedBox(height: 4),
                      Text(
                        secondaryText,
                        textAlign: textAlign,
                        style: TextStyle(
                          fontSize: 13.0,
                          fontWeight: FontWeight.w500,
                          height: 1.32,
                          color: baseColor.withValues(alpha: 0.62),
                        ),
                      ),
                    ],
                  )
                : SizedBox(
                    width: double.infinity,
                    child: Align(
                      alignment: alignRight
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: mainWidget,
                    ),
                  );

        return RepaintBoundary(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: widget.onLongPressLine == null
                ? null
                : () {
                    HapticFeedback.mediumImpact();
                    widget.onLongPressLine!(index);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: rowContent,
            ),
          ),
        );
      },
    );
  }
}

class _LyricLineRow extends StatelessWidget {
  const _LyricLineRow({
    required this.lineIndex,
    required this.line,
    required this.lineEnd,
    required this.resolveWords,
    required this.totalOffsetMs,
    required this.distance,
    required this.isActive,
    required this.positionController,
    required this.accentColor,
    required this.animate,
    required this.glowIntensity,
    required this.animationSpeed,
    required this.karaokeFocusMode,
    required this.immersiveLightText,
    this.secondaryText,
    this.onTap,
    this.onLongPress,
  });

  final int lineIndex;
  final LyricLine line;
  final Duration lineEnd;
  final List<LyricWord> Function(int lineIndex, LyricLine line, Duration lineEnd)
      resolveWords;
  final int totalOffsetMs;
  final int distance;
  final bool isActive;
  final SmoothPlaybackPositionController positionController;
  final Color accentColor;
  final bool animate;
  final double glowIntensity;
  final double animationSpeed;
  final bool karaokeFocusMode;
  final bool immersiveLightText;
  final String? secondaryText;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  LyricLine _toDisplayLine(ParsedLyricDisplay parsed) {
    if (!parsed.hasPrefix && parsed.backgroundVocals.isEmpty) {
      return line;
    }
    return LyricLine(
      timestamp: line.timestamp,
      text: parsed.mainText,
      words: line.hasWordTimings ? const <LyricWord>[] : line.words,
      endTimestamp: line.endTimestamp,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isCompact = screenWidth < 360;
    final parsed = LyricsMotionEngine.parseLyricDisplay(line.text);
    final isSecondaryVoice = parsed.isDuetSecondary;
    final textAlign = isSecondaryVoice ? TextAlign.right : TextAlign.left;
    final crossAlign =
        isSecondaryVoice ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final alignment =
        isSecondaryVoice ? Alignment.centerRight : Alignment.centerLeft;

    final rawBaseColor = immersiveLightText
        ? Colors.white
        : theme.colorScheme.onSurface;
    final baseColor = isSecondaryVoice
        ? (Color.lerp(rawBaseColor, accentColor, 0.22) ?? rawBaseColor)
        : rawBaseColor;

    double targetOpacity;
    final double blurSigma;
    double fontSize;
    FontWeight fontWeight;

    if (!karaokeFocusMode) {
      targetOpacity = isActive ? 1.0 : 0.84;
      blurSigma = 0.0;
      fontSize = isActive ? (isCompact ? 22.0 : 24.0) : (isCompact ? 18.0 : 19.5);
      fontWeight = isActive ? FontWeight.w700 : FontWeight.w500;
    } else if (isActive) {
      targetOpacity = 1.0;
      blurSigma = 0.0;
      fontSize = isCompact ? 24.0 : 26.5;
      fontWeight = FontWeight.w700;
    } else if (distance == 1) {
      targetOpacity = 0.50;
      blurSigma = animate ? 0.6 : 0.0;
      fontSize = isCompact ? 21.0 : 23.0;
      fontWeight = FontWeight.w700;
    } else {
      targetOpacity = 0.34;
      blurSigma = animate ? (distance == 2 ? 1.3 : 2.0) : 0.0;
      fontSize = isCompact ? 19.5 : 21.5;
      fontWeight = FontWeight.w700;
    }

    if (parsed.isBackgroundOnly) {
      fontSize *= 0.78;
      fontWeight = isActive ? FontWeight.w600 : FontWeight.w500;
      targetOpacity *= 0.82;
    }

    final transitionDuration = animate
        ? Duration(milliseconds: (260 / animationSpeed).round().clamp(160, 420))
        : Duration.zero;

    final inactiveColor = !karaokeFocusMode && isActive
        ? Color.lerp(baseColor, accentColor, 0.25) ?? baseColor
        : baseColor;

    final activeBaseStyle = TextStyle(
      fontFamily: theme.textTheme.headlineSmall?.fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: parsed.isBackgroundOnly ? FontStyle.italic : FontStyle.normal,
      height: 1.30,
      letterSpacing: -0.35,
      color: baseColor,
    );

    final displayLine = _toDisplayLine(parsed);

    Widget content;
    if (parsed.isBackgroundOnly) {
      content = Text(
        '(${parsed.backgroundVocals.first})',
        textAlign: textAlign,
        style: TextStyle(
          fontFamily: theme.textTheme.headlineSmall?.fontFamily,
          fontSize: fontSize,
          fontWeight: fontWeight,
          fontStyle: FontStyle.italic,
          height: 1.30,
          letterSpacing: -0.15,
          color: inactiveColor,
        ),
      );
    } else if (isActive && karaokeFocusMode && displayLine.text.trim().isNotEmpty) {
      // ValueListenableBuilder<Duration> is scoped strictly to the single active line.
      content = ValueListenableBuilder<Duration>(
        valueListenable: positionController,
        builder: (context, position, _) {
          return _ActiveKaraokeLineText(
            lineIndex: lineIndex,
            line: displayLine,
            lineEnd: lineEnd,
            resolveWords: resolveWords,
            position: position,
            totalOffsetMs: totalOffsetMs,
            baseStyle: activeBaseStyle,
            activeColor: baseColor,
            unsungColor: baseColor.withValues(alpha: 0.44),
            accentColor: accentColor,
            animate: animate,
            glowIntensity: glowIntensity,
            textAlign: textAlign,
          );
        },
      );
    } else {
      content = Text(
        parsed.mainText,
        textAlign: textAlign,
        style: TextStyle(
          fontFamily: theme.textTheme.headlineSmall?.fontFamily,
          fontSize: fontSize,
          fontWeight: fontWeight,
          height: 1.30,
          letterSpacing: -0.3,
          color: inactiveColor,
        ),
      );
    }

    if (!parsed.isBackgroundOnly && parsed.backgroundVocals.isNotEmpty) {
      content = Column(
        crossAxisAlignment: crossAlign,
        mainAxisSize: MainAxisSize.min,
        children: [
          content,
          const SizedBox(height: 3),
          for (final vocal in parsed.backgroundVocals)
            Text(
              '($vocal)',
              textAlign: textAlign,
              style: TextStyle(
                fontFamily: theme.textTheme.headlineSmall?.fontFamily,
                fontSize: fontSize * 0.72,
                fontWeight: FontWeight.w500,
                fontStyle: FontStyle.italic,
                height: 1.28,
                color: baseColor.withValues(alpha: isActive ? 0.76 : 0.54),
              ),
            ),
        ],
      );
    }

    if (secondaryText != null && secondaryText!.trim().isNotEmpty) {
      content = Column(
        crossAxisAlignment: crossAlign,
        mainAxisSize: MainAxisSize.min,
        children: [
          content,
          const SizedBox(height: 4),
          Text(
            secondaryText!,
            textAlign: textAlign,
            style: TextStyle(
              fontSize: isActive ? 14.0 : 12.5,
              fontWeight: FontWeight.w500,
              height: 1.32,
              color: rawBaseColor.withValues(alpha: isActive ? 0.78 : 0.56),
            ),
          ),
        ],
      );
    }

    if (blurSigma > 0.05) {
      content = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: content,
      );
    }

    if (isSecondaryVoice) {
      content = SizedBox(
        width: double.infinity,
        child: Align(
          alignment: Alignment.centerRight,
          child: content,
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap == null
          ? null
          : () {
              HapticFeedback.selectionClick();
              onTap!();
            },
      onLongPress: onLongPress == null
          ? null
          : () {
              HapticFeedback.mediumImpact();
              onLongPress!();
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: AnimatedOpacity(
          opacity: targetOpacity,
          duration: transitionDuration,
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: (isActive && animate && karaokeFocusMode) ? 1.02 : 1.0,
            alignment: alignment,
            duration: transitionDuration,
            curve: Curves.easeOutCubic,
            child: content,
          ),
        ),
      ),
    );
  }
}

class _ActiveKaraokeLineText extends StatelessWidget {
  const _ActiveKaraokeLineText({
    required this.lineIndex,
    required this.line,
    required this.lineEnd,
    required this.resolveWords,
    required this.position,
    required this.totalOffsetMs,
    required this.baseStyle,
    required this.activeColor,
    required this.unsungColor,
    required this.accentColor,
    required this.animate,
    required this.glowIntensity,
    this.textAlign = TextAlign.left,
  });

  final int lineIndex;
  final LyricLine line;
  final Duration lineEnd;
  final List<LyricWord> Function(int lineIndex, LyricLine line, Duration lineEnd)
      resolveWords;
  final Duration position;
  final int totalOffsetMs;
  final TextStyle baseStyle;
  final Color activeColor;
  final Color unsungColor;
  final Color accentColor;
  final bool animate;
  final double glowIntensity;
  final TextAlign textAlign;

  static const int _longWordMinChars = 4;
  static const int _longWordMinDurationMs = 380;

  @override
  Widget build(BuildContext context) {
    final adjustedPos = position - Duration(milliseconds: totalOffsetMs);

    if (!animate) {
      return Text(
        line.text,
        textAlign: textAlign,
        style: baseStyle.copyWith(color: activeColor, shadows: null),
      );
    }

    final words = resolveWords(lineIndex, line, lineEnd);
    if (words.isEmpty) {
      return Text(
        line.text,
        textAlign: textAlign,
        style: baseStyle.copyWith(
          color: activeColor,
          shadows: _buildGlowShadows(1.0),
        ),
      );
    }

    final spans = <InlineSpan>[];
    for (final word in words) {
      final wordStart = word.timestamp;
      final wordEnd = word.endTimestamp ?? lineEnd;
      final wordDurationMs =
          (wordEnd - wordStart).inMilliseconds.clamp(0, 60000);

      final double wordProgress;
      if (adjustedPos <= wordStart) {
        wordProgress = 0.0;
      } else if (adjustedPos >= wordEnd || wordDurationMs <= 0) {
        wordProgress = 1.0;
      } else {
        wordProgress = ((adjustedPos - wordStart).inMicroseconds /
                math.max(1, (wordEnd - wordStart).inMicroseconds))
            .clamp(0.0, 1.0);
      }

      final visibleWord = word.trimmedText;
      final shouldUseLetterAnimation = line.hasWordTimings &&
          visibleWord.characters.length >= _longWordMinChars &&
          wordDurationMs >= _longWordMinDurationMs &&
          wordProgress > 0.0 &&
          wordProgress < 1.0;

      if (shouldUseLetterAnimation) {
        final trailingStart = word.text.indexOf(visibleWord) + visibleWord.length;
        final leadingSpace = word.text.substring(0, word.text.indexOf(visibleWord));
        final trailingSpace =
            trailingStart < word.text.length ? word.text.substring(trailingStart) : '';

        if (leadingSpace.isNotEmpty) {
          spans.add(TextSpan(text: leadingSpace, style: baseStyle));
        }
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: _LetterAnimatedWord(
              word: visibleWord,
              progress: wordProgress,
              baseStyle: baseStyle,
              activeColor: activeColor,
              unsungColor: unsungColor,
              accentColor: accentColor,
              glowIntensity: glowIntensity,
            ),
          ),
        );
        if (trailingSpace.isNotEmpty) {
          spans.add(TextSpan(text: trailingSpace, style: baseStyle));
        }
      } else {
        final eased = Curves.easeOut.transform(wordProgress);
        final color = Color.lerp(unsungColor, activeColor, eased) ?? activeColor;
        final glowFactor = wordProgress > 0.0
            ? (wordProgress < 1.0 ? 0.55 + 0.45 * math.sin(wordProgress * math.pi) : 0.65)
            : 0.0;
        spans.add(
          TextSpan(
            text: word.text,
            style: baseStyle.copyWith(
              color: color,
              shadows: glowFactor > 0.0 ? _buildGlowShadows(glowFactor) : null,
            ),
          ),
        );
      }
    }

    return Semantics(
      label: line.text,
      child: Text.rich(
        TextSpan(children: spans),
        textAlign: textAlign,
      ),
    );
  }

  List<Shadow>? _buildGlowShadows(double strength) {
    final effectiveGlow = (glowIntensity * strength).clamp(0.0, 1.0);
    if (effectiveGlow <= 0.01) return null;
    final tint = Color.lerp(Colors.white, accentColor, 0.25) ?? Colors.white;
    return [
      Shadow(
        color: Colors.white.withValues(alpha: 0.42 * effectiveGlow),
        blurRadius: 14 * effectiveGlow,
      ),
      Shadow(
        color: tint.withValues(alpha: 0.26 * effectiveGlow),
        blurRadius: 24 * effectiveGlow,
      ),
    ];
  }
}

class _LetterAnimatedWord extends StatelessWidget {
  const _LetterAnimatedWord({
    required this.word,
    required this.progress,
    required this.baseStyle,
    required this.activeColor,
    required this.unsungColor,
    required this.accentColor,
    required this.glowIntensity,
  });

  final String word;
  final double progress;
  final TextStyle baseStyle;
  final Color activeColor;
  final Color unsungColor;
  final Color accentColor;
  final double glowIntensity;

  @override
  Widget build(BuildContext context) {
    final chars = word.characters.toList(growable: false);
    final count = chars.length;
    if (count == 0) return const SizedBox.shrink();

    final denom = count + 0.65;
    final span = 1.6 / denom;
    final tint = Color.lerp(Colors.white, accentColor, 0.28) ?? Colors.white;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: List<Widget>.generate(count, (i) {
        final start = i / denom;
        final charT = ((progress - start) / span).clamp(0.0, 1.0);
        final eased = Curves.easeOutCubic.transform(charT);
        final bell = math.sin(charT * math.pi);
        final scale = 1.0 + (0.075 * bell);
        final dy = -2.5 * bell;
        final color = Color.lerp(unsungColor, activeColor, eased) ?? activeColor;
        final glowStrength =
            charT > 0.0 ? (0.45 + 0.55 * bell) * glowIntensity : 0.0;

        return Transform.translate(
          offset: Offset(0, dy),
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.bottomCenter,
            child: Text(
              chars[i],
              style: baseStyle.copyWith(
                color: color,
                shadows: glowStrength > 0.01
                    ? [
                        Shadow(
                          color: Colors.white
                              .withValues(alpha: 0.45 * glowStrength),
                          blurRadius: 12 * glowStrength,
                        ),
                        Shadow(
                          color: tint.withValues(alpha: 0.30 * glowStrength),
                          blurRadius: 20 * glowStrength,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
        );
      }, growable: false),
    );
  }
}

class _FrostedSyncPill extends StatelessWidget {
  const _FrostedSyncPill({
    required this.label,
    required this.immersiveLightText,
    required this.enableBlur,
    required this.onTap,
  });

  final String label;
  final bool immersiveLightText;
  final bool enableBlur;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasProviderScope =
        context.findAncestorWidgetOfExactType<UncontrolledProviderScope>() !=
            null;
    if (!hasProviderScope) {
      return _buildPill(
        context,
        appearance: const AppearanceSettings(),
        deviceTier: DeviceTier.midRange,
        fasterGlass: false,
      );
    }

    return Consumer(
      builder: (context, ref, _) {
        final appearance =
            ref.watch(appearanceSettingsProvider.select((s) => s.value)) ??
                const AppearanceSettings();
        final deviceTier =
            ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
        final fasterGlass = ref.watch(shouldUseFasterGlassProvider);
        return _buildPill(
          context,
          appearance: appearance,
          deviceTier: deviceTier,
          fasterGlass: fasterGlass,
        );
      },
    );
  }

  Widget _buildPill(
    BuildContext context, {
    required AppearanceSettings appearance,
    required DeviceTier deviceTier,
    required bool fasterGlass,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final spec = GlassContainer.resolveSpec(
      appearance: appearance,
      deviceTier: deviceTier,
      fasterGlass: fasterGlass,
      reduceMotion: reduceMotion || !enableBlur,
      isDark: isDark,
    );
    final useBackdrop = enableBlur && spec.useBackdropFilter;

    final fgColor = immersiveLightText ? Colors.white : theme.colorScheme.onSurface;
    final bgColor = immersiveLightText
        ? Colors.white.withValues(
            alpha: useBackdrop
                ? (appearance.glassOpacity * 0.75 + 0.08).clamp(0.10, 0.45)
                : 0.22,
          )
        : theme.colorScheme.surfaceContainerHigh.withValues(
            alpha: useBackdrop ? spec.tintOpacity : 0.94,
          );
    final borderColor = immersiveLightText
        ? Colors.white.withValues(alpha: useBackdrop ? 0.26 : 0.18)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);

    Widget pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor, width: 0.9),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sync_rounded, size: 16, color: fgColor),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: fgColor,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );

    if (useBackdrop) {
      pill = RepaintBoundary(
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: spec.effectiveBlur,
            sigmaY: spec.effectiveBlur,
            tileMode: TileMode.clamp,
          ),
          child: pill,
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: pill,
        ),
      ),
    );
  }
}
