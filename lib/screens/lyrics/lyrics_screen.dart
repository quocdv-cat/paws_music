// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/lyrics/lrc_parser.dart';
import '../../models/song.dart';
import '../../providers/lyrics_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/glass_container.dart';

class LyricsScreen extends ConsumerStatefulWidget {
  const LyricsScreen({super.key});

  @override
  ConsumerState<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends ConsumerState<LyricsScreen> {
  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  final ScrollController _scrollController = ScrollController();
  bool _userIsScrolling = false;
  bool _showOffsetBar = true;
  bool _isFetchingOnline = false;
  Timer? _resumeAutoScrollTimer;
  int _lastScrolledIndex = -1;

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _handleBack(BuildContext context) {
    HapticFeedback.lightImpact();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    GoRouter.maybeOf(context)?.go(AppRoutes.home);
  }

  void _scrollToIndex(int index, int totalLines) {
    if (_userIsScrolling || !_scrollController.hasClients || index < 0) return;
    if (index == _lastScrolledIndex) return;

    _lastScrolledIndex = index;

    const itemHeight = 68.0;
    final viewportHeight = _scrollController.position.viewportDimension;
    final centerBias = viewportHeight > 0 ? viewportHeight * 0.32 : 140.0;
    final targetOffset = (index * itemHeight) - centerBias;
    final clampedOffset = targetOffset.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );

    _scrollController.animateTo(
      clampedOffset,
      duration: const Duration(milliseconds: 380),
      curve: Curves.easeOutCubic,
    );
  }

  void _onUserScrollStart() {
    _resumeAutoScrollTimer?.cancel();
    if (!_userIsScrolling) {
      setState(() => _userIsScrolling = true);
    }

    _resumeAutoScrollTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() => _userIsScrolling = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentSongAsync = ref.watch(currentSongProvider);
    final lyricsAsync = ref.watch(currentSongLyricsProvider);
    final activeIndex = ref.watch(activeLyricIndexProvider);
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final appearance = ref.watch(appearanceSettingsProvider).value;
    final usePureBlack = (appearance?.usePureBlack ?? false) && isDark;

    return Scaffold(
      backgroundColor: isDark ? Colors.black : theme.scaffoldBackgroundColor,
      body: currentSongAsync.when(
        data: (song) {
          if (song == null) {
            return SafeArea(
              child: Column(
                children: [
                  _buildHeader(context, null, strings),
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No song currently playing.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          final hasArtwork =
              song.artworkPath != null && song.artworkPath!.trim().isNotEmpty;

          return Stack(
            children: [
              // Ambient OLED / light canvas
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? [
                              theme.colorScheme.primary
                                  .withValues(alpha: usePureBlack ? 0.14 : 0.20),
                              Colors.black,
                              Colors.black,
                            ]
                          : [
                              theme.colorScheme.primary.withValues(alpha: 0.12),
                              theme.scaffoldBackgroundColor,
                              theme.scaffoldBackgroundColor,
                            ],
                    ),
                  ),
                ),
              ),
              if (hasArtwork && !usePureBlack && !_isTestEnv) ...[
                Positioned.fill(
                  child: Opacity(
                    opacity: isDark ? 0.20 : 0.08,
                    child: ArtworkImage(
                      artworkPath: song.artworkPath,
                      fit: BoxFit.cover,
                      size: 400,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 34.0, sigmaY: 34.0),
                    child: Container(
                      color: isDark
                          ? Colors.black.withValues(alpha: 0.62)
                          : theme.scaffoldBackgroundColor
                              .withValues(alpha: 0.72),
                    ),
                  ),
                ),
              ],

              SafeArea(
                child: Column(
                  children: [
                    _buildHeader(context, song, strings),
                    Expanded(
                      child: lyricsAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text('Error loading lyrics: $e'),
                          ),
                        ),
                        data: (lyrics) {
                          if (lyrics == null || lyrics.isEmpty) {
                            return _buildEmptyState(context, song, strings);
                          }

                          if (lyrics.isSynced) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) {
                                _scrollToIndex(
                                  activeIndex,
                                  lyrics.lines.length,
                                );
                              }
                            });
                            return _buildSyncedLyricsList(
                              context,
                              lyrics,
                              activeIndex,
                              isDark,
                            );
                          }
                          return _buildUnsyncedLyricsView(
                            context,
                            lyrics,
                            isDark,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // Return to current sync floating pill
              if (_userIsScrolling &&
                  lyricsAsync.value?.isSynced == true &&
                  activeIndex >= 0)
                Positioned(
                  bottom: _showOffsetBar ? 136 : 84,
                  right: 16,
                  child: SafeArea(
                    top: false,
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.sync_rounded, size: 18),
                      label: const Text('Back to line'),
                      onPressed: () {
                        setState(() => _userIsScrolling = false);
                        final count = lyricsAsync.value?.lines.length ?? 0;
                        _lastScrolledIndex = -1;
                        _scrollToIndex(activeIndex, count);
                      },
                    ),
                  ),
                ),

              // Floating Pill Toolbar: Bluetooth Delay Offset + Tap-to-Sync + LrcLib Refetch
              Positioned(
                left: 16,
                right: 16,
                bottom: 12,
                child: SafeArea(
                  top: false,
                  child: _FloatingLyricsToolbar(
                    song: song,
                    strings: strings,
                    isFetchingOnline: _isFetchingOnline,
                    showDelayRow: _showOffsetBar,
                    onToggleDelayRow: () =>
                        setState(() => _showOffsetBar = !_showOffsetBar),
                    onRefetchLrcLib: () => _fetchOnlineLyrics(context, song),
                    onTapToSync: () {
                      final currentLyrics =
                          ref.read(currentSongLyricsProvider).asData?.value;
                      _showTapToSyncSheet(context, song.id, currentLyrics);
                    },
                  ),
                ),
              ),
            ],
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Player error: $e')),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, Song? song, AppStrings strings) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          _LyricsCircleButton(
            icon: Icons.arrow_back_rounded,
            tooltip: strings.close,
            onPressed: () => _handleBack(context),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  song?.title ?? strings.lyrics,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                if (song != null)
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (song != null) ...[
            const SizedBox(width: 8),
            _LyricsCircleButton(
              icon: Icons.av_timer_rounded,
              tooltip: strings.lyricsDelayOffset,
              isHighlighted: _showOffsetBar,
              onPressed: () =>
                  setState(() => _showOffsetBar = !_showOffsetBar),
            ),
            const SizedBox(width: 8),
            Material(
              color: isDark
                  ? const Color(0xFF1A1A22)
                  : theme.colorScheme.surfaceContainerHighest,
              shape: CircleBorder(
                side: BorderSide(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.45),
                ),
              ),
              child: PopupMenuButton<String>(
                tooltip: 'More lyric options',
                icon: Icon(
                  Icons.more_horiz_rounded,
                  color: theme.colorScheme.onSurface,
                  size: 20,
                ),
                onSelected: (value) => _handleMenuAction(context, value),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'fetch_online',
                    child: Row(
                      children: [
                        const Icon(Icons.cloud_download_outlined, size: 20),
                        const SizedBox(width: 10),
                        Text(strings.fetchFromLrcLib),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'import',
                    child: Row(
                      children: [
                        Icon(Icons.file_upload_outlined, size: 20),
                        SizedBox(width: 10),
                        Text('Import .lrc file'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'edit',
                    child: Row(
                      children: [
                        Icon(Icons.edit_note_rounded, size: 20),
                        SizedBox(width: 10),
                        Text('Edit / Add lyrics'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'sync',
                    child: Row(
                      children: [
                        const Icon(Icons.timer_rounded, size: 20),
                        const SizedBox(width: 10),
                        Text(strings.tapToSync),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                          color: Colors.red,
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Clear lyrics',
                          style: TextStyle(color: Colors.red),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    Song song,
    AppStrings strings,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(28, 32, 28, 150),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 88,
              height: 88,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isDark
                    ? const Color(0xFF1A1A22)
                    : theme.colorScheme.surfaceContainerHighest,
                border: Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.45),
                ),
              ),
              child: Icon(
                Icons.lyrics_outlined,
                size: 42,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'No lyrics available.',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Fetch synced LRC from LrcLib, import an .lrc file, or paste lyrics manually.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _isFetchingOnline
                      ? null
                      : () => _fetchOnlineLyrics(context, song),
                  icon: _isFetchingOnline
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_download_rounded),
                  label: Text(
                    _isFetchingOnline
                        ? 'Searching...'
                        : strings.fetchFromLrcLib,
                  ),
                ),
                FilledButton.tonalIcon(
                  onPressed: () => _importLrc(context, song.id),
                  icon: const Icon(Icons.file_upload_outlined),
                  label: const Text('Import .lrc'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showEditLyricsDialog(context, song.id, ''),
                  icon: const Icon(Icons.edit_note_rounded),
                  label: const Text('Add manually'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncedLyricsList(
    BuildContext context,
    ParsedLyrics lyrics,
    int activeIndex,
    bool isDark,
  ) {
    final theme = Theme.of(context);
    final activeColor = theme.colorScheme.onSurface;
    final inactiveColor = theme.colorScheme.onSurface.withValues(
      alpha: isDark ? 0.36 : 0.40,
    );

    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is UserScrollNotification) {
          _onUserScrollStart();
        }
        return false;
      },
      child: ListView.builder(
        controller: _scrollController,
        padding: EdgeInsets.fromLTRB(
          20,
          24,
          20,
          _showOffsetBar ? 156 : 104,
        ),
        itemCount: lyrics.lines.length,
        itemBuilder: (context, index) {
          final line = lyrics.lines[index];
          final isActive = index == activeIndex;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              ref.read(audioPlayerServiceProvider).seek(line.timestamp);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(
                vertical: 12.0,
                horizontal: 14.0,
              ),
              margin: const EdgeInsets.symmetric(vertical: 4.0),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                color: isActive
                    ? (isDark
                        ? Colors.white.withValues(alpha: 0.08)
                        : theme.colorScheme.primaryContainer
                            .withValues(alpha: 0.45))
                    : Colors.transparent,
                border: isActive
                    ? Border.all(
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.12)
                            : theme.colorScheme.primary.withValues(alpha: 0.25),
                      )
                    : null,
              ),
              child: AnimatedScale(
                scale: isActive ? 1.03 : 1.0,
                alignment: Alignment.centerLeft,
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                child: (isActive && line.hasWordTimings)
                    ? _KaraokeWordLine(line: line)
                    : Text(
                        line.text,
                        style: TextStyle(
                          fontSize: isActive ? 22 : 17.5,
                          fontWeight:
                              isActive ? FontWeight.w800 : FontWeight.w600,
                          letterSpacing: isActive ? -0.3 : -0.1,
                          color: isActive ? activeColor : inactiveColor,
                          height: 1.42,
                        ),
                      ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildUnsyncedLyricsView(
    BuildContext context,
    ParsedLyrics lyrics,
    bool isDark,
  ) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        26,
        24,
        26,
        _showOffsetBar ? 156 : 104,
      ),
      child: Center(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: lyrics.lines.map((line) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: Text(
                line.text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurface.withValues(
                    alpha: isDark ? 0.92 : 0.88,
                  ),
                  height: 1.6,
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  Future<void> _handleMenuAction(BuildContext context, String action) async {
    final playerState = ref.read(playerStateStreamProvider).asData?.value;
    final song = playerState?.currentSong;
    if (song == null) return;

    switch (action) {
      case 'fetch_online':
        await _fetchOnlineLyrics(context, song);
      case 'import':
        await _importLrc(context, song.id);
      case 'edit':
        final currentLyrics = ref.read(currentSongLyricsProvider).asData?.value;
        if (context.mounted) {
          _showEditLyricsDialog(context, song.id, currentLyrics?.rawText ?? '');
        }
      case 'sync':
        final currentLyrics = ref.read(currentSongLyricsProvider).asData?.value;
        if (context.mounted) {
          _showTapToSyncSheet(context, song.id, currentLyrics);
        }
      case 'delete':
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Clear Lyrics'),
            content: const Text(
              'Are you sure you want to remove lyrics for this song?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Clear'),
              ),
            ],
          ),
        );
        if (confirmed == true) {
          await ref.read(lyricsRepositoryProvider).deleteLyricsForSong(song.id);
          ref.invalidate(currentSongLyricsProvider);
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Lyrics cleared')),
            );
          }
        }
    }
  }

  Future<void> _fetchOnlineLyrics(BuildContext context, Song song) async {
    if (_isFetchingOnline) return;
    setState(() => _isFetchingOnline = true);
    try {
      final repo = ref.read(lyricsRepositoryProvider);
      final parsed = await repo.fetchAndCacheFromLrcLib(song);
      ref.invalidate(currentSongLyricsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              parsed != null
                  ? 'Lyrics loaded from LrcLib (${parsed.isSynced ? 'Synced' : 'Plain'})'
                  : 'No lyrics found on LrcLib for "${song.title}"',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('LrcLib error: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isFetchingOnline = false);
      }
    }
  }

  Future<void> _importLrc(BuildContext context, String songId) async {
    final repo = ref.read(lyricsRepositoryProvider);
    final lyrics = await repo.importLyricsFile(songId);
    if (lyrics != null) {
      ref.invalidate(currentSongLyricsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Lyrics imported successfully')),
        );
      }
    }
  }

  Future<void> _showEditLyricsDialog(
    BuildContext context,
    String songId,
    String initialText,
  ) async {
    final textController = TextEditingController(text: initialText);

    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit / Paste Lyrics'),
          content: SizedBox(
            width: double.maxFinite,
            height: 300,
            child: TextField(
              controller: textController,
              maxLines: null,
              expands: true,
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                hintText: 'Paste .lrc format or plain text lyrics here...',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final content = textController.text.trim();
                final repo = ref.read(lyricsRepositoryProvider);
                if (content.isEmpty) {
                  await repo.deleteLyricsForSong(songId);
                } else {
                  await repo.saveLyricsForSong(songId, content);
                }
                ref.invalidate(currentSongLyricsProvider);
                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Lyrics saved')),
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    textController.dispose();
  }

  void _showTapToSyncSheet(
    BuildContext context,
    String songId,
    ParsedLyrics? currentLyrics,
  ) {
    final lines = (currentLyrics != null && currentLyrics.lines.isNotEmpty)
        ? currentLyrics.lines
            .map((l) => l.text)
            .where((t) => t.trim().isNotEmpty)
            .toList()
        : <String>[];

    if (lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add plain lyrics first via "Edit / Add lyrics".'),
        ),
      );
      return;
    }

    final timestamps = List<Duration?>.filled(lines.length, null);
    var activeCursor = 0;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final playerSvc = ref.read(audioPlayerServiceProvider);
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.78,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Tap-to-Sync Lyrics',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      FilledButton(
                        onPressed: () async {
                          final buffer = StringBuffer();
                          for (var i = 0; i < lines.length; i++) {
                            final ts = timestamps[i];
                            if (ts != null) {
                              final mm = ts.inMinutes
                                  .remainder(60)
                                  .toString()
                                  .padLeft(2, '0');
                              final ss = ts.inSeconds
                                  .remainder(60)
                                  .toString()
                                  .padLeft(2, '0');
                              final cs =
                                  ((ts.inMilliseconds.remainder(1000)) ~/ 10)
                                      .toString()
                                      .padLeft(2, '0');
                              buffer.writeln('[$mm:$ss.$cs] ${lines[i]}');
                            } else {
                              buffer.writeln(lines[i]);
                            }
                          }
                          await ref
                              .read(lyricsRepositoryProvider)
                              .saveLyricsForSong(songId, buffer.toString());
                          ref.invalidate(currentSongLyricsProvider);
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Synced LRC lyrics saved!'),
                              ),
                            );
                          }
                        },
                        child: const Text('Save LRC'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    itemCount: lines.length,
                    itemBuilder: (_, i) {
                      final ts = timestamps[i];
                      final isSelected = i == activeCursor;
                      final tsLabel = ts == null
                          ? '--:--.--'
                          : '${ts.inMinutes.remainder(60).toString().padLeft(2, '0')}:${ts.inSeconds.remainder(60).toString().padLeft(2, '0')}.${((ts.inMilliseconds.remainder(1000)) ~/ 10).toString().padLeft(2, '0')}';

                      return ListTile(
                        selected: isSelected,
                        leading: Text(
                          tsLabel,
                          style: TextStyle(
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: isSelected
                                ? Theme.of(ctx).colorScheme.primary
                                : Theme.of(ctx).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        title: Text(lines[i]),
                        onTap: () => setSheetState(() => activeCursor = i),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () {
                        setSheetState(() {
                          timestamps[activeCursor] =
                              playerSvc.currentState.position;
                          if (activeCursor < lines.length - 1) {
                            activeCursor++;
                          }
                        });
                      },
                      icon: const Icon(Icons.touch_app_rounded),
                      label: Text(
                        activeCursor < lines.length
                            ? 'Stamp Line ${activeCursor + 1} / ${lines.length}'
                            : 'Done',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _LyricsCircleButton extends StatelessWidget {
  const _LyricsCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isHighlighted = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isHighlighted;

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
          color: isHighlighted
              ? theme.colorScheme.primary.withValues(alpha: 0.20)
              : (isDark
                  ? const Color(0xFF1A1A22)
                  : theme.colorScheme.surfaceContainerHighest),
          shape: CircleBorder(
            side: BorderSide(
              color: isHighlighted
                  ? theme.colorScheme.primary.withValues(alpha: 0.55)
                  : (isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.45)),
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
                size: 20,
                color: isHighlighted
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KaraokeWordLine extends ConsumerWidget {
  const _KaraokeWordLine({required this.line});

  final LyricLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos =
        ref.watch(playbackProgressProvider).asData?.value.position ??
            Duration.zero;
    final delayMs = ref.watch(lyricsDelayMsProvider);
    final activeWordIdx =
        line.findActiveWordIndex(pos, extraOffsetMs: delayMs);
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final unsungColor = theme.colorScheme.onSurface.withValues(alpha: 0.45);

    return RichText(
      text: TextSpan(
        children: List.generate(line.words.length, (i) {
          final isSung = i <= activeWordIdx;
          return TextSpan(
            text: line.words[i].text,
            style: TextStyle(
              fontFamily: theme.textTheme.bodyLarge?.fontFamily,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              height: 1.42,
              color: isSung ? accent : unsungColor,
            ),
          );
        }),
      ),
    );
  }
}

class _FloatingLyricsToolbar extends ConsumerWidget {
  const _FloatingLyricsToolbar({
    required this.song,
    required this.strings,
    required this.isFetchingOnline,
    required this.showDelayRow,
    required this.onToggleDelayRow,
    required this.onRefetchLrcLib,
    required this.onTapToSync,
  });

  final Song song;
  final AppStrings strings;
  final bool isFetchingOnline;
  final bool showDelayRow;
  final VoidCallback onToggleDelayRow;
  final VoidCallback onRefetchLrcLib;
  final VoidCallback onTapToSync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final delayMs = ref.watch(lyricsDelayMsProvider);
    final notifier = ref.read(lyricsDelayMsProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final sign = delayMs > 0 ? '+' : '';

    return GlassContainer(
      borderRadius: BorderRadius.circular(26),
      tintColor: isDark
          ? const Color(0xFF16161C)
          : theme.colorScheme.surfaceContainerHigh,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDelayRow) ...[
            Row(
              children: [
                Expanded(
                  child: _ToolbarStepChip(
                    label: '-500ms',
                    onTap: () => notifier.adjust(-500),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _ToolbarStepChip(
                    label: '-100ms',
                    onTap: () => notifier.adjust(-100),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => notifier.reset(),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: delayMs != 0
                            ? theme.colorScheme.primary.withValues(alpha: 0.18)
                            : (isDark
                                ? const Color(0xFF22222C)
                                : theme.colorScheme.surfaceContainerHighest),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$sign$delayMs ms',
                          maxLines: 1,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: delayMs != 0
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _ToolbarStepChip(
                    label: '+100ms',
                    onTap: () => notifier.adjust(100),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _ToolbarStepChip(
                    label: '+500ms',
                    onTap: () => notifier.adjust(500),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              _ToolbarActionPill(
                icon: Icons.av_timer_rounded,
                label: '$sign$delayMs ms',
                isActive: showDelayRow || delayMs != 0,
                onTap: onToggleDelayRow,
              ),
              _ToolbarActionPill(
                icon: Icons.timer_rounded,
                label: strings.tapToSync,
                onTap: onTapToSync,
              ),
              _ToolbarActionPill(
                icon: isFetchingOnline
                    ? Icons.hourglass_top_rounded
                    : Icons.cloud_download_outlined,
                label: isFetchingOnline ? 'Fetching...' : 'LrcLib',
                onTap: isFetchingOnline ? null : onRefetchLrcLib,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ToolbarStepChip extends StatelessWidget {
  const _ToolbarStepChip({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      color: isDark
          ? const Color(0xFF1A1A22)
          : theme.colorScheme.surfaceContainerHighest,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolbarActionPill extends StatelessWidget {
  const _ToolbarActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.isActive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fgColor =
        isActive ? theme.colorScheme.primary : theme.colorScheme.onSurface;

    return Material(
      color: isActive
          ? theme.colorScheme.primary.withValues(alpha: 0.16)
          : (isDark
              ? const Color(0xFF1A1A22)
              : theme.colorScheme.surfaceContainerHighest),
      shape: StadiumBorder(
        side: BorderSide(
          color: isActive
              ? theme.colorScheme.primary.withValues(alpha: 0.45)
              : (isDark
                  ? Colors.white.withValues(alpha: 0.08)
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.45)),
        ),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fgColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fgColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
