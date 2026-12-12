import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/navigation/navigator_key.dart';
import '../../core/utils/app_logger.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../screens/album_screen.dart';

/// Opens the album [track] is on, or says why it can't.
Future<void> openAlbumOf(BuildContext context, Track track) async {
  // Taken now: the widget that was tapped may be gone once the search is done.
  final navigator = Navigator.maybeOf(context) ?? navigatorKey.currentState;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final provider = context.read<PlaylistProvider>();

  void say(String text) => messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  final known = track.albumId;
  String? id = known != null && known.isNotEmpty ? known : null;
  if (id == null) {
    say('Finding the album…');
    try {
      id = await provider.findAlbumId(track);
    } catch (e) {
      AppLogger.warning('Album lookup failed: $e', name: 'Album');
      say('Couldn\'t look up the album. Check your connection.');
      return;
    }
    if (id == null) {
      say('No album found for ${track.title}');
      return;
    }
    messenger?.hideCurrentSnackBar();
  }
  if (navigator == null || !navigator.mounted) return;
  navigator.push(
    MaterialPageRoute(builder: (_) => AlbumScreen(albumId: id!)),
  );
}
