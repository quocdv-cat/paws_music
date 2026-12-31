import 'package:flutter/material.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/spotify/spotify_transfer_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../widgets/glass_container.dart';

/// Compact 4-step pipeline indicator shown in Stage 2:
/// 1. Read from Spotify (with `✓ x s` elapsed once completed)
/// 2. Search YouTube Music
/// 3. Review suspicious tracks
/// 4. Create playlist
class SpotifyStepIndicator extends StatelessWidget {
  const SpotifyStepIndicator({
    super.key,
    required this.currentStep,
    required this.strings,
    this.spotifyReadElapsedMs,
    this.isPaused = false,
  });

  final SpotifyTransferStep currentStep;
  final AppStrings strings;
  final int? spotifyReadElapsedMs;
  final bool isPaused;

  static const List<SpotifyTransferStep> _steps = <SpotifyTransferStep>[
    SpotifyTransferStep.readSpotify,
    SpotifyTransferStep.searchYtm,
    SpotifyTransferStep.reviewSuspicious,
    SpotifyTransferStep.createPlaylist,
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;
    final currentIndex = _steps.indexOf(currentStep);

    return GlassContainer(
      key: const ValueKey('spotify_step_indicator'),
      borderRadius: BorderRadius.circular(20),
      freezeDuringMotion: true,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < _steps.length; i++) ...[
            _StepRow(
              stepIndex: i + 1,
              label: _labelFor(_steps[i], strings),
              isDone: i < currentIndex,
              isActive: i == currentIndex,
              isPaused: isPaused && i == currentIndex,
              trailingText: _trailingFor(
                step: _steps[i],
                isDone: i < currentIndex,
              ),
              primaryColor: colorScheme.primary,
              semantic: semantic,
            ),
            if (i < _steps.length - 1) const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  String _labelFor(SpotifyTransferStep step, AppStrings strings) {
    return switch (step) {
      SpotifyTransferStep.readSpotify => strings.spotifyStepRead,
      SpotifyTransferStep.searchYtm => strings.spotifyStepSearch,
      SpotifyTransferStep.reviewSuspicious => strings.spotifyStepReview,
      SpotifyTransferStep.createPlaylist => strings.spotifyStepCreate,
    };
  }

  String? _trailingFor({
    required SpotifyTransferStep step,
    required bool isDone,
  }) {
    if (step == SpotifyTransferStep.readSpotify &&
        isDone &&
        spotifyReadElapsedMs != null) {
      final sec = (spotifyReadElapsedMs! / 1000).clamp(0.1, 9999.0);
      final formatted =
          sec < 10 ? sec.toStringAsFixed(1) : sec.round().toString();
      return '✓ ${strings.spotifyElapsedSecondsShortTemplate.replaceFirst('{seconds}', formatted)}';
    }
    return null;
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.stepIndex,
    required this.label,
    required this.isDone,
    required this.isActive,
    required this.isPaused,
    required this.primaryColor,
    required this.semantic,
    this.trailingText,
  });

  final int stepIndex;
  final String label;
  final bool isDone;
  final bool isActive;
  final bool isPaused;
  final Color primaryColor;
  final AppSemanticColors semantic;
  final String? trailingText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final Color badgeBg;
    final Widget badgeChild;
    if (isDone) {
      badgeBg = primaryColor.withValues(alpha: 0.20);
      badgeChild = Icon(
        Icons.check_rounded,
        size: 14,
        color: primaryColor,
      );
    } else if (isActive) {
      badgeBg = primaryColor;
      badgeChild = isPaused
          ? const Icon(
              Icons.pause_rounded,
              size: 13,
              color: Colors.black,
            )
          : Text(
              '$stepIndex',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onPrimary,
                fontWeight: FontWeight.w800,
              ),
            );
    } else {
      badgeBg = semantic.borderSubtle;
      badgeChild = Text(
        '$stepIndex',
        style: theme.textTheme.labelSmall?.copyWith(
          color: semantic.textMuted,
          fontWeight: FontWeight.w700,
        ),
      );
    }

    return Row(
      children: [
        Container(
          width: 24,
          height: 24,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: badgeBg,
          ),
          alignment: Alignment.center,
          child: badgeChild,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: isActive || isDone
                  ? semantic.textPrimary
                  : semantic.textMuted,
              fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
              height: 1.2,
            ),
          ),
        ),
        if (trailingText != null) ...[
          const SizedBox(width: 8),
          Text(
            trailingText!,
            style: theme.textTheme.labelSmall?.copyWith(
              color: primaryColor,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ],
    );
  }
}
