import '../../domain/entities/video.dart';
import 'normalise.dart';
import 'word_lyrics.dart';

final _lrcTime = RegExp(r'\[\d{2}:\d{2}\.\d{2,3}\]');

/// Whether [lyrics] carry real timings. One tag at the start, or the same
/// time on every line, is plain text with a tag on it.
bool isSyncedLyrics(String? lyrics) =>
    lyrics != null &&
    _lrcTime.allMatches(lyrics).map((m) => m[0]).toSet().length > 1;

/// [lyrics] as they should be shown: plain ones without a stray time tag.
String withoutStrayTag(String lyrics) =>
    isSyncedLyrics(lyrics) ? lyrics : lyrics.replaceAll(_lrcTime, '').trim();

/// A lyrics listing found by a search.
typedef LyricsListing = ({
  String title,
  String artist,
  Duration? length,
  String? synced,
  String? plain,

  /// LrcLib's file with word times.
  String? words,
});

/// A title and artist to look a song up by.
typedef LyricsName = ({String title, String artist});

final _brackets = RegExp(r'\(([^)]*)\)|\[([^\]]*)\]|\{([^}]*)\}');
final _feat = RegExp(r'\b(?:feat|ft|featuring)\b\.?\s+(.*)$', caseSensitive: false);
final _dash = RegExp(r'\s[-–—|]\s');

/// Words that make another recording, with its own words or timing.
final _version = RegExp(
  r'\b(remix|live|acoustic|unplugged|sped up|slowed|reverb|nightcore|instrumental|'
  r'karaoke|cover|demo|acapella|a cappella|reprise|freestyle|'
  r'(?:part|pt|vol) ?(?:\d+|[ivx]+))\b',
);

String _words(String s) => foldLetters(s)
    .replaceAll('&', ' and ')
    .replaceAll(RegExp("['’‘`.]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ')
    .trim();

/// [title] split into the song's name, the version it is, and its guests.
({String name, String key, Set<String> version, String guests}) _split(String title) {
  final tags = <String>[];
  final guests = <String>[];
  var name = title.replaceAllMapped(_brackets, (m) {
    tags.add(m[1] ?? m[2] ?? m[3] ?? '');
    return ' ';
  });
  // "Song - Live at Wembley", "Song - 2011 Remaster"
  final dash = _dash.allMatches(name).lastOrNull;
  if (dash != null) {
    final tail = name.substring(dash.end);
    if (_version.hasMatch(_words(tail)) ||
        RegExp(r'\b(remaster(ed)?|version|edit|mix|explicit)\b', caseSensitive: false)
            .hasMatch(tail)) {
      tags.add(tail);
      name = name.substring(0, dash.start);
    }
  }
  final feat = _feat.firstMatch(name);
  if (feat != null && feat.start > 0) {
    guests.add(feat[1]!);
    name = name.substring(0, feat.start);
  }
  // "Song Remix" is "Song (Remix)".
  final remix = RegExp(r'\s+remix\s*$', caseSensitive: false).firstMatch(name);
  if (remix != null && remix.start > 0) {
    tags.add('remix');
    name = name.substring(0, remix.start);
  }
  for (final t in tags) {
    final g = _feat.firstMatch(t);
    if (g != null) guests.add(g[1]!);
  }
  name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (_words(name).isEmpty) name = title.trim();
  return (
    name: name,
    key: _words(name).replaceAll(' ', ''),
    version: {
      for (final t in tags)
        for (final m in _version.allMatches(_words(t.replaceAll(_feat, ''))))
          m[0]!.replaceAll(' ', '').replaceFirst('part', 'pt'),
    },
    guests: guests.join(' '),
  );
}

/// The names to look [track] up by, best first. A video titled
/// "Artist - Song" is also looked up as that.
List<LyricsName> lyricsNames(Track track) {
  final artist = leadArtist(track.author);
  final name = _split(track.title).name;
  final dash = _dash.firstMatch(name);
  if (dash == null) return [(title: name, artist: artist)];
  final left = name.substring(0, dash.start).trim();
  final right = name.substring(dash.end).trim();
  final split = (title: right, artist: leadArtist(left));
  return _sameArtist(left, artist) || artist.isEmpty
      ? [split]
      : [(title: name, artist: artist), split];
}

bool _sameArtist(String a, String b) {
  final x = _words(a), y = _words(b);
  if (x.isEmpty || y.isEmpty) return false;
  return ' $x '.contains(' $y ') ||
      ' $y '.contains(' $x ') ||
      x.replaceAll(' ', '') == y.replaceAll(' ', '');
}

/// Timings further out than this belong to another cut of the song.
const _syncedSlack = Duration(seconds: 3);

/// The words still fit a cut this much longer or shorter.
const _plainSlack = Duration(seconds: 15);

/// The lyrics among [found] that are [track]'s: the same song, artist and
/// version. Synced ones must also be the same length, and the closest wins.
({String? synced, String? words, String? plain}) lyricsFor(Track track, List<LyricsListing> found) {
  final own = _split(track.title);
  final names = [
    for (final n in lyricsNames(track))
      (key: _split(n.title).key, artist: n.artist),
  ];
  final credits = '${track.author ?? ''} ${own.guests}';
  final same = found.where((l) {
    final got = _split(l.title);
    if (got.version.length != own.version.length ||
        !got.version.containsAll(own.version)) {
      return false;
    }
    final by = '${l.artist} ${got.guests}';
    return names.any((n) =>
        n.key.isNotEmpty &&
        n.key == got.key &&
        (_sameArtist(by, n.artist) || _sameArtist(credits, leadArtist(l.artist))));
  }).toList();

  final length = track.duration;
  final known = length != null && length > Duration.zero;
  Duration off(LyricsListing l) => known && l.length != null
      ? (l.length! - length).abs()
      : Duration.zero;
  if (known) {
    same.sort((a, b) => off(a).compareTo(off(b)));
  } else {
    // No length to go by: the one most listings agree on.
    int votes(LyricsListing l) => same
        .where((o) =>
            l.length != null &&
            o.length != null &&
            (o.length! - l.length!).abs() <= _syncedSlack)
        .length;
    same.sort((a, b) => votes(b).compareTo(votes(a)));
  }

  String? synced, words, plain;
  for (final l in same) {
    if (synced == null && isSyncedLyrics(l.synced) && off(l) <= _syncedSlack) {
      synced = l.synced;
    }
    if (words == null &&
        l.words != null &&
        isSyncedLyrics(l.synced) &&
        off(l) <= _syncedSlack) {
      words = withWordTimes(l.synced!, l.words!);
    }
    if (plain == null && (l.plain?.trim().isNotEmpty ?? false) && off(l) <= _plainSlack) {
      plain = l.plain;
    }
  }
  return (synced: synced, words: words, plain: plain);
}
