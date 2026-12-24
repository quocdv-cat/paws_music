import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/audio_player_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_utils.dart';
import '../../models/song.dart';
import '../../providers/library_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../widgets/artwork_image.dart';
import '../../widgets/empty_state_view.dart';

class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  void _handleBack(BuildContext context) {
    HapticFeedback.lightImpact();
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
      return;
    }
    GoRouter.maybeOf(context)?.go(AppRoutes.home);
  }

  Future<void> _saveQueueAsPlaylist(
    BuildContext context,
    WidgetRef ref,
    List<Song> queue,
  ) async {
    if (queue.isEmpty) return;
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save Queue as Playlist'),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Playlist Name',
              hintText: 'e.g. Evening Mix',
            ),
            validator: (v) =>
                (v == null || v.trim().isEmpty) ? 'Please enter a name' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (name == null || name.isEmpty) return;

    final repo = ref.read(playlistRepositoryProvider);
    final playlistId = await repo.createPlaylist(name: name);
    for (final song in queue) {
      await repo.addSongToPlaylist(playlistId, song.id);
    }
    ref.invalidate(playlistsProvider);

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved ${queue.length} songs to "$name"')),
      );
    }
  }

  Future<void> _confirmClearQueue(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear Queue'),
        content:
            const Text('Remove all songs from the current playback queue?'),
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
      await ref.read(audioPlayerServiceProvider).clearQueue();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playerStateAsync = ref.watch(playerStateStreamProvider);
    final playerSvc = ref.read(audioPlayerServiceProvider);
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final semantic = AppSemanticColors.of(context);

    return Scaffold(
      backgroundColor: semantic.surfaceBase,
      body: SafeArea(
        child: playerStateAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, _) => Column(
            children: [
              _QueueHeader(
                count: 0,
                isShuffleOn: false,
                hasQueue: false,
                isVi: isVi,
                onBack: () => _handleBack(context),
                onToggleShuffle: () {},
                onSavePlaylist: () {},
                onClearQueue: () {},
              ),
              Expanded(
                child: Center(
                  child: Text(
                    isVi
                        ? 'Không thể tải hàng đợi. Vui lòng thử lại.'
                        : 'Unable to load playback queue. Please try again.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
          data: (state) {
            final queue = state.queue;
            final currentIndex = state.currentIndex;
            final isShuffleOn = state.shuffleMode == ShuffleMode.on;

            return Column(
              children: [
                _QueueHeader(
                  count: queue.length,
                  isShuffleOn: isShuffleOn,
                  hasQueue: queue.isNotEmpty,
                  isVi: isVi,
                  onBack: () => _handleBack(context),
                  onToggleShuffle: () {
                    HapticFeedback.selectionClick();
                    playerSvc.toggleShuffle();
                  },
                  onSavePlaylist: () =>
                      _saveQueueAsPlaylist(context, ref, queue),
                  onClearQueue: () => _confirmClearQueue(context, ref),
                ),
                Expanded(
                  child: queue.isEmpty
                      ? EmptyStateView(
                          icon: Icons.queue_music_rounded,
                          title: isVi ? 'Hàng đợi trống' : 'Queue is Empty',
                          message: isVi
                              ? 'Phát một bài hát hoặc thêm nhạc vào hàng đợi để hiển thị tại đây.'
                              : 'Play a song or add tracks to your queue to see them here.',
                        )
                      : ReorderableListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          buildDefaultDragHandles: false,
                          itemCount: queue.length,
                          proxyDecorator: (child, index, animation) {
                            return Material(
                              color: Colors.transparent,
                              elevation: 6,
                              borderRadius: BorderRadius.circular(18),
                              child: child,
                            );
                          },
                          onReorderItem: (oldIndex, newIndex) {
                            playerSvc.reorderQueue(oldIndex, newIndex);
                          },
                          itemBuilder: (context, index) {
                            final song = queue[index];
                            final isCurrent = index == currentIndex;

                            return Padding(
                              key: ValueKey('queue_${song.id}_$index'),
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Dismissible(
                                key: ValueKey('dismiss_${song.id}_$index'),
                                direction: DismissDirection.endToStart,
                                background: Container(
                                  alignment: Alignment.centerRight,
                                  padding: const EdgeInsets.only(right: 20),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .errorContainer,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  child: Icon(
                                    Icons.delete_outline_rounded,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onErrorContainer,
                                  ),
                                ),
                                onDismissed: (_) =>
                                    playerSvc.removeFromQueueAt(index),
                                child: _QueueTrackTile(
                                  song: song,
                                  index: index,
                                  isCurrent: isCurrent,
                                  isPlaying: state.isPlaying,
                                  isVi: isVi,
                                  onTap: () => playerSvc.playIndex(index),
                                  onRemove: () =>
                                      playerSvc.removeFromQueueAt(index),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _QueueHeader extends StatelessWidget {
  const _QueueHeader({
    required this.count,
    required this.isShuffleOn,
    required this.hasQueue,
    required this.isVi,
    required this.onBack,
    required this.onToggleShuffle,
    required this.onSavePlaylist,
    required this.onClearQueue,
  });

  final int count;
  final bool isShuffleOn;
  final bool hasQueue;
  final bool isVi;
  final VoidCallback onBack;
  final VoidCallback onToggleShuffle;
  final VoidCallback onSavePlaylist;
  final VoidCallback onClearQueue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          _QueueCircleButton(
            icon: Icons.arrow_back_rounded,
            tooltip: isVi ? 'Quay lại' : 'Back',
            onPressed: onBack,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  isVi ? 'Hàng đợi' : 'Queue',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                Text(
                  isVi
                      ? '$count bài hát'
                      : '$count ${count == 1 ? 'track' : 'tracks'}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (hasQueue) ...[
            _QueueCircleButton(
              icon: Icons.shuffle_rounded,
              tooltip: isVi ? 'Trộn hàng đợi' : 'Shuffle Queue',
              isHighlighted: isShuffleOn,
              onPressed: onToggleShuffle,
            ),
            const SizedBox(width: 8),
            _QueueCircleButton(
              icon: Icons.playlist_add_rounded,
              tooltip: isVi ? 'Lưu thành Playlist' : 'Save as Playlist',
              onPressed: onSavePlaylist,
            ),
            const SizedBox(width: 8),
            _QueueCircleButton(
              icon: Icons.delete_sweep_rounded,
              tooltip: isVi ? 'Xóa hàng đợi' : 'Clear Queue',
              onPressed: onClearQueue,
            ),
          ],
        ],
      ),
    );
  }
}

class _QueueCircleButton extends StatelessWidget {
  const _QueueCircleButton({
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
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: isHighlighted
              ? theme.colorScheme.primary.withValues(alpha: 0.20)
              : semantic.surfaceElevated,
          shape: CircleBorder(
            side: BorderSide(
              color: isHighlighted
                  ? theme.colorScheme.primary.withValues(alpha: 0.55)
                  : (isDark
                      ? semantic.borderSubtle
                      : theme.colorScheme.outlineVariant
                          .withValues(alpha: 0.45)),
            ),
          ),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 48,
              height: 48,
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

class _QueueTrackTile extends StatelessWidget {
  const _QueueTrackTile({
    required this.song,
    required this.index,
    required this.isCurrent,
    required this.isPlaying,
    required this.isVi,
    required this.onTap,
    required this.onRemove,
  });

  final Song song;
  final int index;
  final bool isCurrent;
  final bool isPlaying;
  final bool isVi;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final tileBg = isCurrent
        ? (isDark
            ? theme.colorScheme.primary.withValues(alpha: 0.14)
            : theme.colorScheme.primaryContainer.withValues(alpha: 0.45))
        : theme.colorScheme.surfaceContainerLow;

    final tileBorder = isCurrent
        ? theme.colorScheme.primary.withValues(alpha: 0.45)
        : (isDark
            ? semantic.borderSubtle
            : theme.colorScheme.outlineVariant.withValues(alpha: 0.45));

    return Material(
      color: tileBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: tileBorder),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                  child: Icon(
                    Icons.drag_handle_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                    size: 22,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ArtworkImage(
                artworkPath: song.artworkPath,
                size: 48,
                borderRadius: BorderRadius.circular(12),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight:
                            isCurrent ? FontWeight.w800 : FontWeight.w600,
                        color: isCurrent
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${song.artist} · ${AppUtils.formatDuration(song.duration)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (isCurrent) ...[
                const SizedBox(width: 6),
                Icon(
                  isPlaying ? Icons.equalizer_rounded : Icons.pause_rounded,
                  color: theme.colorScheme.primary,
                  size: 20,
                  semanticLabel: isPlaying
                      ? (isVi ? 'Đang phát' : 'Playing')
                      : (isVi ? 'Đã tạm dừng' : 'Paused'),
                ),
              ],
              IconButton(
                tooltip: isVi ? 'Xóa khỏi hàng đợi' : 'Remove from queue',
                icon: const Icon(Icons.close_rounded, size: 19),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: onRemove,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
