import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/device/device_tier_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/providers/device_tier_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedAppearanceNotifier extends AppearanceSettingsNotifier {
  _FixedAppearanceNotifier(this._value);

  final AppearanceSettings _value;

  @override
  Future<AppearanceSettings> build() async => _value;
}

class _FixedFasterGlassNotifier extends FasterGlassNotifier {
  _FixedFasterGlassNotifier(this._value);

  final bool _value;

  @override
  Future<bool?> build() async => _value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const viLabels = ['Trang chủ', 'Mới', 'Radio', 'Thư viện', 'Tìm kiếm'];
  const enLabels = ['Home', 'New', 'Radio', 'Library', 'Search'];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpNavBar(
    WidgetTester tester, {
    required Size viewport,
    required List<String> labels,
    required int selectedIndex,
    ValueChanged<int>? onSelected,
    ThemeData? theme,
    AppearanceSettings appearance = const AppearanceSettings(
      useGlassEffect: true,
      glassBlur: 18.0,
      glassOpacity: 0.22,
      reduceMotion: false,
    ),
    bool reduceMotion = false,
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          deviceTierProvider.overrideWith((ref) async => DeviceTier.flagship),
          fasterGlassProvider.overrideWith(() => _FixedFasterGlassNotifier(false)),
          appearanceSettingsProvider
              .overrideWith(() => _FixedAppearanceNotifier(appearance)),
        ],
        child: MaterialApp(
          theme: theme ?? AppTheme.darkTheme,
          home: MediaQuery(
            data: MediaQueryData(
              size: viewport,
              textScaler: TextScaler.linear(textScale),
              disableAnimations: reduceMotion,
            ),
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: FloatingPillNavBar(
                  selectedIndex: selectedIndex,
                  labels: labels,
                  reduceMotion: reduceMotion,
                  onDestinationSelected: onSelected ?? (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('FloatingPillNavBar uniform active indicator geometry', () {
    for (final entry in <({String name, List<String> labels})>[
      (name: 'Vietnamese', labels: viLabels),
      (name: 'English', labels: enLabels),
    ]) {
      for (final viewport in const [Size(360, 800), Size(412, 915)]) {
        testWidgets(
          '${entry.name} 5 tabs keep identical indicator width/height (width >= height, 0 overflow) at ${viewport.width.toInt()}x${viewport.height.toInt()}',
          (tester) async {
            final widths = <double>[];
            final heights = <double>[];

            for (var index = 0; index < appNavigationItems.length; index++) {
              await pumpNavBar(
                tester,
                viewport: viewport,
                labels: entry.labels,
                selectedIndex: index,
              );

              expect(tester.takeException(), isNull);

              final indicatorFinder =
                  find.byKey(FloatingPillNavBar.activeIndicatorKey);
              expect(indicatorFinder, findsOneWidget);

              final indicatorBox =
                  tester.renderObject<RenderBox>(indicatorFinder);
              final indicatorSize = indicatorBox.size;
              widths.add(indicatorSize.width);
              heights.add(indicatorSize.height);

              // Compact pill height (never stretches vertically) and horizontal pill proportion.
              expect(indicatorSize.height, inInclusiveRange(48.0, 64.0));
              expect(
                indicatorSize.width,
                greaterThanOrEqualTo(indicatorSize.height),
                reason:
                    '${entry.name} tab $index (${entry.labels[index]}) indicator '
                    '${indicatorSize.width.toStringAsFixed(2)}x${indicatorSize.height.toStringAsFixed(2)} '
                    'must not be narrower than its height',
              );

              // Active indicator center aligns with the active tab slot center.
              final tabFinder = find.byKey(
                ValueKey('nav_tab_${appNavigationItems[index].route}'),
              );
              expect(tabFinder, findsOneWidget);
              final tabSize = tester.getSize(tabFinder);
              expect(tabSize.width, greaterThanOrEqualTo(48.0));
              expect(tabSize.height, greaterThanOrEqualTo(48.0));

              final indicatorCenter = tester.getCenter(indicatorFinder);
              final tabCenter = tester.getCenter(tabFinder);
              expect(
                (indicatorCenter.dx - tabCenter.dx).abs(),
                lessThanOrEqualTo(0.5),
                reason: 'Indicator should center cleanly on active tab $index',
              );
            }

            final minWidth = widths.reduce(math.min);
            final maxWidth = widths.reduce(math.max);
            final minHeight = heights.reduce(math.min);
            final maxHeight = heights.reduce(math.max);

            expect(
              maxWidth - minWidth,
              lessThanOrEqualTo(0.5),
              reason:
                  'Active indicator widths must be uniform across all 5 tabs: $widths',
            );
            expect(
              maxHeight - minHeight,
              lessThanOrEqualTo(0.5),
              reason:
                  'Active indicator heights must be uniform across all 5 tabs: $heights',
            );
          },
        );
      }
    }

    testWidgets(
      'maintains uniform indicator & 0 overflow at 360x800 with 1.3x textScaler in Vietnamese',
      (tester) async {
        final widths = <double>[];
        final heights = <double>[];
        for (var i = 0; i < viLabels.length; i++) {
          await pumpNavBar(
            tester,
            viewport: const Size(360, 800),
            labels: viLabels,
            selectedIndex: i,
            textScale: 1.3,
          );
          expect(tester.takeException(), isNull);
          final size = tester
              .renderObject<RenderBox>(
                find.byKey(FloatingPillNavBar.activeIndicatorKey),
              )
              .size;
          widths.add(size.width);
          heights.add(size.height);
          expect(size.width, greaterThanOrEqualTo(size.height));
        }
        expect(widths.reduce(math.max) - widths.reduce(math.min),
            lessThanOrEqualTo(0.5));
        expect(heights.reduce(math.max) - heights.reduce(math.min),
            lessThanOrEqualTo(0.5));
      },
    );

    testWidgets(
      'respects Glass ON (1 BackdropFilter), Glass OFF (0), OLED, Light & Reduce Motion (0 + Duration.zero)',
      (tester) async {
        // 1. Glass ON (OLED dark) -> exactly 1 BackdropFilter (outer GlassContainer only)
        await pumpNavBar(
          tester,
          viewport: const Size(412, 915),
          labels: viLabels,
          selectedIndex: 1, // Mới
          theme: AppTheme.oledDarkTheme,
          appearance: const AppearanceSettings(
            useGlassEffect: true,
            usePureBlack: true,
            glassBlur: 20.0,
            glassOpacity: 0.25,
            reduceMotion: false,
          ),
        );
        expect(find.byType(BackdropFilter), findsOneWidget);
        final glassOnSize = tester
            .renderObject<RenderBox>(
              find.byKey(FloatingPillNavBar.activeIndicatorKey),
            )
            .size;
        expect(glassOnSize.width, greaterThanOrEqualTo(glassOnSize.height));

        // 2. Glass OFF (Light theme) -> 0 BackdropFilter, identical indicator size
        await pumpNavBar(
          tester,
          viewport: const Size(412, 915),
          labels: viLabels,
          selectedIndex: 1,
          theme: AppTheme.lightTheme,
          appearance: const AppearanceSettings(
            useGlassEffect: false,
            glassBlur: 20.0,
            glassOpacity: 0.25,
          ),
        );
        expect(find.byType(BackdropFilter), findsNothing);
        final glassOffSize = tester
            .renderObject<RenderBox>(
              find.byKey(FloatingPillNavBar.activeIndicatorKey),
            )
            .size;
        expect((glassOffSize.width - glassOnSize.width).abs(),
            lessThanOrEqualTo(0.5));
        expect((glassOffSize.height - glassOnSize.height).abs(),
            lessThanOrEqualTo(0.5));

        // 3. Reduce Motion = true -> 0 BackdropFilter & Duration.zero snap
        await pumpNavBar(
          tester,
          viewport: const Size(412, 915),
          labels: viLabels,
          selectedIndex: 2, // Radio
          appearance: const AppearanceSettings(
            useGlassEffect: true,
            glassBlur: 20.0,
            glassOpacity: 0.25,
            reduceMotion: true,
          ),
          reduceMotion: true,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        final positioned = tester.widget<AnimatedPositionedDirectional>(
          find.byType(AnimatedPositionedDirectional),
        );
        expect(positioned.duration, Duration.zero);
        final rmSize = tester
            .renderObject<RenderBox>(
              find.byKey(FloatingPillNavBar.activeIndicatorKey),
            )
            .size;
        expect((rmSize.width - glassOnSize.width).abs(), lessThanOrEqualTo(0.5));
        expect(
            (rmSize.height - glassOnSize.height).abs(), lessThanOrEqualTo(0.5));
      },
    );

    testWidgets(
      'keeps constant width/height mid-transition and after settle when tapping across all 5 VI tabs',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var selected = 0;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              deviceTierProvider
                  .overrideWith((ref) async => DeviceTier.flagship),
              fasterGlassProvider
                  .overrideWith(() => _FixedFasterGlassNotifier(false)),
              appearanceSettingsProvider.overrideWith(
                () => _FixedAppearanceNotifier(
                  const AppearanceSettings(
                    useGlassEffect: true,
                    glassBlur: 18.0,
                    glassOpacity: 0.22,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: Scaffold(
                body: Align(
                  alignment: Alignment.bottomCenter,
                  child: StatefulBuilder(
                    builder: (ctx, setState) => FloatingPillNavBar(
                      selectedIndex: selected,
                      labels: viLabels,
                      onDestinationSelected: (idx) =>
                          setState(() => selected = idx),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final baseline = tester
            .renderObject<RenderBox>(
              find.byKey(FloatingPillNavBar.activeIndicatorKey),
            )
            .size;

        for (var i = 1; i < appNavigationItems.length; i++) {
          await tester.tap(
            find.byKey(ValueKey('nav_tab_${appNavigationItems[i].route}')),
          );
          // Mid-transition check (110ms into 220ms glide)
          await tester.pump(const Duration(milliseconds: 110));
          final midSize = tester
              .renderObject<RenderBox>(
                find.byKey(FloatingPillNavBar.activeIndicatorKey),
              )
              .size;
          expect((midSize.width - baseline.width).abs(),
              lessThanOrEqualTo(0.01));
          expect((midSize.height - baseline.height).abs(),
              lessThanOrEqualTo(0.01));

          // Post-settle check
          await tester.pumpAndSettle();
          final settledSize = tester
              .renderObject<RenderBox>(
                find.byKey(FloatingPillNavBar.activeIndicatorKey),
              )
              .size;
          expect((settledSize.width - baseline.width).abs(),
              lessThanOrEqualTo(0.01));
          expect((settledSize.height - baseline.height).abs(),
              lessThanOrEqualTo(0.01));
        }
      },
    );
  });
}
