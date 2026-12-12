import '../../presentation/providers/settings_provider.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../presentation/providers/home_feed_provider.dart';
import '../../presentation/providers/charts_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/download_provider.dart';
import '../../domain/entities/video.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/artist.dart';
import '../../domain/entities/auto_dj_mode.dart';
import '../../core/services/dj_rules.dart';
import '../../core/services/genre_enrichment_service.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/format_duration.dart';
import '../../data/datasources/local/playlist_database.dart';

import '../widgets/aurora_glass.dart';
import '../widgets/playing_track_mask.dart';
import '../widgets/explicit_icon.dart';
import '../widgets/track_context_menu.dart';
import 'artist_screen.dart';
import 'album_screen.dart';
import 'playlist_screen.dart';

class MusicNowScreen extends StatefulWidget {
  const MusicNowScreen({super.key});

  @override
  State<MusicNowScreen> createState() => _MusicNowScreenState();
}

class _MusicNowScreenState extends State<MusicNowScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<HomeFeedProvider>().loadAll();
    });
  }

  void _playTrack(Track track) {
    final player = context.read<PlayerProvider>();
    player.playTrackWithNewSession(track);
  }

  /// Builds a mood card's mix from the matrix artists filed under its
  /// genres (and countries, when given) plus any artists it names: up to 10
  /// artists, each with their own songs, taking turns.
  void _playMood(String moodName, _Mood mood) async {
    try {
      final playlistProvider = context.read<PlaylistProvider>();
      final player = context.read<PlayerProvider>();
      final matrix = context.read<GenreEnrichmentService>().curatedArtists;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Starting $moodName.'),
          duration: const Duration(seconds: 2),
          backgroundColor: ZypColors.panel,
        ),
      );

      final artists = MoodMix.pickArtists(
        matrix: matrix,
        genres: mood.genres,
        countries: mood.countries,
        named: mood.artists,
      );
      final results = await Future.wait(artists.map((a) async {
        try {
          return MapEntry(a, await playlistProvider.searchTracks(a));
        } catch (_) {
          return MapEntry(a, const <Track>[]);
        }
      }));
      final tracks = MoodMix.build(artists, Map.fromEntries(results));
      if (tracks.isNotEmpty && mounted) {
        player.setAutoDJMode(AutoDJMode.sameGenre, restartQueue: false);
        player.playQueueWithNewSession(tracks, startIndex: 0);
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('No tracks found for $moodName')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to play $moodName: $e')),
        );
      }
    }
  }

  void _navigateToArtistByName(String name) async {
    final chartsProvider = context.read<ChartsProvider>();
    final artistId = await chartsProvider.searchArtistId(name);
    if (!mounted) return;
    if (artistId != null) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ArtistScreen(artistId: artistId)),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not find artist: $name')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          // Room for the mini player and the bottom bar.
          padding: EdgeInsets.fromLTRB(
              16, 8, 16, MediaQuery.paddingOf(context).bottom + 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Mood Orbit Hero


              // 2. Trending Now Section
              _buildTrendingNowSection(),
              const SizedBox(height: 24),

              // 3. Suggested Artists Section
              _buildSuggestedArtistsSection(),
              const SizedBox(height: 24),

              // 4. Start Listening (Mood Grid) Section
              _buildStartListeningSection(),
              const SizedBox(height: 24),

              // Top Artists Section (required by test suite)
              _buildTopArtistsSection(),
              const SizedBox(height: 24),

              // 5. Popular Albums & Singles Section
              _buildPopularAlbumsSection(),
              const SizedBox(height: 24),

              // 6. Explore Category Section
              _buildExploreSection(),
              const SizedBox(height: 24),

              // 7. Today's Biggest Hits Section
              _buildBiggestHitsSection(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: ZypColors.text,
                ),
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }

  // --- 2. Trending Now Section ---
  Widget _buildTrendingNowSection() {
    if (!context.watch<SettingsProvider>().showTrendingNow) return const SizedBox.shrink();
    return Consumer<ChartsProvider>(
      builder: (context, charts, _) {
        final songs = charts.regionTopSongs;
        if (songs.isEmpty) return const SizedBox.shrink();
        
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader(
              title: 'Trending now',
              actionLabel: 'Refresh',
              onAction: () => context.read<HomeFeedProvider>().refreshYTMusicHome(),
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 204,
              child: GridView.builder(
                scrollDirection: Axis.horizontal,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 4,
                  childAspectRatio: 64 / 280,
                ),
                itemCount: songs.length,
                itemBuilder: (context, index) {
                  final track = songs[index];
                  // Assign glowing colors based on index
                  final glowColors = [
                    ZypColors.accent,
                    ZypColors.accent,
                    ZypColors.accent,
                    ZypColors.accent,
                    ZypColors.accent,
                  ];
                  final glowColor = glowColors[index % glowColors.length];

                  return _SignalTile(
                    track: track,
                    glowColor: glowColor,
                    onTap: () => _playTrack(track),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  // --- 3. Suggested Artists Section ---
  Widget _buildSuggestedArtistsSection() {
    if (!context.watch<SettingsProvider>().showSuggestedArtists) return const SizedBox.shrink();
    return Consumer2<HomeFeedProvider, PlaylistProvider>(
      builder: (context, feed, playlist, _) {
        // Collect artists from history or falls back to favorite artists
        final historyArtists = feed.topArtistsFromHistory ?? [];
        final favArtists = playlist.favoriteArtists;
        
        final List<Map<String, String?>> displayArtists = [];
        for (var art in historyArtists) {
          displayArtists.add({'name': art.artistName, 'url': art.thumbnailUrl});
        }
        if (displayArtists.isEmpty) {
          for (var art in favArtists) {
            displayArtists.add({'name': art.name, 'url': art.thumbnailUrl});
          }
        }

        if (displayArtists.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader(
              title: 'Suggested artists',
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: displayArtists.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final art = displayArtists[index];
                  final name = art['name'] ?? 'Unknown';
                  final url = art['url'];

                  return GestureDetector(
                    onTap: () => _navigateToArtistByName(name),
                    child: SizedBox(
                      width: 92,
                      child: Column(
                        children: [
                          Container(
                            width: 86,
                            height: 86,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: ZypColors.line),
                            ),
                            child: ClipOval(
                              child: url != null
                                  ? CachedNetworkImage(
                                      imageUrl: rewriteThumbnailSize(url, 200),
                                      fit: BoxFit.cover,
                                      errorWidget: (_, __, ___) => _fallbackArtistAvatar(name),
                                    )
                                  : _fallbackArtistAvatar(name),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            name,
                            style: const TextStyle(
                              fontSize: 13,
                              color: ZypColors.text,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _fallbackArtistAvatar(String name) {
    return Container(
      color: ZypColors.raised2,
      child: Center(
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: const TextStyle(color: ZypColors.accent, fontWeight: FontWeight.bold, fontSize: 24),
        ),
      ),
    );
  }

  // --- 4. Start Listening (Mood Grid) Section ---
  Widget _buildStartListeningSection() {
    if (!context.watch<SettingsProvider>().showStartListening) return const SizedBox.shrink();
    final feed = context.watch<HomeFeedProvider>();
    final tracks = feed.topSongsPerTopGenre ?? const [];
    if (tracks.isEmpty) return const SizedBox.shrink();

    final moods = [
      {
        'title': 'Afrobeats Pulse',
        'desc': 'Warm drums, Ghana/Naija energy, replay-ready hooks.',
        'color': ZypColors.accent,
        'mix': const _Mood(genres: ['Afrobeats', 'Ghana Afrobeats', 'Nigerian Afrobeats', 'Afro-Fusion'], countries: ['GH', 'NG']),
      },
      {
        'title': 'Americana Glow',
        'desc': 'Guitars, soft roads, and sunrise vocals.',
        'color': ZypColors.accent,
        'mix': const _Mood(genres: ['Americana']),
      },
      {
        'title': 'Dancehall Prism',
        'desc': 'Bright rhythm, bass bounce, late-night movement.',
        'color': ZypColors.accent,
        'mix': const _Mood(genres: ['Dancehall']),
      },
      {
        'title': 'Violet Velocity',
        'desc': 'Night-drive pulse and starfield drums.',
        'color': ZypColors.accent,
        'mix': const _Mood(genres: ['Electronic', 'EDM', 'Synthwave', 'Electropop']),
      },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: 'Start listening',
          actionLabel: 'Shuffle',
          onAction: () {
            // Pick a random mood and play it
            final randomMood = (moods..shuffle()).first;
            _playMood(randomMood['title'] as String, randomMood['mix'] as _Mood);
          },
        ),
        const SizedBox(height: 12),
        GridView.count(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.9,
          children: moods.map((mood) {
            return GestureDetector(
              onTap: () => _playMood(mood['title'] as String, mood['mix'] as _Mood),
              child: _MoodCard(
                title: mood['title'] as String,
                desc: mood['desc'] as String,
                glowColor: mood['color'] as Color,
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildTopArtistsSection() {
    if (!context.watch<SettingsProvider>().showTopArtists) return const SizedBox.shrink();
    return Consumer<PlaylistProvider>(
      builder: (context, pp, _) {
        final artists = pp.favoriteArtists;
        if (artists.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader(
              title: 'Top artists',
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 120,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: artists.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final artist = artists[index];
                  return GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ArtistScreen(artistId: artist.id),
                        ),
                      );
                    },
                    child: SizedBox(
                      width: 92,
                      child: Column(
                        children: [
                          Container(
                            width: 86,
                            height: 86,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: ZypColors.line),
                            ),
                            child: ClipOval(
                              child: artist.thumbnailUrl != null
                                  ? CachedNetworkImage(
                                      imageUrl: rewriteThumbnailSize(artist.thumbnailUrl!, 200),
                                      fit: BoxFit.cover,
                                      errorWidget: (_, __, ___) => _fallbackArtistAvatar(artist.name),
                                    )
                                  : _fallbackArtistAvatar(artist.name),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            artist.name,
                            style: const TextStyle(
                              fontSize: 13,
                              color: ZypColors.text,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  // --- 5. Popular Albums & Singles Section ---
  Widget _buildPopularAlbumsSection() {
    if (!context.watch<SettingsProvider>().showPopularAlbums) return const SizedBox.shrink();
    return Consumer<HomeFeedProvider>(
      builder: (context, feed, _) {
        final items = feed.popularAlbumsAndSingles ?? [];
        if (items.isEmpty) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSectionHeader(
              title: 'Popular albums and singles',
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 196,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return GestureDetector(
                    onTap: () {
                      if (item.isAlbum) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => AlbumScreen(albumId: item.id)),
                        );
                      } else {
                        final track = Track(
                          id: item.id,
                          title: item.title ?? 'Unknown Track',
                          author: item.artistName,
                          thumbnailUrl: item.thumbnailUrl,
                        );
                        _playTrack(track);
                      }
                    },
                    child: _MiniAlbumCard(item: item),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  // --- 6. Explore Category Section ---
  Widget _buildExploreSection() {
    final categories = [
      {
        'title': 'Naija Gospel Hits',
        'desc': 'Dunsin Oyekan, minister GUC...',
        'label': 'Gospel',
        'art': 'a4',
        'mix': const _Mood(genres: ['Gospel', 'Contemporary Gospel'], countries: ['NG'], artists: ['Dunsin Oyekan']),
      },
      {
        'title': 'Classic Afro Reggae',
        'desc': 'Ras Kimono, Lucky Dube...',
        'label': 'Classic',
        'art': 'a8',
        'mix': const _Mood(genres: ['Reggae', 'Roots Reggae'], countries: ['ZA', 'NG', 'GH', 'CI', 'ZW', 'KE'], artists: ['Lucky Dube', 'Ras Kimono']),
      },
      {
        'title': 'Biggest R&B Hits',
        'desc': 'Chris Brown, SZA, Tems...',
        'label': 'R&B',
        'art': 'a6',
        'mix': const _Mood(genres: ['R&B'], artists: ['Chris Brown', 'SZA', 'Tems']),
      },
      {
        'title': 'Afrobeats Party',
        'desc': 'Wizkid, Asake, KiDi...',
        'label': 'Party',
        'art': 'a2',
        'mix': const _Mood(genres: ['Afrobeats', 'Nigerian Afrobeats', 'Ghana Afrobeats'], artists: ['Wizkid', 'Asake', 'KiDi']),
      },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: 'Explore',
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 92,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final cat = categories[index];
              return GestureDetector(
                onTap: () => _playMood(cat['title'] as String, cat['mix'] as _Mood),
                child: _CategoryCard(
                  title: cat['title'] as String,
                  desc: cat['desc'] as String,
                  label: cat['label'] as String,
                  artStyle: cat['art'] as String,
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // --- 7. Today's Biggest Hits Section ---
  Widget _buildBiggestHitsSection() {
    final hits = [
      {
        'title': 'Afrobeats Party',
        'artists': 'Wizkid, Asake, MA...',
        'art': Colors.blueGrey,
        'glow': ZypColors.accent,
        'mix': const _Mood(genres: ['Afrobeats', 'Nigerian Afrobeats'], artists: ['Wizkid', 'Asake']),
      },
      {
        'title': 'Eastern Flavour',
        'artists': 'Mbosso, Marioo, Harmonize...',
        'art': Colors.deepPurple,
        'glow': ZypColors.accent,
        'mix': const _Mood(genres: ['Bongo Flava'], artists: ['Mbosso', 'Marioo', 'Harmonize']),
      },
      {
        'title': 'Top Afropop',
        'artists': 'FOLA, Asake, Ayra Starr...',
        'art': Colors.indigo,
        'glow': ZypColors.accent,
        'mix': const _Mood(genres: ['Afrobeats', 'Afro-Fusion'], countries: ['NG'], artists: ['FOLA', 'Asake', 'Ayra Starr']),
      },
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: "Today's biggest hits",
          actionLabel: 'Play all',
          onAction: () => _playMood(
            "Today's Biggest Hits",
            const _Mood(genres: ['Afrobeats', 'Afro-Fusion'], countries: ['NG', 'GH']),
          ),
        ),
        const SizedBox(height: 12),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: hits.length,
          separatorBuilder: (_, __) => const SizedBox(height: 0),
          itemBuilder: (context, index) {
            final hit = hits[index];
            return GestureDetector(
              onTap: () => _playMood(hit['title'] as String, hit['mix'] as _Mood),
              child: _HitRow(
                title: hit['title'] as String,
                artists: hit['artists'] as String,
                artColor: hit['art'] as Color,
                glowColor: hit['glow'] as Color,
              ),
            );
          },
        ),
      ],
    );
  }
}

// ==========================================
// PRIVATE SUB-WIDGET IMPLEMENTATIONS
// ==========================================

Widget _art(String? url, double size, {IconData icon = PhosphorIconsRegular.musicNote}) {
  Widget fallback() => Container(
        width: size,
        height: size,
        color: ZypColors.raised2,
        child: Icon(icon, color: ZypColors.text3, size: size * 0.4),
      );
  return ClipRRect(
    borderRadius: BorderRadius.circular(size >= 96 ? ZypRadius.media : ZypRadius.control),
    child: (url?.isNotEmpty ?? false)
        ? CachedNetworkImage(
            imageUrl: rewriteThumbnailSize(url!, size >= 96 ? 300 : 150),
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorWidget: (_, _, _) => fallback(),
          )
        : fallback(),
  );
}

class _SignalTile extends StatelessWidget {
  final Track track;
  final Color glowColor;
  final VoidCallback onTap;

  const _SignalTile({
    required this.track,
    required this.glowColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final artist = track.author ?? 'Unknown artist';
    return PlayingTrackMask(
      track: track,
      child: Semantics(
        button: true,
        label: 'Play ${track.title}, $artist',
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(ZypRadius.row),
          onTap: onTap,
          onLongPress: () => TrackContextMenu.show(context, track),
          child: Row(
            children: [
              _art(track.thumbnailUrl, 48),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      track.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.duration == null
                          ? artist
                          : '$artist · ${formatDuration(track.duration)}',
                      style: const TextStyle(fontSize: 13, color: ZypColors.text2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MoodCard extends StatelessWidget {
  final String title;
  final String desc;
  final Color glowColor;

  const _MoodCard({
    required this.title,
    required this.desc,
    required this.glowColor,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Play $title. $desc',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ZypColors.raised,
          borderRadius: BorderRadius.circular(ZypRadius.row),
          border: Border.all(color: ZypColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ZypColors.text,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Expanded(
              child: Text(
                desc,
                style: const TextStyle(fontSize: 13, height: 1.3, color: ZypColors.text2),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniAlbumCard extends StatelessWidget {
  final PopularItem item;

  const _MiniAlbumCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final title = item.title ?? 'Unknown';
    final artist = item.artistName ?? 'Unknown artist';
    return Semantics(
      button: true,
      label: '${item.isAlbum ? 'Open album' : 'Play'} $title, $artist',
      excludeSemantics: true,
      child: SizedBox(
        width: 136,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _art(item.thumbnailUrl, 136, icon: PhosphorIconsRegular.vinylRecord),
            const SizedBox(height: 8),
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ZypColors.text,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              artist,
              style: const TextStyle(fontSize: 13, color: ZypColors.text2),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  final String title;
  final String desc;
  final String label;
  final String artStyle;

  const _CategoryCard({
    required this.title,
    required this.desc,
    required this.label,
    required this.artStyle,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Play $title. $desc',
      excludeSemantics: true,
      child: Container(
        width: 200,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ZypColors.raised,
          borderRadius: BorderRadius.circular(ZypRadius.row),
          border: Border.all(color: ZypColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ZypColors.text,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              desc,
              style: const TextStyle(fontSize: 13, height: 1.3, color: ZypColors.text2),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class _HitRow extends StatelessWidget {
  final String title;
  final String artists;
  final Color artColor;
  final Color glowColor;

  const _HitRow({
    required this.title,
    required this.artists,
    required this.artColor,
    required this.glowColor,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Play $title, $artists',
      excludeSemantics: true,
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: ZypColors.raised2,
                borderRadius: BorderRadius.circular(ZypRadius.control),
              ),
              child: const Icon(PhosphorIconsRegular.playlist, color: ZypColors.text2, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: ZypColors.text,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    artists,
                    style: const TextStyle(fontSize: 13, color: ZypColors.text2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const Icon(PhosphorIconsFill.play, color: ZypColors.accent, size: 20),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

/// What a mood card plays: matrix artists filed under [genres] (from one of
/// [countries], when given), plus the [artists] it names.
class _Mood {
  final List<String> genres;
  final List<String> countries;
  final List<String> artists;
  const _Mood({
    this.genres = const <String>[],
    this.countries = const <String>[],
    this.artists = const <String>[],
  });
}
