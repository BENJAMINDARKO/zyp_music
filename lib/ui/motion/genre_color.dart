import 'package:flutter/material.dart';

/// Hues by genre family, so neighbours in sound are neighbours in colour.
const _families = <(double, List<String>)>[
  (265, [
      'amapiano', 'house', 'gqom', 'techno', 'edm', 'electronic', 'dance',
      'kwaito', 'afro house', 'disco', 'trance', 'dubstep', 'drum and bass',
  ]),
  (8, [
      'hip hop', 'hip-hop', 'rap', 'drill', 'trap', 'rock', 'metal', 'punk',
      'grime', 'asakaa', 'afro-trap', 'afrotrap', 'hiplife',
  ]),
  (165, [
      'highlife', 'palm', 'reggae', 'soukous', 'rumba', 'juju', 'fuji',
      'apala', 'mbalax', 'benga', 'bongo', 'kizomba', 'zouk', 'coupé',
  ]),
  (32, [
      'afrobeat', 'afropop', 'afro pop', 'afro-pop', 'afrobeats', 'pop',
      'dancehall', 'reggaeton', 'latin', 'k-pop', 'afro fusion', 'alté',
  ]),
  (210, [
      'r&b', 'rnb', 'soul', 'jazz', 'blues', 'neo', 'lofi', 'lo-fi',
      'ambient', 'classical', 'chill', 'indie', 'funk',
  ]),
  (320, [
      'gospel', 'worship', 'christian', 'folk', 'country', 'acoustic',
      'singer-songwriter', 'choral', 'spiritual',
  ]),
];

/// The colour a genre has everywhere in Stats. The listener's [seed] nudges
/// it, so two people with the same genres don't get the same picture.
Color colorOfGenre(String genre, {int seed = 0}) {
  final g = genre.toLowerCase();
  final hue = _families
          .where((f) => f.$2.any(g.contains))
          .map((f) => f.$1)
          .firstOrNull ??
      // Unknown genres still get a colour of their own.
      (g.codeUnits.fold<int>(0, (h, c) => h * 7 + c) % 360).toDouble();
  final shift = (seed % 41) - 20;
  return HSLColor.fromAHSL(1, (hue + shift) % 360, 0.725, 0.55).toColor();
}
