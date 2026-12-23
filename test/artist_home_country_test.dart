import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/genre_enrichment_service.dart';
import 'package:zyp_music/core/services/recap_insights.dart';
import 'package:zyp_music/core/utils/normalise.dart';
import 'package:zyp_music/data/datasources/local/playlist_database.dart';
import 'package:zyp_music/domain/entities/video.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GenreEnrichmentService service;
  setUpAll(() async {
    service = GenreEnrichmentService(db: PlaylistDatabase());
    await service.initialize();
  });

  test('artists filed under a region or the wrong country get their own', () {
    String? home(String a) => service.factsFor(a)?.country;
    expect(home('ABBA'), 'SE');
    expect(home('Shakira - Topic'), 'CO');
    expect(home("Youssou N'Dour"), 'SN');
    expect(home('Jay Chou'), 'TW');
    expect(home('Rihanna'), 'BB');
    expect(home('Tiësto'), 'NL');
    expect(home('Bob Marley & The Wailers'), 'JM');
    expect(home('Burna Boy, Ed Sheeran'), 'NG');
    expect(home('Sarkodie'), 'GH');
    expect(home('Ayisi'), 'GH');
    expect(home('JAŸ-Z'), 'US');
    expect(home('No Such Artist At All'), isNull);
  });

  test('a channel name gives the artist', () {
    expect(channelArtist('KendrickLamarVEVO'), 'Kendrick Lamar');
    expect(channelArtist('JColeVEVO'), 'J Cole');
    expect(channelArtist('clipseVEVO'), 'clipse');
    expect(channelArtist('BisaKdeiOfficial'), 'Bisa Kdei');
    expect(channelArtist('Oheneba EK official'), 'Oheneba EK');
    expect(channelArtist('Official HIGE DANdism'), 'Official HIGE DANdism');
    expect(channelArtist('ScHoolboy Q - Topic'), 'ScHoolboy Q');
  });

  test('a country looked up by id beats the list, a likely one does not', () {
    String? home(String a) => service.factsFor(a)?.country;
    service.useHomes(
        sure: {'lisa': 'TH'}, likely: {'sarkodie': 'NG', 'nobody listed': 'GH'});
    expect(home('LISA'), 'TH');
    expect(home('Sarkodie'), 'GH');
    expect(home('Nobody Listed'), 'GH');
    service.useHomes(sure: {}, likely: {});
    expect(home('LISA'), 'JP');
  });

  test('the DJ still sees the codes it scores with', () {
    final m = service.readMatrixFor(const Track(id: '', title: '', author: 'ABBA'));
    expect(m?.country, 'FR-EU');
  });

  test('every listed country has a name and no artist has two', () {
    final raw = jsonDecode(
            File('assets/data/artist_home_countries.json').readAsStringSync())
        as Map<String, dynamic>;
    final seen = <String, String>{};
    raw.forEach((code, artists) {
      if (artists is! List) return;
      expect(RecapInsights.countryName(code), isNotNull, reason: code);
      for (final a in artists) {
        expect(seen.putIfAbsent(artistKey(a as String), () => code), code,
            reason: a);
      }
    });
    for (final a in service.curatedArtists) {
      final c = a.country;
      if (c != null) expect(RecapInsights.countryName(c), isNotNull, reason: '${a.name} $c');
    }
  });
}
