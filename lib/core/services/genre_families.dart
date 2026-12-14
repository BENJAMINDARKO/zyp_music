import 'dart:math';

/// A genre as a listener would name it. The artist list is far more exact
/// ("Boom Bap", "Nigerian Afrobeats"), which would make near-identical tabs,
/// so each family gathers the exact genres that belong together.
class GenreFamily {
  final String id;
  final String label;

  /// The artist list's genres that count as this one.
  final List<String> genres;

  /// Well-known artists, for a listener who has played nobody from it yet.
  final List<String> artists;

  const GenreFamily(this.id, this.label, this.genres, this.artists);
}

const genreFamilies = <GenreFamily>[
  GenreFamily('afrobeats', 'Afrobeats', [
    'Afrobeats', 'Nigerian Afrobeats', 'Ghana Afrobeats', 'Afro-Fusion',
    'Afroswing', 'Azonto',
  ], ['Burna Boy', 'Wizkid', 'Asake', 'Rema', 'Ayra Starr', 'Black Sherif', 'Davido', 'Tems', 'KiDi', 'Omah Lay']),
  GenreFamily('highlife', 'Highlife', [
    'Highlife', 'Hiplife', 'Burger Highlife', 'Guitar Band Highlife',
    'Dance Band Highlife', 'Palmwine Highlife', 'Modern Highlife',
    'Early Highlife',
  ], ['Kojo Antwi', 'Daddy Lumba', 'Kuami Eugene', 'Bisa Kdei', 'Flavour', 'Amakye Dede', 'Akwaboah', 'Ofori Amponsah']),
  GenreFamily('amapiano', 'Amapiano', [
    'Amapiano', 'Bacardi', 'Sgija', 'Gqom', 'Kwaito',
  ], ['Kabza De Small', 'DJ Maphorisa', 'Uncle Waffles', 'Tyler ICU', 'Focalistic', 'Young Stunna', 'Kelvin Momo', 'Nkosazana Daughter']),
  GenreFamily('hip-hop', 'Hip-Hop', [
    'Hip-Hop', 'Trap', 'Boom Bap', 'Gangsta Rap', 'Cloud Rap',
    'Conscious Hip-Hop', 'Underground Hip-Hop',
  ], ['Drake', 'Kendrick Lamar', 'Travis Scott', 'J. Cole', 'Future', '21 Savage', 'Nicki Minaj', 'Sarkodie']),
  GenreFamily('drill', 'Drill', [
    'Drill', 'Asakaa',
  ], ['Central Cee', 'Pop Smoke', 'Yaw Tog', 'Headie One', 'Ice Spice', 'Digga D', 'Fivio Foreign', 'Dave']),
  GenreFamily('rnb', 'R&B', [
    'R&B', 'Neo-Soul',
  ], ['SZA', 'Usher', 'Chris Brown', 'Summer Walker', 'Brent Faiyaz', 'Beyoncé', 'Giveon', 'H.E.R.']),
  GenreFamily('pop', 'Pop', [
    'Pop', 'Dance Pop', 'Pop Rock', 'Teen Pop', 'Electropop', 'Synthpop',
    'Bubblegum Pop',
  ], ['Taylor Swift', 'Billie Eilish', 'The Weeknd', 'Ariana Grande', 'Dua Lipa', 'Bruno Mars', 'Ed Sheeran', 'Sabrina Carpenter']),
  GenreFamily('gospel', 'Gospel', [
    'Gospel', 'Contemporary Gospel', 'Traditional Gospel', 'CCM',
    'Praise Gospel Ghana', 'Contemporary Worship',
    'Pentecostal Worship Ghana', 'Gospel Highlife', 'Christian R&B',
    'Christian Rock', 'Christian Hip-Hop',
  ], ['Joe Mettle', 'Nathaniel Bassey', 'Sinach', 'Diana Hamilton', 'Kirk Franklin', 'Maverick City Music', 'Mercy Chinwo', 'Hillsong Worship']),
  GenreFamily('dancehall', 'Dancehall', [
    'Dancehall', 'Soca',
  ], ['Vybz Kartel', 'Popcaan', 'Stonebwoy', 'Shatta Wale', 'Shenseea', 'Sean Paul', 'Spice', 'Konshens']),
  GenreFamily('reggae', 'Reggae', [
    'Reggae', 'Roots Reggae', 'Dub', 'Ska',
  ], ['Bob Marley & The Wailers', 'Chronixx', 'Lucky Dube', 'Protoje', 'Koffee', 'Damian Marley', 'Burning Spear', 'Beres Hammond']),
  GenreFamily('soul', 'Soul and funk', [
    'Soul', 'Motown', 'Funk', 'Disco',
  ], ['Marvin Gaye', 'Stevie Wonder', 'Aretha Franklin', 'Al Green', 'Leon Bridges', 'James Brown', 'Earth, Wind & Fire', 'Olivia Dean']),
  GenreFamily('house', 'House and dance', [
    'House', 'Deep House', 'Progressive House', 'EDM', 'Techno', 'Trance',
    'Electronic', 'UK Garage', 'Drum & Bass', 'Dubstep', 'Future Bass',
  ], ['Calvin Harris', 'David Guetta', 'Black Coffee', 'Fred again..', 'Disclosure', 'Avicii', 'Martin Garrix', 'Peggy Gou']),
  GenreFamily('rock', 'Rock', [
    'Rock', 'Classic Rock', 'Hard Rock', 'Alternative Rock', 'Blues Rock',
    'Punk', 'Pop Punk', 'Progressive Rock', 'Psychedelic Rock', 'Post-Punk',
    'New Wave', 'Garage Rock', 'Folk Rock', 'Britpop', 'Emo',
  ], ['Queen', 'Linkin Park', 'Nirvana', 'Foo Fighters', 'AC/DC', 'Red Hot Chili Peppers', 'Coldplay', 'Green Day']),
  GenreFamily('indie', 'Indie', [
    'Indie Rock', 'Indie Pop', 'Indie Folk', 'Dream Pop', 'Shoegaze',
    'Singer-Songwriter', 'Folk',
  ], ['Arctic Monkeys', 'Tame Impala', 'Phoebe Bridgers', 'The Strokes', 'Clairo', 'Bon Iver', 'Mac DeMarco', 'The 1975']),
  GenreFamily('metal', 'Metal', [
    'Heavy Metal', 'Nu Metal', 'Thrash Metal', 'Death Metal', 'Black Metal',
    'Power Metal', 'Doom Metal', 'Metalcore', 'Christian Metal',
  ], ['Metallica', 'Iron Maiden', 'Slipknot', 'Black Sabbath', 'Megadeth', 'System Of A Down', 'Bring Me The Horizon', 'Judas Priest']),
  GenreFamily('country', 'Country', [
    'Country', 'Americana', 'Bluegrass',
  ], ['Morgan Wallen', 'Luke Combs', 'Chris Stapleton', 'Zach Bryan', 'Kacey Musgraves', 'Dolly Parton', 'Lainey Wilson', 'Johnny Cash']),
  GenreFamily('latin', 'Latin', [
    'Latin Pop', 'Reggaeton', 'Salsa', 'Bachata', 'Cumbia', 'Bolero',
    'Mariachi', 'Latin Jazz',
  ], ['Bad Bunny', 'KAROL G', 'Shakira', 'J Balvin', 'Rauw Alejandro', 'Peso Pluma', 'Feid', 'Romeo Santos']),
  GenreFamily('brazil', 'Brazilian', [
    'Bossa Nova',
  ], ['Anitta', 'Marília Mendonça', 'Jorge Ben Jor', 'Caetano Veloso', 'Seu Jorge', 'Antônio Carlos Jobim', 'Gilberto Gil', 'Ludmilla']),
  GenreFamily('bongo', 'Bongo Flava', [
    'Bongo Flava', 'Singeli', 'Taarab', 'Benga',
  ], ['Diamond Platnumz', 'Zuchu', 'Harmonize', 'Rayvanny', 'Mbosso', 'Marioo', 'Nandy', 'Sauti Sol']),
  GenreFamily('rumba', 'Rumba and soukous', [
    'Congolese Rumba', 'Soukous', 'Ndombolo', 'Coupé-Décalé', 'Makossa',
  ], ['Fally Ipupa', 'Koffi Olomide', 'Ferre Gola', 'Papa Wemba', 'Innoss\'B', 'Awilo Longomba', 'DJ Arafat', 'Magic System']),
  GenreFamily('k-pop', 'K-Pop', [
    'K-Pop',
  ], ['BTS', 'BLACKPINK', 'NewJeans', 'Stray Kids', 'TWICE', 'LE SSERAFIM', 'SEVENTEEN', 'aespa']),
  GenreFamily('j-pop', 'J-Pop and anime', [
    'J-Pop', 'J-Rock', 'Anime OST',
  ], ['YOASOBI', 'Kenshi Yonezu', 'Ado', 'Official HIGE DANdism', 'LiSA', 'RADWIMPS', 'King Gnu', 'Fujii Kaze']),
  GenreFamily('jazz', 'Jazz and blues', [
    'Jazz', 'Jazz Fusion', 'Bebop', 'Cool Jazz', 'Smooth Jazz', 'Free Jazz',
    'Blues', 'Electric Blues', 'Delta Blues', 'Ethio-Jazz',
  ], ['Miles Davis', 'Norah Jones', 'Louis Armstrong', 'John Coltrane', 'B.B. King', 'Ella Fitzgerald', 'Robert Glasper', 'Nina Simone']),
  GenreFamily('classical', 'Classical', [
    'Classical', 'Baroque', 'Romantic Era Classical', 'Modern Classical',
    'Minimalism', 'Film Score', 'Soundtrack',
  ], ['Ludovico Einaudi', 'Hans Zimmer', 'Yiruma', 'Max Richter', 'Frédéric Chopin', 'Johann Sebastian Bach', 'Yo-Yo Ma', 'Lang Lang']),
  GenreFamily('chill', 'Lo-fi and ambient', [
    'Ambient', 'Chillout', 'Lo-Fi', 'Downtempo', 'Instrumental',
  ], ['Khruangbin', 'Bonobo', 'Nujabes', 'Tycho', 'Brian Eno', 'Aphex Twin', 'Jinsang', 'ODESZA']),
];

final _familyOf = {
  for (final f in genreFamilies)
    for (final g in f.genres) g.toLowerCase(): f,
};

GenreFamily? familyById(String id) =>
    genreFamilies.where((f) => f.id == id).firstOrNull;

/// The families [genres] fall under, best match first.
List<GenreFamily> familiesOf(Iterable<String> genres) => {
      for (final g in genres) ?_familyOf[g.trim().toLowerCase()],
    }.toList();

/// The listener's top genres, strongest first.
///
/// [listened] gives each artist's weight (how much they are played) and
/// families. An artist's first family counts in full and the next ones less,
/// since most artists carry a minor second genre. A [picked] genre gets as
/// much again as the strongest one, so it shows at once and stays, whatever
/// else is played.
List<GenreFamily> rankFamilies({
  required Iterable<({double weight, List<GenreFamily> families})> listened,
  Iterable<String> picked = const [],
  int limit = 5,
}) {
  final score = <GenreFamily, double>{};
  for (final a in listened) {
    for (var i = 0; i < a.families.length; i++) {
      score.update(a.families[i], (s) => s + a.weight / (i * 2 + 1),
          ifAbsent: () => a.weight / (i * 2 + 1));
    }
  }
  final best = score.values.fold(0.0, max);
  final chosen = picked.map(familyById).nonNulls.toSet();
  for (final f in chosen) {
    score.update(f, (s) => s + max(best, 1), ifAbsent: () => max(best, 1));
  }
  final order = {for (final (i, f) in genreFamilies.indexed) f: i};
  final ranked = score.entries
      // A song or two by a stray artist isn't a taste.
      .where((e) => chosen.contains(e.key) || e.value >= best * 0.12)
      .toList()
    ..sort((a, b) {
      final byScore = b.value.compareTo(a.value);
      return byScore != 0 ? byScore : order[a.key]!.compareTo(order[b.key]!);
    });
  // With many picks there is still room for what is only played.
  return [
    for (final e in ranked.take(max(limit, chosen.length + 2))) e.key,
  ];
}
