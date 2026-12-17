import 'listening_story.dart';
import 'story_script.dart';

/// The story as plain lists and maps, to hand to the engine that draws the
/// video, and back.
abstract final class StoryWire {
  static Map<String, Object?> pack(StoryScript s) => {
        'title': s.title,
        'beats': [for (final b in s.beats) _beat(b)],
        'ending': _beat(s.ending),
        'style': s.style.name,
        'tempo': s.tempo,
        'days': [
          for (final d in s.days)
            [
              d.label,
              d.plays,
              d.song == null ? null : _song(d.song!),
              d.genre,
              d.bpm,
              d.genres,
              d.artist,
              d.ahead,
            ],
        ],
        'artists': _counts(s.artists),
        'genres': _counts(s.genres),
        'persona': s.persona,
      };

  static StoryScript unpack(Map m) => StoryScript(
        m['title'] as String,
        [for (final b in m['beats'] as List) _toBeat(b as Map)],
        _toBeat(m['ending'] as Map),
        style: StoryStyle.parse(m['style']),
        tempo: (m['tempo'] as num?)?.toDouble(),
        days: [
          for (final d in (m['days'] as List?) ?? const [])
            StoryDay(
              (d as List)[0] as String,
              d[1] as int,
              song: d[2] == null ? null : _toSong(d[2]),
              genre: d[3] as String?,
              bpm: (d[4] as num?)?.toDouble(),
              genres: d.length > 5 ? _strings(d[5]) : const [],
              artist: d.length > 6 ? d[6] as String? : null,
              ahead: d.length > 7 && d[7] == true,
            ),
        ],
        artists: m['artists'] == null ? const [] : _toCounts(m['artists']),
        genres: m['genres'] == null ? const [] : _toCounts(m['genres']),
        persona: m['persona'] as String? ?? '',
      );

  static Map<String, Object?> _beat(StoryBeat b) => {
        'name': b.name,
        'lead': b.lead,
        'key': b.key,
        'tail': b.tail,
        'notes': b.notes,
        'figure': b.figure == null ? null : _figure(b.figure!),
      };

  static StoryBeat _toBeat(Map m) => StoryBeat(
        name: m['name'] as String,
        lead: m['lead'] as String,
        key: m['key'] as String,
        tail: m['tail'] as String,
        notes: _strings(m['notes']),
        figure: m['figure'] == null ? null : _toFigure(m['figure'] as List),
      );

  static List<Object?> _song(StorySong s) => [s.id, s.title, s.artist];
  static StorySong _toSong(Object? v) {
    final l = v as List;
    return StorySong(
        id: l[0] as String, title: l[1] as String, artist: l[2] as String);
  }

  static List<Object?> _counts(List<({String label, int plays})> v) =>
      [for (final c in v) [c.label, c.plays]];
  static List<({String label, int plays})> _toCounts(Object? v) => [
        for (final c in v as List)
          (label: (c as List)[0] as String, plays: c[1] as int),
      ];

  static List<String> _strings(Object? v) => (v as List).cast<String>().toList();

  static List<Object?> _figure(StoryFigure f) => switch (f) {
        PluckFigure() => ['pluck', _song(f.song)],
        PetalsFigure() => ['petals', f.petals, _song(f.song)],
        DayRingFigure() => ['ring', [...f.plays]],
        DaysFigure() => ['days', _counts(f.days)],
        RouteFigure() => ['route', [...f.places]],
        StemsFigure() => ['stems', _counts(f.stems)],
        LanesFigure() => ['lanes', f.top, f.bottom, f.topShare],
        LoopsFigure() => ['loops', f.loops],
        StrokesFigure() => ['strokes', f.finished],
        StepFigure() => ['step', f.thenLabel, f.nowLabel, f.then, f.now, f.unit],
        BarsFigure() => ['bars', _counts(f.bars)],
        HeartbeatFigure() => ['heart', f.beats],
        CalmToWildFigure() => ['calm', f.calmLabel, f.wildLabel, f.calm, f.wild],
        ArcFigure() => ['arc', [...f.stops]],
        SpiralFigure() => ['spiral', f.turns],
        LinksFigure() => ['links', f.links],
        MeanderFigure() => ['meander', f.ripples],
        RaysFigure() => ['rays', f.rays],
      };

  static StoryFigure _toFigure(List v) => switch (v[0]) {
        'pluck' => PluckFigure(_toSong(v[1])),
        'petals' => PetalsFigure(v[1] as int, _toSong(v[2])),
        'ring' => DayRingFigure((v[1] as List).cast<int>().toList()),
        'days' => DaysFigure(_toCounts(v[1])),
        'route' => RouteFigure(_strings(v[1])),
        'stems' => StemsFigure(_toCounts(v[1])),
        'lanes' => LanesFigure(v[1] as String, v[2] as String, v[3] as double),
        'loops' => LoopsFigure(v[1] as int),
        'strokes' => StrokesFigure(v[1] as double),
        'step' => StepFigure(v[1] as String, v[2] as String, v[3] as double,
            v[4] as double, unit: v[5] as String),
        'bars' => BarsFigure(_toCounts(v[1])),
        'heart' => HeartbeatFigure(v[1] as int),
        'calm' => CalmToWildFigure(v[1] as String, v[2] as String,
            v[3] as double, v[4] as double),
        'arc' => ArcFigure(_strings(v[1])),
        'spiral' => SpiralFigure(v[1] as int),
        'links' => LinksFigure(v[1] as int),
        'meander' => MeanderFigure(v[1] as int),
        'rays' => RaysFigure(v[1] as int),
        _ => throw FormatException('Unknown figure ${v[0]}'),
      };
}
