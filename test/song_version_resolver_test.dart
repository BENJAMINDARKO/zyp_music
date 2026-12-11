import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/song_version_resolver.dart';
import 'package:zyp_music/domain/entities/video.dart';

Track t(String id, String title, String author, int secs) =>
    Track(id: id, title: title, author: author, duration: Duration(seconds: secs));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('cleanTitle strips artist prefix, tags and features', () {
    expect(SongVersionResolver.cleanTitle('Stonebwoy - Gidi Gidi (Fire) [Official Music Video]', 'Stonebwoy'), 'Gidi Gidi');
    expect(SongVersionResolver.cleanTitle('Asake - Lonely At The Top (Official Video)', 'Asake'), 'Lonely At The Top');
    expect(SongVersionResolver.cleanTitle('Terminator ft. Asake', 'King Promise'), 'Terminator');
  });

  test('looksLikeVideo spots video uploads only', () {
    expect(SongVersionResolver.looksLikeVideo(t('aaaaaaaaaaa', 'Gidi Gidi [Official Music Video]', 'Stonebwoy', 200)), isTrue);
    expect(SongVersionResolver.looksLikeVideo(t('aaaaaaaaaaa', 'Song (Visualizer)', 'X', 200)), isTrue);
    expect(SongVersionResolver.looksLikeVideo(t('aaaaaaaaaaa', 'Gidi Gidi (Fire)', 'Stonebwoy', 200)), isFalse);
  });

  test('bestMatch picks the same song and skips remixes and other artists', () {
    final video = t('vvvvvvvvvvv', 'Stonebwoy - Gidi Gidi (Fire) [Official Music Video]', 'Stonebwoy', 245);
    final songs = [
      t('rrrrrrrrrrr', 'Gidi Gidi (Remix)', 'Stonebwoy', 210),
      t('xxxxxxxxxxx', 'Gidi Gidi', 'Someone Else', 200),
      t('sssssssssss', 'Gidi Gidi (Fire)', 'Stonebwoy', 198),
    ];
    expect(SongVersionResolver.bestMatch(video, songs)?.id, 'sssssssssss');
  });

  test('bestMatch rejects a wildly different length', () {
    final video = t('vvvvvvvvvvv', 'Song A (Official Video)', 'Artist', 600);
    expect(SongVersionResolver.bestMatch(video, [t('sssssssssss', 'Song A', 'Artist', 150)]), isNull);
  });

  test('resolve swaps a video for its song and keeps songs as they are', () async {
    var searches = 0;
    final r = SongVersionResolver(searchSongs: (q) async {
      searches++;
      return [t('sssssssssss', 'Gidi Gidi (Fire)', 'Stonebwoy', 198), t('kkkkkkkkkkk', 'Other', 'Stonebwoy', 200)];
    });
    final video = t('vvvvvvvvvvv', 'Gidi Gidi (Fire) [Official Music Video]', 'Stonebwoy', 245);
    final song = await r.resolve(video);
    expect(song.id, 'sssssssssss');
    expect(song.source, TrackSource.youtube_music);
    expect(r.isKnown('vvvvvvvvvvv'), isTrue);

    final already = t('kkkkkkkkkkk', 'Other', 'Stonebwoy', 200);
    expect((await r.resolve(already)).id, 'kkkkkkkkkkk');
    expect(searches, 2);
    // Song results are never looked up again.
    expect((await r.resolve(song)).id, 'sssssssssss');
    expect(searches, 2);
  });

  test('resolve falls back to the original on failure', () async {
    final r = SongVersionResolver(searchSongs: (q) async => throw Exception('offline'));
    final video = t('vvvvvvvvvvv', 'Song (Official Video)', 'A', 200);
    expect((await r.resolve(video)).id, 'vvvvvvvvvvv');
  });

  test('a track with no saved cover gets YouTube\'s cover', () {
    expect(const Track(id: 'abcdefghijk', title: 'x').thumbnailUrl, 'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg');
    expect(const Track(id: 'abcdefghijk', title: 'x', thumbnailUrl: '').thumbnailUrl, 'https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg');
    expect(const Track(id: 'local_12', title: 'x').thumbnailUrl, isNull);
    expect(const Track(id: 'abcdefghijk', title: 'x', thumbnailUrl: 'https://a/b').thumbnailUrl, 'https://a/b');
  });
}
