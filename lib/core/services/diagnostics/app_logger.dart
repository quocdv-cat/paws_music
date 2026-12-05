import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'crash_reporter.dart';

/// Severity levels for structured [AppLogger] entries.
enum AppLogLevel {
  debug('DEBUG'),
  info('INFO'),
  warn('WARN'),
  error('ERROR');

  const AppLogLevel(this.label);

  final String label;
}

/// Structured application logger with debug-only console output,
/// sensitive-data scrubbing via [CrashReporter.scrubSensitiveData], and
/// size-capped (`256 KB`) rotating file persistence (`app_diagnostic.log`).
class AppLogger {
  AppLogger({
    Directory? storageDirectory,
    Future<Directory> Function()? storageDirProvider,
    @visibleForTesting this.consoleSink,
  }) : storageDirProvider = storageDirProvider ??
            (storageDirectory != null ? (() async => storageDirectory) : null);

  static final AppLogger instance = AppLogger();

  static const int maxLogSizeBytes = 256 * 1024; // 256 KB
  static const String logFileName = 'app_diagnostic.log';
  static const String rotatedLogFileName = 'app_diagnostic.log.1';

  final Future<Directory> Function()? storageDirProvider;
  @visibleForTesting
  final void Function(String line)? consoleSink;

  Future<void> _ioQueue = Future<void>.value();

  /// Scrubs sensitive auth headers, cookies, and signed query parameters.
  static String scrub(String input) => CrashReporter.scrubSensitiveData(input);

  // Static convenience shorthands forwarding to [instance].
  static Future<void> d(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      instance.debug(message, tag: tag, error: error, stackTrace: stackTrace);

  static Future<void> i(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      instance.info(message, tag: tag, error: error, stackTrace: stackTrace);

  static Future<void> w(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      instance.warn(message, tag: tag, error: error, stackTrace: stackTrace);

  static Future<void> e(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      instance.error(message, tag: tag, error: error, stackTrace: stackTrace);

  Future<void> debug(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      log(
        AppLogLevel.debug,
        message,
        tag: tag,
        error: error,
        stackTrace: stackTrace,
      );

  Future<void> info(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      log(
        AppLogLevel.info,
        message,
        tag: tag,
        error: error,
        stackTrace: stackTrace,
      );

  Future<void> warn(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      log(
        AppLogLevel.warn,
        message,
        tag: tag,
        error: error,
        stackTrace: stackTrace,
      );

  Future<void> error(
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) =>
      log(
        AppLogLevel.error,
        message,
        tag: tag,
        error: error,
        stackTrace: stackTrace,
      );

  Future<void> log(
    AppLogLevel level,
    String message, {
    String tag = 'App',
    Object? error,
    StackTrace? stackTrace,
  }) {
    final formatted = _formatEntry(
      level: level,
      tag: tag,
      message: message,
      error: error,
      stackTrace: stackTrace,
    );

    if (kDebugMode) {
      final consoleOutput = consoleSink ?? debugPrint;
      consoleOutput(formatted.trimRight());
    }

    return _writeEntry(formatted);
  }

  String _formatEntry({
    required AppLogLevel level,
    required String tag,
    required String message,
    Object? error,
    StackTrace? stackTrace,
  }) {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final safeTag = scrub(tag.trim().isEmpty ? 'App' : tag.trim());
    final safeMessage = scrub(message);
    final buffer = StringBuffer('[$timestamp] [${level.label}] [$safeTag] $safeMessage');
    if (error != null) {
      buffer.write('\n  Error: ${scrub(error.toString())}');
    }
    if (stackTrace != null) {
      final trace = scrub(stackTrace.toString().trimRight());
      if (trace.isNotEmpty) {
        buffer.write('\n  StackTrace:\n$trace');
      }
    }
    buffer.write('\n');
    return buffer.toString();
  }

  Future<Directory?> _resolveStorageDir() async {
    try {
      if (storageDirProvider != null) {
        return await storageDirProvider!();
      }
      return await getApplicationSupportDirectory();
    } catch (_) {
      return null;
    }
  }

  Future<T> _enqueueIo<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _ioQueue = _ioQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  /// Waits for any pending asynchronous log disk operations to settle.
  Future<void> flush() => _ioQueue.catchError((_) {});

  Future<void> _writeEntry(String entry) async {
    try {
      await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return;
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }

        final file = File(p.join(dir.path, logFileName));
        final rotatedFile = File(p.join(dir.path, rotatedLogFileName));
        var entryToWrite = entry;
        var entryBytes = utf8.encode(entryToWrite);

        if (entryBytes.length > maxLogSizeBytes) {
          final tailStart = entryBytes.length - maxLogSizeBytes;
          entryToWrite = utf8.decode(
            entryBytes.sublist(tailStart),
            allowMalformed: true,
          );
          entryBytes = utf8.encode(entryToWrite);
          await _rotateFile(file, rotatedFile);
          await file.writeAsString(entryToWrite, flush: true);
          return;
        }

        final currentSize = await file.exists() ? await file.length() : 0;
        if (currentSize > 0 && currentSize + entryBytes.length > maxLogSizeBytes) {
          await _rotateFile(file, rotatedFile);
          await file.writeAsString(entryToWrite, flush: true);
        } else {
          await file.writeAsString(
            entryToWrite,
            mode: FileMode.append,
            flush: true,
          );
        }
      });
    } catch (_) {
      // Never throw out of diagnostic logging.
    }
  }

  Future<void> _rotateFile(File active, File rotated) async {
    if (!await active.exists()) return;
    if (await rotated.exists()) {
      await rotated.delete();
    }
    try {
      await active.rename(rotated.path);
    } catch (_) {
      await active.copy(rotated.path);
      await active.delete();
    }
  }

  /// Returns the target `app_diagnostic.log` file, creating its parent
  /// directory if needed.
  Future<File> getLogFile() async {
    final dir = await _resolveStorageDir();
    if (dir == null) {
      throw StateError('Diagnostic log storage directory is unavailable.');
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, logFileName));
  }

  /// Returns the full file system path to `app_diagnostic.log`.
  Future<String> getLogFilePath() async {
    final file = await getLogFile();
    return file.path;
  }

  /// Reads the scrubbed contents of `app_diagnostic.log`, or `''` if absent.
  Future<String> readLogs() async {
    try {
      return await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return '';
        final file = File(p.join(dir.path, logFileName));
        if (!await file.exists()) return '';
        final raw = await file.readAsString();
        return scrub(raw);
      });
    } catch (_) {
      return '';
    }
  }

  /// Returns the current size of `app_diagnostic.log` in bytes.
  Future<int> getLogSizeBytes() async {
    try {
      return await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return 0;
        final file = File(p.join(dir.path, logFileName));
        if (!await file.exists()) return 0;
        return await file.length();
      });
    } catch (_) {
      return 0;
    }
  }

  /// Exports `app_diagnostic.log` with scrubbed contents (optionally to
  /// [destinationPath]), returning the exported [File].
  Future<File> exportLogFile({String? destinationPath}) async {
    return _enqueueIo(() async {
      final dir = await _resolveStorageDir();
      if (dir == null) {
        throw StateError('Diagnostic log storage directory is unavailable.');
      }
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final source = File(p.join(dir.path, logFileName));
      final scrubbedContent =
          await source.exists() ? scrub(await source.readAsString()) : '';

      final target = destinationPath != null
          ? File(destinationPath)
          : source;
      if (!await target.parent.exists()) {
        await target.parent.create(recursive: true);
      }
      await target.writeAsString(scrubbedContent, flush: true);
      return target;
    });
  }

  /// Deletes `app_diagnostic.log` and any rotated `app_diagnostic.log.1` file.
  Future<void> clearLogs() async {
    try {
      await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return;
        for (final name in const [logFileName, rotatedLogFileName]) {
          final file = File(p.join(dir.path, name));
          if (await file.exists()) {
            await file.delete();
          }
        }
      });
    } catch (_) {}
  }
}
