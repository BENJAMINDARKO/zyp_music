import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/services/artist_homes.dart';
import '../../core/services/genre_enrichment_service.dart';
import '../../core/services/genre_proximity_graph.dart';
import '../../core/services/listening_event_log.dart';
import '../../core/services/listening_story.dart';
import '../../core/services/listening_summary.dart';
import '../../core/services/recap_insights.dart' show PlayTidier;
import '../../core/services/stats_data.dart';
import '../../core/services/story_script.dart';
import '../../core/services/year_story.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../motion/thread_pulse.dart';
import '../screens/listening_story_screen.dart';
import '../screens/recap_story_screen.dart';
import 'listening_chapters.dart';
import 'takeout_import_sheet.dart';

/// Library > Stats: eight living views of how this person listens, each
/// moving to their own genres and tempo, and a story that plays them all
/// with the songs behind them.
class ListeningStatsView extends StatefulWidget {
  const ListeningStatsView({super.key});

  @override
  State<ListeningStatsView> createState() => _ListeningStatsViewState();
}

class _ListeningStatsViewState extends State<ListeningStatsView> {
  bool _loading = true;
  bool _reading = false;
  bool _stale = false;
  bool _visible = true;
  StatsData? _data;
  RecapPeriod _period = RecapPeriod.month;
  ListeningStory? _story;
  ArtistHomes? _homes;
  Timer? _nextHour;

  @override
  void initState() {
    super.initState();
    ListeningEventLog.instance.revision.addListener(_changed);
    _homes = Provider.of<ArtistHomes?>(context, listen: false);
    _homes?.found.addListener(_homesFound);
    _load();
  }

  @override
  void dispose() {
    _homes?.found.removeListener(_homesFound);
    _nextHour?.cancel();
    ListeningEventLog.instance.revision.removeListener(_changed);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = Visibility.of(context);
    if (_visible && _stale) _changed();
  }

  /// More artists have a country now.
  void _homesFound() {
    if (mounted && _data != null) setState(() => _story = _build());
  }

  /// Another song counted. Read again now, or on coming back to this tab.
  void _changed() {
    _stale = true;
    if (!_visible || _reading) return;
    _load();
  }

  Future<void> _load() async {
    _reading = true;
    _stale = false;
    try {
      final data = await StatsData.load();
      if (!mounted) return;
      _data = data;
      _story = _build();
      final tidy = PlayTidier(context.read<GenreEnrichmentService>().factsFor);
      final from =
          ListeningSummary.yearBefore(DateTime.now()).millisecondsSinceEpoch;
      if (_homes case final homes?) {
        unawaited(homes.learn(ArtistHomes.questionsFrom(tidy.rows([
          for (final r in data.plays)
            if ((r['timestamp'] as int) >= from) r,
        ]))));
      }
    } catch (e) {
      debugPrint('[ListeningStatsView] Failed to load history: $e');
    } finally {
      _reading = false;
      if (mounted) {
        _waitForHour();
        setState(() => _loading = false);
        if (_stale) _changed();
      }
    }
  }

  /// The clock shows the hour it is, so it moves on with it.
  void _waitForHour() {
    _nextHour?.cancel();
    final now = DateTime.now();
    final next = DateTime(now.year, now.month, now.day, now.hour + 1);
    _nextHour = Timer(next.difference(now) + const Duration(seconds: 1), _changed);
  }

  ListeningStory? _build() => _data?.story(
        _period,
        context.read<GenreEnrichmentService>(),
        context.read<GenreProximityGraph>(),
      );

  void _setPeriod(RecapPeriod p) {
    setState(() {
      _period = p;
      _story = _build();
    });
  }

  Track _track(StorySong s) => Track(
        id: s.id,
        title: s.title,
        author: s.artist,
        thumbnailUrl: s.thumbnailUrl,
        duration: s.durationSeconds > 0 ? Duration(seconds: s.durationSeconds) : null,
      );

  void _play(List<StorySong> songs) {
    if (songs.isEmpty) return;
    context.read<PlayerProvider>().playQueueWithNewSession(songs.map(_track).toList());
  }

  void _playArtist(String artist) {
    final s = _story;
    if (s != null) _play(s.songsBy(artist));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final s = _story;
    if (s == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(
          children: [
            const Text('No listening data yet',
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w600, color: ZypColors.text)),
            const SizedBox(height: 6),
            const Text(
              "A song counts once you've heard 80% of it.",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: ZypColors.text2),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => TakeoutImportFlow.start(context),
              icon: const Icon(PhosphorIconsRegular.downloadSimple, size: 18),
              label: const Text('Import listening history'),
            ),
          ],
        ),
      );
    }
    final empty = s.summary.isEmpty;
    final playlists = context.watch<PlaylistProvider>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _periodChips(),
        const SizedBox(height: 12),
        _hero(s),
        if (empty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('No songs finished in this period yet. '
                'The views below use the past year.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: ZypColors.text2)),
          ),
        if (s.topSongs.isNotEmpty)
          _card('Top of your list', PhosphorIconsRegular.listNumbers, _topList(s)),
        _card('Listening weather', skyIcon(s.weather.today.sky), WeatherView(s.weather)),
        if (s.clock.hours.any((h) => h.plays > 0))
          _card('Your 24 hours', PhosphorIconsRegular.clock,
              ClockView(s.clock, seed: s.seed, onPlay: _play)),
        if (s.garden.plants.isNotEmpty)
          _card('Your garden', PhosphorIconsRegular.plant,
              GardenView(s.garden, seed: s.seed, onArtist: _playArtist)),
        if (s.passport != null)
          _card('Sound passport', PhosphorIconsRegular.airplaneTilt,
              PassportView(s.passport!, seed: s.seed, lookingUp: _homes?.left)),
        if (s.dj != null)
          _card('You and the DJ', PhosphorIconsRegular.robot, DjView(s.dj!)),
        if (s.rituals.rituals.isNotEmpty || s.rituals.busiest != null)
          _card('Your rituals', PhosphorIconsRegular.repeat,
              RitualsView(s.rituals, onPlay: _play)),
        if (s.keepers != null)
          _card(
              'Keepers and passers',
              PhosphorIconsRegular.heartHalf,
              KeepersView(
                s.keepers!,
                onPlay: _play,
                isLiked: (song) => playlists.isFavorite(song.id),
                onLike: (song) => playlists.toggleFavorite(_track(song)),
              )),
        if (s.thenNow != null)
          _card('Then and now', PhosphorIconsRegular.arrowsLeftRight,
              ThenNowView(s.thenNow!, seed: s.seed)),
        if (_data!.events.isEmpty || s.dj == null)
          const Padding(
            padding: EdgeInsets.only(top: 16),
            child: Text(
              'Skips, DJ picks, lyrics and karaoke are recorded on this phone from '
              'now on, so more of this fills in as you listen.',
              style: TextStyle(fontSize: 13, color: ZypColors.text3),
            ),
          ),
        _importCard(),
      ],
    );
  }

  Widget _importCard() {
    final imported = _data?.imported ?? 0;
    return _card(
      'Your listening history',
      PhosphorIconsRegular.downloadSimple,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Save your ZYP Music listening to a file, to keep or to bring to '
            'another phone. Import that file, or a Google Takeout of your '
            'YouTube Music history, with the real dates. Files are read on '
            'this phone only.'
            '${imported == 0 ? '' : ' ${StoryScript.count(imported, 'play')} imported from YouTube Music so far.'}',
            style: const TextStyle(fontSize: 15, color: ZypColors.text2),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: () => TakeoutImportFlow.start(context),
                child: const Text('Import a file'),
              ),
              OutlinedButton(
                onPressed: () => TakeoutImportFlow.export(context),
                child: const Text('Export your history'),
              ),
              if (imported > 0)
                TextButton(
                  onPressed: () => TakeoutImportFlow.remove(context, imported),
                  child: const Text('Remove the import'),
                ),
            ],
          ),
        ],
      ),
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
            onSelected: (_) => _setPeriod(p),
          ),
      ],
    );
  }

  Widget _hero(ListeningStory s) {
    final sum = s.summary;
    // The year's blueprint is only made from about three months of songs.
    final reach = _period == RecapPeriod.year
        ? _data?.reach(sum.start.year)
        : null;
    final short = reach == null || reach.ready ? null : reach;
    final m = s.mood;
    Widget figure(String value, String label) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(value,
                  style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: ZypColors.text,
                      fontFeatures: [FontFeature.tabularFigures()])),
              Text(label, style: const TextStyle(fontSize: 13, color: ZypColors.text2)),
            ],
          ),
        );
    return ClipRRect(
      borderRadius: BorderRadius.circular(ZypRadius.surface),
      child: Container(
        decoration: BoxDecoration(
          color: ZypColors.panel,
          border: Border.all(color: ZypColors.line),
          borderRadius: BorderRadius.circular(ZypRadius.surface),
        ),
        child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(sum.periodLabel,
                    style: const TextStyle(fontSize: 13, color: ZypColors.text2)),
                const SizedBox(height: 6),
                Text(
                  m.genre == null
                      ? 'Your sound, in motion'
                      : 'Moving like ${m.genre}'
                          '${m.bpm != null ? ' at ${m.bpm!.round()} bpm' : ''}',
                  style: const TextStyle(
                      fontSize: 22,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      color: ZypColors.text),
                ),
                const SizedBox(height: 4),
                Text(s.insights.persona.title,
                    style: const TextStyle(fontSize: 15, color: ZypColors.text2)),
                const SizedBox(height: 8),
                ThreadPulse(beat: (m.bpm ?? 104) / 60),
                const SizedBox(height: 8),
                Row(children: [
                  figure('${sum.plays}', 'songs'),
                  figure('${sum.minutes}', sum.minutesEstimated ? 'minutes, about' : 'minutes'),
                  figure('${sum.artists}', 'artists'),
                ]),
                const SizedBox(height: 16),
                if (short != null)
                  Text(YearReach.notEnough(short),
                      style: const TextStyle(
                          fontSize: 14, height: 1.35, color: ZypColors.text2))
                else
                  Row(
                    children: [
                      FilledButton.icon(
                        onPressed: sum.isEmpty
                            ? null
                            : () => ListeningStoryScreen.open(context, story: s),
                        icon: const Icon(PhosphorIconsFill.play, size: 18),
                        label: Text(_period == RecapPeriod.year
                            ? 'Play your blueprint'
                            : 'Play your story'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: sum.isEmpty
                            ? null
                            : () => RecapStoryScreen.open(context,
                                rows: _data!.plays, period: _period),
                        child: const Text('Share card'),
                      ),
                    ],
                  ),
              ],
            ),
          ),
      ),
    );
  }

  Widget _card(String title, IconData icon, Widget child) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: ZypColors.panel,
            borderRadius: BorderRadius.circular(ZypRadius.surface),
            border: Border.all(color: ZypColors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: ZypColors.text2),
                  const SizedBox(width: 8),
                  Text(title,
                      style: const TextStyle(
                          fontSize: 17, fontWeight: FontWeight.w600, color: ZypColors.text)),
                ],
              ),
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      );

  Widget _topList(ListeningStory s) {
    return Column(
      children: [
        for (var i = 0; i < s.topSongs.length; i++)
          SongLine(
            s.topSongs[i],
            note: '#${i + 1} · ${s.topSongs[i].artist} · '
                '${StoryScript.count(s.topSongs[i].plays, 'play')}',
            onPlay: () => _play(s.topSongs.sublist(i)),
          ),
      ],
    );
  }
}
