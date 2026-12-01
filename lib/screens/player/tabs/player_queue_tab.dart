import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../models/song.dart';
import '../../../providers/player_provider.dart';
import '../../../providers/settings_provider.dart';

/// Queue tab displayed inside the immersive player view.
class PlayerQueueTab extends ConsumerWidget {
  const PlayerQueueTab({
    super.key,
    required this.currentSong,
  });

  final Song? currentSong;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isVi = (ref.watch(appLanguageProvider).value ??
            ref.watch(appStringsProvider).language) ==
        AppLanguage.vi;
    final playerState = ref.watch(playerStateStreamProvider).asData?.value;
    final playerSvc = ref.read(audioPlayerServiceProvider);

    final activeSong = playerState?.currentSong ?? currentSong;
    final queue = playerState?.queue ?? const <Song>[];
    final currentIndex = playerState?.currentIndex ?? 0;

    final int upcomingStart;
    final List<Song> upcoming;
    if (queue.isEmpty) {
      upcomingStart = 0;
      upcoming = const <Song>[];
    } else {
      final safeCurrentIndex = currentIndex.clamp(0, queue.length - 1);
      upcomingStart = safeCurrentIndex + 1;
      upcoming = upcomingStart < queue.length
          ? queue.sublist(upcomingStart)
          : const <Song>[];
    }

    final albumLabel = (activeSong != null &&
            activeSong.album.trim().isNotEmpty &&
            activeSong.album != 'Unknown Album')
        ? activeSong.album.trim()
        : (isVi ? 'Hàng đợi' : 'Queue');

    final seenIds = <String, int>{};
    final itemKeys = <Key>[];
    for (final song in upcoming) {
      final count = (seenIds[song.id] ?? 0) + 1;
      seenIds[song.id] = count;
      itemKeys.add(ValueKey('player_queue_${song.id}_$count'));
    }

    final headerWidget = Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isVi ? 'Đang phát' : 'Now Playing',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.64),
              fontSize: 13,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            activeSong?.title ?? (isVi ? 'Chưa có bài hát' : 'Nothing Playing'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16.5,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          if (activeSong != null && activeSong.artist.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              activeSong.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.66),
                fontSize: 13.5,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
          const SizedBox(height: 22),
          Text(
            isVi ? 'Tiếp theo từ: $albumLabel' : 'Up next from: $albumLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.64),
              fontSize: 13,
              fontWeight: FontWeight.w500,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );

    final footerWidget = upcoming.isEmpty
        ? Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              isVi
                  ? 'Không có bài hát tiếp theo trong hàng đợi'
                  : 'No upcoming tracks in queue',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.5),
                fontSize: 14,
              ),
            ),
          )
        : null;

    return ShaderMask(
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.transparent,
          Colors.white,
          Colors.white,
          Colors.transparent,
        ],
        stops: [0.0, 0.05, 0.90, 1.0],
      ).createShader(bounds),
      blendMode: BlendMode.dstIn,
      child: ReorderableListView.builder(
        padding: const EdgeInsets.fromLTRB(24, 14, 14, 28),
        buildDefaultDragHandles: false,
        header: headerWidget,
        footer: footerWidget,
        itemCount: upcoming.length,
        proxyDecorator: (child, index, animation) {
          return Material(
            color: Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            elevation: 0,
            child: child,
          );
        },
        onReorderItem: (oldIndex, newIndex) {
          final queueOld = upcomingStart + oldIndex;
          final queueNew = upcomingStart + newIndex;
          if (queueOld != queueNew) {
            HapticFeedback.mediumImpact();
            playerSvc.reorderQueue(queueOld, queueNew);
          }
        },
        itemBuilder: (context, index) {
          final song = upcoming[index];
          final queueIndex = upcomingStart + index;

          return InkWell(
            key: itemKeys[index],
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              HapticFeedback.selectionClick();
              playerSvc.playIndex(queueIndex);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          song.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          song.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.64),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  ReorderableDragStartListener(
                    index: index,
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          color: Colors.white.withValues(alpha: 0.45),
                          size: 22,
                        ),
                      ),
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
