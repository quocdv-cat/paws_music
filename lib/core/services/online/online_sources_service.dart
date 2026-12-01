import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/song.dart';

class SubsonicConfig {
  const SubsonicConfig({
    required this.serverUrl,
    required this.username,
    required this.password,
  });

  final String serverUrl;
  final String username;
  final String password;

  bool get isConfigured =>
      serverUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl,
        'username': username,
        'password': password,
      };

  factory SubsonicConfig.fromJson(Map<String, dynamic> json) {
    return SubsonicConfig(
      serverUrl: json['serverUrl'] as String? ?? '',
      username: json['username'] as String? ?? '',
      password: json['password'] as String? ?? '',
    );
  }
}

class RadioStation {
  const RadioStation({
    required this.id,
    required this.name,
    required this.genre,
    required this.streamUrl,
    this.logoUrl,
    this.isCustom = false,
  });

  final String id;
  final String name;
  final String genre;
  final String streamUrl;
  final String? logoUrl;
  final bool isCustom;

  Song toSong() {
    return Song(
      id: 'radio_$id',
      title: name,
      artist: genre,
      album: 'Internet Radio',
      albumArtist: 'Live Stream',
      genre: genre,
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: 0,
      filePath: streamUrl,
      fileName: '$id.stream',
      format: 'RADIO',
      bitrate: 128,
      sampleRate: 44100,
      fileSize: 0,
      artworkPath: logoUrl,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'genre': genre,
        'streamUrl': streamUrl,
        'logoUrl': logoUrl,
        'isCustom': isCustom,
      };

  factory RadioStation.fromJson(Map<String, dynamic> json) {
    return RadioStation(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? 'Radio Station',
      genre: json['genre'] as String? ?? 'Live Radio',
      streamUrl: json['streamUrl'] as String? ?? '',
      logoUrl: json['logoUrl'] as String?,
      isCustom: json['isCustom'] as bool? ?? true,
    );
  }
}

class OnlineSourcesService {
  OnlineSourcesService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  static const _keySubsonicConfig = 'subsonic_config_json';
  static const _keyCustomStations = 'custom_radio_stations';

  static const List<RadioStation> builtInStations = [
    RadioStation(
      id: 'somafm_groovesalad',
      name: 'SomaFM: Groove Salad',
      genre: 'Ambient / Chillout',
      streamUrl: 'https://ice1.somafm.com/groovesalad-128-mp3',
    ),
    RadioStation(
      id: 'somafm_dronezone',
      name: 'SomaFM: Drone Zone',
      genre: 'Atmospheric Ambient',
      streamUrl: 'https://ice1.somafm.com/dronezone-128-mp3',
    ),
    RadioStation(
      id: 'somafm_defcon',
      name: 'SomaFM: DEF CON Radio',
      genre: 'Electronic / Focus',
      streamUrl: 'https://ice1.somafm.com/defcon-128-mp3',
    ),
    RadioStation(
      id: 'nightride_synthwave',
      name: 'Nightride FM',
      genre: 'Synthwave / Retrowave',
      streamUrl: 'https://stream.nightride.fm/nightride.m4a',
    ),
    RadioStation(
      id: 'radioparadise_main',
      name: 'Radio Paradise Main Mix',
      genre: 'Eclectic Rock / Indie',
      streamUrl: 'https://stream.radioparadise.com/aac-320',
    ),
  ];

  // ==================== Radio Stations ====================

  Future<List<RadioStation>> getAllRadioStations() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyCustomStations);
    final custom = <RadioStation>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            custom.add(RadioStation.fromJson(item));
          }
        }
      } catch (_) {}
    }
    return [...custom, ...builtInStations];
  }

  Future<void> addCustomStation(RadioStation station) async {
    final prefs = await SharedPreferences.getInstance();
    final all = await getAllRadioStations();
    final custom = all.where((s) => s.isCustom).toList()..add(station);
    await prefs.setString(
      _keyCustomStations,
      jsonEncode(custom.map((s) => s.toJson()).toList()),
    );
  }

  Future<void> removeCustomStation(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final all = await getAllRadioStations();
    final custom = all.where((s) => s.isCustom && s.id != id).toList();
    await prefs.setString(
      _keyCustomStations,
      jsonEncode(custom.map((s) => s.toJson()).toList()),
    );
  }

  // ==================== Subsonic / Navidrome ====================

  Future<SubsonicConfig?> getSubsonicConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keySubsonicConfig);
    if (raw == null || raw.isEmpty) return null;
    try {
      return SubsonicConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSubsonicConfig(SubsonicConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keySubsonicConfig, jsonEncode(config.toJson()));
  }

  Future<void> clearSubsonicConfig() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keySubsonicConfig);
  }

  static Map<String, String> buildAuthParams(
    SubsonicConfig config, {
    String? saltOverride,
  }) {
    final salt = saltOverride ??
        List.generate(8, (_) => Random().nextInt(36).toRadixString(36)).join();
    final token = md5.convert(utf8.encode('${config.password}$salt')).toString();
    return {
      'u': config.username.trim(),
      't': token,
      's': salt,
      'v': '1.16.1',
      'c': 'PawsMusic',
      'f': 'json',
    };
  }

  Uri _buildEndpoint(
    SubsonicConfig config,
    String path, [
    Map<String, String> extra = const {},
  ]) {
    var base = config.serverUrl.trim();
    if (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    final uri = Uri.parse('$base/rest/$path');
    return uri.replace(
      queryParameters: {
        ...buildAuthParams(config),
        ...extra,
      },
    );
  }

  Future<bool> testConnection(SubsonicConfig config) async {
    try {
      final uri = _buildEndpoint(config, 'ping.view');
      final res = await _client.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return false;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final subsonic = data['subsonic-response'] as Map<String, dynamic>?;
      return subsonic?['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }

  Future<List<Song>> searchSubsonic(SubsonicConfig config, String query) async {
    final uri = _buildEndpoint(config, 'search3.view', {
      'query': query,
      'songCount': '30',
      'albumCount': '0',
      'artistCount': '0',
    });
    final res = await _client.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return const [];

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final subsonic = data['subsonic-response'] as Map<String, dynamic>?;
    final result3 = subsonic?['searchResult3'] as Map<String, dynamic>?;
    final rawSongs = result3?['song'] as List<dynamic>? ?? [];
    return _mapSubsonicSongs(config, rawSongs);
  }

  Future<List<Song>> getRandomSongs(SubsonicConfig config, {int size = 25}) async {
    final uri = _buildEndpoint(config, 'getRandomSongs.view', {
      'size': size.toString(),
    });
    final res = await _client.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return const [];

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final subsonic = data['subsonic-response'] as Map<String, dynamic>?;
    final randomSongs = subsonic?['randomSongs'] as Map<String, dynamic>?;
    final rawSongs = randomSongs?['song'] as List<dynamic>? ?? [];
    return _mapSubsonicSongs(config, rawSongs);
  }

  List<Song> _mapSubsonicSongs(SubsonicConfig config, List<dynamic> rawSongs) {
    final songs = <Song>[];
    for (final item in rawSongs) {
      if (item is! Map<String, dynamic>) continue;
      final id = item['id']?.toString() ?? '';
      if (id.isEmpty) continue;

      final streamUri = _buildEndpoint(config, 'stream.view', {'id': id});
      final coverId = item['coverArt']?.toString();
      final coverUri = coverId != null && coverId.isNotEmpty
          ? _buildEndpoint(config, 'getCoverArt.view', {'id': coverId, 'size': '400'})
              .toString()
          : null;

      songs.add(
        Song(
          id: 'sub_$id',
          title: item['title'] as String? ?? 'Unknown Title',
          artist: item['artist'] as String? ?? 'Unknown Artist',
          album: item['album'] as String? ?? 'Unknown Album',
          albumArtist: item['artist'] as String? ?? 'Unknown Artist',
          genre: item['genre'] as String? ?? 'Subsonic',
          year: (item['year'] as num?)?.toInt() ?? 0,
          trackNumber: (item['track'] as num?)?.toInt() ?? 0,
          discNumber: (item['discNumber'] as num?)?.toInt() ?? 0,
          duration: ((item['duration'] as num?)?.toInt() ?? 0) * 1000,
          filePath: streamUri.toString(),
          fileName: '$id.${item['suffix'] ?? 'mp3'}',
          format: (item['suffix'] as String? ?? 'STREAM').toUpperCase(),
          bitrate: (item['bitRate'] as num?)?.toInt() ?? 0,
          sampleRate: (item['samplingRate'] as num?)?.toInt() ?? 44100,
          fileSize: (item['size'] as num?)?.toInt() ?? 0,
          artworkPath: coverUri,
          dateAdded: DateTime.now(),
          lastPlayed: null,
          playCount: 0,
          isFavorite: false,
        ),
      );
    }
    return songs;
  }
}
