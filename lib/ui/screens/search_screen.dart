import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import '../../core/services/search_gate.dart';
import '../../core/theme/app_theme.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../domain/entities/video.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/artist.dart';
import '../../domain/entities/playlist.dart';
import '../../core/utils/format_duration.dart';
import '../widgets/track_context_menu.dart';
import 'album_screen.dart';
import 'playlist_screen.dart';
import 'artist_screen.dart';
import '../widgets/track_download_icon.dart';
import '../widgets/track_export_icon.dart';
import '../widgets/album_download_icon.dart';
import '../widgets/album_export_icon.dart';
import '../../presentation/providers/download_provider.dart';
import '../widgets/bottom_player.dart';
import "../../core/utils/thumbnail_url.dart";
import '../widgets/playing_track_mask.dart';
import '../widgets/explicit_icon.dart';
import '../widgets/cover_fallback.dart';
import '../widgets/network_cover.dart';

class SearchScreen extends StatefulWidget {
  final String initialQuery;
  final ValueNotifier<String>? searchNotifier;

  const SearchScreen({super.key, this.initialQuery = '', this.searchNotifier});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  late TabController _tabController;

  List<Track> _trackResults = [];
  List<Album> _albumResults = [];
  List<Artist> _artistResults = [];
  List<Playlist> _playlistResults = [];
  List<Track> _otherResults = [];

  bool _isLoading = false;
  String? _error;
  String _currentQuery = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 5, vsync: this);
    _tabController.addListener(_handleTabSelection);
    
    if (widget.initialQuery.isNotEmpty) {
      _performSearch(widget.initialQuery);
    }
    
    widget.searchNotifier?.addListener(_onSearchQueryChanged);
  }

  void _onSearchQueryChanged() {
    final query = widget.searchNotifier!.value;
    if (query != _currentQuery) {
      if (query.isNotEmpty) {
        _performSearch(query);
      } else {
        setState(() {
          _currentQuery = '';
          _trackResults.clear();
          _albumResults.clear();
          _artistResults.clear();
          _playlistResults.clear();
          _otherResults.clear();
        });
      }
    }
  }

  void _handleTabSelection() {
    if (_tabController.indexIsChanging) return;
    if (_currentQuery.isNotEmpty) {
      _fetchResultsForCurrentTab();
    }
  }

  @override
  void didUpdateWidget(SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.searchNotifier != oldWidget.searchNotifier) {
      oldWidget.searchNotifier?.removeListener(_onSearchQueryChanged);
      widget.searchNotifier?.addListener(_onSearchQueryChanged);
    }
    if (widget.initialQuery != oldWidget.initialQuery && widget.initialQuery.isNotEmpty) {
      _performSearch(widget.initialQuery);
    } else if (widget.initialQuery.isEmpty && widget.searchNotifier == null) {
      setState(() {
        _currentQuery = '';
        _trackResults.clear();
        _albumResults.clear();
        _artistResults.clear();
        _playlistResults.clear();
        _otherResults.clear();
      });
    }
  }

  @override
  void dispose() {
    widget.searchNotifier?.removeListener(_onSearchQueryChanged);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _performSearch(String query) async {
    if (query.trim().isEmpty) return;
    
    setState(() {
      _currentQuery = query;
      _trackResults.clear();
      _albumResults.clear();
      _artistResults.clear();
      _playlistResults.clear();
      _otherResults.clear();
    });

    await _fetchResultsForCurrentTab();
  }

  Future<void> _fetchResultsForCurrentTab() async {
    if (_currentQuery.trim().isEmpty) return;

    final index = _tabController.index;
    
    // Check if we already fetched for this tab
    if (index == 0 && _trackResults.isNotEmpty) return;
    if (index == 1 && _albumResults.isNotEmpty) return;
    if (index == 2 && _artistResults.isNotEmpty) return;
    if (index == 3 && _playlistResults.isNotEmpty) return;
    if (index == 4 && _otherResults.isNotEmpty) return;

    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final provider = context.read<PlaylistProvider>();
      
      switch (index) {
        case 0:
          final res = await provider.searchTracks(_currentQuery);
          _trackResults = res;
          break;
        case 1:
          final res = await provider.searchAlbums(_currentQuery);
          _albumResults = res;
          break;
        case 2:
          final res = await provider.searchArtists(_currentQuery);
          _artistResults = res;
          break;
        case 3:
          final res = await provider.searchPlaylists(_currentQuery);
          _playlistResults = res;
          break;
        case 4:
          final res = await provider.search(_currentQuery);
          _otherResults = res;
          break;
      }

      setState(() {
        _isLoading = false;
      });
    } on SearchLimited catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _error = "Failed to search: $e";
        _isLoading = false;
      });
    }
  }

  void _playTrack(Track track) {
    final player = context.read<PlayerProvider>();
    player.playTrackWithNewSession(track);
  }

  Widget _buildTrackList(List<Track> tracks) {
    if (tracks.isEmpty && !_isLoading && _error == null) {
      return Center(child: Text(_currentQuery.isEmpty ? "Search for songs, albums, artists or playlists." : "No tracks found for \"$_currentQuery\".", textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: ZypColors.text3)));
    }
    return ListView.builder(
      padding:
          EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
      itemCount: tracks.length,
      itemBuilder: (context, index) {
        final track = tracks[index];
        return PlayingTrackMask(
          track: track,
          child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(ZypRadius.control),
              child: (track.thumbnailUrl?.isNotEmpty ?? false)
                  ? NetworkCover(
                      imageUrl: rewriteThumbnailSize(track.thumbnailUrl),
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorWidget: (context, url, error) => CoverFallback(
                        trackId: track.id,
                        failedUrl: url,
                        width: 48,
                        height: 48,
                        placeholder: Container(
                          width: 48, height: 48, color: Colors.grey[800],
                          child: const Icon(PhosphorIconsRegular.musicNote, color: ZypColors.text3),
                        ),
                      ),
                    )
                  : Container(
                      width: 48, height: 48, color: Colors.grey[800],
                      child: const Icon(PhosphorIconsRegular.musicNote, color: ZypColors.text3),
                    ),
            ),
            title: Row(
              children: [
                Expanded(child: Text(track.title, style: const TextStyle(fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (track.isExplicit) const ExplicitIcon(),
              ],
            ),
            subtitle: Text(track.author ?? 'Unknown Artist', style: TextStyle(color: ZypColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Consumer<PlaylistProvider>(
                builder: (context, playlistProvider, _) {
                  final isFav = playlistProvider.isFavorite(track.id);
                  return IconButton(
                    icon: Icon(
                      isFav ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                      color: isFav ? ZypColors.accent : ZypColors.text2,
                      size: 20,
                    ),
                    onPressed: () {
                      playlistProvider.toggleFavorite(
                        track,
                        downloadProvider: context.read<DownloadProvider>(),
                      );
                    },
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  );
                },
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: Row(
                  children: [
                    TrackExportIcon(track: track, size: 20),
                    const SizedBox(width: 8),
                    TrackDownloadIcon(track: track, size: 20),
                  ],
                ),
              ),
              Text(formatDuration(track.duration), style: TextStyle(color: ZypColors.text2)),
            ],
          ),
          onTap: () => _playTrack(track),
          onLongPress: () => TrackContextMenu.show(context, track),
        ));
      },
    );
  }

  Widget _buildAlbumList() {
    if (_albumResults.isEmpty && !_isLoading && _error == null) {
      return Center(child: Text(_currentQuery.isEmpty ? "Search for songs, albums, artists or playlists." : "No albums found for \"$_currentQuery\".", textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: ZypColors.text3)));
    }
    return ListView.builder(
      padding:
          EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
      itemCount: _albumResults.length,
      itemBuilder: (context, index) {
        final album = _albumResults[index];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(ZypRadius.control),
            child: (album.thumbnailUrl?.isNotEmpty ?? false)
                ? NetworkCover(
                    imageUrl: rewriteThumbnailSize(album.thumbnailUrl),
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) => Container(
                      width: 48, height: 48, color: Colors.grey[800],
                      child: const Icon(PhosphorIconsRegular.discoBall, color: ZypColors.text3),
                    ),
                  )
                : Container(
                    width: 48, height: 48, color: Colors.grey[800],
                    child: const Icon(PhosphorIconsRegular.discoBall, color: ZypColors.text3),
                  ),
          ),
          title: Text(album.title, style: const TextStyle(fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${album.artistName ?? 'Unknown'} • ${album.year ?? ''}', style: TextStyle(color: ZypColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Consumer<PlaylistProvider>(
                builder: (context, playlistProvider, _) {
                  final isFav = playlistProvider.isAlbumFavorite(album.id);
                  return IconButton(
                    icon: Icon(
                      isFav ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                      color: isFav ? ZypColors.accent : ZypColors.text2,
                      size: 20,
                    ),
                    onPressed: () {
                      playlistProvider.toggleFavoriteAlbum(
                        album,
                        downloadProvider: context.read<DownloadProvider>(),
                      );
                    },
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  );
                },
              ),
              const SizedBox(width: 8),
              AlbumExportIcon(album: album, size: 20),
              const SizedBox(width: 8),
              AlbumDownloadIcon(album: album, size: 20),
            ],
          ),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => AlbumScreen(albumId: album.id),
              ),
            );
          },
          onLongPress: () async {
            await context.read<PlaylistProvider>().toggleFavoriteAlbum(album);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Added ${album.title} to favorites')),
              );
            }
          },
        );
      },
    );
  }

  Widget _buildArtistList() {
    if (_artistResults.isEmpty && !_isLoading && _error == null) {
      return Center(child: Text(_currentQuery.isEmpty ? "Search for songs, albums, artists or playlists." : "No artists found for \"$_currentQuery\".", textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: ZypColors.text3)));
    }
    return ListView.builder(
      padding:
          EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
      itemCount: _artistResults.length,
      itemBuilder: (context, index) {
        final artist = _artistResults[index];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: (artist.thumbnailUrl?.isNotEmpty ?? false)
                ? NetworkCover(
                    imageUrl: rewriteThumbnailSize(artist.thumbnailUrl),
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) => Container(
                      width: 48, height: 48, color: Colors.grey[800],
                      child: const Icon(PhosphorIconsRegular.user, color: ZypColors.text3),
                    ),
                  )
                : Container(
                    width: 48, height: 48, color: Colors.grey[800],
                    child: const Icon(PhosphorIconsRegular.user, color: ZypColors.text3),
                  ),
          ),
          title: Text(artist.name, style: const TextStyle(fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Consumer<PlaylistProvider>(
            builder: (context, playlistProvider, _) {
              final isFav = playlistProvider.isArtistFavorite(artist.id);
              return IconButton(
                icon: Icon(
                  isFav ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                  color: isFav ? ZypColors.accent : ZypColors.text2,
                  size: 20,
                ),
                onPressed: () {
                  playlistProvider.toggleFavoriteArtist(artist);
                },
              );
            },
          ),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ArtistScreen(artistId: artist.id),
              ),
            );
          },
          onLongPress: () async {
            await context.read<PlaylistProvider>().toggleFavoriteArtist(artist);
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Added ${artist.name} to favorites')),
              );
            }
          },
        );
      },
    );
  }

  Widget _buildPlaylistList() {
    if (_playlistResults.isEmpty && !_isLoading && _error == null) {
      return Center(child: Text(_currentQuery.isEmpty ? "Search for songs, albums, artists or playlists." : "No playlists found for \"$_currentQuery\".", textAlign: TextAlign.center, style: const TextStyle(fontSize: 15, color: ZypColors.text3)));
    }
    return ListView.builder(
      padding:
          EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 16),
      itemCount: _playlistResults.length,
      itemBuilder: (context, index) {
        final playlist = _playlistResults[index];
        return ListTile(
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(ZypRadius.control),
            child: (playlist.thumbnailUrl?.isNotEmpty ?? false)
                ? NetworkCover(
                    imageUrl: rewriteThumbnailSize(playlist.thumbnailUrl),
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) => Container(
                      width: 48, height: 48, color: Colors.grey[800],
                      child: const Icon(PhosphorIconsRegular.queue, color: ZypColors.text3),
                    ),
                  )
                : Container(
                    width: 48, height: 48, color: Colors.grey[800],
                    child: const Icon(PhosphorIconsRegular.queue, color: ZypColors.text3),
                  ),
          ),
          title: Text(playlist.title, style: const TextStyle(fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(playlist.author ?? 'Unknown', style: TextStyle(color: ZypColors.text2), maxLines: 1, overflow: TextOverflow.ellipsis),
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => PlaylistScreen(playlistId: playlist.id),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // In the tab bar the app bar already says "Search"; when this
                  // screen is pushed on its own it needs its own title and a
                  // way back.
                  if (Navigator.of(context).canPop()) ...[
                    Row(
                      children: [
                        IconButton(
                          tooltip: 'Back',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(PhosphorIconsRegular.caretLeft),
                        ),
                        Semantics(
                          header: true,
                          child: const Text(
                            'Search',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w600,
                              color: ZypColors.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                  TextField(
                    controller: _searchController,
                    style: const TextStyle(color: ZypColors.text, fontSize: 16),
                    decoration: InputDecoration(
                      hintText: 'Songs, albums, artists or playlists',
                      prefixIcon: const Icon(
                        PhosphorIconsRegular.magnifyingGlass,
                        color: ZypColors.text3,
                        size: 20,
                      ),
                      suffixIcon: _searchController.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(
                                PhosphorIconsRegular.x,
                                color: ZypColors.text2,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _currentQuery = '';
                                  _trackResults.clear();
                                  _albumResults.clear();
                                  _artistResults.clear();
                                  _playlistResults.clear();
                                  _otherResults.clear();
                                });
                              },
                            ),
                    ),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (value) {
                      _performSearch(value);
                    },
                  ),
                ],
              ),
            ),
            TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: ZypColors.accent,
              labelColor: ZypColors.text,
              unselectedLabelColor: ZypColors.text2,
              dividerColor: Colors.transparent,
              labelStyle: const TextStyle(fontWeight: FontWeight.w700),
              unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w700),
              tabs: const [
                Tab(text: "Tracks"),
                Tab(text: "Albums"),
                Tab(text: "Artists"),
                Tab(text: "Playlists"),
                Tab(text: "Other"),
              ],
            ),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: ZypColors.accent))
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _error!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 15, color: ZypColors.text2),
                                ),
                                const SizedBox(height: 12),
                                TextButton(
                                  onPressed: _fetchResultsForCurrentTab,
                                  child: const Text('Try again'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : TabBarView(
                          controller: _tabController,
                          children: [
                            _buildTrackList(_trackResults),
                            _buildAlbumList(),
                            _buildArtistList(),
                            _buildPlaylistList(),
                            _buildTrackList(_otherResults),
                          ],
                        ),
            ),
          ],
        ),
      ),
      extendBody: true,
    );
  }
}
