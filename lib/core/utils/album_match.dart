import '../../domain/entities/album.dart';
import '../../domain/entities/video.dart';

/// A song from a search, with the album it is on.
typedef SongOnAlbum = ({String id, String title, String artist, String? albumId});

/// Lower case without brackets, punctuation or extra spaces. Letters of every
/// alphabet stay.
String _plain(String? s) => (s ?? '')
    .toLowerCase()
    .replaceAll(RegExp(r'[(\[].*?[)\]]'), ' ')
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ')
    .trim();

bool _sameArtist(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  return ' $a '.contains(' $b ') || ' $b '.contains(' $a ');
}

/// The song's own title, without "Artist - " in front of it.
String _title(Track track) {
  final title = _plain(track.title);
  final artist = _plain(track.author);
  return artist.isNotEmpty && title.startsWith('$artist ')
      ? title.substring(artist.length + 1)
      : title;
}

/// The album [track] is on, going by songs a search found, or null when none
/// of them is this song.
String? albumIdFromSongs(Track track, List<SongOnAlbum> songs) {
  final onAlbum = songs.where((s) => s.albumId?.isNotEmpty ?? false).toList();
  final id = track.id.replaceFirst('unified_', '');
  for (final s in onAlbum) {
    if (s.id == id) return s.albumId;
  }
  final title = _title(track);
  final artist = _plain(track.author);
  if (title.isEmpty) return null;
  for (final s in onAlbum) {
    if (_plain(s.title) == title && _sameArtist(artist, _plain(s.artist))) {
      return s.albumId;
    }
  }
  return null;
}

/// The album with the name the track carries (or a single named after the
/// song) by the same artist, or null. Never just the first result.
String? albumIdFromAlbums(Track track, List<Album> albums) {
  final artist = _plain(track.author);
  for (final name in [_plain(track.album), _title(track)]) {
    if (name.isEmpty) continue;
    for (final a in albums) {
      if (_plain(a.title) == name && _sameArtist(artist, _plain(a.artistName))) {
        return a.id;
      }
    }
  }
  return null;
}
