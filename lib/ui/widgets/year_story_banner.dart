import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/services/genre_enrichment_service.dart';
import '../../core/services/genre_proximity_graph.dart';
import '../../core/services/listening_event_log.dart';
import '../../core/services/listening_story.dart';
import '../../core/services/stats_data.dart';
import '../../core/services/story_export.dart';
import '../../core/services/story_script.dart';
import '../../core/services/year_story.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_logger.dart';
import '../motion/thread_film.dart';
import '../motion/thread_pulse.dart';
import '../screens/listening_story_screen.dart';
import 'takeout_import_sheet.dart';

/// Drops in at the top of Home once a year with the year's story, to play or
/// to send. Takes no room, and reads nothing, until its day comes.
class YearStoryBanner extends StatefulWidget {
  /// Overridden in tests.
  final DateTime Function() now;
  final Future<YearBlueprint> Function(BuildContext context, DateTime now)
      load;

  const YearStoryBanner({super.key, this.now = DateTime.now, this.load = _read});

  static Future<YearBlueprint> _read(BuildContext context, DateTime now) async {
    final enrichment = context.read<GenreEnrichmentService>();
    final graph = context.read<GenreProximityGraph>();
    final data = await StatsData.load();
    return data.blueprint(enrichment, graph, now);
  }

  @override
  State<YearStoryBanner> createState() => _YearStoryBannerState();
}

class _YearStoryBannerState extends State<YearStoryBanner> {
  static const _ink = Color(0xFFFFF6E3);
  static const _ground = Color(0xFF12357A);

  late final AppLifecycleListener _lifecycle;
  ListeningStory? _story;

  /// Too little of the year on record for a blueprint yet.
  YearReach? _short;
  bool _checking = false;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    // An import can be what makes the year long enough.
    ListeningEventLog.instance.revision.addListener(_recheck);
    // Home's own lists come first.
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    ListeningEventLog.instance.revision.removeListener(_recheck);
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking || !mounted) return;
    _checking = true;
    try {
      final now = widget.now();
      if (!await YearStory.isDue(now)) {
        if (mounted && (_story != null || _short != null)) {
          setState(() => _story = _short = null);
        }
        return;
      }
      if (_story != null || !mounted) return;
      final got = await widget.load(context, now);
      if (!mounted) return;
      final story = got.story;
      if (story != null && !story.summary.isEmpty) {
        setState(() {
          _story = story;
          _short = null;
        });
      } else if (!got.reach.ready) {
        setState(() => _short = got.reach);
      }
    } catch (e) {
      AppLogger.log('year story failed: $e', name: 'YearStoryBanner');
    } finally {
      _checking = false;
    }
  }

  void _recheck() {
    if (_short != null) _check();
  }

  void _close() {
    unawaited(YearStory.close(widget.now().year));
    setState(() => _story = _short = null);
  }

  Future<void> _share(ListeningStory story) async {
    setState(() => _sending = true);
    try {
      final script = StoryScript.of(story);
      final paths = await StoryExport(script, const {}, story.seed)
          .pictures([script.beats.length]);
      await SharePlus.instance.share(ShareParams(
        files: [for (final p in paths) XFile(p, mimeType: 'image/png')],
        text: 'My ${script.title} on ZYP Music',
      ));
    } catch (e) {
      AppLogger.log('year share failed: $e', name: 'YearStoryBanner');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Couldn't make that. Try again.")));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final story = _story;
    final still = MediaQuery.of(context).disableAnimations;
    return AnimatedSwitcher(
      duration: still ? Duration.zero : const Duration(milliseconds: 520),
      reverseDuration: still ? Duration.zero : const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, anim) => SizeTransition(
        sizeFactor: anim,
        alignment: Alignment.bottomCenter,
        child: FadeTransition(opacity: anim, child: child),
      ),
      child: story != null
          ? _card(story)
          : _short != null
              ? _notYet(_short!)
              : const SizedBox(width: double.infinity),
    );
  }

  /// The year so far is too short to read a blueprint from.
  Widget _notYet(YearReach r) {
    return Padding(
      key: const ValueKey('not yet'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Material(
        color: _ground,
        borderRadius: BorderRadius.circular(ZypRadius.surface),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('Your ${r.year} blueprint',
                        style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: _ink)),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _close,
                    icon: const Icon(PhosphorIconsRegular.x,
                        size: 20, color: _ink),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  YearReach.notEnough(r),
                  style: const TextStyle(fontSize: 14, height: 1.35, color: _ink),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                    backgroundColor: storyThread,
                    foregroundColor: ZypColors.ground),
                onPressed: () => TakeoutImportFlow.start(context),
                icon: const Icon(PhosphorIconsRegular.downloadSimple, size: 16),
                label: const Text('Import YouTube Music history'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _card(ListeningStory story) {
    final sum = story.summary;
    final top = story.topSongs.firstOrNull;
    final beat = (story.mood.bpm ?? 104).clamp(60, 180) / 60;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Material(
        color: _ground,
        borderRadius: BorderRadius.circular(ZypRadius.surface),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => ListeningStoryScreen.open(context, story: story),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 4, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text('Your ${widget.now().year} blueprint is ready',
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: _ink)),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _close,
                      icon: const Icon(PhosphorIconsRegular.x,
                          size: 20, color: _ink),
                    ),
                  ],
                ),
                Text(StoryScript.count(sum.plays, 'song'),
                    style: const TextStyle(
                        fontSize: 34,
                        height: 1.1,
                        fontWeight: FontWeight.w900,
                        color: _ink)),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: SizedBox(
                    height: 28,
                    width: double.infinity,
                    child: ExcludeSemantics(child: ThreadPulse(beat: beat)),
                  ),
                ),
                Text(
                  '${StoryScript.count(sum.artists, 'artist')}, all on one thread.'
                  '${top == null ? '' : ' It kept coming back to ${StoryScript.shortTitle(top.title)}.'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: _ink),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: storyThread,
                          foregroundColor: ZypColors.ground),
                      onPressed: () =>
                          ListeningStoryScreen.open(context, story: story),
                      icon: const Icon(PhosphorIconsFill.play, size: 16),
                      label: const Text('Play your blueprint'),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: _ink),
                      onPressed: _sending ? null : () => _share(story),
                      icon: const Icon(PhosphorIconsRegular.shareNetwork,
                          size: 18),
                      label: Text(_sending ? 'Getting ready' : 'Share'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
