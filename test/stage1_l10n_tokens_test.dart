import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/core/utils/user_friendly_error.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/settings/settings_screen.dart';
import 'package:paws_music/widgets/empty_state_view.dart';
import 'package:paws_music/widgets/error_state_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedInYtmAccountNotifier extends YtmAccountNotifier {
  _SignedInYtmAccountNotifier(this._session);
  final YouTubeAccountSession _session;

  @override
  Future<YouTubeAccountSession?> build() async => _session;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UserFriendlyError', () {
    test('isOffline detects network errors accurately', () {
      expect(
        UserFriendlyError.isOffline(const SocketException('Failed host lookup')),
        isTrue,
      );
      expect(
        UserFriendlyError.isOffline('ClientException with SocketException'),
        isTrue,
      );
      expect(
        UserFriendlyError.isOffline('Network is unreachable (OS Error: errno = 101)'),
        isTrue,
      );
      expect(
        UserFriendlyError.isOffline(const FormatException('bad json')),
        isFalse,
      );
    });

    test('formats typed exceptions in EN and VI without raw prefixes', () {
      final cases = <(Object, String, String)>[
        (
          const SocketException('Failed host lookup: music.youtube.com'),
          'internet connection',
          'kết nối mạng',
        ),
        (
          TimeoutException('Future not completed after 0:00:15'),
          'timed out',
          'Hết thời gian chờ',
        ),
        (
          const HttpException('Connection closed while receiving data'),
          'temporarily unavailable',
          'không phản hồi',
        ),
        (
          const FormatException('Unexpected character at offset 12'),
          'invalid data',
          'không hợp lệ',
        ),
        (
          const YouTubeInnerTubeException('Unauthorized', statusCode: 401),
          'session has expired',
          'hết hạn',
        ),
        (
          const YouTubeInnerTubeException('Expired', isAuthExpired: true),
          'sign in again',
          'đăng nhập lại',
        ),
        (
          const YouTubeInnerTubeException('Forbidden', statusCode: 403),
          'Access denied',
          'từ chối truy cập',
        ),
        (
          const YouTubeInnerTubeException('Rate limit', statusCode: 429),
          'Too many requests',
          'Quá nhiều yêu cầu',
        ),
        (
          const YouTubeInnerTubeException('Internal error', statusCode: 500),
          'temporarily unavailable',
          'không phản hồi',
        ),
        (
          const YouTubeInnerTubeException('Bad gateway', statusCode: 502),
          'temporarily unavailable',
          'không phản hồi',
        ),
      ];

      for (final (error, enNeedle, viNeedle) in cases) {
        final en = UserFriendlyError.format(error, language: AppLanguage.en);
        final vi = UserFriendlyError.format(error, language: AppLanguage.vi);
        expect(en, contains(enNeedle), reason: 'EN for $error');
        expect(vi, contains(viNeedle), reason: 'VI for $error');
        expect(en, isNot(startsWith('Exception:')));
        expect(vi, isNot(startsWith('Exception:')));
      }
    });

    test('never leaks raw stack traces or internal Dart objects', () {
      const stackDump = 'Bad state: oops\n#0 main (package:paws_music/main.dart:12:3)';
      const htmlDump = '<html><body>502 Bad Gateway</body></html>';
      const instanceDump = "Instance of '_ClientSocket'";

      for (final raw in [stackDump, htmlDump, instanceDump]) {
        final en = UserFriendlyError.format(raw, language: AppLanguage.en);
        final vi = UserFriendlyError.format(raw, language: AppLanguage.vi);
        expect(en, isNot(contains('#0')));
        expect(en, isNot(contains('package:')));
        expect(en, isNot(contains('<html>')));
        expect(en, isNot(contains('Instance of')));
        expect(vi, isNot(contains('#0')));
        expect(vi, isNot(contains('<html>')));
      }
    });

    test('preserves clean short human messages and strips Exception prefix', () {
      expect(
        UserFriendlyError.formatMessage(
          'Exception: Playlist is empty',
          language: AppLanguage.en,
        ),
        'Playlist is empty',
      );
      expect(
        UserFriendlyError.formatMessage(
          'Failed to load tracks',
          language: AppLanguage.en,
        ),
        'Failed to load tracks',
      );
    });
  });

  group('AppStrings EN/VI parity', () {
    test('all core and newly added strings are non-empty in EN and VI', () {
      for (final lang in AppLanguage.values) {
        final s = AppStrings.of(lang);
        final values = <String, String>{
          'splashTagline': s.splashTagline,
          'downloadingTrack': s.downloadingTrack,
          'downloadedToLibrary': s.downloadedToLibrary,
          'downloadFailed': s.downloadFailed,
          'radioStartedWithCount': s.radioStartedWithCount,
          'addedToPlaylist': s.addedToPlaylist,
          'undo': s.undo,
          'offlineBanner': s.offlineBanner,
          'ytmLibrarySyncError': s.ytmLibrarySyncError,
          'errorStateTitle': s.errorStateTitle,
          'errorStateRetry': s.errorStateRetry,
          'emptyLibraryTitle': s.emptyLibraryTitle,
          'emptyFavoritesTitle': s.emptyFavoritesTitle,
          'emptyPlaylistsTitle': s.emptyPlaylistsTitle,
          'emptySearchTitle': s.emptySearchTitle,
          'emptyHistoryTitle': s.emptyHistoryTitle,
          'emptyLyricsTitle': s.emptyLyricsTitle,
          'emptyArtistsTitle': s.emptyArtistsTitle,
          'emptyAlbumsTitle': s.emptyAlbumsTitle,
          'listeningStatsTooltip': s.listeningStatsTooltip,
          'addOrScanMusicTooltip': s.addOrScanMusicTooltip,
          'listViewTooltip': s.listViewTooltip,
          'gridViewTooltip': s.gridViewTooltip,
          'sortTooltip': s.sortTooltip,
          'settingsJamTitle': s.settingsJamTitle,
          'settingsJamSubIdle': s.settingsJamSubIdle,
          'settingsJamSubActive': s.settingsJamSubActive,
          'nonDrcTitle': s.nonDrcTitle,
          'nonDrcSub': s.nonDrcSub,
          'sponsorBlockTitle': s.sponsorBlockTitle,
          'sponsorBlockSub': s.sponsorBlockSub,
          'cookieHelperNote': s.cookieHelperNote,
          'preferStudioAudioTitle': s.preferStudioAudioTitle,
          'preferStudioAudioSub': s.preferStudioAudioSub,
          'playlistDeleteTitle': s.playlistDeleteTitle,
          'playlistDeleteConfirm': s.playlistDeleteConfirm,
          'playlistRemoveFromPlaylist': s.playlistRemoveFromPlaylist,
          'crashReportsTitle': s.crashReportsTitle,
          'diagnosticLogsTitle': s.diagnosticLogsTitle,
          'resumePlaybackSub': s.resumePlaybackSub,
          'volumeNormalizationTitle': s.volumeNormalizationTitle,
          'smartQueueTitle': s.smartQueueTitle,
        };

        for (final entry in values.entries) {
          expect(
            entry.value.trim(),
            isNotEmpty,
            reason: '${lang.name}.${entry.key} must not be empty',
          );
        }
      }
    });
  });

  group('EmptyStateView & ErrorStateView localization', () {
    testWidgets('EmptyStateView uses supplied Vietnamese AppStrings', (tester) async {
      final vi = AppStrings.of(AppLanguage.vi);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: EmptyStateView.library(
              strings: vi,
              onAction: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(vi.emptyLibraryTitle), findsOneWidget);
      expect(find.text(vi.emptyLibraryActionAdd), findsOneWidget);
      expect(find.text('No Songs in Library'), findsNothing);
    });

    testWidgets('ErrorStateView sanitizes raw SocketException in VI', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: ErrorStateView(
              message: 'Exception: SocketException: Failed host lookup',
              language: AppLanguage.vi,
              onRetry: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đã xảy ra lỗi'), findsOneWidget);
      expect(find.text('Thử lại'), findsOneWidget);
      expect(find.textContaining('Không có kết nối mạng'), findsOneWidget);
      expect(find.textContaining('SocketException'), findsNothing);
    });
  });

  group('Stage 1 UI checks - SettingsScreen & LibraryScreen', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late AlbumRepository albumRepo;
    late ArtistRepository artistRepo;
    late PlaylistRepository playlistRepo;
    late SettingsRepository settingsRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      albumRepo = AlbumRepository(db);
      artistRepo = ArtistRepository(db);
      playlistRepo = PlaylistRepository(db);
      settingsRepo = SettingsRepository(
        database: db,
        songRepository: songRepo,
        albumRepository: albumRepo,
        artistRepository: artistRepo,
        playlistRepository: playlistRepo,
      );
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'SettingsScreen renders in Vietnamese, 48dp header back target, and zero overflow at 1.5x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final vi = AppStrings.of(AppLanguage.vi);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              albumRepositoryProvider.overrideWithValue(albumRepo),
              artistRepositoryProvider.overrideWithValue(artistRepo),
              playlistRepositoryProvider.overrideWithValue(playlistRepo),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              appStringsProvider.overrideWithValue(vi),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
                child: SettingsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final semantics = tester.ensureSemantics();
        await tester.pump();
        try {
          expect(find.text('Cài đặt'), findsOneWidget);
          expect(find.text('Phát nhạc'), findsOneWidget);

          final backFinder = find.byTooltip(vi.back);
          expect(backFinder, findsOneWidget);
          final backSize = tester.getSize(backFinder);
          expect(backSize.width, greaterThanOrEqualTo(48.0));
          expect(backSize.height, greaterThanOrEqualTo(48.0));
          expect(tester.getSemantics(backFinder).label, vi.back);

          await tester.scrollUntilVisible(find.text('Nghe cùng nhau'), 200);
          expect(find.text('Nghe cùng nhau'), findsOneWidget);
          expect(find.text('Listen Together'), findsNothing);

          await tester.scrollUntilVisible(
            find.text('Pawse ${AppConstants.appVersion}'),
            200,
          );
          expect(find.text('Pawse ${AppConstants.appVersion}'), findsOneWidget);
          expect(find.text('1.6.0'), findsNothing);

          final scrollable = find.byType(Scrollable).first;
          tester.state<ScrollableState>(scrollable).position.jumpTo(0);
          await tester.pumpAndSettle();

          // Open Playback sub-page and confirm Vietnamese localization
          await tester.tap(find.text('Phát nhạc'));
          await tester.pumpAndSettle();
          expect(find.text('Tiếp tục phát'), findsOneWidget);
          expect(find.text('Tự động phát'), findsOneWidget);
          expect(find.text('Resume Playback'), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );

    testWidgets(
      'SettingsScreen YTM Library tile navigates to AppRoutes.library',
      (tester) async {
        final router = GoRouter(
          initialLocation: AppRoutes.settings,
          routes: [
            GoRoute(
              path: AppRoutes.settings,
              builder: (_, _) => const SettingsScreen(),
            ),
            GoRoute(
              path: AppRoutes.library,
              builder: (_, _) => const Scaffold(
                body: Center(child: Text('Library Route Target')),
              ),
            ),
            GoRoute(
              path: AppRoutes.explore,
              builder: (_, _) => const Scaffold(
                body: Center(child: Text('Explore Route Target')),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              albumRepositoryProvider.overrideWithValue(albumRepo),
              artistRepositoryProvider.overrideWithValue(artistRepo),
              playlistRepositoryProvider.overrideWithValue(playlistRepo),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              ytmAccountProvider.overrideWith(
                () => _SignedInYtmAccountNotifier(
                  const YouTubeAccountSession(
                    cookie: 'SAPISID=test; SID=test',
                    accountName: 'Test User',
                  ),
                ),
              ),
            ],
            child: MaterialApp.router(
              theme: AppTheme.darkTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Test User'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('YTM Library'));
        await tester.pumpAndSettle();

        expect(find.text('Library Route Target'), findsOneWidget);
        expect(find.text('Explore Route Target'), findsNothing);
      },
    );

    testWidgets(
      'LibraryScreen renders in Vietnamese with semantic >=48dp icon buttons and zero overflow at 1.5x scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final vi = AppStrings.of(AppLanguage.vi);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              albumRepositoryProvider.overrideWithValue(albumRepo),
              artistRepositoryProvider.overrideWithValue(artistRepo),
              playlistRepositoryProvider.overrideWithValue(playlistRepo),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              appStringsProvider.overrideWithValue(vi),
              permissionsStatusProvider.overrideWith(
                (ref) async => {'audio': true, 'storage': true, 'notification': true},
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
                child: LibraryScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('THƯ VIỆN'), findsOneWidget);
        expect(find.text('Tất cả'), findsOneWidget);
        expect(find.text('Tệp trên máy'), findsOneWidget);
        expect(find.text('Bài hát đã tải xuống'), findsOneWidget);

        for (final label in [
          vi.listeningStatsTooltip,
          vi.addOrScanMusicTooltip,
          vi.listViewTooltip,
          vi.sortTooltip,
        ]) {
          final finder = find.bySemanticsLabel(label);
          expect(finder, findsOneWidget, reason: 'Missing semantics for $label');
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$label width');
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$label height');
        }

        expect(tester.takeException(), isNull);
      },
    );
  });
}
