import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../database/app_database.dart';

class BackupRestoreResult {
  const BackupRestoreResult({
    required this.playlistsRestored,
    required this.favoritesRestored,
  });

  final int playlistsRestored;
  final int favoritesRestored;
}

class BackupService {
  BackupService(this._database);

  final AppDatabase _database;

  Future<Map<String, dynamic>> buildBackupPayload() async {
    final songs = await _database.select(_database.musicSongs).get();
    final playlists = await _database.select(_database.playlists).get();
    final entries = await _database.select(_database.playlistEntries).get();

    final favoritePaths = songs
        .where((s) => s.isFavorite)
        .map((s) => s.filePath)
        .toList();

    final songPathById = {for (final s in songs) s.id: s.filePath};

    final playlistMaps = playlists.map((pl) {
      final plEntries = entries
          .where((e) => e.playlistId == pl.id)
          .toList()
        ..sort((a, b) => a.position.compareTo(b.position));
      return {
        'id': pl.id,
        'name': pl.name,
        'description': pl.description,
        'songPaths': plEntries
            .map((e) => songPathById[e.songId])
            .whereType<String>()
            .toList(),
      };
    }).toList();

    final prefs = await SharedPreferences.getInstance();
    final eqJson = prefs.getString('paws_equalizer_settings');

    return {
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'favorites': favoritePaths,
      'playlists': playlistMaps,
      if (eqJson != null) 'equalizer': jsonDecode(eqJson),
    };
  }

  Future<File> exportAndShareBackup() async {
    final payload = await buildBackupPayload();
    final dir = await getApplicationDocumentsDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    final file = File(p.join(dir.path, 'paws_music_backup_$ts.json'));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
      flush: true,
    );

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path)],
        text: 'Pawse Library Backup',
      ),
    );
    return file;
  }

  Future<BackupRestoreResult?> importBackupFromPicker() async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
    );
    if (picked.isEmpty) return null;
    final path = picked.first.path;
    if (path == null) return null;

    final content = await File(path).readAsString();
    return restoreFromJsonString(content);
  }

  Future<BackupRestoreResult> restoreFromJsonString(String jsonStr) async {
    final decoded = jsonDecode(jsonStr);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Backup JSON root must be an object.');
    }
    final data = decoded;
    final allSongs = await _database.select(_database.musicSongs).get();
    final songByPath = {
      for (final s in allSongs) s.filePath.toLowerCase(): s,
    };

    var favoritesRestored = 0;
    var playlistsRestored = 0;

    await _database.transaction(() async {
      final favPaths = (data['favorites'] as List<dynamic>? ?? [])
          .whereType<String>()
          .map((e) => e.toLowerCase());
      for (final path in favPaths) {
        final song = songByPath[path];
        if (song != null) {
          await (_database.update(_database.musicSongs)
                ..where((t) => t.id.equals(song.id)))
              .write(const MusicSongsCompanion(isFavorite: Value(true)));
          favoritesRestored++;
        }
      }

      final playlists = data['playlists'] as List<dynamic>? ?? [];
      for (final item in playlists) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id'] as String?;
        final name = item['name'] as String?;
        if (id == null || name == null || name.trim().isEmpty) continue;

        await _database.into(_database.playlists).insert(
              PlaylistsCompanion(
                id: Value(id),
                name: Value(name),
                description: Value(item['description'] as String? ?? ''),
              ),
              mode: InsertMode.insertOrIgnore,
            );

        final songPaths = (item['songPaths'] as List<dynamic>? ?? [])
            .whereType<String>();
        var pos = 0;
        for (final sp in songPaths) {
          final song = songByPath[sp.toLowerCase()];
          if (song != null) {
            await _database.into(_database.playlistEntries).insert(
                  PlaylistEntriesCompanion(
                    playlistId: Value(id),
                    songId: Value(song.id),
                    position: Value(pos++),
                  ),
                  mode: InsertMode.insertOrIgnore,
                );
          }
        }
        playlistsRestored++;
      }
    });

    if (data['equalizer'] is Map<String, dynamic>) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'paws_equalizer_settings',
        jsonEncode(data['equalizer']),
      );
    }

    return BackupRestoreResult(
      playlistsRestored: playlistsRestored,
      favoritesRestored: favoritesRestored,
    );
  }
}
