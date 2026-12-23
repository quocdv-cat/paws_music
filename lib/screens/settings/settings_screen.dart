import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/sleep_timer_service.dart';
import '../../core/services/backup/backup_service.dart';
import '../../core/services/diagnostics/app_logger.dart';
import '../../core/services/diagnostics/crash_reporter.dart';
import '../../core/services/music/music_library_service.dart';
import '../../core/services/scrobble/scrobble_service.dart';
import '../../core/services/update/app_update_service.dart';
import '../../core/services/update/update_models.dart';
import '../../core/services/youtube/youtube_innertube_service.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/jam_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/player_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/update_provider.dart';
import '../../repositories/settings_repository.dart';
import '../../widgets/duplicate_songs_sheet.dart';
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
    final versionLabel = updateState.currentVersion?.versionName ?? '1.6.0';

    final updateCardSubtitle = switch (updateState.status) {
      UpdateStatus.idle => strings.checkForUpdates,
      _ => _formatUpdateStatusSubtitle(updateState, strings),
    };
    final isVi = strings.language == AppLanguage.vi;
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
        ? (isVi
            ? '${jamSummary.code} · ${jamSummary.count} người nghe'
            : '${jamSummary.code} · ${jamSummary.count} listeners')
        : (isVi ? 'Nghe nhạc cùng bạn bè' : 'Jam session with friends');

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
        title: 'Scrobbling',
        subtitle: 'Last.fm & ListenBrainz',
        onTap: () => _openScrobblingPage(context),
      ),
      _BentoItem(
        icon: Icons.group_rounded,
        title: isVi ? 'Nghe cùng nhau' : 'Listen Together',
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
      _BentoItem(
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
      ),
    ];

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
          children: [
            _SettingsHeader(
              title: strings.settingsTitle,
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
                  ? (ytmAccount.accountName ?? 'YouTube Music')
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
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 148,
                      child: _BentoCard(item: bentoItems[i]),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: i + 1 < bentoItems.length
                        ? SizedBox(
                            height: 148,
                            child: _BentoCard(item: bentoItems[i + 1]),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
              if (i + 2 < bentoItems.length) const SizedBox(height: 12),
            ],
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
    required String title,
    required List<Widget> Function(BuildContext, WidgetRef, AppStrings) builder,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsSubPage(title: title, builder: builder),
      ),
    );
  }

  void _openScrobblingPage(BuildContext context) {
    _pushSubPage(
      context,
      title: 'Scrobbling',
      builder: (ctx, ref, strings) => const [_ScrobblingSettings()],
    );
  }

  void _openAccountPage(BuildContext context) {
    _pushSubPage(
      context,
      title: 'YouTube Music',
      builder: (ctx, ref, strings) {
        final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;
        final theme = Theme.of(ctx);
        if (ytmAccount != null && ytmAccount.isValid) {
          final channels =
              ref.watch(ytmAccountChannelsProvider).asData?.value ??
                  const <YtmAccountChannel>[];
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
                  ytmAccount.accountName ?? 'YouTube Music',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(ytmAccount.accountHandle ?? strings.ytmSignedInAs),
              ),
            ),
            const SizedBox(height: 12),
            if (channels.length > 1)
              ListTile(
                leading: const Icon(Icons.switch_account_rounded),
                title: const Text('Switch Channel'),
                subtitle: Text(
                  ytmAccount.accountHandle ??
                      ytmAccount.accountName ??
                      '${channels.length} channels available',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _showChannelPickerSheet(ctx, ref, channels),
              ),
            ListTile(
              leading: const Icon(Icons.library_music_outlined),
              title: Text(strings.tabYtmLibrary),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(ctx);
                context.go(AppRoutes.explore);
              },
            ),
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('Refresh Profile'),
              onTap: () => ref.read(ytmAccountProvider.notifier).refreshProfile(),
            ),
            const Divider(),
            SwitchListTile(
              secondary: const Icon(Icons.history_rounded),
              title: const Text('Sync listening history to YouTube Music'),
              subtitle: const Text(
                'Report playback history and watchtime to your YouTube Music account',
              ),
              value: syncHistory,
              onChanged: (value) =>
                  ref.read(ytmSyncHistoryProvider.notifier).setEnabled(value),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.devices_rounded),
              title: const Text('Pick up queue from other devices'),
              subtitle: const Text(
                'Offer to resume a recent YouTube Music queue from another device',
              ),
              value: serverQueueHandoff,
              onChanged: (value) => ref
                  .read(ytmServerQueueHandoffProvider.notifier)
                  .setEnabled(value),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.album_rounded),
              title: const Text('Prefer studio audio over music videos'),
              subtitle: const Text(
                'Swap music-video tracks in playlists for the studio version when available',
              ),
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
                    const SnackBar(content: Text('Signed out of YouTube Music')),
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
                      onPressed: () async {
                        try {
                          final session = await ref
                              .read(ytmAccountProvider.notifier)
                              .signInWithWebView();
                          if (session != null && ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Signed in as ${session.accountName ?? "YouTube Music"}',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          if (ctx.mounted) {
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('$e')),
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
                      onPressed: () => _showCookieSignInDialog(ctx, ref, strings),
                      icon: const Icon(Icons.cookie_outlined),
                      label: Text(strings.ytmSignInWithCookie),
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
    List<YtmAccountChannel> channels,
  ) async {
    int? switchingIndex;
    await showModalBottomSheet<void>(
      context: ctx,
      isScrollControlled: true,
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final maxHeight = MediaQuery.sizeOf(sheetCtx).height * 0.7;
        return StatefulBuilder(
          builder: (sheetCtx, setSheetState) {
            return SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                      child: Text(
                        'Switch Channel',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const Divider(height: 1),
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
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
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
                                await ref
                                    .read(ytmAccountProvider.notifier)
                                    .switchChannel(channel);
                                if (sheetCtx.mounted) {
                                  Navigator.of(sheetCtx).pop();
                                }
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Switched to ${channel.name}',
                                      ),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (sheetCtx.mounted) {
                                  setSheetState(() => switchingIndex = null);
                                }
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        'Failed to switch channel: $e',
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
            children: [
              TextField(
                controller: cookieController,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Cookie (music.youtube.com)',
                  hintText: 'SAPISID=...; ...',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: authUserController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'AuthUser index (optional)',
                  hintText: '0',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(false),
              child: const Text('Cancel'),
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
              'Signed in as ${session.accountName ?? "YouTube Music"}',
            ),
          ),
        );
      }
    } catch (e) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(
          SnackBar(content: Text('$e')),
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
      title: 'Playback',
      builder: (ctx, ref, strings) {
        final playbackSettings =
            ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
        final advancedPlayback = ref.watch(advancedPlaybackSettingsProvider);
        final sleepTimerRemaining = ref.watch(sleepTimerRemainingProvider).value;
        final isVi = strings.language == AppLanguage.vi;

        return [
          SwitchListTile(
            title: Text(strings.resumePlayback),
            subtitle: const Text('Remember and continue from last played position'),
            value: playbackSettings.resumePlayback,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleResumePlayback(),
          ),
          SwitchListTile(
            title: const Text('Auto Play'),
            subtitle: const Text('Start playback automatically when tracks are selected'),
            value: playbackSettings.autoPlay,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleAutoPlay(),
          ),
          SwitchListTile(
            title: const Text('Remember Queue'),
            subtitle: const Text('Keep playback queue saved across app restarts'),
            value: playbackSettings.rememberQueue,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleRememberQueue(),
          ),
          SwitchListTile(
            title: const Text('Default Shuffle'),
            subtitle: const Text('Start queues in shuffle mode by default'),
            value: playbackSettings.defaultShuffle,
            onChanged: (_) =>
                ref.read(playbackSettingsProvider.notifier).toggleDefaultShuffle(),
          ),
          ListTile(
            title: const Text('Default Repeat Mode'),
            subtitle: Text(_getRepeatModeName(playbackSettings.defaultRepeat)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () =>
                _showRepeatModeDialog(ctx, ref, playbackSettings.defaultRepeat),
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Gapless Playback'),
            subtitle: const Text('Eliminate silent gaps between songs'),
            value: advancedPlayback.gaplessPlayback,
            onChanged: (_) => ref
                .read(advancedPlaybackSettingsProvider.notifier)
                .toggleGaplessPlayback(),
          ),
          SwitchListTile(
            title: const Text('Volume Normalization (ReplayGain)'),
            subtitle: const Text('Balance audio levels across different tracks'),
            value: advancedPlayback.volumeNormalization,
            onChanged: (_) => ref
                .read(advancedPlaybackSettingsProvider.notifier)
                .toggleVolumeNormalization(),
          ),
          ListTile(
            title: const Text('ReplayGain Mode'),
            subtitle: Text(_getReplayGainModeName(advancedPlayback.replayGainMode)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showReplayGainModeDialog(
              ctx,
              ref,
              advancedPlayback.replayGainMode,
            ),
          ),
          ListTile(
            title: const Text('Crossfade Duration'),
            subtitle: Text(
              advancedPlayback.crossfadeSeconds == 0
                  ? 'Disabled'
                  : '${advancedPlayback.crossfadeSeconds} seconds',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showCrossfadeDialog(
              ctx,
              ref,
              advancedPlayback.crossfadeSeconds,
            ),
          ),
          SwitchListTile(
            title: const Text('Smart Queue (Auto-Radio)'),
            subtitle: const Text(
              'Automatically append related tracks when the queue ends',
            ),
            value: advancedPlayback.smartQueueEnabled,
            onChanged: (_) => ref
                .read(advancedPlaybackSettingsProvider.notifier)
                .toggleSmartQueue(),
          ),
          ListTile(
            title: const Text('Default Playback Speed'),
            subtitle: Text('${advancedPlayback.playbackSpeed}x'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showPlaybackSpeedDialog(
              ctx,
              ref,
              advancedPlayback.playbackSpeed,
            ),
          ),
          ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Text(
              isVi
                  ? 'Âm thanh & YouTube nâng cao'
                  : 'Audio & YouTube Enhancements',
            ),
            subtitle: Text(
              [
                if (advancedPlayback.preferNonDrcAudio) 'Non-DRC',
                if (advancedPlayback.skipSilence)
                  (isVi ? 'Bỏ lặng' : 'Skip Silence'),
                if (advancedPlayback.sponsorBlockEnabled) 'SponsorBlock',
              ].isEmpty
                  ? (isVi ? 'Tắt' : 'Off')
                  : [
                      if (advancedPlayback.preferNonDrcAudio) 'Non-DRC',
                      if (advancedPlayback.skipSilence)
                        (isVi ? 'Bỏ lặng' : 'Skip Silence'),
                      if (advancedPlayback.sponsorBlockEnabled) 'SponsorBlock',
                    ].join(' · '),
            ),
            children: [
              SwitchListTile(
                title: Text(isVi ? 'Bỏ qua khoảng lặng' : 'Skip Silence'),
                subtitle: Text(
                  isVi
                      ? 'Tự động bỏ qua các đoạn im lặng khi phát nhạc'
                      : 'Automatically skip silent pauses during playback',
                ),
                value: advancedPlayback.skipSilence,
                onChanged: (_) => ref
                    .read(advancedPlaybackSettingsProvider.notifier)
                    .toggleSkipSilence(),
              ),
              SwitchListTile(
                title: Text(
                  isVi
                      ? 'Âm thanh gốc (Tắt DRC)'
                      : 'Original Dynamic Range (Disable DRC)',
                ),
                subtitle: Text(
                  isVi
                      ? 'Ưu tiên luồng âm thanh YouTube không nén dải động (DRC)'
                      : 'Prefer uncompressed non-DRC YouTube audio streams',
                ),
                value: advancedPlayback.preferNonDrcAudio,
                onChanged: (_) => ref
                    .read(advancedPlaybackSettingsProvider.notifier)
                    .togglePreferNonDrcAudio(),
              ),
              SwitchListTile(
                title: Text(
                  isVi
                      ? 'SponsorBlock (Bỏ qua đoạn ngoài nhạc)'
                      : 'SponsorBlock (Skip Non-Music)',
                ),
                subtitle: Text(
                  isVi
                      ? 'Tự động bỏ qua đoạn nói chuyện, intro/outro trên YouTube'
                      : 'Auto-skip non-music intros, outros & sponsors on YouTube',
                ),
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
                  ? 'Stop after current song'
                  : sleepTimerRemaining != null
                      ? 'Stopping in ${_formatDuration(sleepTimerRemaining)}'
                      : 'Off',
            ),
            trailing: SleepTimerService.instance.isActive
                ? TextButton(
                    onPressed: () {
                      SleepTimerService.instance.cancel();
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('Sleep timer canceled')),
                      );
                    },
                    child: const Text('Cancel'),
                  )
                : const Icon(Icons.chevron_right_rounded),
            onTap: () => _showSleepTimerSheet(ctx, ref),
          ),
          SwitchListTile(
            title: const Text('Media Notification'),
            subtitle: const Text('Show playback controls in system notification area'),
            value: playbackSettings.enableNotification,
            onChanged: (_) => ref
                .read(playbackSettingsProvider.notifier)
                .toggleEnableNotification(),
          ),
        ];
      },
    );
  }

  void _openGlassPage(BuildContext context) {
    _pushSubPage(
      context,
      title: 'Glass & Appearance',
      builder: (ctx, ref, strings) {
        final theme = Theme.of(ctx);
        final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
        final appearance = ref.watch(appearanceSettingsProvider).value ??
            const AppearanceSettings();
        final isVi = strings.language == AppLanguage.vi;

        return [
          ListTile(
            title: Text(strings.themeMode),
            subtitle: Text(_getThemeModeName(themeMode)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showThemeModeDialog(ctx, ref, themeMode),
          ),
          SwitchListTile(
            title: Text(strings.pureBlackOled),
            subtitle: Text(strings.pureBlackOledDesc),
            value: appearance.usePureBlack,
            onChanged: (_) =>
                ref.read(appearanceSettingsProvider.notifier).togglePureBlack(),
          ),
          SwitchListTile(
            title: Text(strings.liquidGlassUi),
            subtitle: Text(strings.liquidGlassUiDesc),
            value: appearance.useGlassEffect,
            onChanged: (_) =>
                ref.read(appearanceSettingsProvider.notifier).toggleGlassEffect(),
          ),
          if (appearance.useGlassEffect) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(strings.glassBlur),
                  Text('${appearance.glassBlur.round()} px'),
                ],
              ),
            ),
            Slider(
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
                  Text(strings.glassOpacity),
                  Text('${(appearance.glassOpacity * 100).round()}%'),
                ],
              ),
            ),
            Slider(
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
              isVi ? 'Chuyển động & Lời bài hát' : 'Motion & Lyrics',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          SwitchListTile(
            key: const ValueKey('settings_lyrics_animation_switch'),
            title: Text(isVi ? 'Hiệu ứng lời bài hát' : 'Lyrics Animation'),
            subtitle: Text(
              isVi
                  ? 'Chuyển động từng từ và dòng mượt mà theo nhạc'
                  : 'Smooth word and line motion synced with playback',
            ),
            value: appearance.enableLyricsAnimation,
            onChanged: (_) => ref
                .read(appearanceSettingsProvider.notifier)
                .toggleEnableLyricsAnimation(),
          ),
          SwitchListTile(
            key: const ValueKey('settings_reduce_motion_switch'),
            title: Text(isVi ? 'Giảm chuyển động' : 'Reduce Motion'),
            subtitle: Text(
              isVi
                  ? 'Giảm hiệu ứng đàn hồi, làm mờ và chuyển động lời bài hát'
                  : 'Minimize spring physics, blur, and lyrics motion effects',
            ),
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
                Text(isVi ? 'Độ phát sáng' : 'Glow Intensity'),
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
                Text(isVi ? 'Tốc độ hiệu ứng lời' : 'Lyrics Animation Speed'),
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
                Text(isVi ? 'Độ mờ nền' : 'Background Blur Intensity'),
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
            title: Text(
              isVi ? 'Ảnh bìa chuyển động' : 'Animated Artwork Canvas',
            ),
            subtitle: Text(
              isVi
                  ? 'Hiệu ứng nền ambient và chuyển động nhẹ khi đang phát'
                  : 'Subtle ambient backdrop and breathing cover motion while playing',
            ),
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
      title: 'Downloads & Storage',
      builder: (ctx, ref, strings) {
        final theme = Theme.of(ctx);
        final storageStatsAsync = ref.watch(storageStatsProvider);

        return [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: storageStatsAsync.when(
              loading: () => const Center(child: LinearProgressIndicator()),
              error: (e, _) => Text('Error loading storage info: $e'),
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
                        _buildStatItem(ctx, 'Songs', '${stats.songCount}'),
                        _buildStatItem(ctx, 'Albums', '${stats.albumCount}'),
                        _buildStatItem(ctx, 'Artists', '${stats.artistCount}'),
                        _buildStatItem(ctx, 'Playlists', '${stats.playlistCount}'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Divider(),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Audio Files Storage:'),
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
            title: const Text('Scan / Rescan Music'),
            subtitle: const Text('Discover new or modified audio files on device'),
            onTap: () => _rescanMusic(ctx, ref),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Music Folders'),
            subtitle: const Text('View device directories containing your audio tracks'),
            onTap: () => _showMusicFoldersSheet(ctx, ref),
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_rounded),
            title: const Text('Remove Missing Songs'),
            subtitle: const Text('Prune library tracks that no longer exist on disk'),
            onTap: () => _removeMissingSongs(ctx, ref),
          ),
          ListTile(
            leading: const Icon(Icons.copy_all_rounded),
            title: const Text('Deduplicate Songs'),
            subtitle: const Text('Find and remove duplicate track entries'),
            onTap: () => _deduplicateSongs(ctx, ref),
          ),
          ListTile(
            leading: const Icon(Icons.image_not_supported_outlined),
            title: const Text('Clear Artwork Cache'),
            subtitle: const Text('Delete temporary cached artwork files'),
            onTap: () => _clearArtworkCache(ctx, ref),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.backup_rounded),
            title: const Text('Export Library Backup'),
            subtitle: const Text('Save playlists, favorites & EQ presets to JSON'),
            onTap: () => _exportBackup(ctx, ref),
          ),
          ListTile(
            leading: const Icon(Icons.restore_rounded),
            title: const Text('Restore from Backup'),
            subtitle: const Text('Import playlists & favorites from a JSON backup'),
            onTap: () => _importBackup(ctx, ref),
          ),
          const Divider(),
          Builder(
            builder: (smartCtx) {
              final isVi = strings.language == AppLanguage.vi;
              final smartConfig = ref.watch(smartDownloadConfigProvider);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    key: const ValueKey('settings_smart_downloads_switch'),
                    secondary: const Icon(Icons.downloading_rounded),
                    title: Text(
                      isVi ? 'Tự động tải thông minh' : 'Smart Auto-Downloads',
                    ),
                    subtitle: Text(
                      isVi
                          ? 'Lưu cache các bài YouTube nghe nhiều trong hạn mức'
                          : 'Cache your top YouTube tracks within quota',
                    ),
                    value: smartConfig.enabled,
                    onChanged: (_) => ref
                        .read(smartDownloadConfigProvider.notifier)
                        .toggleEnabled(),
                  ),
                  ListTile(
                    leading: const Icon(Icons.library_music_outlined),
                    title: Text(
                      isVi ? 'Giới hạn số bài thông minh' : 'Smart Cache Limit',
                    ),
                    subtitle: Text(
                      isVi
                          ? '${smartConfig.maxTracks} bài · ${smartConfig.maxQuotaMb} MB'
                          : '${smartConfig.maxTracks} tracks · ${smartConfig.maxQuotaMb} MB',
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
                    title: Text(
                      isVi
                          ? 'Đồng bộ tải thông minh ngay'
                          : 'Sync Smart Downloads Now',
                    ),
                    onTap: () async {
                      final result = await ref
                          .read(smartDownloadServiceProvider)
                          .syncNow(config: smartConfig);
                      if (!smartCtx.mounted) return;
                      ScaffoldMessenger.of(smartCtx).showSnackBar(
                        SnackBar(
                          content: Text(
                            isVi
                                ? 'Đã tải ${result.downloadedCount} · Đã dọn ${result.evictedCount}'
                                : 'Downloaded ${result.downloadedCount} · Cleaned ${result.evictedCount}',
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
      title: 'App',
      builder: (ctx, ref, strings) {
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
            title: const Text('Listening Statistics'),
            subtitle: const Text('Total listening time, most played songs & artists'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.statistics),
          ),
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Listening History'),
            subtitle: const Text('View timeline by Today, This Week or All Time'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.history),
          ),
          _CrashReportsTile(isVi: strings.language == AppLanguage.vi),
          _DiagnosticLogsTile(isVi: strings.language == AppLanguage.vi),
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
                            color: audioGranted ? Colors.green : Colors.orange,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text('Storage / Audio: ${audioGranted ? "Granted" : "Denied"}'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            notificationGranted
                                ? Icons.check_circle_rounded
                                : Icons.info_outline_rounded,
                            color: notificationGranted ? Colors.green : Colors.grey,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text('Notifications: ${notificationGranted ? "Granted" : "Optional"}'),
                        ],
                      ),
                      if (!audioGranted) ...[
                        const SizedBox(height: 10),
                        FilledButton.tonal(
                          onPressed: () => openAppSettings(),
                          child: const Text('Open Android Settings'),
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
      title: 'About',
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
                              '1.6.0 (Build 10)',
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
          const ListTile(
            title: Text('Supported Formats'),
            subtitle: Text('MP3, FLAC, WAV, AAC, M4A, OGG, OPUS, WEBM'),
          ),
          ListTile(
            title: const Text('Open Source Licenses'),
            subtitle: const Text('Third-party software & license notices'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showLicensePage(
              context: ctx,
              applicationName: strings.appTitle,
              applicationVersion:
                  updateState.currentVersion?.displayVersion ?? '1.6.0+10',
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

  String _getThemeModeName(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.dark:
        return 'Dark';
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.system:
        return 'System Default';
    }
  }

  String _getRepeatModeName(String mode) {
    switch (mode) {
      case 'all':
        return 'Repeat All';
      case 'one':
        return 'Repeat One';
      case 'off':
      default:
        return 'Off';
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

  void _showThemeModeDialog(BuildContext context, WidgetRef ref, ThemeMode current) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Theme Mode'),
          content: RadioGroup<ThemeMode>(
            groupValue: current,
            onChanged: (val) {
              if (val != null) {
                ref.read(themeModeProvider.notifier).setThemeMode(val);
                Navigator.pop(context);
              }
            },
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ThemeMode>(
                  title: Text('System Default'),
                  value: ThemeMode.system,
                ),
                RadioListTile<ThemeMode>(
                  title: Text('Light'),
                  value: ThemeMode.light,
                ),
                RadioListTile<ThemeMode>(
                  title: Text('Dark'),
                  value: ThemeMode.dark,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showRepeatModeDialog(BuildContext context, WidgetRef ref, String current) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Default Repeat Mode'),
          content: RadioGroup<String>(
            groupValue: current,
            onChanged: (val) {
              if (val != null) {
                ref.read(playbackSettingsProvider.notifier).setDefaultRepeat(val);
                Navigator.pop(context);
              }
            },
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<String>(
                  title: Text('Off'),
                  value: 'off',
                ),
                RadioListTile<String>(
                  title: Text('Repeat All'),
                  value: 'all',
                ),
                RadioListTile<String>(
                  title: Text('Repeat One'),
                  value: 'one',
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _getReplayGainModeName(ReplayGainMode mode) {
    switch (mode) {
      case ReplayGainMode.off:
        return 'Off';
      case ReplayGainMode.track:
        return 'Track Gain';
      case ReplayGainMode.album:
        return 'Album Gain';
    }
  }

  void _showReplayGainModeDialog(
    BuildContext context,
    WidgetRef ref,
    ReplayGainMode currentMode,
  ) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('ReplayGain Mode'),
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
            child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RadioListTile<ReplayGainMode>(
                  title: Text('Off'),
                  value: ReplayGainMode.off,
                ),
                RadioListTile<ReplayGainMode>(
                  title: Text('Track Gain'),
                  value: ReplayGainMode.track,
                ),
                RadioListTile<ReplayGainMode>(
                  title: Text('Album Gain'),
                  value: ReplayGainMode.album,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showCrossfadeDialog(BuildContext context, WidgetRef ref, int currentSeconds) {
    final options = [0, 2, 4, 6, 8, 10, 12];
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Crossfade Duration'),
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
                  title: Text(sec == 0 ? 'Disabled' : '$sec seconds'),
                  value: sec,
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showPlaybackSpeedDialog(BuildContext context, WidgetRef ref, double currentSpeed) {
    final speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Default Playback Speed'),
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
                  title: Text('${spd}x${spd == 1.0 ? ' (Normal)' : ''}'),
                  value: spd,
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }

  void _showSleepTimerSheet(BuildContext context, WidgetRef ref) {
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
                'Set Sleep Timer',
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
                    label: Text('$mins min'),
                    onPressed: () {
                      SleepTimerService.instance.setTimer(Duration(minutes: mins));
                      Navigator.pop(context);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Sleep timer set for $mins minutes')),
                      );
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: const Icon(Icons.music_off_rounded),
                title: const Text('Stop after current song'),
                onTap: () {
                  SleepTimerService.instance.setStopAfterCurrentSong();
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Playback will stop after current song finishes')),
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
                      decoration: const InputDecoration(
                        labelText: 'Custom minutes',
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final val = int.tryParse(customMinutesController.text.trim());
                      if (val != null && val > 0) {
                        SleepTimerService.instance.setTimer(Duration(minutes: val));
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Sleep timer set for $val minutes')),
                        );
                      }
                    },
                    child: const Text('Set'),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _rescanMusic(BuildContext context, WidgetRef ref) async {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Scanning music files on device...')),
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
          const SnackBar(content: Text('Music library scan complete')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Scan error: $e')),
        );
      }
    }
  }

  void _showMusicFoldersSheet(BuildContext context, WidgetRef ref) {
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
                        'Music Folders',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                      ),
                    ),
                    Expanded(
                      child: foldersAsync.when(
                        loading: () => const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(child: Text('Error loading folders: $e')),
                        data: (folders) {
                          if (folders.isEmpty) {
                            return const Center(child: Text('No music folders scanned yet.'));
                          }
                          return ListView.builder(
                            controller: scrollController,
                            itemCount: folders.length,
                            itemBuilder: (context, index) {
                              final folder = folders[index];
                              return ListTile(
                                leading: const Icon(Icons.folder_rounded),
                                title: Text(folder.name),
                                subtitle: Text('${folder.path}\n${folder.songCount} songs'),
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

  Future<void> _removeMissingSongs(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove Missing Songs'),
        content: const Text(
          'This will check all songs in the database and remove any songs whose audio files have been deleted from your device storage.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clean up'),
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
        final String message;
        if (report.abortedReason == 'permission_denied') {
          message =
              'Storage permission is required before removing missing tracks';
        } else if (report.abortedReason == 'storage_inaccessible') {
          message =
              'Cleanup paused: storage appears inaccessible (no tracks removed)';
        } else if (report.skippedReferencedCount > 0) {
          message =
              'Pruned $count missing track${count == 1 ? '' : 's'} '
              '(${report.skippedReferencedCount} in playlists/history preserved)';
        } else {
          message =
              'Pruned $count missing track${count == 1 ? '' : 's'} from library';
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

  Future<void> _clearArtworkCache(BuildContext context, WidgetRef ref) async {
    final repo = ref.read(settingsRepositoryProvider);
    await repo.clearArtworkCache();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Temporary artwork cache cleared')),
      );
    }
  }

  Future<void> _exportBackup(BuildContext context, WidgetRef ref) async {
    try {
      final service = BackupService(ref.read(appDatabaseProvider));
      await service.exportAndShareBackup();
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup failed: $e')),
        );
      }
    }
  }

  Future<void> _importBackup(BuildContext context, WidgetRef ref) async {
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
              'Restored ${result.playlistsRestored} playlists and ${result.favoritesRestored} favorites',
            ),
          ),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Restore failed: $e')),
        );
      }
    }
  }

  String _formatUpdateStatusSubtitle(UpdateState state, AppStrings strings) {
    final current = state.currentVersion?.displayVersion ?? '1.6.0 (Build 10)';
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
      UpdateStatus.updateCancelled => 'Update paused/cancelled ($current)',
      UpdateStatus.error =>
        state.errorMessage ?? 'Unable to check for updates',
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
                return 'Must be a valid direct HTTPS URL';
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
            child: const Text('Reset Default'),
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
            child: const Text('Save'),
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
  });

  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Row(
      children: [
        InkWell(
          onTap: () {
            HapticFeedback.lightImpact();
            onBack();
          },
          borderRadius: BorderRadius.circular(24),
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isDark
                  ? const Color(0xFF1A1A22)
                  : theme.colorScheme.surfaceContainerHighest,
              border: Border.all(
                color: theme.colorScheme.outlineVariant.withValues(alpha: 0.25),
              ),
            ),
            child: Icon(
              Icons.arrow_back_rounded,
              color: theme.colorScheme.onSurface,
              size: 20,
            ),
          ),
        ),
        const SizedBox(width: 14),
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
    final isDark = theme.brightness == Brightness.dark;

    return Material(
      color: isDark ? const Color(0xFF16161B) : theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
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
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark
            ? const Color(0xFF23232B)
            : theme.colorScheme.surfaceContainerHighest,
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
      color: isDark ? const Color(0xFF16161B) : theme.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
        side: BorderSide(
          color: isDark
              ? Colors.white.withValues(alpha: 0.06)
              : theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: item.onTap,
        onLongPress: item.onLongPress,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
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
              const Spacer(),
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
        ),
      ),
    );
  }
}

class _SettingsSubPage extends ConsumerWidget {
  const _SettingsSubPage({
    required this.title,
    required this.builder,
  });

  final String title;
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
                title: title,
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

  Future<void> _saveLastFm() async {
    final service = ref.read(scrobbleServiceProvider);
    final apiKey = _apiKey.text.trim();
    final apiSecret = _apiSecret.text.trim();
    final sessionKey = _sessionKey.text.trim();
    if (apiKey.isEmpty || apiSecret.isEmpty || sessionKey.isEmpty) {
      _toast('API key, API secret and session key are required');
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
      _toast('Last.fm credentials saved securely');
    } catch (_) {
      _toast('Could not save Last.fm credentials');
    }
  }

  Future<void> _clearLastFm() async {
    try {
      await ref.read(scrobbleServiceProvider).clearLastFmCredentials();
      await ref.read(lastFmUsernameProvider.notifier).setUsername(null);
      await ref.read(lastFmEnabledProvider.notifier).setEnabled(false);
      _username.clear();
      await _refresh();
      _toast('Last.fm credentials cleared');
    } catch (_) {
      _toast('Could not clear Last.fm credentials');
    }
  }

  Future<void> _saveListenBrainz() async {
    final token = _lbToken.text.trim();
    if (token.isEmpty) {
      _toast('ListenBrainz token is required');
      return;
    }
    try {
      await ref.read(scrobbleServiceProvider).saveListenBrainzToken(token);
      _lbToken.clear();
      await _refresh();
      _toast('ListenBrainz token saved securely');
    } catch (_) {
      _toast('Could not save ListenBrainz token');
    }
  }

  Future<void> _clearListenBrainz() async {
    try {
      await ref.read(scrobbleServiceProvider).clearListenBrainzToken();
      await ref.read(listenBrainzEnabledProvider.notifier).setEnabled(false);
      await _refresh();
      _toast('ListenBrainz token cleared');
    } catch (_) {
      _toast('Could not clear ListenBrainz token');
    }
  }

  Future<void> _flush() async {
    if (_flushing) return;
    setState(() => _flushing = true);
    final sent = await ref.read(scrobbleServiceProvider).flushOfflineQueue();
    await _refresh();
    if (!mounted) return;
    setState(() => _flushing = false);
    _toast('Submitted $sent pending scrobble${sent == 1 ? '' : 's'}');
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
          title: const Text('Enable Last.fm scrobbling'),
          subtitle: Text(
            _hasLastFm ? 'Credentials stored securely' : 'No credentials saved',
          ),
          value: lastFmEnabled,
          onChanged: (v) =>
              ref.read(lastFmEnabledProvider.notifier).setEnabled(v),
        ),
        _secretField(_apiKey, 'API key'),
        _secretField(_apiSecret, 'API secret'),
        _secretField(_sessionKey, 'Session key'),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: TextField(
            controller: _username,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Username (optional)',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: _saveLastFm,
                child: const Text('Save Last.fm'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: _hasLastFm ? _clearLastFm : null,
                child: const Text('Clear'),
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        Text('ListenBrainz', style: theme.textTheme.titleMedium),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable ListenBrainz scrobbling'),
          subtitle: Text(
            _hasListenBrainz ? 'Token stored securely' : 'No token saved',
          ),
          value: lbEnabled,
          onChanged: (v) =>
              ref.read(listenBrainzEnabledProvider.notifier).setEnabled(v),
        ),
        _secretField(_lbToken, 'User token'),
        Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: _saveListenBrainz,
                child: const Text('Save token'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: _hasListenBrainz ? _clearListenBrainz : null,
                child: const Text('Clear'),
              ),
            ),
          ],
        ),
        const Divider(height: 32),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.queue_music_rounded),
          title: const Text('Pending offline scrobbles'),
          trailing: Text('$_pending', style: theme.textTheme.titleMedium),
        ),
        OutlinedButton.icon(
          onPressed: _flushing ? null : _flush,
          icon: const Icon(Icons.sync_rounded),
          label: const Text('Flush Offline Queue'),
        ),
        const Divider(height: 32),
        Builder(
          builder: (discordCtx) {
            final isVi = ref.watch(appStringsProvider).language == AppLanguage.vi;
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
                  title: Text(
                    isVi ? 'Bật Discord Rich Presence' : 'Enable Discord Rich Presence',
                  ),
                  subtitle: Text(
                    _hasDiscordToken
                        ? (isVi
                            ? 'Token đã lưu bảo mật'
                            : 'Token stored securely')
                        : (isVi ? 'Chưa cấu hình' : 'Not configured'),
                  ),
                  value: discordEnabled,
                  onChanged: (v) =>
                      ref.read(discordRpcEnabledProvider.notifier).setEnabled(v),
                ),
                _secretField(
                  _discordToken,
                  isVi ? 'Discord user token' : 'Discord user token',
                ),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () async {
                          final value = _discordToken.text.trim();
                          if (value.isEmpty) {
                            _toast(
                              isVi
                                  ? 'Vui lòng nhập token'
                                  : 'Discord token is required',
                            );
                            return;
                          }
                          await ref
                              .read(discordRpcServiceProvider)
                              .saveToken(value);
                          _discordToken.clear();
                          await _refresh();
                          _toast(
                            isVi
                                ? 'Đã lưu token Discord bảo mật'
                                : 'Discord token saved securely',
                          );
                        },
                        child: Text(isVi ? 'Lưu token' : 'Save token'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _hasDiscordToken
                            ? () async {
                                await ref
                                    .read(discordRpcServiceProvider)
                                    .clearToken();
                                await _refresh();
                                _toast(
                                  isVi
                                      ? 'Đã xóa token Discord'
                                      : 'Discord token cleared',
                                );
                              }
                            : null,
                        child: Text(isVi ? 'Xóa' : 'Clear'),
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
  const _CrashReportsTile({required this.isVi});

  final bool isVi;

  @override
  Widget build(BuildContext context) {
    return _LogFileInspectorTile(
      tileKey: const ValueKey('settings_crash_reports_tile'),
      icon: Icons.bug_report_outlined,
      title: isVi ? 'Nhật ký lỗi (Crash Log)' : 'Crash Reports',
      emptyText: isVi
          ? 'Chưa có nhật ký lỗi nào được ghi nhận.'
          : 'No crash logs recorded.',
      clearedText: isVi ? 'Đã xóa nhật ký lỗi' : 'Crash logs cleared',
      shareSubject: 'Pawse Crash Reports',
      isVi: isVi,
      readLogs: () => CrashReporter.instance.readCrashLogs(),
      getSizeBytes: () => CrashReporter.instance.getCrashLogSizeBytes(),
      getLogFile: () => CrashReporter.instance.getCrashLogFile(),
      clearLogs: () => CrashReporter.instance.clearCrashLogs(),
      countEntries: CrashReporter.countEntries,
    );
  }
}

class _DiagnosticLogsTile extends StatelessWidget {
  const _DiagnosticLogsTile({required this.isVi});

  final bool isVi;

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
      title: isVi ? 'Nhật ký hệ thống (Diagnostic Log)' : 'Diagnostic Logs',
      emptyText: isVi
          ? 'Chưa có nhật ký hệ thống nào được ghi nhận.'
          : 'No diagnostic logs recorded.',
      clearedText: isVi ? 'Đã xóa nhật ký hệ thống' : 'Diagnostic logs cleared',
      shareSubject: 'Pawse Diagnostic Logs',
      isVi: isVi,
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
    required this.isVi,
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
  final bool isVi;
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
                              SnackBar(content: Text('$e')),
                            );
                          }
                        }
                      }
                    : null,
                icon: const Icon(Icons.share_rounded, size: 18),
                label: Text(widget.isVi ? 'Chia sẻ' : 'Share'),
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
                label: Text(widget.isVi ? 'Xóa' : 'Clear'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(widget.isVi ? 'Đóng' : 'Close'),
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
    final subtitle = !_loaded
        ? (widget.isVi ? 'Đang tải...' : 'Loading...')
        : (widget.isVi
            ? '$_logCount mục • $sizeText'
            : '$_logCount ${_logCount == 1 ? 'log' : 'logs'} • $sizeText');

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
