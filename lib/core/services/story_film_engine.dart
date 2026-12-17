import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../ui/motion/story_films.dart';
import '../../ui/motion/thread_film.dart';
import 'story_wire.dart';

/// Just enough of Flutter to take messages and draw when asked. No widgets,
/// so no frame is ever drawn that the video did not ask for.
class _FilmBinding extends BindingBase with SchedulerBinding, ServicesBinding {}

/// Where the second engine starts: it draws the story's film, one frame for
/// every 'next', onto the surface the video is made from (StoryVideo.kt).
@pragma('vm:entry-point')
Future<void> storyFilmMain() async {
  _FilmBinding();
  const channel = MethodChannel('com.benjamindarko.monochrome/story_film');
  final data = (await channel.invokeMethod<Map>('film'))!;

  final covers = <String, ui.Image>{};
  for (final e in (data['covers'] as Map).entries) {
    final codec = await ui.instantiateImageCodec(e.value as Uint8List);
    covers[e.key as String] = (await codec.getNextFrame()).image;
  }
  final size = ui.Size(
      (data['width'] as int).toDouble(), (data['height'] as int).toDouble());
  final script = StoryWire.unpack(data['script'] as Map);
  final film = storyFilmForFile(
      script: script, size: size, covers: covers, seed: data['seed'] as int);
  final clock = StoryClock(script.beats.length,
      dwell: data['dwell'] as double, beat: data['beat'] as double);
  // Faster than on screen when the story is fitted into a set length.
  final step = ((data['speed'] as num?)?.toDouble() ?? 1) / (data['fps'] as int);

  final view = ui.PlatformDispatcher.instance.views.first;
  while (view.physicalSize != size) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }

  var owed = 0;
  var odd = false;
  void draw(Duration _) {
    if (owed == 0) return;
    owed--;
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    film.paint(canvas, clock);
    clock.advance(step);
    // Two frames alike would only be shown once, and the encoder waits for
    // each. A corner pixel nobody can see change keeps them apart.
    odd = !odd;
    canvas.drawRect(const ui.Rect.fromLTWH(0, 0, 1, 1),
        ui.Paint()..color = ui.Color(odd ? 0x01000000 : 0x02000000));
    final picture = rec.endRecording();
    final scene =
        (ui.SceneBuilder()..addPicture(ui.Offset.zero, picture)).build();
    view.render(scene);
    scene.dispose();
    picture.dispose();
    if (owed > 0) SchedulerBinding.instance.scheduleFrameCallback(draw);
  }

  channel.setMethodCallHandler((call) async {
    if (call.method != 'next') return;
    owed++;
    if (owed == 1) SchedulerBinding.instance.scheduleFrameCallback(draw);
  });
  await channel.invokeMethod('ready');
}
