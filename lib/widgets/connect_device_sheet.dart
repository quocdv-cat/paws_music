import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/connect/connect_crypto.dart';
import '../core/services/connect/connect_deep_link_service.dart';
import '../core/services/connect/connect_lan_stream.dart';
import '../core/services/connect/connect_models.dart';
import '../core/theme/app_theme.dart';
import '../providers/connect_provider.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import 'connect_device_widgets.dart';
import 'playlist_glass_dialogs.dart';

/// Opens the Pawse Connect v1 Liquid Glass device & pairing bottom sheet.
///
/// Phase 2.2 `#9` compliant: backed by a single [GlassContainer] inside
/// [showLiquidGlassBottomSheet] (`<= 1` [BackdropFilter] when Glass ON,
/// `0` when Glass OFF or `reduceMotion` is enabled).
Future<void> showConnectDeviceSheet(
  BuildContext context, {
  Color? accentColor,
  String? initialPairingUri,
  bool autoPromptPairConfirmation = false,
}) {
  return showLiquidGlassBottomSheet<void>(
    context: context,
    glassKey: const ValueKey('connect_device_glass_sheet'),
    accentColor: accentColor,
    maxHeightFactor: 0.84,
    builder: (_) => ConnectDeviceSheet(
      initialPairingUri: initialPairingUri,
      autoPromptPairConfirmation: autoPromptPairConfirmation,
    ),
  );
}

class ConnectDeviceSheet extends ConsumerStatefulWidget {
  const ConnectDeviceSheet({
    super.key,
    this.initialPairingUri,
    this.autoPromptPairConfirmation = false,
  });

  final String? initialPairingUri;
  final bool autoPromptPairConfirmation;

  @override
  ConsumerState<ConnectDeviceSheet> createState() => _ConnectDeviceSheetState();
}

class _ConnectDeviceSheetState extends ConsumerState<ConnectDeviceSheet> {
  final TextEditingController _pairUriController = TextEditingController();
  final TextEditingController _relayController = TextEditingController();
  String? _pairInputError;
  String? _previewPairingUri;
  bool _relayInitialized = false;
  bool _showPairingLink = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final incoming = widget.initialPairingUri?.trim();
    if (incoming != null && incoming.isNotEmpty) {
      _pairUriController.text = incoming;
    }
    Future<void>.microtask(() async {
      final current = ref.read(connectProvider);
      if (!current.isPaired && !current.isActiveConnection) {
        await ref.read(connectProvider.notifier).loadSavedHub();
      }
      if (mounted &&
          widget.autoPromptPairConfirmation &&
          incoming != null &&
          incoming.isNotEmpty) {
        await _confirmAndPairDeepLink(incoming);
      }
    });
  }

  Future<void> _confirmAndPairDeepLink(String rawUri) async {
    if (!mounted || _busy) return;
    final lang = await ref
        .read(appLanguageProvider.future)
        .catchError((_) => AppLanguage.en);
    if (!mounted) return;
    final strings = AppStrings.of(lang);
    final validation = await ConnectDeepLinkService.validateUri(rawUri);
    if (!mounted) return;
    if (!validation.isValid || validation.parsed == null) {
      final errMsg = validation.errorCode == ConnectDeepLinkErrorCode.expired
          ? strings.connectDeepLinkExpired
          : strings.connectDeepLinkInvalid;
      setState(() => _pairInputError = errMsg);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(errMsg)),
      );
      return;
    }

    final current = ref.read(connectProvider);
    final isReplacing = current.isPaired;
    final title = isReplacing
        ? strings.connectDeepLinkReplaceTitle
        : strings.connectDeepLinkConfirmTitle;
    final body = (isReplacing
            ? strings.connectDeepLinkReplaceBody
                .replaceFirst('{currentHub}', current.shortHubId)
                .replaceFirst('{newHub}', validation.shortHubId)
            : strings.connectDeepLinkConfirmBody
                .replaceFirst('{hub}', validation.shortHubId))
        .replaceFirst('{relay}', validation.relayHost);
    final confirmLabel = isReplacing
        ? strings.connectDeepLinkReplaceConfirm
        : strings.connectPairButton;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('connect_deeplink_confirm_dialog'),
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            key: const ValueKey('connect_deeplink_cancel_button'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const ValueKey('connect_deeplink_confirm_button'),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      _busy = true;
      _pairInputError = null;
    });
    try {
      final ok = await ref.read(connectProvider.notifier).pairFromUri(rawUri);
      if (!mounted) return;
      if (ok) {
        _pairUriController.clear();
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              strings.connectDeepLinkPairedToast
                  .replaceFirst('{hub}', validation.shortHubId),
            ),
          ),
        );
      } else {
        setState(() => _pairInputError = strings.connectErrorInvalidLink);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _pairUriController.dispose();
    _relayController.dispose();
    super.dispose();
  }

  String _effectiveRelayUrl() {
    final typed = _relayController.text.trim();
    if (typed.isNotEmpty) return typed;
    return ref.read(jamRelayUrlProvider).asData?.value ??
        SettingsRepository.defaultJamRelayUrl;
  }

  Future<void> _createHub() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _pairInputError = null;
    });
    try {
      await ref.read(connectProvider.notifier).createHub(
            relayOrigin: _effectiveRelayUrl(),
          );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pairFromLink(AppStrings strings) async {
    if (_busy) return;
    final raw = _pairUriController.text.trim();
    if (raw.isEmpty) {
      setState(() => _pairInputError = strings.connectErrorInvalidLink);
      return;
    }
    setState(() {
      _busy = true;
      _pairInputError = null;
    });
    try {
      final ok = await ref.read(connectProvider.notifier).pairFromUri(raw);
      if (!ok && mounted) {
        setState(() => _pairInputError = strings.connectErrorInvalidLink);
      } else if (ok && mounted) {
        _pairUriController.clear();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pastePairingLink() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim();
    if (text != null && text.isNotEmpty && mounted) {
      _pairUriController.text = text;
      setState(() => _pairInputError = null);
    }
  }

  Future<void> _copyPairingLink(AppStrings strings) async {
    final uri = await ref.read(connectProvider.notifier).buildPairingUri();
    if (uri == null) return;
    await Clipboard.setData(ClipboardData(text: uri));
    if (!mounted) return;
    setState(() => _previewPairingUri = uri);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(strings.connectCopiedPairingLink)),
    );
  }

  Future<void> _toggleShowPairingLink() async {
    if (_showPairingLink) {
      setState(() => _showPairingLink = false);
      return;
    }
    final uri = await ref.read(connectProvider.notifier).buildPairingUri();
    if (!mounted) return;
    setState(() {
      _previewPairingUri = uri;
      _showPairingLink = uri != null;
    });
  }

  Future<void> _confirmRevokeHub(AppStrings strings) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(strings.connectRevokeConfirmTitle),
        content: Text(strings.connectRevokeConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(strings.connectRevokeHub),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(connectProvider.notifier).revokeAndUnpair();
      if (!mounted) return;
      setState(() {
        _previewPairingUri = null;
        _showPairingLink = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.connectHubRevokedToast)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unpair(AppStrings strings) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(connectProvider.notifier).unpair();
      if (!mounted) return;
      setState(() {
        _previewPairingUri = null;
        _showPairingLink = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.connectUnpairedToast)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _resolveNoticeText(AppStrings strings, ConnectSessionState s) {
    if (s.lanFallbackReason != null) {
      return switch (s.lanFallbackReason!) {
        ConnectLanFallbackReason.timeout => strings.connectLanFallbackTimeout,
        ConnectLanFallbackReason.invalidUrl ||
        ConnectLanFallbackReason.expired ||
        ConnectLanFallbackReason.invalidHmac ||
        ConnectLanFallbackReason.unauthorized =>
          strings.connectLanFallbackRejected,
        ConnectLanFallbackReason.unreachable ||
        ConnectLanFallbackReason.unavailable =>
          strings.connectLanFallbackUnreachable,
      };
    }
    if (s.errorCode == 'LAN_STREAM_TIMEOUT') {
      return strings.connectLanFallbackTimeout;
    }
    if (s.errorCode == 'LAN_STREAM_REJECTED') {
      return strings.connectLanFallbackRejected;
    }
    if (s.errorCode == 'LAN_STREAM_UNREACHABLE') {
      return strings.connectLanFallbackUnreachable;
    }
    if (s.errorCode == 'UNHANDOFFABLE_LOCAL_TRACK') {
      return strings.connectErrorLocalTrackHandoff;
    }
    if (s.errorMessage != null && s.errorMessage!.isNotEmpty) {
      return s.errorMessage!;
    }
    return null;
  }

  Future<void> _triggerSyncNow(AppStrings strings) async {
    if (_busy) return;
    final ok = await ref.read(connectProvider.notifier).requestLibrarySync();
    if (ok && mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(strings.connectSyncDoneToast)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final strings = ref.watch(appStringsProvider);
    final connectState = ref.watch(connectProvider);
    final defaultRelay = ref.watch(jamRelayUrlProvider).asData?.value ??
        SettingsRepository.defaultJamRelayUrl;

    if (!_relayInitialized) {
      _relayController.text = connectState.relayOrigin ?? defaultRelay;
      _relayInitialized = true;
    }

    final noticeText = _resolveNoticeText(strings, connectState);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(theme, semantic, strings, connectState),
          const SizedBox(height: 16),
          if (noticeText != null) ...[
            ConnectNoticeBanner(
              icon: Icons.error_outline_rounded,
              text: noticeText,
              backgroundColor: theme.colorScheme.errorContainer,
              foregroundColor: theme.colorScheme.onErrorContainer,
            ),
            const SizedBox(height: 12),
          ],
          if (connectState.isPaired)
            _buildPairedContent(theme, semantic, strings, connectState)
          else
            _buildUnpairedContent(theme, semantic, strings),
        ],
      ),
    );
  }

  Widget _buildHeader(
    ThemeData theme,
    AppSemanticColors semantic,
    AppStrings strings,
    ConnectSessionState s,
  ) {
    final (statusLabel, statusColor) = switch (s.status) {
      ConnectConnectionStatus.connected => (
          strings.connectStatusConnected,
          Colors.greenAccent.shade700,
        ),
      ConnectConnectionStatus.connecting => (
          strings.connectStatusConnecting,
          theme.colorScheme.secondary,
        ),
      ConnectConnectionStatus.reconnecting => (
          strings.connectStatusReconnecting,
          Colors.amber.shade700,
        ),
      _ => (strings.connectStatusOffline, semantic.textMuted),
    };

    return Row(
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: theme.colorScheme.primaryContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(
            Icons.devices_rounded,
            color: theme.colorScheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 6,
                runSpacing: 4,
                children: [
                  Text(
                    strings.connectTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: semantic.textPrimary,
                    ),
                  ),
                  if (s.e2eeEnabled)
                    ConnectMiniPill(
                      icon: Icons.lock_rounded,
                      label: strings.connectE2eeBadge,
                      color: theme.colorScheme.primary,
                    ),
                  if (s.isLanStreaming)
                    ConnectMiniPill(
                      icon: Icons.lan_rounded,
                      label: strings.connectLanStreamingBadge,
                      color: theme.colorScheme.tertiary,
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                strings.connectSubtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: semantic.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        ConnectMiniPill(
          icon: Icons.circle,
          iconSize: 8,
          label: statusLabel,
          color: statusColor,
        ),
      ],
    );
  }

  Widget _buildUnpairedContent(
    ThemeData theme,
    AppSemanticColors semantic,
    AppStrings strings,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          key: const ValueKey('connect_create_hub_button'),
          onPressed: _busy ? null : _createHub,
          icon: const Icon(Icons.hub_rounded),
          label: Text(strings.connectCreateHub),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Divider(color: semantic.borderSubtle)),
            Flexible(
              flex: 4,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  strings.connectOrPairDivider,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: semantic.textMuted,
                  ),
                ),
              ),
            ),
            Expanded(child: Divider(color: semantic.borderSubtle)),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('connect_pair_uri_field'),
          controller: _pairUriController,
          autocorrect: false,
          enableSuggestions: false,
          maxLines: 1,
          decoration: InputDecoration(
            labelText: strings.connectPairLinkLabel,
            hintText: strings.connectPairLinkHint,
            errorText: _pairInputError,
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.qr_code_rounded),
            suffixIcon: TextButton(
              onPressed: _busy ? null : _pastePairingLink,
              child: Text(strings.connectPasteAction),
            ),
          ),
          onChanged: (_) {
            if (_pairInputError != null) {
              setState(() => _pairInputError = null);
            }
          },
          onSubmitted: (_) => _pairFromLink(strings),
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          key: const ValueKey('connect_pair_submit_button'),
          onPressed: _busy ? null : () => _pairFromLink(strings),
          icon: const Icon(Icons.link_rounded),
          label: Text(strings.connectPairButton),
        ),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(bottom: 6),
          leading: const Icon(Icons.dns_outlined, size: 20),
          title: Text(
            strings.connectRelayServerLabel,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              color: semantic.textPrimary,
            ),
          ),
          children: [
            TextField(
              controller: _relayController,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: strings.connectRelayServerLabel,
                hintText: SettingsRepository.defaultJamRelayUrl,
                border: const OutlineInputBorder(),
                errorText: _relayController.text.trim().isNotEmpty &&
                        ConnectCrypto.validateRelayOrigin(
                              _relayController.text.trim(),
                            ) ==
                            null
                    ? 'https:// or wss://'
                    : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPairedContent(
    ThemeData theme,
    AppSemanticColors semantic,
    AppStrings strings,
    ConnectSessionState s,
  ) {
    final remoteSnap = s.remoteSnapshot;
    final showRemoteControls =
        s.isConnected && !s.isActiveDevice && remoteSnap != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: semantic.surfaceElevated,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: semantic.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.connectPairingCodeTitle,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: semantic.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        s.shortHubId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w800,
                          color: semantic.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('connect_copy_pairing_link_button'),
                    onPressed: () => _copyPairingLink(strings),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: Text(
                      strings.connectCopyPairingLink,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _toggleShowPairingLink,
                  icon: Icon(
                    _showPairingLink
                        ? Icons.visibility_off_outlined
                        : Icons.qr_code_2_rounded,
                    size: 18,
                  ),
                  label: Text(strings.connectShowPairingLink),
                ),
              ),
              if (_showPairingLink && _previewPairingUri != null) ...[
                const SizedBox(height: 6),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    _previewPairingUri!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (showRemoteControls) ...[
          const SizedBox(height: 12),
          ConnectRemoteNowPlayingCard(
            session: s,
            snapshot: remoteSnap,
            strings: strings,
            onCommand: (action) =>
                ref.read(connectProvider.notifier).sendRemoteCommand(action),
            onTransferHere: s.deviceId == null
                ? null
                : () => ref
                    .read(connectProvider.notifier)
                    .transferPlaybackTo(s.deviceId!),
          ),
        ],
        const SizedBox(height: 14),
        Text(
          strings.connectDevicesHeader,
          style: theme.textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w700,
            color: semantic.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        if (s.peers.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: semantic.surfaceElevated,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: semantic.borderSubtle),
            ),
            child: Text(
              strings.connectNoOtherDevices,
              style: theme.textTheme.bodySmall?.copyWith(
                color: semantic.textSecondary,
              ),
            ),
          )
        else ...[
          for (final peer in s.peers) ...[
            ConnectPeerRowTile(
              peer: peer,
              isSelf: peer.deviceId == s.deviceId,
              isActive: peer.deviceId == s.activeDeviceId,
              strings: strings,
              onTransferTap: (s.isConnected &&
                      peer.online &&
                      peer.deviceId != s.activeDeviceId)
                  ? () => ref
                      .read(connectProvider.notifier)
                      .transferPlaybackTo(peer.deviceId)
                  : null,
            ),
            const SizedBox(height: 8),
          ],
          if (s.peers.length == 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                strings.connectNoOtherDevices,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: semantic.textMuted,
                ),
              ),
            ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (s.isConnected)
              FilledButton.tonalIcon(
                key: const ValueKey('connect_sync_now_button'),
                onPressed: (_busy || s.isSyncing)
                    ? null
                    : () => _triggerSyncNow(strings),
                icon: const Icon(Icons.sync_rounded, size: 18),
                label: Text(
                  s.isSyncing ? strings.connectSyncing : strings.connectSyncNow,
                ),
              ),
            if (s.isActiveConnection)
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => ref.read(connectProvider.notifier).disconnect(),
                icon: const Icon(Icons.link_off_rounded, size: 18),
                label: Text(strings.connectDisconnect),
              )
            else
              FilledButton.tonalIcon(
                onPressed: _busy
                    ? null
                    : () =>
                        ref.read(connectProvider.notifier).reconnectSavedHub(),
                icon: const Icon(Icons.wifi_rounded, size: 18),
                label: Text(strings.connectReconnect),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _unpair(strings),
              icon: const Icon(Icons.logout_rounded, size: 18),
              label: Text(strings.connectUnpair),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: theme.colorScheme.error,
                side: BorderSide(color: theme.colorScheme.error),
              ),
              onPressed: _busy ? null : () => _confirmRevokeHub(strings),
              icon: const Icon(Icons.delete_forever_rounded, size: 18),
              label: Text(strings.connectRevokeHub),
            ),
          ],
        ),
      ],
    );
  }
}
