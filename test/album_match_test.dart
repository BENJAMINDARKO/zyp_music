import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/utils/album_match.dart';
import 'package:zyp_music/domain/entities/album.dart';
import 'package:zyp_music/domain/entities/video.dart';

SongOnAlbum song(String id, String title, String artist, String? album) =>
    (id: id, title: title, artist: artist, albumId: album);

void main() {
  const adura = Track(id: 'v1', title: 'Adura', author: 'Mohbad');

  test('the same video wins over a song with the same name', () {
    expect(
      albumIdFromSongs(adura, [
        song('x', 'Adura', 'Mohbad', 'other'),
        song('v1', 'Adura', 'Mohbad', 'right'),
      ]),
      'right',
    );
    expect(
      albumIdFromSongs(const Track(id: 'unified_v1', title: '?'),
          [song('v1', 'Adura', 'Mohbad', 'right')]),
      'right',
    );
  });

  test('otherwise title and artist must both fit', () {
    expect(albumIdFromSongs(adura, [song('x', 'Adura', 'Someone', 'a')]), isNull);
    expect(albumIdFromSongs(adura, [song('x', 'Adura 2', 'Mohbad', 'a')]), isNull);
    expect(albumIdFromSongs(adura, [song('x', 'Adura', 'Mohbad', null)]), isNull);
    expect(
      albumIdFromSongs(
        const Track(id: 'y', title: 'Mohbad - Adura (Official Video)', author: 'Mohbad'),
        [song('x', 'ADURA', 'Mohbad', 'a')],
      ),
      'a',
    );
  });

  test('titles in other alphabets are told apart', () {
    const track = Track(id: 'y', title: 'Кукушка', author: 'Кино');
    expect(albumIdFromSongs(track, [song('x', 'Пачка', 'Кино', 'a')]), isNull);
    expect(albumIdFromSongs(track, [song('x', 'Кукушка', 'Кино', 'b')]), 'b');
  });

  test('albums never fall back to the first result', () {
    const albums = [
      Album(id: 'wrong', title: 'Adura', artistName: 'Someone'),
      Album(id: 'nameless', title: 'Adura'),
      Album(id: 'single', title: 'Adura', artistName: 'Mohbad'),
      Album(id: 'ep', title: 'Light (EP)', artistName: 'Mohbad'),
    ];
    expect(albumIdFromAlbums(adura, albums), 'single');
    expect(
        albumIdFromAlbums(
            const Track(id: 'v', title: 'Adura', author: 'Mohbad', album: 'Light'),
            albums),
        'ep');
    expect(albumIdFromAlbums(adura, albums.take(2).toList()), isNull);
  });
}
