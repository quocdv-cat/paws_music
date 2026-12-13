import 'dart:io';
import 'dart:isolate';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:on_audio_query_pluse/on_audio_query.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../../../models/song.dart';
import '../../../repositories/song_repository.dart';

class MusicLibraryException implements Exception {
  const MusicLibraryException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LibraryScanReport {
  const LibraryScanReport({
    required this.songs,
    required this.scanCompleted,
    this.usedNativeMediaStore = false,
    this.cleanupReport,
  });

  final List<Song> songs;
  final bool scanCompleted;
  final bool usedNativeMediaStore;
  final MissingSongCleanupReport? cleanupReport;
}

class MusicLibraryService {
  MusicLibraryService(
    this._songRepository, {
    this._checkPermission,
    this._nativeScanner,
    this._fallbackScanner,
    this._isAndroidOverride,
    this._metadataExtractor,
  });

  static const Set<String> supportedFormats = {
    'mp3',
    'aac',
    'm4a',
    'ogg',
    'opus',
    'flac',
    'wav',
  };

  static const MethodChannel _mediaScannerChannel =
      MethodChannel('com.example.paws_music/media_scanner');

  final SongRepository _songRepository;
  final OnAudioQuery _audioQuery = OnAudioQuery();
  final Future<bool> Function()? _checkPermission;
  final Future<List<dynamic>?> Function()? _nativeScanner;
  final Future<List<SongModel>> Function()? _fallbackScanner;
  final bool? _isAndroidOverride;
  final Future<Map<String, dynamic>?> Function(String path)? _metadataExtractor;

  String _trimOrEmpty(String? s) => s == null ? '' : s.trim();

  static Future<Map<String, ({bool exists, int size})>> _batchStatFiles(
    List<String> paths,
  ) async {
    if (paths.isEmpty) return const {};
    final uniquePaths = paths.toSet().toList();
    return Isolate.run(() {
      final result = <String, ({bool exists, int size})>{};
      for (final path in uniquePaths) {
        RandomAccessFile? raf;
        try {
          final file = File(path);
          if (file.existsSync()) {
            raf = file.openSync(mode: FileMode.read);
            var size = 0;
            try {
              size = file.lengthSync();
            } catch (_) {}
            result[path] = (exists: true, size: size);
          } else {
            result[path] = (exists: false, size: 0);
          }
        } catch (_) {
          result[path] = (exists: false, size: 0);
        } finally {
          try {
            raf?.closeSync();
          } catch (_) {}
        }
      }
      return result;
    });
  }

  Future<bool> requestMediaPermission() async {
    if (_checkPermission != null) {
      return _checkPermission();
    }
    if (!(_isAndroidOverride ?? Platform.isAndroid)) return true;

    if (await Permission.audio.isGranted || await Permission.storage.isGranted) {
      return true;
    }

    // Request both AUDIO (Android 13+) and STORAGE (legacy) permissions and
    // succeed if at least one grants access to media files.
    final statuses = await [Permission.audio, Permission.storage].request();
    final audioGranted = statuses[Permission.audio]?.isGranted ?? false;
    final storageGranted = statuses[Permission.storage]?.isGranted ?? false;
    return audioGranted || storageGranted;
  }

  static String _extensionFromMimeType(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'mp3';
    if (lower.contains('mp4') || lower.contains('m4a')) return 'm4a';
    if (lower.contains('aac')) return 'aac';
    if (lower.contains('flac')) return 'flac';
    if (lower.contains('opus')) return 'opus';
    if (lower.contains('ogg')) return 'ogg';
    if (lower.contains('wav')) return 'wav';
    return '';
  }

  Future<bool> _hasStoragePermissionWithoutPrompt() async {
    if (_checkPermission != null) {
      return _checkPermission();
    }
    if (!(_isAndroidOverride ?? Platform.isAndroid)) return true;
    try {
      return await Permission.audio.isGranted ||
          await Permission.storage.isGranted;
    } catch (_) {
      return false;
    }
  }

  Future<List<Song>> scanDevice({
    bool pruneMissing = false,
    bool Function()? isCancelled,
    bool preserveReferencedSongs = true,
    FileStatusProber? fileStatusProber,
  }) async {
    final report = await scanDeviceWithReport(
      pruneMissing: pruneMissing,
      isCancelled: isCancelled,
      preserveReferencedSongs: preserveReferencedSongs,
      fileStatusProber: fileStatusProber,
    );
    return report.songs;
  }

  Future<LibraryScanReport> scanDeviceWithReport({
    bool pruneMissing = false,
    bool Function()? isCancelled,
    bool preserveReferencedSongs = true,
    FileStatusProber? fileStatusProber,
  }) async {
    if (isCancelled?.call() == true) {
      return const LibraryScanReport(
        songs: <Song>[],
        scanCompleted: false,
      );
    }

    final isAllowed = await requestMediaPermission();
    if (!isAllowed) {
      throw const MusicLibraryException(
        'Permission denied. Grant access to music files to scan your device.',
      );
    }
    if (isCancelled?.call() == true) {
      return const LibraryScanReport(
        songs: <Song>[],
        scanCompleted: false,
      );
    }

    final isAndroid = _isAndroidOverride ?? Platform.isAndroid;
    if (isAndroid) {
      try {
        final rawTracks = await (_nativeScanner != null
            ? _nativeScanner()
            : _mediaScannerChannel
                .invokeListMethod<dynamic>('scanDeviceAudio'));
        if (isCancelled?.call() == true) {
          return const LibraryScanReport(
            songs: <Song>[],
            scanCompleted: false,
          );
        }
        if (rawTracks != null && rawTracks.isNotEmpty) {
          final songs = await _mapNativeMediaStoreTracks(rawTracks);
          if (isCancelled?.call() == true) {
            return const LibraryScanReport(
              songs: <Song>[],
              scanCompleted: false,
            );
          }
          if (songs.isNotEmpty) {
            await _songRepository.upsertSongs(songs);
            MissingSongCleanupReport? cleanupReport;
            if (pruneMissing && isCancelled?.call() != true) {
              cleanupReport = await _songRepository.pruneMissingSongsAfterScan(
                scanCompleted: true,
                scannedIds: {for (final s in songs) s.id},
                scannedPaths: {for (final s in songs) s.filePath},
                isAuthoritativeMediaStoreScan: true,
                checkStoragePermission: _hasStoragePermissionWithoutPrompt,
                fileStatusProber: fileStatusProber,
                preserveReferencedSongs: preserveReferencedSongs,
              );
            }
            return LibraryScanReport(
              songs: songs,
              scanCompleted: true,
              usedNativeMediaStore: true,
              cleanupReport: cleanupReport,
            );
          }
        }
        // Empty native MediaStore results fall through to on_audio_query_pluse fallback.
      } on MissingPluginException {
        // Fallback to on_audio_query if native channel is unavailable
      } on PlatformException catch (e) {
        if (e.code == 'PERMISSION_DENIED') {
          throw MusicLibraryException(
            e.message ??
                'Permission denied. Grant access to music files to scan your device.',
          );
        }
        // Non-permission PlatformExceptions (e.g., SCAN_ERROR) fall back to on_audio_query_pluse.
      }
    }

    final tracks = await (_fallbackScanner != null
        ? _fallbackScanner()
        : _audioQuery.querySongs(
            sortType: SongSortType.TITLE,
            orderType: OrderType.ASC_OR_SMALLER,
            uriType: UriType.EXTERNAL,
            ignoreCase: true,
          ));
    if (isCancelled?.call() == true) {
      return const LibraryScanReport(
        songs: <Song>[],
        scanCompleted: false,
      );
    }

    final candidatePaths = <String>[];
    for (final track in tracks) {
      final dataPath = track.data;
      if (dataPath.isEmpty) continue;
      final extension = p.extension(dataPath).replaceFirst('.', '').toLowerCase();
      if (supportedFormats.contains(extension)) {
        candidatePaths.add(dataPath);
      }
    }

    final fileStats = await _batchStatFiles(candidatePaths);
    if (isCancelled?.call() == true) {
      return const LibraryScanReport(
        songs: <Song>[],
        scanCompleted: false,
      );
    }

    final songs = <Song>[];
    for (final track in tracks) {
      final dataPath = track.data;
      if (dataPath.isEmpty) {
        continue;
      }

      try {
        final extension = p.extension(dataPath).replaceFirst('.', '').toLowerCase();
        if (!supportedFormats.contains(extension)) {
          continue;
        }

        final stat = fileStats[dataPath];
        if (stat == null || !stat.exists) {
          continue;
        }

        final fileName = p.basename(dataPath);
        final rawTitle = _trimOrEmpty(track.title);
        final rawArtist = _trimOrEmpty(track.artist);
        final rawAlbum = _trimOrEmpty(track.album);
        final rawGenre = _trimOrEmpty(track.genre);
        final title =
            rawTitle.isEmpty ? p.basenameWithoutExtension(fileName) : rawTitle;
        final artist =
            rawArtist.isEmpty || rawArtist == '<unknown>' ? 'Unknown Artist' : rawArtist;
        final album =
            rawAlbum.isEmpty || rawAlbum == '<unknown>' ? 'Unknown Album' : rawAlbum;
        final genre =
            rawGenre.isEmpty || rawGenre == '<unknown>' ? 'Unknown Genre' : rawGenre;

        songs.add(
          Song(
            id: _songIdFromPath(dataPath),
            title: title,
            artist: artist,
            album: album,
            albumArtist: artist,
            genre: genre,
            year: 0,
            trackNumber: track.track ?? 0,
            discNumber: 0,
            duration: track.duration ?? 0,
            filePath: dataPath,
            fileName: fileName,
            format: extension.toUpperCase(),
            bitrate: 0,
            sampleRate: 0,
            fileSize: stat.size,
            artworkPath: null,
            dateAdded: DateTime.now(),
            lastPlayed: null,
            playCount: 0,
            isFavorite: false,
          ),
        );
      } catch (_) {
        // Skip corrupted or inaccessible files
        continue;
      }
    }

    if (isCancelled?.call() == true) {
      return const LibraryScanReport(
        songs: <Song>[],
        scanCompleted: false,
      );
    }

    if (songs.isNotEmpty) {
      await _songRepository.upsertSongs(songs);
    }

    MissingSongCleanupReport? cleanupReport;
    if (pruneMissing && isCancelled?.call() != true) {
      cleanupReport = await _songRepository.pruneMissingSongsAfterScan(
        scanCompleted: true,
        scannedIds: {for (final s in songs) s.id},
        scannedPaths: {for (final s in songs) s.filePath},
        isAuthoritativeMediaStoreScan: false,
        checkStoragePermission: _hasStoragePermissionWithoutPrompt,
        fileStatusProber: fileStatusProber,
        preserveReferencedSongs: preserveReferencedSongs,
      );
    }

    return LibraryScanReport(
      songs: songs,
      scanCompleted: true,
      usedNativeMediaStore: false,
      cleanupReport: cleanupReport,
    );
  }

  Future<List<Song>> _mapNativeMediaStoreTracks(List<dynamic> rawTracks) async {
    final candidatePaths = <String>[];
    for (final entry in rawTracks) {
      if (entry is! Map) continue;
      final dataPath = _trimOrEmpty(entry['data'] as String?);
      if (dataPath.isNotEmpty) {
        candidatePaths.add(dataPath);
      }
    }
    final fileStats = await _batchStatFiles(candidatePaths);

    final songs = <Song>[];
    for (final entry in rawTracks) {
      if (entry is! Map) continue;
      final dataPath = _trimOrEmpty(entry['data'] as String?);
      final contentUri = _trimOrEmpty(entry['contentUri'] as String?);
      final displayName = _trimOrEmpty(entry['displayName'] as String?);
      final mimeType = _trimOrEmpty(entry['mimeType'] as String?);

      String extension = '';
      if (dataPath.isNotEmpty) {
        extension = p.extension(dataPath).replaceFirst('.', '').toLowerCase();
      } else if (displayName.isNotEmpty) {
        extension = p.extension(displayName).replaceFirst('.', '').toLowerCase();
      }
      if (extension.isEmpty || extension == 'mp4') {
        final fromMime = _extensionFromMimeType(mimeType);
        if (fromMime.isNotEmpty) extension = fromMime;
      }

      final isAudioMime = mimeType.toLowerCase().startsWith('audio/');
      if (!supportedFormats.contains(extension) && !isAudioMime) {
        continue;
      }
      if (extension.isEmpty) extension = 'audio';

      final stat = dataPath.isNotEmpty ? fileStats[dataPath] : null;
      final hasReadableFile = stat?.exists ?? false;
      final effectivePath = hasReadableFile
          ? dataPath
          : (contentUri.isNotEmpty ? contentUri : dataPath);
      if (effectivePath.isEmpty) continue;

      final fileName = displayName.isNotEmpty
          ? displayName
          : (dataPath.isNotEmpty ? p.basename(dataPath) : 'track.$extension');
      final rawTitle = _trimOrEmpty(entry['title'] as String?);
      final rawArtist = _trimOrEmpty(entry['artist'] as String?);
      final rawAlbum = _trimOrEmpty(entry['album'] as String?);
      final rawGenre = _trimOrEmpty(entry['genre'] as String?);

      final title = rawTitle.isEmpty ? p.basenameWithoutExtension(fileName) : rawTitle;
      final artist =
          rawArtist.isEmpty || rawArtist == '<unknown>' ? 'Unknown Artist' : rawArtist;
      final album =
          rawAlbum.isEmpty || rawAlbum == '<unknown>' ? 'Unknown Album' : rawAlbum;
      final genre =
          rawGenre.isEmpty || rawGenre == '<unknown>' ? 'Unknown Genre' : rawGenre;

      var size = (entry['size'] as num?)?.toInt() ?? 0;
      if (size == 0 && hasReadableFile) {
        size = stat?.size ?? 0;
      }
      final albumId = (entry['albumId'] as num?)?.toInt() ?? 0;
      final artworkPath = albumId > 0
          ? 'content://media/external/audio/albumart/$albumId'
          : null;

      songs.add(
        Song(
          id: _songIdFromPath(effectivePath),
          title: title,
          artist: artist,
          album: album,
          albumArtist: artist,
          genre: genre,
          year: (entry['year'] as num?)?.toInt() ?? 0,
          trackNumber: (entry['track'] as num?)?.toInt() ?? 0,
          discNumber: 0,
          duration: (entry['duration'] as num?)?.toInt() ?? 0,
          filePath: effectivePath,
          fileName: fileName,
          format: extension.toUpperCase(),
          bitrate: 0,
          sampleRate: 0,
          fileSize: size,
          artworkPath: artworkPath,
          dateAdded: DateTime.now(),
          lastPlayed: null,
          playCount: 0,
          isFavorite: false,
        ),
      );
    }
    return songs;
  }

  Future<List<Song>> importSelectedFiles() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: supportedFormats.toList(),
    );

    if (result.isEmpty) {
      return const <Song>[];
    }

    final importedSongs = <Song>[];
    for (final file in result) {
      final path = file.path;
      if (path == null || path.isEmpty) {
        continue;
      }

      final fileEntity = File(path);
      if (!await fileEntity.exists()) {
        throw MusicLibraryException('The selected file no longer exists.');
      }

      final extension = p.extension(path).replaceFirst('.', '').toLowerCase();
      if (!supportedFormats.contains(extension)) {
        throw MusicLibraryException(
          'Unsupported format: .$extension. Supported formats are MP3, AAC, M4A, OGG, OPUS, FLAC, and WAV.',
        );
      }

      final fileName = p.basename(path);
      final baseName = p.basenameWithoutExtension(fileName);
      final fileSize = await fileEntity.length();
      final meta = await _extractImportMetadata(path);
      final rawTitle = _trimOrEmpty(meta?['title'] as String?);
      final rawArtist = _trimOrEmpty(meta?['artist'] as String?);
      final rawAlbum = _trimOrEmpty(meta?['album'] as String?);
      final rawAlbumArtist = _trimOrEmpty(meta?['albumArtist'] as String?);
      final rawGenre = _trimOrEmpty(meta?['genre'] as String?);
      final title = rawTitle.isNotEmpty
          ? rawTitle
          : (baseName.isEmpty ? 'Untitled Track' : baseName);
      final artist = (rawArtist.isEmpty || rawArtist == '<unknown>')
          ? 'Unknown Artist'
          : rawArtist;
      final album = (rawAlbum.isEmpty || rawAlbum == '<unknown>')
          ? 'Unknown Album'
          : rawAlbum;
      final albumArtist = (rawAlbumArtist.isEmpty || rawAlbumArtist == '<unknown>')
          ? artist
          : rawAlbumArtist;
      final genre = (rawGenre.isEmpty || rawGenre == '<unknown>')
          ? 'Unknown Genre'
          : rawGenre;
      importedSongs.add(
        Song(
          id: _songIdFromPath(path),
          title: title,
          artist: artist,
          album: album,
          albumArtist: albumArtist,
          genre: genre,
          year: (meta?['year'] as num?)?.toInt() ?? 0,
          trackNumber: (meta?['track'] as num?)?.toInt() ?? 0,
          discNumber: 0,
          duration: (meta?['duration'] as num?)?.toInt() ?? 0,
          filePath: path,
          fileName: fileName,
          format: extension.toUpperCase(),
          bitrate: (meta?['bitrate'] as num?)?.toInt() ?? 0,
          sampleRate: 0,
          fileSize: fileSize,
          artworkPath: null,
          dateAdded: DateTime.now(),
          lastPlayed: null,
          playCount: 0,
          isFavorite: false,
        ),
      );
    }

    if (importedSongs.isNotEmpty) {
      await _songRepository.upsertSongs(importedSongs);
    }

    return importedSongs;
  }

  Future<Map<String, dynamic>?> _extractImportMetadata(String path) async {
    if (_metadataExtractor != null) {
      try {
        return await _metadataExtractor(path);
      } catch (_) {
        return null;
      }
    }
    if (!(_isAndroidOverride ?? Platform.isAndroid)) {
      return null;
    }
    try {
      return await _mediaScannerChannel.invokeMapMethod<String, dynamic>(
        'extractAudioMetadata',
        <String, dynamic>{'path': path},
      );
    } catch (_) {
      return null;
    }
  }

  static String _songIdFromPath(String path) {
    // 64-bit FNV-1a hash (split into two 32-bit operations for JS/VM safety)
    var h1 = 0x811c9dc5;
    var h2 = 0x811c9dc5 ^ 0x9e3779b9;
    for (final unit in path.codeUnits) {
      h1 ^= unit;
      h1 = (h1 * 0x01000193) & 0xFFFFFFFF;
      h2 ^= (unit + 31);
      h2 = (h2 * 0x01000193) & 0xFFFFFFFF;
    }
    return 'song_${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  Future<int> removeMissingSongs({
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
    bool? scanCompleted,
  }) =>
      _songRepository.removeMissingSongs(
        checkStoragePermission: checkStoragePermission,
        fileStatusProber: fileStatusProber,
        force: force,
        preserveReferencedSongs: preserveReferencedSongs,
        scanCompleted: scanCompleted,
      );

  Future<MissingSongCleanupReport> removeMissingSongsDetailed({
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
    bool? scanCompleted,
  }) =>
      _songRepository.removeMissingSongsDetailed(
        checkStoragePermission: checkStoragePermission,
        fileStatusProber: fileStatusProber,
        force: force,
        preserveReferencedSongs: preserveReferencedSongs,
        scanCompleted: scanCompleted,
      );

  Future<int> deduplicateSongs() => _songRepository.deduplicateSongs();
}
