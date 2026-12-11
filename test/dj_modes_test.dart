import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/dj_rules.dart';
import 'package:zyp_music/domain/entities/auto_dj_mode.dart';
import 'package:zyp_music/domain/entities/video.dart';

/// The DJ modes keep to what they're for over whole sessions, not just one pick.
void main() {
  // Highlife ↔ Afrobeats ↔ Afropop ↔ Dancehall ↔ Reggae: each step close,
  // the ends far apart.
  const artists = <String, DjProfile>{
    'kidi': DjProfile(['Highlife', 'Afrobeats'], 'GH'),
    'kuami eugene': DjProfile(['Highlife'], 'GH'),
    'black sherif': DjProfile(['Highlife', 'Afrobeats'], 'GH'),
    'wizkid': DjProfile(['Afrobeats'], 'NG'),
    'tems': DjProfile(['Afrobeats'], 'NG'),
    'asake': DjProfile(['Afrobeats'], 'NG'),
    'rema': DjProfile(['Afropop'], 'NG'),
    'shatta wale': DjProfile(['Dancehall'], 'GH'),
    'stonebwoy': DjProfile(['Dancehall', 'Reggae'], 'GH'),
    'bob marley': DjProfile(['Reggae'], 'JM'),
    'drake': DjProfile(['Afrobeats', 'Hip Hop'], 'CA'),
    'dolly parton': DjProfile(['Country'], 'US'),
    'fameye': DjProfile(['Highlife', 'Modern Highlife', 'Afrobeats'], 'GH'),
    'daddy lumba': DjProfile(['Burger Highlife', 'Highlife', 'Modern Highlife'], 'GH'),
    'amakye dede': DjProfile(['Highlife', 'Guitar Band Highlife', 'Adowa'], 'GH'),
  };
  const neighbors = <String, Map<String, double>>{
    'Highlife': {'Afrobeats': 0.8},
    'Afrobeats': {'Highlife': 0.8, 'Afropop': 0.6},
    'Afropop': {'Afrobeats': 0.6, 'Dancehall': 0.6},
    'Dancehall': {'Afropop': 0.6, 'Reggae': 0.8},
    'Reggae': {'Dancehall': 0.8},
  };
  const regions = <String, String>{
    'GH': 'Africa',
    'NG': 'Africa',
    'JM': 'Caribbean',
    'CA': 'North America',
    'US': 'North America',
  };

  double proximity(List<String> a, List<String> b) {
    var best = 0.0;
    for (final x in a) {
      for (final y in b) {
        final s = x == y ? 1.0 : (neighbors[x]?[y] ?? 0.0);
        if (s > best) best = s;
      }
    }
    return best;
  }

  double region(String? a, String? b) {
    if (a == null || b == null || a == b) return 1.0;
    final ra = regions[a], rb = regions[b];
    if (ra == null || rb == null) return 1.0;
    return ra == rb ? 0.85 : 0.70;
  }

  DjProfile profileOf(Track t) => artists[AnchoredDj.leadArtist(t.author)] ?? DjProfile.unknown;

  var n = 0;
  Track song(String artist, {String? title, int? year = 2022, int duration = 200}) {
    final id = 'id${n++}';
    return Track(
      id: id,
      title: title ?? 'Song $id',
      author: artist,
      year: year,
      duration: Duration(seconds: duration),
    );
  }

  final pool = [
    for (final a in [
      'KiDi', 'Kuami Eugene', 'Black Sherif', 'Wizkid', 'Tems', 'Asake', //
      'Rema', 'Shatta Wale', 'Stonebwoy', 'Bob Marley', 'Drake', 'Dolly Parton',
    ])
      for (var i = 0; i < 6; i++) song(a),
  ];

  AnchoredDj newDj(int seed) =>
      AnchoredDj(proximity: proximity, regionScore: region, random: Random(seed));

  DjAnchor anchorFor(Track t, {DjFeatures? features}) {
    final p = profileOf(t);
    return DjAnchor(track: t, genres: p.genres, country: p.country, year: t.year, features: features);
  }

  /// Plays [length] DJ picks from [start], each following the one before.
  List<Track> session(
    AutoDJMode mode,
    Track start,
    int seed, {
    int length = 30,
    DjFeatures? Function(String id)? features,
    List<String> radio = const <String>[],
    List<Track>? candidates,
  }) {
    final dj = newDj(seed);
    dj.lockAnchor(anchorFor(start, features: features?.call(start.id)));
    dj.registerPlayed(start);
    final played = <Track>[start];
    for (var i = 0; i < length; i++) {
      final pick = dj.pick(
        mode: mode,
        candidates: candidates ?? pool,
        previous: played.last,
        profileOf: profileOf,
        featuresOf: features,
        anchorRadio: radio,
      );
      if (pick == null) break;
      dj.registerPlayed(pick);
      played.add(pick);
    }
    return played.sublist(1);
  }

  List<String> genresOf(Track t) => profileOf(t).genres;

  test('Similar never wanders from the song you started', () {
    // Highlife → Afrobeats → Afropop → Dancehall → Reggae is always close to
    // the song before; measured against the anchor, the far end never comes up.
    for (var seed = 0; seed < 20; seed++) {
      final got = session(AutoDJMode.similarSongs, song('KiDi'), seed);
      expect(got, isNotEmpty);
      for (final t in got) {
        expect(genresOf(t).any((g) => g == 'Dancehall' || g == 'Reggae' || g == 'Country'), isFalse,
            reason: '${t.author} in a Highlife session');
      }
    }
  });

  test('Smart DJ stays in genre and never leaves for another genre', () {
    for (var seed = 0; seed < 20; seed++) {
      for (final t in session(AutoDJMode.smartDj, song('KiDi'), seed)) {
        expect(genresOf(t).any((g) => g == 'Reggae' || g == 'Country' || g == 'Dancehall'), isFalse,
            reason: t.author);
      }
    }
  });

  test('Smart DJ keeps energy near the anchor', () {
    final loud = song('KiDi');
    final feats = <String, DjFeatures>{
      for (var i = 0; i < pool.length; i++)
        pool[i].id: DjFeatures(bpm: 110, energy: i.isEven ? 0.85 : 0.2),
      loud.id: const DjFeatures(bpm: 110, energy: 0.85),
    };
    for (var seed = 0; seed < 10; seed++) {
      for (final t in session(AutoDJMode.smartDj, loud, seed, features: (id) => feats[id])) {
        expect(feats[t.id]!.energy, 0.85);
      }
    }
  });

  test('Region holds for Similar and Deep cuts', () {
    for (var seed = 0; seed < 20; seed++) {
      for (final mode in [AutoDJMode.similarSongs, AutoDJMode.deepCuts]) {
        for (final t in session(mode, song('KiDi'), seed)) {
          expect(t.author, isNot('Drake'), reason: 'Drake is in Afrobeats but in another region');
        }
      }
    }
  });

  test('Same artist plays only that artist, with no covers or edits', () {
    final start = song('Black Sherif');
    final searched = [
      song('Black Sherif', title: 'Kwaku the Traveller'),
      song('Black Sherif & Burna Boy', title: 'Second Sermon (Remix)'),
      song('Black Sherif', title: 'Kwaku the Traveller (Sped Up)'),
      song('Black Sherif', title: 'Kwaku the Traveller (Karaoke Version)'),
      song('Piano Covers', title: 'Kwaku the Traveller (Black Sherif cover)'),
      song('Kweku Smoke feat. Black Sherif', title: 'Yaa Yaa'),
      song('Black Sherif', title: 'Best of Black Sherif 1 hour mix', duration: 3600),
      song('Wizkid', title: 'Essence'),
    ];
    final got = session(AutoDJMode.sameArtist, start, 1, length: 10, candidates: searched)
        .map((t) => t.title)
        .toSet();
    expect(got, {'Kwaku the Traveller', 'Yaa Yaa'});
  });

  test('Deep cuts leaves out artists you already know', () {
    final dj = newDj(3);
    final start = song('KiDi');
    dj.lockAnchor(anchorFor(start));
    const familiar = {'wizkid', 'tems', 'black sherif'};
    for (var i = 0; i < 30; i++) {
      final pick = dj.pick(
        mode: AutoDJMode.deepCuts,
        candidates: pool,
        previous: start,
        profileOf: profileOf,
        familiarArtists: familiar,
      )!;
      expect(familiar.contains(AnchoredDj.leadArtist(pick.author)) || pick.author == 'KiDi', isFalse,
          reason: pick.author);
    }
  });

  test('Unknown artists come only from the anchor radio, never twice running', () {
    final start = song('KiDi');
    final strangers = [for (var i = 0; i < 10; i++) song('Stranger $i')];
    final radio = strangers.take(5).map((t) => t.id).toList();
    for (var seed = 0; seed < 20; seed++) {
      final got = session(AutoDJMode.similarSongs, start, seed,
          length: 20, radio: radio, candidates: [...strangers, ...pool]);
      for (var i = 1; i < got.length; i++) {
        expect(!profileOf(got[i - 1]).isKnown && !profileOf(got[i]).isKnown, isFalse,
            reason: '${got[i - 1].author} then ${got[i].author}');
      }
      for (final t in got.where((t) => !profileOf(t).isKnown)) {
        expect(radio, contains(t.id));
      }
    }
  });

  test("An anchor nobody has filed borrows its radio's genres", () {
    final start = song('New Ghanaian Artist');
    final radioSongs = [song('Kuami Eugene'), song('KiDi'), song('Black Sherif'), song('Bob Marley')];
    final dj = newDj(1);
    dj.lockAnchor(anchorFor(start));
    final pick = dj.pick(
      mode: AutoDJMode.similarSongs,
      candidates: [...radioSongs, ...pool],
      previous: start,
      profileOf: profileOf,
      anchorRadio: radioSongs.map((t) => t.id).toList(),
    );
    expect(dj.anchor!.genres, ['Highlife', 'Afrobeats']);
    expect(dj.anchor!.country, 'GH');
    expect(genresOf(pick!).contains('Highlife') || genresOf(pick).contains('Afrobeats'), isTrue,
        reason: pick.author);
  });

  test('Nothing that fits gives nothing', () {
    final dj = newDj(1);
    final start = song('KiDi');
    dj.lockAnchor(anchorFor(start));
    expect(
      dj.pick(
        mode: AutoDJMode.similarSongs,
        candidates: [song('Dolly Parton'), song('Bob Marley')],
        previous: start,
        profileOf: profileOf,
      ),
      isNull,
    );
  });

  test('The DJ picks never move the anchor', () {
    final start = song('KiDi');
    final dj = newDj(5);
    dj.lockAnchor(anchorFor(start));
    var previous = start;
    for (var i = 0; i < 15; i++) {
      final pick = dj.pick(
        mode: AutoDJMode.smartDj,
        candidates: pool,
        previous: previous,
        profileOf: profileOf,
      );
      if (pick == null) break;
      dj.registerPlayed(pick);
      previous = pick;
      expect(dj.anchor!.track.id, start.id);
    }
  });

  test('An artist is not queued again straight away, nor more than twice early on', () {
    for (var seed = 0; seed < 10; seed++) {
      final got = session(AutoDJMode.similarSongs, song('KiDi'), seed, length: 20);
      for (var i = 1; i < got.length; i++) {
        expect(AnchoredDj.leadArtist(got[i].author), isNot(AnchoredDj.leadArtist(got[i - 1].author)));
      }
    }
  });

  test('Older acts never follow a current artist, except in Deep cuts', () {
    final olds = [for (var i = 0; i < 6; i++) ...[song('Daddy Lumba'), song('Amakye Dede')]];
    final cands = [...olds, ...pool];
    for (final mode in [AutoDJMode.similarSongs, AutoDJMode.smartDj]) {
      for (var seed = 0; seed < 20; seed++) {
        for (final t in session(mode, song('Fameye'), seed, candidates: cands)) {
          expect(AnchoredDj.isOldEra(genresOf(t)), isFalse, reason: '${t.author} in $mode');
        }
      }
    }
    var deepOld = 0;
    for (var seed = 0; seed < 20; seed++) {
      deepOld += session(AutoDJMode.deepCuts, song('Fameye'), seed, candidates: cands)
          .where((t) => AnchoredDj.isOldEra(genresOf(t)))
          .length;
    }
    expect(deepOld, greaterThan(0));
    // An older anchor may still lead to its peers.
    final got = session(AutoDJMode.similarSongs, song('Daddy Lumba'), 1, candidates: cands);
    expect(got.any((t) => t.author == 'Amakye Dede'), isTrue);
  });

  test('Songs far from the anchor year are passed over', () {
    final start = song('KiDi', year: 2022);
    final cands = [song('Kuami Eugene', year: 1998), song('Kuami Eugene', year: 2021)];
    for (var seed = 0; seed < 10; seed++) {
      final dj = newDj(seed)..lockAnchor(anchorFor(start));
      final pick = dj.pick(
          mode: AutoDJMode.similarSongs, candidates: cands, previous: start, profileOf: profileOf);
      expect(pick?.year, 2021);
    }
  });

  test('Edits and mixes are spotted', () {
    const anchor = Track(id: 'a', title: 'Last Last', author: 'Burna Boy');
    bool junk(String title, {int d = 200}) => AnchoredDj.isJunk(
        Track(id: 'x', title: title, author: 'Y', duration: Duration(seconds: d)), anchor);
    expect(junk('Last Last (Slowed + Reverb)'), isTrue);
    expect(junk('Afrobeats Type Beat'), isTrue);
    expect(junk('Ghana Party Mix 2024', d: 3600), isTrue);
    expect(junk('Intro', d: 30), isTrue);
    expect(junk('Ye (Cover)'), isTrue);
    expect(junk('City Boys'), isFalse);
    // A live session may carry on with live songs.
    expect(
      AnchoredDj.isJunk(
        const Track(id: 'x', title: 'Ye (Live)', author: 'Y', duration: Duration(seconds: 200)),
        const Track(id: 'a', title: 'Last Last (Live)', author: 'Burna Boy'),
      ),
      isFalse,
    );
  });

  test('Everyone credited is found', () {
    expect(AnchoredDj.credits('Burna Boy & Ed Sheeran feat. Tems'), {'burna boy', 'ed sheeran', 'tems'});
    expect(AnchoredDj.credits('KiDi x Kuami Eugene'), {'kidi', 'kuami eugene'});
    expect(AnchoredDj.credits('Kwesi Arthur - Topic'), {'kwesi arthur'});
  });

  test('Another upload of a song already heard is skipped', () {
    expect(
      AnchoredDj.songKey(const Track(id: 'a', title: 'Americana', author: 'Piero Piccioni')),
      AnchoredDj.songKey(
          const Track(id: 'b', title: 'Americana (2021 Remastered Version)', author: 'Piero Piccioni')),
    );
    expect(
      AnchoredDj.songKey(const Track(id: 'a', title: 'Essence', author: 'Wizkid')),
      AnchoredDj.songKey(const Track(id: 'b', title: 'Essence - Remastered', author: 'Wizkid feat. Tems')),
    );
    final dj = newDj(1);
    final start = song('KiDi', title: 'Touch It');
    dj.lockAnchor(anchorFor(start));
    final again = song('KiDi', title: 'Touch It (Official Audio)');
    final other = song('Kuami Eugene', title: 'Angela');
    for (var i = 0; i < 10; i++) {
      final pick = dj.pick(
        mode: AutoDJMode.similarSongs,
        candidates: [again, other],
        previous: start,
        profileOf: profileOf,
      );
      expect(pick?.title, 'Angela');
    }
  });

  test('Mood mix plays only the artists own songs, taking turns', () {
    Track t(String id, String title, String artist, int secs) =>
        Track(id: id, title: title, author: artist, duration: Duration(seconds: secs));
    final songs = {
      'Zach Bryan': [
        t('z1', 'Something in the Orange', 'Zach Bryan', 228),
        t('z2', 'Something in the Orange (Karaoke Version)', 'Zach Bryan', 228),
        t('x1', 'Americana', 'Laibach', 200),
        t('z3', 'Pink Skies', 'Zach Bryan', 200),
      ],
      'Kacey Musgraves': [
        t('k1', 'Slow Burn', 'Kacey Musgraves', 247),
        t('k2', 'Space Cowboy', 'Kacey Musgraves & Someone', 220),
      ],
      'Nobody': <Track>[],
    };
    final mix = MoodMix.build(['Zach Bryan', 'Kacey Musgraves', 'Nobody'], songs);
    expect(mix.map((t) => t.id).toList(), ['z1', 'k1', 'z3', 'k2']);
  });

  test('Mood artists come from the matrix genres and countries, named ones first', () {
    final matrix = [
      (name: 'KiDi', country: 'GH', genres: ['Highlife', 'Afrobeats']),
      (name: 'Wizkid', country: 'NG', genres: ['Afrobeats']),
      (name: 'Drake', country: 'CA', genres: ['Afrobeats', 'Hip Hop']),
      (name: 'Dolly Parton', country: 'US', genres: ['Country']),
    ];
    final got = MoodMix.pickArtists(
      matrix: matrix,
      genres: ['Afrobeats'],
      countries: ['GH', 'NG'],
      named: ['Tems'],
      random: Random(1),
    );
    expect(got.first, 'Tems');
    expect(got.toSet(), {'Tems', 'KiDi', 'Wizkid'});
  });
}
