import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/media/artwork_disk_cache.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

const String _fileProviderAuthority =
    'com.example.paws_music.app_updater.fileprovider';

Song _makeLocalSong(int idx, {String? artworkPath}) {
  return Song(
    id: 'art_uri_local_$idx',
    title: 'Local Track $idx',
    artist: 'Local Artist $idx',
    album: 'Local Album $idx',
    albumArtist: 'Local Artist $idx',
    genre: 'Indie',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: 185000,
    filePath: '/storage/emulated/0/Music/track_$idx.mp3',
    fileName: 'track_$idx.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4200000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _makeOnlineSong(int idx, {String? artworkPath}) {
  final vid = 'art_uri_vid_$idx';
  return Song(
    id: 'art_uri_ytm_$vid',
    title: 'Online Track $idx',
    artist: 'Online Artist $idx',
    album: 'Online Album $idx',
    albumArtist: 'Online Artist $idx',
    genre: 'Pop',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: 210000,
    filePath: 'ytm://$vid',
    fileName: vid,
    format: 'OPUS',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 3800000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

String _fakeFileProviderUriFor(String filePath) {
  final normalized = filePath.replaceAll('\\', '/');
  final name = p.basename(filePath);
  if (normalized.contains('/artwork_cache/')) {
    return 'content://$_fileProviderAuthority/artwork_cache/$name';
  }
  if (normalized.contains('/custom_artwork/')) {
    return 'content://$_fileProviderAuthority/custom_artwork/$name';
  }
  if (normalized.contains('/notification_artwork/')) {
    if (name.endsWith('.png')) {
      return 'content://$_fileProviderAuthority/notification_artwork_files/$name';
    }
    return 'content://$_fileProviderAuthority/notification_artwork/$name';
  }
  return 'content://$_fileProviderAuthority/notification_artwork_files/$name';
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
  String? reason,
}) =>
    waitUntil(
      predicate,
      timeout: timeout,
      poll: const Duration(milliseconds: 10),
      reason: reason,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockJustAudio = JustAudioTestMock(
    respectInitialIndex: true,
    defaultBufferedPositionMicros: 30000000,
  );
  late Directory tempDir;

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    mockJustAudio.install();
    YouTubeBackend.instance.streamResolverOverride = (
      videoId, {
      StreamQuality quality = StreamQuality.high,
    }) async {
      return ResolvedAudioStream(
        url: 'https://example.com/audio/$videoId.m4a',
        format: 'M4A',
        bitrateKbps: 160,
        requiresProxy: false,
      );
    };
  });

  tearDownAll(() {
    YouTubeBackend.instance.streamResolverOverride = null;
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('paws_artwork_uri_test_');
    SharedPreferences.setMockInitialValues({});
    await AudioPlayerService.instance.ensureInitialized();
    await AudioPlayerService.instance.applyPlaybackSettings(
      enableNotification: true,
      autoPlay: false,
      rememberQueue: false,
    );
    await AudioPlayerService.instance.clearQueue();
  });

  tearDown(() async {
    await AudioPlayerService.instance.clearQueue();
    if (await tempDir.exists()) {
      for (var i = 0; i < 5; i++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } on FileSystemException {
          if (i == 4) break;
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
      }
    }
  });

  group('NotificationArtworkResolver FileProvider content:// URIs', () {
    test(
      'extracted MediaStore content:// album art resolves directly to FileProvider content:// URI and caches for sync hits',
      () async {
        var extractCalls = 0;
        var shareCalls = 0;
        const sourceAudioUri = 'content://media/external/audio/media/77';
        const expectedProviderUri =
            'content://$_fileProviderAuthority/notification_artwork/abc77.jpg';

        final fallbackFile = File(
          p.join(
            tempDir.path,
            'files',
            NotificationArtworkResolver.notificationArtworkDirName,
            NotificationArtworkResolver.fallbackFileName,
          ),
        );

        final resolver = NotificationArtworkResolver(
          contentArtworkFileExtractor: (uri, {int maxSizePx = 512}) async {
            extractCalls++;
            expect(uri, equals(sourceAudioUri));
            expect(maxSizePx, equals(512));
            return expectedProviderUri;
          },
          shareArtworkFileUri: (filePath) async {
            shareCalls++;
            return _fakeFileProviderUriFor(filePath);
          },
          fallbackFileProvider: () async => fallbackFile,
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );

        final song = _makeLocalSong(77, artworkPath: sourceAudioUri);
        final first = await resolver.resolve(song);

        expect(first.isFallback, isFalse);
        expect(first.artUri?.scheme, equals('content'));
        expect(first.artUri?.authority, equals(_fileProviderAuthority));
        expect(first.artUri.toString(), equals(expectedProviderUri));
        expect(first.extras, isEmpty);
        expect(extractCalls, equals(1));
        expect(shareCalls, equals(0));

        // Sync lookup immediately emits the cached FileProvider content:// URI.
        final sync = resolver.resolveCachedSync(song);
        expect(sync, isNotNull);
        expect(sync!.isFallback, isFalse);
        expect(sync.artUri.toString(), equals(expectedProviderUri));

        // Repeated async resolve reuses cache without extra channel calls.
        final second = await resolver.resolve(song);
        expect(second.artUri.toString(), equals(expectedProviderUri));
        expect(extractCalls, equals(1));

        // Invalidation triggers re-extraction cleanly.
        resolver.invalidate(sourceAudioUri);
        expect(resolver.resolveCachedSync(song), isNull);
        final third = await resolver.resolve(song);
        expect(third.artUri.toString(), equals(expectedProviderUri));
        expect(extractCalls, equals(2));
      },
    );

    test(
      'extracted local file path from contentArtworkFileExtractor is upgraded to FileProvider content:// URI without file:// leakage',
      () async {
        final extractedFile = File(
          p.join(tempDir.path, 'cache', 'notification_artwork', 'hash_91.jpg'),
        );
        await extractedFile.parent.create(recursive: true);
        await extractedFile.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]);

        var shareCalls = 0;
        final resolver = NotificationArtworkResolver(
          contentArtworkFileExtractor: (uri, {int maxSizePx = 512}) async =>
              extractedFile.path,
          shareArtworkFileUri: (filePath) async {
            shareCalls++;
            return _fakeFileProviderUriFor(filePath);
          },
          fallbackFileProvider: () async => File(
            p.join(
              tempDir.path,
              'files',
              NotificationArtworkResolver.notificationArtworkDirName,
              NotificationArtworkResolver.fallbackFileName,
            ),
          ),
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );

        final song = _makeLocalSong(
          91,
          artworkPath: 'content://media/external/audio/media/91',
        );
        final first = await resolver.resolve(song);
        expect(first.isFallback, isFalse);
        expect(first.artUri?.scheme, equals('content'));
        expect(
          first.artUri.toString(),
          equals(
            'content://$_fileProviderAuthority/notification_artwork/hash_91.jpg',
          ),
        );
        expect(shareCalls, equals(1));

        // Subsequent resolve verifies backing file on disk without calling
        // toFilePath() on the cached content:// URI.
        final second = await resolver.resolve(song);
        expect(second.artUri, equals(first.artUri));
        expect(shareCalls, equals(1));
      },
    );

    test(
      'fallback PNG resolves to FileProvider content:// URI, avoids file:// leakage, and caches for resolveCachedSync',
      () async {
        var assetLoads = 0;
        var shareCalls = 0;
        final fallbackFile = File(
          p.join(
            tempDir.path,
            'files',
            NotificationArtworkResolver.notificationArtworkDirName,
            NotificationArtworkResolver.fallbackFileName,
          ),
        );

        final resolver = NotificationArtworkResolver(
          shareArtworkFileUri: (filePath) async {
            shareCalls++;
            expect(filePath, equals(fallbackFile.path));
            return _fakeFileProviderUriFor(filePath);
          },
          fallbackFileProvider: () async => fallbackFile,
          assetBytesLoader: () async {
            assetLoads++;
            return Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10]);
          },
        );

        final songWithoutArt = _makeLocalSong(1, artworkPath: null);
        final first = await resolver.resolve(songWithoutArt);
        expect(first.isFallback, isTrue);
        expect(first.artUri?.scheme, equals('content'));
        expect(first.artUri?.authority, equals(_fileProviderAuthority));
        expect(
          first.artUri.toString(),
          equals(
            'content://$_fileProviderAuthority/notification_artwork_files/notification_fallback_artwork.png',
          ),
        );
        expect(await fallbackFile.exists(), isTrue);
        expect(assetLoads, equals(1));
        expect(shareCalls, equals(1));

        // Cached sync fallback returns the FileProvider content:// URI directly.
        final sync = resolver.resolveCachedSync(_makeLocalSong(2, artworkPath: ''));
        expect(sync, isNotNull);
        expect(sync!.isFallback, isTrue);
        expect(sync.artUri, equals(first.artUri));

        // Second async fallback reuses cached content:// URI without reloading
        // asset bytes or invoking platform channel again.
        final second = await resolver.resolveFallback();
        expect(second.isFallback, isTrue);
        expect(second.artUri, equals(first.artUri));
        expect(assetLoads, equals(1));
        expect(shareCalls, equals(1));
      },
    );

    test(
      'cached network artwork file resolves to FileProvider content:// URI and never leaks file:// on sync lookup',
      () async {
        final client = MockClient(
          (request) async => http.Response.bytes([1, 2, 3, 4, 5, 6], 200),
        );
        final diskCache = ArtworkDiskCache(
          cacheDirProvider: () async => Directory(p.join(tempDir.path, 'cache')),
          httpClient: client,
        );
        addTearDown(diskCache.waitForPendingIo);

        var shareCalls = 0;
        final resolver = NotificationArtworkResolver(
          artworkDiskCache: diskCache,
          shareArtworkFileUri: (filePath) async {
            shareCalls++;
            return _fakeFileProviderUriFor(filePath);
          },
          fallbackFileProvider: () async => File(
            p.join(
              tempDir.path,
              'files',
              NotificationArtworkResolver.notificationArtworkDirName,
              NotificationArtworkResolver.fallbackFileName,
            ),
          ),
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );

        const netUrl = 'https://lh3.googleusercontent.com/cover_42=w544-h544';
        final song = _makeOnlineSong(42, artworkPath: netUrl);

        // Pre-warm ArtworkDiskCache (simulating ArtworkImage UI fetch before
        // NotificationArtworkResolver runs). Sync lookup MUST NOT leak file://.
        final preCachedFile = await diskCache.getOrFetch(netUrl);
        expect(preCachedFile, isNotNull);
        expect(resolver.resolveCachedSync(song), isNull);

        // Async resolve converts the cached artwork file via FileProvider.
        final resolved = await resolver.resolve(song);
        expect(resolved.isFallback, isFalse);
        expect(resolved.artUri?.scheme, equals('content'));
        expect(resolved.artUri?.authority, equals(_fileProviderAuthority));
        expect(
          resolved.artUri.toString(),
          startsWith('content://$_fileProviderAuthority/artwork_cache/'),
        );
        expect(shareCalls, equals(1));

        // Subsequent sync lookup immediately emits the FileProvider content:// URI.
        final syncAfter = resolver.resolveCachedSync(song);
        expect(syncAfter, isNotNull);
        expect(syncAfter!.isFallback, isFalse);
        expect(syncAfter.artUri, equals(resolved.artUri));

        // Subsequent async resolve uses cache without re-sharing.
        final second = await resolver.resolve(song);
        expect(second.artUri, equals(resolved.artUri));
        expect(shareCalls, equals(1));
      },
    );

    test(
      'custom local artwork file resolves to FileProvider content:// URI and caches for sync hits',
      () async {
        final customFile = File(
          p.join(tempDir.path, 'files', 'custom_artwork', 'song_9_cover.jpg'),
        );
        await customFile.parent.create(recursive: true);
        await customFile.writeAsBytes([10, 20, 30, 40]);

        var shareCalls = 0;
        final resolver = NotificationArtworkResolver(
          shareArtworkFileUri: (filePath) async {
            shareCalls++;
            return _fakeFileProviderUriFor(filePath);
          },
          fallbackFileProvider: () async => File(
            p.join(
              tempDir.path,
              'files',
              NotificationArtworkResolver.notificationArtworkDirName,
              NotificationArtworkResolver.fallbackFileName,
            ),
          ),
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );

        final song = _makeLocalSong(9, artworkPath: customFile.path);
        final resolved = await resolver.resolve(song);
        expect(resolved.isFallback, isFalse);
        expect(resolved.artUri?.scheme, equals('content'));
        expect(
          resolved.artUri.toString(),
          equals(
            'content://$_fileProviderAuthority/custom_artwork/song_9_cover.jpg',
          ),
        );
        expect(shareCalls, equals(1));

        final sync = resolver.resolveCachedSync(song);
        expect(sync?.artUri, equals(resolved.artUri));

        resolver.invalidate(customFile.path);
        expect(resolver.resolveCachedSync(song), isNull);
      },
    );

    test(
      'handles null return and MissingPluginException from platform channel gracefully without crashing',
      () async {
        final coverFile = File(p.join(tempDir.path, 'local_cover.jpg'));
        await coverFile.writeAsBytes([1, 2, 3, 4]);
        final fallbackFile = File(
          p.join(
            tempDir.path,
            'files',
            NotificationArtworkResolver.notificationArtworkDirName,
            NotificationArtworkResolver.fallbackFileName,
          ),
        );

        // Case 1: shareArtworkFileUri throws MissingPluginException (non-Android/test).
        final throwingResolver = NotificationArtworkResolver(
          contentArtworkFileExtractor: (uri, {int maxSizePx = 512}) async {
            throw MissingPluginException('No implementation found');
          },
          shareArtworkFileUri: (filePath) async {
            throw MissingPluginException('No implementation found');
          },
          fallbackFileProvider: () async => fallbackFile,
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );

        final localRes = await throwingResolver.resolve(
          _makeLocalSong(1, artworkPath: coverFile.path),
        );
        expect(localRes.isFallback, isFalse);
        expect(localRes.artUri, equals(Uri.file(coverFile.path)));

        final contentFallbackRes = await throwingResolver.resolve(
          _makeLocalSong(2, artworkPath: 'content://media/external/audio/media/5'),
        );
        expect(contentFallbackRes.isFallback, isTrue);
        expect(contentFallbackRes.artUri, equals(Uri.file(fallbackFile.path)));

        // Case 2: shareArtworkFileUri returns null (channel unavailable).
        final nullResolver = NotificationArtworkResolver(
          shareArtworkFileUri: (filePath) async => null,
          fallbackFileProvider: () async => fallbackFile,
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );
        final nullLocalRes = await nullResolver.resolve(
          _makeLocalSong(3, artworkPath: coverFile.path),
        );
        expect(nullLocalRes.isFallback, isFalse);
        expect(nullLocalRes.artUri, equals(Uri.file(coverFile.path)));
      },
    );

    test(
      'identifies Android app-private paths accurately to prevent cross-UID file:// leaks',
      () {
        expect(
          NotificationArtworkResolver.isAndroidAppPrivatePath(
            '/data/user/0/com.example.paws_music/cache/notification_artwork/abc.jpg',
          ),
          isTrue,
        );
        expect(
          NotificationArtworkResolver.isAndroidAppPrivatePath(
            '/data/data/com.example.paws_music/files/notification_fallback_artwork.png',
          ),
          isTrue,
        );
        expect(
          NotificationArtworkResolver.isAndroidAppPrivatePath(
            '/storage/emulated/0/Music/cover.jpg',
          ),
          isFalse,
        );
      },
    );

    test(
      'PawsAudioHandler emits only FileProvider content:// artUri across extracted, network, fallback, and custom tracks with zero file:// leakage',
      () async {
        final client = MockClient(
          (request) async => http.Response.bytes([7, 8, 9, 10], 200),
        );
        final diskCache = ArtworkDiskCache(
          cacheDirProvider: () async => Directory(p.join(tempDir.path, 'cache')),
          httpClient: client,
        );
        final customFile = File(
          p.join(tempDir.path, 'files', 'custom_artwork', 'custom_3.jpg'),
        );
        await customFile.parent.create(recursive: true);
        await customFile.writeAsBytes([11, 12, 13, 14]);

        final fallbackFile = File(
          p.join(
            tempDir.path,
            'files',
            NotificationArtworkResolver.notificationArtworkDirName,
            NotificationArtworkResolver.fallbackFileName,
          ),
        );

        final resolver = NotificationArtworkResolver(
          artworkDiskCache: diskCache,
          contentArtworkFileExtractor: (uri, {int maxSizePx = 512}) async =>
              'content://$_fileProviderAuthority/notification_artwork/extracted_0.jpg',
          shareArtworkFileUri: (filePath) async =>
              _fakeFileProviderUriFor(filePath),
          fallbackFileProvider: () async => fallbackFile,
          assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
        );

        final handler = PawsAudioHandler(
          playerService: AudioPlayerService.instance,
          artworkResolver: resolver,
        );
        final emittedItems = <MediaItem>[];
        final sub = handler.mediaItem.listen((item) {
          if (item != null) emittedItems.add(item);
        });
        addTearDown(() async {
          await sub.cancel();
          await handler.dispose();
          await diskCache.waitForPendingIo();
        });

        final songs = <Song>[
          _makeLocalSong(
            0,
            artworkPath: 'content://media/external/audio/media/100',
          ),
          _makeOnlineSong(
            1,
            artworkPath: 'https://example.com/album_1.jpg',
          ),
          _makeLocalSong(2, artworkPath: null),
          _makeLocalSong(3, artworkPath: customFile.path),
        ];

        await AudioPlayerService.instance.setQueue(songs, startIndex: 0);
        await _waitUntil(
          () =>
              handler.mediaItem.valueOrNull?.id == songs[0].id &&
              handler.mediaItem.valueOrNull?.artUri?.scheme == 'content',
          reason: 'Track 0 extracted FileProvider artUri should publish',
        );
        expect(
          handler.mediaItem.valueOrNull?.artUri.toString(),
          equals(
            'content://$_fileProviderAuthority/notification_artwork/extracted_0.jpg',
          ),
        );
        expect(handler.mediaItem.valueOrNull?.extras, isNull);

        await handler.skipToNext();
        await _waitUntil(
          () =>
              handler.mediaItem.valueOrNull?.id == songs[1].id &&
              handler.mediaItem.valueOrNull?.artUri?.scheme == 'content',
          reason: 'Track 1 network FileProvider artUri should publish',
        );
        expect(
          handler.mediaItem.valueOrNull?.artUri.toString(),
          startsWith('content://$_fileProviderAuthority/artwork_cache/'),
        );

        await handler.skipToNext();
        await _waitUntil(
          () =>
              handler.mediaItem.valueOrNull?.id == songs[2].id &&
              handler.mediaItem.valueOrNull?.artUri?.scheme == 'content',
          reason: 'Track 2 fallback FileProvider artUri should publish',
        );
        expect(
          handler.mediaItem.valueOrNull?.artUri.toString(),
          equals(
            'content://$_fileProviderAuthority/notification_artwork_files/notification_fallback_artwork.png',
          ),
        );

        await handler.skipToNext();
        await _waitUntil(
          () =>
              handler.mediaItem.valueOrNull?.id == songs[3].id &&
              handler.mediaItem.valueOrNull?.artUri?.scheme == 'content',
          reason: 'Track 3 custom artwork FileProvider artUri should publish',
        );
        expect(
          handler.mediaItem.valueOrNull?.artUri.toString(),
          equals(
            'content://$_fileProviderAuthority/custom_artwork/custom_3.jpg',
          ),
        );

        // Zero app-private file:// URIs leaked across every MediaItem emission.
        final emittedWithArt = emittedItems.where((m) => m.artUri != null);
        expect(emittedWithArt, isNotEmpty);
        for (final item in emittedWithArt) {
          expect(item.artUri!.scheme, equals('content'));
          expect(item.artUri!.authority, equals(_fileProviderAuthority));
          expect(item.artUri.toString().startsWith('file://'), isFalse);
        }
      },
    );
  });
}
