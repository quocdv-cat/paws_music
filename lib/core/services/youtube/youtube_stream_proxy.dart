import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../diagnostics/app_logger.dart';
import 'youtube_music_service.dart';

typedef StreamRefreshCallback = Future<ResolvedAudioStream?> Function(String key);

class _RegisteredStreamEntry {
  const _RegisteredStreamEntry({
    required this.stream,
    this.onRefreshStream,
  });

  final ResolvedAudioStream stream;
  final StreamRefreshCallback? onRefreshStream;
}

/// Local loopback HTTP proxy that translates ExoPlayer unbounded or large
/// requests into bounded Range-chunk requests accepted by YouTube CDN streams.
class YouTubeStreamProxy {
  YouTubeStreamProxy({
    this.chunkSizeBytes = 256 * 1024,
    this.maxChunkRetries = 2,
    this.retryBaseDelay = const Duration(milliseconds: 250),
    this.chunkReadTimeout = const Duration(seconds: 20),
  }) : _sessionToken = _generateSessionToken();

  static final YouTubeStreamProxy instance = YouTubeStreamProxy();

  static const int maxRegisteredStreams = 16;

  @visibleForTesting
  static String redactSensitiveParams(String input) {
    return AppLogger.scrub(input);
  }

  static String _generateSessionToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static bool _constantTimeEquals(String? a, String b) {
    if (a == null || a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < b.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  final int chunkSizeBytes;
  final int maxChunkRetries;
  final Duration retryBaseDelay;
  final Duration chunkReadTimeout;
  final String _sessionToken;

  final Map<String, _RegisteredStreamEntry> _streams = {};
  HttpServer? _server;
  Future<void>? _startFuture;
  HttpClient? _client;
  int _registrationSeq = 0;

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  int get registeredStreamCount => _streams.length;
  @visibleForTesting
  String get sessionTokenForTest => _sessionToken;

  void clearAllStreams() {
    _streams.clear();
  }

  Future<void> ensureStarted() {
    if (_server != null) return Future.value();
    return _startFuture ??= _start().catchError((Object e) {
      _startFuture = null;
      throw e;
    });
  }

  Future<void> _start() async {
    _client ??= HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 15);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = server;
    unawaited(server.forEach(_handleRequest));
    AppLogger.instance.debug(
      'Listening on 127.0.0.1:${server.port}',
      tag: 'YTM-Proxy',
    );
  }

  /// Registers [stream] under [key] and returns its authenticated loopback URI.
  Future<Uri> registerStream({
    required String key,
    required ResolvedAudioStream stream,
    StreamRefreshCallback? onRefreshStream,
  }) async {
    await ensureStarted();
    _streams.remove(key);
    _streams[key] = _RegisteredStreamEntry(
      stream: stream,
      onRefreshStream: onRefreshStream,
    );
    while (_streams.length > maxRegisteredStreams) {
      _streams.remove(_streams.keys.first);
    }
    _registrationSeq++;
    return Uri.http(
      '127.0.0.1:${_server!.port}',
      '/stream/${Uri.encodeComponent(key)}',
      {
        'v': '$_registrationSeq',
        'token': _sessionToken,
      },
    );
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final response = request.response;
    var headersSent = false;
    try {
      final path = request.uri.path;
      if (!path.startsWith('/stream/')) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }

      final requestToken = request.uri.queryParameters['token'];
      if (!_constantTimeEquals(requestToken, _sessionToken)) {
        response.statusCode = HttpStatus.forbidden;
        await response.close();
        return;
      }

      final key = Uri.decodeComponent(path.substring('/stream/'.length));
      final initialEntry = _streams[key];
      if (initialEntry == null) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      var activeEntry = initialEntry;
      var stream = activeEntry.stream;

      if (request.method != 'GET' && request.method != 'HEAD') {
        response.statusCode = HttpStatus.methodNotAllowed;
        await response.close();
        return;
      }

      var totalLength = await _resolveTotalLength(stream);
      if ((totalLength == null || totalLength <= 0) &&
          activeEntry.onRefreshStream != null) {
        final refreshed = await _tryRefreshStream(key, activeEntry);
        if (refreshed != null) {
          stream = refreshed.stream;
          activeEntry = refreshed;
          totalLength = await _resolveTotalLength(stream);
        }
      }
      if (totalLength == null || totalLength <= 0) {
        response.statusCode = HttpStatus.badGateway;
        await response.close();
        return;
      }

      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
      final parsedRange = _parseRangeHeader(rangeHeader, totalLength);
      if (parsedRange == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalLength');
        await response.close();
        return;
      }

      final start = parsedRange.start;
      final end = parsedRange.end;
      final isPartial = rangeHeader != null;
      final contentLength = end - start + 1;

      if (request.method == 'HEAD') {
        _writeSuccessHeaders(
          response,
          stream: stream,
          start: start,
          end: end,
          totalLength: totalLength,
          contentLength: contentLength,
          isPartial: isPartial,
        );
        await response.close();
        return;
      }

      // Fetch first chunk before committing response headers so an expired/403
      // upstream URL surfaces cleanly as HTTP 502 to ExoPlayer.
      var cursor = start;
      var activeChunkSize = chunkSizeBytes;
      var clientDisconnected = false;
      var chunkRetries = 0;
      var refreshedForRange = false;
      unawaited(
        response.done.catchError((_) {
          clientDisconnected = true;
        }),
      );

      while (cursor <= end && !clientDisconnected) {
        final chunkEnd = min(cursor + activeChunkSize - 1, end);
        final upRes = await _fetchUpstreamRange(stream, cursor, chunkEnd);
        if (upRes == null ||
            (upRes.statusCode != HttpStatus.partialContent &&
                upRes.statusCode != HttpStatus.ok)) {
          final status = upRes?.statusCode;
          final retryAfterHeader = upRes?.headers.value(HttpHeaders.retryAfterHeader);
          if (upRes != null) {
            await _abortResponseBody(upRes);
          }

          if ((status == HttpStatus.forbidden || status == HttpStatus.gone) &&
              activeChunkSize > 65536) {
            activeChunkSize = max(65536, activeChunkSize ~/ 2);
            continue;
          }

          if ((status == HttpStatus.forbidden || status == HttpStatus.gone) &&
              activeEntry.onRefreshStream != null &&
              !refreshedForRange) {
            refreshedForRange = true;
            final refreshed = await _tryRefreshStream(key, activeEntry);
            if (refreshed != null) {
              activeEntry = refreshed;
              stream = refreshed.stream;
              continue;
            }
          }

          final isRetryableFailure = upRes == null ||
              status == 429 ||
              (status != null && status >= 500 && status < 600);
          if (isRetryableFailure &&
              chunkRetries < maxChunkRetries &&
              !clientDisconnected) {
            final delay = _computeRetryDelay(chunkRetries, retryAfterHeader);
            chunkRetries++;
            AppLogger.instance.warn(
              'Retrying chunk [$cursor-$chunkEnd] (attempt $chunkRetries/$maxChunkRetries, status=$status)',
              tag: 'YTM-Proxy',
            );
            if (delay > Duration.zero) {
              await Future<void>.delayed(delay);
            }
            continue;
          }

          AppLogger.instance.warn(
            'Upstream failed ($status) for $key [$cursor-$chunkEnd]',
            tag: 'YTM-Proxy',
          );
          if (!headersSent) {
            response.statusCode = HttpStatus.badGateway;
            await response.close();
          } else {
            await _closeResponseSafely(response);
          }
          return;
        }

        if (!headersSent) {
          _writeSuccessHeaders(
            response,
            stream: stream,
            start: start,
            end: end,
            totalLength: totalLength,
            contentLength: contentLength,
            isPartial: isPartial,
          );
          headersSent = true;
        }

        final piped = await _pipeChunkWithBackpressure(
          upRes,
          response,
          isClientDisconnected: () => clientDisconnected,
          onClientDisconnected: () => clientDisconnected = true,
        );

        cursor += piped.bytesWritten;
        if (clientDisconnected) {
          break;
        }
        if (piped.error != null) {
          if (chunkRetries < maxChunkRetries) {
            final delay = _computeRetryDelay(chunkRetries, null);
            chunkRetries++;
            AppLogger.instance.warn(
              'Recovering mid-chunk error for $key at offset $cursor (attempt $chunkRetries/$maxChunkRetries)',
              tag: 'YTM-Proxy',
              error: piped.error,
            );
            if (delay > Duration.zero) {
              await Future<void>.delayed(delay);
            }
            continue;
          }
          AppLogger.instance.error(
            'Upstream chunk stream error',
            tag: 'YTM-Proxy',
            error: piped.error,
          );
          await _closeResponseSafely(response);
          return;
        }

        chunkRetries = 0;
        refreshedForRange = false;
        if (piped.bytesWritten == 0) break;
      }

      await _closeResponseSafely(response);
    } on SocketException {
      // Client closed socket mid-stream (normal during seek/track switch).
    } on HttpException {
      // Client disconnected before response completed.
    } catch (e) {
      AppLogger.instance.error(
        'Error serving request',
        tag: 'YTM-Proxy',
        error: e,
      );
      if (!headersSent) {
        try {
          response.statusCode = HttpStatus.badGateway;
        } catch (_) {}
      }
      await _closeResponseSafely(response);
    }
  }

  Future<({int bytesWritten, Object? error})> _pipeChunkWithBackpressure(
    HttpClientResponse upRes,
    HttpResponse response, {
    required bool Function() isClientDisconnected,
    required VoidCallback onClientDisconnected,
  }) async {
    var receivedInChunk = 0;
    final sub = upRes.listen(null);
    final completer = Completer<void>();
    Timer? readTimer;

    void resetReadTimer() {
      readTimer?.cancel();
      readTimer = Timer(chunkReadTimeout, () {
        if (!completer.isCompleted) {
          completer.completeError(
            TimeoutException(
              'Upstream stream chunk read timed out after ${chunkReadTimeout.inSeconds}s',
            ),
          );
        }
      });
    }

    resetReadTimer();

    sub.onData((List<int> data) {
      if (isClientDisconnected()) {
        readTimer?.cancel();
        unawaited(sub.cancel().catchError((_) {}));
        if (!completer.isCompleted) completer.complete();
        return;
      }

      sub.pause();
      readTimer?.cancel();
      receivedInChunk += data.length;

      try {
        response.add(data);
      } catch (_) {
        onClientDisconnected();
        unawaited(sub.cancel().catchError((_) {}));
        if (!completer.isCompleted) completer.complete();
        return;
      }

      unawaited(
        response.flush().then((_) {
          if (isClientDisconnected() || completer.isCompleted) return;
          resetReadTimer();
          sub.resume();
        }).catchError((_) {
          onClientDisconnected();
          readTimer?.cancel();
          unawaited(sub.cancel().catchError((_) {}));
          if (!completer.isCompleted) completer.complete();
        }),
      );
    });
    sub.onError((Object e) {
      readTimer?.cancel();
      if (!completer.isCompleted) completer.completeError(e);
    });
    sub.onDone(() {
      readTimer?.cancel();
      if (!completer.isCompleted) completer.complete();
    });

    Object? streamError;
    try {
      await completer.future;
    } catch (e) {
      streamError = e;
    } finally {
      readTimer?.cancel();
      await sub.cancel().catchError((_) {});
    }
    return (bytesWritten: receivedInChunk, error: streamError);
  }

  Future<_RegisteredStreamEntry?> _tryRefreshStream(
    String key,
    _RegisteredStreamEntry current,
  ) async {
    final cb = current.onRefreshStream;
    if (cb == null) return null;
    try {
      final refreshed = await cb(key);
      if (refreshed == null) return null;
      final updated = _RegisteredStreamEntry(
        stream: refreshed,
        onRefreshStream: cb,
      );
      _streams[key] = updated;
      return updated;
    } catch (_) {
      return null;
    }
  }

  Duration _computeRetryDelay(int attempt, String? retryAfterHeader) {
    if (retryAfterHeader != null && retryAfterHeader.trim().isNotEmpty) {
      final seconds = int.tryParse(retryAfterHeader.trim());
      if (seconds != null) {
        if (seconds <= 0) return Duration.zero;
        final d = Duration(seconds: seconds);
        return d > const Duration(seconds: 5) ? const Duration(seconds: 5) : d;
      }
    }
    final scaledMs = retryBaseDelay.inMilliseconds * (1 << attempt);
    return Duration(milliseconds: min(scaledMs, 5000));
  }

  Future<void> _closeResponseSafely(HttpResponse response) async {
    try {
      await response.close();
    } catch (_) {
      try {
        final socket = await response.detachSocket(writeHeaders: false);
        socket.destroy();
      } catch (_) {}
    }
  }

  Future<void> _abortResponseBody(HttpClientResponse res) async {
    try {
      final sub = res.listen((_) {}, cancelOnError: true);
      await sub.cancel();
    } catch (_) {}
  }

  void _writeSuccessHeaders(
    HttpResponse response, {
    required ResolvedAudioStream stream,
    required int start,
    required int end,
    required int totalLength,
    required int contentLength,
    required bool isPartial,
  }) {
    response.statusCode =
        isPartial ? HttpStatus.partialContent : HttpStatus.ok;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.set(HttpHeaders.contentTypeHeader, stream.mimeType);
    response.headers.set(HttpHeaders.contentLengthHeader, '$contentLength');
    if (isPartial) {
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$totalLength',
      );
    }
  }

  Future<int?> _resolveTotalLength(ResolvedAudioStream stream) async {
    if (stream.contentLength > 0) return stream.contentLength;
    final probe = await _fetchUpstreamRange(stream, 0, 0);
    if (probe == null) return null;
    try {
      final cr = probe.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null) {
        final slash = cr.lastIndexOf('/');
        if (slash != -1) {
          final parsed = int.tryParse(cr.substring(slash + 1).trim());
          if (parsed != null && parsed > 0) return parsed;
        }
      }
      if (probe.contentLength > 0) return probe.contentLength;
      return null;
    } finally {
      await _abortResponseBody(probe);
    }
  }

  Future<HttpClientResponse?> _fetchUpstreamRange(
    ResolvedAudioStream stream,
    int start,
    int end,
  ) async {
    final client = _client;
    if (client == null) return null;
    try {
      final req = await client.getUrl(Uri.parse(stream.url));
      stream.headers.forEach((k, v) {
        final lower = k.toLowerCase();
        if (lower == 'range' ||
            lower == 'host' ||
            lower == 'accept-encoding') {
          return;
        }
        req.headers.set(k, v);
      });
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-$end');
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      return await req.close().timeout(const Duration(seconds: 15));
    } catch (e) {
      AppLogger.instance.warn(
        'Upstream request error',
        tag: 'YTM-Proxy',
        error: e,
      );
      return null;
    }
  }

  _ByteRange? _parseRangeHeader(String? header, int totalLength) {
    if (header == null || header.trim().isEmpty) {
      return _ByteRange(0, totalLength - 1);
    }
    final trimmed = header.trim();
    if (!trimmed.startsWith('bytes=')) return null;
    final spec = trimmed.substring(6).split(',').first.trim();
    final dash = spec.indexOf('-');
    if (dash == -1) return null;

    final startPart = spec.substring(0, dash).trim();
    final endPart = spec.substring(dash + 1).trim();

    if (startPart.isEmpty) {
      final suffix = int.tryParse(endPart);
      if (suffix == null || suffix <= 0) return null;
      final start = max(0, totalLength - suffix);
      return _ByteRange(start, totalLength - 1);
    }

    final start = int.tryParse(startPart);
    if (start == null || start < 0 || start >= totalLength) return null;

    if (endPart.isEmpty) {
      return _ByteRange(start, totalLength - 1);
    }

    final parsedEnd = int.tryParse(endPart);
    if (parsedEnd == null || parsedEnd < start) return null;
    final end = min(parsedEnd, totalLength - 1);
    return _ByteRange(start, end);
  }

  Future<void> close() async {
    clearAllStreams();
    _client?.close(force: true);
    _client = null;
    await _server?.close(force: true);
    _server = null;
    _startFuture = null;
  }
}

class _ByteRange {
  const _ByteRange(this.start, this.end);
  final int start;
  final int end;
}
