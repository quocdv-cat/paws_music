import 'package:flutter/material.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/connect/connect_models.dart';
import '../core/theme/app_theme.dart';
import '../providers/connect_provider.dart';

/// Remote-control card shown inside [ConnectDeviceSheet] when another device
/// holds active playback in the Hub.
class ConnectRemoteNowPlayingCard extends StatelessWidget {
  const ConnectRemoteNowPlayingCard({
    super.key,
    required this.session,
    required this.snapshot,
    required this.strings,
    required this.onCommand,
    required this.onTransferHere,
  });

  final ConnectSessionState session;
  final ConnectStateSnapshot snapshot;
  final AppStrings strings;
  final void Function(ConnectCommandAction action) onCommand;
  final VoidCallback? onTransferHere;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final track = snapshot.currentTrack;
    final activeName = session.activePeer?.name ?? snapshot.activeDeviceId;
    final isPlaying = snapshot.playbackState == ConnectPlaybackState.playing;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            strings.connectRemotePlayingHeader
                .replaceFirst('{device}', activeName),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            track?.title ?? '—',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
              color: semantic.textPrimary,
            ),
          ),
          if (track != null && track.artist.isNotEmpty)
            Text(
              track.artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: semantic.textSecondary,
              ),
            ),
          if (track != null && track.isLocal) ...[
            const SizedBox(height: 4),
            Text(
              strings.connectLocalTrackNotice,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: semantic.textMuted,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: () => onCommand(ConnectCommandAction.prev),
                    icon: const Icon(Icons.skip_previous_rounded),
                  ),
                  IconButton.filled(
                    tooltip: isPlaying ? 'Pause' : 'Play',
                    onPressed: () => onCommand(
                      isPlaying
                          ? ConnectCommandAction.pause
                          : ConnectCommandAction.play,
                    ),
                    icon: Icon(
                      isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: () => onCommand(ConnectCommandAction.next),
                    icon: const Icon(Icons.skip_next_rounded),
                  ),
                ],
              ),
              if (onTransferHere != null)
                FilledButton.tonal(
                  onPressed: onTransferHere,
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                  ),
                  child: Text(
                    strings.connectTransferHere,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Device row inside [ConnectDeviceSheet] showing role pills and transfer CTA.
class ConnectPeerRowTile extends StatelessWidget {
  const ConnectPeerRowTile({
    super.key,
    required this.peer,
    required this.isSelf,
    required this.isActive,
    required this.strings,
    this.onTransferTap,
  });

  final ConnectPeer peer;
  final bool isSelf;
  final bool isActive;
  final AppStrings strings;
  final VoidCallback? onTransferTap;

  IconData _platformIcon() {
    return switch (peer.platform) {
      'android' || 'ios' => Icons.phone_android_rounded,
      'windows' || 'linux' => Icons.computer_rounded,
      'macos' => Icons.laptop_mac_rounded,
      _ => Icons.devices_rounded,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isActive
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.22)
            : semantic.surfaceElevated,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isActive
              ? theme.colorScheme.primary.withValues(alpha: 0.45)
              : semantic.borderSubtle,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                _platformIcon(),
                color: isActive
                    ? theme.colorScheme.primary
                    : semantic.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      peer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: semantic.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (isSelf)
                          ConnectMiniPill(
                            label: strings.connectThisDeviceBadge,
                            color: semantic.textSecondary,
                          ),
                        if (isActive)
                          ConnectMiniPill(
                            icon: Icons.graphic_eq_rounded,
                            label: strings.connectActiveBadge,
                            color: theme.colorScheme.primary,
                          ),
                        if (peer.headless)
                          ConnectMiniPill(
                            icon: Icons.memory_rounded,
                            label: strings.connectHeadlessBadge,
                            color: theme.colorScheme.tertiary,
                          ),
                        if (peer.role == ConnectPeerRole.offlineGrace)
                          ConnectMiniPill(
                            icon: Icons.sync_rounded,
                            label: strings.connectGraceBadge,
                            color: Colors.amber.shade700,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (onTransferTap != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonal(
                onPressed: onTransferTap,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                child: Text(
                  isSelf
                      ? strings.connectTransferHere
                      : strings.connectTransferToDevice,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class ConnectMiniPill extends StatelessWidget {
  const ConnectMiniPill({
    super.key,
    this.icon,
    this.iconSize = 12,
    required this.label,
    required this.color,
  });

  final IconData? icon;
  final double iconSize;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: iconSize, color: color),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w700,
                    fontSize: 10.5,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class ConnectNoticeBanner extends StatelessWidget {
  const ConnectNoticeBanner({
    super.key,
    required this.icon,
    required this.text,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String text;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: foregroundColor,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
