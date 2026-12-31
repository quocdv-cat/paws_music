import 'dart:io';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/services/diagnostics/app_logger.dart';
import '../../../core/services/diagnostics/crash_reporter.dart';
import '../../../core/utils/user_friendly_error.dart';

class CrashReportsTile extends StatelessWidget {
  const CrashReportsTile({super.key, required this.strings});

  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return LogFileInspectorTile(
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

class DiagnosticLogsTile extends StatelessWidget {
  const DiagnosticLogsTile({super.key, required this.strings});

  final AppStrings strings;

  static int countDiagnosticLines(String logs) {
    final trimmed = logs.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed
        .split('\n')
        .where((line) => line.startsWith('['))
        .length;
  }

  @override
  Widget build(BuildContext context) {
    return LogFileInspectorTile(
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
      countEntries: countDiagnosticLines,
    );
  }
}

class LogFileInspectorTile extends StatefulWidget {
  const LogFileInspectorTile({
    super.key,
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
  State<LogFileInspectorTile> createState() => _LogFileInspectorTileState();
}

class _LogFileInspectorTileState extends State<LogFileInspectorTile> {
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
