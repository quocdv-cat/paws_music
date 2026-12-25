import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/widgets/glass_container.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppearanceNotifier extends AppearanceSettingsNotifier {
  _FakeAppearanceNotifier(this._settings);

  final AppearanceSettings _settings;

  @override
  Future<AppearanceSettings> build() async => _settings;
}

class _FakeFasterGlassNotifier extends FasterGlassNotifier {
  _FakeFasterGlassNotifier(this._mode);

  final bool? _mode;

  @override
  Future<bool?> build() async => _mode;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DeviceTierService.classifyTier', () {
    test('classifies flagship Snapdragon, Dimensity, Tensor, and Exynos SoCs',
        () {
      expect(
        DeviceTierService.classifyTier(
          socModel: 'SM8650',
          hardware: 'qcom',
          board: 'pineapple',
          sdkInt: 34,
          totalRamMb: 12000,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'MT6991',
          hardware: 'mt6991',
          board: 'k6991v1',
          sdkInt: 35,
          totalRamMb: 16000,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'MT6983',
          hardware: 'mt6983',
          board: '',
          sdkInt: 33,
          totalRamMb: 8192,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'GS301',
          hardware: 'zuma',
          board: 'shiba',
          sdkInt: 34,
          totalRamMb: 8000,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'Google Tensor G4',
          hardware: 'zumapro',
          board: 'tokay',
          sdkInt: 35,
          totalRamMb: 12000,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 's5e9945',
          hardware: 'exynos',
          board: 'e9945',
          sdkInt: 34,
          totalRamMb: 8192,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: '',
          hardware: 'qcom',
          board: 'kalama',
          sdkInt: 33,
          totalRamMb: 6000,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'sun',
          hardware: 'qcom',
          board: '',
          sdkInt: 35,
          totalRamMb: 12000,
        ),
        DeviceTier.flagship,
      );
      // 6GB flagship SoC (Pixel 6a Tensor reports ~5589 MB usable RAM)
      expect(
        DeviceTierService.classifyTier(
          socModel: 'Tensor',
          hardware: 'bluejay',
          board: 'bluejay',
          sdkInt: 37,
          totalRamMb: 5589,
        ),
        DeviceTier.flagship,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'canoe',
          hardware: 'qcom',
          board: '',
          sdkInt: 36,
          totalRamMb: 12000,
        ),
        DeviceTier.flagship,
      );
    });

    test('classifies midRange including Active_3 Helio / 4GB Android 10', () {
      expect(
        DeviceTierService.classifyTier(
          socModel: '',
          hardware: 'mt6771',
          board: 'Active_3',
          sdkInt: 29,
          totalRamMb: 4096,
        ),
        DeviceTier.midRange,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'SM7325',
          hardware: 'qcom',
          board: 'lahaina',
          sdkInt: 33,
          totalRamMb: 8192,
        ),
        DeviceTier.midRange,
      );
      // Flagship SoC with < 5200MB RAM stays midRange
      expect(
        DeviceTierService.classifyTier(
          socModel: 'SM8650',
          hardware: 'qcom',
          board: 'pineapple',
          sdkInt: 34,
          totalRamMb: 5000,
        ),
        DeviceTier.midRange,
      );
      // Guard against substring false positive on "SUN"
      expect(
        DeviceTierService.classifyTier(
          socModel: 'SAMSUNG',
          hardware: 'sunny',
          board: 'sunfish',
          sdkInt: 33,
          totalRamMb: 8192,
        ),
        DeviceTier.midRange,
      );
    });

    test('classifies lowEnd devices by RAM or SDK level', () {
      expect(
        DeviceTierService.classifyTier(
          socModel: 'MT6762',
          hardware: 'mt6762',
          board: 'entry',
          sdkInt: 30,
          totalRamMb: 2048,
        ),
        DeviceTier.lowEnd,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'SM6115',
          hardware: 'qcom',
          board: 'bengal',
          sdkInt: 31,
          totalRamMb: 3599,
        ),
        DeviceTier.lowEnd,
      );
      expect(
        DeviceTierService.classifyTier(
          socModel: 'SM8450',
          hardware: 'qcom',
          board: 'taro',
          sdkInt: 26,
          totalRamMb: 8192,
        ),
        DeviceTier.lowEnd,
      );
    });

    test('reads device and audio output info via MethodChannel with fallbacks',
        () async {
      const channel = MethodChannel(DeviceTierService.channelName);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'getDeviceInfo':
            return <String, dynamic>{
              'socModel': 'SM8650',
              'hardware': 'qcom',
              'board': 'pineapple',
              'sdkInt': 34,
              'totalRamMb': 12288,
              'manufacturer': 'Test',
              'model': 'Flagship',
            };
          case 'getAudioOutputInfo':
            return <String, dynamic>{
              'outputKey': 'bluetooth:AirPods_Pro',
              'isBluetooth': true,
              'estimatedLatencyMs': 150,
            };
          default:
            return null;
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      const service = DeviceTierService();
      expect(await service.detectTier(), DeviceTier.flagship);

      final output = await service.getAudioOutputInfo();
      expect(output.outputKey, 'bluetooth:AirPods_Pro');
      expect(output.isBluetooth, isTrue);
      expect(output.estimatedLatencyMs, 150);

      messenger.setMockMethodCallHandler(channel, null);
      expect(await service.getDeviceInfo(), DeviceInfo.fallback);
      expect(await service.getAudioOutputInfo(), AudioOutputInfo.speaker);
      expect(await service.detectTier(), DeviceTier.midRange);
    });
  });

  group('fasterGlassProvider & shouldUseFasterGlassProvider', () {
    test('defaults to auto and persists true / false / null overrides',
        () async {
      final container = ProviderContainer(
        overrides: [
          deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
        ],
      );
      addTearDown(container.dispose);

      // Resolve async providers
      expect(await container.read(deviceTierProvider.future),
          DeviceTier.flagship);
      expect(await container.read(fasterGlassProvider.future), isNull);
      expect(container.read(shouldUseFasterGlassProvider), isFalse);

      // Force true
      await container.read(fasterGlassProvider.notifier).setMode(true);
      expect(container.read(fasterGlassProvider).value, isTrue);
      expect(container.read(shouldUseFasterGlassProvider), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(kFasterGlassModeKey), isTrue);

      // Force false
      await container.read(fasterGlassProvider.notifier).setMode(false);
      expect(container.read(fasterGlassProvider).value, isFalse);
      expect(container.read(shouldUseFasterGlassProvider), isFalse);
      expect(prefs.getBool(kFasterGlassModeKey), isFalse);

      // Reset to auto (null)
      await container.read(fasterGlassProvider.notifier).setMode(null);
      expect(container.read(fasterGlassProvider).value, isNull);
      expect(container.read(shouldUseFasterGlassProvider), isFalse);
      expect(prefs.containsKey(kFasterGlassModeKey), isFalse);
    });

    test('auto mode enables faster glass on midRange and lowEnd only',
        () async {
      for (final entry in <DeviceTier, bool>{
        DeviceTier.flagship: false,
        DeviceTier.midRange: true,
        DeviceTier.lowEnd: true,
      }.entries) {
        final container = ProviderContainer(
          overrides: [
            deviceTierProvider.overrideWith((ref) async => entry.key),
            fasterGlassProvider.overrideWith(() => _FakeFasterGlassNotifier(null)),
          ],
        );
        addTearDown(container.dispose);

        await container.read(deviceTierProvider.future);
        await container.read(fasterGlassProvider.future);
        expect(
          container.read(shouldUseFasterGlassProvider),
          entry.value,
          reason: 'Expected ${entry.value} for ${entry.key}',
        );
      }
    });

    test('forced false overrides midRange auto faster glass', () async {
      final container = ProviderContainer(
        overrides: [
          deviceTierProvider.overrideWith((ref) async => DeviceTier.midRange),
          fasterGlassProvider.overrideWith(() => _FakeFasterGlassNotifier(false)),
        ],
      );
      addTearDown(container.dispose);

      await container.read(deviceTierProvider.future);
      await container.read(fasterGlassProvider.future);
      expect(container.read(shouldUseFasterGlassProvider), isFalse);
    });
  });

  group('Adaptive GlassContainer', () {
    Widget buildGlass({
      required DeviceTier tier,
      bool? fasterGlassOverride,
      bool freezeDuringMotion = false,
      double glassBlur = 24.0,
      bool useGlassEffect = true,
    }) {
      return ProviderScope(
        overrides: [
          deviceTierProvider.overrideWith((ref) async => tier),
          fasterGlassProvider.overrideWith(
            () => _FakeFasterGlassNotifier(fasterGlassOverride),
          ),
          appearanceSettingsProvider.overrideWith(
            () => _FakeAppearanceNotifier(
              AppearanceSettings(
                useGlassEffect: useGlassEffect,
                glassBlur: glassBlur,
                glassOpacity: 0.18,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: Center(
              child: GlassContainer(
                freezeDuringMotion: freezeDuringMotion,
                padding: const EdgeInsets.all(16),
                child: const Text('Adaptive Glass'),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('works inside a plain ProviderScope without overrides',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const Scaffold(
              body: GlassContainer(
                child: Text('Plain Scope'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Plain Scope'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('skips BackdropFilter when freezeDuringMotion is true',
        (tester) async {
      await tester.pumpWidget(
        buildGlass(
          tier: DeviceTier.flagship,
          freezeDuringMotion: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      final container =
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.gradient, isA<LinearGradient>());
      final border = decoration.border as Border;
      expect(border.top.width, 1.0);
    });

    testWidgets('skips BackdropFilter on lowEnd tier with 1px specular border',
        (tester) async {
      await tester.pumpWidget(
        buildGlass(tier: DeviceTier.lowEnd),
      );
      await tester.pumpAndSettle();

      expect(find.byType(BackdropFilter), findsNothing);
      final container =
          tester.widget<AnimatedContainer>(find.byType(AnimatedContainer));
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.gradient, isA<LinearGradient>());
      final border = decoration.border as Border;
      expect(border.top.width, 1.0);
    });

    testWidgets('caps BackdropFilter sigma to <= 12.0 on midRange tier',
        (tester) async {
      await tester.pumpWidget(
        buildGlass(tier: DeviceTier.midRange, glassBlur: 24.0),
      );
      await tester.pumpAndSettle();

      final filter =
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter;
      expect(
        filter,
        ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0, tileMode: TileMode.clamp),
      );
    });

    testWidgets('preserves full BackdropFilter sigma on flagship tier',
        (tester) async {
      await tester.pumpWidget(
        buildGlass(tier: DeviceTier.flagship, glassBlur: 24.0),
      );
      await tester.pumpAndSettle();

      final filter =
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter;
      expect(
        filter,
        ImageFilter.blur(sigmaX: 24.0, sigmaY: 24.0, tileMode: TileMode.clamp),
      );
    });

    testWidgets('respects forced full blur override on midRange tier',
        (tester) async {
      await tester.pumpWidget(
        buildGlass(
          tier: DeviceTier.midRange,
          fasterGlassOverride: false,
          glassBlur: 24.0,
        ),
      );
      await tester.pumpAndSettle();

      final filter =
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter;
      expect(
        filter,
        ImageFilter.blur(sigmaX: 24.0, sigmaY: 24.0, tileMode: TileMode.clamp),
      );
    });

    testWidgets('respects forced faster glass override on flagship tier',
        (tester) async {
      await tester.pumpWidget(
        buildGlass(
          tier: DeviceTier.flagship,
          fasterGlassOverride: true,
          glassBlur: 24.0,
        ),
      );
      await tester.pumpAndSettle();

      final filter =
          tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter;
      expect(
        filter,
        ImageFilter.blur(sigmaX: 12.0, sigmaY: 12.0, tileMode: TileMode.clamp),
      );
    });
  });
}
