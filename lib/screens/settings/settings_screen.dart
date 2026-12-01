// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/services/audio/sleep_timer_service.dart';
import '../../core/services/backup/backup_service.dart';
import '../../core/services/music/music_library_service.dart';
import '../../core/services/update/app_update_service.dart';
import '../../core/services/update/update_models.dart';
import '../../providers/advanced_features_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/discovery_provider.dart';
import '../../providers/library_provider.dart';
import '../../providers/music_library_provider.dart';
import '../../providers/online_music_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/update_provider.dart';
import '../../repositories/settings_repository.dart';
import '../../widgets/update_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final themeMode = ref.watch(themeModeProvider).value ?? ThemeMode.system;
    final language = ref.watch(appLanguageProvider).value ?? AppLanguage.en;
    final strings = ref.watch(appStringsProvider);
    final appearance = ref.watch(appearanceSettingsProvider).value ?? const AppearanceSettings();
    final playbackSettings = ref.watch(playbackSettingsProvider).value ?? const PlaybackSettings();
    final advancedPlayback = ref.watch(advancedPlaybackSettingsProvider);
    final sleepTimerRemaining = ref.watch(sleepTimerRemainingProvider).value;
    final storageStatsAsync = ref.watch(storageStatsProvider);
    final permissionsStatusAsync = ref.watch(permissionsStatusProvider);
    final updateState = ref.watch(updateStateProvider);
    final manifestUrlAsync = ref.watch(updateManifestUrlProvider);
    final ytmAccount = ref.watch(ytmAccountProvider).asData?.value;

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.settingsTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // 1. APPEARANCE SECTION
          _buildSectionHeader(context, strings.appearanceSection, Icons.palette_outlined),
          ListTile(
            title: Text(strings.themeMode),
            subtitle: Text(_getThemeModeName(themeMode)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showThemeModeDialog(context, ref, themeMode),
          ),
          ListTile(
            title: Text(strings.languageLabel),
            subtitle: Text(language == AppLanguage.vi ? 'Tiếng Việt' : 'English'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showLanguageDialog(context, ref, language),
          ),
          SwitchListTile(
            title: Text(strings.pureBlackOled),
            subtitle: Text(strings.pureBlackOledDesc),
            value: appearance.usePureBlack,
            onChanged: (_) => ref.read(appearanceSettingsProvider.notifier).togglePureBlack(),
          ),
          SwitchListTile(
            title: Text(strings.liquidGlassUi),
            subtitle: Text(strings.liquidGlassUiDesc),
            value: appearance.useGlassEffect,
            onChanged: (_) => ref.read(appearanceSettingsProvider.notifier).toggleGlassEffect(),
          ),
          if (appearance.useGlassEffect) ...[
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
              onChanged: (v) => ref.read(appearanceSettingsProvider.notifier).setGlassBlur(v),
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
              onChanged: (v) => ref.read(appearanceSettingsProvider.notifier).setGlassOpacity(v),
            ),
          ],
          const Divider(),

          // 2. PLAYBACK SECTION
          _buildSectionHeader(context, strings.playbackSection, Icons.play_circle_outline_rounded),
          SwitchListTile(
            title: Text(strings.resumePlayback),
            subtitle: const Text('Remember and continue from last played position'),
            value: playbackSettings.resumePlayback,
            onChanged: (_) => ref.read(playbackSettingsProvider.notifier).toggleResumePlayback(),
          ),
          SwitchListTile(
            title: const Text('Auto Play'),
            subtitle: const Text('Start playback automatically when tracks are selected'),
            value: playbackSettings.autoPlay,
            onChanged: (_) => ref.read(playbackSettingsProvider.notifier).toggleAutoPlay(),
          ),
          SwitchListTile(
            title: const Text('Remember Queue'),
            subtitle: const Text('Keep playback queue saved across app restarts'),
            value: playbackSettings.rememberQueue,
            onChanged: (_) => ref.read(playbackSettingsProvider.notifier).toggleRememberQueue(),
          ),
          SwitchListTile(
            title: const Text('Default Shuffle'),
            subtitle: const Text('Start queues in shuffle mode by default'),
            value: playbackSettings.defaultShuffle,
            onChanged: (_) => ref.read(playbackSettingsProvider.notifier).toggleDefaultShuffle(),
          ),
          ListTile(
            title: const Text('Default Repeat Mode'),
            subtitle: Text(_getRepeatModeName(playbackSettings.defaultRepeat)),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showRepeatModeDialog(context, ref, playbackSettings.defaultRepeat),
          ),
          ListTile(
            title: const Text('Equalizer & Audio Effects'),
            subtitle: const Text('Presets, 5-band EQ, Bass Boost, Virtualizer'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.equalizer),
          ),
          const Divider(),

          // YOUTUBE MUSIC ACCOUNT SECTION
          _buildSectionHeader(context, strings.ytmAccountSection, Icons.play_circle_outline_rounded),
          if (ytmAccount != null && ytmAccount.isValid)
            ListTile(
              leading: ytmAccount.avatarUrl != null && ytmAccount.avatarUrl!.isNotEmpty
                  ? CircleAvatar(
                      backgroundImage: NetworkImage(ytmAccount.avatarUrl!),
                      onBackgroundImageError: (_, _) {},
                    )
                  : const CircleAvatar(child: Icon(Icons.person_rounded)),
              title: Text(ytmAccount.accountName ?? 'YouTube Music'),
              subtitle: Text(ytmAccount.accountHandle ?? strings.ytmSignedInAs),
              trailing: TextButton(
                onPressed: () async {
                  await ref.read(ytmAccountProvider.notifier).signOut();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Signed out of YouTube Music')),
                    );
                  }
                },
                child: Text(strings.ytmSignOut),
              ),
              onTap: () => context.go(AppRoutes.explore),
            )
          else
            ListTile(
              leading: Icon(
                Icons.play_circle_fill_rounded,
                color: theme.colorScheme.primary,
              ),
              title: Text(strings.ytmSignIn),
              subtitle: Text(strings.ytmSignInSubtitle),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () async {
                try {
                  final session = await ref
                      .read(ytmAccountProvider.notifier)
                      .signInWithWebView();
                  if (session != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Signed in as ${session.accountName ?? "YouTube Music"}',
                        ),
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('$e')),
                    );
                  }
                }
              },
            ),
          const Divider(),

          // 3. ADVANCED PLAYBACK (OPTIONAL)
          _buildSectionHeader(context, 'Advanced Playback (Optional)', Icons.tune_rounded),
          SwitchListTile(
            title: const Text('Gapless Playback'),
            subtitle: const Text('Eliminate silent gaps between songs'),
            value: advancedPlayback.gaplessPlayback,
            onChanged: (_) => ref.read(advancedPlaybackSettingsProvider.notifier).toggleGaplessPlayback(),
          ),
          SwitchListTile(
            title: const Text('Volume Normalization (ReplayGain)'),
            subtitle: const Text('Balance audio levels across different tracks'),
            value: advancedPlayback.volumeNormalization,
            onChanged: (_) => ref.read(advancedPlaybackSettingsProvider.notifier).toggleVolumeNormalization(),
          ),
          ListTile(
            title: const Text('Crossfade Duration'),
            subtitle: Text(advancedPlayback.crossfadeSeconds == 0 ? 'Disabled' : '${advancedPlayback.crossfadeSeconds} seconds'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showCrossfadeDialog(context, ref, advancedPlayback.crossfadeSeconds),
          ),
          ListTile(
            title: const Text('Default Playback Speed'),
            subtitle: Text('${advancedPlayback.playbackSpeed}x'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => _showPlaybackSpeedDialog(context, ref, advancedPlayback.playbackSpeed),
          ),
          const Divider(),

          // 4. STATISTICS & HISTORY SECTION
          _buildSectionHeader(context, 'Statistics & History', Icons.insights_rounded),
          ListTile(
            leading: const Icon(Icons.analytics_outlined),
            title: const Text('Listening Statistics'),
            subtitle: const Text('Total listening time, most played songs, artists & albums'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.statistics),
          ),
          ListTile(
            leading: const Icon(Icons.history_rounded),
            title: const Text('Listening History'),
            subtitle: const Text('View timeline by Today, This Week, Month or All Time'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push(AppRoutes.history),
          ),
          const Divider(),

          // 3. SLEEP TIMER SECTION
          _buildSectionHeader(context, 'Sleep Timer', Icons.bedtime_outlined),
          ListTile(
            title: const Text('Sleep Timer'),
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
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Sleep timer canceled')),
                      );
                    },
                    child: const Text('Cancel'),
                  )
                : const Icon(Icons.chevron_right_rounded),
            onTap: () => _showSleepTimerSheet(context, ref),
          ),
          const Divider(),

          // 4. LIBRARY MANAGEMENT SECTION
          _buildSectionHeader(context, 'Library', Icons.library_music_outlined),
          ListTile(
            leading: const Icon(Icons.sync_rounded),
            title: const Text('Scan / Rescan Music'),
            subtitle: const Text('Discover new or modified audio files on device'),
            onTap: () => _rescanMusic(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.folder_open_rounded),
            title: const Text('Music Folders'),
            subtitle: const Text('View device directories containing your audio tracks'),
            onTap: () => _showMusicFoldersSheet(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.cleaning_services_rounded),
            title: const Text('Remove Missing Songs'),
            subtitle: const Text('Prune library tracks that no longer exist on disk'),
            onTap: () => _removeMissingSongs(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.copy_all_rounded),
            title: const Text('Deduplicate Songs'),
            subtitle: const Text('Find and remove duplicate track entries'),
            onTap: () => _deduplicateSongs(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.image_not_supported_outlined),
            title: const Text('Clear Artwork Cache'),
            subtitle: const Text('Delete temporary cached artwork files'),
            onTap: () => _clearArtworkCache(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.backup_rounded),
            title: const Text('Export Library Backup'),
            subtitle: const Text('Save playlists, favorites & EQ presets to JSON'),
            onTap: () => _exportBackup(context, ref),
          ),
          ListTile(
            leading: const Icon(Icons.restore_rounded),
            title: const Text('Restore from Backup'),
            subtitle: const Text('Import playlists & favorites from a JSON backup'),
            onTap: () => _importBackup(context, ref),
          ),
          const Divider(),

          // 5. STORAGE INSIGHTS SECTION
          _buildSectionHeader(context, 'Storage', Icons.storage_rounded),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
            child: storageStatsAsync.when(
              loading: () => const Center(child: LinearProgressIndicator()),
              error: (e, _) => Text('Error loading storage info: $e'),
              data: (stats) => Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        _buildStatItem(context, 'Songs', '${stats.songCount}'),
                        _buildStatItem(context, 'Albums', '${stats.albumCount}'),
                        _buildStatItem(context, 'Artists', '${stats.artistCount}'),
                        _buildStatItem(context, 'Playlists', '${stats.playlistCount}'),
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
          const Divider(),

          // 6. NOTIFICATION & PERMISSIONS SECTION
          _buildSectionHeader(context, 'Permissions & Notifications', Icons.notifications_outlined),
          SwitchListTile(
            title: const Text('Media Notification'),
            subtitle: const Text('Show playback controls in system notification area'),
            value: playbackSettings.enableNotification,
            onChanged: (_) => ref.read(playbackSettingsProvider.notifier).toggleEnableNotification(),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
            child: permissionsStatusAsync.when(
              loading: () => const SizedBox.shrink(),
              error: (_, _) => const SizedBox.shrink(),
              data: (perms) {
                final audioGranted = perms['audio'] ?? false;
                final notificationGranted = perms['notification'] ?? false;

                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              audioGranted ? Icons.check_circle_rounded : Icons.warning_rounded,
                              color: audioGranted ? Colors.green : Colors.orange,
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Text('Storage / Audio: ${audioGranted ? "Granted" : "Denied"}'),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              notificationGranted ? Icons.check_circle_rounded : Icons.info_outline_rounded,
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
          ),
          const Divider(),

          // 7. APP UPDATE SECTION
          _buildSectionHeader(context, strings.appUpdateSection, Icons.system_update_rounded),
          ListTile(
            leading: Icon(
              updateState.status == UpdateStatus.updateAvailable
                  ? Icons.new_releases_rounded
                  : Icons.update_rounded,
              color: updateState.status == UpdateStatus.updateAvailable
                  ? theme.colorScheme.primary
                  : null,
            ),
            title: Text(strings.checkForUpdates),
            subtitle: Text(_formatUpdateStatusSubtitle(updateState, strings)),
            trailing: updateState.isBusy
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : FilledButton.tonal(
                    onPressed: () => _handleManualUpdateCheck(context, ref),
                    child: Text(
                      updateState.availableUpdate != null
                          ? strings.updateNow
                          : strings.checkForUpdates,
                    ),
                  ),
            onTap: updateState.isBusy
                ? null
                : () => _handleManualUpdateCheck(context, ref),
          ),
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
              context,
              ref,
              manifestUrlAsync.asData?.value ?? AppUpdateService.defaultManifestUrl,
            ),
          ),
          const Divider(),

          // 8. ABOUT SECTION
          _buildSectionHeader(context, 'About', Icons.info_outline_rounded),
          ListTile(
            title: const Text('App Version'),
            subtitle: Text(updateState.currentVersion?.displayVersion ?? '1.4.2 (Build 7)'),
          ),
          const ListTile(
            title: Text('Supported Formats'),
            subtitle: Text('MP3, FLAC, WAV, AAC, M4A, OGG, OPUS'),
          ),
          ListTile(
            title: const Text('Open Source Licenses'),
            subtitle: const Text('Third-party software & license notices'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => showLicensePage(
              context: context,
              applicationName: 'Pawse',
              applicationVersion: updateState.currentVersion?.displayVersion ?? '1.4.2+7',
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
          const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
          ),
        ],
      ),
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<ThemeMode>(
                title: const Text('System Default'),
                value: ThemeMode.system,
                groupValue: current,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(themeModeProvider.notifier).setThemeMode(val);
                    Navigator.pop(context);
                  }
                },
              ),
              RadioListTile<ThemeMode>(
                title: const Text('Light'),
                value: ThemeMode.light,
                groupValue: current,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(themeModeProvider.notifier).setThemeMode(val);
                    Navigator.pop(context);
                  }
                },
              ),
              RadioListTile<ThemeMode>(
                title: const Text('Dark'),
                value: ThemeMode.dark,
                groupValue: current,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(themeModeProvider.notifier).setThemeMode(val);
                    Navigator.pop(context);
                  }
                },
              ),
            ],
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RadioListTile<String>(
                title: const Text('Off'),
                value: 'off',
                groupValue: current,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(playbackSettingsProvider.notifier).setDefaultRepeat(val);
                    Navigator.pop(context);
                  }
                },
              ),
              RadioListTile<String>(
                title: const Text('Repeat All'),
                value: 'all',
                groupValue: current,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(playbackSettingsProvider.notifier).setDefaultRepeat(val);
                    Navigator.pop(context);
                  }
                },
              ),
              RadioListTile<String>(
                title: const Text('Repeat One'),
                value: 'one',
                groupValue: current,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(playbackSettingsProvider.notifier).setDefaultRepeat(val);
                    Navigator.pop(context);
                  }
                },
              ),
            ],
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: options.map((sec) {
              return RadioListTile<int>(
                title: Text(sec == 0 ? 'Disabled' : '$sec seconds'),
                value: sec,
                groupValue: currentSeconds,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(advancedPlaybackSettingsProvider.notifier).setCrossfadeSeconds(val);
                    Navigator.pop(context);
                  }
                },
              );
            }).toList(),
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
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: speeds.map((spd) {
              return RadioListTile<double>(
                title: Text('${spd}x${spd == 1.0 ? ' (Normal)' : ''}'),
                value: spd,
                groupValue: currentSpeed,
                onChanged: (val) {
                  if (val != null) {
                    ref.read(advancedPlaybackSettingsProvider.notifier).setPlaybackSpeed(val);
                    Navigator.pop(context);
                  }
                },
              );
            }).toList(),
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
      await service.scanDevice();
      ref.invalidate(librarySongsProvider);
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
      final count = await repo.removeMissingSongs();
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(storageStatsProvider);
      ref.invalidate(scannedFoldersProvider);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Pruned $count missing track${count == 1 ? '' : 's'} from library')),
        );
      }
    }
  }

  Future<void> _deduplicateSongs(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deduplicate Songs'),
        content: const Text(
          'This will analyze your library, detect duplicate entries with matching file paths, and remove duplicates while preserving your favorites and play counts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Deduplicate'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final repo = ref.read(settingsRepositoryProvider);
      final count = await repo.deduplicateSongs();
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);
      ref.invalidate(storageStatsProvider);

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Removed $count duplicate track${count == 1 ? '' : 's'} from library')),
        );
      }
    }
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
      ref.invalidate(librarySongsProvider);
      ref.invalidate(equalizerStateProvider);
      ref.invalidate(storageStatsProvider);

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
    final current = state.currentVersion?.displayVersion ?? '1.4.0 (Build 5)';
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
      UpdateStatus.idle => 'Current: $current$checkedSuffix',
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
