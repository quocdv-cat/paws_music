import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/animation/app_motion.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/sleep_timer_service.dart';
import '../../core/services/backup/backup_service.dart';
import '../../core/services/device/device_tier_service.dart';
import '../../core/services/diagnostics/app_logger.dart';
import '../../core/services/diagnostics/crash_reporter.dart';
import '../../core/services/music/music_library_service.dart';
import '../../core/services/scrobble/scrobble_service.dart';
import '../../core/services/update/app_update_service.dart';
import '../../core/services/update/update_models.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/user_friendly_error.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/device_tier_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/download_progress_provider.dart';
import '../../providers/jam_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/update_provider.dart';
import '../../repositories/settings_repository.dart';
import '../../widgets/duplicate_songs_sheet.dart';
import '../../widgets/glass_container.dart';
import '../../widgets/jam_session_sheet.dart';
import '../../widgets/update_dialog.dart';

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

    final bentoItems = <_BentoItem>[
      _BentoItem(
        icon: Icons.graphic_eq_rounded,
        title: strings.playbackSection,
        subtitle: strings.settingsPlaybackSub,
        onTap: () => _openPlaybackPage(context),
      ),
      _BentoItem(
        icon: Icons.equalizer_rounded,
        title: strings.settingsEqualizerTitle,
        subtitle: strings.settingsEqualizerSub,
        onTap: () => context.push(AppRoutes.equalizer),
      ),
      _BentoItem(
        icon: Icons.water_drop_outlined,
        title: strings.settingsGlassTitle,
        subtitle: strings.settingsGlassSub,
        onTap: () => _openGlassPage(context),
      ),
      _BentoItem(
        icon: Icons.download_rounded,
        title: strings.settingsStorageTitle,
        subtitle: strings.settingsStorageSub,
        onTap: () => _openStoragePage(context),
      ),
      _BentoItem(
        icon: Icons.tune_rounded,
        title: strings.settingsAppTitle,
        subtitle: strings.settingsAppSub,
        onTap: () => _openAppPage(context),
      ),
      _BentoItem(
        icon: Icons.podcasts_rounded,
        title: strings.settingsScrobblingTitle,
        subtitle: strings.settingsScrobblingSub,
        onTap: () => _openScrobblingPage(context),
      ),
      _BentoItem(
        icon: Icons.group_rounded,
        title: strings.settingsJamTitle,
        subtitle: jamSubtitle,
        highlightBadge: jamSummary.isActive,
        onTap: () => showJamSessionSheet(context),
      ),
      _BentoItem(
        icon: Icons.info_outline_rounded,
        title: strings.settingsAboutTitle,
        subtitle: strings.settingsAboutSub,
        onTap: () => _openAboutPage(context),
      ),
    ];

    final updateBannerItem = _BentoItem(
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

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          children: [
            _SettingsHeader(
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
            _AccountBentoCard(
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
            const SizedBox(height: 14),
            for (var i = 0; i < bentoItems.length; i += 2) ...[
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 148),
                        child: _BentoCard(item: bentoItems[i]),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 148),
                        child: _BentoCard(item: bentoItems[i + 1]),
                      ),
                    ),
                  ],
                ),
              ),
              if (i + 2 < bentoItems.length) const SizedBox(height: 12),
            ],
            const SizedBox(height: 12),
            _UpdateBannerCard(item: updateBannerItem),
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
        builder: (_) => _SettingsSubPage(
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
      builder: (ctx, ref, strings) => const [_ScrobblingSettings()],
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
                leading: _AccountCircleAvatar(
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
                                  leading: _AccountCircleAvatar(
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
      builder: (ctx, ref, strings) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        final isVi = strings.language == AppLanguage.vi;
        final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
        final appearance = ref.watch(appearanceSettingsProvider).value ??
            const AppearanceSettings();
        final deviceTier =
            ref.watch(deviceTierProvider).value ?? DeviceTier.midRange;
        final fasterGlass = ref.watch(shouldUseFasterGlassProvider);
        final reduceMotion = AppMotion.shouldReduceMotion(ctx, appearance);
        final glassSpec = GlassContainer.resolveSpec(
          appearance: appearance,
          deviceTier: deviceTier,
          fasterGlass: fasterGlass,
          reduceMotion: reduceMotion,
          isDark: isDark,
        );
        final glowBlur = AppMotion.resolveGlowBlur(
          appearance.glowIntensity,
          reduceMotion: reduceMotion,
        );

        final String glassStatusLabel;
        if (!appearance.useGlassEffect) {
          glassStatusLabel = isVi ? 'Đang tắt · Nền đặc' : 'Off · Solid surface';
        } else if (glassSpec.isPausedByReduceMotion) {
          glassStatusLabel = isVi
              ? 'Tạm tắt mờ do Giảm chuyển động'
              : 'Blur paused by Reduce Motion';
        } else if (glassSpec.isSkippedForLowEndFasterGlass) {
          glassStatusLabel = isVi
              ? 'Đang tắt mờ do Kính nhẹ hơn (tắt để bật lại)'
              : 'Blur skipped by Faster Glass (turn off to enable)';
        } else if (glassSpec.isBlurCappedByFasterGlass) {
          glassStatusLabel = isVi
              ? 'Đang giới hạn ${glassSpec.effectiveBlur.round()} px bởi Kính nhẹ hơn · Độ mờ ${(appearance.glassOpacity * 100).round()}%'
              : 'Capped at ${glassSpec.effectiveBlur.round()} px by Faster Glass · Tint ${(appearance.glassOpacity * 100).round()}%';
        } else {
          glassStatusLabel = isVi
              ? 'Độ mờ ${glassSpec.effectiveBlur.round()} px · Phủ ${(appearance.glassOpacity * 100).round()}%'
              : 'Blur ${glassSpec.effectiveBlur.round()} px · Tint ${(appearance.glassOpacity * 100).round()}%';
        }

        final String blurReadout = glassSpec.isBlurCappedByFasterGlass
            ? '${appearance.glassBlur.round()} px → ${glassSpec.effectiveBlur.round()} px'
            : '${appearance.glassBlur.round()} px';

        return [
          ListTile(
            title: Text(strings.themeMode),
            subtitle: Text(_getThemeModeName(themeMode, strings)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showThemeModeDialog(ctx, ref, themeMode, strings),
          ),
          SwitchListTile(
            key: const ValueKey('settings_pure_black_switch'),
            title: Text(strings.pureBlackOled),
            subtitle: Text(strings.pureBlackOledDesc),
            value: appearance.usePureBlack,
            onChanged: (_) =>
                ref.read(appearanceSettingsProvider.notifier).togglePureBlack(),
          ),
          SwitchListTile(
            key: const ValueKey('settings_dynamic_color_switch'),
            title: Text(
              isVi
                  ? 'Màu động Material You'
                  : 'Material You Dynamic Color',
            ),
            subtitle: Text(
              isVi
                  ? 'Đồng bộ màu nhấn theo hình nền trên Android 12+. Tự động dùng màu xanh Pawse trên phiên bản cũ hơn.'
                  : 'Match accent colors to your wallpaper on Android 12+. Falls back to Pawse green on older Android versions.',
            ),
            value: ref.watch(useDynamicColorProvider).value ?? true,
            onChanged: (next) =>
                ref.read(useDynamicColorProvider.notifier).setEnabled(next),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: ClipRRect(
              key: const ValueKey('settings_glass_live_preview'),
              borderRadius: BorderRadius.circular(22),
              child: SizedBox(
                height: 112,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            theme.colorScheme.primary.withValues(alpha: 0.92),
                            const Color(0xFF4F46E5),
                            const Color(0xFFEC4899),
                          ],
                        ),
                      ),
                    ),
                    Positioned(
                      left: -18,
                      top: -16,
                      child: Container(
                        width: 78,
                        height: 78,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.amberAccent.withValues(alpha: 0.82),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: -20,
                      child: Container(
                        width: 86,
                        height: 86,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.cyanAccent.withValues(alpha: 0.78),
                        ),
                      ),
                    ),
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: GlassContainer(
                          key: const ValueKey('settings_glass_preview_surface'),
                          borderRadius: BorderRadius.circular(20),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: theme.colorScheme.primary
                                      .withValues(alpha: 0.24),
                                  boxShadow: glowBlur > 0.1
                                      ? [
                                          BoxShadow(
                                            color: theme.colorScheme.primary
                                                .withValues(alpha: 0.55),
                                            blurRadius: glowBlur,
                                            spreadRadius: 1,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: Icon(
                                  Icons.blur_on_rounded,
                                  color: theme.colorScheme.onSurface,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isVi
                                          ? 'Xem trước kính mờ'
                                          : 'Live Glass Preview',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      glassStatusLabel,
                                      key: const ValueKey(
                                        'settings_glass_preview_status',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: theme.colorScheme.onSurface
                                            .withValues(alpha: 0.80),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('settings_glass_effect_switch'),
            title: Text(strings.liquidGlassUi),
            subtitle: Text(strings.liquidGlassUiDesc),
            value: appearance.useGlassEffect,
            onChanged: (_) =>
                ref.read(appearanceSettingsProvider.notifier).toggleGlassEffect(),
          ),
          SwitchListTile(
            key: const ValueKey('settings_faster_glass_switch'),
            title: Text(
              isVi ? 'Kính nhẹ hơn' : 'Faster Glass',
            ),
            subtitle: Text(
              isVi
                  ? 'Giới hạn độ mờ ở 12 px để cuộn mượt hơn (tắt để dùng tối đa 30 px)'
                  : 'Caps blur at 12 px for smoother scrolling (turn off for full 30 px blur)',
            ),
            value: fasterGlass,
            onChanged: (next) =>
                ref.read(fasterGlassProvider.notifier).setMode(next),
          ),
          if (appearance.useGlassEffect) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text(strings.glassBlur)),
                  Text(
                    blurReadout,
                    key: const ValueKey('settings_glass_blur_value'),
                  ),
                ],
              ),
            ),
            Slider(
              key: const ValueKey('settings_glass_blur_slider'),
              value: appearance.glassBlur,
              min: 0,
              max: 30,
              divisions: 15,
              onChanged: (v) =>
                  ref.read(appearanceSettingsProvider.notifier).setGlassBlur(v),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text(strings.glassOpacity)),
                  Text(
                    '${(appearance.glassOpacity * 100).round()}%',
                    key: const ValueKey('settings_glass_opacity_value'),
                  ),
                ],
              ),
            ),
            Slider(
              key: const ValueKey('settings_glass_opacity_slider'),
              value: appearance.glassOpacity,
              min: 0.05,
              max: 0.50,
              divisions: 9,
              onChanged: (v) =>
                  ref.read(appearanceSettingsProvider.notifier).setGlassOpacity(v),
            ),
          ],
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              strings.motionAndLyricsHeader,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('settings_lyrics_animation_switch'),
            title: Text(strings.lyricsAnimationTitle),
            subtitle: Text(strings.lyricsAnimationSub),
            value: appearance.enableLyricsAnimation,
            onChanged: (_) => ref
                .read(appearanceSettingsProvider.notifier)
                .toggleEnableLyricsAnimation(),
          ),
          SwitchListTile(
            key: const ValueKey('settings_reduce_motion_switch'),
            title: Text(strings.reduceMotionTitle),
            subtitle: Text(strings.reduceMotionSub),
            value: appearance.reduceMotion,
            onChanged: (_) => ref
                .read(appearanceSettingsProvider.notifier)
                .toggleReduceMotion(),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(strings.glowIntensityTitle)),
                Text('${(appearance.glowIntensity * 100).round()}%'),
              ],
            ),
          ),
          Slider(
            key: const ValueKey('settings_glow_intensity_slider'),
            value: appearance.glowIntensity,
            min: 0.0,
            max: 1.0,
            divisions: 20,
            onChanged: (v) => ref
                .read(appearanceSettingsProvider.notifier)
                .setGlowIntensity(v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(strings.lyricsAnimSpeedTitle)),
                Text('${appearance.lyricsAnimationSpeed.toStringAsFixed(2)}x'),
              ],
            ),
          ),
          Slider(
            key: const ValueKey('settings_lyrics_speed_slider'),
            value: appearance.lyricsAnimationSpeed,
            min: 0.7,
            max: 1.4,
            divisions: 14,
            onChanged: (v) => ref
                .read(appearanceSettingsProvider.notifier)
                .setLyricsAnimationSpeed(v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(strings.bgBlurIntensityTitle)),
                Text('${(appearance.backgroundBlurIntensity * 100).round()}%'),
              ],
            ),
          ),
          Slider(
            key: const ValueKey('settings_bg_blur_slider'),
            value: appearance.backgroundBlurIntensity,
            min: 0.0,
            max: 1.5,
            divisions: 15,
            onChanged: (v) => ref
                .read(appearanceSettingsProvider.notifier)
                .setBackgroundBlurIntensity(v),
          ),
          SwitchListTile(
            key: const ValueKey('settings_animated_artwork_switch'),
            title: Text(strings.animatedArtworkTitle),
            subtitle: Text(strings.animatedArtworkSub),
            value: appearance.animatedArtwork,
            onChanged: (_) => ref
                .read(appearanceSettingsProvider.notifier)
                .toggleAnimatedArtwork(),
          ),
        ];
      },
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
          _CrashReportsTile(strings: strings),
          _DiagnosticLogsTile(strings: strings),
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

class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader({
    required this.title,
    required this.onBack,
    this.backTooltip = 'Back',
  });

  final String title;
  final VoidCallback onBack;
  final String backTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return Row(
      children: [
        Semantics(
          container: true,
          button: true,
          label: backTooltip,
          excludeSemantics: true,
          child: Tooltip(
            message: backTooltip,
            child: InkWell(
              onTap: () {
                HapticFeedback.lightImpact();
                onBack();
              },
              borderRadius: BorderRadius.circular(24),
              child: SizedBox(
                width: kMinInteractiveDimension,
                height: kMinInteractiveDimension,
                child: Center(
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: semantic.surfaceElevated,
                      border: Border.all(
                        color: semantic.borderSubtle,
                      ),
                    ),
                    child: Icon(
                      Icons.arrow_back_rounded,
                      color: theme.colorScheme.onSurface,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountBentoCard extends StatelessWidget {
  const _AccountBentoCard({
    required this.title,
    required this.subtitle,
    required this.avatarUrl,
    required this.initials,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final String? avatarUrl;
  final String initials;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);

    return Material(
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
              _AccountCircleAvatar(
                avatarUrl: avatarUrl,
                initials: initials,
                size: 50,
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
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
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

class _AccountCircleAvatar extends StatelessWidget {
  const _AccountCircleAvatar({
    required this.avatarUrl,
    required this.initials,
    required this.size,
  });

  final String? avatarUrl;
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasUrl = avatarUrl != null &&
        avatarUrl!.trim().isNotEmpty &&
        !Platform.environment.containsKey('FLUTTER_TEST');

    if (hasUrl) {
      return ClipOval(
        child: Image.network(
          avatarUrl!,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackCircle(theme),
        ),
      );
    }
    return _fallbackCircle(theme);
  }

  Widget _fallbackCircle(ThemeData theme) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: theme.colorScheme.surfaceContainerHighest,
      ),
      alignment: Alignment.center,
      child: initials.isNotEmpty
          ? Text(
              initials,
              style: TextStyle(
                fontSize: size * 0.36,
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurface,
              ),
            )
          : Icon(
              Icons.person_rounded,
              size: size * 0.5,
              color: theme.colorScheme.onSurfaceVariant,
            ),
    );
  }
}

class _BentoItem {
  const _BentoItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.highlightBadge = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool highlightBadge;
}

class _BentoCard extends StatelessWidget {
  const _BentoCard({required this.item});

  final _BentoItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final badgeBg = item.highlightBadge
        ? theme.colorScheme.primary.withValues(alpha: 0.22)
        : (isDark
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.42)
            : theme.colorScheme.primaryContainer.withValues(alpha: 0.7));
    final badgeIconColor = item.highlightBadge
        ? theme.colorScheme.primary
        : theme.colorScheme.onPrimaryContainer;

    return Material(
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: semantic.borderSubtle),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: item.onTap,
        onLongPress: item.onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Icon(item.icon, size: 20, color: badgeIconColor),
              ),
              const SizedBox(height: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UpdateBannerCard extends StatelessWidget {
  const _UpdateBannerCard({required this.item});

  final _BentoItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final badgeBg = item.highlightBadge
        ? theme.colorScheme.primary.withValues(alpha: 0.22)
        : (isDark
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.42)
            : theme.colorScheme.primaryContainer.withValues(alpha: 0.7));
    final badgeIconColor = item.highlightBadge
        ? theme.colorScheme.primary
        : theme.colorScheme.onPrimaryContainer;

    return Material(
      key: const ValueKey('settings_update_banner'),
      color: theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(color: semantic.borderSubtle),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: item.onTap,
        onLongPress: item.onLongPress,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Icon(item.icon, size: 22, color: badgeIconColor),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        item.subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          height: 1.3,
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
      ),
    );
  }
}

class _SettingsSubPage extends ConsumerWidget {
  const _SettingsSubPage({
    required this.titleBuilder,
    required this.builder,
  });

  final String Function(AppStrings) titleBuilder;
  final List<Widget> Function(BuildContext, WidgetRef, AppStrings) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = ref.watch(appStringsProvider);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
              child: _SettingsHeader(
                title: titleBuilder(strings),
                backTooltip: strings.back,
                onBack: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                children: builder(context, ref, strings),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Last.fm & ListenBrainz configuration. Secrets are written exclusively via
/// [ScrobbleService] -> SecureSessionStore; only non-secret flags are kept in
/// SharedPreferences. Secret fields are never pre-filled or logged.
class _ScrobblingSettings extends ConsumerStatefulWidget {
  const _ScrobblingSettings();

  @override
  ConsumerState<_ScrobblingSettings> createState() =>
      _ScrobblingSettingsState();
}

class _ScrobblingSettingsState extends ConsumerState<_ScrobblingSettings> {
  final _apiKey = TextEditingController();
  final _apiSecret = TextEditingController();
  final _sessionKey = TextEditingController();
  final _username = TextEditingController();
  final _lbToken = TextEditingController();
  final _discordToken = TextEditingController();

  bool _hasLastFm = false;
  bool _hasListenBrainz = false;
  bool _hasDiscordToken = false;
  int _pending = 0;
  bool _flushing = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _apiKey.dispose();
    _apiSecret.dispose();
    _sessionKey.dispose();
    _username.dispose();
    _lbToken.dispose();
    _discordToken.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final service = ref.read(scrobbleServiceProvider);
    final discord = ref.read(discordRpcServiceProvider);
    final creds = await service.loadCredentials();
    final pending = await service.pendingCount();
    final hasDiscord = await discord.hasToken();
    if (!mounted) return;
    setState(() {
      _hasLastFm = creds.hasLastFm;
      _hasListenBrainz = creds.hasListenBrainz;
      _hasDiscordToken = hasDiscord;
      _pending = pending;
      if (_username.text.isEmpty) _username.text = creds.username;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _saveLastFm(AppStrings strings) async {
    final service = ref.read(scrobbleServiceProvider);
    final apiKey = _apiKey.text.trim();
    final apiSecret = _apiSecret.text.trim();
    final sessionKey = _sessionKey.text.trim();
    if (apiKey.isEmpty || apiSecret.isEmpty || sessionKey.isEmpty) {
      _toast(strings.lastFmFieldsRequired);
      return;
    }
    try {
      await service.saveLastFmCredentials(
        apiKey: apiKey,
        apiSecret: apiSecret,
        sessionKey: sessionKey,
        username: _username.text,
      );
      await ref
          .read(lastFmUsernameProvider.notifier)
          .setUsername(_username.text);
      _apiKey.clear();
      _apiSecret.clear();
      _sessionKey.clear();
      await _refresh();
      _toast(strings.lastFmSavedToast);
    } catch (_) {
      _toast(strings.lastFmSaveErrorToast);
    }
  }

  Future<void> _clearLastFm(AppStrings strings) async {
    try {
      await ref.read(scrobbleServiceProvider).clearLastFmCredentials();
      await ref.read(lastFmUsernameProvider.notifier).setUsername(null);
      await ref.read(lastFmEnabledProvider.notifier).setEnabled(false);
      _username.clear();
      await _refresh();
      _toast(strings.lastFmClearedToast);
    } catch (_) {
      _toast(strings.lastFmClearErrorToast);
    }
  }

  Future<void> _saveListenBrainz(AppStrings strings) async {
    final token = _lbToken.text.trim();
    if (token.isEmpty) {
      _toast(strings.listenBrainzTokenRequired);
      return;
    }
    try {
      await ref.read(scrobbleServiceProvider).saveListenBrainzToken(token);
      _lbToken.clear();
      await _refresh();
      _toast(strings.listenBrainzSavedToast);
    } catch (_) {
      _toast(strings.listenBrainzSaveErrorToast);
    }
  }

  Future<void> _clearListenBrainz(AppStrings strings) async {
    try {
      await ref.read(scrobbleServiceProvider).clearListenBrainzToken();
      await ref.read(listenBrainzEnabledProvider.notifier).setEnabled(false);
      await _refresh();
      _toast(strings.listenBrainzClearedToast);
    } catch (_) {
      _toast(strings.listenBrainzClearErrorToast);
    }
  }

  Future<void> _flush(AppStrings strings) async {
    if (_flushing) return;
    setState(() => _flushing = true);
    final sent = await ref.read(scrobbleServiceProvider).flushOfflineQueue();
    await _refresh();
    if (!mounted) return;
    setState(() => _flushing = false);
    final noun = strings.language == AppLanguage.vi
        ? 'scrobble'
        : (sent == 1 ? 'scrobble' : 'scrobbles');
    _toast(
      strings.submittedScrobblesTemplate
          .replaceFirst('{count}', '$sent')
          .replaceFirst('{noun}', noun),
    );
  }

  Widget _secretField(
    TextEditingController controller,
    String label,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: TextField(
        controller: controller,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(appStringsProvider);
    final lastFmEnabled = ref.watch(lastFmEnabledProvider).asData?.value ?? false;
    final lbEnabled =
        ref.watch(listenBrainzEnabledProvider).asData?.value ?? false;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Last.fm', style: theme.textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.lastFmEnable),
          subtitle: Text(
            _hasLastFm ? strings.lastFmSavedSub : strings.lastFmEmptySub,
          ),
          value: lastFmEnabled,
          onChanged: (v) =>
              ref.read(lastFmEnabledProvider.notifier).setEnabled(v),
        ),
        _secretField(_apiKey, strings.apiKeyLabel),
        _secretField(_apiSecret, strings.apiSecretLabel),
        _secretField(_sessionKey, strings.sessionKeyLabel),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TextField(
            controller: _username,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: strings.usernameOptionalLabel,
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: () => _saveLastFm(strings),
                child: Text(strings.saveLastFm),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: _hasLastFm ? () => _clearLastFm(strings) : null,
                child: Text(strings.clear),
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        Text('ListenBrainz', style: theme.textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(strings.listenBrainzEnable),
          subtitle: Text(
            _hasListenBrainz
                ? strings.listenBrainzSavedSub
                : strings.listenBrainzEmptySub,
          ),
          value: lbEnabled,
          onChanged: (v) =>
              ref.read(listenBrainzEnabledProvider.notifier).setEnabled(v),
        ),
        _secretField(_lbToken, strings.userTokenLabel),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed: () => _saveListenBrainz(strings),
                child: Text(strings.saveToken),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, kMinInteractiveDimension),
                ),
                onPressed:
                    _hasListenBrainz ? () => _clearListenBrainz(strings) : null,
                child: Text(strings.clear),
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.queue_music_rounded),
          title: Text(strings.pendingOfflineScrobbles),
          trailing: Text('$_pending', style: theme.textTheme.titleMedium),
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, kMinInteractiveDimension),
          ),
          onPressed: _flushing ? null : () => _flush(strings),
          icon: const Icon(Icons.sync_rounded),
          label: Text(strings.flushOfflineQueue),
        ),
        const Divider(height: 32),
        Builder(
          builder: (discordCtx) {
            final discordEnabled = ref.watch(discordRpcEnabledProvider);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Discord Rich Presence',
                  style: theme.textTheme.titleMedium,
                ),
                SwitchListTile(
                  key: const ValueKey('settings_discord_rpc_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(strings.discordEnable),
                  subtitle: Text(
                    _hasDiscordToken
                        ? strings.discordSavedSub
                        : strings.discordEmptySub,
                  ),
                  value: discordEnabled,
                  onChanged: (v) =>
                      ref.read(discordRpcEnabledProvider.notifier).setEnabled(v),
                ),
                _secretField(_discordToken, strings.discordTokenLabel),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                        ),
                        onPressed: () async {
                          final value = _discordToken.text.trim();
                          if (value.isEmpty) {
                            _toast(strings.discordTokenRequired);
                            return;
                          }
                          await ref
                              .read(discordRpcServiceProvider)
                              .saveToken(value);
                          _discordToken.clear();
                          await _refresh();
                          _toast(strings.discordSavedToast);
                        },
                        child: Text(strings.saveToken),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, kMinInteractiveDimension),
                        ),
                        onPressed: _hasDiscordToken
                            ? () async {
                                await ref
                                    .read(discordRpcServiceProvider)
                                    .clearToken();
                                await _refresh();
                                _toast(strings.discordClearedToast);
                              }
                            : null,
                        child: Text(strings.clear),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _CrashReportsTile extends StatelessWidget {
  const _CrashReportsTile({required this.strings});

  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return _LogFileInspectorTile(
      tileKey: const ValueKey('settings_crash_reports_tile'),
      icon: Icons.bug_report_outlined,
      title: strings.crashReportsTitle,
      emptyText: strings.crashReportsEmpty,
      clearedText: strings.crashReportsCleared,
      shareSubject: 'Pawse Crash Reports',
      strings: strings,
      readLogs: () => CrashReporter.instance.readCrashLogs(),
      getSizeBytes: () => CrashReporter.instance.getCrashLogSizeBytes(),
      getLogFile: () => CrashReporter.instance.getCrashLogFile(),
      clearLogs: () => CrashReporter.instance.clearCrashLogs(),
      countEntries: CrashReporter.countEntries,
    );
  }
}

class _DiagnosticLogsTile extends StatelessWidget {
  const _DiagnosticLogsTile({required this.strings});

  final AppStrings strings;

  static int _countDiagnosticLines(String logs) {
    final trimmed = logs.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed
        .split('\n')
        .where((line) => line.startsWith('['))
        .length;
  }

  @override
  Widget build(BuildContext context) {
    return _LogFileInspectorTile(
      tileKey: const ValueKey('settings_diagnostic_logs_tile'),
      icon: Icons.article_outlined,
      title: strings.diagnosticLogsTitle,
      emptyText: strings.diagnosticLogsEmpty,
      clearedText: strings.diagnosticLogsCleared,
      shareSubject: 'Pawse Diagnostic Logs',
      strings: strings,
      readLogs: () => AppLogger.instance.readLogs(),
      getSizeBytes: () => AppLogger.instance.getLogSizeBytes(),
      getLogFile: () => AppLogger.instance.exportLogFile(),
      clearLogs: () => AppLogger.instance.clearLogs(),
      countEntries: _countDiagnosticLines,
    );
  }
}

class _LogFileInspectorTile extends StatefulWidget {
  const _LogFileInspectorTile({
    required this.tileKey,
    required this.icon,
    required this.title,
    required this.emptyText,
    required this.clearedText,
    required this.shareSubject,
    required this.strings,
    required this.readLogs,
    required this.getSizeBytes,
    required this.getLogFile,
    required this.clearLogs,
    required this.countEntries,
  });

  final Key tileKey;
  final IconData icon;
  final String title;
  final String emptyText;
  final String clearedText;
  final String shareSubject;
  final AppStrings strings;
  final Future<String> Function() readLogs;
  final Future<int> Function() getSizeBytes;
  final Future<File> Function() getLogFile;
  final Future<void> Function() clearLogs;
  final int Function(String logs) countEntries;

  @override
  State<_LogFileInspectorTile> createState() => _LogFileInspectorTileState();
}

class _LogFileInspectorTileState extends State<_LogFileInspectorTile> {
  int _logCount = 0;
  int _sizeBytes = 0;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _refreshSummary();
  }

  Future<void> _refreshSummary() async {
    final logs = await widget.readLogs();
    final size = await widget.getSizeBytes();
    if (!mounted) return;
    setState(() {
      _logCount = widget.countEntries(logs);
      _sizeBytes = size;
      _loaded = true;
    });
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  Future<void> _openInspectorDialog(BuildContext context) async {
    var logs = await widget.readLogs();
    if (!context.mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final hasLogs = logs.trim().isNotEmpty;

          return AlertDialog(
            title: Text(widget.title),
            content: SizedBox(
              width: double.maxFinite,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      hasLogs ? logs : widget.emptyText,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: hasLogs
                            ? Theme.of(ctx).colorScheme.onSurface
                            : Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            actions: [
              TextButton.icon(
                onPressed: hasLogs
                    ? () async {
                        try {
                          final file = await widget.getLogFile();
                          await SharePlus.instance.share(
                            ShareParams(
                              files: [XFile(file.path)],
                              text: widget.shareSubject,
                            ),
                          );
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  UserFriendlyError.format(
                                    e,
                                    language: widget.strings.language,
                                  ),
                                ),
                              ),
                            );
                          }
                        }
                      }
                    : null,
                icon: const Icon(Icons.share_rounded, size: 18),
                label: Text(widget.strings.share),
              ),
              TextButton.icon(
                onPressed: hasLogs
                    ? () async {
                        await widget.clearLogs();
                        logs = '';
                        setDialogState(() {});
                        await _refreshSummary();
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(content: Text(widget.clearedText)),
                          );
                        }
                      }
                    : null,
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: Text(widget.strings.clear),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(widget.strings.close),
              ),
            ],
          );
        },
      ),
    );
    await _refreshSummary();
  }

  @override
  Widget build(BuildContext context) {
    final sizeText = _formatBytes(_sizeBytes);
    final template = _logCount == 1
        ? widget.strings.logSingularTemplate
        : widget.strings.logsCountTemplate;
    final subtitle = !_loaded
        ? widget.strings.loading
        : template
            .replaceFirst('{count}', '$_logCount')
            .replaceFirst('{size}', sizeText);

    return ListTile(
      key: widget.tileKey,
      leading: Icon(widget.icon),
      title: Text(widget.title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => _openInspectorDialog(context),
    );
  }
}
