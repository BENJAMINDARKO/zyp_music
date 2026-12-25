import 'dart:convert';

import 'package:html/parser.dart' as parser;
import 'package:http/http.dart' as http;

import '../../../domain/entities/video.dart';
import 'youtube_remote_datasource.dart';

/// Reads Apple Music's charts. Their songs have a title, an artist and mostly
/// a length, but no id: what plays for them is looked up one by one, when
/// they are about to be shown.
class ChartsRemoteDataSource {
  final YoutubeRemoteDataSource youtubeDataSource;
  final http.Client _client;

  ChartsRemoteDataSource({required this.youtubeDataSource, http.Client? client})
      : _client = client ?? http.Client();

  static const _ghana =
      'https://music.apple.com/gh/playlist/top-100-ghana/pl.78f1974e882d4952b26ebfb8e017c933';
  static const _global =
      'https://music.apple.com/us/playlist/top-100-global/pl.d25f5d1181894928af76c85c967f8f31';

  /// Top songs for one country. Ghana has no entry in Apple's chart feed, so
  /// it keeps the "Top 100: Ghana" playlist; every other region uses Apple's
  /// official most-played chart for that country's store.
  Future<List<Track>> regionChart(String countryCode) async {
    final cc = countryCode.toLowerCase();
    if (cc == 'gh') return songsOnPage(await _read(_ghana));
    final feed = jsonDecode(await _read(
        'https://rss.marketingtools.apple.com/api/v2/$cc/music/most-played/100/songs.json'));
    return [
      for (final r in feed['feed']['results'] as List)
        if (r['name'] is String) _song(r['name'], r['artistName'], null),
    ];
  }

  Future<List<Track>> globalChart() async => songsOnPage(await _read(_global));

  Future<String> _read(String url) async {
    final answer =
        await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 15));
    if (answer.statusCode != 200) {
      throw http.ClientException('${answer.statusCode}', Uri.parse(url));
    }
    // Apple doesn't say it is UTF-8, and is then read as something else:
    // "Beyoncé" would be searched for as "BeyoncÃ©".
    return utf8.decode(answer.bodyBytes, allowMalformed: true);
  }

  /// The songs on the page of an Apple Music playlist.
  static List<Track> songsOnPage(String html) {
    final script =
        parser.parse(html).querySelector('script#serialized-server-data');
    if (script == null) throw const FormatException('No songs on the page');
    final sections =
        jsonDecode(script.innerHtml)['data'][0]['data']['sections'] as List;
    final items = sections
        .map((s) => s['items'])
        .firstWhere((items) => items is List && items.length > 20) as List;
    return [
      for (final t in items)
        if (t['title'] is String)
          _song(t['title'], t['artistName'], t['duration']),
    ];
  }

  static Track _song(String title, Object? artist, Object? ms) => Track(
        id: '',
        title: title,
        author: artist is String ? artist : null,
        duration: ms is int ? Duration(milliseconds: ms) : null,
      );
}
