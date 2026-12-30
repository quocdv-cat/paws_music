import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/lyrics/lrc_parser.dart';
import '../core/services/lyrics/lrclib_service.dart';
import '../core/services/lyrics/lyrics_aggregator_service.dart';
import '../core/services/youtube/youtube_music_service.dart';
import '../models/song.dart';
import 'song_repository.dart';

class LyricsRepository {
  LyricsRepository({
    LrcLibService? lrcLibService,
    LyricsAggregatorService? aggregatorService,
    bool? autoFetchByDefault,
    this.lyricsDirProvider,
  })  : _ownsService = lrcLibService == null && aggregatorService == null,
        _lrcLibService = lrcLibService,
        _ownsAggregator = aggregatorService == null && lrcLibService == null,
        _aggregatorService = aggregatorService ??
            (lrcLibService == null ? LyricsAggregatorService() : null),
        _autoFetchByDefault = autoFetchByDefault ??
            !Platform.environment.containsKey('FLUTTER_TEST');

  final bool _ownsService;
  final LrcLibService? _lrcLibService;
  final bool _ownsAggregator;
  final LyricsAggregatorService? _aggregatorService;
  final bool _autoFetchByDefault;
  final Future<Directory> Function()? lyricsDirProvider;
  final Map<String, Future<ParsedLyrics?>> _inFlightFetches = {};
  final Set<String> _notFoundCache = {};
  static const int _maxNotFoundCacheEntries = 128;
  static const _keyLyricsDelayMs = 'lyrics_delay_ms';
  static int _atomicWriteNonce = 0;

  static bool isSafeLyricsSongId(String songId) {
    return songId.isNotEmpty &&
        !songId.contains('/') &&
        !songId.contains(r'\') &&
        !songId.contains('..') &&
        !songId.contains('\u0000');
  }

  static Future<void> _writeFileAtomically(File target, String content) async {
    final tempFile = File(
      '${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}.${++_atomicWriteNonce}',
    );
    try {
      await tempFile.writeAsString(content, encoding: utf8, flush: true);
      await tempFile.rename(target.path);
    } catch (_) {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
      rethrow;
    }
  }

  void close() {
    if (_ownsAggregator) {
      _aggregatorService?.close();
    }
    if (_ownsService) {
      _lrcLibService?.close();
    }
  }

  Future<int> getLyricsDelayMs() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getInt(_keyLyricsDelayMs) ?? 0).clamp(-3000, 3000);
  }

  Future<void> setLyricsDelayMs(int ms) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyLyricsDelayMs, ms.clamp(-3000, 3000));
  }
  Future<Directory> _getLyricsDir() async {
    final customProvider = lyricsDirProvider;
    final dir = customProvider != null
        ? await customProvider()
        : Directory(p.join((await getApplicationDocumentsDirectory()).path, 'lyrics'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Get lyrics for a given song.
  /// Checks local folder next to the audio file first, then app storage, and
  /// automatically fetches from LrcLib when missing.
  Future<ParsedLyrics?> getLyricsForSong(
    Song song, {
    bool autoFetchOnline = true,
  }) async {
    final isRemote = SongRepository.isRemoteOrContentUri(song.filePath);

    // 1. Check same directory as local audio file (e.g., /Music/song.lrc or /Music/title.lrc)
    if (song.filePath.isNotEmpty && !isRemote) {
      final audioFile = File(song.filePath);
      final audioDir = audioFile.parent.path;
      final baseNameWithoutExt = p.basenameWithoutExtension(song.filePath);

      final candidatePaths = [
        p.join(audioDir, '$baseNameWithoutExt.lrc'),
        p.join(audioDir, '$baseNameWithoutExt.LRC'),
        p.join(audioDir, '$baseNameWithoutExt.txt'),
        p.join(audioDir, '${song.title}.lrc'),
        p.join(audioDir, '${song.title}.LRC'),
      ];

      for (final candidate in candidatePaths) {
        final f = File(candidate);
        if (await f.exists()) {
          try {
            final content = await f.readAsString(encoding: utf8);
            if (content.trim().isNotEmpty) {
              return LrcParser.parse(content);
            }
          } catch (_) {
            // Try with system/latin1 if utf8 fails
            try {
              final bytes = await f.readAsBytes();
              final content = latin1.decode(bytes);
              if (content.trim().isNotEmpty) {
                return LrcParser.parse(content);
              }
            } catch (_) {}
          }
        }
      }
    }

    // 2. Check internal app lyrics storage
    if (isSafeLyricsSongId(song.id)) {
      final lyricsDir = await _getLyricsDir();
      final appLrcFile = File(p.join(lyricsDir.path, '${song.id}.lrc'));
      if (p.isWithin(lyricsDir.path, appLrcFile.path) &&
          await appLrcFile.exists()) {
        try {
          final content = await appLrcFile.readAsString(encoding: utf8);
          if (content.trim().isNotEmpty) {
            return LrcParser.parse(content);
          }
        } catch (_) {}
      }
    }

    // 3. Auto-fetch from LrcLib and cache locally when enabled
    final shouldAutoFetch = autoFetchOnline && _autoFetchByDefault;
    if (shouldAutoFetch &&
        song.format.toUpperCase() != 'RADIO' &&
        !_notFoundCache.contains(song.id)) {
      return fetchAndCacheFromLrcLib(song);
    }

    return null;
  }

  /// Explicitly retries fetching lyrics from LrcLib, bypassing negative cache.
  Future<ParsedLyrics?> refreshFromLrcLib(Song song) {
    _notFoundCache.remove(song.id);
    return fetchAndCacheFromLrcLib(song);
  }

  /// Fetch lyrics from LrcLib API and cache locally for offline reuse
  Future<ParsedLyrics?> fetchAndCacheFromLrcLib(Song song) async {
    final inFlight = _inFlightFetches[song.id];
    if (inFlight != null) {
      return inFlight;
    }

    final future = () async {
      final durationSeconds =
          song.duration > 0 ? (song.duration / 1000).round() : null;
      String? videoId = YouTubeMusicService.extractVideoId(song.filePath);
      if (videoId == null || videoId.isEmpty) {
        if (song.id.startsWith('local_ytm_') && song.id.length > 10) {
          videoId = song.id.substring(10).trim();
        } else if (song.id.startsWith('ytm_') && song.id.length > 4) {
          videoId = song.id.substring(4).trim();
        }
      }
      final aggregator = _aggregatorService;
      final raw = aggregator != null
          ? await aggregator.fetchLyrics(
              title: song.title,
              artist: song.artist,
              album: song.album,
              durationSeconds: durationSeconds,
              videoId: videoId,
            )
          : await _lrcLibService!.fetchLyrics(
              title: song.title,
              artist: song.artist,
              album: song.album,
              durationSeconds: durationSeconds,
            );
      if (raw == null || raw.trim().isEmpty) {
        if (_notFoundCache.length >= _maxNotFoundCacheEntries) {
          _notFoundCache.remove(_notFoundCache.first);
        }
        _notFoundCache.add(song.id);
        return null;
      }
      _notFoundCache.remove(song.id);
      await saveLyricsForSong(song.id, raw);
      return LrcParser.parse(raw);
    }();

    _inFlightFetches[song.id] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlightFetches[song.id], future)) {
        _inFlightFetches.remove(song.id);
      }
    }
  }

  /// Save raw lyrics text/LRC for a specific song ID
  Future<void> saveLyricsForSong(String songId, String rawContent) async {
    if (!isSafeLyricsSongId(songId)) {
      throw ArgumentError.value(
        songId,
        'songId',
        'Invalid songId: path traversal is not allowed',
      );
    }
    final lyricsDir = await _getLyricsDir();
    final appLrcFile = File(p.join(lyricsDir.path, '$songId.lrc'));
    if (!p.isWithin(lyricsDir.path, appLrcFile.path)) {
      throw ArgumentError.value(
        songId,
        'songId',
        'Invalid songId: path traversal is not allowed',
      );
    }
    _notFoundCache.remove(songId);
    await _writeFileAtomically(appLrcFile, rawContent);
  }

  /// Delete saved lyrics for a specific song ID
  Future<void> deleteLyricsForSong(String songId) async {
    if (!isSafeLyricsSongId(songId)) return;
    final lyricsDir = await _getLyricsDir();
    final appLrcFile = File(p.join(lyricsDir.path, '$songId.lrc'));
    if (!p.isWithin(lyricsDir.path, appLrcFile.path)) return;
    if (await appLrcFile.exists()) {
      await appLrcFile.delete();
    }
  }

  /// Pick an external .lrc or .txt file and save it for the song
  Future<ParsedLyrics?> importLyricsFile(String songId) async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['lrc', 'txt'],
    );

    if (result.isNotEmpty) {
      final path = result.first.path;
      if (path != null) {
        final file = File(path);
        if (await file.exists()) {
          String content;
          try {
            content = await file.readAsString(encoding: utf8);
          } catch (_) {
            final bytes = await file.readAsBytes();
            content = latin1.decode(bytes);
          }

          if (content.trim().isNotEmpty) {
            await saveLyricsForSong(songId, content);
            return LrcParser.parse(content);
          }
        }
      }
    }
    return null;
  }
}
