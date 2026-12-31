import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../widgets/glass_container.dart';
import 'spotify_transfer_formatters.dart';
import 'widgets/spotify_preview_card.dart';

/// Stage 1: Paste public Spotify playlist link, inspect preview, choose target
/// playlist name / destination / keep-synced option, and start transfer.
///
/// Public links ONLY — never displays Spotify login or cookie fields.
class StageInputView extends ConsumerStatefulWidget {
  const StageInputView({super.key});

  @override
  ConsumerState<StageInputView> createState() => _StageInputViewState();
}

class _StageInputViewState extends ConsumerState<StageInputView> {
  late final TextEditingController _urlController;
  late final TextEditingController _nameController;
  Timer? _debounceTimer;
  String? _lastAutoFilledPreviewId;

  @override
  void initState() {
    super.initState();
    final initial = ref.read(spotifyTransferProvider);
    _urlController = TextEditingController(text: initial.inputUrl);
    _nameController = TextEditingController(text: initial.targetPlaylistName);
    _lastAutoFilledPreviewId = initial.preview?.playlistId;
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _urlController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _syncControllers(SpotifyTransferState state, AppStrings strings) {
    if (_urlController.text != state.inputUrl) {
      _urlController.value = TextEditingValue(
        text: state.inputUrl,
        selection: TextSelection.collapsed(offset: state.inputUrl.length),
      );
    }

    final preview = state.preview;
    if (preview != null && preview.playlistId != _lastAutoFilledPreviewId) {
      _lastAutoFilledPreviewId = preview.playlistId;
      final defaultName = strings.spotifyDefaultNameTemplate
          .replaceFirst('{name}', preview.name);
      final targetName = state.targetPlaylistName.trim().isNotEmpty
          ? state.targetPlaylistName
          : defaultName;
      if (_nameController.text != targetName) {
        _nameController.value = TextEditingValue(
          text: targetName,
          selection: TextSelection.collapsed(offset: targetName.length),
        );
      }
      if (state.targetPlaylistName.trim().isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ref
              .read(spotifyTransferProvider.notifier)
              .setTargetPlaylistName(defaultName);
        });
      }
    } else if (preview == null && _lastAutoFilledPreviewId != null) {
      _lastAutoFilledPreviewId = null;
      if (_nameController.text.isNotEmpty) {
        _nameController.clear();
      }
    } else if (_nameController.text != state.targetPlaylistName &&
        state.targetPlaylistName.isEmpty) {
      _nameController.clear();
    }
  }

  void _onUrlChanged(String value) {
    final notifier = ref.read(spotifyTransferProvider.notifier);
    notifier.setInputUrl(value);
    _debounceTimer?.cancel();
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    _debounceTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      final strings = ref.read(appStringsProvider);
      unawaited(
        ref.read(spotifyTransferProvider.notifier).loadPreview(
              trimmed,
              defaultNameTemplate: strings.spotifyDefaultNameTemplate,
            ),
      );
    });
  }

  Future<void> _pasteFromClipboard() async {
    HapticFeedback.selectionClick();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted || text.isEmpty) return;
    _debounceTimer?.cancel();
    _urlController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    final notifier = ref.read(spotifyTransferProvider.notifier);
    final strings = ref.read(appStringsProvider);
    notifier.setInputUrl(text);
    unawaited(
      notifier.loadPreview(
        text,
        defaultNameTemplate: strings.spotifyDefaultNameTemplate,
      ),
    );
  }

  void _clearInput() {
    HapticFeedback.selectionClick();
    _debounceTimer?.cancel();
    _urlController.clear();
    _nameController.clear();
    _lastAutoFilledPreviewId = null;
    ref.read(spotifyTransferProvider.notifier).setInputUrl('');
  }

  Future<void> _handleSyncRecord(
    SpotifySyncedPlaylist record,
    AppStrings strings,
  ) async {
    final result = await ref
        .read(spotifyTransferProvider.notifier)
        .syncNow(record.localPlaylistId);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final String message;
    if (result.errorCode != null) {
      message = formatSpotifyErrorMessage(result.errorCode, strings);
    } else if (result.alreadyUpToDate) {
      message = strings.spotifySyncUpToDate;
    } else if (result.needsReviewCount > 0) {
      message = strings.spotifySyncNeedsReviewTemplate
          .replaceFirst('{added}', '${result.addedCount}')
          .replaceFirst('{review}', '${result.needsReviewCount}');
    } else {
      message = strings.spotifySyncAddedTemplate
          .replaceFirst('{count}', '${result.addedCount}');
    }

    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(message),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;
    final strings = ref.watch(appStringsProvider);
    final state = ref.watch(spotifyTransferProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final isYtmSignedIn = ytmAccount != null && ytmAccount.isValid;
    final syncedAsync = ref.watch(spotifySyncedPlaylistsProvider);
    final syncedPlaylists =
        syncedAsync.asData?.value ?? const <SpotifySyncedPlaylist>[];

    _syncControllers(state, strings);

    final preview = state.preview;
    final canStart = preview != null && !state.isLoadingPreview;
    final estimatedSeconds = preview != null
        ? estimateSpotifyTransferSeconds(preview.totalCount)
        : 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        GlassContainer(
          borderRadius: BorderRadius.circular(22),
          freezeDuringMotion: true,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.brandSeed.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.swap_horiz_rounded,
                      color: AppTheme.brandSeed,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.spotifyTransferTitle,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: semantic.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          strings.spotifyTransferSubtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: semantic.textSecondary,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('spotify_transfer_url_field'),
                controller: _urlController,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.search,
                autocorrect: false,
                onChanged: _onUrlChanged,
                onSubmitted: (value) {
                  _debounceTimer?.cancel();
                  if (value.trim().isNotEmpty) {
                    unawaited(
                      ref.read(spotifyTransferProvider.notifier).loadPreview(
                            value.trim(),
                            defaultNameTemplate:
                                strings.spotifyDefaultNameTemplate,
                          ),
                    );
                  }
                },
                decoration: InputDecoration(
                  labelText: strings.spotifyPasteLinkLabel,
                  hintText: strings.spotifyPasteLinkHint,
                  prefixIcon: const Icon(Icons.link_rounded),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_urlController.text.isNotEmpty)
                        IconButton(
                          key: const ValueKey('spotify_transfer_clear_button'),
                          tooltip: strings.spotifyClearButton,
                          onPressed: _clearInput,
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      IconButton(
                        key: const ValueKey('spotify_transfer_paste_button'),
                        tooltip: strings.spotifyPasteButton,
                        onPressed: _pasteFromClipboard,
                        icon: const Icon(Icons.content_paste_rounded, size: 20),
                      ),
                    ],
                  ),
                  filled: true,
                  fillColor: semantic.surfaceBase.withValues(alpha: 0.72),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: semantic.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: semantic.borderSubtle),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (state.isLoadingPreview) ...[
          const SizedBox(height: 12),
          GlassContainer(
            key: const ValueKey('spotify_preview_loading'),
            borderRadius: BorderRadius.circular(18),
            freezeDuringMotion: true,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    strings.spotifyLoadingPreview,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: semantic.textPrimary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (state.previewErrorCode != null && !state.isLoadingPreview) ...[
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('spotify_preview_error'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer.withValues(alpha: 0.32),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: colorScheme.error.withValues(alpha: 0.40),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 18,
                  color: colorScheme.error,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    formatSpotifyErrorMessage(state.previewErrorCode, strings),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.error,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (preview != null) ...[
          const SizedBox(height: 14),
          SpotifyPreviewCard(
            playlistName: preview.name,
            owner: preview.owner,
            trackCount: preview.totalCount,
            coverUrl: preview.coverUrl,
            usedEmbedFallback:
                preview.usedEmbedFallback || state.usedEmbedFallback,
            strings: strings,
          ),
          const SizedBox(height: 14),
          GlassContainer(
            borderRadius: BorderRadius.circular(22),
            freezeDuringMotion: true,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const ValueKey('spotify_transfer_name_field'),
                  controller: _nameController,
                  onChanged: (value) => ref
                      .read(spotifyTransferProvider.notifier)
                      .setTargetPlaylistName(value),
                  decoration: InputDecoration(
                    labelText: strings.spotifyTargetNameLabel,
                    prefixIcon: const Icon(Icons.playlist_play_rounded),
                    filled: true,
                    fillColor: semantic.surfaceBase.withValues(alpha: 0.72),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: semantic.borderSubtle),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide(color: semantic.borderSubtle),
                    ),
                  ),
                ),
                if (isYtmSignedIn) ...[
                  const SizedBox(height: 16),
                  Text(
                    strings.spotifyDestinationLabel,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: semantic.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _DestinationOptionTile(
                    tileKey: const ValueKey('spotify_destination_paws'),
                    icon: Icons.library_music_rounded,
                    label: strings.spotifyDestinationPaws,
                    selected:
                        state.destination == SpotifyTransferDestination.pawsLocal,
                    onTap: () => ref
                        .read(spotifyTransferProvider.notifier)
                        .setDestination(SpotifyTransferDestination.pawsLocal),
                  ),
                  const SizedBox(height: 8),
                  _DestinationOptionTile(
                    tileKey: const ValueKey('spotify_destination_ytm'),
                    icon: Icons.cloud_queue_rounded,
                    label: strings.spotifyDestinationYtm,
                    selected: state.destination ==
                        SpotifyTransferDestination.ytmPrivate,
                    onTap: () => ref
                        .read(spotifyTransferProvider.notifier)
                        .setDestination(SpotifyTransferDestination.ytmPrivate),
                  ),
                ],
                const SizedBox(height: 12),
                SwitchListTile.adaptive(
                  key: const ValueKey('spotify_transfer_keep_synced_switch'),
                  contentPadding: EdgeInsets.zero,
                  value: state.keepSynced,
                  onChanged: (value) => ref
                      .read(spotifyTransferProvider.notifier)
                      .setKeepSynced(value),
                  title: Text(
                    strings.spotifyKeepSyncedTitle,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: semantic.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    strings.spotifyKeepSyncedDesc,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: semantic.textSecondary,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('spotify_transfer_start_button'),
            onPressed: canStart
                ? () {
                    HapticFeedback.mediumImpact();
                    unawaited(
                      ref
                          .read(spotifyTransferProvider.notifier)
                          .startTransfer(),
                    );
                  }
                : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(
              strings.spotifyStartTransfer,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15.5,
              ),
            ),
          ),
        ),
        if (preview != null && preview.totalCount > 0) ...[
          const SizedBox(height: 10),
          Text(
            strings.spotifyEtaHintTemplate
                .replaceFirst('{count}', '${preview.totalCount}')
                .replaceFirst('{seconds}', '$estimatedSeconds'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: semantic.textSecondary,
              height: 1.35,
            ),
          ),
        ],
        if (syncedPlaylists.isNotEmpty) ...[
          const SizedBox(height: 24),
          Text(
            strings.spotifySyncedPlaylistsHeader,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: semantic.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < syncedPlaylists.length; i++) ...[
            _SyncedPlaylistRow(
              record: syncedPlaylists[i],
              isSyncing:
                  state.activeSyncPlaylistId ==
                  syncedPlaylists[i].localPlaylistId,
              strings: strings,
              onOpen: () {
                final record = syncedPlaylists[i];
                final id = record.localPlaylistId;
                if (id.isEmpty) return;
                if (record.destination ==
                    SpotifyTransferDestination.ytmPrivate) {
                  context.push(
                    AppRoutes.ytmPlaylist,
                    extra: YtmPlaylistInfo(
                      id: id,
                      browseId: id.startsWith('VL') ? id : 'VL$id',
                      title: record.playlistName,
                      subtitle: strings.spotifyDestinationYtm,
                      thumbnailUrl: record.coverUrl,
                      isEditable: true,
                    ),
                  );
                } else {
                  context.push('${AppRoutes.playlistDetail}?playlistId=$id');
                }
              },
              onSync: () => _handleSyncRecord(syncedPlaylists[i], strings),
            ),
            if (i < syncedPlaylists.length - 1) const SizedBox(height: 8),
          ],
        ],
      ],
    );
  }
}

class _DestinationOptionTile extends StatelessWidget {
  const _DestinationOptionTile({
    required this.tileKey,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Key tileKey;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final colorScheme = theme.colorScheme;

    return Material(
      key: tileKey,
      color: selected
          ? colorScheme.primary.withValues(alpha: 0.14)
          : semantic.surfaceBase.withValues(alpha: 0.65),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected ? colorScheme.primary : semantic.borderSubtle,
          width: selected ? 1.4 : 1.0,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: selected ? colorScheme.primary : semantic.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: semantic.textPrimary,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? colorScheme.primary : semantic.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SyncedPlaylistRow extends StatelessWidget {
  const _SyncedPlaylistRow({
    required this.record,
    required this.isSyncing,
    required this.strings,
    required this.onOpen,
    required this.onSync,
  });

  final SpotifySyncedPlaylist record;
  final bool isSyncing;
  final AppStrings strings;
  final VoidCallback onOpen;
  final VoidCallback onSync;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return GlassContainer(
      borderRadius: BorderRadius.circular(16),
      freezeDuringMotion: true,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      record.playlistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: semantic.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      strings.spotifyTotalSongsTemplate.replaceFirst(
                        '{count}',
                        '${record.entries.length}',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: semantic.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.tonalIcon(
            key: ValueKey('spotify_synced_row_sync_${record.localPlaylistId}'),
            onPressed: isSyncing ? null : onSync,
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(0, 38),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: isSyncing
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync_rounded, size: 16),
            label: Text(
              isSyncing ? strings.spotifySyncing : strings.spotifySyncNow,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}
