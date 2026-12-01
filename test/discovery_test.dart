import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/search_repository.dart';

void main() {
  group('Discovery Models & SearchResult Tests', () {
    test('SearchResult empty state logic', () {
      const emptyResult = SearchResult();
      expect(emptyResult.isEmpty, isTrue);
      expect(emptyResult.isNotEmpty, isFalse);
      expect(emptyResult.totalCount, equals(0));
    });

    test('AlbumInfo model initialization', () {
      const album = AlbumInfo(
        name: 'Greatest Hits',
        artist: 'The Band',
        year: 2024,
        songCount: 12,
        totalDurationMs: 3600000,
        artworkPath: '/path/to/art.jpg',
      );

      expect(album.name, 'Greatest Hits');
      expect(album.artist, 'The Band');
      expect(album.year, 2024);
      expect(album.songCount, 12);
      expect(album.totalDurationMs, 3600000);
      expect(album.artworkPath, '/path/to/art.jpg');
    });

    test('ArtistInfo model initialization', () {
      const artist = ArtistInfo(
        name: 'Superstar',
        songCount: 25,
        albumCount: 3,
        artworkPath: '/path/to/artist.jpg',
      );

      expect(artist.name, 'Superstar');
      expect(artist.songCount, 25);
      expect(artist.albumCount, 3);
      expect(artist.artworkPath, '/path/to/artist.jpg');
    });
  });
}

