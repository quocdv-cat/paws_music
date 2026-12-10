import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Global crash and error reporter with sensitive-data scrubbing and
/// size-bounded rotating file persistence (`512 KB` max).
class CrashReporter {
  CrashReporter({
    this.storageDirProvider,
  });

  static final CrashReporter instance = CrashReporter();

  static const int maxLogSizeBytes = 512 * 1024; // 512 KB
  static const String logFileName = 'crash_reports.log';
  static const String _entryPrefix = '=== [';

  final Future<Directory> Function()? storageDirProvider;

  bool _installed = false;
  FlutterExceptionHandler? _previousFlutterErrorHandler;
  bool Function(Object, StackTrace)? _previousPlatformErrorHandler;
  Future<void> _ioQueue = Future<void>.value();

  static final RegExp _authSchemeHeaderPattern = RegExp(
    r'(Authorization\s*:\s*(?:SAPISIDHASH|Bearer|Basic)\s+)[^\r\n,;}\x22\x27]+',
    caseSensitive: false,
  );

  static final RegExp _authGenericHeaderPattern = RegExp(
    r'(Authorization\s*:\s*)(?!(?:SAPISIDHASH|Bearer|Basic)\s+\[REDACTED\])[^\r\n}\x22\x27]+',
    caseSensitive: false,
  );

  static final RegExp _cookieHeaderPattern = RegExp(
    r'((?:Set-)?Cookie\s*:\s*)[^\r\n}]+',
    caseSensitive: false,
  );

  static final RegExp _cookieKeyValuePattern = RegExp(
    r'(^|[^A-Za-z0-9_-])(__Secure-1PAPISID|__Secure-3PAPISID|__Secure-1PSIDCC|__Secure-3PSIDCC|__Secure-1PSIDTS|__Secure-3PSIDTS|__Secure-1PSID|__Secure-3PSID|VISITOR_INFO1_LIVE|LOGIN_INFO|SAPISID|APISID|SIDCC|HSID|SSID|SID|YSC)(\x22?\s*[=:]\s*\x22?)([^\s;,&\x22\x27}\r\n]+)',
  );

  static final RegExp _googHeaderPattern = RegExp(
    r'(X-Goog-(?:Visitor-Id|PageId)\s*:\s*)[^\r\n,;}\x22\x27]+',
    caseSensitive: false,
  );

  static final RegExp _sensitiveQueryParamPattern = RegExp(
    r'([?&])(lsig|sig|expire|token|cpn|ip|n)=([^&\s#\x22\x27<>)\]]+)',
    caseSensitive: false,
  );

  static final RegExp _encodedQueryParamPattern = RegExp(
    r'(%3F|%26)(lsig|sig|expire|token|cpn|ip|n)%3D((?:(?!%26)[^\s&\x22\x27<>)\]])+)',
    caseSensitive: false,
  );

  bool get isInstalled => _installed;

  /// Attaches global `FlutterError.onError` and `PlatformDispatcher.instance.onError`
  /// handlers safely and idempotently, forwarding to any pre-existing handlers.
  Future<void> install() async {
    if (_installed) return;
    _installed = true;

    _previousFlutterErrorHandler = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      unawaited(
        recordError(
          details.exception,
          details.stack,
          context: details.context?.toDescription() ?? 'FlutterError',
        ),
      );
      final previous = _previousFlutterErrorHandler;
      if (previous != null) {
        previous(details);
      } else if (kDebugMode) {
        FlutterError.presentError(details);
      }
    };

    _previousPlatformErrorHandler = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      unawaited(
        recordError(
          error,
          stack,
          context: 'PlatformDispatcher',
        ),
      );
      final previous = _previousPlatformErrorHandler;
      if (previous != null) {
        return previous(error, stack);
      }
      return !kDebugMode;
    };
  }

  /// Restores previously attached global error handlers (for unit tests).
  @visibleForTesting
  void uninstallForTest() {
    if (!_installed) return;
    FlutterError.onError = _previousFlutterErrorHandler;
    PlatformDispatcher.instance.onError = _previousPlatformErrorHandler;
    _previousFlutterErrorHandler = null;
    _previousPlatformErrorHandler = null;
    _installed = false;
  }

  /// Redacts sensitive auth headers, cookies, and signed URL parameters.
  static String scrubSensitiveData(String input) {
    if (input.isEmpty) return input;

    var scrubbed = input;
    scrubbed = scrubbed.replaceAllMapped(
      _authSchemeHeaderPattern,
      (m) => '${m[1]}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _authGenericHeaderPattern,
      (m) => '${m[1]}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _cookieHeaderPattern,
      (m) => '${m[1]}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _googHeaderPattern,
      (m) => '${m[1]}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _cookieKeyValuePattern,
      (m) => '${m[1]}${m[2]}${m[3]}[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _sensitiveQueryParamPattern,
      (m) => '${m[1]}${m[2]}=[REDACTED]',
    );
    scrubbed = scrubbed.replaceAllMapped(
      _encodedQueryParamPattern,
      (m) => '${m[1]}${m[2]}%3D[REDACTED]',
    );
    return scrubbed;
  }

  Future<Directory?> _resolveStorageDir() async {
    try {
      if (storageDirProvider != null) {
        return await storageDirProvider!();
      }
      return await getApplicationDocumentsDirectory();
    } catch (_) {
      return null;
    }
  }

  /// Returns the target `crash_reports.log` file, creating its parent directory
  /// if needed.
  Future<File> getCrashLogFile() async {
    final dir = await _resolveStorageDir();
    if (dir == null) {
      throw StateError('Crash log storage directory is unavailable.');
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File(p.join(dir.path, logFileName));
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

  /// Formats and persists an error entry to `crash_reports.log`, scrubbing
  /// secrets and rotating oldest entries to keep the file <= 512 KB.
  Future<void> recordError(
    Object error,
    StackTrace? stack, {
    String context = 'Error',
  }) async {
    final timestamp = DateTime.now().toUtc().toIso8601String();
    final safeContext = scrubSensitiveData(context);
    final safeError = scrubSensitiveData(error.toString());
    final safeStack = stack != null
        ? scrubSensitiveData(stack.toString().trimRight())
        : '<no stack trace>';

    final entry =
        '$_entryPrefix$timestamp] [$safeContext] ===\n$safeError\n$safeStack\n\n';

    try {
      await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return;
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final file = File(p.join(dir.path, logFileName));

        var existing = '';
        if (await file.exists()) {
          existing = await file.readAsString();
        }

        final combined = _trimToMaxBytes('$existing$entry');
        await file.writeAsString(combined, flush: true);
      });
    } catch (_) {
      // Never throw out of crash reporting.
    }
  }

  String _trimToMaxBytes(String content) {
    var current = content;
    while (utf8.encode(current).length > maxLogSizeBytes) {
      final nextEntryIndex = current.indexOf(_entryPrefix, 1);
      if (nextEntryIndex > 0) {
        current = current.substring(nextEntryIndex);
      } else {
        // Single entry exceeds maxLogSizeBytes: keep the newest tail within budget.
        final bytes = utf8.encode(current);
        final tailStart = bytes.length - maxLogSizeBytes;
        current = utf8.decode(bytes.sublist(tailStart), allowMalformed: true);
        break;
      }
    }
    return current;
  }

  /// Reads the full contents of `crash_reports.log`, or returns `''` if absent.
  Future<String> readCrashLogs() async {
    try {
      return await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return '';
        final file = File(p.join(dir.path, logFileName));
        if (!await file.exists()) return '';
        return await file.readAsString();
      });
    } catch (_) {
      return '';
    }
  }

  /// Returns the current size of `crash_reports.log` in bytes.
  Future<int> getCrashLogSizeBytes() async {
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

  /// Counts recorded crash entries in the log file.
  Future<int> getCrashLogCount() async {
    final content = await readCrashLogs();
    return countEntries(content);
  }

  /// Counts crash entries in [content] based on the entry header prefix.
  static int countEntries(String content) {
    if (content.isEmpty) return 0;
    var count = 0;
    var index = 0;
    while (true) {
      final found = content.indexOf(_entryPrefix, index);
      if (found == -1) break;
      count++;
      index = found + _entryPrefix.length;
    }
    return count;
  }

  /// Deletes `crash_reports.log` if present.
  Future<void> clearCrashLogs() async {
    try {
      await _enqueueIo(() async {
        final dir = await _resolveStorageDir();
        if (dir == null) return;
        final file = File(p.join(dir.path, logFileName));
        if (await file.exists()) {
          await file.delete();
        }
      });
    } catch (_) {}
  }
}
