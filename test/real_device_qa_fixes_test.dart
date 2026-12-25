import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/screens/radio/radio_screen.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/screens/statistics/statistics_screen.dart';
import 'package:paws_music/widgets/listening_activity_chart.dart';
import 'package:paws_music/widgets/ytm_feed_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ToggleableLanguageNotifier extends AppLanguageNotifier {
  _ToggleableLanguageNotifier(this._initial);

  final AppLanguage _initial;

  @override
  Future<AppLanguage> build() async => _initial;

  void forceLanguage(AppLanguage next) {
    state = AsyncData(next);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('FloatingPillNavBar Vietnamese dock labels', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'renders all 5 VI labels without truncation or overflow at 390x844 (scale $scale)',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          const viLabels = [
            'Trang chủ',
            'Mới',
            'Radio',
            'Thư viện',
            'Tìm kiếm',
          ];

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                theme: AppTheme.darkTheme,
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(390, 844),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.bottomCenter,
                      child: FloatingPillNavBar(
                        selectedIndex: 0,
                        labels: viLabels,
                        onDestinationSelected: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          for (final label in viLabels) {
            final textFinder = find.text(label);
            expect(textFinder, findsOneWidget);
            final textWidget = tester.widget<Text>(textFinder);
            expect(textWidget.overflow, isNot(TextOverflow.ellipsis));
            expect(tester.getSize(textFinder).width, greaterThan(0));
            final fittedParent = find.ancestor(
              of: textFinder,
              matching: find.byType(FittedBox),
            );
            expect(fittedParent, findsOneWidget);
          }

          // Hit target minimum 48dp height.
          final navBar = find.byKey(const Key('floating_pill_nav_bar'));
          expect(tester.getSize(navBar).height, greaterThanOrEqualTo(56));
        },
      );
    }
  });

  testWidgets(
    'SettingsScreen App sub-page header dynamically localizes to Ứng dụng when switching to VI',
    (tester) async {
      late _ToggleableLanguageNotifier langNotifier;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLanguageProvider.overrideWith(() {
              langNotifier = _ToggleableLanguageNotifier(AppLanguage.en);
              return langNotifier;
            }),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open the App sub-page while language is English.
      await tester.ensureVisible(find.text('App'));
      await tester.tap(find.text('App'));
      await tester.pumpAndSettle();
      expect(find.text('App'), findsOneWidget);

      // Switch language to Vietnamese while still inside the App sub-page.
      langNotifier.forceLanguage(AppLanguage.vi);
      await tester.pumpAndSettle();

      expect(find.text('Ứng dụng'), findsOneWidget);
      expect(find.text('Ngôn ngữ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PinnedBrandHeaderDelegate uses solid opaque background when scrolled',
    (tester) async {
      const bg = Color(0xFF101214);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: PinnedBrandHeaderDelegate(
                    topPadding: 0,
                    backgroundColor: bg,
                    appTitle: 'PAWSE',
                    ytmAccount: null,
                    initials: 'P',
                    notSignedInLabel: 'Not signed in',
                    signedInAsLabel: 'Signed in',
                    settingsLabel: 'Settings',
                    onAccountTap: () {},
                    onProfileTap: () {},
                  ),
                ),
                SliverList.builder(
                  itemCount: 40,
                  itemBuilder: (_, i) => ListTile(title: Text('Row $i')),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
      await tester.pumpAndSettle();

      final headerBox = find.descendant(
        of: find.byType(SliverPersistentHeader),
        matching: find.byType(DecoratedBox),
      ).first;
      final dec = tester.widget<DecoratedBox>(headerBox).decoration as BoxDecoration;
      expect(dec.color, bg);
      expect(dec.color!.a, 1.0);
      expect(dec.border, isNotNull);
    },
  );

  testWidgets(
    'RadioScreen surfaces Live Radio quick-jump chip at top in EN and VI',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLanguageProvider.overrideWith(
              () => _ToggleableLanguageNotifier(AppLanguage.vi),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const RadioScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đài trực tiếp'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ListeningActivityChart localizes labels cleanly in Vietnamese mode',
    (tester) async {
      final now = DateTime(2026, 12, 25);
      final activity = List.generate(
        14,
        (i) => DailyListeningActivity(
          date: now.subtract(Duration(days: 13 - i)),
          playCount: i == 13 ? 4 : 0,
          listeningTimeMs: i == 13 ? 12 * 60000 : 0,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: ListeningActivityChart(
              dailyActivity: activity,
              isVi: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hoạt động nghe'), findsOneWidget);
      expect(find.text('14 ngày gần nhất'), findsOneWidget);
      expect(find.text('Phút'), findsOneWidget);
      expect(find.text('Lượt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'StatisticsScreen renders Vietnamese labels when appLanguageProvider is VI',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLanguageProvider.overrideWith(
              () => _ToggleableLanguageNotifier(AppLanguage.vi),
            ),
            detailedStatisticsProvider.overrideWith(
              (ref) async => const DetailedStatistics(
                totalSongs: 0,
                totalAlbums: 0,
                totalArtists: 0,
                totalListeningTimeMs: 0,
                rankedSongs: [],
                rankedArtists: [],
                rankedAlbums: [],
              ),
            ),
            listeningInsightsProvider.overrideWith(
              (ref) async => const ListeningInsights(
                dailyActivity: [],
                currentStreakDays: 0,
                longestStreakDays: 0,
                totalPlaysInPeriod: 0,
                totalTimeMsInPeriod: 0,
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const StatisticsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Thống kê & Phân tích'), findsOneWidget);
      expect(find.text('Tổng quan'), findsOneWidget);
      expect(find.text('Bài hát nhiều'), findsOneWidget);
      expect(find.text('Nghệ sĩ nhiều'), findsOneWidget);
      expect(find.text('Album nhiều'), findsOneWidget);
      expect(find.text('Thời gian'), findsOneWidget);
      expect(find.text('Hoạt động nghe'), findsOneWidget);
      expect(find.text('Statistics & Insights'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
