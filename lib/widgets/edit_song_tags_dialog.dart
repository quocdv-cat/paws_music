import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/song.dart';
import '../providers/database_provider.dart';
import '../providers/discovery_provider.dart';
import '../providers/music_library_provider.dart';

Future<bool> showEditSongTagsDialog(
  BuildContext context,
  WidgetRef ref,
  Song song,
) async {
  final titleCtrl = TextEditingController(text: song.title);
  final artistCtrl = TextEditingController(text: song.artist);
  final albumCtrl = TextEditingController(text: song.album);
  final genreCtrl = TextEditingController(text: song.genre);
  final yearCtrl = TextEditingController(text: song.year > 0 ? '${song.year}' : '');
  final trackCtrl = TextEditingController(text: song.trackNumber > 0 ? '${song.trackNumber}' : '');
  final formKey = GlobalKey<FormState>();

  bool? saved;
  try {
    saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit Song Tags'),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Title'),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Title is required' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: artistCtrl,
                  decoration: const InputDecoration(labelText: 'Artist'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: albumCtrl,
                  decoration: const InputDecoration(labelText: 'Album'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: genreCtrl,
                  decoration: const InputDecoration(labelText: 'Genre'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: yearCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Year'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: trackCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Track #'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final title = titleCtrl.text.trim();
              final artist = artistCtrl.text.trim().isEmpty
                  ? 'Unknown Artist'
                  : artistCtrl.text.trim();
              final album = albumCtrl.text.trim().isEmpty
                  ? 'Unknown Album'
                  : albumCtrl.text.trim();
              final genre = genreCtrl.text.trim().isEmpty
                  ? 'Unknown Genre'
                  : genreCtrl.text.trim();
              final year = int.tryParse(yearCtrl.text.trim()) ?? 0;
              final track = int.tryParse(trackCtrl.text.trim()) ?? 0;

              await ref.read(songRepositoryProvider).updateSongMetadata(
                    id: song.id,
                    title: title,
                    artist: artist,
                    album: album,
                    albumArtist: artist,
                    genre: genre,
                    year: year,
                    trackNumber: track,
                  );

              ref.invalidate(librarySongsProvider);
              ref.invalidate(albumsListProvider);
              ref.invalidate(artistsListProvider);
              ref.invalidate(genresListProvider);

              if (context.mounted) {
                Navigator.pop(context, true);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  } finally {
    titleCtrl.dispose();
    artistCtrl.dispose();
    albumCtrl.dispose();
    genreCtrl.dispose();
    yearCtrl.dispose();
    trackCtrl.dispose();
  }

  return saved == true;
}
