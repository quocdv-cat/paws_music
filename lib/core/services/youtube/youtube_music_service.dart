import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../../../models/song.dart';

enum StreamQuality { low, medium, high }

class ResolvedAudioStream {
  const ResolvedAudioStream({
    required this.url,
    required this.format,
    required this.bitrateKbps,
  });

  final String url;
  final String format;
  final int bitrateKbps;
}

class _CachedStreamEntry {
  _CachedStreamEntry(this.stream, this.expiresAt);

  final ResolvedAudioStream stream;
  final DateTime expiresAt;
}

class YouTubeMusicService {
  YouTubeMusicService._internal();

  static final YouTubeMusicService instance = YouTubeMusicService._internal();

  YoutubeExplode? _ytClient;
  YoutubeExplode get _yt => _ytClient ??= YoutubeExplode();

  final Map<String, _CachedStreamEntry> _streamCache = {};
  final Map<String, List<Song>> _quickPicksCache = {};

  static const Map<String, String> quickPickQueries = {
    'Top Hits': 'Top Music Hits official audio',
    'V-Pop': 'V-Pop nhạc trẻ hay nhất official audio',
    'Lo-Fi Chill': 'lofi chill beats to relax study',
    'Acoustic': 'acoustic ballad chill music',
    'EDM': 'electronic dance music mix',
  };

  static bool isYouTubeSong(Song song) => song.filePath.startsWith('ytm://');

  static String? extractVideoId(String filePath) {
    if (!filePath.startsWith('ytm://')) return null;
    final id = filePath.substring(6).trim();
    return id.isEmpty ? null : id;
  }

  static Song videoToSong(Video video) {
    final cleanAuthor = video.author.replaceAll(' - Topic', '').trim();
    return Song(
      id: 'ytm_${video.id.value}',
      title: video.title,
      artist: cleanAuthor.isEmpty ? 'YouTube Music' : cleanAuthor,
      album: 'YouTube Music',
      albumArtist: cleanAuthor.isEmpty ? 'YouTube Music' : cleanAuthor,
      genre: 'YouTube Music',
      year: video.uploadDate?.year ?? 0,
      trackNumber: 0,
      discNumber: 0,
      duration: video.duration?.inMilliseconds ?? 0,
      filePath: 'ytm://${video.id.value}',
      fileName: '${video.id.value}.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: video.thumbnails.highResUrl,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  Future<List<Song>> searchTracks(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final searchList = await _yt.search.search(trimmed);
    final results = <Song>[];
    for (final video in searchList) {
      if (video.isLive) continue;
      results.add(videoToSong(video));
      if (results.length >= limit) break;
    }
    return results;
  }

  Future<List<Song>> getQuickPicks(String category) async {
    if (_quickPicksCache.containsKey(category)) {
      return _quickPicksCache[category]!;
    }
    final query = quickPickQueries[category] ?? '$category music';
    final songs = await searchTracks(query, limit: 15);
    _quickPicksCache[category] = songs;
    return songs;
  }

  Future<List<Song>> getRelatedSongs(String videoId, {int limit = 15}) async {
    final video = await _yt.videos.get(videoId);
    final related = await _yt.videos.getRelatedVideos(video);
    if (related == null) return const [];

    final results = <Song>[];
    for (final v in related) {
      if (v.isLive) continue;
      results.add(videoToSong(v));
      if (results.length >= limit) break;
    }
    return results;
  }

  Future<ResolvedAudioStream> resolveAudioStream(
    String videoId, {
    StreamQuality quality = StreamQuality.high,
  }) async {
    final cacheKey = '${videoId}_${quality.name}';
    final cached = _streamCache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.stream;
    }

    final manifest = await _yt.videos.streamsClient.getManifest(videoId);
    final audioStreams = manifest.audioOnly.sortByBitrate();
    if (audioStreams.isEmpty) {
      throw StateError('No audio stream available for video $videoId');
    }

    final AudioOnlyStreamInfo selected = switch (quality) {
      StreamQuality.low => audioStreams.first,
      StreamQuality.medium => audioStreams[audioStreams.length ~/ 2],
      StreamQuality.high => audioStreams.last,
    };

    final resolved = ResolvedAudioStream(
      url: selected.url.toString(),
      format: selected.container.name.toUpperCase(),
      bitrateKbps: selected.bitrate.kiloBitsPerSecond.round(),
    );

    _streamCache[cacheKey] = _CachedStreamEntry(
      resolved,
      DateTime.now().add(const Duration(minutes: 20)),
    );

    return resolved;
  }

  Future<Song> downloadTrackToLocal(
    Song ytmSong, {
    void Function(double progress)? onProgress,
  }) async {
    final videoId = extractVideoId(ytmSong.filePath);
    if (videoId == null) {
      throw ArgumentError('Song is not a YouTube Music track');
    }

    final manifest = await _yt.videos.streamsClient.getManifest(videoId);
    final audioStreams = manifest.audioOnly.sortByBitrate();
    if (audioStreams.isEmpty) {
      throw StateError('No downloadable audio stream for $videoId');
    }

    final streamInfo = audioStreams.last;
    final ext = streamInfo.container.name.toLowerCase();
    final docsDir = await getApplicationDocumentsDirectory();
    final downloadsDir = Directory(p.join(docsDir.path, 'downloads'));
    if (!await downloadsDir.exists()) {
      await downloadsDir.create(recursive: true);
    }

    final filePath = p.join(downloadsDir.path, '$videoId.$ext');
    final file = File(filePath);
    final sink = file.openWrite();

    final totalBytes = streamInfo.size.totalBytes;
    var downloadedBytes = 0;

    try {
      final stream = _yt.videos.streamsClient.get(streamInfo);
      await for (final chunk in stream) {
        sink.add(chunk);
        downloadedBytes += chunk.length;
        if (onProgress != null && totalBytes > 0) {
          onProgress((downloadedBytes / totalBytes).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }

    return ytmSong.copyWith(
      id: 'local_ytm_$videoId',
      filePath: filePath,
      fileName: '$videoId.$ext',
      format: ext.toUpperCase(),
      bitrate: streamInfo.bitrate.kiloBitsPerSecond.round(),
      fileSize: await file.length(),
      dateAdded: DateTime.now(),
    );
  }

  void dispose() {
    _ytClient?.close();
    _ytClient = null;
  }
}
