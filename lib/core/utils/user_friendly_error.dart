import 'dart:async';
import 'dart:io';

import '../l10n/app_strings.dart';
import '../services/youtube/youtube_innertube_service.dart';

/// Maps low-level exceptions and raw error strings into concise, actionable,
/// localized messages safe to display to end users.
abstract final class UserFriendlyError {
  /// Returns `true` when [error] likely indicates a missing or unreachable
  /// network connection.
  static bool isOffline(Object error) {
    if (error is SocketException) return true;
    final raw = error.toString().toLowerCase();
    return raw.contains('socketexception') ||
        raw.contains('failed host lookup') ||
        raw.contains('network is unreachable') ||
        raw.contains('no address associated with hostname') ||
        raw.contains('software caused connection abort') ||
        raw.contains('connection closed before full header') ||
        raw.contains('connection reset by peer') ||
        raw.contains('connection refused') ||
        raw.contains('errno = 7') ||
        raw.contains('errno = 101') ||
        raw.contains('errno = 103') ||
        raw.contains('errno = 110');
  }

  /// Formats any thrown [error] into a user-friendly EN or VI string without
  /// leaking stack traces, `Exception:` prefixes, or raw Dart object dumps.
  static String format(
    Object error, {
    required AppLanguage language,
    String? fallback,
  }) {
    final isVi = language == AppLanguage.vi;
    final defaultFallback = fallback ??
        (isVi
            ? 'Đã xảy ra lỗi. Vui lòng thử lại.'
            : 'Something went wrong. Please try again.');

    if (error is SocketException) {
      return _offlineMessage(isVi);
    }

    if (error is TimeoutException) {
      return _timeoutMessage(isVi);
    }

    if (error is YouTubeInnerTubeException) {
      if (error.isAuthExpired || error.statusCode == 401) {
        return _authExpiredMessage(isVi);
      }
      if (error.statusCode == 403) {
        return _forbiddenMessage(isVi);
      }
      if (error.statusCode == 429) {
        return _rateLimitedMessage(isVi);
      }
      if (error.statusCode != null && error.statusCode! >= 500) {
        return _serverUnavailableMessage(isVi);
      }
      final cleaned = _stripPrefixes(error.message);
      if (_isSafeReadableMessage(cleaned)) {
        return cleaned;
      }
      return defaultFallback;
    }

    if (error is HttpException) {
      return _serverUnavailableMessage(isVi);
    }

    if (error is FormatException) {
      return isVi
          ? 'Dữ liệu trả về không hợp lệ. Vui lòng thử lại.'
          : 'Received invalid data. Please try again.';
    }

    return formatMessage(
      error.toString(),
      language: language,
      fallback: defaultFallback,
    );
  }

  /// Sanitizes an already-stringified error [message] (such as `e.toString()`
  /// passed into a view widget) into a user-friendly EN or VI string.
  static String formatMessage(
    String message, {
    required AppLanguage language,
    String? fallback,
  }) {
    final isVi = language == AppLanguage.vi;
    final defaultFallback = fallback ??
        (isVi
            ? 'Đã xảy ra lỗi. Vui lòng thử lại.'
            : 'Something went wrong. Please try again.');

    final cleaned = _stripPrefixes(message);
    if (cleaned.isEmpty) return defaultFallback;

    final lower = cleaned.toLowerCase();

    if (isOffline(cleaned)) {
      return _offlineMessage(isVi);
    }

    if (lower.contains('timeoutexception') ||
        lower.contains('timed out') ||
        lower.contains('future not completed')) {
      return _timeoutMessage(isVi);
    }

    if (lower.contains('http 401') ||
        lower.contains('status code: 401') ||
        lower.contains('statuscode: 401') ||
        lower.contains('unauthenticated') ||
        lower.contains('auth expired') ||
        lower.contains('session expired') ||
        lower.contains('login required')) {
      return _authExpiredMessage(isVi);
    }

    if (lower.contains('http 403') ||
        lower.contains('status code: 403') ||
        lower.contains('statuscode: 403') ||
        lower.contains('forbidden')) {
      return _forbiddenMessage(isVi);
    }

    if (lower.contains('http 429') ||
        lower.contains('status code: 429') ||
        lower.contains('statuscode: 429') ||
        lower.contains('too many requests') ||
        lower.contains('rate limit')) {
      return _rateLimitedMessage(isVi);
    }

    if (RegExp(r'\b(500|502|503|504)\b').hasMatch(lower) &&
        (lower.contains('http') ||
            lower.contains('status') ||
            lower.contains('server') ||
            lower.contains('bad gateway') ||
            lower.contains('service unavailable'))) {
      return _serverUnavailableMessage(isVi);
    }

    if (lower.startsWith('httpexception') ||
        lower.startsWith('clientexception')) {
      return _serverUnavailableMessage(isVi);
    }

    if (lower.startsWith('formatexception')) {
      return isVi
          ? 'Dữ liệu trả về không hợp lệ. Vui lòng thử lại.'
          : 'Received invalid data. Please try again.';
    }

    if (_looksLikeRawInternalError(cleaned)) {
      return defaultFallback;
    }

    return cleaned;
  }

  static String _stripPrefixes(String raw) {
    var result = raw.trim();
    const prefixes = [
      'Exception: ',
      'Error: ',
      'Bad state: ',
      'Invalid argument(s): ',
      'StateError: ',
    ];
    var changed = true;
    while (changed) {
      changed = false;
      for (final prefix in prefixes) {
        if (result.startsWith(prefix)) {
          result = result.substring(prefix.length).trim();
          changed = true;
        }
      }
    }
    return result;
  }

  static bool _isSafeReadableMessage(String text) {
    if (text.isEmpty || text.length > 180) return false;
    return !_looksLikeRawInternalError(text);
  }

  static bool _looksLikeRawInternalError(String text) {
    final lower = text.toLowerCase();
    if (text.contains('\n#0') ||
        text.contains('package:') ||
        text.contains('dart:') ||
        lower.contains('instance of \'') ||
        lower.contains('<html') ||
        lower.contains('<!doctype') ||
        lower.contains('stacktrace') ||
        lower.contains('nosuchmethoderror') ||
        lower.contains('null check operator') ||
        lower.contains('rangeerror') ||
        lower.contains('type \'') && lower.contains('is not a subtype of')) {
      return true;
    }
    if (text.length > 220 && text.contains('\n')) return true;
    return false;
  }

  static String _offlineMessage(bool isVi) => isVi
      ? 'Không có kết nối mạng. Vui lòng kiểm tra kết nối và thử lại.'
      : 'No internet connection. Please check your network and try again.';

  static String _timeoutMessage(bool isVi) => isVi
      ? 'Hết thời gian chờ phản hồi. Vui lòng thử lại.'
      : 'The request timed out. Please try again.';

  static String _authExpiredMessage(bool isVi) => isVi
      ? 'Phiên đăng nhập YouTube Music đã hết hạn. Vui lòng đăng nhập lại.'
      : 'Your YouTube Music session has expired. Please sign in again.';

  static String _forbiddenMessage(bool isVi) => isVi
      ? 'YouTube Music từ chối truy cập. Vui lòng thử làm mới phiên đăng nhập.'
      : 'Access denied by YouTube Music. Please refresh your session and try again.';

  static String _rateLimitedMessage(bool isVi) => isVi
      ? 'Quá nhiều yêu cầu. Vui lòng đợi một lát rồi thử lại.'
      : 'Too many requests right now. Please wait a moment and try again.';

  static String _serverUnavailableMessage(bool isVi) => isVi
      ? 'Máy chủ tạm thời không phản hồi. Vui lòng thử lại sau.'
      : 'The server is temporarily unavailable. Please try again later.';
}
