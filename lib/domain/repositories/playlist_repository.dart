import '../entities/playlist.dart';
import '../entities/video.dart';
import '../entities/album.dart';
import '../entities/artist.dart';

abstract class PlaylistRepository {
  /// [soFar] gets the playlist while more of its songs are being found.
  Future<Playlist> getPlaylist(String playlistId,
      {void Function(Playlist)? soFar});
  Future<Playlist> getFromUrl(String input);
  Future<List<Playlist>> getSavedPlaylists();
  Future<void> savePlaylist(Playlist playlist);
  Future<void> deletePlaylist(String playlistId);
  Future<void> renamePlaylist(String playlistId, String newTitle);
  Future<void> saveTrack(String playlistId, Track track);
  Future<void> saveTracks(String playlistId, List<Track> tracks);
  Future<void> saveLocalFileTrack(String playlistId, Track track, String filePath);
  Future<List<Track>> getCachedTracks(String playlistId);
  Future<Playlist?> getCachedPlaylist(String playlistId);
  Future<List<Track>> search(String query);
  Future<List<Track>> searchTracks(String query);
  Future<List<Album>> searchAlbums(String query);
  Future<List<Artist>> searchArtists(String query);
  Future<List<Playlist>> searchPlaylists(String query);
  Future<Album> getAlbum(String albumId);

  /// The id of the album [track] is on, or null when it can't be found.
  Future<String?> findAlbumId(Track track);
  Future<Artist> getArtist(String artistId);
  Future<List<Track>> getEditorsPicks();
  Future<void> toggleFavorite(Track track);
  Future<bool> isFavorite(String trackId);
  Future<Set<String>> getFavoriteIds();
  Future<List<Track>> getFavoriteTracks();

  Future<void> toggleFavoriteAlbum(Album album);
  Future<bool> isAlbumFavorite(String albumId);
  Future<List<Album>> getFavoriteAlbums();

  Future<void> toggleFavoriteArtist(Artist artist);
  Future<bool> isArtistFavorite(String artistId);
  Future<List<Artist>> getFavoriteArtists();

  Future<void> updatePlaylistTitle(String id, String newTitle);
  Future<void> removeTrack(String playlistId, String trackId);
  Future<void> updateTrackInPlaylist(String playlistId, String oldTrackId, Track newTrack);
  Future<void> reorderTracks(String playlistId, List<String> trackIdsInOrder);
}
