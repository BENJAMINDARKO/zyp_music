import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/services/jump_back_in_service.dart';

/// The "Jump back in" shortcuts on Home: a two-column grid of things the
/// listener played recently.
class JumpBackInCompactGrid extends StatelessWidget {
  final List<JumpBackInRecommendation> items;
  final VoidCallback? onMore;

  /// Called when a tile is tapped.
  final ValueChanged<JumpBackInRecommendation>? onPlay;

  const JumpBackInCompactGrid({
    super.key,
    required this.items,
    this.onMore,
    this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 4, 0),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: const Text(
                    'Jump back in',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: ZypColors.text,
                    ),
                  ),
                ),
              ),
              if (onMore != null)
                TextButton(onPressed: onMore, child: const Text('More')),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              mainAxisExtent: 56,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) =>
                _CompactTile(
              recommendation: items[index],
              onTap: onPlay == null ? null : () => onPlay!(items[index]),
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactTile extends StatelessWidget {
  final JumpBackInRecommendation recommendation;
  final VoidCallback? onTap;

  const _CompactTile({required this.recommendation, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '${recommendation.title}, ${recommendation.subtitle}',
      excludeSemantics: true,
      child: Material(
        color: ZypColors.raised,
        borderRadius: BorderRadius.circular(ZypRadius.row),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap ?? recommendation.onPlay,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  recommendation.title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: ZypColors.text,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  recommendation.subtitle,
                  style: const TextStyle(fontSize: 13, color: ZypColors.text2),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
