import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../ui/motion/story_films.dart';
import '../../ui/motion/thread_film.dart';
// Only the second engine calls this, but it has to be in the app.
// ignore: unused_import
import 'story_film_engine.dart';
import 'story_script.dart';
import 'story_wire.dart';

/// A size the story's video can be made in, with the bitrates worth having
/// at it in Mbps. The second one is the suggestion.
enum StoryVideoSize {
  p360('360p', 360, 640, [0.5, 1, 2, 4]),
  p480('480p', 480, 848, [1, 2, 3, 5]),
  p720('720p', 720, 1280, [2, 4, 6, 10]),
  p1080('1080p', 1080, 1920, [4, 8, 12, 20]),
  p1440('1440p', 1440, 2560, [8, 14, 24, 40]),
  p2160('4K', 2160, 3840, [15, 25, 45, 80]);

  final String label;
  final int width, height;
  final List<double> rates;
  const StoryVideoSize(this.label, this.width, this.height, this.rates);

  double get suggested => rates[1];
}

/// What the listener picked for the video; remembered for the next one.
class StoryVideoChoice {
  final StoryVideoSize size;
  final double mbps;

  /// Cut between slides into parts short enough for a status.
  final bool parts;

  /// Seconds the whole story is fitted into, or null for its own length.
  final double? fit;
  const StoryVideoChoice(this.size, this.mbps, {this.parts = false, this.fit = 90});

  /// The lengths offered, in seconds.
  static const fits = [60.0, 90.0, 120.0];

  static const _soundMbps = 0.16;

  /// The most the files come to, in MB.
  double megabytes(double seconds) => (mbps + _soundMbps) * seconds / 8;

  static Future<StoryVideoChoice> last() async {
    final prefs = await SharedPreferences.getInstance();
    final size = StoryVideoSize.values
            .where((v) => v.name == prefs.getString('story_video_size'))
            .firstOrNull ??
        StoryVideoSize.p1080;
    final mbps = prefs.getDouble('story_video_mbps');
    return StoryVideoChoice(
      size,
      size.rates.contains(mbps) ? mbps! : size.suggested,
      parts: prefs.getBool('story_video_parts') ?? false,
      // 0 is the story's own length.
      fit: switch (prefs.getDouble('story_video_fit')) {
        null => 90,
        0 => null,
        final v => v,
      },
    );
  }

  Future<void> remember() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('story_video_size', size.name);
    await prefs.setDouble('story_video_mbps', mbps);
    await prefs.setBool('story_video_parts', parts);
    await prefs.setDouble('story_video_fit', fit ?? 0);
  }
}

/// The song could not be read, and the story's video is never silent.
class StorySoundMissing implements Exception {
  const StorySoundMissing();
}

/// Turns the Stats story into files to send: each slide as a picture, or the
/// whole of it as a video with the song that is playing.
class StoryExport {
  static const _channel =
      MethodChannel('com.benjamindarko.monochrome/story_video');

  static const pictureSize = ui.Size(1080, 1920);
  static const fps = 30;

  /// A status holds a minute.
  static const partSeconds = 59.0;
  static const _endHold = 5.0;

  /// A little less than on screen: there is no hand to turn the page.
  static const _dwell = 9.0;

  /// Longer than any frame takes: the film has stopped.
  static const _stuck = Duration(seconds: 20);

  final StoryScript script;
  final Map<String, ui.Image> covers;
  final int seed;
  const StoryExport(this.script, this.covers, this.seed);

  static Future<void> keepAwake(bool on) async {
    try {
      await _channel.invokeMethod('keepAwake', on);
    } catch (_) {}
  }

  static Future<Directory> _folder() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/zyp_story');
    await dir.create(recursive: true);
    return dir;
  }

  /// The slides at [which] as pictures; the ending is the last index.
  Future<List<String>> pictures(Iterable<int> which) async {
    final film = storyFilmForFile(
        script: script, size: pictureSize, covers: covers, seed: seed);
    final dir = await _folder();
    final paths = <String>[];
    for (final i in which) {
      final image = await film.render(StoryClock.still(script.beats.length, i));
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('${dir.path}/zyp_story_${i + 1}.png');
        await file.writeAsBytes(png!.buffer.asUint8List());
        paths.add(file.path);
      } finally {
        image.dispose();
      }
    }
    return paths;
  }

  StoryClock _clock(double beat) =>
      StoryClock(script.beats.length, dwell: _dwell, beat: beat);

  /// The story's own length, at the pace it is read on screen.
  double get seconds => _clock(1).length(_endHold);

  /// How much faster than its own pace the story plays to fit in [fit]
  /// seconds. Never slower.
  double speedFor(double? fit) => fit == null ? 1 : max(1, seconds / fit);

  /// How long the video is when fitted into [fit] seconds.
  double secondsFor(double? fit) => seconds / speedFor(fit);

  /// The frame each file starts on, and the frame after the last.
  List<int> cuts({required bool parts, double? fit}) {
    final clock = _clock(1);
    final speed = speedFor(fit);
    final total = (clock.length(_endHold) / speed * fps).round();
    final cuts = [0];
    if (parts) {
      final most = (partSeconds * fps).floor();
      var arrived = 0; // the frame the slide on screen came in on
      var index = 0;
      for (var f = 1; f < total; f++) {
        clock.advance(speed / fps);
        if (clock.index != index && clock.index < clock.rooms) {
          index = clock.index;
          if (f - cuts.last > most) cuts.add(arrived);
          arrived = f;
        }
      }
      if (total - cuts.last > most && arrived > cuts.last) cuts.add(arrived);
    }
    return cuts..add(total);
  }

  /// The sizes this phone can make.
  static Future<List<StoryVideoSize>> sizes() async {
    final out = <StoryVideoSize>[];
    for (final v in StoryVideoSize.values) {
      final ok = await _channel.invokeMethod<bool>('canMake',
          {'width': v.width, 'height': v.height, 'fps': fps});
      if (ok == true) out.add(v);
    }
    return out;
  }

  /// The story as an mp4, or several, with the song at [audio] behind it from
  /// [audioFrom] seconds in. Null when [cancelled] turns true on the way;
  /// throws [StorySoundMissing] when the song can't be read.
  Future<List<String>?> video({
    required StoryVideoChoice choice,
    required double beat,
    required void Function(double done) onProgress,
    required bool Function() cancelled,
    required String audio,
    double audioFrom = 0,
  }) async {
    final w = choice.size.width, h = choice.size.height;
    final at = cuts(parts: choice.parts, fit: choice.fit);
    final dir = await _folder();
    final paths = <String>[];
    // The player may move or drop its own file before the last part is made.
    final sound = File('${dir.path}/sound');
    try {
      await File(audio).copy(sound.path);
      final art = <String, Uint8List>{};
      for (final e in covers.entries) {
        final png = await e.value.toByteData(format: ui.ImageByteFormat.png);
        if (png != null) art[e.key] = png.buffer.asUint8List();
      }
      await _channel.invokeMethod('open', {
        'width': w,
        'height': h,
        'fps': fps,
        'dwell': _dwell,
        'speed': speedFor(choice.fit),
        'beat': beat,
        'seed': seed,
        'covers': art,
        'script': StoryWire.pack(script),
      }).timeout(_stuck);
      for (var part = 0; part < at.length - 1; part++) {
        final from = at[part], to = at[part + 1];
        final last = part == at.length - 2;
        final path = at.length == 2
            ? '${dir.path}/zyp_story.mp4'
            : '${dir.path}/zyp_story_${part + 1}.mp4';
        final heard = await _channel.invokeMethod<bool>('start', {
          'path': path,
          'width': w,
          'height': h,
          'fps': fps,
          'bitrate': (choice.mbps * 1e6).round(),
          'audio': sound.path,
          'audioFrom': audioFrom + from / fps,
          'seconds': (to - from) / fps,
          'fadeOut': last ? 2.0 : 0.4,
        });
        if (heard != true) throw const StorySoundMissing();
        // One frame is drawn while the one before it is encoded.
        final ahead = Queue<Future<void>>();
        for (var f = from; f < to; f++) {
          if (cancelled()) return null;
          final next = _channel.invokeMethod<void>('frame').timeout(_stuck);
          // A failure is thrown where it is awaited, below.
          next.ignore();
          ahead.add(next);
          if (ahead.length > 1) {
            await ahead.removeFirst();
            onProgress(f / at.last);
          }
        }
        while (ahead.isNotEmpty) {
          await ahead.removeFirst();
        }
        await _channel.invokeMethod('finish');
        paths.add(path);
      }
      return paths;
    } finally {
      try {
        await _channel.invokeMethod('close');
      } catch (_) {}
      if (sound.existsSync()) sound.deleteSync();
    }
  }

  /// Copies a finished video to Movies/ZYP Music. False when this Android
  /// version doesn't allow it without asking.
  static Future<bool> saveToGallery(String path, String name) async =>
      await _channel.invokeMethod<bool>(
          'saveToGallery', {'path': path, 'name': name}) ??
      false;
}
