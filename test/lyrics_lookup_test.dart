import 'dart:convert';

import 'package:dart_ytmusic_api/types.dart' as ytm;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zyp_music/core/services/lyrics_chain_service.dart';
import 'package:zyp_music/core/utils/lyrics_match.dart';
import 'package:zyp_music/core/utils/word_lyrics.dart';
import 'package:zyp_music/data/datasources/remote/lyrics_remote_datasource.dart';
import 'package:zyp_music/domain/entities/video.dart';

String lrc(String words) => '[00:01.00]$words\n[00:05.00]$words again\n';

Track song(String title, String? author, {int? seconds, String id = 'abcdefghijk'}) =>
    Track(
        id: id,
        title: title,
        author: author,
        duration: seconds == null ? null : Duration(seconds: seconds));

LyricsListing listing(String title, String artist, int seconds,
        {String? synced, String? plain}) =>
    (
      title: title,
      artist: artist,
      length: Duration(seconds: seconds),
      synced: synced,
      plain: plain,
      words: null,
    );

void main() {
  group('isSyncedLyrics', () {
    test('needs more than one time', () {
      expect(isSyncedLyrics(lrc('a')), isTrue);
      expect(isSyncedLyrics('[00:00.00]first\nsecond'), isFalse);
      expect(isSyncedLyrics('[00:00.00]a\n[00:00.00]b'), isFalse);
      expect(isSyncedLyrics('[Chorus]\nla la'), isFalse);
      expect(isSyncedLyrics(null), isFalse);
    });
    test('a stray tag is taken off plain lyrics only', () {
      expect(withoutStrayTag('[00:00.00]first\nsecond'), 'first\nsecond');
      expect(withoutStrayTag(lrc('a')), lrc('a'));
    });
  });

  group('lyricsFor', () {
    String? synced(Track t, List<LyricsListing> l) => lyricsFor(t, l).synced;

    test('takes the listing of the same length, not the first', () {
      final t = song('Lonely At The Top', 'Asake', seconds: 158);
      expect(
          synced(t, [
            listing('Lonely at the Top', 'Asake', 204, synced: lrc('wrong')),
            listing('Lonely at the Top', 'Asake', 156, synced: lrc('near')),
            listing('Lonely at the Top', 'Asake', 158, synced: lrc('right')),
          ]),
          lrc('right'));
      expect(synced(t, [listing('Lonely at the Top', 'Asake', 204, synced: lrc('x'))]), isNull);
    });

    test('another artist or another song is never taken', () {
      final t = song('Closer', 'Ne-Yo', seconds: 234);
      expect(synced(t, [listing('Closer', 'The Chainsmokers', 234, synced: lrc('x'))]), isNull);
      expect(synced(t, [listing('Closer to You', 'Ne-Yo', 234, synced: lrc('x'))]), isNull);
    });

    test('guests, brackets, accents and punctuation do not hide the song', () {
      for (final (title, author, got, by) in [
        ('Lifestyle (feat. Young Thug & Rich Homie Quan)', 'Rich Gang', 'Lifestyle', 'Rich Gang feat. Young Thug'),
        ('Lifestyle (feat. Young Thug & Rich Homie Quan)', 'Rich Gang', 'Lifestyle', 'Young Thug'),
        ("Can't Hold Us (feat. Ray Dalton)", 'Macklemore & Ryan Lewis', 'Can’t Hold Us', 'Macklemore'),
        ('Halo', 'Beyoncé', 'Halo', 'Beyonce'),
        ('You & Me', 'Disclosure', 'You and Me', 'Disclosure'),
        ('Lose Yourself', 'Eminem - Topic', 'Lose Yourself - 2005 Remaster', 'Eminem'),
        ('Eminem - Lose Yourself [HD]', 'EminemVEVO', 'Lose Yourself', 'Eminem'),
      ]) {
        expect(synced(song(title, author, seconds: 200), [listing(got, by, 201, synced: lrc('x'))]),
            lrc('x'),
            reason: '$title / $got');
      }
    });

    test('a remix or live take is not the original, nor the other way round', () {
      final original = song('Adonai', 'Sarkodie', seconds: 200);
      final remix = song('Adonai (Remix) [feat. Castro]', 'Sarkodie', seconds: 200);
      final r = listing('Adonai Remix', 'Sarkodie', 200, synced: lrc('remix'));
      final o = listing('Adonai', 'Sarkodie', 200, synced: lrc('original'));
      final live = listing('Adonai - Live in Accra', 'Sarkodie', 200, synced: lrc('live'));
      expect(synced(original, [live, r, o]), lrc('original'));
      expect(synced(remix, [live, o, r]), lrc('remix'));
    });

    test('with no length known, the one most listings agree on wins', () {
      expect(
          synced(song('Ojuelegba', 'Wizkid'), [
            listing('Ojuelegba', 'Wizkid', 515, synced: lrc('mix')),
            listing('Ojuelegba', 'Wizkid', 212, synced: lrc('right')),
            listing('Ojuelegba', 'Wizkid', 213, synced: lrc('right too')),
          ]),
          isNot(lrc('mix')));
    });

    test('plain words are kept for a slightly longer cut', () {
      final got = lyricsFor(song('Halo', 'Beyoncé', seconds: 200),
          [listing('Halo', 'Beyoncé', 210, synced: lrc('x'), plain: 'words')]);
      expect(got.synced, isNull);
      expect(got.plain, 'words');
    });
  });

  group('LyricsChainService', () {
    ytm.TimedLyricsRes timed(String words) => ytm.TimedLyricsRes(
          sourceMessage: '',
          timedLyricsData: [
            for (final (i, ms) in [1000, 5000].indexed)
              ytm.TimedLyricsData(
                lyricLine: '$words $i',
                cueRange: ytm.CueRange(
                  startTimeMilliseconds: ms,
                  endTimeMilliseconds: ms + 1000,
                  metadata: ytm.CueRangeMetadata(id: '$i'),
                ),
              ),
          ],
        );

    Future<String?> look({
      ytm.TimedLyricsRes? yt,
      bool ytFails = false,
      String? ytPlain,
      List<Map<String, Object?>> lrclib = const [],
      Track? track,
      String? ttml,
      List<Uri>? asked,
    }) =>
        LyricsChainService(
          timedLyrics: (_) async => ytFails ? throw Exception('down') : yt,
          plainLyrics: (_) async => ytPlain,
          lrclib: LyricsRemoteDataSource(client: MockClient((r) async {
            if (r.url.host != 'lrclib.net') {
              return ttml == null
                  ? http.Response('{}', 401)
                  : http.Response(json.encode({'ttml': ttml}), 200);
            }
            asked?.add(r.url);
            if (r.url.path == '/api/get') return http.Response('{}', 404);
            return http.Response.bytes(utf8.encode(json.encode(lrclib)), 200);
          })),
        ).fetchLyrics(track ?? song('Halo (feat. X)', 'Beyoncé', seconds: 200));

    Map<String, Object?> item({String? synced, String? plain, num duration = 200.4}) => {
          'trackName': 'Halo',
          'artistName': 'Beyoncé',
          'duration': duration,
          'syncedLyrics': synced,
          'plainLyrics': plain,
        };

    test("YouTube's synced lyrics come first", () async {
      final got = await look(yt: timed('yt'), lrclib: [item(synced: lrc('lib'))]);
      expect(got, '[00:01.00]yt 0\n[00:05.00]yt 1\n');
    });

    String ttml(String word) => '<tt><head/><body dur="3:20.5"><div>'
        '<p begin="1.0" end="2" ttm:agent="v1"><span begin="1.0" end="1.4">$word</span> '
        '<span begin="1.5" end="2">0</span> <span ttm:role="x-bg">'
        '<span begin="1.6" end="1.9">(hey)</span></span></p>'
        '<p begin="5.0" end="6" ttm:agent="v2"><span begin="5.0" end="6">$word</span></p>'
        '</div></body></tt>';

    test('word times and singers win when the words agree', () async {
      expect(
          await look(yt: timed('yt'), ttml: ttml('yt')),
          '[00:01.00]v1: <00:01.00>yt <00:01.50>0<00:02.00>\n'
          '[00:01.60][bg: <00:01.60>(hey)<00:01.90>]\n'
          '[00:05.00]v2: <00:05.00>yt<00:06.00>\n');
      expect(await look(yt: timed('yt'), ttml: ttml('another')), contains(']yt 0'));
    });

    test('LrcLib word times are used only where they fit the lines', () async {
      String file(int shift) => 'version: 1\nlines:\n'
          "- text: one two\n  start_ms: ${1000 + shift}\n  end_ms: 1900\n  words:\n"
          "  - text: 'one '\n    start_ms: ${1000 + shift}\n  - text: two\n    start_ms: ${1500 + shift}\n"
          "- text: three\n  start_ms: ${5000 + shift}\n  words:\n  - text: three\n    start_ms: ${5000 + shift}\n";
      const synced = '[00:01.00] one two\n[00:05.00] three';
      expect(withWordTimes(synced, file(100)),
          '[00:01.00]<00:01.10>one <00:01.60>two<00:01.90>\n[00:05.00]<00:05.10>three');
      expect(withWordTimes(synced, file(2000)), isNull);
    });

    test("LrcLib's synced lyrics beat YouTube's plain ones", () async {
      final asked = <Uri>[];
      expect(await look(ytPlain: 'plain', lrclib: [item(synced: lrc('lib'))], asked: asked),
          lrc('lib'));
      expect(asked.first.queryParameters,
          {'track_name': 'Halo', 'artist_name': 'Beyoncé', 'duration': '200'});
    });

    test('plain lyrics are the last resort, whole and untagged', () async {
      expect(await look(ytPlain: 'one\ntwo', lrclib: [item(plain: 'lib')]), 'one\ntwo');
      expect(await look(ytFails: true, lrclib: [item(plain: 'lib')]), 'lib');
    });

    test('no lyrics rather than another song\'s', () async {
      expect(await look(lrclib: [item(synced: lrc('lib'), duration: 300)]), isNull);
    });
  });
}
