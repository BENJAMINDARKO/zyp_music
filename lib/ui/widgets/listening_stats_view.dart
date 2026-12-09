import 'dart:ui' show FontFeature;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../core/services/listening_summary.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../data/datasources/local/playlist_database.dart';
import '../screens/recap_story_screen.dart';

/// Library > Stats: a week, month or year of listening, the Prism score with
/// the numbers behind it, and a shareable recap.
class ListeningStatsView extends StatefulWidget {
  const ListeningStatsView({super.key});

  @override
  State<ListeningStatsView> createState() => _ListeningStatsViewState();
}

class _ListeningStatsViewState extends State<ListeningStatsView> {
  bool _loading = true;
  List<Map<String, dynamic>> _rows = const [];
  RecapPeriod _period = RecapPeriod.month;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final db = await PlaylistDatabase().database;
      final rows = await db.rawQuery('''
        SELECT h.track_id, h.artist_name, h.primary_genre, h.timestamp, h.bpm, h.energy_level,
               h.title, h.author, h.thumbnail_url, dt.durationSeconds
        FROM dj_listening_history h
        LEFT JOIN downloaded_tracks dt ON dt.id = h.track_id
      ''');
      if (mounted) setState(() => _rows = rows);
    } catch (e) {
      debugPrint('[ListeningStatsView] Failed to load history: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Column(
          children: [
            Text('No listening data yet',
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: ZypColors.text)),
            SizedBox(height: 6),
            Text(
              "A song counts once you've heard 80% of it.",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: ZypColors.text2),
            ),
          ],
        ),
      );
    }

    final s = ListeningSummary.compute(_rows, _period);
    // Library already scrolls and pads its tabs, so this is a plain column.
    return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _periodChips(),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(s.periodLabel,
                    style: const TextStyle(
                        fontSize: 15, color: ZypColors.text2)),
              ),
              FilledButton.tonalIcon(
                onPressed: () => RecapStoryScreen.open(context,
                    rows: _rows, period: _period),
                icon: const Icon(PhosphorIconsRegular.play, size: 18),
                label: Text('Your ${_period.label.toLowerCase()} in sound'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (s.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Text('No songs played in this period yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: ZypColors.text2)),
            )
          else ...[
            _scorePanel(s),
            const SizedBox(height: 12),
            _figures(s),
            _section('Top artists'),
            for (var i = 0; i < s.topArtists.length; i++)
              _rankRow(i + 1, s.topArtists[i], round: true),
            _section('Top songs'),
            for (var i = 0; i < s.topSongs.length; i++)
              _rankRow(i + 1, s.topSongs[i]),
            _section('When you listen'),
            _weekdayBars(s),
            if (s.topGenres.isNotEmpty) ...[
              _section('Genres'),
              for (final g in s.topGenres) _shareRow(g, s.plays),
            ],
          ],
        ],
    );
  }

  Widget _periodChips() {
    return Wrap(
      spacing: 8,
      children: [
        for (final p in RecapPeriod.values)
          ChoiceChip(
            showCheckmark: false,
            label: Text(p.label),
            selected: _period == p,
            onSelected: (_) => setState(() => _period = p),
          ),
      ],
    );
  }

  Widget _panel({required Widget child}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: ZypColors.panel,
          borderRadius: BorderRadius.circular(ZypRadius.surface),
          border: Border.all(color: ZypColors.line),
        ),
        child: child,
      );

  Widget _scorePanel(ListeningSummary s) {
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${s.prismScore}',
                  style: const TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w800,
                      height: 1,
                      color: ZypColors.accent,
                      fontFeatures: [FontFeature.tabularFigures()])),
              const SizedBox(width: 10),
              const Padding(
                padding: EdgeInsets.only(bottom: 4),
                child: Text('Prism score, out of 100',
                    style: TextStyle(fontSize: 13, color: ZypColors.text2)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (final p in s.scoreParts)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(p.name,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: ZypColors.text)),
                      ),
                      Text(
                          '${(p.value * p.weight * 100).round()} of ${(p.weight * 100).round()}',
                          style: const TextStyle(
                              fontSize: 13,
                              color: ZypColors.text2,
                              fontFeatures: [FontFeature.tabularFigures()])),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      value: p.value,
                      minHeight: 4,
                      backgroundColor: ZypColors.raised2,
                      color: ZypColors.accent,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(p.explanation,
                      style:
                          const TextStyle(fontSize: 13, color: ZypColors.text3)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _figures(ListeningSummary s) {
    Widget cell(String value, String label) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value,
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: ZypColors.text,
                      fontFeatures: [FontFeature.tabularFigures()])),
              Text(label,
                  style: const TextStyle(fontSize: 13, color: ZypColors.text2)),
            ],
          ),
        );
    return _panel(
      child: Column(
        children: [
          Row(children: [
            cell('${s.minutes}',
                s.minutesEstimated ? 'minutes, about' : 'minutes'),
            cell('${s.plays}', 'songs played'),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            cell('${s.artists}', 'artists'),
            cell('${s.newArtists}', 'new artists'),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            cell('${s.activeDays}', 'days listened'),
            cell('${s.longestStreak}',
                s.longestStreak == 1 ? 'day in a row' : 'days in a row'),
          ]),
        ],
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 8),
        child: Text(title,
            style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: ZypColors.text)),
      );

  Widget _rankRow(int rank, RankedItem item, {bool round = false}) {
    final art = item.thumbnailUrl;
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Text('$rank',
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ZypColors.accent)),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(round ? 20 : ZypRadius.chip),
            child: art == null
                ? Container(
                    width: 40,
                    height: 40,
                    color: ZypColors.raised,
                    child: const Icon(PhosphorIconsRegular.musicNote,
                        size: 18, color: ZypColors.text3))
                : CachedNetworkImage(
                    imageUrl: rewriteThumbnailSize(art, 120),
                    width: 40,
                    height: 40,
                    fit: BoxFit.cover,
                    errorWidget: (_, __, ___) => Container(
                        width: 40, height: 40, color: ZypColors.raised),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, color: ZypColors.text)),
                if (item.subtitle != null && item.subtitle!.isNotEmpty)
                  Text(item.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, color: ZypColors.text2)),
              ],
            ),
          ),
          Text('${item.plays} ${item.plays == 1 ? 'play' : 'plays'}',
              style: const TextStyle(fontSize: 13, color: ZypColors.text2)),
        ],
      ),
    );
  }

  Widget _weekdayBars(ListeningSummary s) {
    final most = s.playsByWeekday.reduce((a, b) => a > b ? a : b);
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final note = [
      if (s.busiestWeekday != null) 'Most on ${s.busiestWeekday}s',
      if (s.peakHourLabel != null) 'usually around ${s.peakHourLabel}',
    ].join(', ');
    return _panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (note.isNotEmpty)
            Text('$note.',
                style: const TextStyle(fontSize: 15, color: ZypColors.text2)),
          const SizedBox(height: 12),
          SizedBox(
            height: 96,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Semantics(
                      label:
                          '${ListeningSummary.weekdayNames[i]}: ${s.playsByWeekday[i]} songs',
                      excludeSemantics: true,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: most == 0
                                ? 2
                                : 2 + 70 * s.playsByWeekday[i] / most,
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            decoration: BoxDecoration(
                              color: s.playsByWeekday[i] == most && most > 0
                                  ? ZypColors.accent
                                  : ZypColors.raised2,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(letters[i],
                              style: const TextStyle(
                                  fontSize: 12, color: ZypColors.text3)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _shareRow(RankedItem g, int total) {
    final share = total == 0 ? 0.0 : g.plays / total;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(g.title,
                    style: const TextStyle(fontSize: 15, color: ZypColors.text)),
              ),
              Text('${(share * 100).round()}%',
                  style: const TextStyle(fontSize: 13, color: ZypColors.text2)),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: share,
              minHeight: 4,
              backgroundColor: ZypColors.raised2,
              color: ZypColors.accent,
            ),
          ),
        ],
      ),
    );
  }
}
