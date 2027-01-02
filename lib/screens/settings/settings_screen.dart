import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/sleep_timer_service.dart';
import '../../core/services/backup/backup_service.dart';
import '../../core/services/music/music_library_service.dart';
import '../../core/services/spotify/spotify_transfer_models.dart';
import '../../core/services/update/app_update_service.dart';
import '../../core/services/update/update_models.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/user_friendly_error.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/connect_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/jam_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/spotify_transfer_provider.dart';
import '../../providers/update_provider.dart';
import '../../repositories/settings_repository.dart';
import '../../widgets/connect_device_sheet.dart';
import '../../widgets/duplicate_songs_sheet.dart';
import '../../widgets/jam_session_sheet.dart';
import '../../widgets/update_dialog.dart';
import 'widgets/glass_appearance_subpage.dart';
import 'widgets/scrobbling_settings_section.dart';
import 'widgets/settings_bento_widgets.dart';
import 'widgets/settings_diagnostics_tiles.dart';
import 'widgets/settings_spotify_transfer_card.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final strings = ref.watch(appStringsProvider);
    final updateState = ref.watch(updateStateProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
    final playlistsCount = _isTestEnv
        ? 0
        : (ref.watch(ytmUserPlaylistsProvider).asData?.value.length ?? 0);

    final isSignedIn = ytmAccount != null && ytmAccount.isValid;
    final initials = _initialsFromName(ytmAccount?.accountName);
    final versionLabel =
        updateState.currentVersion?.versionName ?? AppConstants.appVersion;

    final updateCardSubtitle = switch (updateState.status) {
      UpdateStatus.idle => strings.checkForUpdates,
      _ => _formatUpdateStatusSubtitle(updateState, strings),
    };
    final jamSummary = ref.watch(
      jamProvider.select(
        (s) => (
          isActive: s.isActive,
          code: s.displayRoomCode,
          count: s.participantCount,
        ),
      ),
    );
    final jamSubtitle = jamSummary.isActive && jamSummary.code != null
        ? strings.settingsJamSubActive
            .replaceFirst('{code}', jamSummary.code!)
            .replaceFirst('{count}', '${jamSummary.count}')
        : strings.settingsJamSubIdle;

    final connectSummary = ref.watch(
      connectProvider.select(
        (s) => (
          isPaired: s.isPaired,
          isConnected: s.isConnected,
          hasMulti: s.hasMultipleOnlineDevices,
          shortHub: s.shortHubId,
          onlineCount: s.onlinePeerCount,
        ),
      ),
    );
    final connectSubtitle = connectSummary.isConnected
        ? strings.settingsConnectSubActive
            .replaceFirst('{count}', '${connectSummary.onlineCount}')
        : connectSummary.isPaired
            ? strings.settingsConnectSubPairedOffline
                .replaceFirst('{hub}', connectSummary.shortHub)
            : strings.settingsConnectSubIdle;

    final bentoItems = <SettingsBentoItem>[
      SettingsBentoItem(
        icon: Icons.graphic_eq_rounded,
        title: strings.playbackSection,
        subtitle: strings.settingsPlaybackSub,
        onTap: () => _openPlaybackPage(context),
      ),
      SettingsBentoItem(
        icon: Icons.equalizer_rounded,
        title: strings.settingsEqualizerTitle,
        subtitle: strings.settingsEqualizerSub,
        onTap: () => context.push(AppRoutes.equalizer),
      ),
      SettingsBentoItem(
        icon: Icons.water_drop_outlined,
        title: strings.settingsGlassTitle,
        subtitle: strings.settingsGlassSub,
        onTap: () => _openGlassPage(context),
      ),
      SettingsBentoItem(
        icon: Icons.download_rounded,
        title: strings.settingsStorageTitle,
        subtitle: strings.settingsStorageSub,
        onTap: () => _openStoragePage(context),
      ),
      SettingsBentoItem(
        icon: Icons.tune_rounded,
        title: strings.settingsAppTitle,
        subtitle: strings.settingsAppSub,
        onTap: () => _openAppPage(context),
      ),
      SettingsBentoItem(
        icon: Icons.podcasts_rounded,
        title: strings.settingsScrobblingTitle,
        subtitle: strings.settingsScrobblingSub,
        onTap: () => _openScrobblingPage(context),
      ),
      SettingsBentoItem(
        icon: Icons.group_rounded,
        title: strings.settingsJamTitle,
        subtitle: jamSubtitle,
        highlightBadge: jamSummary.isActive,
        onTap: () => showJamSessionSheet(context),
      ),
      SettingsBentoItem(
        icon: Icons.info_outline_rounded,
        title: strings.settingsAboutTitle,
        subtitle: strings.settingsAboutSub,
        onTap: () => _openAboutPage(context),
      ),
    ];

    final updateBannerItem = SettingsBentoItem(
      icon: updateState.status == UpdateStatus.updateAvailable
          ? Icons.new_releases_rounded
          : Icons.system_update_rounded,
      title: strings.appUpdateSection,
      subtitle: updateCardSubtitle,
      highlightBadge: updateState.status == UpdateStatus.updateAvailable,
      onTap: () => _handleManualUpdateCheck(context, ref),
      onLongPress: kReleaseMode
          ? null
          : () => _showManifestUrlDialog(
                context,
                ref,
                ref.read(updateManifestUrlProvider).asData?.value ??
                    AppUpdateService.defaultManifestUrl,
              ),
    );

    final hasActiveSpotifyTransfer = ref.watch(
      spotifyTransferProvider.select(
        (s) =>
            s.stage == SpotifyTransferStage.running ||
            s.stage == SpotifyTransferStage.review ||
            s.activeSyncPlaylistId != null,
      ),
    );
    final spotifyTransferCard = SettingsSpotifyTransferCard(
      onTap: () => context.push(AppRoutes.spotifyTransfer),
    );

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          children: [
            SettingsHeader(
              title: strings.settingsTitle,
              backTooltip: strings.back,
              onBack: () {
                if (Navigator.of(context).canPop()) {
                  context.pop();
                } else {
                  context.go(AppRoutes.home);
                }
              },
            ),
            const SizedBox(height: 18),
            AccountBentoCard(
              title: isSignedIn
                  ? (ytmAccount.accountName ?? strings.tabYouTubeMusic)
                  : strings.ytmSignIn,
              subtitle: isSignedIn
                  ? (playlistsCount > 0
                      ? '$playlistsCount ${strings.playlistsCountWord}'
                      : (ytmAccount.accountHandle ?? strings.ytmSignedInAs))
                  : strings.ytmSignInSubtitle,
              avatarUrl: isSignedIn ? ytmAccount.avatarUrl : null,
              initials: initials,
              onTap: () => _openAccountPage(context),
            ),
            if (hasActiveSpotifyTransfer) ...[
              const SizedBox(height: 12),
              spotifyTransferCard,
            ],
            const SizedBox(height: 14),
            for (var i = 0; i < bentoItems.length; i += 2) ...[
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 148),
                        child: SettingsBentoCard(item: bentoItems[i]),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 148),
                        child: SettingsBentoCard(item: bentoItems[i + 1]),
                      ),
                    ),
                  ],
                ),
              ),
              if (i + 2 < bentoItems.length) const SizedBox(height: 12),
            ],
            if (!hasActiveSpotifyTransfer) ...[
              const SizedBox(height: 12),
              spotifyTransferCard,
            ],
            const SizedBox(height: 12),
            _SettingsConnectBannerCard(
              title: strings.settingsConnectTitle,
              subtitle: connectSubtitle,
              isConnected: connectSummary.isConnected,
              hasMultipleDevices: connectSummary.hasMulti,
              onTap: () => showConnectDeviceSheet(context),
            ),
            const SizedBox(height: 12),
            SettingsUpdateBannerCard(item: updateBannerItem),
            const SizedBox(height: 28),
            Text(
              '${strings.appTitle} $versionLabel',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75),
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _initialsFromName(String? name) {
    if (name == null || name.trim().isEmpty) return '';
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length == 1) {
      return parts.first.substring(0, 1).toUpperCase();
    }
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  void _pushSubPage(
    BuildContext context, {
    required String Function(AppStrings) titleBuilder,
    required List<Widget> Function(BuildContext, WidgetRef, AppStrings) builder,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsSubPage(
          titleBuilder: titleBuilder,
          builder: builder,
        ),
      ),
    );
  }

  void _openScrobblingPage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (_) => 'Scrobbling',
      builder: (ctx, ref, strings) => const [ScrobblingSettingsSection()],
    );
  }

  void _openAccountPage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (_) => 'YouTube Music',
      builder: (ctx, ref, strings) {
        final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
        final theme = Theme.of(ctx);
        if (ytmAccount != null && ytmAccount.isValid) {
          final channelsAsync = ref.watch(ytmAccountChannelsProvider);
          final channels =
              channelsAsync.asData?.value ?? const <YtmAccountChannel>[];
          final isVi = strings.language == AppLanguage.vi;
          final channelSubtitle = channelsAsync.isLoading
              ? (isVi ? 'Đang quét các kênh...' : 'Scanning channels...')
              : channels.length > 1
                  ? strings.channelsAvailableCount
                      .replaceFirst('{count}', '${channels.length}')
                  : (ytmAccount.accountHandle ??
                      ytmAccount.accountName ??
                      (isVi
                          ? 'Chạm để quét lại kênh'
                          : 'Tap to rescan channels'));
          final syncHistory =
              ref.watch(ytmSyncHistoryProvider).asData?.value ?? true;
          final serverQueueHandoff =
              ref.watch(ytmServerQueueHandoffProvider).asData?.value ?? true;
          final preferStudioAudio =
              ref.watch(ytmPreferStudioAudioProvider).asData?.value ?? true;

          return [
            Card(
              child: ListTile(
                contentPadding: const EdgeInsets.all(14),
                leading: AccountCircleAvatar(
                  avatarUrl: ytmAccount.avatarUrl,
                  initials: _initialsFromName(ytmAccount.accountName),
                  size: 52,
                ),
                title: Text(
                  ytmAccount.accountName ?? strings.tabYouTubeMusic,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(ytmAccount.accountHandle ?? strings.ytmSignedInAs),
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(Icons.switch_account_rounded),
              title: Text(strings.switchChannel),
              subtitle: Text(
                channelSubtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: channelsAsync.isLoading
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.chevron_right_rounded),
              onTap: () => _showChannelPickerSheet(ctx, ref, channels),
            ),
            ListTile(
              leading: const Icon(Icons.library_music_outlined),
              title: Text(strings.tabYtmLibrary),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(ctx);
                context.go(AppRoutes.library);
              },
            ),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: Text(strings.refreshProfile),
              onTap: () => ref.read(ytmAccountProvider.notifier).refreshProfile(),
            ),
            const Divider(),
            SwitchListTile(
              secondary: const Icon(Icons.history_rounded),
              title: Text(strings.syncHistoryTitle),
              subtitle: Text(strings.syncHistorySub),
              value: syncHistory,
              onChanged: (value) =>
                  ref.read(ytmSyncHistoryProvider.notifier).setEnabled(value),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.devices_rounded),
              title: Text(strings.serverQueueHandoffTitle),
              subtitle: Text(strings.serverQueueHandoffSub),
              value: serverQueueHandoff,
              onChanged: (value) => ref
                  .read(ytmServerQueueHandoffProvider.notifier)
                  .setEnabled(value),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.album_rounded),
              title: Text(strings.preferStudioAudioTitle),
              subtitle: Text(strings.preferStudioAudioSub),
              value: preferStudioAudio,
              onChanged: (value) => ref
                  .read(ytmPreferStudioAudioProvider.notifier)
                  .setEnabled(value),
            ),
            const Divider(),
            ListTile(
              leading: Icon(Icons.logout_rounded, color: theme.colorScheme.error),
              title: Text(
                strings.ytmSignOut,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              onTap: () async {
                await ref.read(ytmAccountProvider.notifier).signOut();
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text(strings.signedOutOfYtm)),
                  );
                }
              },
            ),
          ];
        }

        return [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.ytmSignIn,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    strings.ytmSignInSubtitle,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(
                          kMinInteractiveDimension,
                        ),
                      ),
                      onPressed: () async {
                        try {
                          final session = await ref
                              .read(ytmAccountProvider.notifier)
                              .signInWithWebView();
                          if (session != null && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  strings.signedInAsName.replaceFirst(
                                    '{name}',
                                    session.accountName ?? strings.tabYouTubeMusic,
                                  ),
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  UserFriendlyError.format(
                                    e,
                                    language: strings.language,
                                  ),
                                ),
                              ),
                            );
                          }
                        }
                      },
                      icon: const Icon(Icons.login_rounded),
                      label: Text(strings.ytmSignIn),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(
                          kMinInteractiveDimension,
                        ),
                      ),
                      onPressed: () => _showCookieSignInDialog(ctx, ref, strings),
                      icon: const Icon(Icons.cookie_outlined),
                      label: Text(strings.ytmSignInWithCookie),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    strings.cookieHelperNote,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ];
      },
    );
  }

  Future<void> _showChannelPickerSheet(
    BuildContext ctx,
    WidgetRef ref,
    List<YtmAccountChannel> initialChannels,
  ) async {
    final strings = ref.read(appStringsProvider);
    final isVi = strings.language == AppLanguage.vi;
    int? switchingIndex;
    await showModalBottomSheet<void>(
      context: ctx,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.7;
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return Consumer(
              builder: (sheetCtx, sheetRef, _) {
                final channelsAsync = sheetRef.watch(ytmAccountChannelsProvider);
                final channels = channelsAsync.asData?.value ?? initialChannels;
                return SafeArea(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: maxHeight),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  strings.switchChannel,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: isVi ? 'Quét lại kênh' : 'Rescan channels',
                                icon: channelsAsync.isLoading
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.refresh_rounded),
                                onPressed: channelsAsync.isLoading
                                    ? null
                                    : () => sheetRef
                                        .invalidate(ytmAccountChannelsProvider),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        if (channelsAsync.isLoading && channels.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const CircularProgressIndicator(),
                                const SizedBox(height: 12),
                                Text(
                                  isVi
                                      ? 'Đang quét các kênh...'
                                      : 'Scanning channels...',
                                ),
                              ],
                            ),
                          )
                        else if (channels.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  isVi
                                      ? 'Không tìm thấy kênh nào khác.'
                                      : 'No additional channels found.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: () => sheetRef
                                      .invalidate(ytmAccountChannelsProvider),
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: Text(
                                    isVi ? 'Quét lại' : 'Rescan',
                                  ),
                                ),
                              ],
                            ),
                          )
                        else
                          Flexible(
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: channels.length,
                              itemBuilder: (_, index) {
                                final channel = channels[index];
                                final isSwitching = switchingIndex == index;
                                return ListTile(
                                  enabled: switchingIndex == null,
                                  leading: AccountCircleAvatar(
                                    avatarUrl: channel.avatarUrl,
                                    initials: _initialsFromName(channel.name),
                                    size: 40,
                                  ),
                                  title: Text(
                                    channel.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: (channel.handle ?? '').isNotEmpty
                                      ? Text(
                                          channel.handle!,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        )
                                      : null,
                                  trailing: isSwitching
                                      ? const SizedBox(
                                          width: 20,
                                          height: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : channel.isSelected
                                          ? Icon(
                                              Icons.check_circle_rounded,
                                              color: theme.colorScheme.primary,
                                            )
                                          : null,
                                  onTap: () async {
                                    if (channel.isSelected) {
                                      Navigator.of(sheetCtx).pop();
                                      return;
                                    }
                                    setSheetState(() => switchingIndex = index);
                                    try {
                                      await sheetRef
                                          .read(ytmAccountProvider.notifier)
                                          .switchChannel(channel);
                                      if (sheetCtx.mounted) {
                                        Navigator.of(sheetCtx).pop();
                                      }
                                      if (ctx.mounted) {
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              strings.switchedToChannel
                                                  .replaceFirst(
                                                '{name}',
                                                channel.name,
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    } catch (e) {
                                      if (sheetCtx.mounted) {
                                        setSheetState(
                                          () => switchingIndex = null,
                                        );
                                      }
                                      if (ctx.mounted) {
                                        final friendly =
                                            UserFriendlyError.format(
                                          e,
                                          language: strings.language,
                                        );
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                            content: Text(
                                              strings.failedSwitchChannel
                                                  .replaceFirst(
                                                '{error}',
                                                friendly,
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    }
                                  },
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _showCookieSignInDialog(
    BuildContext ctx,
    WidgetRef ref,
    AppStrings strings,
  ) async {
    final cookieController = TextEditingController();
    final authUserController = TextEditingController(text: '0');
    try {
      final submitted = await showDialog<bool>(
        context: ctx,
        builder: (dialogCtx) => AlertDialog(
          title: Text(strings.ytmSignInWithCookie),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                strings.cookieHelperNote,
                style: Theme.of(dialogCtx).textTheme.bodySmall?.copyWith(
                      color: Theme.of(dialogCtx).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: cookieController,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: strings.cookieInputLabel,
                  hintText: strings.cookieInputHint,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: authUserController,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: strings.authUserLabel,
                  hintText: '0',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogCtx).pop(true),
              child: Text(strings.ytmSignIn),
            ),
          ],
        ),
      );
      if (submitted != true || !ctx.mounted) return;
      final session =
          await ref.read(ytmAccountProvider.notifier).signInWithCookie(
                cookieController.text,
                authUser: authUserController.text,
              );
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text(
              strings.signedInAsName.replaceFirst(
                '{name}',
                session.accountName ?? strings.tabYouTubeMusic,
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(
            content: Text(
              UserFriendlyError.format(e, language: strings.language),
            ),
          ),
        );
      }
    } finally {
      cookieController.dispose();
      authUserController.dispose();
    }
  }

  void _openPlaybackPage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (s) => s.playbackSection,
      builder: (ctx, ref, strings) {
        final playbackSettings =
            ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
        final advancedPlayback = ref.watch(advancedPlaybackSettingsProvider);
        final sleepTimerRemaining = ref.watch(sleepTimerRemainingProvider).value;

        return [
          SwitchListTile(
            title: Text(strings.resumePlayback),
            subtitle: Text(strings.resumePlaybackSub),
            value: playbackSettings.resumePlayback,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleResumePlayback(),
          ),
          SwitchListTile(
            title: Text(strings.autoPlay),
            subtitle: Text(strings.autoPlaySub),
            value: playbackSettings.autoPlay,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleAutoPlay(),
          ),
          SwitchListTile(
            title: Text(strings.rememberQueue),
            subtitle: Text(strings.rememberQueueSub),
            value: playbackSettings.rememberQueue,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleRememberQueue(),
          ),
          SwitchListTile(
            title: Text(strings.defaultShuffle),
            subtitle: Text(strings.defaultShuffleSub),
            value: playbackSettings.defaultShuffle,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleDefaultShuffle(),
          ),
          ListTile(
            title: Text(strings.defaultRepeatMode),
            subtitle: Text(_getRepeatModeName(playbackSettings.defaultRepeat, strings)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showRepeatModeDialog(
              ctx,
              ref,
              playbackSettings.defaultRepeat,
              strings,
            ),
          ),
          const Divider(),
          SwitchListTile(
            title: Text(strings.gaplessPlaybackTitle),
            subtitle: Text(strings.gaplessPlaybackSub),
            value: advancedPlayback.gaplessPlayback,
            onChanged: (_) => ref
                .read(advancedPlaybackSettingsProvider.notifier)
                .toggleGaplessPlayback(),
          ),
          SwitchListTile(
            title: Text(strings.volumeNormalizationTitle),
            subtitle: Text(strings.volumeNormalizationSub),
            value: advancedPlayback.volumeNormalization,
            onChanged: (_) => ref
                .read(advancedPlaybackSettingsProvider.notifier)
                .toggleVolumeNormalization(),
          ),
          ListTile(
            title: Text(strings.replayGainModeTitle),
            subtitle: Text(
              _getReplayGainModeName(advancedPlayback.replayGainMode, strings),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showReplayGainModeDialog(
              ctx,
              ref,
              advancedPlayback.replayGainMode,
              strings,
            ),
          ),
          ListTile(
            title: Text(strings.crossfadeDurationTitle),
            subtitle: Text(
              advancedPlayback.crossfadeSeconds == 0
                  ? strings.disabled
                  : strings.secondsTemplate.replaceFirst(
                      '{count}',
                      '${advancedPlayback.crossfadeSeconds}',
                    ),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showCrossfadeDialog(
              ctx,
              ref,
              advancedPlayback.crossfadeSeconds,
              strings,
            ),
          ),
          SwitchListTile(
            title: Text(strings.smartQueueTitle),
            subtitle: Text(strings.smartQueueSub),
            value: advancedPlayback.smartQueueEnabled,
            onChanged: (_) => ref
                .read(advancedPlaybackSettingsProvider.notifier)
                .toggleSmartQueue(),
          ),
          ListTile(
            title: Text(strings.defaultPlaybackSpeedTitle),
            subtitle: Text('${advancedPlayback.playbackSpeed}x'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showPlaybackSpeedDialog(
              ctx,
              ref,
              advancedPlayback.playbackSpeed,
              strings,
            ),
          ),
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Text(strings.audioEnhancementsTitle),
            subtitle: Text(
              [
                if (advancedPlayback.preferNonDrcAudio) 'Non-DRC',
                if (advancedPlayback.skipSilence) strings.skipSilenceTitle,
                if (advancedPlayback.sponsorBlockEnabled) 'SponsorBlock',
              ].isEmpty
                  ? strings.off
                  : [
                      if (advancedPlayback.preferNonDrcAudio) 'Non-DRC',
                      if (advancedPlayback.skipSilence) strings.skipSilenceTitle,
                      if (advancedPlayback.sponsorBlockEnabled) 'SponsorBlock',
                    ].join(' · '),
            ),
            children: [
              SwitchListTile(
                title: Text(strings.skipSilenceTitle),
                subtitle: Text(strings.skipSilenceSub),
                value: advancedPlayback.skipSilence,
                onChanged: (_) => ref
                    .read(advancedPlaybackSettingsProvider.notifier)
                    .toggleSkipSilence(),
              ),
              SwitchListTile(
                title: Text(strings.nonDrcTitle),
                subtitle: Text(strings.nonDrcSub),
                value: advancedPlayback.preferNonDrcAudio,
                onChanged: (_) => ref
                    .read(advancedPlaybackSettingsProvider.notifier)
                    .togglePreferNonDrcAudio(),
              ),
              SwitchListTile(
                title: Text(strings.sponsorBlockTitle),
                subtitle: Text(strings.sponsorBlockSub),
                value: advancedPlayback.sponsorBlockEnabled,
                onChanged: (_) => ref
                    .read(advancedPlaybackSettingsProvider.notifier)
                    .toggleSponsorBlock(),
              ),
            ],
          ),
          const Divider(),
          ListTile(
            title: Text(strings.sleepTimer),
            subtitle: Text(
              SleepTimerService.instance.isStopAfterCurrentSong
                  ? strings.stopAfterCurrentSong
                  : sleepTimerRemaining != null
                      ? strings.stoppingInTemplate.replaceFirst(
                          '{time}',
                          _formatDuration(sleepTimerRemaining),
                        )
                      : strings.off,
            ),
            trailing: SleepTimerService.instance.isActive
                ? TextButton(
                    onPressed: () {
                      SleepTimerService.instance.cancel();
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text(strings.sleepTimerCanceled)),
                      );
                    },
                    child: Text(strings.cancel),
                  )
                : const Icon(Icons.chevron_right_rounded),
            onTap: () => _showSleepTimerSheet(ctx, ref, strings),
          ),
          SwitchListTile(
            title: Text(strings.mediaNotificationTitle),
            subtitle: Text(strings.mediaNotificationSub),
            value: playbackSettings.enableNotification,
            onChanged: (_) => ref
                .read(playbackSettingsProvider.notifier)
                .toggleEnableNotification(),
          ),
          SwitchListTile(
            key: const ValueKey('settings_live_lyrics_notification_switch'),
            title: Text(
              strings.language == AppLanguage.vi
                  ? 'Lời bài hát trên thông báo'
                  : 'Live Lyrics in Notification',
            ),
            subtitle: Text(
              strings.language == AppLanguage.vi
                  ? 'Hiển thị câu hát đang phát trong thông báo điều khiển nhạc'
                  : 'Show the current synced lyric line in the media notification',
            ),
            value: ref
                    .watch(appearanceSettingsProvider)
                    .value
                    ?.liveLyricsInNotification ??
                false,
            onChanged: (next) => ref
                .read(appearanceSettingsProvider.notifier)
                .setLiveLyricsInNotification(next),
          ),
        ];
      },
    );
  }

  void _openGlassPage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (s) => s.settingsGlassPageTitle,
      builder: (ctx, ref, strings) => buildGlassAppearanceSubpageChildren(
        context: ctx,
        ref: ref,
        strings: strings,
        getThemeModeName: _getThemeModeName,
        showThemeModeDialog: _showThemeModeDialog,
      ),
    );
  }

  void _openStoragePage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (s) => s.settingsStoragePageTitle,
      builder: (ctx, ref, strings) {
        final theme = Theme.of(ctx);
        final storageStatsAsync = ref.watch(storageStatsProvider);

        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: storageStatsAsync.when(
              loading: () => const Center(child: LinearProgressIndicator()),
              error: (e, _) => Text(
                strings.storageLoadError.replaceFirst(
                  '{error}',
                  UserFriendlyError.format(e, language: strings.language),
                ),
              ),
              data: (stats) => Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildStatItem(ctx, strings.filterSongs, '${stats.songCount}'),
                        _buildStatItem(ctx, strings.filterAlbums, '${stats.albumCount}'),
                        _buildStatItem(ctx, strings.filterArtists, '${stats.artistCount}'),
                        _buildStatItem(
                          ctx,
                          strings.filterPlaylists,
                          '${stats.playlistCount}',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(child: Text(strings.audioFilesStorageLabel)),
                        Text(
                          stats.formattedStorageSize,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.sync_rounded),
            title: Text(strings.rescanMusicTitle),
            subtitle: Text(strings.rescanMusicSub),
            onTap: () => _rescanMusic(ctx, ref, strings),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: Text(strings.musicFoldersTitle),
            subtitle: Text(strings.musicFoldersSub),
            onTap: () => _showMusicFoldersSheet(ctx, ref, strings),
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_rounded),
            title: Text(strings.removeMissingSongsTitle),
            subtitle: Text(strings.removeMissingSongsSub),
            onTap: () => _removeMissingSongs(ctx, ref, strings),
          ),
          ListTile(
            leading: const Icon(Icons.copy_all_rounded),
            title: Text(strings.deduplicateSongsTitle),
            subtitle: Text(strings.deduplicateSongsSub),
            onTap: () => _deduplicateSongs(ctx, ref),
          ),
          ListTile(
            leading: const Icon(Icons.image_not_supported_outlined),
            title: Text(strings.clearArtworkCacheTitle),
            subtitle: Text(strings.clearArtworkCacheSub),
            onTap: () => _clearArtworkCache(ctx, ref, strings),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.backup_rounded),
            title: Text(strings.exportBackupTitle),
            subtitle: Text(strings.exportBackupSub),
            onTap: () => _exportBackup(ctx, ref, strings),
          ),
          ListTile(
            leading: const Icon(Icons.restore_rounded),
            title: Text(strings.restoreBackupTitle),
            subtitle: Text(strings.restoreBackupSub),
            onTap: () => _importBackup(ctx, ref, strings),
          ),
          const Divider(),
          Builder(
            builder: (smartCtx) {
              final smartConfig = ref.watch(smartDownloadConfigProvider);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    key: const ValueKey('settings_smart_downloads_switch'),
                    secondary: const Icon(Icons.downloading_rounded),
                    title: Text(strings.smartDownloadsTitle),
                    subtitle: Text(strings.smartDownloadsSub),
                    value: smartConfig.enabled,
                    onChanged: (_) => ref
                        .read(smartDownloadConfigProvider.notifier)
                        .toggleEnabled(),
                  ),
                  ListTile(
                    leading: const Icon(Icons.library_music_outlined),
                    title: Text(strings.smartCacheLimitTitle),
                    subtitle: Text(
                      strings.smartCacheLimitSub
                          .replaceFirst('{tracks}', '${smartConfig.maxTracks}')
                          .replaceFirst('{mb}', '${smartConfig.maxQuotaMb}'),
                    ),
                    onTap: () {
                      final next = smartConfig.maxTracks == 10
                          ? 25
                          : (smartConfig.maxTracks == 25 ? 50 : 10);
                      ref
                          .read(smartDownloadConfigProvider.notifier)
                          .setMaxTracks(next);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.sync_alt_rounded),
                    title: Text(strings.syncSmartDownloadsTitle),
                    onTap: () async {
                      final result = await ref
                          .read(smartDownloadServiceProvider)
                          .syncNow(config: smartConfig);
                      if (!smartCtx.mounted) return;
                      ScaffoldMessenger.of(smartCtx).showSnackBar(
                        SnackBar(
                          content: Text(
                            strings.syncSmartDownloadsResult
                                .replaceFirst(
                                  '{downloaded}',
                                  '${result.downloadedCount}',
                                )
                                .replaceFirst(
                                  '{evicted}',
                                  '${result.evictedCount}',
                                ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              );
            },
          ),
        ];
      },
    );
  }

  void _openAppPage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (s) => s.settingsAppTitle,
      builder: (ctx, ref, strings) {
        final theme = Theme.of(ctx);
        final language = ref.watch(appLanguageProvider).value ?? AppLanguage.en;
        final permissionsStatusAsync = ref.watch(permissionsStatusProvider);
        final manifestUrlAsync = ref.watch(updateManifestUrlProvider);

        return [
          ListTile(
            leading: const Icon(Icons.translate_rounded),
            title: Text(strings.languageLabel),
            subtitle: Text(language == AppLanguage.vi ? 'Tiếng Việt' : 'English'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showLanguageDialog(ctx, ref, language),
          ),
          ListTile(
            leading: const Icon(Icons.analytics_outlined),
            title: Text(strings.listeningStatsTitle),
            subtitle: Text(strings.listeningStatsSub),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.statistics),
          ),
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: Text(strings.listeningHistoryTitle),
            subtitle: Text(strings.listeningHistorySub),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.history),
          ),
          CrashReportsTile(strings: strings),
          DiagnosticLogsTile(strings: strings),
          if (!kReleaseMode)
            ListTile(
              leading: const Icon(Icons.link_rounded),
              title: Text(strings.updateSourceUrl),
              subtitle: Text(
                manifestUrlAsync.asData?.value ?? AppUpdateService.defaultManifestUrl,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.edit_outlined, size: 20),
              onTap: () => _showManifestUrlDialog(
                ctx,
                ref,
                manifestUrlAsync.asData?.value ??
                    AppUpdateService.defaultManifestUrl,
              ),
            ),
          const Divider(),
          permissionsStatusAsync.when(
            loading: () => const SizedBox.shrink(),
            error: (_, _) => const SizedBox.shrink(),
            data: (perms) {
              final audioGranted = perms['audio'] ?? false;
              final notificationGranted = perms['notification'] ?? false;
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            audioGranted
                                ? Icons.check_circle_rounded
                                : Icons.warning_rounded,
                            color: audioGranted
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              strings.storageAudioPermLabel.replaceFirst(
                                '{status}',
                                audioGranted
                                    ? strings.permGranted
                                    : strings.permDenied,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            notificationGranted
                                ? Icons.check_circle_rounded
                                : Icons.info_outline_rounded,
                            color: notificationGranted
                                ? theme.colorScheme.primary
                                : theme.colorScheme.onSurfaceVariant,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              strings.notificationsPermLabel.replaceFirst(
                                '{status}',
                                notificationGranted
                                    ? strings.permGranted
                                    : strings.permOptional,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (!audioGranted) ...[
                        const SizedBox(height: 10),
                        FilledButton.tonal(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, kMinInteractiveDimension),
                          ),
                          onPressed: () => openAppSettings(),
                          child: Text(strings.openAndroidSettings),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ];
      },
    );
  }

  void _openAboutPage(BuildContext context) {
    _pushSubPage(
      context,
      titleBuilder: (s) => s.settingsAboutTitle,
      builder: (ctx, ref, strings) {
        final updateState = ref.watch(updateStateProvider);
        return [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.asset(
                      'assets/images/app_logo.png',
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.appTitle,
                          style: Theme.of(ctx).textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          updateState.currentVersion?.displayVersion ??
                              '${AppConstants.appVersion} (Build ${AppConstants.appBuildNumber})',
                          style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                                color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          ListTile(
            title: Text(strings.supportedFormatsTitle),
            subtitle: const Text('MP3, FLAC, WAV, AAC, M4A, OGG, OPUS, WEBM'),
          ),
          ListTile(
            title: Text(strings.openSourceLicensesTitle),
            subtitle: Text(strings.openSourceLicensesSub),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showLicensePage(
              context: ctx,
              applicationName: strings.appTitle,
              applicationVersion:
                  updateState.currentVersion?.displayVersion ??
                      '${AppConstants.appVersion}+${AppConstants.appBuildNumber}',
              applicationIcon: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.asset(
                    'assets/images/app_logo.png',
                    width: 52,
                    height: 52,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ),
          ),
        ];
      },
    );
  }

  Widget _buildStatItem(BuildContext context, String label, String value) {
    return Column(
      children: [
        Text(
          value,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        const SizedBox(height: 2),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    );
  }

  String _getThemeModeName(ThemeMode mode, AppStrings strings) {
    switch (mode) {
      case ThemeMode.dark:
        return strings.themeModeDark;
      case ThemeMode.light:
        return strings.themeModeLight;
      case ThemeMode.system:
        return strings.themeModeSystem;
    }
  }

  String _getRepeatModeName(String mode, AppStrings strings) {
    switch (mode) {
      case 'all':
        return strings.repeatAll;
      case 'one':
        return strings.repeatOne;
      case 'off':
      default:
        return strings.repeatOff;
    }
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void _showLanguageDialog(
    BuildContext context,
    WidgetRef ref,
    AppLanguage current,
  ) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ref.read(appStringsProvider).languageLabel),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('English'),
              trailing: current == AppLanguage.en
                  ? Icon(Icons.check_rounded, color: Theme.of(ctx).colorScheme.primary)
                  : null,
              onTap: () {
                ref.read(appLanguageProvider.notifier).setLanguage(AppLanguage.en);
                Navigator.pop(ctx);
              },
            ),
            ListTile(
              title: const Text('Tiếng Việt'),
              trailing: current == AppLanguage.vi
                  ? Icon(Icons.check_rounded, color: Theme.of(ctx).colorScheme.primary)
                  : null,
              onTap: () {
                ref.read(appLanguageProvider.notifier).setLanguage(AppLanguage.vi);
                Navigator.pop(ctx);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showThemeModeDialog(
    BuildContext context,
    WidgetRef ref,
    ThemeMode current,
    AppStrings strings,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.themeMode),
          content: RadioGroup<ThemeMode>(
            groupValue: current,
            onChanged: (val) {
              if (val != null) {
                ref.read(themeModeProvider.notifier).setThemeMode(val);
                Navigator.pop(context);
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ThemeMode>(
                  title: Text(strings.themeModeSystem),
                  value: ThemeMode.system,
                ),
                RadioListTile<ThemeMode>(
                  title: Text(strings.themeModeLight),
                  value: ThemeMode.light,
                ),
                RadioListTile<ThemeMode>(
                  title: Text(strings.themeModeDark),
                  value: ThemeMode.dark,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showRepeatModeDialog(
    BuildContext context,
    WidgetRef ref,
    String current,
    AppStrings strings,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.defaultRepeatMode),
          content: RadioGroup<String>(
            groupValue: current,
            onChanged: (val) {
              if (val != null) {
                ref.read(playbackSettingsProvider.notifier).setDefaultRepeat(val);
                Navigator.pop(context);
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<String>(
                  title: Text(strings.repeatOff),
                  value: 'off',
                ),
                RadioListTile<String>(
                  title: Text(strings.repeatAll),
                  value: 'all',
                ),
                RadioListTile<String>(
                  title: Text(strings.repeatOne),
                  value: 'one',
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _getReplayGainModeName(ReplayGainMode mode, AppStrings strings) {
    switch (mode) {
      case ReplayGainMode.off:
        return strings.off;
      case ReplayGainMode.track:
        return strings.replayGainTrackGain;
      case ReplayGainMode.album:
        return strings.replayGainAlbumGain;
    }
  }

  void _showReplayGainModeDialog(
    BuildContext context,
    WidgetRef ref,
    ReplayGainMode currentMode,
    AppStrings strings,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.replayGainModeTitle),
          content: RadioGroup<ReplayGainMode>(
            groupValue: currentMode,
            onChanged: (val) {
              if (val != null) {
                ref
                    .read(advancedPlaybackSettingsProvider.notifier)
                    .setReplayGainMode(val);
                Navigator.pop(context);
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ReplayGainMode>(
                  title: Text(strings.off),
                  value: ReplayGainMode.off,
                ),
                RadioListTile<ReplayGainMode>(
                  title: Text(strings.replayGainTrackGain),
                  value: ReplayGainMode.track,
                ),
                RadioListTile<ReplayGainMode>(
                  title: Text(strings.replayGainAlbumGain),
                  value: ReplayGainMode.album,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCrossfadeDialog(
    BuildContext context,
    WidgetRef ref,
    int currentSeconds,
    AppStrings strings,
  ) {
    final options = [0, 2, 4, 6, 8, 10, 12];
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.crossfadeDurationTitle),
          content: RadioGroup<int>(
            groupValue: currentSeconds,
            onChanged: (val) {
              if (val != null) {
                ref.read(advancedPlaybackSettingsProvider.notifier).setCrossfadeSeconds(val);
                Navigator.pop(context);
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: options.map((sec) {
                return RadioListTile<int>(
                  title: Text(
                    sec == 0
                        ? strings.disabled
                        : strings.secondsTemplate.replaceFirst('{count}', '$sec'),
                  ),
                  value: sec,
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showPlaybackSpeedDialog(
    BuildContext context,
    WidgetRef ref,
    double currentSpeed,
    AppStrings strings,
  ) {
    final speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(strings.defaultPlaybackSpeedTitle),
          content: RadioGroup<double>(
            groupValue: currentSpeed,
            onChanged: (val) {
              if (val != null) {
                ref.read(advancedPlaybackSettingsProvider.notifier).setPlaybackSpeed(val);
                Navigator.pop(context);
              }
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: speeds.map((spd) {
                return RadioListTile<double>(
                  title: Text(
                    '${spd}x${spd == 1.0 ? strings.speedNormalSuffix : ''}',
                  ),
                  value: spd,
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showSleepTimerSheet(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) {
    final customMinutesController = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
            top: 16,
            left: 16,
            right: 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                strings.setSleepTimerTitle,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [15, 30, 45, 60, 90].map((mins) {
                  return ActionChip(
                    label: Text(
                      strings.sleepTimerMinTemplate
                          .replaceFirst('{count}', '$mins'),
                    ),
                    onPressed: () {
                      SleepTimerService.instance.setTimer(Duration(minutes: mins));
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            strings.sleepTimerSetTemplate
                                .replaceFirst('{count}', '$mins'),
                          ),
                        ),
                      );
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.music_off_rounded),
                title: Text(strings.stopAfterCurrentSong),
                onTap: () {
                  SleepTimerService.instance.setStopAfterCurrentSong();
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(strings.stopAfterSongSnack)),
                  );
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: customMinutesController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: strings.customMinutesLabel,
                        border: const OutlineInputBorder(),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, kMinInteractiveDimension),
                    ),
                    onPressed: () {
                      final val = int.tryParse(customMinutesController.text.trim());
                      if (val != null && val > 0) {
                        SleepTimerService.instance.setTimer(Duration(minutes: val));
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              strings.sleepTimerSetTemplate
                                  .replaceFirst('{count}', '$val'),
                            ),
                          ),
                        );
                      }
                    },
                    child: Text(strings.setAction),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _rescanMusic(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(strings.scanningMusicFiles)),
    );
    try {
      final repository = ref.read(songRepositoryProvider);
      final service = MusicLibraryService(repository);
      await service.scanDevice(
        pruneMissing: true,
        isCancelled: () => !context.mounted,
      );
      invalidateLibrarySongLists(ref);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(storageStatsProvider);
      ref.invalidate(scannedFoldersProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(strings.scanComplete)),
        );
      }
    } catch (e) {
      if (context.mounted) {
        final friendly = UserFriendlyError.format(e, language: strings.language);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(strings.scanError.replaceFirst('{error}', friendly)),
          ),
        );
      }
    }
  }

  void _showMusicFoldersSheet(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Consumer(
          builder: (context, ref, child) {
            final foldersAsync = ref.watch(scannedFoldersProvider);
            return DraggableScrollableSheet(
              initialChildSize: 0.6,
              minChildSize: 0.3,
              maxChildSize: 0.9,
              expand: false,
              builder: (context, scrollController) {
                return Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Text(
                        strings.musicFoldersTitle,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                    ),
                    Expanded(
                      child: foldersAsync.when(
                        loading: () => const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(
                          child: Text(
                            strings.errorLoadingFolders.replaceFirst(
                              '{error}',
                              UserFriendlyError.format(
                                e,
                                language: strings.language,
                              ),
                            ),
                          ),
                        ),
                        data: (folders) {
                          if (folders.isEmpty) {
                            return Center(
                              child: Text(strings.noMusicFoldersScanned),
                            );
                          }
                          return ListView.builder(
                            controller: scrollController,
                            itemCount: folders.length,
                            itemBuilder: (context, index) {
                              final folder = folders[index];
                              return ListTile(
                                leading: const Icon(Icons.folder_rounded),
                                title: Text(folder.name),
                                subtitle: Text(
                                  '${folder.path}\n${strings.songsCountTemplate.replaceFirst('{count}', '${folder.songCount}')}',
                                ),
                                isThreeLine: true,
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _removeMissingSongs(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.removeMissingSongsTitle),
        content: Text(strings.removeMissingSongsBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.cleanUpAction),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final repo = ref.read(settingsRepositoryProvider);
      final report = await repo.removeMissingSongsDetailed();
      invalidateLibrarySongLists(ref);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(storageStatsProvider);
      ref.invalidate(scannedFoldersProvider);

      if (context.mounted) {
        final count = report.prunedCount;
        final isVi = strings.language == AppLanguage.vi;
        final noun = isVi ? 'bài hát' : (count == 1 ? 'track' : 'tracks');
        final String message;
        if (report.abortedReason == 'permission_denied') {
          message = strings.prunePermissionRequired;
        } else if (report.abortedReason == 'storage_inaccessible') {
          message = strings.pruneStorageInaccessible;
        } else if (report.skippedReferencedCount > 0) {
          message = strings.pruneSuccessSkippedTemplate
              .replaceFirst('{count}', '$count')
              .replaceFirst('{noun}', noun)
              .replaceFirst('{skipped}', '${report.skippedReferencedCount}');
        } else {
          message = strings.pruneSuccessTemplate
              .replaceFirst('{count}', '$count')
              .replaceFirst('{noun}', noun);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message)),
        );
      }
    }
  }

  Future<void> _deduplicateSongs(BuildContext context, WidgetRef ref) async {
    await showDuplicateSongsSheet(context, ref);
  }

  Future<void> _clearArtworkCache(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) async {
    final repo = ref.read(settingsRepositoryProvider);
    await repo.clearArtworkCache();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(strings.artworkCacheCleared)),
      );
    }
  }

  Future<void> _exportBackup(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) async {
    try {
      final service = BackupService(ref.read(appDatabaseProvider));
      await service.exportAndShareBackup();
    } catch (e) {
      if (context.mounted) {
        final friendly = UserFriendlyError.format(e, language: strings.language);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.backupFailed.replaceFirst('{error}', friendly),
            ),
          ),
        );
      }
    }
  }

  Future<void> _importBackup(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) async {
    try {
      final service = BackupService(ref.read(appDatabaseProvider));
      final result = await service.importBackupFromPicker();
      if (result == null) return;

      ref.invalidate(playlistsProvider);
      ref.invalidate(favoriteSongsProvider);
      invalidateLibrarySongLists(ref);
      ref.invalidate(equalizerStateProvider);
      ref.invalidate(storageStatsProvider);

      final restoredEq = await ref.read(equalizerStateProvider.future);
      await ref.read(audioPlayerServiceProvider).applyEqualizerState(restoredEq);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.restoreSuccessTemplate
                  .replaceFirst('{playlists}', '${result.playlistsRestored}')
                  .replaceFirst('{favorites}', '${result.favoritesRestored}'),
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        final friendly = UserFriendlyError.format(e, language: strings.language);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.restoreFailed.replaceFirst('{error}', friendly),
            ),
          ),
        );
      }
    }
  }

  String _formatUpdateStatusSubtitle(UpdateState state, AppStrings strings) {
    final current = state.currentVersion?.displayVersion ??
        '${AppConstants.appVersion} (Build ${AppConstants.appBuildNumber})';
    final lastChecked = state.lastCheckedAt;
    final checkedSuffix = lastChecked == null
        ? ''
        : ' • ${lastChecked.hour.toString().padLeft(2, '0')}:${lastChecked.minute.toString().padLeft(2, '0')}';

    return switch (state.status) {
      UpdateStatus.checking => strings.checkingForUpdates,
      UpdateStatus.upToDate => '${strings.upToDate} ($current)$checkedSuffix',
      UpdateStatus.updateAvailable =>
        '${strings.updateAvailable}: v${state.availableUpdate?.versionName ?? ''}',
      UpdateStatus.downloading =>
        '${strings.downloadingUpdate} ${(state.progress * 100).round()}%',
      UpdateStatus.downloadCompleted ||
      UpdateStatus.verifying =>
        strings.verifyingApk,
      UpdateStatus.readyToInstall ||
      UpdateStatus.installing =>
        strings.readyToInstall,
      UpdateStatus.awaitingPermission => strings.permissionRequiredTitle,
      UpdateStatus.updateCancelled =>
        strings.updatePausedTemplate.replaceFirst('{version}', current),
      UpdateStatus.error => state.errorMessage ?? strings.updateCheckFailed,
      UpdateStatus.idle => strings.checkForUpdates,
    };
  }

  Future<void> _handleManualUpdateCheck(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final currentState = ref.read(updateStateProvider);
    if (currentState.availableUpdate != null &&
        (currentState.status == UpdateStatus.updateAvailable ||
            currentState.status == UpdateStatus.readyToInstall ||
            currentState.status == UpdateStatus.awaitingPermission ||
            currentState.status == UpdateStatus.updateCancelled)) {
      await showAppUpdateDialog(context);
      return;
    }

    final shouldShowDialog =
        await ref.read(updateStateProvider.notifier).checkForUpdates(isManual: true);
    if (!context.mounted) return;

    final updatedState = ref.read(updateStateProvider);
    if (shouldShowDialog || updatedState.status == UpdateStatus.error) {
      await showAppUpdateDialog(context);
    } else if (updatedState.status == UpdateStatus.upToDate) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(ref.read(appStringsProvider).upToDate)),
      );
    }
  }

  Future<void> _showManifestUrlDialog(
    BuildContext context,
    WidgetRef ref,
    String currentUrl,
  ) async {
    if (kReleaseMode) return;
    final controller = TextEditingController(text: currentUrl);
    final formKey = GlobalKey<FormState>();

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ref.read(appStringsProvider).updateSourceUrl),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(
              hintText: 'https://raw.githubusercontent.com/.../manifest.json',
              border: OutlineInputBorder(),
            ),
            validator: (val) {
              if (val == null || !UpdateManifest.isValidUpdateUrl(val)) {
                return ref.read(appStringsProvider).invalidManifestUrl;
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await ref.read(appUpdateServiceProvider).resetManifestUrl();
              ref.invalidate(updateManifestUrlProvider);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(ref.read(appStringsProvider).resetDefault),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ref.read(appStringsProvider).cancel),
          ),
          FilledButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              await ref
                  .read(appUpdateServiceProvider)
                  .setManifestUrl(controller.text.trim());
              ref.invalidate(updateManifestUrlProvider);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: Text(ref.read(appStringsProvider).save),
          ),
        ],
      ),
    );
    controller.dispose();
  }
}

class _SettingsConnectBannerCard extends StatelessWidget {
  const _SettingsConnectBannerCard({
    required this.title,
    required this.subtitle,
    required this.isConnected,
    required this.hasMultipleDevices,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool isConnected;
  final bool hasMultipleDevices;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final badgeBg = isConnected
        ? theme.colorScheme.primary.withValues(alpha: 0.22)
        : (isDark
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.42)
            : theme.colorScheme.primaryContainer.withValues(alpha: 0.7));
    final badgeIconColor = isConnected
        ? theme.colorScheme.primary
        : theme.colorScheme.onPrimaryContainer;

    return Material(
      key: const ValueKey('settings_pawse_connect_card'),
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: semantic.borderSubtle),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: badgeBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.devices_rounded,
                      size: 22,
                      color: badgeIconColor,
                    ),
                  ),
                  if (hasMultipleDevices)
                    Positioned(
                      right: -2,
                      top: -2,
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: Colors.greenAccent.shade400,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.colorScheme.surfaceContainerLow,
                            width: 1.8,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right_rounded,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
