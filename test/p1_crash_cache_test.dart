import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/diagnostics/crash_reporter.dart';
import 'package:paws_music/core/services/media/artwork_disk_cache.dart';
import 'package:paws_music/widgets/artwork_image.dart';

final Uint8List _valid1x1PngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  group('CrashReporter', () {
    late Directory tempDir;
    late CrashReporter reporter;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('pawse_crash_test_');
      reporter = CrashReporter(storageDirProvider: () async => tempDir);
    });

    tearDown(() async {
      reporter.uninstallForTest();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('scrubSensitiveData redacts cookies, auth headers, and signed URL params', () {
      const raw = '''
Request failed:
Authorization: SAPISIDHASH 1700000000_secretHashValue99
Authorization: Bearer ya29.superSecretBearerToken
X-Goog-Visitor-Id: visitorSecretXYZ123
X-Goog-PageId: pageIdSecret987
Cookie: SAPISID=sapi123; SID=sid123; HSID=hsid123; SSID=ssid123; APISID=api123; SIDCC=sidcc123; LOGIN_INFO=loginInfoSecret12; YSC=yscSecret34; VISITOR_INFO1_LIVE=visitorLive56; __Secure-1PSID=sec1; __Secure-3PSID=sec3; __Secure-1PAPISID=sec1p; __Secure-3PAPISID=sec3p; __Secure-1PSIDCC=sec1cc; __Secure-3PSIDCC=sec3cc; __Secure-1PSIDTS=sec1ts; __Secure-3PSIDTS=sec3ts
Standalone cookies: SAPISID=abc999 SID=def888 SIDCC=sidcc999 LOGIN_INFO=login999 YSC=ysc999 VISITOR_INFO1_LIVE=vis999 __Secure-3PSID=ghi777 __Secure-1PAPISID=jkl666 __Secure-3PSIDCC=cc777 __Secure-1PSIDTS=ts888
Stream URL: https://rr1---sn-4g5e6nsz.googlevideo.com/videoplayback?expire=1735000000&ip=203.0.113.42&itag=251&n=secretNParam&sig=secretSigValue&lsig=secretLsigValue&cpn=secretCpn123&token=secretTok456&mime=audio/webm
''';

      final scrubbed = CrashReporter.scrubSensitiveData(raw);

      for (final secret in [
        '1700000000_secretHashValue99',
        'ya29.superSecretBearerToken',
        'visitorSecretXYZ123',
        'pageIdSecret987',
        'sapi123',
        'sid123',
        'hsid123',
        'ssid123',
        'api123',
        'sidcc123',
        'loginInfoSecret12',
        'yscSecret34',
        'visitorLive56',
        'sec1',
        'sec3',
        'sec1p',
        'sec3p',
        'sec1cc',
        'sec3cc',
        'sec1ts',
        'sec3ts',
        'abc999',
        'def888',
        'sidcc999',
        'login999',
        'ysc999',
        'vis999',
        'ghi777',
        'jkl666',
        'cc777',
        'ts888',
        '1735000000',
        '203.0.113.42',
        'secretNParam',
        'secretSigValue',
        'secretLsigValue',
        'secretCpn123',
        'secretTok456',
      ]) {
        expect(scrubbed, isNot(contains(secret)));
      }

      expect(scrubbed, contains('[REDACTED]'));
      expect(scrubbed, contains('itag=251'));
      expect(scrubbed, contains('mime=audio/webm'));
      expect(scrubbed, contains('googlevideo.com/videoplayback'));
    });

    test('recordError persists scrubbed entries, rotates at 512 KB, and clears cleanly', () async {
      await reporter.recordError(
        StateError('Bad auth SAPISID=topSecretCookie123'),
        StackTrace.current,
        context: 'PlayerInit',
      );

      final initialLogs = await reporter.readCrashLogs();
      expect(initialLogs, contains('[PlayerInit]'));
      expect(initialLogs, isNot(contains('topSecretCookie123')));
      expect(initialLogs, contains('[REDACTED]'));
      expect(await reporter.getCrashLogSizeBytes(), greaterThan(0));

      final logFile = await reporter.getCrashLogFile();
      expect(await logFile.exists(), isTrue);

      // Write many entries exceeding 512 KB to trigger rotation/trimming.
      final largePayload = 'X' * (64 * 1024);
      for (var i = 0; i < 12; i++) {
        await reporter.recordError(
          'ENTRY_MARKER_$i $largePayload',
          null,
          context: 'Stress$i',
        );
      }

      final sizeAfterRotation = await reporter.getCrashLogSizeBytes();
      expect(sizeAfterRotation, lessThanOrEqualTo(CrashReporter.maxLogSizeBytes));

      final rotatedLogs = await reporter.readCrashLogs();
      expect(rotatedLogs, contains('ENTRY_MARKER_11'));
      expect(rotatedLogs, isNot(contains('PlayerInit')));

      await reporter.clearCrashLogs();
      expect(await reporter.readCrashLogs(), isEmpty);
      expect(await reporter.getCrashLogSizeBytes(), equals(0));
    });

    test('install is idempotent and forwards to previous error handlers', () async {
      var flutterForwardCount = 0;
      var platformForwardCount = 0;
      final originalFlutter = FlutterError.onError;
      final originalPlatform = PlatformDispatcher.instance.onError;

      FlutterError.onError = (details) {
        flutterForwardCount++;
      };
      PlatformDispatcher.instance.onError = (error, stack) {
        platformForwardCount++;
        return true;
      };

      try {
        await reporter.install();
        await reporter.install(); // idempotent second call

        FlutterError.onError!(
          FlutterErrorDetails(
            exception: Exception('Test flutter error'),
            stack: StackTrace.current,
          ),
        );
        final handled = PlatformDispatcher.instance.onError!(
          Exception('Test platform error'),
          StackTrace.current,
        );

        expect(handled, isTrue);
        expect(flutterForwardCount, equals(1));
        expect(platformForwardCount, equals(1));

        // Let queued async file writes settle.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        final logs = await reporter.readCrashLogs();
        expect(logs, contains('Test flutter error'));
        expect(logs, contains('Test platform error'));
      } finally {
        reporter.uninstallForTest();
        FlutterError.onError = originalFlutter;
        PlatformDispatcher.instance.onError = originalPlatform;
      }
    });
  });

  group('ArtworkDiskCache', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('pawse_art_cache_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('fetches, caches on disk by SHA-256, serves cache hits, and deduplicates in-flight calls', () async {
      var networkCalls = 0;
      final gate = Completer<void>();

      final mockClient = MockClient((request) async {
        networkCalls++;
        await gate.future;
        return http.Response.bytes(_valid1x1PngBytes, 200);
      });

      final cache = ArtworkDiskCache(
        maxBytes: 1024 * 1024,
        cacheDirProvider: () async => tempDir,
        httpClient: mockClient,
      );

      const url = 'https://example.com/art/cover_1.jpg';
      expect(cache.getCachedFileIfPresent(url), isNull);

      // Trigger two concurrent fetches for the same URL -> singleflight = 1 HTTP call.
      final f1 = cache.getOrFetch(url);
      final f2 = cache.getOrFetch(url);
      gate.complete();

      final results = await Future.wait([f1, f2]);
      expect(networkCalls, equals(1));
      expect(results[0], isNotNull);
      expect(results[1], isNotNull);
      expect(results[0]!.path, equals(results[1]!.path));
      expect(await results[0]!.exists(), isTrue);

      final expectedHash = ArtworkDiskCache.cacheKeyForUrl(url);
      expect(results[0]!.path, endsWith('$expectedHash.img'));

      // Fast sync index hit + subsequent getOrFetch does not hit network.
      final syncFile = cache.getCachedFileIfPresent(url);
      expect(syncFile, isNotNull);
      expect(syncFile!.path, equals(results[0]!.path));

      final secondFetch = await cache.getOrFetch(url);
      expect(secondFetch, isNotNull);
      expect(networkCalls, equals(1));
      expect(await cache.getCacheSizeBytes(), equals(_valid1x1PngBytes.length));

      await cache.clearCache();
      expect(cache.getCachedFileIfPresent(url), isNull);
      expect(await cache.getCacheSizeBytes(), equals(0));
    });

    test('evicts least recently used files when exceeding maxBytes', () async {
      final payloads = <String, Uint8List>{
        'https://example.com/1.png': Uint8List.fromList(List<int>.filled(40, 1)),
        'https://example.com/2.png': Uint8List.fromList(List<int>.filled(40, 2)),
        'https://example.com/3.png': Uint8List.fromList(List<int>.filled(40, 3)),
      };

      final mockClient = MockClient((request) async {
        final bytes = payloads[request.url.toString()];
        if (bytes == null) return http.Response('Not found', 404);
        return http.Response.bytes(bytes, 200);
      });

      final cache = ArtworkDiskCache(
        maxBytes: 90, // holds at most 2 x 40-byte entries
        cacheDirProvider: () async => tempDir,
        httpClient: mockClient,
      );

      final f1 = await cache.getOrFetch('https://example.com/1.png');
      final f2 = await cache.getOrFetch('https://example.com/2.png');
      expect(f1, isNotNull);
      expect(f2, isNotNull);
      expect(await cache.getCacheSizeBytes(), equals(80));

      // Touch entry 1 via cache hit so entry 2 becomes the LRU entry.
      await cache.getOrFetch('https://example.com/1.png');

      // Fetching entry 3 (40 bytes -> total 120 > 90) must evict entry 2, keeping 1 and 3.
      final f3 = await cache.getOrFetch('https://example.com/3.png');
      expect(f3, isNotNull);
      expect(await cache.getCacheSizeBytes(), equals(80));
      expect(await f1!.exists(), isTrue);
      expect(await f2!.exists(), isFalse);
      expect(await f3!.exists(), isTrue);
      expect(cache.getCachedFileIfPresent('https://example.com/2.png'), isNull);
    });

    test('never fires real HTTP calls in FLUTTER_TEST without injected httpClient', () async {
      final cache = ArtworkDiskCache(
        cacheDirProvider: () async => tempDir,
      );

      final result = await cache.getOrFetch('https://127.0.0.1:1/never-called.png');
      expect(result, isNull);
    });
  });

  group('ArtworkImage & AnimatedArtworkSwitcher double-fade fix', () {
    late Directory tempDir;
    late File samplePngFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('pawse_art_widget_test_');
      samplePngFile = File('${tempDir.path}${Platform.pathSeparator}cover.png');
      await samplePngFile.writeAsBytes(_valid1x1PngBytes, flush: true);
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('AnimatedArtworkSwitcher passes enableFrameFade: false to ArtworkImage', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedArtworkSwitcher(
              artworkPath: samplePngFile.path,
              size: 96,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final artworkImage =
          tester.widget<ArtworkImage>(find.byType(ArtworkImage));
      expect(artworkImage.enableFrameFade, isFalse);
      // No second AnimatedOpacity wrapper inside ArtworkImage when enableFrameFade is false.
      expect(
        find.descendant(
          of: find.byType(ArtworkImage),
          matching: find.byType(AnimatedOpacity),
        ),
        findsNothing,
      );
    });

    testWidgets('ArtworkImage enables frame fade by default when standalone', (tester) async {
      final missingFile = '${tempDir.path}${Platform.pathSeparator}missing.png';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArtworkImage(
              artworkPath: missingFile,
              size: 96,
            ),
          ),
        ),
      );
      await tester.pump();

      final artworkImage =
          tester.widget<ArtworkImage>(find.byType(ArtworkImage));
      expect(artworkImage.enableFrameFade, isTrue);
      expect(
        find.descendant(
          of: find.byType(ArtworkImage),
          matching: find.byType(AnimatedOpacity),
        ),
        findsOneWidget,
      );
    });
  });
}
