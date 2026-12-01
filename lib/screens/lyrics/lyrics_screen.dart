// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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
  final ScrollController _scrollController = ScrollController();
  bool _userIsScrolling = false;
  bool _showOffsetControls = false;
  bool _isFetchingOnline = false;
  Timer? _resumeAutoScrollTimer;
  int _lastScrolledIndex = -1;

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToIndex(int index, int totalLines) {
    if (_userIsScrolling || !_scrollController.hasClients || index < 0) return;
    if (index == _lastScrolledIndex) return;

    _lastScrolledIndex = index;

    // Approximate height per item for smooth centering
    const itemHeight = 64.0;
    final targetOffset = (index * itemHeight) - 150.0;
    final clampedOffset = targetOffset.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );

    _scrollController.animateTo(
      clampedOffset,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );
  }

  void _onUserScrollStart() {
    _resumeAutoScrollTimer?.cancel();
    setState(() {
      _userIsScrolling = true;
    });

    _resumeAutoScrollTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        setState(() {
          _userIsScrolling = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentSongAsync = ref.watch(currentSongProvider);
    final lyricsAsync = ref.watch(currentSongLyricsProvider);
    final activeIndex = ref.watch(activeLyricIndexProvider);
    final theme = Theme.of(context);

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: currentSongAsync.when(
          data: (song) {
            if (song == null) return const Text('Lyrics');
            return Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  song.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  song.artist,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface.withOpacity(0.7),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            );
          },
          loading: () => const Text('Lyrics'),
          error: (_, _) => const Text('Lyrics'),
        ),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          IconButton(
            icon: Icon(
              Icons.av_timer_rounded,
              color: _showOffsetControls ? theme.colorScheme.primary : null,
            ),
            tooltip: ref.watch(appStringsProvider).lyricsDelayOffset,
            onPressed: () {
              setState(() => _showOffsetControls = !_showOffsetControls);
            },
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded),
            onSelected: (value) => _handleMenuAction(context, value),
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'fetch_online',
                child: Row(
                  children: [
                    const Icon(Icons.cloud_download_outlined, size: 20),
                    const SizedBox(width: 8),
                    Text(ref.read(appStringsProvider).fetchFromLrcLib),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'import',
                child: Row(
                  children: [
                    Icon(Icons.file_upload_outlined, size: 20),
                    SizedBox(width: 8),
                    Text('Import .lrc file'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'edit',
                child: Row(
                  children: [
                    Icon(Icons.edit_note_rounded, size: 20),
                    SizedBox(width: 8),
                    Text('Edit / Add lyrics'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'sync',
                child: Row(
                  children: [
                    Icon(Icons.timer_rounded, size: 20),
                    SizedBox(width: 8),
                    Text('Tap-to-Sync timestamps'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(Icons.delete_outline_rounded, size: 20, color: Colors.red),
                    SizedBox(width: 8),
                    Text('Clear lyrics', style: TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: currentSongAsync.when(
        data: (song) {
          if (song == null) {
            return const Center(child: Text('No song currently playing.'));
          }

          return Stack(
            children: [
              // Blurred artwork background
              if (song.artworkPath != null && song.artworkPath!.isNotEmpty) ...[
                Positioned.fill(
                  child: ArtworkImage(
                    artworkPath: song.artworkPath,
                    fit: BoxFit.cover,
                    size: 400,
                  ),
                ),
                Positioned.fill(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 30.0, sigmaY: 30.0),
                    child: Container(
                      color: Colors.black.withOpacity(0.65),
                    ),
                  ),
                ),
              ],

              SafeArea(
                child: lyricsAsync.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('Error loading lyrics: $e')),
                  data: (lyrics) {
                    if (lyrics == null || lyrics.isEmpty) {
                      return _buildEmptyState(context, song);
                    }

                    if (lyrics.isSynced) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        _scrollToIndex(activeIndex, lyrics.lines.length);
                      });
                      return _buildSyncedLyricsList(context, lyrics, activeIndex);
                    } else {
                      return _buildUnsyncedLyricsView(context, lyrics);
                    }
                  },
                ),
              ),

              // Return to current sync button
              if (_userIsScrolling && lyricsAsync.value?.isSynced == true && activeIndex >= 0)
                Positioned(
                  bottom: _showOffsetControls ? 96 : 24,
                  right: 24,
                  child: FloatingActionButton.extended(
                    icon: const Icon(Icons.sync_rounded),
                    label: const Text('Back to line'),
                    onPressed: () {
                      setState(() {
                        _userIsScrolling = false;
                      });
                      final count = lyricsAsync.value?.lines.length ?? 0;
                      _scrollToIndex(activeIndex, count);
                    },
                  ),
                ),

              // Bluetooth / Lyrics Delay Offset bar
              if (_showOffsetControls)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 16,
                  child: SafeArea(
                    top: false,
                    child: _LyricsOffsetBar(),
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

  Widget _buildEmptyState(BuildContext context, Song song) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.5),
              ),
              child: const Icon(
                Icons.lyrics_outlined,
                size: 56,
                color: Colors.white70,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'No lyrics available.',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Import an .lrc file or paste lyrics to sing along.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: Colors.white.withOpacity(0.7),
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _isFetchingOnline ? null : () => _fetchOnlineLyrics(context, song),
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
                        : ref.watch(appStringsProvider).fetchFromLrcLib,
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
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white60),
                  ),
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
  ) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is UserScrollNotification) {
          _onUserScrollStart();
        }
        return false;
      },
      child: ListView.builder(
        controller: _scrollController,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        itemCount: lyrics.lines.length,
        itemBuilder: (context, index) {
          final line = lyrics.lines[index];
          final isActive = index == activeIndex;

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              ref.read(audioPlayerServiceProvider).seek(line.timestamp);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 12.0),
              margin: const EdgeInsets.symmetric(vertical: 4.0),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  color: isActive
                      ? Theme.of(context).colorScheme.primaryContainer.withOpacity(0.25)
                      : Colors.transparent,
                ),
                child: (isActive && line.hasWordTimings)
                    ? _KaraokeWordLine(line: line)
                    : Text(
                        line.text,
                        style: TextStyle(
                          fontSize: isActive ? 22 : 17,
                          fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                          color: isActive
                              ? Colors.white
                              : Colors.white.withOpacity(0.45),
                          height: 1.4,
                        ),
                      ),
              ),
          );
        },
      ),
    );
  }

  Widget _buildUnsyncedLyricsView(BuildContext context, ParsedLyrics lyrics) {
    return SingleChildScrollView(
      controller: _scrollController,
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
      child: Center(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: lyrics.lines.map((line) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6.0),
              child: Text(
                line.text,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w500,
                  color: Colors.white,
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
            content: const Text('Are you sure you want to remove lyrics for this song?'),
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

  void _showEditLyricsDialog(BuildContext context, String songId, String initialText) {
    final textController = TextEditingController(text: initialText);

    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit / Paste Lyrics'),
          content: SizedBox(
            width: double.maxFinite,
            height: 320,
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
  }

  void _showTapToSyncSheet(
    BuildContext context,
    String songId,
    ParsedLyrics? currentLyrics,
  ) {
    final lines = (currentLyrics != null && currentLyrics.lines.isNotEmpty)
        ? currentLyrics.lines.map((l) => l.text).where((t) => t.trim().isNotEmpty).toList()
        : <String>[];

    if (lines.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add plain lyrics first via "Edit / Add lyrics".')),
      );
      return;
    }

    final timestamps = List<Duration?>.filled(lines.length, null);
    var activeCursor = 0;

    showModalBottomSheet(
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
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                      ),
                      FilledButton(
                        onPressed: () async {
                          final buffer = StringBuffer();
                          for (var i = 0; i < lines.length; i++) {
                            final ts = timestamps[i];
                            if (ts != null) {
                              final mm = ts.inMinutes.remainder(60).toString().padLeft(2, '0');
                              final ss = ts.inSeconds.remainder(60).toString().padLeft(2, '0');
                              final cs = ((ts.inMilliseconds.remainder(1000)) ~/ 10)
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
                              const SnackBar(content: Text('Synced LRC lyrics saved!')),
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
                          timestamps[activeCursor] = playerSvc.currentState.position;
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

class _KaraokeWordLine extends ConsumerWidget {
  const _KaraokeWordLine({required this.line});

  final LyricLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(playbackProgressProvider).asData?.value.position ?? Duration.zero;
    final delayMs = ref.watch(lyricsDelayMsProvider);
    final activeWordIdx = line.findActiveWordIndex(pos, extraOffsetMs: delayMs);
    final accent = Theme.of(context).colorScheme.primary;

    return RichText(
      text: TextSpan(
        children: List.generate(line.words.length, (i) {
          final isSung = i <= activeWordIdx;
          return TextSpan(
            text: line.words[i].text,
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              height: 1.4,
              color: isSung ? accent : Colors.white.withValues(alpha: 0.55),
            ),
          );
        }),
      ),
    );
  }
}

class _LyricsOffsetBar extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final delayMs = ref.watch(lyricsDelayMsProvider);
    final notifier = ref.read(lyricsDelayMsProvider.notifier);
    final sign = delayMs > 0 ? '+' : '';

    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      borderRadius: BorderRadius.circular(16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            tooltip: '-500 ms',
            icon: const Icon(Icons.fast_rewind_rounded),
            onPressed: () => notifier.adjust(-500),
          ),
          TextButton(
            onPressed: () => notifier.adjust(-100),
            child: const Text('-100ms'),
          ),
          GestureDetector(
            onTap: () => notifier.reset(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$sign$delayMs ms',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const Text(
                  'Tap to reset',
                  style: TextStyle(fontSize: 10),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => notifier.adjust(100),
            child: const Text('+100ms'),
          ),
          IconButton(
            tooltip: '+500 ms',
            icon: const Icon(Icons.fast_forward_rounded),
            onPressed: () => notifier.adjust(500),
          ),
        ],
      ),
    );
  }
}
