import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';

class Song {
  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.genre,
    required this.year,
    required this.trackNumber,
    required this.discNumber,
    required this.duration,
    required this.filePath,
    required this.fileName,
    required this.format,
    required this.bitrate,
    required this.sampleRate,
    required this.fileSize,
    required this.artworkPath,
    required this.dateAdded,
    this.lastPlayed,
    required this.playCount,
    required this.isFavorite,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final String albumArtist;
  final String genre;
  final int year;
  final int trackNumber;
  final int discNumber;
  final int duration;
  final String filePath;
  final String fileName;
  final String format;
  final int bitrate;
  final int sampleRate;
  final int fileSize;
  final String? artworkPath;
  final DateTime dateAdded;
  final DateTime? lastPlayed;
  final int playCount;
  final bool isFavorite;

  factory Song.fromDriftRow(MusicSong row) {
    return Song(
      id: row.id,
      title: row.title,
      artist: row.artist,
      album: row.album,
      albumArtist: row.albumArtist,
      genre: row.genre,
      year: row.year,
      trackNumber: row.trackNumber,
      discNumber: row.discNumber,
      duration: row.duration,
      filePath: row.filePath,
      fileName: row.fileName,
      format: row.format,
      bitrate: row.bitrate,
      sampleRate: row.sampleRate,
      fileSize: row.fileSize,
      artworkPath: row.artworkPath,
      dateAdded: row.dateAdded,
      lastPlayed: row.lastPlayed,
      playCount: row.playCount,
      isFavorite: row.isFavorite,
    );
  }

  MusicSongsCompanion toCompanion() {
    return MusicSongsCompanion(
      id: Value(id),
      title: Value(title),
      artist: Value(artist),
      album: Value(album),
      albumArtist: Value(albumArtist),
      genre: Value(genre),
      year: Value(year),
      trackNumber: Value(trackNumber),
      discNumber: Value(discNumber),
      duration: Value(duration),
      filePath: Value(filePath),
      fileName: Value(fileName),
      format: Value(format),
      bitrate: Value(bitrate),
      sampleRate: Value(sampleRate),
      fileSize: Value(fileSize),
      artworkPath: Value(artworkPath),
      dateAdded: Value(dateAdded),
      lastPlayed: Value(lastPlayed),
      playCount: Value(playCount),
      isFavorite: Value(isFavorite),
    );
  }

  Song copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? genre,
    int? year,
    int? trackNumber,
    int? discNumber,
    int? duration,
    String? filePath,
    String? fileName,
    String? format,
    int? bitrate,
    int? sampleRate,
    int? fileSize,
    String? artworkPath,
    DateTime? dateAdded,
    DateTime? lastPlayed,
    int? playCount,
    bool? isFavorite,
  }) {
    return Song(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      genre: genre ?? this.genre,
      year: year ?? this.year,
      trackNumber: trackNumber ?? this.trackNumber,
      discNumber: discNumber ?? this.discNumber,
      duration: duration ?? this.duration,
      filePath: filePath ?? this.filePath,
      fileName: fileName ?? this.fileName,
      format: format ?? this.format,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      fileSize: fileSize ?? this.fileSize,
      artworkPath: artworkPath ?? this.artworkPath,
      dateAdded: dateAdded ?? this.dateAdded,
      lastPlayed: lastPlayed ?? this.lastPlayed,
      playCount: playCount ?? this.playCount,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'album': album,
      'albumArtist': albumArtist,
      'genre': genre,
      'year': year,
      'trackNumber': trackNumber,
      'discNumber': discNumber,
      'duration': duration,
      'filePath': filePath,
      'fileName': fileName,
      'format': format,
      'bitrate': bitrate,
      'sampleRate': sampleRate,
      'fileSize': fileSize,
      'artworkPath': artworkPath,
      'dateAdded': dateAdded.toIso8601String(),
      'lastPlayed': lastPlayed?.toIso8601String(),
      'playCount': playCount,
      'isFavorite': isFavorite,
    };
  }

  factory Song.fromJson(Map<String, dynamic> json) {
    return Song(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Unknown Title',
      artist: json['artist'] as String? ?? 'Unknown Artist',
      album: json['album'] as String? ?? 'Unknown Album',
      albumArtist: json['albumArtist'] as String? ?? 'Unknown Artist',
      genre: json['genre'] as String? ?? 'Unknown Genre',
      year: (json['year'] as num?)?.toInt() ?? 0,
      trackNumber: (json['trackNumber'] as num?)?.toInt() ?? 0,
      discNumber: (json['discNumber'] as num?)?.toInt() ?? 0,
      duration: (json['duration'] as num?)?.toInt() ?? 0,
      filePath: json['filePath'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      format: json['format'] as String? ?? 'UNKNOWN',
      bitrate: (json['bitrate'] as num?)?.toInt() ?? 0,
      sampleRate: (json['sampleRate'] as num?)?.toInt() ?? 0,
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      artworkPath: json['artworkPath'] as String?,
      dateAdded: DateTime.tryParse(json['dateAdded'] as String? ?? '') ?? DateTime.now(),
      lastPlayed: json['lastPlayed'] != null
          ? DateTime.tryParse(json['lastPlayed'] as String)
          : null,
      playCount: (json['playCount'] as num?)?.toInt() ?? 0,
      isFavorite: json['isFavorite'] as bool? ?? false,
    );
  }
}
