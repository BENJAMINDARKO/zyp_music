import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/thumbnail_url.dart';

/// The frame of the album and artist pages: a bar that stays at the top, a
/// header, then [slivers]. The last item can always be scrolled clear of
/// whatever covers the bottom of the page.
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.title,
    this.header,
    this.actions = const [],
    this.onBack,
    required this.slivers,
  });

  /// Shown in the bar: at once without a [header], else once the header has
  /// been scrolled away.
  final String title;
  final Widget? header;
  final List<Widget> actions;
  final VoidCallback? onBack;
  final List<Widget> slivers;

  @override
  State<DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<DetailPage> {
  final _scroll = ScrollController();
  final _headerKey = GlobalKey();
  bool _pastHeader = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    final height = _headerKey.currentContext?.size?.height;
    // Scrolled so far that the header is no longer built.
    final past = height == null || _scroll.offset > height - 72;
    if (past != _pastHeader) setState(() => _pastHeader = past);
  }

  @override
  Widget build(BuildContext context) {
    final header = widget.header;
    return Scaffold(
      backgroundColor: ZypColors.ground,
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverAppBar(
            pinned: true,
            backgroundColor: ZypColors.ground,
            surfaceTintColor: Colors.transparent,
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(PhosphorIconsRegular.caretLeft),
              onPressed: widget.onBack ?? () => Navigator.of(context).pop(),
            ),
            titleSpacing: 0,
            title: header == null || _pastHeader
                ? Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: ZypColors.text,
                    ),
                  )
                : null,
            actions: widget.actions,
          ),
          if (header != null)
            SliverToBoxAdapter(
              child: KeyedSubtree(key: _headerKey, child: header),
            ),
          ...widget.slivers,
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 16),
          ),
        ],
      ),
    );
  }
}

/// Picture, name, a line about it and the buttons. Side by side when wide.
class DetailHeader extends StatelessWidget {
  const DetailHeader({
    super.key,
    required this.imageUrl,
    required this.title,
    required this.details,
    required this.actions,
    this.round = false,
    this.fallbackIcon = PhosphorIconsRegular.disc,
  });

  final String? imageUrl;
  final String title;
  final Widget details;
  final List<Widget> actions;

  /// For artists.
  final bool round;
  final IconData fallbackIcon;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 560;
      final size = round
          ? 144.0
          : wide
              ? 200.0
              : (box.maxWidth * 0.6).clamp(160.0, 280.0);
      final art = CoverImage(
        url: imageUrl,
        size: size,
        radius: round ? size / 2 : ZypRadius.media,
        icon: fallbackIcon,
      );
      final text = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 26,
                height: 1.2,
                fontWeight: FontWeight.w700,
                color: ZypColors.text,
              ),
            ),
          ),
          const SizedBox(height: 4),
          details,
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
        ],
      );
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: wide
            ? Row(
                children: [
                  art,
                  const SizedBox(width: 24),
                  Expanded(child: text),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(child: art),
                  const SizedBox(height: 20),
                  text,
                ],
              ),
      );
    });
  }
}

class CoverImage extends StatelessWidget {
  const CoverImage({
    super.key,
    required this.url,
    required this.size,
    this.radius = ZypRadius.row,
    this.icon = PhosphorIconsRegular.disc,
  });

  final String? url;
  final double size;
  final double radius;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final fallback = ColoredBox(
      color: ZypColors.raised,
      child: Center(child: Icon(icon, color: ZypColors.text3, size: size * 0.4)),
    );
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox.square(
        dimension: size,
        child: (url?.isNotEmpty ?? false)
            ? CachedNetworkImage(
                imageUrl: rewriteThumbnailSize(url, pixels),
                fit: BoxFit.cover,
                placeholder: (_, _) => const ColoredBox(color: ZypColors.raised),
                errorWidget: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

/// Shown while the page loads, or when it could not.
class DetailStatus extends StatelessWidget {
  const DetailStatus({super.key, this.error, this.onRetry});

  /// Null while loading.
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    return DetailPage(
      title: '',
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: error == null
                ? const CircularProgressIndicator(semanticsLabel: 'Loading')
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          error,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 15, color: ZypColors.text2),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: onRetry,
                          child: const Text('Try again'),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}
