import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/core/services/update/android_update_bridge.dart';
import 'package:paws_music/core/services/update/update_models.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/music_library_provider.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/playlists/add_song_to_playlist_sheet.dart';

import 'helpers/fake_file_picker.dart';

Song _makeSong({
  required String id,
  required String title,
  String artist = 'Test Artist',
  String album = 'Test Album',
  required String filePath,
  int duration = 180000,
  DateTime? dateAdded,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: artist,
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: filePath,
    fileName: p.basename(filePath),
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4096,
    artworkPath: null,
    dateAdded: dateAdded ?? DateTime(2026, 1, 1),
    lastPlayed: null,
    playCount: 0,
    isFavorite: false,
  );
}

class _ControlledPaginatedSongsNotifier extends PaginatedLibrarySongsNotifier {
  _ControlledPaginatedSongsNotifier(this._initialState);

  final PaginatedSongsState _initialState;
  int loadMoreCalls = 0;

  @override
  PaginatedSongsState build() => _initialState;

  @override
  Future<void> loadMore() async {
    loadMoreCalls++;
  }
}

class _CustomSearchSongRepository extends SongRepository {
  _CustomSearchSongRepository(super.database, this._onSearch);

  final Future<List<Song>> Function(String query) _onSearch;

  @override
  Future<List<Song>> searchSongsPage({
    required String query,
    required int limit,
    required int offset,
    String sortBy = 'title',
    bool ascending = true,
  }) {
    return _onSearch(query);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1-6(C): invalidateLibrarySongLists refreshes all 6 library providers', () {
    late AppDatabase db;
    late SongRepository songRepo;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'invalidates librarySongs, paginatedLibrarySongs, localSongCount, downloadedSongs, downloadedSongCount, and downloadedSongIds after DB insert, edit, and delete',
      (tester) async {
        final local1 = _makeSong(
          id: 'song_local_1',
          title: 'Initial Local Track',
          filePath: '/storage/emulated/0/Music/local1.mp3',
          dateAdded: DateTime(2026, 1, 1),
        );
        final dl1 = _makeSong(
          id: 'local_ytm_dl1',
          title: 'Downloaded Track One',
          filePath: '/data/user/0/app/downloads/dl1.m4a',
          dateAdded: DateTime(2026, 1, 2),
        );
        await songRepo.upsertSongs([local1, dl1]);

        late WidgetRef capturedRef;
        List<Song>? seenLibrarySongs;
        PaginatedSongsState? seenPaginated;
        int? seenLocalCount;
        List<Song>? seenDownloadedSongs;
        int? seenDownloadedCount;
        Set<String>? seenDownloadedIds;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) {
                  capturedRef = ref;
                  seenLibrarySongs = ref.watch(librarySongsProvider).asData?.value;
                  seenPaginated = ref.watch(paginatedLibrarySongsProvider);
                  seenLocalCount = ref.watch(localSongCountProvider).asData?.value;
                  seenDownloadedSongs =
                      ref.watch(downloadedSongsProvider).asData?.value;
                  seenDownloadedCount =
                      ref.watch(downloadedSongCountProvider).asData?.value;
                  seenDownloadedIds =
                      ref.watch(downloadedSongIdsProvider).asData?.value;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(seenLibrarySongs?.length, 2);
        expect(seenPaginated?.songs.length, 2);
        expect(seenPaginated?.totalCount, 2);
        expect(seenLocalCount, 1);
        expect(seenDownloadedSongs?.map((s) => s.id).toList(), ['local_ytm_dl1']);
        expect(seenDownloadedCount, 1);
        expect(seenDownloadedIds, {'local_ytm_dl1'});

        // Mutate DB: insert 1 new local song + 1 new downloaded song + edit title of local1.
        await songRepo.upsertSongs([
          _makeSong(
            id: 'song_local_2',
            title: 'Second Local Track',
            filePath: '/storage/emulated/0/Music/local2.mp3',
            dateAdded: DateTime(2026, 1, 3),
          ),
          _makeSong(
            id: 'local_ytm_dl2',
            title: 'Downloaded Track Two',
            filePath: '/data/user/0/app/downloads/dl2.m4a',
            dateAdded: DateTime(2026, 1, 4),
          ),
        ]);
        await songRepo.updateSongMetadata(
          id: 'song_local_1',
          title: 'Renamed Local Track',
          artist: 'Test Artist',
          album: 'Test Album',
        );

        invalidateLibrarySongLists(capturedRef);
        await tester.pumpAndSettle();

        expect(seenLibrarySongs?.length, 4);
        expect(
          seenLibrarySongs?.any((s) => s.title == 'Renamed Local Track'),
          isTrue,
        );
        expect(seenPaginated?.songs.length, 4);
        expect(seenPaginated?.totalCount, 4);
        expect(
          seenPaginated?.songs.any((s) => s.title == 'Renamed Local Track'),
          isTrue,
        );
        expect(seenLocalCount, 2);
        expect(
          seenDownloadedSongs?.map((s) => s.id).toSet(),
          {'local_ytm_dl1', 'local_ytm_dl2'},
        );
        expect(seenDownloadedCount, 2);
        expect(seenDownloadedIds, {'local_ytm_dl1', 'local_ytm_dl2'});

        // Mutate DB: delete one local and one downloaded track, then invalidate again.
        await tester.runAsync(() async {
          await songRepo.deleteSong('song_local_2');
          await songRepo.deleteSong('local_ytm_dl1');
        });

        invalidateLibrarySongLists(capturedRef);
        await tester.pumpAndSettle();

        expect(seenLibrarySongs?.length, 2);
        expect(seenPaginated?.songs.length, 2);
        expect(seenPaginated?.totalCount, 2);
        expect(seenLocalCount, 1);
        expect(seenDownloadedSongs?.map((s) => s.id).toList(), ['local_ytm_dl2']);
        expect(seenDownloadedCount, 1);
        expect(seenDownloadedIds, {'local_ytm_dl2'});
      },
    );
  });

  group('AddSongToPlaylistSheet widget coverage', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late PlaylistRepository playlistRepo;

    setUp(() {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      playlistRepo = PlaylistRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    testWidgets(
      'renders songs, marks existing members with check, adds song to DB, invalidates playlist providers, and shows SnackBar',
      (tester) async {
        final s1 = _makeSong(
          id: 's1',
          title: 'Already Added Song',
          artist: 'Artist A',
          filePath: '/music/s1.mp3',
          dateAdded: DateTime(2026, 1, 3),
        );
        final s2 = _makeSong(
          id: 's2',
          title: 'Fresh Jazz Song',
          artist: 'Miles Trio',
          filePath: '/music/s2.mp3',
          dateAdded: DateTime(2026, 1, 2),
        );
        final s3 = _makeSong(
          id: 's3',
          title: 'Rock Anthem',
          artist: 'The Stones',
          filePath: '/music/s3.mp3',
          dateAdded: DateTime(2026, 1, 1),
        );
        await songRepo.upsertSongs([s1, s2, s3]);
        final playlistId = await playlistRepo.createPlaylist(name: 'Focus Mix');
        await playlistRepo.addSongToPlaylist(playlistId, s1.id);

        PlaylistWithSongs? observedPlaylist;
        List<PlaylistData>? observedPlaylists;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Stack(
                  children: [
                    Consumer(
                      builder: (context, ref, _) {
                        observedPlaylist = ref
                            .watch(playlistWithSongsProvider(playlistId))
                            .asData
                            ?.value;
                        observedPlaylists =
                            ref.watch(playlistsProvider).asData?.value;
                        return const SizedBox.shrink();
                      },
                    ),
                    AddSongToPlaylistSheet(
                      playlistId: playlistId,
                      addedSongIds: [s1.id],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Add Songs'), findsOneWidget);
        expect(find.text('Already Added Song'), findsOneWidget);
        expect(find.text('Fresh Jazz Song'), findsOneWidget);
        expect(find.text('Rock Anthem'), findsOneWidget);
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(find.byIcon(Icons.add_circle_outline), findsNWidgets(2));
        expect(observedPlaylist?.songs.map((s) => s.id).toList(), [s1.id]);
        expect(observedPlaylists?.length, 1);

        // Tap the add button on Fresh Jazz Song.
        final jazzTile = find.ancestor(
          of: find.text('Fresh Jazz Song'),
          matching: find.byType(ListTile),
        );
        final addButton = find.descendant(
          of: jazzTile,
          matching: find.byIcon(Icons.add_circle_outline),
        );
        await tester.tap(addButton);
        await tester.pumpAndSettle();

        expect(find.byIcon(Icons.check), findsNWidgets(2));
        expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
        expect(find.text('Added Fresh Jazz Song to playlist'), findsOneWidget);
        expect(observedPlaylist?.songs.map((s) => s.id).toList(), [s1.id, s2.id]);

        final persisted = await playlistRepo.getPlaylistWithSongs(playlistId);
        expect(persisted?.songs.map((s) => s.id).toList(), [s1.id, s2.id]);
      },
    );

    testWidgets(
      'supports search filtering, empty search state, adding from search results, and close button pop',
      (tester) async {
        final s1 = _makeSong(
          id: 's1',
          title: 'Ambient Rain',
          artist: 'LoFi Lab',
          filePath: '/music/s1.mp3',
        );
        final s2 = _makeSong(
          id: 's2',
          title: 'Midnight Synth',
          artist: 'Neon Wave',
          filePath: '/music/s2.mp3',
        );
        await songRepo.upsertSongs([s1, s2]);
        final playlistId = await playlistRepo.createPlaylist(name: 'Night Drive');

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () {
                      showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => AddSongToPlaylistSheet(
                          playlistId: playlistId,
                          addedSongIds: const [],
                        ),
                      );
                    },
                    child: const Text('Open Sheet'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Sheet'));
        await tester.pumpAndSettle();

        // Filter by artist/title via search TextField.
        await tester.enterText(find.byType(TextField), 'Synth');
        await tester.pumpAndSettle();

        expect(find.text('Midnight Synth'), findsOneWidget);
        expect(find.text('Ambient Rain'), findsNothing);

        // Add directly from search result list.
        await tester.tap(find.byIcon(Icons.add_circle_outline));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check), findsOneWidget);

        // Non-matching query displays empty state.
        await tester.enterText(find.byType(TextField), 'no-match-xyz');
        await tester.pumpAndSettle();
        expect(find.text('No songs found'), findsOneWidget);

        // Tap close icon -> dismisses modal sheet.
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(find.byType(AddSongToPlaylistSheet), findsNothing);

        final persisted = await playlistRepo.getPlaylistWithSongs(playlistId);
        expect(persisted?.songs.map((s) => s.id).toList(), [s2.id]);
      },
    );

    testWidgets('shows empty state when library has no songs', (tester) async {
      final playlistId = await playlistRepo.createPlaylist(name: 'Empty');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AddSongToPlaylistSheet(
                playlistId: playlistId,
                addedSongIds: const [],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No songs found'), findsOneWidget);
    });

    testWidgets(
      'handles initial loading, paginated error, loadMore scroll trigger, and search waiting/error states',
      (tester) async {
        // 1. Initial loading spinner when paginatedState.isLoadingInitial && songs.isEmpty.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope-loading'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              paginatedLibrarySongsProvider.overrideWith(
                () => _ControlledPaginatedSongsNotifier(
                  const PaginatedSongsState(isLoadingInitial: true),
                ),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: AddSongToPlaylistSheet(
                  playlistId: 'pl-loading',
                  addedSongIds: [],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // 2. Error state when paginatedState.error != null && songs.isEmpty.
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope-error'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              paginatedLibrarySongsProvider.overrideWith(
                () => _ControlledPaginatedSongsNotifier(
                  const PaginatedSongsState(error: 'Database offline'),
                ),
              ),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: AddSongToPlaylistSheet(
                  playlistId: 'pl-error',
                  addedSongIds: [],
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Error: Database offline'), findsOneWidget);

        // 3. Scroll-triggered loadMore + isLoadingMore trailing spinner + search waiting & error.
        final manySongs = List.generate(
          25,
          (i) => _makeSong(
            id: 'bulk_$i',
            title: 'Bulk Track $i',
            filePath: '/music/bulk_$i.mp3',
          ),
        );
        final controlledNotifier = _ControlledPaginatedSongsNotifier(
          PaginatedSongsState(
            songs: manySongs,
            totalCount: 50,
            hasMore: true,
            isLoadingMore: true,
          ),
        );
        final searchCompleter = Completer<List<Song>>();
        final customSongRepo = _CustomSearchSongRepository(
          db,
          (_) => searchCompleter.future,
        );

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey('scope-scroll'),
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(customSongRepo),
              paginatedLibrarySongsProvider.overrideWith(() => controlledNotifier),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: AddSongToPlaylistSheet(
                  playlistId: 'pl-scroll',
                  addedSongIds: [],
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Scroll down to near bottom -> triggers loadMore() and reveals trailing spinner.
        await tester.drag(find.byType(ListView), const Offset(0, -1800));
        await tester.pump();
        expect(controlledNotifier.loadMoreCalls, greaterThan(0));
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Enter search query -> displays waiting spinner while FutureBuilder is pending.
        await tester.enterText(find.byType(TextField), 'boom');
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Complete search future with error -> displays error message cleanly.
        searchCompleter.completeError(Exception('Search SQL error'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Error: Exception: Search SQL error'), findsOneWidget);
      },
    );
  });

  group('MethodChannelAndroidUpdateBridge coverage (happy & fail-closed paths)', () {
    const channel = MethodChannel('com.example.paws_music/app_updater');
    final recordedCalls = <MethodCall>[];

    tearDown(() {
      recordedCalls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('non-Android mode returns safe fail-closed defaults without invoking MethodChannel',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        return null;
      });

      const bridge = MethodChannelAndroidUpdateBridge(isAndroidOverride: false);

      await expectLater(
        bridge.getAppInfo(),
        throwsA(isA<AppVersionUnavailableException>()),
      );
      expect(await bridge.canRequestPackageInstalls(), isTrue);
      expect(await bridge.openUnknownSourcesSettings(), isFalse);
      expect(await bridge.getAvailableStorageBytes('/tmp/updates'), isNull);

      final verification = await bridge.verifyApkPackage('/tmp/updates/app.apk');
      expect(verification.isValid, isFalse);
      expect(verification.packageNameMatches, isFalse);
      expect(verification.signatureCompatible, isFalse);
      expect(verification.errorReason, contains('only supported on Android'));

      expect(await bridge.installApk('/tmp/updates/app.apk'), isFalse);
      expect(recordedCalls, isEmpty);
    });

    test('Android happy paths invoke expected methods, pass arguments, and parse responses',
        () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        recordedCalls.add(call);
        switch (call.method) {
          case 'getAppInfo':
            return <Object?, Object?>{
              'packageName': '  com.example.paws_music  ',
              'versionName': ' 2.0.4 ',
              'versionCode': 4025.0,
            };
          case 'canRequestPackageInstalls':
            return true;
          case 'openUnknownSourcesSettings':
            return true;
          case 'getAvailableStorageBytes':
            return 1073741824.0;
          case 'verifyApkPackage':
            return <Object?, Object?>{
              'isValid': true,
              'packageName': 'com.example.paws_music',
              'versionCode': 4026,
              'versionName': '2.0.5',
              'packageNameMatches': true,
              'signatureCompatible': true,
              'errorReason': null,
            };
          case 'installApk':
            return true;
          default:
            return null;
        }
      });

      const bridge = MethodChannelAndroidUpdateBridge(isAndroidOverride: true);

      final info = await bridge.getAppInfo();
      expect(info.packageName, 'com.example.paws_music');
      expect(info.versionName, '2.0.4');
      expect(info.versionCode, 4025);

      expect(await bridge.canRequestPackageInstalls(), isTrue);
      expect(await bridge.openUnknownSourcesSettings(), isTrue);
      expect(
        await bridge.getAvailableStorageBytes('/data/cache/updates'),
        1073741824,
      );

      final verify = await bridge.verifyApkPackage('/data/cache/updates/v205.apk');
      expect(verify.isValid, isTrue);
      expect(verify.packageName, 'com.example.paws_music');
      expect(verify.versionCode, 4026);
      expect(verify.versionName, '2.0.5');
      expect(verify.packageNameMatches, isTrue);
      expect(verify.signatureCompatible, isTrue);

      expect(await bridge.installApk('/data/cache/updates/v205.apk'), isTrue);

      expect(
        recordedCalls.map((c) => c.method).toList(),
        [
          'getAppInfo',
          'canRequestPackageInstalls',
          'openUnknownSourcesSettings',
          'getAvailableStorageBytes',
          'verifyApkPackage',
          'installApk',
        ],
      );
      expect(recordedCalls[3].arguments, {'path': '/data/cache/updates'});
      expect(
        recordedCalls[4].arguments,
        {'apkPath': '/data/cache/updates/v205.apk'},
      );
      expect(
        recordedCalls[5].arguments,
        {'apkPath': '/data/cache/updates/v205.apk'},
      );
    });

    test('Android fail-closed handling covers null responses, incomplete metadata, and PlatformException',
        () async {
      const bridge = MethodChannelAndroidUpdateBridge(isAndroidOverride: true);

      // 1. Null responses across all 6 methods.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => null);

      await expectLater(
        bridge.getAppInfo(),
        throwsA(
          isA<AppVersionUnavailableException>().having(
            (e) => e.message,
            'message',
            contains('empty application version metadata'),
          ),
        ),
      );
      expect(await bridge.canRequestPackageInstalls(), isFalse);
      expect(await bridge.openUnknownSourcesSettings(), isFalse);
      expect(await bridge.getAvailableStorageBytes('/cache'), isNull);

      final nullVerify = await bridge.verifyApkPackage('/cache/a.apk');
      expect(nullVerify.isValid, isFalse);
      expect(nullVerify.errorReason, 'Empty verification response from Android');
      expect(await bridge.installApk('/cache/a.apk'), isFalse);

      // 2. Incomplete app info (blank packageName / versionName / versionCode <= 0).
      for (final badPayload in <Map<Object?, Object?>>[
        {'packageName': '   ', 'versionName': '2.0.4', 'versionCode': 4025},
        {'packageName': 'com.example.paws_music', 'versionName': '', 'versionCode': 4025},
        {'packageName': 'com.example.paws_music', 'versionName': '2.0.4', 'versionCode': 0},
      ]) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => badPayload);
        await expectLater(
          bridge.getAppInfo(),
          throwsA(
            isA<AppVersionUnavailableException>().having(
              (e) => e.message,
              'message',
              contains('incomplete application version metadata'),
            ),
          ),
        );
      }

      // 3. PlatformException across all 6 methods.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: 'BRIDGE_FAILED',
          message: 'Simulated failure on ${call.method}',
        );
      });

      await expectLater(
        bridge.getAppInfo(),
        throwsA(
          isA<AppVersionUnavailableException>().having(
            (e) => e.message,
            'message',
            contains('BRIDGE_FAILED'),
          ),
        ),
      );
      expect(await bridge.canRequestPackageInstalls(), isFalse);
      expect(await bridge.openUnknownSourcesSettings(), isFalse);
      expect(await bridge.getAvailableStorageBytes('/cache'), isNull);

      final errorVerify = await bridge.verifyApkPackage('/cache/a.apk');
      expect(errorVerify.isValid, isFalse);
      expect(errorVerify.packageNameMatches, isFalse);
      expect(errorVerify.signatureCompatible, isFalse);
      expect(errorVerify.errorReason, contains('BRIDGE_FAILED'));

      // installApk intentionally propagates PlatformException so caller handles INVALID_PATH/INSTALL_ERROR.
      await expectLater(
        bridge.installApk('/cache/a.apk'),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'BRIDGE_FAILED'),
        ),
      );
    });
  });

  group('P2-4(C): MusicLibraryService file import metadata extraction seam', () {
    const mediaScannerChannel =
        MethodChannel('com.example.paws_music/media_scanner');

    late AppDatabase db;
    late SongRepository songRepo;
    late Directory tempDir;
    late FilePickerPlatform originalPicker;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      tempDir = await Directory.systemTemp.createTemp('paws_import_meta_');
      originalPicker = FilePickerPlatform.instance;
    });

    tearDown(() async {
      FilePickerPlatform.instance = originalPicker;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, null);
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('extracts metadata via injected metadataExtractor, normalizes bitrate, and upserts to DB',
        () async {
      final audioFile = File(p.join(tempDir.path, 'fallback_name.flac'));
      await audioFile.writeAsBytes(List<int>.filled(2048, 7));

      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(
          name: 'fallback_name.flac',
          uri: Uri.file(audioFile.path),
        ),
      ]);

      String? extractedPath;
      final service = MusicLibraryService(
        songRepo,
        metadataExtractor: (path) async {
          extractedPath = path;
          return <String, dynamic>{
            'title': '  Nocturne in E-flat  ',
            'artist': 'Chopin',
            'album': 'Complete Nocturnes',
            'albumArtist': 'Arthur Rubinstein',
            'genre': 'Classical',
            'year': 2024,
            'track': 2,
            'duration': 273000,
            'bitrate': 960000, // bps -> normalized to 960 kbps
          };
        },
      );

      final imported = await service.importSelectedFiles();
      expect(extractedPath, audioFile.path);
      expect(imported, hasLength(1));

      final song = imported.single;
      expect(song.title, 'Nocturne in E-flat');
      expect(song.artist, 'Chopin');
      expect(song.album, 'Complete Nocturnes');
      expect(song.albumArtist, 'Arthur Rubinstein');
      expect(song.genre, 'Classical');
      expect(song.year, 2024);
      expect(song.trackNumber, 2);
      expect(song.duration, 273000);
      expect(song.bitrate, 960);
      expect(song.format, 'FLAC');
      expect(song.fileSize, 2048);

      final stored = await songRepo.getSongById(song.id);
      expect(stored, isNotNull);
      expect(stored!.title, 'Nocturne in E-flat');
      expect(stored.bitrate, 960);
    });

    test('invokes native extractAudioMetadata MethodChannel on Android when no extractor override is given',
        () async {
      final audioFile = File(p.join(tempDir.path, 'studio_demo.mp3'));
      await audioFile.writeAsBytes(List<int>.filled(512, 3));

      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(
          name: 'studio_demo.mp3',
          uri: Uri.file(audioFile.path),
        ),
      ]);

      MethodCall? receivedCall;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, (call) async {
        receivedCall = call;
        return <String, dynamic>{
          'title': 'Channel Title',
          'artist': 'Channel Artist',
          'album': '<unknown>',
          'albumArtist': '<unknown>',
          'genre': '',
          'year': 2026,
          'track': 4,
          'duration': 195000,
          'bitrate': 320000,
        };
      });

      final service = MusicLibraryService(
        songRepo,
        isAndroidOverride: true,
      );

      final imported = await service.importSelectedFiles();
      expect(receivedCall?.method, 'extractAudioMetadata');
      expect(receivedCall?.arguments, {'path': audioFile.path});
      expect(imported, hasLength(1));

      final song = imported.single;
      expect(song.title, 'Channel Title');
      expect(song.artist, 'Channel Artist');
      expect(song.album, 'Unknown Album');
      expect(song.albumArtist, 'Channel Artist');
      expect(song.genre, 'Unknown Genre');
      expect(song.bitrate, 320);
    });

    test('degrades cleanly on extractor exception, non-Android host, empty selection, missing file, and unsupported format',
        () async {
      // 1. Extractor throws -> falls back to basename + defaults without failing import.
      final fallbackFile = File(p.join(tempDir.path, 'Acoustic Session.m4a'));
      await fallbackFile.writeAsBytes(List<int>.filled(128, 1));
      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(
          name: 'Acoustic Session.m4a',
          uri: Uri.file(fallbackFile.path),
        ),
      ]);

      final throwingService = MusicLibraryService(
        songRepo,
        metadataExtractor: (_) async => throw StateError('corrupt header'),
      );
      final fallbackImported = await throwingService.importSelectedFiles();
      expect(fallbackImported, hasLength(1));
      expect(fallbackImported.single.title, 'Acoustic Session');
      expect(fallbackImported.single.artist, 'Unknown Artist');
      expect(fallbackImported.single.album, 'Unknown Album');
      expect(fallbackImported.single.genre, 'Unknown Genre');
      expect(fallbackImported.single.format, 'M4A');

      // 2. Non-Android host skips MethodChannel cleanly.
      var channelInvoked = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(mediaScannerChannel, (_) async {
        channelInvoked = true;
        return null;
      });
      final nonAndroidService = MusicLibraryService(
        songRepo,
        isAndroidOverride: false,
      );
      final nonAndroidImported = await nonAndroidService.importSelectedFiles();
      expect(channelInvoked, isFalse);
      expect(nonAndroidImported.single.title, 'Acoustic Session');

      // 3. Empty picker selection returns empty list.
      FilePickerPlatform.instance = FakeFilePickerPlatform(const []);
      expect(await nonAndroidService.importSelectedFiles(), isEmpty);

      // 4. Missing file throws MusicLibraryException.
      final missingPath = p.join(tempDir.path, 'deleted.mp3');
      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(name: 'deleted.mp3', uri: Uri.file(missingPath)),
      ]);
      await expectLater(
        nonAndroidService.importSelectedFiles(),
        throwsA(
          isA<MusicLibraryException>().having(
            (e) => e.message,
            'message',
            contains('no longer exists'),
          ),
        ),
      );

      // 5. Unsupported extension throws MusicLibraryException.
      final badExtFile = File(p.join(tempDir.path, 'notes.txt'));
      await badExtFile.writeAsString('not audio');
      FilePickerPlatform.instance = FakeFilePickerPlatform([
        FakePlatformFile(name: 'notes.txt', uri: Uri.file(badExtFile.path)),
      ]);
      await expectLater(
        nonAndroidService.importSelectedFiles(),
        throwsA(
          isA<MusicLibraryException>().having(
            (e) => e.message,
            'message',
            contains('Unsupported format'),
          ),
        ),
      );
    });
  });
}
