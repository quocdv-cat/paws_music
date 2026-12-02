import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/update/update_models.dart';
import '../providers/settings_provider.dart';
import '../providers/update_provider.dart';

Future<void> showAppUpdateDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AppUpdateDialog(),
  );
}

class AppUpdateDialog extends ConsumerWidget {
  const AppUpdateDialog({super.key});

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var idx = 0;
    while (value >= 1024 && idx < units.length - 1) {
      value /= 1024;
      idx++;
    }
    return '${value.toStringAsFixed(1)} ${units[idx]}';
  }

  static String formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '';
    return '${formatBytes(bytesPerSec.round())}/s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(updateStateProvider);
    final notifier = ref.read(updateStateProvider.notifier);
    final strings = ref.watch(appStringsProvider);
    final theme = Theme.of(context);

    final allowDismiss = !state.isMandatory;
    final manifest = state.availableUpdate;

    return PopScope(
      canPop: allowDismiss && state.status != UpdateStatus.verifying,
      child: AlertDialog(
        title: Row(
          children: [
            Icon(Icons.system_update_rounded, color: theme.colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                strings.appTitle,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (state.isMandatory)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  strings.mandatoryUpdateBadge,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onErrorContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
          ],
        ),
        content: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: _buildBody(context, state, strings, manifest),
          ),
        ),
        actions: _buildActions(context, state, notifier, strings),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    UpdateState state,
    AppStrings strings,
    UpdateManifest? manifest,
  ) {
    final theme = Theme.of(context);

    switch (state.status) {
      case UpdateStatus.checking:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(
            children: [
              const CircularProgressIndicator(),
              const SizedBox(width: 16),
              Expanded(child: Text(strings.checkingForUpdates)),
            ],
          ),
        );

      case UpdateStatus.downloading:
      case UpdateStatus.downloadCompleted:
        final percent = (state.progress * 100).round();
        final speedText = formatSpeed(state.bytesPerSecond);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              strings.downloadingUpdate,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: state.progress > 0 ? state.progress : null),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('$percent%'),
                Text(
                  '${formatBytes(state.downloadedBytes)} / ${formatBytes(state.totalBytes)}',
                ),
              ],
            ),
            if (speedText.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                speedText,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ],
        );

      case UpdateStatus.verifying:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(strings.verifyingApk),
          ],
        );

      case UpdateStatus.awaitingPermission:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              strings.permissionRequiredTitle,
              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(strings.permissionRequiredBody),
          ],
        );

      case UpdateStatus.readyToInstall:
      case UpdateStatus.installing:
        return Row(
          children: [
            const Icon(Icons.verified_rounded, color: Colors.green, size: 28),
            const SizedBox(width: 12),
            Expanded(child: Text(strings.readyToInstall)),
          ],
        );

      case UpdateStatus.error:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.error_outline_rounded, color: theme.colorScheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    state.errorMessage ?? 'Update error',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ],
            ),
            if (state.isMandatory) ...[
              const SizedBox(height: 10),
              Text(
                strings.mandatoryUpdateNote,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        );

      case UpdateStatus.updateAvailable:
      case UpdateStatus.updateCancelled:
      case UpdateStatus.idle:
      case UpdateStatus.upToDate:
        if (manifest == null) {
          return Text(strings.upToDate);
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${state.currentVersion?.displayVersion ?? ''}  →  v${manifest.versionName} (Build ${manifest.versionCode})',
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${formatBytes(manifest.fileSize)}${manifest.releaseDate.isNotEmpty ? ' • ${manifest.releaseDate}' : ''}',
              style: theme.textTheme.bodySmall,
            ),
            if (state.isMandatory) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  strings.mandatoryUpdateNote,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ],
            if (manifest.changelog.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Changelog:',
                style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              ...manifest.changelog.map(
                (line) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('• '),
                      Expanded(child: Text(line)),
                    ],
                  ),
                ),
              ),
            ],
          ],
        );
    }
  }

  List<Widget> _buildActions(
    BuildContext context,
    UpdateState state,
    UpdateNotifier notifier,
    AppStrings strings,
  ) {
    switch (state.status) {
      case UpdateStatus.checking:
      case UpdateStatus.verifying:
        return const [];

      case UpdateStatus.downloading:
      case UpdateStatus.downloadCompleted:
        if (state.isMandatory) return const [];
        return [
          TextButton(
            onPressed: () {
              notifier.cancelDownload();
              Navigator.of(context).pop();
            },
            child: Text(strings.cancel),
          ),
        ];

      case UpdateStatus.awaitingPermission:
        return [
          if (!state.isMandatory)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(strings.later),
            ),
          FilledButton(
            onPressed: () => notifier.openUnknownSourcesSettings(),
            child: Text(strings.openSettings),
          ),
        ];

      case UpdateStatus.readyToInstall:
      case UpdateStatus.installing:
        return [
          if (!state.isMandatory)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(strings.later),
            ),
          FilledButton(
            onPressed: () => notifier.installReadyApk(),
            child: Text(strings.installNow),
          ),
        ];

      case UpdateStatus.error:
        return [
          if (!state.isMandatory)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(strings.close),
            ),
          if (state.canRetry)
            FilledButton(
              onPressed: () {
                if (state.availableUpdate != null) {
                  notifier.startDownloadAndInstall();
                } else {
                  notifier.checkForUpdates(isManual: true);
                }
              },
              child: Text(strings.retry),
            ),
        ];

      case UpdateStatus.updateAvailable:
      case UpdateStatus.updateCancelled:
        return [
          if (!state.isMandatory)
            TextButton(
              onPressed: () async {
                await notifier.deferUpdate();
                if (context.mounted) Navigator.of(context).pop();
              },
              child: Text(strings.later),
            ),
          FilledButton(
            onPressed: () => notifier.startDownloadAndInstall(),
            child: Text(
              state.verifiedApkPath != null ? strings.installNow : strings.updateNow,
            ),
          ),
        ];

      case UpdateStatus.idle:
      case UpdateStatus.upToDate:
        return [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(strings.close),
          ),
        ];
    }
  }
}
