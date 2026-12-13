import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/services/artist_learner.dart';
import 'package:zyp_music/core/services/genre_enrichment_service.dart';
import 'package:zyp_music/data/datasources/local/playlist_database.dart';
import 'package:zyp_music/domain/entities/video.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late PlaylistDatabase db;
  late GenreEnrichmentService svc;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('zyp_genres');
    db = PlaylistDatabase.forTesting('${dir.path}/t.db');
    await db.database;
    svc = GenreEnrichmentService(db: db);
    await svc.initialize(); // the bundled list
  });
  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  Track by(String author) => Track(id: 'x', title: 'X', author: author);
  String? genre(String author) => svc.readMatrixFor(by(author))?.genre;

  test('spelling, accents and guests do not hide a built-in artist', () {
    final kidi = genre('KiDi');
    expect(kidi, isNotNull);
    for (final a in ['KIDI - Topic', 'KiDi feat. Kuami Eugene', 'KiDi & Kuami Eugene', 'KiDi, Nobody Known']) {
      expect(genre(a), kidi, reason: a);
    }
    expect(genre('Beyonc\u00e9'), isNotNull);
    expect(genre('Beyonc\u00e9'), genre('Beyonce'));
  });

  test('well-known artists are always known', () {
    const known = {
      'US': ['Rich Gang', 'Birdman', 'Rich Homie Quan', 'Young Money', 'Cash Money Millionaires', 'DMX',
        'G-Unit', 'G\u2010Unit', 'D12', 'Boyz II Men', 'Cardi B', 'Post Malone',
        'Young Thug & Rich Homie Quan'],
      'IE': ['Westlife', 'U2', 'The Script'],
      'GB': ['Adele', 'Take That', 'Skepta', 'Florence & The Machine'],
      'GH': ['R2Bees', 'Sarkodie', 'Ofori Amponsah', 'KiDi', 'Daddy Lumba'],
      'NG': ['Wizkid', 'Adekunle Gold', 'Simi', 'Ayra Starr', 'Moses Bliss'],
      'ZA': ['Tyla', 'KWESTA', 'Kabza De Small', 'Master KG'],
      'JM': ['Vybz Kartel', 'Jah Cure', 'Koffee'],
      'KR': ['BTS', 'BLACKPINK', 'Jung Kook'],
    };
    known.forEach((country, artists) {
      for (final a in artists) {
        final m = svc.readMatrixFor(by(a));
        expect(m?.genre, isNotNull, reason: a);
        expect(m?.country, country, reason: a);
      }
    });
  });

  test('a learned artist is used, replaced by a newer answer, and never beats the list', () {
    expect(genre('Zzz New Act'), isNull);
    svc.addLearned([const LearnedArtist('Zzz New Act', 'GH', [])]);
    expect(svc.isCurated('zzz new act'), isFalse);
    svc.addLearned([const LearnedArtist('Zzz New Act', 'GH', ['Highlife'])]);
    expect(genre('Zzz New Act & Friend'), 'Highlife');
    expect(svc.isCurated('zzz new act'), isFalse);

    final kidi = genre('KiDi');
    svc.addLearned([const LearnedArtist('KiDi', 'US', ['Polka'])]);
    expect(genre('KiDi'), kidi);
  });

  test('answers saved by 1.5.0 are still read', () async {
    await db.cacheArtistGenres(
        normalizedArtist: 'zzz old act', genres: ['Hiplife'], normalizedGenres: ['Hiplife'], countryCode: 'GH');
    expect(await svc.readNormalized(by('Zzz Old Act')), ['Hiplife']);
    expect(await svc.resolveCountry(by('Zzz Old Act')), 'GH');
  });
}
