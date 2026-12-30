import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../diagnostics/app_logger.dart';
import 'youtube_stream_proxy.dart';

/// Listens to Android `ConnectivityManager.NetworkCallback` handoff events from
/// `NetworkHandoffMonitor.kt` and resets [YouTubeStreamProxy]'s upstream HTTP
/// socket pool with cooldown throttling to avoid connection-reset storms.
class NetworkHandoffBridge {
  NetworkHandoffBridge({
    MethodChannel? channel,
    VoidCallback? onResetConnections,
    this.minResetInterval = defaultMinResetInterval,
    DateTime Function()? clock,
  }) : _channel = channel ?? defaultChannel,
       _onResetConnections =
           onResetConnections ?? YouTubeStreamProxy.instance.resetConnections,
       _clock = clock ?? DateTime.now;

  static const String channelName = 'com.example.paws_music/network_events';
  static const String methodOnNetworkChanged = 'onNetworkChanged';
  static const Duration defaultMinResetInterval = Duration(milliseconds: 500);
  static const MethodChannel defaultChannel = MethodChannel(channelName);

  static final NetworkHandoffBridge instance = NetworkHandoffBridge();

  final MethodChannel _channel;
  final VoidCallback _onResetConnections;
  final Duration minResetInterval;
  final DateTime Function() _clock;

  bool _installed = false;
  DateTime? _lastResetAt;
  int _resetCount = 0;

  bool get isInstalled => _installed;

  @visibleForTesting
  int get resetCountForTest => _resetCount;

  /// Installs the native [MethodChannel] callback handler.
  ///
  /// Idempotent; safe to call multiple times. On non-Android / test runtimes
  /// call with `forceInstall: true` only inside unit tests.
  void install({bool forceInstall = false}) {
    if (_installed) return;
    if (!forceInstall &&
        (kIsWeb ||
            !Platform.isAndroid ||
            Platform.environment.containsKey('FLUTTER_TEST'))) {
      return;
    }
    _channel.setMethodCallHandler(_handleMethodCall);
    _installed = true;
  }

  /// Uninstalls the handler and clears cooldown state.
  void uninstall() {
    if (_installed) {
      _channel.setMethodCallHandler(null);
      _installed = false;
    }
    _lastResetAt = null;
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method != methodOnNetworkChanged) {
      return null;
    }
    final args = call.arguments;
    final transport = args is Map ? args['transport']?.toString() : null;
    final reason = args is Map ? args['reason']?.toString() : null;
    return handleNetworkChange(transport: transport, reason: reason);
  }

  /// Triggers [YouTubeStreamProxy.resetConnections] unless another reset ran
  /// within [minResetInterval]. Returns `true` if a reset was executed.
  @visibleForTesting
  bool handleNetworkChange({String? transport, String? reason}) {
    final now = _clock();
    final last = _lastResetAt;
    if (last != null && now.difference(last) < minResetInterval) {
      return false;
    }
    _lastResetAt = now;
    _resetCount++;
    try {
      _onResetConnections();
    } catch (_) {
      // Fail-safe: never crash the method channel handler on socket close error.
    }
    AppLogger.instance.debug(
      'Network handoff reset proxy connections '
      '(transport=${transport ?? 'unknown'}, reason=${reason ?? 'unknown'})',
      tag: 'YTM-Proxy',
    );
    return true;
  }
}
