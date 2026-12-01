// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:file_picker/file_picker.dart';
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

class MusicLibraryService {
  MusicLibraryService(this._songRepository);

  static const Set<String> supportedFormats = {
    'mp3',
    'aac',
    'm4a',
    'ogg',
    'opus',
    'flac',
    'wav',
    'aiff',
    'alac',
  };

  final SongRepository _songRepository;
  final OnAudioQuery _audioQuery = OnAudioQuery();

  String _trimOrEmpty(String? s) => s == null ? '' : s.trim();

  Future<bool> requestMediaPermission() async {
    if (!Platform.isAndroid) return true;

    // Request both AUDIO (Android 13+) and STORAGE (legacy) permissions and
    // succeed if at least one grants access to media files.
    final statuses = await [Permission.audio, Permission.storage].request();
    final audioGranted = statuses[Permission.audio]?.isGranted ?? false;
    final storageGranted = statuses[Permission.storage]?.isGranted ?? false;
    if (audioGranted || storageGranted) {
      return true;
    }

    var hasPermission = await _audioQuery.permissionsStatus();
    if (!hasPermission) {
      hasPermission = await _audioQuery.permissionsRequest();
    }
    return hasPermission;
  }

  Future<List<Song>> scanDevice() async {
    final isAllowed = await requestMediaPermission();
    if (!isAllowed) {
      throw const MusicLibraryException(
        'Permission denied. Grant access to music files to scan your device.',
      );
    }

    final tracks = await _audioQuery.querySongs(
      sortType: SongSortType.TITLE,
      orderType: OrderType.ASC_OR_SMALLER,
      uriType: UriType.EXTERNAL,
      ignoreCase: true,
    );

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

        final fileSystemEntity = File(dataPath);
        if (!fileSystemEntity.existsSync()) {
          continue;
        }

        final fileName = p.basename(dataPath);
        final rawTitle = _trimOrEmpty(track.title);
        final rawArtist = _trimOrEmpty(track.artist);
        final rawAlbum = _trimOrEmpty(track.album);
        final rawGenre = _trimOrEmpty(track.genre);
        final title = rawTitle.isEmpty ? p.basenameWithoutExtension(fileName) : rawTitle;
        final artist = rawArtist.isEmpty || rawArtist == '<unknown>' ? 'Unknown Artist' : rawArtist;
        final album = rawAlbum.isEmpty || rawAlbum == '<unknown>' ? 'Unknown Album' : rawAlbum;
        final genre = rawGenre.isEmpty || rawGenre == '<unknown>' ? 'Unknown Genre' : rawGenre;

        var size = 0;
        try {
          size = fileSystemEntity.lengthSync();
        } catch (_) {
          // Ignore size error if file is inaccessible
        }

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
            fileSize: size,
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

    if (songs.isNotEmpty) {
      await _songRepository.upsertSongs(songs);
    }

    return songs;
  }

  Future<List<Song>> importSelectedFiles() async {
    final result = await FilePicker.pickFiles(
      allowMultiple: true,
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
      if (!fileEntity.existsSync()) {
        throw MusicLibraryException('The selected file no longer exists.');
      }

      final extension = p.extension(path).replaceFirst('.', '').toLowerCase();
      if (!supportedFormats.contains(extension)) {
        throw MusicLibraryException(
          'Unsupported format: .$extension. Supported formats are MP3, AAC, M4A, OGG, OPUS, FLAC, WAV, AIFF, and ALAC.',
        );
      }

      final fileName = p.basename(path);
      final baseName = p.basenameWithoutExtension(fileName);
      importedSongs.add(
        Song(
          id: _songIdFromPath(path),
          title: baseName.isEmpty ? 'Untitled Track' : baseName,
          artist: 'Unknown Artist',
          album: 'Unknown Album',
          albumArtist: 'Unknown Artist',
          genre: 'Unknown Genre',
          year: 0,
          trackNumber: 0,
          discNumber: 0,
          duration: 0,
          filePath: path,
          fileName: fileName,
          format: extension.toUpperCase(),
          bitrate: 0,
          sampleRate: 0,
          fileSize: fileEntity.lengthSync(),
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

  Future<int> removeMissingSongs() => _songRepository.removeMissingSongs();

  Future<int> deduplicateSongs() => _songRepository.deduplicateSongs();
}
