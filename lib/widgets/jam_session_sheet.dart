import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/jam/jam_client.dart';
import '../core/services/youtube/youtube_music_service.dart';
import '../providers/jam_provider.dart';
import '../providers/player_provider.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';

/// Opens the Real-time Jam modal bottom sheet.
Future<void> showJamSessionSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => const JamSessionSheet(),
  );
}

/// Bottom sheet UI for hosting, joining, monitoring, and leaving a
/// Real-time Jam listening session.
class JamSessionSheet extends ConsumerStatefulWidget {
  const JamSessionSheet({super.key});

  @override
  ConsumerState<JamSessionSheet> createState() => _JamSessionSheetState();
}

class _JamSessionSheetState extends ConsumerState<JamSessionSheet> {
  final TextEditingController _roomCodeController = TextEditingController();
  final TextEditingController _relayUrlController = TextEditingController();
  String? _roomCodeError;
  String? _relayUrlError;
  bool _relayInitialized = false;
  bool _busy = false;

  @override
  void dispose() {
    _roomCodeController.dispose();
    _relayUrlController.dispose();
    super.dispose();
  }

  static bool _isValidRelayUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    return scheme == 'ws' ||
        scheme == 'wss' ||
        scheme == 'http' ||
        scheme == 'https';
  }

  String _currentRelayUrl() {
    return ref.read(jamRelayUrlProvider).asData?.value ??
        SettingsRepository.defaultJamRelayUrl;
  }

  Future<void> _hostJam(bool isVi) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(jamProvider.notifier)
          .hostRoom(relayBaseUrl: _currentRelayUrl());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _joinJam(bool isVi) async {
    if (_busy) return;
    final normalized = JamClient.normalizeRoomCode(_roomCodeController.text);
    if (normalized == null) {
      setState(() {
        _roomCodeError = isVi
            ? 'Mã phòng không hợp lệ (ví dụ: JM-ABCDEF)'
            : 'Invalid room code (e.g. JM-ABCDEF)';
      });
      return;
    }
    setState(() {
      _roomCodeError = null;
      _busy = true;
    });
    try {
      await ref.read(jamProvider.notifier).joinRoom(
            relayBaseUrl: _currentRelayUrl(),
            roomCode: normalized,
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveRelayUrl(bool isVi) async {
    final trimmed = _relayUrlController.text.trim();
    if (trimmed.isNotEmpty && !_isValidRelayUrl(trimmed)) {
      setState(() {
        _relayUrlError = isVi
            ? 'URL phải bắt đầu bằng ws://, wss://, http:// hoặc https://'
            : 'URL must start with ws://, wss://, http://, or https://';
      });
      return;
    }
    setState(() => _relayUrlError = null);
    await ref.read(jamRelayUrlProvider.notifier).setUrl(trimmed);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isVi ? 'Đã lưu máy chủ relay Jam' : 'Saved Jam relay server',
        ),
      ),
    );
  }

  Future<void> _resetRelayUrl(bool isVi) async {
    setState(() => _relayUrlError = null);
    _relayUrlController.text = SettingsRepository.defaultJamRelayUrl;
    await ref.read(jamRelayUrlProvider.notifier).reset();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isVi ? 'Đã đặt lại relay mặc định' : 'Reset to default relay server',
        ),
      ),
    );
  }

  Future<void> _copyRoomCode(String code, bool isVi) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isVi ? 'Đã sao chép mã phòng: $code' : 'Copied room code: $code',
        ),
      ),
    );
  }

  Future<void> _leaveJam() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(jamProvider.notifier).leaveRoom();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
    final jamState = ref.watch(jamProvider);
    final relayUrl = ref.watch(jamRelayUrlProvider).asData?.value ??
        SettingsRepository.defaultJamRelayUrl;
    final currentSong = ref.watch(currentSongProvider).asData?.value;

    if (!_relayInitialized) {
      _relayUrlController.text = relayUrl;
      _relayInitialized = true;
    }

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.group_rounded,
                    color: theme.colorScheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isVi
                            ? 'Nghe cùng nhau (Jam)'
                            : 'Listen Together (Jam)',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        isVi
                            ? 'Đồng bộ phát nhạc theo thời gian thực qua mã phòng'
                            : 'Sync playback in real time with a room code',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (jamState.isActive)
              _buildActiveContent(context, theme, jamState, isVi)
            else
              _buildIdleContent(
                context,
                theme,
                jamState,
                isVi,
                currentSong != null &&
                    YouTubeMusicService.isYouTubeSong(currentSong),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildIdleContent(
    BuildContext context,
    ThemeData theme,
    JamSessionState jamState,
    bool isVi,
    bool isCurrentYtm,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isCurrentYtm) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isVi
                        ? 'Jam đồng bộ các bài hát YouTube Music'
                        : 'Jam syncs YouTube Music tracks',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (jamState.errorMessage != null &&
            jamState.errorMessage!.isNotEmpty) ...[
          _JamBanner(
            icon: Icons.error_outline_rounded,
            message: jamState.errorMessage!,
            backgroundColor: theme.colorScheme.errorContainer,
            foregroundColor: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          onPressed: _busy ? null : () => _hostJam(isVi),
          icon: const Icon(Icons.podcasts_rounded),
          label: Text(isVi ? 'Tạo phòng Jam' : 'Host Jam'),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                isVi ? 'hoặc tham gia' : 'or join',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _roomCodeController,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: isVi ? 'Mã phòng' : 'Room code',
            hintText: 'JM-ABCDEF',
            border: const OutlineInputBorder(),
            errorText: _roomCodeError,
            prefixIcon: const Icon(Icons.tag_rounded),
          ),
          onChanged: (_) {
            if (_roomCodeError != null) {
              setState(() => _roomCodeError = null);
            }
          },
          onSubmitted: (_) => _joinJam(isVi),
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          onPressed: _busy ? null : () => _joinJam(isVi),
          icon: const Icon(Icons.login_rounded),
          label: Text(isVi ? 'Tham gia phòng' : 'Join Jam'),
        ),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 8),
          leading: const Icon(Icons.dns_outlined, size: 20),
          title: Text(
            isVi ? 'Máy chủ relay' : 'Relay Server',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          children: [
            TextField(
              controller: _relayUrlController,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: isVi ? 'URL máy chủ relay' : 'Relay server URL',
                hintText: SettingsRepository.defaultJamRelayUrl,
                border: const OutlineInputBorder(),
                errorText: _relayUrlError,
              ),
              onChanged: (_) {
                if (_relayUrlError != null) {
                  setState(() => _relayUrlError = null);
                }
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    onPressed: () => _saveRelayUrl(isVi),
                    child: Text(isVi ? 'Lưu' : 'Save'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _resetRelayUrl(isVi),
                    child: Text(isVi ? 'Đặt lại' : 'Reset'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActiveContent(
    BuildContext context,
    ThemeData theme,
    JamSessionState jamState,
    bool isVi,
  ) {
    final isConnecting = jamState.status == JamStatus.connecting;
    final isHost = jamState.role == JamRole.host;
    final code = jamState.displayRoomCode ?? '';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Chip(
              avatar: Icon(
                isConnecting ? Icons.sync_rounded : Icons.circle,
                size: isConnecting ? 16 : 10,
                color: isConnecting
                    ? theme.colorScheme.secondary
                    : Colors.greenAccent.shade700,
              ),
              label: Text(
                isConnecting
                    ? (isVi ? 'Đang kết nối...' : 'Connecting...')
                    : (isVi ? 'Đang phát' : 'Live'),
              ),
            ),
            Chip(
              avatar: Icon(
                isHost ? Icons.star_rounded : Icons.headphones_rounded,
                size: 16,
              ),
              label: Text(
                isHost
                    ? (isVi ? 'Chủ phòng' : 'Host')
                    : (isVi ? 'Khách' : 'Guest'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          elevation: 0,
          color: theme.colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isVi ? 'Mã phòng' : 'Room code',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        code,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: isVi ? 'Sao chép' : 'Copy',
                  onPressed:
                      code.isEmpty ? null : () => _copyRoomCode(code, isVi),
                  icon: const Icon(Icons.copy_rounded),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _StatTile(
                icon: Icons.people_outline_rounded,
                label: isVi ? 'Người nghe' : 'Listeners',
                value: '${jamState.participantCount}',
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _StatTile(
                icon: Icons.schedule_rounded,
                label: isVi ? 'Độ lệch đồng hồ' : 'Clock offset',
                value: '${jamState.clockOffsetMs} ms',
              ),
            ),
          ],
        ),
        if (jamState.hostLeft) ...[
          const SizedBox(height: 12),
          _JamBanner(
            icon: Icons.warning_amber_rounded,
            message: isVi
                ? 'Chủ phòng đã rời phòng — đang chờ quay lại...'
                : 'Host disconnected — waiting for host to return...',
            backgroundColor: Colors.amber.withValues(alpha: 0.2),
            foregroundColor: theme.brightness == Brightness.dark
                ? Colors.amber.shade200
                : Colors.amber.shade900,
          ),
        ] else if (jamState.errorMessage != null &&
            jamState.errorMessage!.isNotEmpty) ...[
          const SizedBox(height: 12),
          _JamBanner(
            icon: Icons.error_outline_rounded,
            message: jamState.errorMessage!,
            backgroundColor: theme.colorScheme.errorContainer,
            foregroundColor: theme.colorScheme.onErrorContainer,
          ),
        ],
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: _busy ? null : _leaveJam,
          style: OutlinedButton.styleFrom(
            foregroundColor: theme.colorScheme.error,
            side: BorderSide(color: theme.colorScheme.error),
          ),
          icon: const Icon(Icons.logout_rounded),
          label: Text(isVi ? 'Rời phòng Jam' : 'Leave Jam'),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  value,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _JamBanner extends StatelessWidget {
  const _JamBanner({
    required this.icon,
    required this.message,
    required this.backgroundColor,
    required this.foregroundColor,
  });

  final IconData icon;
  final String message;
  final Color backgroundColor;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: foregroundColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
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
