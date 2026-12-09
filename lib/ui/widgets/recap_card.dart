import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/services/listening_summary.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';

/// A 9:16 story card summing up a week, month or year of listening, drawn in
/// ZYP's flat style. The play triangle from the ZYP mark marks the headline
/// number and the rankings. Laid out at 360x640 and exported at 3x
/// (1080x1920).
class RecapCard extends StatelessWidget {
  final ListeningSummary summary;
  const RecapCard({super.key, required this.summary});

  static const size = Size(360, 640);

  String get _heading => switch (summary.period) {
        RecapPeriod.week => 'Your week',
        RecapPeriod.month => 'Your month',
        RecapPeriod.year => 'Your year',
      };

  static String _thousands(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    final s = summary;
    final habit = [
      if (s.busiestWeekday != null) 'Most on ${s.busiestWeekday}s',
      if (s.peakHourLabel != null) 'around ${s.peakHourLabel}',
    ].join(', ');
    return SizedBox.fromSize(
      size: size,
      child: Material(
        color: ZypColors.ground,
        child: Stack(
          children: [
            // The mark's play triangle, large and flat, as the card's backdrop.
            Positioned(
              right: -70,
              top: 40,
              child: CustomPaint(
                size: const Size(230, 260),
                painter: ZypTrianglePainter(ZypColors.panel),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SvgPicture.asset('assets/branding/zyp-music-mark.svg',
                          height: 18),
                      const Spacer(),
                      const Text('Recap',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: ZypColors.text2)),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Text(_heading,
                      style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                          color: ZypColors.text)),
                  const SizedBox(height: 4),
                  Text(s.periodLabel,
                      style:
                          const TextStyle(fontSize: 15, color: ZypColors.text2)),
                  const SizedBox(height: 18),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      CustomPaint(
                        size: const Size(22, 26),
                        painter: ZypTrianglePainter(ZypColors.accent),
                      ),
                      const SizedBox(width: 10),
                      Text(_thousands(s.minutes),
                          style: const TextStyle(
                              fontSize: 56,
                              fontWeight: FontWeight.w800,
                              height: 1.0,
                              color: ZypColors.text,
                              fontFeatures: [ui.FontFeature.tabularFigures()])),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                      s.minutesEstimated
                          ? 'minutes listened, about'
                          : 'minutes listened',
                      style:
                          const TextStyle(fontSize: 15, color: ZypColors.text2)),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      _figure('${s.plays}', 'songs'),
                      _figure('${s.artists}', 'artists'),
                      _figure('${s.prismScore}', 'Prism score', accent: true),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (s.topArtists.isNotEmpty) ...[
                    _label('Top artists'),
                    for (var i = 0; i < s.topArtists.length && i < 3; i++)
                      _rankRow(i + 1, s.topArtists[i].title, null, null),
                    const SizedBox(height: 10),
                  ],
                  if (s.topSongs.isNotEmpty) ...[
                    _label('Top songs'),
                    for (var i = 0; i < s.topSongs.length && i < 3; i++)
                      _rankRow(i + 1, s.topSongs[i].title,
                          s.topSongs[i].subtitle, s.topSongs[i].thumbnailUrl),
                  ],
                  const Spacer(),
                  Container(height: 1, color: ZypColors.line),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          [
                            if (s.topGenres.isNotEmpty) s.topGenres.first.title,
                            if (habit.isNotEmpty) habit,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, color: ZypColors.text2),
                        ),
                      ),
                      const Text('ZYP Music',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: ZypColors.text3)),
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

  Widget _figure(String value, String label, {bool accent = false}) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: accent ? ZypColors.accent : ZypColors.text,
                  fontFeatures: const [ui.FontFeature.tabularFigures()])),
          Text(label,
              style: const TextStyle(fontSize: 12, color: ZypColors.text2)),
        ],
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: ZypColors.text3)),
      );

  Widget _rankRow(int rank, String title, String? subtitle, String? art) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            child: Text('$rank',
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ZypColors.accent)),
          ),
          if (art != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(ZypRadius.chip),
              child: CachedNetworkImage(
                imageUrl: rewriteThumbnailSize(art, 120),
                width: 34,
                height: 34,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) =>
                    Container(width: 34, height: 34, color: ZypColors.raised),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text)),
                if (subtitle != null && subtitle.isNotEmpty)
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, color: ZypColors.text2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The ZYP play triangle, pointing right, with softly rounded corners.
class ZypTrianglePainter extends CustomPainter {
  final Color color;
  ZypTrianglePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide * 0.08;
    final path = Path()
      ..moveTo(r, 0)
      ..lineTo(size.width - r, size.height / 2 - r * 0.6)
      ..quadraticBezierTo(size.width, size.height / 2, size.width - r,
          size.height / 2 + r * 0.6)
      ..lineTo(r, size.height)
      ..quadraticBezierTo(0, size.height, 0, size.height - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(ZypTrianglePainter old) => old.color != color;
}
