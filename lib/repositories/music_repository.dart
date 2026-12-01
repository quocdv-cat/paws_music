import '../models/song.dart';

abstract class MusicRepository {
  Future<List<Song>> fetchSongs();
  Future<List<Song>> fetchFavorites();
  Future<List<Song>> fetchByArtist(String artistId);
  Future<List<Song>> fetchByAlbum(String albumId);
}
