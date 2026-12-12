// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/animation/app_motion.dart';
import '../providers/settings_provider.dart';

class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.secondaryActionLabel,
    this.onSecondaryAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? secondaryActionLabel;
  final VoidCallback? onSecondaryAction;

  factory EmptyStateView.library({
    VoidCallback? onScan,
    VoidCallback? onImport,
    VoidCallback? onAction,
    String? actionLabel,
  }) {
    return EmptyStateView(
      icon: Icons.library_music_outlined,
      title: 'No Songs in Library',
      message: 'Scan your device storage or import audio files to start enjoying music.',
      actionLabel: actionLabel ?? (onAction != null ? 'Add Music' : 'Scan Device'),
      onAction: onAction ?? onScan,
      secondaryActionLabel: onImport != null ? 'Import Files' : null,
      onSecondaryAction: onImport,
    );
  }

  factory EmptyStateView.favorites({VoidCallback? onExplore, VoidCallback? onAction}) {
    return EmptyStateView(
      icon: Icons.favorite_border_rounded,
      title: 'No Favorite Songs',
      message: 'Tap the heart icon on any song to save your favorites right here.',
      actionLabel: onAction != null ? 'Browse Library' : (onExplore != null ? 'Explore Music' : null),
      onAction: onAction ?? onExplore,
    );
  }

  factory EmptyStateView.playlists({VoidCallback? onCreate, VoidCallback? onAction}) {
    return EmptyStateView(
      icon: Icons.playlist_add_rounded,
      title: 'No Playlists Yet',
      message: 'Create your first custom playlist to group your favorite tunes together.',
      actionLabel: onAction != null ? 'Create Playlist' : (onCreate != null ? 'Create Playlist' : null),
      onAction: onAction ?? onCreate,
    );
  }

  factory EmptyStateView.search({String? query, VoidCallback? onClear}) {
    return EmptyStateView(
      icon: Icons.search_off_rounded,
      title: 'No Results Found',
      message: query != null && query.isNotEmpty
          ? 'No matching songs, artists, or albums found for "$query".'
          : 'Try searching with another keyword or artist name.',
      actionLabel: onClear != null ? 'Clear Search' : null,
      onAction: onClear,
    );
  }

  factory EmptyStateView.history({VoidCallback? onExplore, VoidCallback? onAction}) {
    return EmptyStateView(
      icon: Icons.history_rounded,
      title: 'No Listening History',
      message: 'Songs you play will appear here so you can easily replay your favorites.',
      actionLabel: onAction != null ? 'Start Listening' : (onExplore != null ? 'Start Listening' : null),
      onAction: onAction ?? onExplore,
    );
  }

  factory EmptyStateView.lyrics({
    VoidCallback? onImport,
    VoidCallback? onAddManually,
  }) {
    return EmptyStateView(
      icon: Icons.lyrics_outlined,
      title: 'No Lyrics Available',
      message: 'Import an .lrc file or paste lyrics to sing along with real-time sync.',
      actionLabel: 'Import .lrc',
      onAction: onImport,
      secondaryActionLabel: 'Add Manually',
      onSecondaryAction: onAddManually,
    );
  }

  @override
  Widget build(BuildContext context) {
    var hasScope = false;
    try {
      ProviderScope.containerOf(context, listen: false);
      hasScope = true;
    } catch (_) {
      hasScope = false;
    }

    if (hasScope) {
      return Consumer(
        builder: (context, ref, _) {
          final appearance = ref.watch(
            appearanceSettingsProvider.select((s) => s.asData?.value),
          );
          final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
          return _buildContent(context, reduceMotion: reduceMotion);
        },
      );
    }

    return _buildContent(
      context,
      reduceMotion: AppMotion.shouldReduceMotion(context),
    );
  }

  Widget _buildContent(BuildContext context, {required bool reduceMotion}) {
    final theme = Theme.of(context);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: reduceMotion ? 1.0 : 0.0, end: 1.0),
      duration:
          reduceMotion ? Duration.zero : const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
      builder: (context, opacity, child) {
        return Opacity(
          opacity: reduceMotion ? 1.0 : opacity,
          child: Transform.translate(
            offset: reduceMotion
                ? Offset.zero
                : Offset(0, 16 * (1 - opacity)),
            child: child,
          ),
        );
      },
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.6),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(height: 24),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 24),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: onAction,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(120, kMinInteractiveDimension),
                      ),
                      icon: const Icon(Icons.arrow_forward_rounded, size: 18),
                      label: Text(actionLabel!),
                    ),
                    if (secondaryActionLabel != null && onSecondaryAction != null)
                      OutlinedButton(
                        onPressed: onSecondaryAction,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(120, kMinInteractiveDimension),
                        ),
                        child: Text(secondaryActionLabel!),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
