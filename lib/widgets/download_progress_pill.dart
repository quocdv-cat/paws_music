import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../core/l10n/app_strings.dart';
import '../core/theme/app_theme.dart';
import '../providers/download_progress_provider.dart';
import '../providers/settings_provider.dart';
import 'glass_container.dart';

/// Sleek glass status pill displayed directly above [MiniPlayer] in `AppShell`
/// while tracks are downloading, completed, or failed.
class DownloadProgressPill extends ConsumerWidget {
  const DownloadProgressPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(downloadProgressProvider);
    final appearance = ref.watch(
      appearanceSettingsProvider.select((async) => async.asData?.value),
    );
    final disableAnimations = AppMotion.shouldReduceMotion(context, appearance);

    final activeItem = items.isEmpty ? null : items.last;
    final extraCount = items.length > 1 ? items.length - 1 : 0;

    return AnimatedSwitcher(
      duration:
          disableAnimations ? Duration.zero : const Duration(milliseconds: 220),
      reverseDuration:
          disableAnimations ? Duration.zero : const Duration(milliseconds: 180),
      switchInCurve: AppMotion.decelerate,
      switchOutCurve: AppMotion.accelerate,
      transitionBuilder: (child, animation) {
        if (disableAnimations) return child;
        final curved = CurvedAnimation(
          parent: animation,
          curve: AppMotion.decelerate,
          reverseCurve: AppMotion.accelerate,
        );
        return SizeTransition(
          sizeFactor: curved,
          alignment: const AlignmentDirectional(-1.0, 1.0),
          child: FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.2),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          ),
        );
      },
      child: activeItem == null
          ? const SizedBox.shrink(key: ValueKey('download_pill_empty'))
          : _DownloadProgressPillContent(
              key: const ValueKey('download_pill_active'),
              item: activeItem,
              extraCount: extraCount,
              disableAnimations: disableAnimations,
            ),
    );
  }
}

class _DownloadProgressPillContent extends ConsumerWidget {
  const _DownloadProgressPillContent({
    super.key,
    required this.item,
    required this.extraCount,
    required this.disableAnimations,
  });

  final DownloadProgressItem item;
  final int extraCount;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final strings = ref.watch(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;

    final IconData leadingIcon;
    final Color statusColor;
    final String statusLabel;

    if (item.hasError) {
      leadingIcon = Icons.error_outline_rounded;
      statusColor = colorScheme.error;
      statusLabel = item.error!;
    } else if (item.isCompleted) {
      leadingIcon = Icons.check_circle_rounded;
      statusColor = colorScheme.primary;
      statusLabel = isVi ? 'Đã tải xong' : 'Downloaded';
    } else if (item.progress != null) {
      leadingIcon = Icons.downloading_rounded;
      statusColor = colorScheme.primary;
      final pct = (item.progress! * 100).round();
      statusLabel = isVi ? 'Đang tải · $pct%' : 'Downloading · $pct%';
    } else {
      leadingIcon = Icons.downloading_rounded;
      statusColor = colorScheme.primary;
      statusLabel = isVi ? 'Đang tải…' : 'Downloading…';
    }

    final displayTitle =
        extraCount > 0 ? '${item.title} (+$extraCount)' : item.title;
    final double? barValue = item.hasError
        ? 0.0
        : (item.isCompleted ? 1.0 : item.progress);

    return Semantics(
      liveRegion: true,
      label: '${item.title}: $statusLabel',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: GlassContainer(
          borderRadius: BorderRadius.circular(22),
          tintColor: semantic.surfaceElevated,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
                  child: Row(
                    children: [
                      AnimatedSwitcher(
                        duration: disableAnimations
                            ? Duration.zero
                            : AppMotion.fast,
                        child: Icon(
                          leadingIcon,
                          key: ValueKey('dl_icon_${item.isCompleted}_${item.hasError}'),
                          size: 20,
                          color: statusColor,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: semantic.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              statusLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: item.hasError
                                    ? colorScheme.error
                                    : semantic.textSecondary,
                                fontSize: 11.5,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('download_pill_dismiss'),
                        tooltip: strings.close,
                        icon: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: semantic.textSecondary,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: kMinInteractiveDimension,
                          minHeight: kMinInteractiveDimension,
                        ),
                        onPressed: () {
                          ref
                              .read(downloadProgressProvider.notifier)
                              .dismiss(item.songId);
                        },
                      ),
                    ],
                  ),
                ),
                LinearProgressIndicator(
                  key: const ValueKey('download_pill_progress'),
                  value: barValue,
                  minHeight: 3,
                  backgroundColor: semantic.borderSubtle,
                  valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
