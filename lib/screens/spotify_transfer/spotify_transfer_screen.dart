import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/animation/app_motion.dart';
import '../../core/constants/app_constants.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import 'stage_input_view.dart';
import 'stage_progress_view.dart';
import 'stage_review_view.dart';
import 'stage_summary_view.dart';

/// 4-stage Public Spotify Playlist Link Import flow:
/// 1. Input & preview (`StageInputView`)
/// 2. Live matching progress (`StageProgressView`)
/// 3. Suspicious track review (`StageReviewView`)
/// 4. Transfer summary (`StageSummaryView`)
///
/// Leaving this screen while Stage 2 is running keeps the transfer alive in
/// the Riverpod notifier so the user can continue listening.
class SpotifyTransferScreen extends ConsumerWidget {
  const SpotifyTransferScreen({super.key});

  Future<void> _confirmAndCancel(BuildContext context, WidgetRef ref) async {
    final strings = ref.read(appStringsProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.spotifyCancelConfirmTitle),
        content: Text(strings.spotifyCancelConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(strings.spotifyKeepGoing),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(strings.spotifyCancel),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      ref.read(spotifyTransferProvider.notifier).cancel();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(spotifyTransferProvider);
    final appearance = ref.watch(
      appearanceSettingsProvider.select((s) => s.asData?.value),
    );
    final reduceMotion = AppMotion.shouldReduceMotion(context, appearance);
    final switchDuration = AppMotion.resolveDuration(
      const Duration(milliseconds: 220),
      reduceMotion: reduceMotion,
    );

    final isRunningStage = state.stage == SpotifyTransferStage.running;
    final canPause = isRunningStage &&
        !state.isCancelling &&
        !state.isSearchFinished &&
        state.currentStep != SpotifyTransferStep.createPlaylist;

    final Widget stageBody = switch (state.stage) {
      SpotifyTransferStage.input => const StageInputView(
          key: ValueKey('spotify_stage_input'),
        ),
      SpotifyTransferStage.running => const StageProgressView(
          key: ValueKey('spotify_stage_running'),
        ),
      SpotifyTransferStage.review => const StageReviewView(
          key: ValueKey('spotify_stage_review'),
        ),
      SpotifyTransferStage.summary => const StageSummaryView(
          key: ValueKey('spotify_stage_summary'),
        ),
    };

    return Scaffold(
      backgroundColor: semantic.surfaceBase,
      appBar: AppBar(
        backgroundColor: semantic.surfaceBase,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          tooltip: strings.back,
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            HapticFeedback.lightImpact();
            if (Navigator.of(context).canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.settings);
            }
          },
        ),
        title: Text(
          strings.spotifyTransferTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: semantic.textPrimary,
          ),
        ),
        actions: isRunningStage
            ? [
                TextButton(
                  key: const ValueKey('spotify_transfer_pause_button'),
                  onPressed: canPause
                      ? () {
                          HapticFeedback.selectionClick();
                          final notifier =
                              ref.read(spotifyTransferProvider.notifier);
                          if (state.isPaused) {
                            notifier.resume();
                          } else {
                            notifier.pause();
                          }
                        }
                      : null,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(44, 44),
                  ),
                  child: Text(
                    state.isPaused
                        ? strings.spotifyResume
                        : strings.spotifyPause,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
                TextButton(
                  key: const ValueKey('spotify_transfer_cancel_button'),
                  onPressed: state.isCancelling
                      ? null
                      : () {
                          HapticFeedback.selectionClick();
                          unawaited(_confirmAndCancel(context, ref));
                        },
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(44, 44),
                  ),
                  child: Text(
                    strings.spotifyCancel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ]
            : null,
      ),
      body: SafeArea(
        top: false,
        child: AnimatedSwitcher(
          duration: switchDuration,
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: stageBody,
        ),
      ),
    );
  }
}
