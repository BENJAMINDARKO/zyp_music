import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/services/jump_back_in_service.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../presentation/providers/jump_back_in_provider.dart';

/// The full "Jump back in" list: each song with the reason it was picked.
class JumpBackInSheet extends StatelessWidget {
  final List<JumpBackInRecommendation> recommendations;
  final VoidCallback? onRefresh;
  final bool isRefreshing;

  /// Called when a song is tapped.
  final ValueChanged<JumpBackInRecommendation>? onPlay;

  const JumpBackInSheet({
    super.key,
    required this.recommendations,
    this.onRefresh,
    this.isRefreshing = false,
    this.onPlay,
  });

  /// Opens the sheet. It follows [JumpBackInProvider], so refreshing updates
  /// the list while the sheet is open.
  static Future<void> show(
    BuildContext context, {
    ValueChanged<JumpBackInRecommendation>? onPlay,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (sheetContext) => Consumer<JumpBackInProvider>(
        builder: (_, jb, _) => JumpBackInSheet(
          recommendations: jb.recommendations,
          isRefreshing: jb.isLoading,
          onRefresh: () => jb.load(),
          onPlay: onPlay == null
              ? null
              : (item) {
                  Navigator.pop(sheetContext);
                  onPlay(item);
                },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Jump back in',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                      ),
                    ),
                  ),
                  if (onRefresh != null)
                    IconButton(
                      tooltip: 'Refresh',
                      onPressed: isRefreshing ? null : onRefresh,
                      icon: isRefreshing
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              PhosphorIconsRegular.arrowsClockwise,
                              color: ZypColors.text2,
                              size: 22,
                            ),
                    ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Picked from what you play most, what you played recently, '
                'the songs you like and the time of day.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: ZypColors.text2,
                ),
              ),
            ),
            if (recommendations.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 32),
                child: Text(
                  'Play a few songs and they will show up here.',
                  style: TextStyle(fontSize: 15, color: ZypColors.text3),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: recommendations.length,
                  itemBuilder: (context, index) {
                    final item = recommendations[index];
                    return _RecommendationRow(
                      recommendation: item,
                      onTap: onPlay == null
                          ? item.onPlay
                          : () => onPlay!(item),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RecommendationRow extends StatelessWidget {
  final JumpBackInRecommendation recommendation;
  final VoidCallback? onTap;

  const _RecommendationRow({required this.recommendation, this.onTap});

  @override
  Widget build(BuildContext context) {
    final reason = recommendation.reasons.isEmpty
        ? null
        : recommendation.reasons.first.description;
    final detail = [
      recommendation.subtitle,
      if (reason != null && reason.isNotEmpty) reason,
    ].join(' · ');
    final url = recommendation.thumbnailUrl;

    return Semantics(
      button: true,
      label: 'Play ${recommendation.title}, $detail',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox(
            height: 64,
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(ZypRadius.control),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: (url != null && url.isNotEmpty)
                        ? CachedNetworkImage(
                            imageUrl: rewriteThumbnailSize(url, 200),
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) => const _NoArtwork(),
                          )
                        : const _NoArtwork(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        recommendation.title,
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
                        detail,
                        style: const TextStyle(
                          fontSize: 13,
                          color: ZypColors.text2,
                        ),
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
      ),
    );
  }
}

class _NoArtwork extends StatelessWidget {
  const _NoArtwork();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: ZypColors.raised2,
      child: Center(
        child: Icon(
          PhosphorIconsRegular.musicNote,
          color: ZypColors.text3,
          size: 22,
        ),
      ),
    );
  }
}
