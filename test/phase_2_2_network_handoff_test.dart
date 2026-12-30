import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/youtube/network_handoff_bridge.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2.2 B6d — NetworkHandoffBridge & YouTubeStreamProxy auto-reset', () {
    test('MethodChannel onNetworkChanged resets proxy connections with cooldown debounce', () async {
      const channel = MethodChannel('com.example.paws_music/test_network_events');
      var now = DateTime.utc(2026, 12, 30, 12, 0, 0);
      var resetCalls = 0;

      final bridge = NetworkHandoffBridge(
        channel: channel,
        onResetConnections: () => resetCalls++,
        minResetInterval: const Duration(milliseconds: 500),
        clock: () => now,
      );
      bridge.install(forceInstall: true);
      addTearDown(bridge.uninstall);

      expect(bridge.isInstalled, isTrue);

      Future<Object?> simulateNativeCall(String method, [Object? arguments]) async {
        const codec = StandardMethodCodec();
        final encoded = codec.encodeMethodCall(MethodCall(method, arguments));
        final response = await TestDefaultBinaryMessengerBinding
            .instance.defaultBinaryMessenger
            .handlePlatformMessage(channel.name, encoded, null);
        if (response == null) return null;
        return codec.decodeEnvelope(response);
      }

      // First genuine handoff triggers resetConnections().
      final first = await simulateNativeCall('onNetworkChanged', {
        'networkHandle': 101,
        'transport': 'cellular',
        'reason': 'network_switch',
      });
      expect(first, isTrue);
      expect(resetCalls, 1);
      expect(bridge.resetCountForTest, 1);

      // Rapid duplicate within 500ms cooldown is throttled.
      now = now.add(const Duration(milliseconds: 200));
      final throttled = await simulateNativeCall('onNetworkChanged', {
        'networkHandle': 101,
        'transport': 'cellular',
        'reason': 'transport_changed',
      });
      expect(throttled, isFalse);
      expect(resetCalls, 1);

      // After cooldown window elapses, next network change triggers reset.
      now = now.add(const Duration(milliseconds: 400));
      final second = await simulateNativeCall('onNetworkChanged', {
        'networkHandle': 202,
        'transport': 'wifi',
        'reason': 'network_switch',
      });
      expect(second, isTrue);
      expect(resetCalls, 2);

      // Unknown method calls are ignored cleanly.
      final ignored = await simulateNativeCall('unknownEvent', {'foo': 'bar'});
      expect(ignored, isNull);
      expect(resetCalls, 2);

      // Uninstall stops handling and resets cooldown cleanly.
      bridge.uninstall();
      expect(bridge.isInstalled, isFalse);
    });

    test('fails safe if resetConnections callback throws and honors non-Android/test guard', () {
      final guarded = NetworkHandoffBridge();
      guarded.install(); // FLUTTER_TEST is active -> should not attach handler by default.
      expect(guarded.isInstalled, isFalse);

      var attempts = 0;
      final resilient = NetworkHandoffBridge(
        onResetConnections: () {
          attempts++;
          throw StateError('Simulated client close error');
        },
      );
      expect(resilient.handleNetworkChange(transport: 'wifi', reason: 'reconnected'), isTrue);
      expect(attempts, 1);
    });

    test('live YouTubeStreamProxy continues serving registered streams after bridge-triggered resetConnections', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final payload = List<int>.generate(1024, (i) => i % 251);
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));

      upstream.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4');
        req.response.headers.set(HttpHeaders.contentLengthHeader, payload.length);
        req.response.add(payload);
        await req.response.close();
      });

      final proxy = YouTubeStreamProxy();
      addTearDown(proxy.close);

      final bridge = NetworkHandoffBridge(
        onResetConnections: proxy.resetConnections,
        minResetInterval: Duration.zero,
      );

      final proxyUri = await proxy.registerStream(
        key: 'handoff_track_1',
        stream: ResolvedAudioStream(
          url: 'http://127.0.0.1:${upstream.port}/audio.m4a',
          format: 'm4a',
          bitrateKbps: 128,
          mimeType: 'audio/mp4',
          contentLength: payload.length,
        ),
      );

      // Simulate Android ConnectivityManager network transition -> proxy resets HttpClient pool.
      expect(
        bridge.handleNetworkChange(
          transport: 'cellular',
          reason: 'network_switch',
        ),
        isTrue,
      );
      expect(proxy.hasRegisteredStreamForTest('handoff_track_1'), isTrue);

      // Verify stream still serves intact bytes after pool recreation.
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final req = await client.getUrl(proxyUri);
      final resp = await req.close();
      expect(resp.statusCode, HttpStatus.ok);
      final received = await resp.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(received, equals(payload));
    });
  });
}
