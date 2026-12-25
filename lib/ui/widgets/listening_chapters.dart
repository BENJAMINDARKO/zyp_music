import 'dart:math';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../core/services/listening_story.dart';
import '../../core/services/recap_insights.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../motion/genre_color.dart';
import 'network_cover.dart';

/// Called when the listener taps play on a song a chapter points to.
typedef PlaySongs = void Function(List<StorySong> songs);

/// The colour a genre gets everywhere in Stats, the same as its motion.
Color genreColor(String? genre, int seed) =>
    genre == null ? ZypColors.text3 : colorOfGenre(genre, seed: seed);

const _tabular = [FontFeature.tabularFigures()];

/// Text styles that scale up for the full-screen story.
class ChapterText {
  final bool large;
  const ChapterText(this.large);
  TextStyle get headline => TextStyle(
      fontSize: large ? 30 : 20,
      height: 1.15,
      fontWeight: FontWeight.w700,
      color: ZypColors.text);
  TextStyle get body =>
      TextStyle(fontSize: large ? 17 : 15, height: 1.35, color: ZypColors.text2);
  TextStyle get strong => TextStyle(
      fontSize: large ? 17 : 15, fontWeight: FontWeight.w600, color: ZypColors.text);
  TextStyle get small =>
      TextStyle(fontSize: large ? 14 : 13, color: ZypColors.text3);
  TextStyle get big => TextStyle(
      fontSize: large ? 56 : 40,
      height: 1,
      fontWeight: FontWeight.w800,
      color: ZypColors.text,
      fontFeatures: _tabular);
}

Widget _cover(String? url, double size, {bool round = false}) => ClipRRect(
      borderRadius: BorderRadius.circular(round ? size / 2 : ZypRadius.chip),
      child: url == null
          ? Container(
              width: size,
              height: size,
              color: ZypColors.raised,
              child: Icon(PhosphorIconsRegular.musicNote,
                  size: size * 0.45, color: ZypColors.text3))
          : NetworkCover(
              imageUrl: rewriteThumbnailSize(url, 120),
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorWidget: (_, _, _) =>
                  Container(width: size, height: size, color: ZypColors.raised),
            ),
    );

/// One song with a play button.
class SongLine extends StatelessWidget {
  final StorySong song;
  final String? note;
  final VoidCallback? onPlay;
  final Widget? trailing;
  final bool large;
  const SongLine(this.song,
      {super.key, this.note, this.onPlay, this.trailing, this.large = false});

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    return InkWell(
      onTap: onPlay,
      borderRadius: BorderRadius.circular(ZypRadius.row),
      child: SizedBox(
        height: large ? 60 : 56,
        child: Row(
          children: [
            _cover(song.thumbnailUrl, 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.strong.copyWith(fontWeight: FontWeight.w500)),
                  Text(note ?? song.artist,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: t.small),
                ],
              ),
            ),
            ?trailing,
            if (onPlay != null)
              IconButton(
                tooltip: 'Play ${song.title}',
                onPressed: onPlay,
                icon: const Icon(PhosphorIconsFill.play,
                    size: 20, color: ZypColors.accent),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Weather ──────────────────────────────────────────────────────────────

IconData skyIcon(Sky s) => switch (s) {
      Sky.quiet => PhosphorIconsRegular.moonStars,
      Sky.sunny => PhosphorIconsRegular.sun,
      Sky.heatwave => PhosphorIconsRegular.fire,
      Sky.storm => PhosphorIconsRegular.cloudLightning,
      Sky.windy => PhosphorIconsRegular.wind,
      Sky.cloudy => PhosphorIconsRegular.cloud,
      Sky.mild => PhosphorIconsRegular.cloudSun,
    };

Color skyColor(Sky s) => switch (s) {
      Sky.quiet => ZypColors.text3,
      Sky.sunny => ZypColors.warn,
      Sky.heatwave => ZypColors.live,
      Sky.storm => const Color(0xFFB18CFF),
      Sky.windy => ZypColors.accent,
      Sky.cloudy => ZypColors.text2,
      Sky.mild => ZypColors.ok,
    };

class WeatherView extends StatelessWidget {
  final WeatherChapter c;
  final bool large;
  const WeatherView(this.c, {super.key, this.large = false});

  // A day whose songs have no measured sound has no weather to claim.
  static IconData _icon(SkyDay d) =>
      d.unmeasured ? PhosphorIconsRegular.musicNote : skyIcon(d.sky);
  static Color _color(SkyDay d) =>
      d.unmeasured ? ZypColors.text3 : skyColor(d.sky);
  static String _word(SkyDay d) => d.unmeasured ? 'Not measured yet' : d.sky.word;

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    final today = c.today;
    final facts = [
      if (today.plays > 0) '${today.plays} ${today.plays == 1 ? 'song' : 'songs'}',
      if (today.bpm != null) '${today.bpm!.round()} bpm',
      if (today.energy != null) 'energy ${(today.energy! * 100).round()}%',
      if (today.artists > 0) '${today.artists} ${today.artists == 1 ? 'artist' : 'artists'}',
    ];
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(_icon(today), size: large ? 56 : 40, color: _color(today)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Today: ${_word(today).toLowerCase()}', style: t.headline),
                  Text(
                      today.heatwaveArtist != null
                          ? 'A heatwave of ${today.heatwaveArtist}'
                          : facts.isEmpty
                              ? today.sky.meaning
                              : facts.join(' · '),
                      style: t.body),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            for (final d in c.days)
              Expanded(
                child: Semantics(
                  label: '${d.day.day}/${d.day.month}: ${_word(d)}, ${d.plays} songs',
                  excludeSemantics: true,
                  child: Column(
                    children: [
                      Icon(_icon(d),
                          size: large ? 22 : 18,
                          color: d.plays == 0 ? ZypColors.lineStrong : _color(d)),
                      const SizedBox(height: 4),
                      Text(letters[d.day.weekday - 1],
                          style: t.small.copyWith(
                              fontSize: 11,
                              fontWeight: d == today ? FontWeight.w700 : null,
                              color: d == today ? ZypColors.text : null)),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        Text(c.forecast, style: t.body),
        const SizedBox(height: 4),
        Text('Sun is energy and wind is tempo, against your usual. Clouds are calm, '
            'fire is one artist on repeat.',
            style: t.small),
      ],
    );
  }
}

// ── Clock ────────────────────────────────────────────────────────────────

class ClockView extends StatelessWidget {
  final ClockChapter c;
  final int seed;
  final bool large;
  final PlaySongs? onPlay;
  const ClockView(this.c,
      {super.key, required this.seed, this.large = false, this.onPlay});

  String _hour(int h) => '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'AM' : 'PM'}';

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    final now = c.hours[c.nowHour];
    final size = large ? 260.0 : 200.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Semantics(
            label: 'Your listening by hour. Busiest at ${_hour(c.busiestHour)}.',
            child: SizedBox(
              width: size,
              height: size,
              child: CustomPaint(
                painter: _ClockPainter(c, seed),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_hour(c.nowHour), style: t.strong),
                      Text(now.genre ?? (now.plays == 0 ? 'quiet hour' : 'genre unknown'),
                          style: t.small, textAlign: TextAlign.center),
                      if (now.bpm != null)
                        Text('${now.bpm!.round()} bpm', style: t.small),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
            'Busiest around ${_hour(c.busiestHour)}: '
            '${c.hours[c.busiestHour].plays} of ${c.hours.fold<int>(0, (n, h) => n + h.plays)} plays.',
            style: t.body),
        const SizedBox(height: 10),
        for (final p in c.parts)
          if (p.plays > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                        color: genreColor(p.genre, seed), shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(width: large ? 110 : 96, child: Text(p.name, style: t.strong)),
                  Expanded(
                    child: Text(
                      [
                        p.genre ?? 'genre unknown',
                        if (p.bpm != null) '${p.bpm!.round()} bpm',
                      ].join(' · '),
                      style: t.body,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
        if (c.nowSongs.isNotEmpty && onPlay != null) ...[
          const SizedBox(height: 6),
          FilledButton.tonalIcon(
            onPressed: () => onPlay!(c.nowSongs),
            icon: const Icon(PhosphorIconsFill.play, size: 18),
            label: Text('Play your ${_hour(c.nowHour)} sound'),
          ),
        ],
      ],
    );
  }
}

class _ClockPainter extends CustomPainter {
  final ClockChapter c;
  final int seed;
  _ClockPainter(this.c, this.seed);

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final outer = size.shortestSide / 2;
    final inner = outer * 0.52;
    final most = c.hours.map((h) => h.plays).fold<int>(1, max);
    const gap = 0.025;
    for (final h in c.hours) {
      final start = -pi / 2 + h.hour * 2 * pi / 24 + gap;
      const sweep = 2 * pi / 24 - gap * 2;
      final share = h.plays / most;
      final r = inner + (outer - inner) * (0.18 + 0.82 * share);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r - inner
        ..color = h.plays == 0
            ? ZypColors.raised2
            : genreColor(h.genre, seed).withValues(alpha: 0.45 + 0.55 * share);
      final mid = (inner + r) / 2;
      canvas.drawArc(Rect.fromCircle(center: centre, radius: mid), start, sweep,
          false, paint);
    }
    // The hand points at now.
    final a = -pi / 2 + (c.nowHour + 0.5) * 2 * pi / 24;
    canvas.drawLine(
      centre + Offset(cos(a), sin(a)) * (inner - 10),
      centre + Offset(cos(a), sin(a)) * (outer + 2),
      Paint()
        ..color = ZypColors.text
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_ClockPainter old) => old.c != c || old.seed != seed;
}

// ── Garden ───────────────────────────────────────────────────────────────

String growthWord(Plant p) => switch (p.growth) {
      Growth.sprout => 'new',
      Growth.growing => 'growing',
      Growth.steady => 'steady',
      Growth.fading => 'fading',
      Growth.wilting => '${p.daysSinceLast} days dry',
    };

class GardenView extends StatefulWidget {
  final GardenChapter c;
  final int seed;
  final bool large;
  final void Function(String artist)? onArtist;
  const GardenView(this.c,
      {super.key, required this.seed, this.large = false, this.onArtist});

  @override
  State<GardenView> createState() => _GardenViewState();
}

class _GardenViewState extends State<GardenView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _sway = AnimationController(
      vsync: this, duration: const Duration(seconds: 4));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _sway.stop();
    } else if (!_sway.isAnimating) {
      _sway.repeat();
    }
  }

  @override
  void dispose() {
    _sway.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final t = ChapterText(widget.large);
    final plants = c.plants;
    final growing = c.of(Growth.growing).map((p) => p.artist).take(2).toList();
    final sprouts = c.of(Growth.sprout).map((p) => p.artist).take(2).toList();
    final fading = c.of(Growth.fading).map((p) => p.artist).take(2).toList();
    final wilting = c.of(Growth.wilting).map((p) => p.artist).take(2).toList();
    final lines = [
      if (growing.isNotEmpty) '${growing.join(' and ')} ${growing.length == 1 ? 'is' : 'are'} growing.',
      if (sprouts.isNotEmpty) 'New sprouts: ${sprouts.join(', ')}.',
      if (fading.isNotEmpty) 'Fading: ${fading.join(', ')}.',
      if (wilting.isNotEmpty) 'Drying out: ${wilting.join(', ')}. Water them?',
      if (c.weedsPulled > 0)
        'You pulled ${c.weedsPulled} weed${c.weedsPulled == 1 ? '' : 's'} (songs disliked or artists blocked).',
    ];
    final height = widget.large ? 210.0 : 170.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final p in plants)
                Expanded(
                  child: Semantics(
                    button: widget.onArtist != null,
                    label: '${p.artist}, ${growthWord(p)}, ${p.plays} plays'
                        '${p.flowering ? ', liked' : ''}${p.rooted ? ', downloaded' : ''}',
                    excludeSemantics: true,
                    child: GestureDetector(
                      onTap: widget.onArtist == null
                          ? null
                          : () => widget.onArtist!(p.artist),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Expanded(
                            child: AnimatedBuilder(
                              animation: _sway,
                              builder: (_, _) => CustomPaint(
                                size: Size.infinite,
                                painter: _PlantPainter(
                                  p,
                                  genreColor(p.genre, widget.seed),
                                  _sway.value,
                                  plants.map((x) => x.plays).fold<int>(1, max),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(p.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: t.small.copyWith(fontSize: 11, color: ZypColors.text2)),
                          Text(growthWord(p),
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              style: t.small.copyWith(fontSize: 10)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l, style: t.body),
          ),
        Text(
            'Plays grow a plant, a like makes it flower, a download gives it roots. '
            'Growing and fading compare the last 2 weeks with the 2 before.',
            style: t.small),
      ],
    );
  }
}

class _PlantPainter extends CustomPainter {
  final Plant p;
  final Color color;
  final double sway;
  final int most;
  _PlantPainter(this.p, this.color, this.sway, this.most);

  @override
  void paint(Canvas canvas, Size size) {
    final ground = size.height - 10;
    final base = Offset(size.width / 2, ground);
    // Roots under the soil line for downloaded artists.
    final soil = Paint()
      ..color = ZypColors.lineStrong
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, ground), Offset(size.width, ground), soil);
    if (p.rooted) {
      final root = Paint()
        ..color = ZypColors.text3
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      for (final dx in [-7.0, 0.0, 7.0]) {
        canvas.drawPath(
            Path()
              ..moveTo(base.dx, ground)
              ..quadraticBezierTo(base.dx + dx, ground + 4, base.dx + dx * 1.3, ground + 9),
            root);
      }
    }
    final wilt = p.growth == Growth.wilting;
    final share = (log(p.plays + 1) / log(most + 1)).clamp(0.15, 1.0);
    final h = (size.height - 30) * share;
    final swing = sin(sway * 2 * pi + p.artist.length) * (wilt ? 1.5 : 4) * share;
    final droop = wilt ? h * 0.45 : 0.0;
    final tip = Offset(base.dx + swing + droop * 0.6, ground - h + droop);
    final stemColor = wilt ? const Color(0xFF8A7B55) : color;
    final stem = Paint()
      ..color = stemColor.withValues(alpha: wilt ? 0.7 : 0.9)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final ctrl = Offset(base.dx + swing * 0.3, ground - h * 0.6);
    canvas.drawPath(
        Path()
          ..moveTo(base.dx, base.dy)
          ..quadraticBezierTo(ctrl.dx, ctrl.dy, tip.dx, tip.dy),
        stem);
    // Leaves: more for plants played recently.
    final leaves = min(4, 1 + p.recent ~/ 2);
    final leaf = Paint()..color = stemColor.withValues(alpha: wilt ? 0.45 : 0.7);
    for (var i = 0; i < leaves; i++) {
      final f = 0.3 + i * 0.17;
      final at = Offset.lerp(base, tip, f)!;
      final dir = i.isEven ? 1.0 : -1.0;
      final len = 8.0 + 4 * share;
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.rotate(dir * (wilt ? 1.2 : 0.7) + swing * 0.02);
      canvas.drawOval(
          Rect.fromCenter(center: Offset(dir * len / 2, 0), width: len, height: len * 0.45),
          leaf);
      canvas.restore();
    }
    if (p.flowering) {
      final petal = Paint()..color = color;
      for (var i = 0; i < 5; i++) {
        final a = i * 2 * pi / 5 + sway * 0.5;
        canvas.drawCircle(tip + Offset(cos(a), sin(a)) * 4.5, 3.6, petal);
      }
      canvas.drawCircle(tip, 2.6, Paint()..color = ZypColors.warn);
    } else if (p.growth == Growth.sprout) {
      canvas.drawCircle(tip, 3, Paint()..color = ZypColors.ok);
    } else {
      canvas.drawCircle(tip, 2.4, Paint()..color = stemColor);
    }
  }

  @override
  bool shouldRepaint(_PlantPainter old) =>
      old.sway != sway || old.p != p || old.color != color;
}

// ── Passport ─────────────────────────────────────────────────────────────

String flagOf(String code) => code.length != 2
    ? ''
    : String.fromCharCodes(code.toUpperCase().codeUnits.map((c) => 0x1F1E6 + c - 65));

class PassportView extends StatelessWidget {
  final PassportChapter c;
  final int seed;
  final bool large;

  /// How many artists are still being looked up.
  final ValueListenable<int>? lookingUp;
  const PassportView(this.c,
      {super.key, required this.seed, this.large = false, this.lookingUp});

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    const months = _monthNames;
    final all = c.byPlays;
    final stamps = all.take(6).toList();
    // Ones first heard in this period that aren't among the biggest.
    final fresh = [
      for (final s in all.skip(6))
        if (s.isNew) s
    ];
    final top = all.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            '${c.stamps.length} ${c.stamps.length == 1 ? 'country' : 'countries'}',
            style: t.headline),
        Text(
            [
              'From the past year. ${(top.plays * 100 / c.placed).round()}% '
                  'of it comes from ${top.country}.',
              if (stamps.length < all.length) 'These are your biggest ${stamps.length}.',
            ].join(' '),
            style: t.body),
        const SizedBox(height: 14),
        for (var i = 0; i < stamps.length; i++)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 28,
                  child: Column(
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        margin: const EdgeInsets.only(top: 4),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: stamps[i].isNew ? ZypColors.accent : ZypColors.raised2,
                          border: Border.all(color: genreColor(stamps[i].topArtist, seed), width: 2),
                        ),
                      ),
                      if (i < stamps.length - 1)
                        Expanded(
                          child: Container(width: 2, color: ZypColors.lineStrong),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${flagOf(stamps[i].code)}  ${stamps[i].country}', style: t.strong),
                        Text(
                          [
                            'Mostly ${stamps[i].topArtist}',
                            if (!stamps[i].older)
                              '${stamps[i].isNew ? 'new' : 'since'} ${stamps[i].firstHeard.day} ${months[stamps[i].firstHeard.month - 1]}'
                                '${stamps[i].firstHeard.year == DateTime.now().year ? '' : ' ${stamps[i].firstHeard.year}'}',
                          ].join(' · '),
                          style: t.small,
                        ),
                      ],
                    ),
                  ),
                ),
                Text('${stamps[i].plays} ${stamps[i].plays == 1 ? 'play' : 'plays'}',
                    style: t.small.copyWith(fontFeatures: _tabular)),
              ],
            ),
          ),
        if (fresh.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
                'New this time: ${[
                  for (final s in fresh.take(4))
                    '${flagOf(s.code)} ${s.country} (${s.firstArtist})'
                ].join(', ')}${fresh.length > 4 ? ' and ${fresh.length - 4} more' : ''}.',
                style: t.body),
          ),
        if (c.unplaced > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
                '${c.unplaced} ${c.unplaced == 1 ? 'play has' : 'plays have'} no known country, '
                'so no stamp.',
                style: t.small),
          ),
        if (lookingUp case final left?)
          ValueListenableBuilder<int>(
            valueListenable: left,
            builder: (_, n, _) => n == 0
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                        'Checking where $n more ${n == 1 ? 'artist is' : 'artists are'} from. '
                        'This list updates by itself.',
                        style: t.small),
                  ),
          ),
        if (c.nextBorder != null) ...[
          const SizedBox(height: 4),
          Text('Next border', style: t.strong),
          Text(
            '${flagOf(c.nextBorder!.country!)} ${RecapInsights.countryName(c.nextBorder!.country!)}, '
            'with ${c.nextBorder!.name}. '
            '${c.nextBorder!.matchedGenre == c.nextBorder!.becauseGenre ? 'They play ${c.nextBorder!.matchedGenre}, like much of what you hear.' : 'Their ${c.nextBorder!.matchedGenre} is close to your ${c.nextBorder!.becauseGenre}.'}',
            style: t.body,
          ),
        ],
      ],
    );
  }
}

const _monthNames = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

// ── You and the DJ ───────────────────────────────────────────────────────

class DjView extends StatelessWidget {
  final DjChapter c;
  final bool large;
  const DjView(this.c, {super.key, this.large = false});

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    final total = max(1, c.yourPicks + c.djPicks);
    final driver = c.djPicks == c.yourPicks
        ? 'You and the DJ, evenly'
        : c.djPicks > c.yourPicks
            ? 'The DJ drove more'
            : 'You drove more';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.djPicks == 0 ? 'All your own picks' : driver, style: t.headline),
        const SizedBox(height: 12),
        Row(
          children: [
            Text('You ${c.yourPicks}', style: t.strong),
            const Spacer(),
            Text(
                [
                  if (c.autoPicks > 0) 'Auto DJ ${c.autoPicks}',
                  if (c.smartPicks > 0) 'DJ Mix ${c.smartPicks}',
                  if (c.djPicks == 0) 'DJ 0',
                ].join(' · '),
                style: t.strong),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 10,
            child: Row(
              children: [
                if (c.yourPicks > 0)
                  Expanded(flex: max(1, c.yourPicks * 100 ~/ total), child: Container(color: ZypColors.accent)),
                if (c.autoPicks > 0)
                  Expanded(flex: max(1, c.autoPicks * 100 ~/ total), child: Container(color: ZypColors.ok)),
                if (c.smartPicks > 0)
                  Expanded(flex: max(1, c.smartPicks * 100 ~/ total), child: Container(color: ZypColors.warn)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        if (c.djPicks > 0)
          Text(
              'You kept ${c.djKept} of the DJ\'s ${c.djKept + c.djSkipped} picks '
              '(${(c.djHitRate * 100).round()}%)'
              '${c.yourPicks > 0 ? ', and ${(c.yourHitRate * 100).round()}% of your own' : ''}.',
              style: t.body)
        else
          Text('Turn on Auto DJ or DJ Mix and see how well it knows you.', style: t.body),
        if (c.introductions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('It introduced you to', style: t.strong),
          for (final i in c.introductions)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('${i.artist}: ${i.outcome}', style: t.body),
            ),
        ],
        if (c.lesson != null) ...[
          const SizedBox(height: 12),
          Text('What it is learning: ${c.lesson}', style: t.body),
        ],
        if (c.since case final since?) ...[
          const SizedBox(height: 8),
          Text(
              'Counted in this app since ${since.day} ${_monthNames[since.month - 1]}. '
              'A song is kept once most of it has played.',
              style: t.small),
        ],
      ],
    );
  }
}

// ── Rituals ──────────────────────────────────────────────────────────────

class RitualsView extends StatelessWidget {
  final RitualsChapter c;
  final bool large;
  final PlaySongs? onPlay;
  const RitualsView(this.c, {super.key, this.large = false, this.onPlay});

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (c.busiest case final b?)
          Text(
              'No sound has a time of its own yet. In the last 8 weeks you '
              'listened most on ${b.when}: ${b.plays} of ${b.of} plays. A sound '
              'that leads the same time of the week for 3 weeks shows up here.',
              style: t.body),
        for (final r in c.rituals)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${r.when} · ${r.what}', style: t.strong),
                      Text(
                        r.isNew
                            ? 'New: ${r.weeks} weeks so far'
                            : r.streak >= 2
                                ? '${r.streak} weeks in a row'
                                : '${r.weeks} of the last 8 weeks',
                        style: t.small,
                      ),
                    ],
                  ),
                ),
                if (onPlay != null && r.songs.isNotEmpty)
                  IconButton(
                    tooltip: 'Play ${r.when} ${r.what}',
                    onPressed: () => onPlay!(r.songs),
                    icon: const Icon(PhosphorIconsFill.play, size: 20, color: ZypColors.accent),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

// ── Keepers and passers ─────────────────────────────────────────────────

class KeepersView extends StatelessWidget {
  final KeepersChapter c;
  final bool large;
  final PlaySongs? onPlay;
  final bool Function(StorySong)? isLiked;
  final void Function(StorySong)? onLike;
  const KeepersView(this.c,
      {super.key, this.large = false, this.onPlay, this.isLiked, this.onLike});

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (c.started > 0) ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${(c.finishRate * 100).round()}%', style: t.big),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('of the songs you start, you finish', style: t.body),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            [
              '${c.finished} kept, ${c.started - c.finished} passed',
              if (c.usualSkipSecond != null) 'you usually move on after ${c.usualSkipSecond} s',
            ].join(' · '),
            style: t.small,
          ),
        ],
        if (c.mostPassed != null) ...[
          const SizedBox(height: 10),
          Text(
              'You passed on ${c.mostPassed!.artist} ${c.mostPassed!.skips} of '
              '${c.mostPassed!.starts} times.',
              style: t.body),
        ],
        if (c.quietFavourites.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Quiet favourites', style: t.strong),
          Text('Finished every time, never liked.', style: t.small),
          for (final q in c.quietFavourites)
            SongLine(
              q.song,
              large: large,
              note: '${q.song.artist} · finished ${q.times} of ${q.times}',
              onPlay: onPlay == null ? null : () => onPlay!([q.song]),
              trailing: onLike == null
                  ? null
                  : IconButton(
                      tooltip: 'Like ${q.song.title}',
                      onPressed: () => onLike!(q.song),
                      icon: Icon(
                        (isLiked?.call(q.song) ?? false)
                            ? PhosphorIconsFill.heart
                            : PhosphorIconsRegular.heart,
                        size: 20,
                        color: ZypColors.text2,
                      ),
                    ),
            ),
        ],
        if (c.leftBehind.isNotEmpty) ...[
          const SizedBox(height: 14),
          Text('Liked, then left behind', style: t.strong),
          Text('Not played in over 60 days.', style: t.small),
          for (final s in c.leftBehind)
            SongLine(s,
                large: large,
                onPlay: onPlay == null ? null : () => onPlay!([s])),
        ],
      ],
    );
  }
}

// ── Then and now ─────────────────────────────────────────────────────────

class ThenNowView extends StatelessWidget {
  final ThenNowChapter c;
  final int seed;
  final bool large;
  const ThenNowView(this.c, {super.key, required this.seed, this.large = false});

  String _v(Shift s, double v) => switch (s.unit) {
        'bpm' => '${v.round()} bpm',
        '/wk' => '${v.toStringAsFixed(v < 10 ? 1 : 0)}/wk',
        _ => '${v.round()}%',
      };

  @override
  Widget build(BuildContext context) {
    final t = ChapterText(large);
    final rows = [
      ...c.genres,
      ?c.tempo,
      ?c.energy,
      ?c.karaoke,
      ?c.djShare,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(c.headline, style: t.headline),
        const SizedBox(height: 4),
        Text('The earliest ${c.days} days of the past year against the latest ${c.days}.',
            style: t.small),
        const SizedBox(height: 12),
        if (rows.isNotEmpty) Row(
          children: [
            const Expanded(child: SizedBox()),
            SizedBox(width: 80, child: Text(c.thenLabel, style: t.small, textAlign: TextAlign.right)),
            const SizedBox(width: 24),
            SizedBox(width: 80, child: Text(c.nowLabel, style: t.small, textAlign: TextAlign.right)),
          ],
        ),
        for (final s in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                if (s.unit == '%' && c.genres.contains(s))
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(color: genreColor(s.label, seed), shape: BoxShape.circle),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.label, style: t.strong, overflow: TextOverflow.ellipsis),
                      if (s.note != null) Text(s.note!, style: t.small),
                    ],
                  ),
                ),
                SizedBox(
                    width: 80,
                    child: Text(_v(s, s.then),
                        style: t.body.copyWith(fontFeatures: _tabular), textAlign: TextAlign.right)),
                SizedBox(
                  width: 24,
                  child: Icon(
                    s.change.abs() < 0.5
                        ? PhosphorIconsRegular.arrowRight
                        : s.change > 0
                            ? PhosphorIconsRegular.arrowUp
                            : PhosphorIconsRegular.arrowDown,
                    size: 16,
                    color: ZypColors.text3,
                  ),
                ),
                SizedBox(
                    width: 80,
                    child: Text(_v(s, s.now),
                        style: t.strong.copyWith(fontFeatures: _tabular), textAlign: TextAlign.right)),
              ],
            ),
          ),
      ],
    );
  }
}
