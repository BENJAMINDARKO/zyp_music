import 'dart:io';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path_provider/path_provider.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/services/genre_enrichment_service.dart';
import '../../core/services/genre_proximity_graph.dart';
import '../../core/services/listening_summary.dart';
import '../../core/services/recap_insights.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../widgets/recap_card.dart';

/// A week, month or year told as a run of story pages: who you were as a
/// listener, your sound and its neighbours in the genre graph, its tempo and
/// energy, where your music comes from, your top artists and songs, the
/// voices you found, how the period moved, and artists to play next. Every
/// page can be shared as a 1080x1920 image, and the last page turns the
/// recap into playlists.
class RecapStoryScreen extends StatefulWidget {
  final List<Map<String, dynamic>> rows;
  final RecapPeriod period;
  const RecapStoryScreen({super.key, required this.rows, required this.period});

  static Future<void> open(BuildContext context,
      {required List<Map<String, dynamic>> rows, required RecapPeriod period}) {
    return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      opaque: true,
      transitionDuration: MediaQuery.of(context).disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 280),
      pageBuilder: (_, __, ___) => RecapStoryScreen(rows: rows, period: period),
      transitionsBuilder: (_, anim, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: child,
      ),
    ));
  }

  @override
  State<RecapStoryScreen> createState() => _RecapStoryScreenState();
}

class _RecapStoryScreenState extends State<RecapStoryScreen> {
  final _controller = PageController();
  late final RecapInsights _r;
  late final List<_Page> _pages;
  final Map<int, GlobalKey> _keys = {};
  int _index = 0;
  bool _sharing = false;
  double _dragDown = 0;

  @override
  void initState() {
    super.initState();
    final enrichment = context.read<GenreEnrichmentService>();
    final graph = context.read<GenreProximityGraph>();
    _r = RecapInsights.build(
      rows: widget.rows,
      period: widget.period,
      artistLookup: (artist) {
        final m = enrichment
            .readMatrixFor(Track(id: '', title: '', author: artist));
        return m == null
            ? null
            : (country: m.country?.toUpperCase(), genres: m.allGenres);
      },
      neighbors: (g) => graph.neighborsOf(g),
      curatedArtists: enrichment.curatedArtists,
    );
    _pages = _buildPages();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // ── Pages ──────────────────────────────────────────────────────────────

  List<_Page> _buildPages() {
    final s = _r.summary;
    return [
      _Page('Intro', _intro),
      _Page('Personality', _persona),
      if (_r.genres.isNotEmpty) _Page('Sound', _sound),
      if (_r.avgBpm != null) _Page('Pulse', _pulse),
      if (_r.countries.isNotEmpty) _Page('Roots', _roots),
      if (s.topArtists.isNotEmpty) _Page('Artists', _artists),
      if (s.topSongs.isNotEmpty) _Page('Songs', _songs),
      if (_r.discoveries.isNotEmpty) _Page('New voices', _discoveries),
      if (_r.chapters.length >= 2) _Page('Chapters', _chapters),
      if (_r.suggestions.isNotEmpty) _Page('Next', _next),
      _Page('Summary', () => RecapCard(summary: s)),
      _Page('Playlists', _playlists, shareable: false),
    ];
  }

  String get _periodWord => switch (widget.period) {
        RecapPeriod.week => 'week',
        RecapPeriod.month => 'month',
        RecapPeriod.year => 'year',
      };

  String get _titleOfPeriod => switch (widget.period) {
        RecapPeriod.week => 'Your week',
        RecapPeriod.month =>
          'Your ${_r.summary.periodLabel.split(' ').first}',
        RecapPeriod.year => 'Your ${_r.summary.periodLabel}',
      };

  Widget _intro() {
    final s = _r.summary;
    return _Frame(
      period: s.periodLabel,
      bigTriangle: true,
      children: [
        const Spacer(),
        _kicker('ZYP Recap'),
        _headline(_titleOfPeriod, size: 40),
        const SizedBox(height: 4),
        _body('in sound'),
        const SizedBox(height: 40),
        _bigNumber(_thousands(s.minutes)),
        _body(s.minutesEstimated ? 'minutes of music, about' : 'minutes of music'),
        const SizedBox(height: 22),
        _body(
            '${s.plays} songs heard all the way through, from ${s.artists} '
            'artists, across ${s.activeDays} '
            '${s.activeDays == 1 ? 'day' : 'days'}.'),
        const Spacer(flex: 2),
        _hint('Tap to keep going'),
      ],
    );
  }

  Widget _persona() {
    final p = _r.persona;
    final words = p.title.split(' ');
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Your listening personality'),
        const Spacer(),
        RichText(
          text: TextSpan(
            style: _headlineStyle(38),
            children: [
              TextSpan(text: '${words.take(words.length - 1).join(' ')} '),
              TextSpan(
                  text: words.last,
                  style: const TextStyle(color: ZypColors.accent)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _body(p.summary, size: 17),
        const SizedBox(height: 28),
        for (final reason in p.reasons) _bullet(reason),
        const Spacer(flex: 2),
      ],
    );
  }

  Widget _sound() {
    final total = _r.genres.fold<int>(0, (a, e) => a + e.value);
    final top = _r.genres.first.key;
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Your sound this $_periodWord'),
        const Spacer(),
        _headline(top, size: 44),
        if (_r.soundNeighbours.isNotEmpty) ...[
          const SizedBox(height: 6),
          _body('with ${_r.soundNeighbours.join(' and ')} right next to it',
              size: 17),
        ],
        const SizedBox(height: 28),
        for (final g in _r.genres.take(5))
          _bar(g.key, g.value / total, '${(g.value / total * 100).round()}%'),
        const SizedBox(height: 18),
        _body(_r.rangeLine),
        const Spacer(flex: 2),
      ],
    );
  }

  Widget _pulse() {
    final peak = _r.peakSong;
    final calm = _r.calmSong;
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Your pulse'),
        const Spacer(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _bigNumber('${_r.avgBpm!.round()}'),
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _body('BPM on average', size: 17),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_r.pulseLine != null) _body(_r.pulseLine!, size: 17),
        const SizedBox(height: 24),
        _meter('Energy', _r.avgEnergy ?? 0.5),
        const SizedBox(height: 24),
        if (peak != null) _songLine('Most energy', peak),
        if (calm != null && calm != peak) _songLine('Calmest', calm),
        const SizedBox(height: 12),
        if (_r.nightLine != null) _body(_r.nightLine!),
        const Spacer(flex: 2),
        _hint('Measured from the songs themselves'),
      ],
    );
  }

  Widget _roots() {
    final top = _r.countries.first;
    final share = (_r.topCountryShare * 100).round();
    final name = RecapInsights.countryName(top.key) ?? top.key;
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Where your music comes from'),
        const Spacer(),
        _bigNumber('$share%'),
        _body('of the songs you played came from $name.', size: 17),
        const SizedBox(height: 28),
        for (final c in _r.countries.take(5))
          _bar(RecapInsights.countryName(c.key) ?? c.key,
              c.value / _r.playsWithKnownCountry,
              '${(c.value / _r.playsWithKnownCountry * 100).round()}%'),
        const SizedBox(height: 14),
        if (_r.countries.length > 1)
          _body('${_r.countries.length} countries in your rotation.'),
        const Spacer(flex: 2),
      ],
    );
  }

  Widget _artists() {
    final list = _r.summary.topArtists;
    final first = list.first;
    final share = _r.summary.plays == 0
        ? 0
        : (first.plays / _r.summary.plays * 100).round();
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Your top artists'),
        const SizedBox(height: 18),
        _art(first.thumbnailUrl, 150),
        const SizedBox(height: 14),
        _headline(first.title, size: 30),
        _body('${first.plays} plays, $share% of everything you heard'),
        const SizedBox(height: 22),
        for (var i = 1; i < list.length && i < 5; i++)
          _rank(i + 1, list[i].title, '${list[i].plays} plays', null),
        const Spacer(),
      ],
    );
  }

  Widget _songs() {
    final list = _r.summary.topSongs;
    final first = list.first;
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Your top songs'),
        const SizedBox(height: 18),
        _art(first.thumbnailUrl, 150),
        const SizedBox(height: 14),
        _headline(first.title, size: 28, maxLines: 2),
        _body('${first.subtitle ?? ''} · ${first.plays} plays'),
        const SizedBox(height: 18),
        for (var i = 1; i < list.length && i < 5; i++)
          _rank(i + 1, list[i].title, list[i].subtitle, list[i].thumbnailUrl),
        const Spacer(),
        if (_r.onRepeat.length > 1)
          _body('${_r.onRepeat.length} songs stayed on repeat, '
              'three plays or more.'),
      ],
    );
  }

  Widget _discoveries() {
    final n = _r.summary.newArtists;
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('New voices'),
        const Spacer(),
        _bigNumber('$n'),
        _body(
            '${n == 1 ? 'artist was' : 'artists were'} new to you this $_periodWord.',
            size: 17),
        const SizedBox(height: 26),
        _small('The ones that stuck'),
        const SizedBox(height: 8),
        for (final d in _r.discoveries.take(4))
          _rank(null, d.artist,
              'First heard ${d.firstHeard.day} ${_month(d.firstHeard.month)} · ${d.plays} plays',
              null),
        const Spacer(flex: 2),
      ],
    );
  }

  Widget _chapters() {
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker(widget.period == RecapPeriod.year
            ? 'Your year in chapters'
            : 'Your month, week by week'),
        const SizedBox(height: 26),
        for (var i = 0; i < _r.chapters.length && i < 7; i++)
          _chapter(_r.chapters[i], last: i == _r.chapters.length - 1 || i == 6),
        const Spacer(),
      ],
    );
  }

  Widget _next() {
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Next for your sound'),
        const SizedBox(height: 10),
        _headline('Artists you haven\'t played yet', size: 26, maxLines: 2),
        const SizedBox(height: 6),
        _body('Picked from the ZYP genre graph, closest to what you play.'),
        const SizedBox(height: 18),
        for (final s in _r.suggestions.take(6))
          _rank(
              null,
              s.name,
              [
                s.matchedGenre == s.becauseGenre
                    ? s.matchedGenre
                    : '${s.matchedGenre}, near your ${s.becauseGenre}',
                if (s.country != null &&
                    RecapInsights.countryName(s.country!) != null)
                  RecapInsights.countryName(s.country!)!,
              ].join(' · '),
              null),
        const Spacer(),
      ],
    );
  }

  Widget _playlists() {
    final hasEnergy = _r.avgBpm != null;
    return _Frame(
      period: _r.summary.periodLabel,
      children: [
        _kicker('Keep it'),
        const SizedBox(height: 10),
        _headline('Turn your $_periodWord into playlists', size: 28, maxLines: 2),
        const SizedBox(height: 22),
        _PlaylistOption(
          icon: PhosphorIconsRegular.trophy,
          title: 'Your top songs',
          detail: 'Everything you played, most played first',
          onSave: () => _savePlaylist(_topSongs(), 'Top songs'),
        ),
        if (hasEnergy)
          _PlaylistOption(
            icon: PhosphorIconsRegular.waveform,
            title: 'Energy arc',
            detail: 'Your songs from calm to peak, by measured energy',
            onSave: () => _savePlaylist(_energyArc(), 'Energy arc'),
          ),
        if (_r.suggestions.isNotEmpty)
          _PlaylistOption(
            icon: PhosphorIconsRegular.compass,
            title: 'Next for your sound',
            detail: 'Songs from the artists on the last page',
            onSave: () => _savePlaylist(null, 'Next for your sound'),
          ),
      ],
    );
  }

  // ── Playlists ──────────────────────────────────────────────────────────

  List<Track> _distinctTracks(Iterable<Map<String, dynamic>> rows) {
    final seen = <String>{};
    return [
      for (final r in rows)
        if (seen.add(r['track_id'] as String))
          Track(
            id: r['track_id'] as String,
            title: (r['title'] as String?) ?? 'Unknown song',
            author: (r['author'] as String?) ?? (r['artist_name'] as String?),
            thumbnailUrl: r['thumbnail_url'] as String?,
          ),
    ];
  }

  List<Track> _topSongs() {
    final plays = <String, int>{};
    for (final r in _r.periodRows) {
      final id = r['track_id'] as String;
      plays[id] = (plays[id] ?? 0) + 1;
    }
    final rows = [..._r.periodRows]..sort((a, b) =>
        (plays[b['track_id']] ?? 0).compareTo(plays[a['track_id']] ?? 0));
    return _distinctTracks(rows).take(50).toList();
  }

  List<Track> _energyArc() {
    double e(Map<String, dynamic> r) =>
        (r['energy_level'] as num?)?.toDouble() ?? 0.5;
    final measured = _r.periodRows
        .where((r) => ((r['bpm'] as num?) ?? 0) > 0)
        .toList()
      ..sort((a, b) => e(a).compareTo(e(b)));
    return _distinctTracks(measured).take(50).toList();
  }

  Future<List<Track>> _nextForYou() async {
    final playlists = context.read<PlaylistProvider>();
    final out = <Track>[];
    final seen = <String>{};
    for (final s in _r.suggestions.take(10)) {
      final found = await playlists.searchTracks(s.name);
      final byArtist = found
          .where((t) =>
              (t.author ?? '').toLowerCase().contains(s.name.toLowerCase()))
          .take(2);
      for (final t in byArtist) {
        if (seen.add(t.id)) out.add(t);
      }
    }
    return out;
  }

  Future<void> _savePlaylist(List<Track>? tracks, String name) async {
    final messenger = ScaffoldMessenger.of(context);
    final playlists = context.read<PlaylistProvider>();
    final player = context.read<PlayerProvider>();
    try {
      if (tracks == null) {
        messenger.showSnackBar(
            const SnackBar(content: Text('Finding songs…')));
        tracks = await _nextForYou();
      }
      if (tracks.isEmpty) {
        messenger.hideCurrentSnackBar();
        messenger.showSnackBar(const SnackBar(
            content: Text("Couldn't find songs for this playlist.")));
        return;
      }
      final playlist =
          await playlists.createPlaylist('$name · ${_r.summary.periodLabel}');
      await playlists.addTracksToPlaylist(playlist.id, tracks);
      final saved = tracks;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        content: Text('Saved "${playlist.title}" with ${saved.length} songs'),
        action: SnackBarAction(
          label: 'Play',
          onPressed: () =>
              player.playQueueWithNewSession(saved, playlistId: playlist.id),
        ),
      ));
    } catch (e) {
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(const SnackBar(
          content: Text("Couldn't save the playlist. Try again.")));
    }
  }

  // ── Share ──────────────────────────────────────────────────────────────

  Future<void> _share() async {
    final key = _keys[_index];
    final boundary =
        key?.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    setState(() => _sharing = true);
    try {
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/zyp_recap_${widget.period.name}_'
          '${_pages[_index].name.replaceAll(' ', '_').toLowerCase()}.png');
      await file.writeAsBytes(data.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(
        files: [XFile(file.path, mimeType: 'image/png')],
        text: 'My ZYP Music recap, ${_r.summary.periodLabel}',
      ));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Couldn't share this page.")));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  // ── Navigation ─────────────────────────────────────────────────────────

  void _go(int delta) {
    final target = _index + delta;
    if (target < 0) return;
    if (target >= _pages.length) {
      Navigator.of(context).maybePop();
      return;
    }
    HapticFeedback.selectionClick();
    _controller.animateToPage(target,
        duration: const Duration(milliseconds: 260), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final page = _pages[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: GestureDetector(
          // Drag down to close, as with the player.
          onVerticalDragUpdate: (d) =>
              setState(() => _dragDown = (_dragDown + d.delta.dy).clamp(0, 400)),
          onVerticalDragEnd: (d) {
            if (_dragDown > 120 || (d.primaryVelocity ?? 0) > 700) {
              Navigator.of(context).maybePop();
            } else {
              setState(() => _dragDown = 0);
            }
          },
          child: AnimatedContainer(
            duration: Duration(milliseconds: _dragDown == 0 ? 200 : 0),
            transform: Matrix4.translationValues(0, _dragDown * 0.5, 0),
            child: Column(
              children: [
                _progress(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(PhosphorIconsRegular.x,
                            color: ZypColors.text),
                      ),
                      Expanded(
                        child: Text(page.name,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: ZypColors.text2)),
                      ),
                      if (page.shareable)
                        IconButton(
                          tooltip: 'Share this page',
                          onPressed: _sharing ? null : _share,
                          icon: const Icon(PhosphorIconsRegular.shareNetwork,
                              color: ZypColors.text),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView.builder(
                    controller: _controller,
                    itemCount: _pages.length,
                    onPageChanged: (i) => setState(() => _index = i),
                    itemBuilder: (context, i) {
                      final card = RepaintBoundary(
                        key: _keys.putIfAbsent(i, () => GlobalKey()),
                        child: _pages[i].build(),
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        // Tap the left third to go back, elsewhere to go on.
                        onTapUp: (d) {
                          final w = MediaQuery.of(context).size.width;
                          _go(d.globalPosition.dx < w / 3 ? -1 : 1);
                        },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                          child: Center(
                            child: FittedBox(
                              child: ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(ZypRadius.surface),
                                child: card,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _progress() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          for (var i = 0; i < _pages.length; i++)
            Expanded(
              child: Container(
                height: 3,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: i <= _index ? ZypColors.accent : ZypColors.raised2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Pieces ─────────────────────────────────────────────────────────────

  static String _thousands(int n) {
    final s = n.toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String _month(int m) => const [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ][m - 1];

  static TextStyle _headlineStyle(double size) => TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w800,
      height: 1.08,
      letterSpacing: -0.5,
      color: ZypColors.text);

  Widget _kicker(String text) => Text(text,
      style: const TextStyle(
          fontSize: 14, fontWeight: FontWeight.w600, color: ZypColors.accent));

  Widget _headline(String text, {double size = 32, int maxLines = 1}) => Text(
        text,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: _headlineStyle(size),
      );

  Widget _body(String text, {double size = 15}) => Text(text,
      style: TextStyle(fontSize: size, height: 1.35, color: ZypColors.text2));

  Widget _small(String text) => Text(text,
      style: const TextStyle(
          fontSize: 13, fontWeight: FontWeight.w600, color: ZypColors.text3));

  Widget _hint(String text) => Text(text,
      style: const TextStyle(fontSize: 12, color: ZypColors.text3));

  Widget _bigNumber(String text) => Text(text,
      style: const TextStyle(
          fontSize: 72,
          fontWeight: FontWeight.w800,
          height: 1.0,
          letterSpacing: -1.5,
          color: ZypColors.text,
          fontFeatures: [ui.FontFeature.tabularFigures()]));

  Widget _bullet(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: CustomPaint(
                  size: const Size(10, 12),
                  painter: ZypTrianglePainter(ZypColors.accent)),
            ),
            const SizedBox(width: 12),
            Expanded(
                child: Text(text,
                    style: const TextStyle(
                        fontSize: 15, height: 1.35, color: ZypColors.text))),
          ],
        ),
      );

  Widget _bar(String label, double share, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ZypColors.text)),
                ),
                Text(value,
                    style: const TextStyle(
                        fontSize: 13,
                        color: ZypColors.text2,
                        fontFeatures: [ui.FontFeature.tabularFigures()])),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: share.clamp(0.02, 1.0),
                minHeight: 6,
                color: ZypColors.accent,
                backgroundColor: ZypColors.raised,
              ),
            ),
          ],
        ),
      );

  Widget _meter(String label, double value) {
    final word = value < 0.45
        ? 'calm'
        : value < 0.6
            ? 'steady'
            : value < 0.75
                ? 'lively'
                : 'high';
    return _bar('$label: $word', value, '${(value * 100).round()} of 100');
  }

  Widget _songLine(String label, Map<String, dynamic> r) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _rank(
          null,
          (r['title'] as String?) ?? 'Unknown song',
          '$label · ${(r['author'] as String?) ?? (r['artist_name'] as String? ?? '')}'
              ' · ${((r['bpm'] as num?) ?? 0).round()} BPM',
          r['thumbnail_url'] as String?,
        ),
      );

  Widget _art(String? url, double size) => ClipRRect(
        borderRadius: BorderRadius.circular(ZypRadius.media),
        child: url == null
            ? Container(width: size, height: size, color: ZypColors.raised)
            : CachedNetworkImage(
                imageUrl: rewriteThumbnailSize(url, 400),
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) =>
                    Container(width: size, height: size, color: ZypColors.raised),
              ),
      );

  Widget _rank(int? rank, String title, String? subtitle, String? art) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          if (rank != null)
            SizedBox(
              width: 24,
              child: Text('$rank',
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: ZypColors.accent)),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: CustomPaint(
                  size: const Size(8, 10),
                  painter: ZypTrianglePainter(ZypColors.accent)),
            ),
          if (art != null) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(ZypRadius.chip),
              child: CachedNetworkImage(
                imageUrl: rewriteThumbnailSize(art, 120),
                width: 36,
                height: 36,
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) =>
                    Container(width: 36, height: 36, color: ZypColors.raised),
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

  Widget _chapter(Chapter c, {required bool last}) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 18,
              child: Column(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(top: 5),
                    decoration: const BoxDecoration(
                        color: ZypColors.accent, shape: BoxShape.circle),
                  ),
                  if (!last)
                    Expanded(
                        child: Container(width: 2, color: ZypColors.raised2)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _small(c.label),
                    Text(c.headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: ZypColors.text)),
                    Text('${c.plays} plays',
                        style: const TextStyle(
                            fontSize: 12, color: ZypColors.text2)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}

class _Page {
  final String name;
  final Widget Function() build;
  final bool shareable;
  _Page(this.name, this.build, {this.shareable = true});
}

/// A 360x640 story page in ZYP's flat style: the mark at the top, the play
/// triangle as backdrop, and the period at the foot.
class _Frame extends StatelessWidget {
  final String period;
  final List<Widget> children;
  final bool bigTriangle;
  const _Frame(
      {required this.period, required this.children, this.bigTriangle = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox.fromSize(
      size: RecapCard.size,
      child: Material(
        color: ZypColors.ground,
        child: Stack(
          children: [
            Positioned(
              right: bigTriangle ? -120 : -150,
              top: bigTriangle ? 150 : 260,
              child: CustomPaint(
                size: bigTriangle ? const Size(330, 380) : const Size(260, 300),
                painter: ZypTrianglePainter(ZypColors.panel),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SvgPicture.asset('assets/branding/zyp-music-mark.svg',
                      height: 18),
                  const SizedBox(height: 22),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: children,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(period,
                          style: const TextStyle(
                              fontSize: 12, color: ZypColors.text3)),
                      const Spacer(),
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
}

class _PlaylistOption extends StatefulWidget {
  final IconData icon;
  final String title;
  final String detail;
  final Future<void> Function() onSave;
  const _PlaylistOption(
      {required this.icon,
      required this.title,
      required this.detail,
      required this.onSave});

  @override
  State<_PlaylistOption> createState() => _PlaylistOptionState();
}

class _PlaylistOptionState extends State<_PlaylistOption> {
  bool _busy = false;
  bool _done = false;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: ZypColors.panel,
        borderRadius: BorderRadius.circular(ZypRadius.surface),
        child: InkWell(
          borderRadius: BorderRadius.circular(ZypRadius.surface),
          onTap: _busy || _done
              ? null
              : () async {
                  setState(() => _busy = true);
                  await widget.onSave();
                  if (mounted) {
                    setState(() {
                      _busy = false;
                      _done = true;
                    });
                  }
                },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(widget.icon, color: ZypColors.accent, size: 24),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title,
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: ZypColors.text)),
                      const SizedBox(height: 2),
                      Text(widget.detail,
                          style: const TextStyle(
                              fontSize: 12, color: ZypColors.text2)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(
                        _done
                            ? PhosphorIconsFill.checkCircle
                            : PhosphorIconsRegular.plusCircle,
                        color: _done ? ZypColors.ok : ZypColors.text,
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
