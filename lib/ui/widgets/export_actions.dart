import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../domain/entities/album.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/download_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../service/download_service.dart';

/// Exports to the user's folder and says how it went. The message still
/// appears when the sheet or screen that started the export has closed.
abstract final class ExportActions {
  static Future<void> track(BuildContext context, Track track) => _run(
      context, context.read<DownloadProvider>().exportTrack(track));

  static Future<void> album(BuildContext context, Album album) => _run(
      context,
      context.read<DownloadProvider>().exportAlbum(album,
          load: context.read<PlaylistProvider>().getAlbum));

  static Future<void> playlist(BuildContext context, Playlist playlist) => _run(
      context, context.read<DownloadProvider>().exportPlaylist(playlist));

  static Future<void> _run(
      BuildContext context, Future<ExportResult> export) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Exporting…')));
    final result = await export;
    if (messenger == null || !messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(result.message)));
  }
}
