/// A word of a line and when it is sung.
class LyricWord {
  final Duration start;
  final Duration end;

  /// The word with the space after it, if any.
  final String text;

  const LyricWord(this.start, this.end, this.text);
}

class LyricLine {
  final Duration time;
  final String words;

  /// The words with their times. Empty for plain lyrics.
  final List<LyricWord> timed;

  /// Who sings it ("v1", "v2"), or null when the lyrics don't say.
  final String? singer;

  /// Sung behind the lead.
  final bool background;

  LyricLine({
    required this.time,
    required this.words,
    this.timed = const [],
    this.singer,
    this.background = false,
  });

  /// When the last word ends.
  Duration get end => timed.isEmpty ? time : timed.last.end;

  @override
  String toString() => 'LyricLine(time: $time, words: $words)';
}
