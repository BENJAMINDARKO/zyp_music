import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/constants/stream_quality.dart';

void main() {
  const song = Duration(minutes: 3);
  int bytes(int kbps) => kbps * 1000 ~/ 8 * song.inSeconds;

  tearDown(() => StreamQuality.premium = false);

  test('works out the bitrate of a saved copy', () {
    expect(StreamQuality.kbps(bytes(128), song), closeTo(128, 0.1));
    expect(StreamQuality.kbps(bytes(128), null), isNull);
    expect(StreamQuality.kbps(bytes(128), Duration.zero), isNull);
  });

  test('playing takes a copy at least as good as asked for', () {
    expect(StreamQuality.goodEnough(50, StreamQuality.low), isTrue);
    expect(StreamQuality.goodEnough(129, StreamQuality.low), isTrue);
    expect(StreamQuality.goodEnough(50, StreamQuality.normal), isFalse);
    expect(StreamQuality.goodEnough(129, StreamQuality.best), isTrue);
    expect(StreamQuality.goodEnough(null, StreamQuality.best), isTrue);
    StreamQuality.premium = true;
    expect(StreamQuality.goodEnough(129, StreamQuality.best), isFalse);
    expect(StreamQuality.goodEnough(256, StreamQuality.best), isTrue);
  });

  test('a download is what was asked for, neither less nor more', () {
    expect(StreamQuality.matches(50, StreamQuality.low), isTrue);
    expect(StreamQuality.matches(129, StreamQuality.low), isFalse);
    expect(StreamQuality.matches(50, StreamQuality.best), isFalse);
    expect(StreamQuality.matches(256, StreamQuality.normal), isFalse);
    expect(StreamQuality.matches(129, StreamQuality.best), isTrue);
  });

  test('a song with nothing better is not fetched over and over', () async {
    final dir = await Directory.systemTemp.createTemp('zyp_quality');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/quiet.webm')
      ..writeAsBytesSync(List.filled(bytes(50), 0));
    Future<bool> fits() =>
        StreamQuality.fileFits(file.path, song, StreamQuality.best);
    expect(await fits(), isFalse);
    StreamQuality.noteFetched('quiet', StreamQuality.best);
    expect(await fits(), isTrue);
  });

  test('downloads follow their own setting, or the playback one', () async {
    SharedPreferences.setMockInitialValues({
      StreamQuality.playbackKey: StreamQuality.normal,
    });
    expect(await StreamQuality.forDownloads(), StreamQuality.normal);
    SharedPreferences.setMockInitialValues({
      StreamQuality.playbackKey: StreamQuality.normal,
      StreamQuality.downloadKey: StreamQuality.low,
    });
    expect(await StreamQuality.forDownloads(), StreamQuality.low);
  });
}
