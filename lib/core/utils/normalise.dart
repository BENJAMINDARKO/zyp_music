import 'dart:math';

String normalise(String str) {
  // Strip punctuation
  var result = str.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]'), '');
  // Strip extra whitespace
  result = result.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Strip feat. suffix and everything after it
  result = result.replaceAll(RegExp(r'\b(feat|ft|featuring|with|vs|&)\b.*$'), '').trim();
  return result;
}

String cleanArtistName(String? name) {
  if (name == null) return '';
  var cleaned = name.trim();
  cleaned = cleaned.replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '');
  return cleaned.trim();
}

const _plainLetters = {
  'a': 'àáâãäåāăą', 'ae': 'æ', 'c': 'çćčĉċ', 'd': 'ďđð', 'e': 'èéêëēĕėęě',
  'g': 'ĝğġģ', 'h': 'ĥħ', 'i': 'ìíîïĩīĭįı', 'j': 'ĵ', 'k': 'ķ',
  'l': 'ĺļľŀł', 'n': 'ñńņňŋ', 'o': 'òóôõöøōŏőɔ', 'oe': 'œ', 'r': 'ŕŗř',
  's': 'śŝşšș\$', 'ss': 'ß', 't': 'ţťŧț', 'th': 'þ', 'u': 'ùúûüũūŭůűų',
  'w': 'ŵ', 'y': 'ýÿŷ', 'z': 'źżž',
};
final _plainByRune = {
  for (final e in _plainLetters.entries)
    for (final r in e.value.runes) r: e.key,
};

/// [s] in lower case with accented letters as plain ones.
String foldLetters(String s) {
  final out = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    out.write(_plainByRune[r] ?? String.fromCharCode(r));
  }
  return out.toString();
}

/// The key an artist is stored and looked up under. Accents, punctuation and
/// case don't matter ("Beyoncé" is "beyonce", "G‐Unit" is "gunit"), and names
/// in other alphabets keep their letters. A featured artist is dropped.
String artistKey(String? name) {
  return foldLetters(cleanArtistName(name))
      .replaceAll(RegExp(r'\s[(\[]?(?:feat|ft|featuring)\b.*$'), '')
      .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Who a YouTube channel belongs to: "KendrickLamarVEVO" gives "Kendrick
/// Lamar". Any other name comes back as it is.
String channelArtist(String? name) {
  final whole = cleanArtistName(name);
  final joined =
      RegExp(r'^(\S.*?\S)(?:VEVO|Vevo|vevo|(?<=\S)Official)$').firstMatch(whole);
  if (joined == null) {
    return whole.replaceFirst(
        RegExp(r'(?<=\S)\s+(?:official|vevo)$', caseSensitive: false), '');
  }
  final base = joined[1]!.trim();
  return base.contains(' ')
      ? base
      : base.replaceAll(
          RegExp(r'(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])'), ' ');
}

/// What YouTube puts where it doesn't say who the artist is.
bool isPlaceholderArtist(String? name) => const {
      'release', 'various artists', 'unknown artist', //
    }.contains(cleanArtistName(name).toLowerCase());

/// A band whose name continues after the "&" ("Florence & the Machine"),
/// rather than two artists on one song.
final _bandTail = RegExp(
    r'^(?:the|his|her|my|sons|son|co|company|friends|family|orchestra|band)\b',
    caseSensitive: false);
final _creditSplit = RegExp(
    r'\s*(?:,|&|\+|/|\s[xX×]\s|\s(?:feat\.?|ft\.?|featuring|with|vs\.?)\s)\s*',
    caseSensitive: false);

/// Everyone credited after the first artist, in the credit or in the title
/// ("Hustlers Dream (feat. Jay Bahd & Kwaku DMC)"), as written.
List<String> guestArtists(String? author, String? title) {
  final credit = cleanArtistName(author);
  final lead = leadArtist(credit);
  final inTitle = RegExp(
          r'\b(?:feat|ft|featuring)\b\.?\s+([^()\[\]|]+)',
          caseSensitive: false)
      .firstMatch(title ?? '')?[1];
  final split = RegExp(
      '${_creditSplit.pattern}|\\s+and\\s+', caseSensitive: false);
  return [
    ...credit.substring(min(lead.length, credit.length)).split(split),
    // What follows a dash is the song: "A ft. B - Song".
    ...?inTitle?.split(RegExp(r'\s[-–—]\s')).first.split(split),
  ].map((g) => g.trim()).where((g) => g.isNotEmpty).toList();
}

/// The first credited artist, as written ("Kweku Smoke feat. X" gives
/// "Kweku Smoke").
String leadArtist(String? author) {
  final name = cleanArtistName(author);
  for (final m in _creditSplit.allMatches(name)) {
    if (m.start == 0) continue;
    if (m[0]!.contains('&') && _bandTail.hasMatch(name.substring(m.end))) {
      continue;
    }
    return name.substring(0, m.start).trim();
  }
  return name;
}
