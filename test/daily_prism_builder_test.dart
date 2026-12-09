import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/daily_prism_builder.dart';
import 'package:zyp_music/domain/entities/video.dart';

Track _t(String id, [String artist = '']) =>
    Track(id: id, title: 'Song $id', author: artist.isEmpty ? 'Artist $id' : artist);

void main() {
  final day = DateTime(2026, 12, 8);
  final played = [
    for (var i = 0; i < 40; i++)
      PlayedTrack(_t('p$i'),
          plays: 40 - i, lastPlayed: day.subtract(Duration(days: i))),
  ];
  final liked = [for (var i = 0; i < 30; i++) _t('l$i')];
  final suggestions = [for (var i = 0; i < 30; i++) _t('s$i')];

  DailyPrism build({
    List<PlayedTrack>? p,
    List<Track>? l,
    List<Track>? s,
    DateTime? on,
  }) =>
      DailyPrismBuilder.build(
        played: p ?? played,
        liked: l ?? liked,
        suggestions: s ?? suggestions,
        day: on ?? day,
      );

  List<String> ids(DailyPrism mix) => [for (final t in mix.tracks) t.id];

  test('mixes played, liked and new songs with no repeats', () {
    final mix = build();

    expect(mix.tracks, hasLength(25));
    expect(ids(mix).toSet(), hasLength(25));
    expect(mix.fromHistory, 12);
    expect(mix.fromLiked, 8);
    expect(mix.fresh, 5);
    expect(ids(mix).where((id) => id.startsWith('p')), hasLength(12));
    expect(ids(mix).where((id) => id.startsWith('l')), hasLength(8));
    expect(ids(mix).where((id) => id.startsWith('s')), hasLength(5));
    expect(mix.isPersonal, isTrue);
  });

  test('is the same all day and different the next day', () {
    expect(ids(build()), ids(build(on: DateTime(2026, 12, 8, 23, 59))));
    expect(ids(build()), isNot(ids(build(on: DateTime(2026, 12, 9)))));
  });

  test('favours songs played often and recently', () {
    var top = 0, bottom = 0;
    for (var d = 1; d <= 60; d++) {
      final picked = ids(build(on: DateTime(2026, 1, d)));
      top += picked.where((id) => ['p0', 'p1', 'p2', 'p3', 'p4'].contains(id)).length;
      bottom += picked
          .where((id) => ['p35', 'p36', 'p37', 'p38', 'p39'].contains(id))
          .length;
    }
    expect(top, greaterThan(bottom));
  });

  test('new songs exclude anything already played or liked', () {
    final mix = build(s: [_t('p0'), _t('l0'), _t('new1'), _t('new2')]);

    expect(mix.fresh, 2);
    expect(ids(mix), containsAll(['new1', 'new2']));
  });

  test('a new listener gets a mix of suggestions only', () {
    final mix = build(p: [], l: []);

    expect(mix.tracks, hasLength(25));
    expect(mix.fromHistory, 0);
    expect(mix.fromLiked, 0);
    expect(mix.isPersonal, isFalse);
  });

  test('a short library fills the gap from the other groups', () {
    final mix = build(p: played.take(3).toList(), l: liked.take(2).toList());

    expect(mix.tracks, hasLength(25));
    expect(mix.fromHistory, 3);
    expect(mix.fromLiked, 2);
    expect(mix.fresh, 20);
  });

  test('with nothing to draw from the mix is empty', () {
    final mix = build(p: [], l: [], s: []);

    expect(mix.isEmpty, isTrue);
  });

  test('does not play one artist twice in a row when it can be avoided', () {
    final sameArtist = [
      for (var i = 0; i < 8; i++)
        PlayedTrack(_t('a$i', 'Same'), plays: 5, lastPlayed: day),
    ];
    final others = [for (var i = 0; i < 17; i++) _t('o$i')];
    final mix = build(p: sameArtist, l: others, s: []);

    for (var i = 1; i < mix.tracks.length; i++) {
      final pair = [mix.tracks[i - 1].author, mix.tracks[i].author];
      expect(pair, isNot(['Same', 'Same']), reason: 'at position $i');
    }
  });
}
