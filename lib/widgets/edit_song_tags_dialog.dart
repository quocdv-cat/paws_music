import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/song.dart';
import '../providers/database_provider.dart';
import '../providers/discovery_provider.dart';
import '../providers/music_library_provider.dart';
import '../providers/player_provider.dart';
import 'artwork_image.dart';

Future<bool> showEditSongTagsDialog(
  BuildContext context,
  WidgetRef ref,
  Song song, {
  Future<String?> Function()? artworkPicker,
  Future<Directory> Function()? artworkStorageDirProvider,
}) async {
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _EditSongTagsDialog(
      song: song,
      artworkPicker: artworkPicker,
      artworkStorageDirProvider: artworkStorageDirProvider,
    ),
  );
  return saved == true;
}

class _EditSongTagsDialog extends ConsumerStatefulWidget {
  const _EditSongTagsDialog({
    required this.song,
    this.artworkPicker,
    this.artworkStorageDirProvider,
  });

  final Song song;
  final Future<String?> Function()? artworkPicker;
  final Future<Directory> Function()? artworkStorageDirProvider;

  @override
  ConsumerState<_EditSongTagsDialog> createState() => _EditSongTagsDialogState();
}

class _EditSongTagsDialogState extends ConsumerState<_EditSongTagsDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleCtrl;
  late final TextEditingController _artistCtrl;
  late final TextEditingController _albumArtistCtrl;
  late final TextEditingController _albumCtrl;
  late final TextEditingController _genreCtrl;
  late final TextEditingController _yearCtrl;
  late final TextEditingController _trackCtrl;
  late final TextEditingController _discCtrl;

  String? _selectedArtworkPath;
  bool _artworkCleared = false;
  bool _artworkChanged = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final song = widget.song;
    _titleCtrl = TextEditingController(text: song.title);
    _artistCtrl = TextEditingController(text: song.artist);
    _albumArtistCtrl = TextEditingController(text: song.albumArtist);
    _albumCtrl = TextEditingController(text: song.album);
    _genreCtrl = TextEditingController(text: song.genre);
    _yearCtrl = TextEditingController(text: song.year > 0 ? '${song.year}' : '');
    _trackCtrl =
        TextEditingController(text: song.trackNumber > 0 ? '${song.trackNumber}' : '');
    _discCtrl =
        TextEditingController(text: song.discNumber > 0 ? '${song.discNumber}' : '');
    _selectedArtworkPath = song.artworkPath;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _artistCtrl.dispose();
    _albumArtistCtrl.dispose();
    _albumCtrl.dispose();
    _genreCtrl.dispose();
    _yearCtrl.dispose();
    _trackCtrl.dispose();
    _discCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickArtwork() async {
    try {
      String? pickedPath;
      if (widget.artworkPicker != null) {
        pickedPath = await widget.artworkPicker!();
      } else {
        final files = await FilePicker.pickFiles(type: FileType.image);
        if (files.isNotEmpty) {
          pickedPath = files.first.path;
        }
      }
      if (pickedPath == null || pickedPath.trim().isEmpty || !mounted) return;
      setState(() {
        _selectedArtworkPath = pickedPath!.trim();
        _artworkCleared = false;
        _artworkChanged = true;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to pick artwork: $e')),
        );
      }
    }
  }

  void _clearArtwork() {
    setState(() {
      _selectedArtworkPath = null;
      _artworkCleared = true;
      _artworkChanged = true;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSaving = true;
    });

    try {
      final title = _titleCtrl.text.trim();
      final artist = _artistCtrl.text.trim().isEmpty
          ? 'Unknown Artist'
          : _artistCtrl.text.trim();
      final albumArtist = _albumArtistCtrl.text.trim().isEmpty
          ? artist
          : _albumArtistCtrl.text.trim();
      final album = _albumCtrl.text.trim().isEmpty
          ? 'Unknown Album'
          : _albumCtrl.text.trim();
      final genre = _genreCtrl.text.trim().isEmpty
          ? 'Unknown Genre'
          : _genreCtrl.text.trim();
      final parsedYear = int.tryParse(_yearCtrl.text.trim());
      final year = (parsedYear != null && parsedYear >= 0) ? parsedYear : 0;
      final parsedTrack = int.tryParse(_trackCtrl.text.trim());
      final track = (parsedTrack != null && parsedTrack >= 0) ? parsedTrack : 0;
      final parsedDisc = int.tryParse(_discCtrl.text.trim());
      final disc = (parsedDisc != null && parsedDisc >= 0) ? parsedDisc : 0;

      String? persistedArtworkPath;
      if (_artworkChanged && !_artworkCleared && _selectedArtworkPath != null) {
        persistedArtworkPath = await _persistCustomArtwork(
          songId: widget.song.id,
          sourcePath: _selectedArtworkPath!,
          storageDirProvider: widget.artworkStorageDirProvider,
        );
      }

      await ref.read(songRepositoryProvider).updateSongMetadata(
            id: widget.song.id,
            title: title,
            artist: artist,
            album: album,
            albumArtist: albumArtist,
            genre: genre,
            year: year,
            trackNumber: track,
            discNumber: disc,
            artworkPath: persistedArtworkPath,
            clearArtwork: _artworkCleared,
          );

      final effectiveArtwork = _artworkCleared
          ? null
          : (persistedArtworkPath ?? widget.song.artworkPath);
      final updatedSong = Song(
        id: widget.song.id,
        title: title,
        artist: artist,
        album: album,
        albumArtist: albumArtist,
        genre: genre,
        year: year,
        trackNumber: track,
        discNumber: disc,
        duration: widget.song.duration,
        filePath: widget.song.filePath,
        fileName: widget.song.fileName,
        format: widget.song.format,
        bitrate: widget.song.bitrate,
        sampleRate: widget.song.sampleRate,
        fileSize: widget.song.fileSize,
        artworkPath: effectiveArtwork,
        dateAdded: widget.song.dateAdded,
        lastPlayed: widget.song.lastPlayed,
        playCount: widget.song.playCount,
        isFavorite: widget.song.isFavorite,
      );
      ref.read(audioPlayerServiceProvider).updateSongMetadata(updatedSong);

      if (!mounted) return;
      ref.invalidate(librarySongsProvider);
      ref.invalidate(albumsListProvider);
      ref.invalidate(artistsListProvider);
      ref.invalidate(genresListProvider);

      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save tags: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasArtwork =
        _selectedArtworkPath != null && _selectedArtworkPath!.trim().isNotEmpty;

    return AlertDialog(
      title: const Text('Edit Song Tags'),
      content: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ArtworkImage(
                    artworkPath: _selectedArtworkPath,
                    size: 64,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _isSaving ? null : _pickArtwork,
                          icon: const Icon(Icons.image_outlined, size: 18),
                          label: const Text('Pick Artwork'),
                        ),
                        if (hasArtwork)
                          TextButton.icon(
                            onPressed: _isSaving ? null : _clearArtwork,
                            icon: const Icon(Icons.clear_rounded, size: 18),
                            label: const Text('Clear'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _titleCtrl,
                decoration: const InputDecoration(labelText: 'Title'),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Title is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _artistCtrl,
                decoration: const InputDecoration(labelText: 'Artist'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _albumArtistCtrl,
                decoration: const InputDecoration(labelText: 'Album Artist'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _albumCtrl,
                decoration: const InputDecoration(labelText: 'Album'),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _genreCtrl,
                decoration: const InputDecoration(labelText: 'Genre'),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _yearCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Year'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _trackCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Track #'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _discCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'Disc #'),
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
          onPressed: _isSaving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _isSaving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Copies a picked local artwork file into app support storage so OS temporary
/// file-picker caches cannot invalidate the reference later.
Future<String> _persistCustomArtwork({
  required String songId,
  required String sourcePath,
  Future<Directory> Function()? storageDirProvider,
}) async {
  try {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) {
      return sourcePath;
    }
    final supportDir = storageDirProvider != null
        ? await storageDirProvider()
        : await getApplicationSupportDirectory();
    final artworkDir = Directory(p.join(supportDir.path, 'custom_artwork'));
    if (!await artworkDir.exists()) {
      await artworkDir.create(recursive: true);
    }
    final ext = p.extension(sourcePath).isNotEmpty ? p.extension(sourcePath) : '.jpg';
    final safeId = songId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final destPath = p.join(
      artworkDir.path,
      '${safeId}_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await sourceFile.copy(destPath);
    return destPath;
  } catch (_) {
    // Fall back safely to the picked path when app support storage is
    // unavailable (e.g., in headless unit/widget tests).
    return sourcePath;
  }
}
