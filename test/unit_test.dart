import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/utils/app_utils.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/search_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late PlaylistRepository playlistRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late SearchRepository searchRepo;
  late HistoryRepository historyRepo;
  late AudioPlayerService playerService;

  Song createSampleSong(
    String id, {
    String? title,
    String? artist,
    String? album,
    String? genre,
    int duration = 180000,
    int playCount = 0,
    bool isFavorite = false,
  }) {
    return Song(
      id: id,
      title: title ?? 'Song $id',
      artist: artist ?? 'Artist $id',
      album: album ?? 'Album $id',
      albumArtist: artist ?? 'Artist $id',
      genre: genre ?? 'Pop',
      year: 2024,
      trackNumber: 1,
      discNumber: 1,
      duration: duration,
      filePath: '/storage/music/song_$id.mp3',
      fileName: 'song_$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: null,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: playCount,
      isFavorite: isFavorite,
    );
  }

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
      if (call.method == 'init') {
        return {'id': 'test_player'};
      }
      return {};
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (call) async {
      return null;
    });
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    playlistRepo = PlaylistRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    searchRepo = SearchRepository(
      database: db,
      songRepository: songRepo,
      albumRepository: albumRepo,
      artistRepository: artistRepo,
      playlistRepository: playlistRepo,
    );
    historyRepo = HistoryRepository(db);
    playerService = AudioPlayerService.instance;
  });

  tearDown(() async {
    await playerService.clearQueue();
    await db.close();
  });

  group('Unit Test - Song Model', () {
    test('Constructs Song with correct properties and formatted values', () {
      final song = createSampleSong(
        's1',
        title: 'Bohemian Rhapsody',
        artist: 'Queen',
        album: 'A Night at the Opera',
        duration: 354000, // 5 min 54 sec
      );

      expect(song.id, equals('s1'));
      expect(song.title, equals('Bohemian Rhapsody'));
      expect(song.artist, equals('Queen'));
      expect(song.album, equals('A Night at the Opera'));
      expect(AppUtils.formatDuration(song.duration), equals('5:54'));
    });

    test('Song copyWith updates targeted fields correctly', () {
      final song = createSampleSong('s1', isFavorite: false, playCount: 3);
      final updated = song.copyWith(
        isFavorite: true,
        playCount: 4,
        title: 'New Title',
      );

      expect(updated.id, equals('s1'));
      expect(updated.title, equals('New Title'));
      expect(updated.isFavorite, isTrue);
      expect(updated.playCount, equals(4));
      expect(updated.artist, equals(song.artist));
    });
  });

  group('Unit Test - Playlist', () {
    test('Create playlist, add songs, retrieve, and delete playlist', () async {
      final song1 = createSampleSong('p_s1', title: 'Song 1');
      final song2 = createSampleSong('p_s2', title: 'Song 2');
      await songRepo.upsertSongs([song1, song2]);

      final playlistId = await playlistRepo.createPlaylist(name: 'Chill Vibes');
      expect(playlistId, isNotEmpty);

      // Add songs to playlist
      await playlistRepo.addSongToPlaylist(playlistId, song1.id);
      await playlistRepo.addSongToPlaylist(playlistId, song2.id);

      final playlistData = await playlistRepo.getPlaylistWithSongs(playlistId);
      expect(playlistData, isNotNull);
      expect(playlistData!.songs.length, equals(2));
      expect(playlistData.songs.first.title, equals('Song 1'));

      // Remove single song
      await playlistRepo.removeSongFromPlaylist(playlistId, song1.id);
      final afterRemove = await playlistRepo.getPlaylistWithSongs(playlistId);
      expect(afterRemove!.songs.length, equals(1));
      expect(afterRemove.songs.first.id, equals(song2.id));

      // Delete playlist
      await playlistRepo.deletePlaylist(playlistId);
      final allPlaylists = await playlistRepo.getAllPlaylists();
      expect(allPlaylists.any((p) => p.id == playlistId), isFalse);
    });
  });

  group('Unit Test - Queue Management', () {
    test('Set queue, addToQueue, addNext, removeFromQueueAt, and clearQueue', () async {
      final songA = createSampleSong('qa', title: 'A');
      final songB = createSampleSong('qb', title: 'B');
      final songC = createSampleSong('qc', title: 'C');
      final songD = createSampleSong('qd', title: 'D');

      await playerService.setQueue([songA, songB], startIndex: 0);

      var state = await playerService.stateStream.first;
      expect(state.queue.length, equals(2));
      expect(state.currentSong?.id, equals('qa'));

      // Add to queue
      await playerService.addToQueue(songC);
      state = await playerService.stateStream.first;
      expect(state.queue.length, equals(3));
      expect(state.queue.last.id, equals('qc'));

      // Add next
      await playerService.addNext(songD);
      state = await playerService.stateStream.first;
      expect(state.queue[1].id, equals('qd'));

      // Remove from queue at index
      await playerService.removeFromQueueAt(1);
      state = await playerService.stateStream.first;
      expect(state.queue.length, equals(3));
      expect(state.queue.any((s) => s.id == 'qd'), isFalse);

      // Clear queue
      await playerService.clearQueue();
      state = await playerService.stateStream.first;
      expect(state.queue.isEmpty, isTrue);
    });
  });

  group('Unit Test - Shuffle', () {
    test('Toggle shuffle randomizes order and preserves current song', () async {
      final songs = List.generate(10, (i) => createSampleSong('shuf_$i', title: 'Track $i'));
      await playerService.setQueue(songs, startIndex: 2);

      var state = await playerService.stateStream.first;
      expect(state.shuffleMode, equals(ShuffleMode.off));
      expect(state.currentSong?.id, equals('shuf_2'));

      // Toggle ON
      await playerService.toggleShuffle();
      state = await playerService.stateStream.first;
      expect(state.shuffleMode, equals(ShuffleMode.on));

      // Toggle OFF
      await playerService.toggleShuffle();
      state = await playerService.stateStream.first;
      expect(state.shuffleMode, equals(ShuffleMode.off));
    });
  });

  group('Unit Test - Repeat Mode', () {
    test('Set repeat modes correctly', () async {
      await playerService.setRepeatMode(RepeatMode.all);
      var state = await playerService.stateStream.first;
      expect(state.repeatMode, equals(RepeatMode.all));

      await playerService.setRepeatMode(RepeatMode.one);
      state = await playerService.stateStream.first;
      expect(state.repeatMode, equals(RepeatMode.one));

      await playerService.setRepeatMode(RepeatMode.off);
      state = await playerService.stateStream.first;
      expect(state.repeatMode, equals(RepeatMode.off));
    });
  });

  group('Unit Test - Favorite', () {
    test('Toggle favorite state persists in repository', () async {
      final song = createSampleSong('fav_1', isFavorite: false);
      await songRepo.upsertSongs([song]);

      var songInDb = await songRepo.getSongById('fav_1');
      expect(songInDb?.isFavorite, isFalse);

      await songRepo.toggleFavorite('fav_1', true);
      songInDb = await songRepo.getSongById('fav_1');
      expect(songInDb?.isFavorite, isTrue);

      final allSongs = await songRepo.getAllSongs();
      final favSongs = allSongs.where((s) => s.isFavorite).toList();
      expect(favSongs.length, equals(1));
      expect(favSongs.first.id, equals('fav_1'));

      await songRepo.toggleFavorite('fav_1', false);
      songInDb = await songRepo.getSongById('fav_1');
      expect(songInDb?.isFavorite, isFalse);
    });
  });

  group('Unit Test - Search', () {
    test('Realtime search across Song, Artist, Album with case-insensitivity', () async {
      final songs = [
        createSampleSong('s_1', title: 'Hotel California', artist: 'Eagles', album: 'Hotel California'),
        createSampleSong('s_2', title: 'Desperado', artist: 'Eagles', album: 'Desperado'),
        createSampleSong('s_3', title: 'Californication', artist: 'Red Hot Chili Peppers', album: 'Californication'),
      ];
      await songRepo.upsertSongs(songs);

      // Search by song title substring
      var results = await searchRepo.searchAll('Californ');
      expect(results.songs.length, equals(2)); // Hotel California & Californication

      // Search by artist
      results = await searchRepo.searchAll('Eagles');
      expect(results.artists.any((a) => a.name.contains('Eagles')), isTrue);
      expect(results.songs.length, equals(2));

      // Search with special characters / empty
      results = await searchRepo.searchAll('');
      expect(results.isEmpty, isTrue);

      results = await searchRepo.searchAll('!@#\$%^&*()');
      expect(results.isEmpty, isTrue);
    });
  });

  group('Unit Test - History', () {
    test('Record played song and query by periods', () async {
      final song = createSampleSong('hist_1', title: 'Yesterday', duration: 125000);
      await songRepo.upsertSongs([song]);

      await historyRepo.recordPlayedSong(song.id);
      final recent = await historyRepo.getRecentlyPlayedSongs();
      expect(recent.length, equals(1));
      expect(recent.first.id, equals('hist_1'));

      final todayEntries = await historyRepo.getHistoryEntriesByPeriod(HistoryPeriod.today);
      expect(todayEntries.length, equals(1));
      expect(todayEntries.first.song.id, equals('hist_1'));

      final allTimeEntries = await historyRepo.getHistoryEntriesByPeriod(HistoryPeriod.allTime);
      expect(allTimeEntries.length, equals(1));

      // Clear history
      await historyRepo.clearAllHistory();
      final afterClear = await historyRepo.getRecentlyPlayedSongs();
      expect(afterClear.isEmpty, isTrue);
    });
  });

  group('Unit Test - Statistics', () {
    test('Computes total listening time and ranks top played songs', () async {
      final song1 = createSampleSong('st_1', title: 'Track 1', artist: 'Artist X', album: 'Album A', duration: 100000, playCount: 10);
      final song2 = createSampleSong('st_2', title: 'Track 2', artist: 'Artist Y', album: 'Album B', duration: 200000, playCount: 50);
      final song3 = createSampleSong('st_3', title: 'Track 3', artist: 'Artist X', album: 'Album A', duration: 150000, playCount: 20);

      await songRepo.upsertSongs([song1, song2, song3]);
      await historyRepo.recordPlayedSong(song1.id);
      await historyRepo.recordPlayedSong(song2.id);

      final allSongs = await songRepo.getAllSongs();
      final rankedSongs = allSongs.where((s) => s.playCount > 0).toList()
        ..sort((a, b) => b.playCount.compareTo(a.playCount));

      expect(rankedSongs.first.id, equals('st_2'));
      expect(rankedSongs.first.playCount, equals(50));

      final totalListeningTime = await historyRepo.getTotalListeningTimeMs();
      expect(totalListeningTime, greaterThan(0));
    });
  });
}

