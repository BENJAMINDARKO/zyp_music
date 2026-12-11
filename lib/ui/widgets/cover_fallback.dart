import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../domain/entities/video.dart';

/// What a song's cover shows when its saved link fails (links expire,
/// cached files get cleared): YouTube's own cover for the song, and only
/// if that fails too, [placeholder].
class CoverFallback extends StatelessWidget {
  final String trackId;
  final String failedUrl;
  final Widget placeholder;
  final double? width;
  final double? height;
  final BoxFit fit;

  const CoverFallback({
    super.key,
    required this.trackId,
    required this.failedUrl,
    required this.placeholder,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  @override
  Widget build(BuildContext context) {
    final cover = Track.youtubeCoverFor(trackId);
    if (cover == null || failedUrl == cover) return placeholder;
    return CachedNetworkImage(
      imageUrl: cover,
      width: width,
      height: height,
      fit: fit,
      errorWidget: (_, __, ___) => placeholder,
    );
  }
}
