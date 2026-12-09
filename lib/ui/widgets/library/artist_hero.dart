import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../../../domain/entities/artist.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/thumbnail_url.dart';
import '../../../presentation/providers/playlist_provider.dart';
import '../aurora_glass.dart';

class ArtistHero extends StatelessWidget {
  final Artist artist;
  final VoidCallback onPlayAll;
  final VoidCallback onBack;
  final VoidCallback onMore;

  const ArtistHero({
    super.key,
    required this.artist,
    required this.onPlayAll,
    required this.onBack,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final playlists = context.watch<PlaylistProvider>();
    final isFollowed = playlists.isArtistFavorite(artist.id);

    return AuroraGlass(
      borderRadius: ZypRadius.surface,
      padding: EdgeInsets.zero,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Container(
        height: 290,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(ZypRadius.surface),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Aurora Background Orbs

            // 2. Navigation bar on top
            Positioned(
              top: 12,
              left: 12,
              right: 12,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: onBack,
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black38,
                        shape: BoxShape.circle,
                        border: Border.all(color: ZypColors.line),
                      ),
                      child: const Icon(PhosphorIconsRegular.caretLeft, color: ZypColors.text, size: 20),
                    ),
                  ),
                  const Text(
                    'Artist',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: ZypColors.text2,
                    ),
                  ),
                  GestureDetector(
                    onTap: onMore,
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.black38,
                        shape: BoxShape.circle,
                        border: Border.all(color: ZypColors.line),
                      ),
                      child: const Icon(PhosphorIconsRegular.dotsThreeVertical, color: ZypColors.text, size: 20),
                    ),
                  ),
                ],
              ),
            ),

            // 3. Center Content (Avatar, Name, Stats, Controls)
            Align(
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 40),
                  // Circular Avatar with Aurora Glow Backdrop
                  Container(
                    width: 90,
                    height: 90,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: ZypColors.line, width: 2),
                    ),
                    child: ClipOval(
                      child: (artist.thumbnailUrl?.isNotEmpty ?? false)
                          ? CachedNetworkImage(
                              imageUrl: rewriteThumbnailSize(artist.thumbnailUrl, 300),
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => _fallbackAvatar(),
                            )
                          : _fallbackAvatar(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Artist Name
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0),
                    child: Text(
                      artist.name,
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: ZypColors.text,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: 4),
                  // Stats subtext
                  Text(
                    '${artist.albums.length} Albums • ${artist.topTracks.length} tracks',
                    style: TextStyle(
                      fontSize: 12,
                      color: ZypColors.text2,
                    ),
                  ),
                  const SizedBox(height: 18),
                  // Controls Row (Follow, Play)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // Follow Button (Pill card)
                      GestureDetector(
                        onTap: () {
                          playlists.toggleFavoriteArtist(artist);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: isFollowed ? Colors.transparent : ZypColors.lineStrong,
                            ),
                            color: isFollowed ? ZypColors.accent.withOpacity(0.18) : ZypColors.raised,
                          ),
                          child: Text(
                            isFollowed ? 'Following' : 'Follow',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isFollowed ? ZypColors.accent : ZypColors.text2,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Play Button
                      GestureDetector(
                        onTap: onPlayAll,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: ZypColors.accent,
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(PhosphorIconsFill.play, color: ZypColors.ground, size: 14),
                              SizedBox(width: 6),
                              Text(
                                'Play songs',
                                style: TextStyle(
                                  color: ZypColors.ground,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _fallbackAvatar() {
    return Container(
      color: ZypColors.raised,
      child: const Icon(PhosphorIconsRegular.user, color: ZypColors.text3, size: 36),
    );
  }
}
