import 'package:zyp_music/core/theme/app_theme.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import '../../core/services/hybrid_cache_service.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/download_provider.dart';
import '../../presentation/providers/playlist_provider.dart';

/// Reactive album download control. Aggregate state is derived from the
/// per-track Hive entries inside [HybridCacheService] AND the SQLite
/// permanent library mirror (spec §5 dual-source check).
///
/// State machine (spec §2 applied at album granularity):
/// - idle    -> at least one track is not in Hive AND not in SQLite
///              -> idle icon
/// - caching -> a playlist-level download is in flight (byte stream active)
///              OR any per-track `_activeCaching` flag is set -> spinner
/// - success -> every track is in Hive (or playlist is fully downloaded)
///              **OR** every track is in the SQLite library
///              -> static checkmark
class AlbumDownloadIcon extends StatefulWidget {
  final Album album;
  final double size;

  const AlbumDownloadIcon({super.key, required this.album, this.size = 24.0});

  @override
  State<AlbumDownloadIcon> createState() => _AlbumDownloadIconState();
}

class _AlbumDownloadIconState extends State<AlbumDownloadIcon> {
  StreamSubscription<CachedStateEvent>? _stateSub;
  List<String> _lastTrackIds = const <String>[];

  @override
  void initState() {
    super.initState();
    _bindStream();
  }

  @override
  void didUpdateWidget(covariant AlbumDownloadIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    final currentIds = widget.album.tracks.map((t) => t.id).toList();
    if (!_listEquals(currentIds, _lastTrackIds)) {
      _bindStream();
    }
  }

  void _bindStream() {
    _stateSub?.cancel();
    _lastTrackIds = widget.album.tracks.map((t) => t.id).toList();
    final cache = context.read<HybridCacheService>();
    _stateSub = cache.stateStream.listen((event) {
      if (!mounted) return;
      // Rebuild on any per-track transition that affects this album.
      if (!_lastTrackIds.contains(event.trackId)) return;
      setState(() {});
    });
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    super.dispose();
  }

  /// Spec §5: a single track is "satisfied" if it is in the Hive
  /// transient box OR in the SQLite permanent library. Used by the
  /// aggregate success check below.
  bool _isTrackSatisfied(Track t, HybridCacheService hybridCache) {
    if (hybridCache.isCached(t.id)) return true;
    if (hybridCache.isDownloadedInSqlite(t.id)) return true;
    return false;
  }

  CachedState _aggregateState(
    BuildContext context,
    DownloadProvider downloadProvider,
    HybridCacheService hybridCache,
  ) {
    if (downloadProvider.isDownloadingPlaylist(widget.album.id)) {
      return CachedState.caching;
    }
    if (widget.album.tracks.isNotEmpty &&
        widget.album.tracks.every((Track t) => _isTrackSatisfied(t, hybridCache))) {
      return CachedState.success;
    }
    if (widget.album.tracks
        .any((Track t) => hybridCache.isActivelyCaching(t.id))) {
      return CachedState.caching;
    }
    return CachedState.idle;
  }

  void _onTap(BuildContext context) {
    final downloadProvider = context.read<DownloadProvider>();
    final hybridCache = context.read<HybridCacheService>();
    final state = _aggregateState(context, downloadProvider, hybridCache);
    if (state != CachedState.idle) return;
    final playlistProvider = context.read<PlaylistProvider>();
    downloadProvider.downloadAlbum(widget.album, playlistProvider);
  }

  @override
  Widget build(BuildContext context) {
    return Consumer2<DownloadProvider, HybridCacheService>(
      builder: (context, downloadProvider, hybridCache, _) {
        final state = _aggregateState(context, downloadProvider, hybridCache);
        final isFullyDownloaded =
            downloadProvider.isPlaylistFullyDownloaded(widget.album.id);

        Widget icon;
        switch (state) {
          case CachedState.caching:
            icon = SizedBox(
              width: widget.size,
              height: widget.size,
              child: const CircularProgressIndicator(
                strokeWidth: 2,
                color: ZypColors.accent,
              ),
            );
            break;
          case CachedState.success:
            icon = Icon(
              isFullyDownloaded ? PhosphorIconsFill.checkCircle : PhosphorIconsFill.checkCircle,
              color: ZypColors.liveText,
              size: widget.size,
            );
            break;
          case CachedState.idle:
            icon = Icon(
              PhosphorIconsRegular.downloadSimple,
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.54),
              size: widget.size,
            );
            break;
          case CachedState.removed:
            // Album-level eviction collapses to the idle /
            // tap-to-download affordance so the user can re-download
            // the album in one tap. Same glyph as `idle` — kept
            // separate so future tweaks (e.g. an undo snackbar) can
            // branch on it without re-deriving intent from the icon
            // widget.
            icon = Icon(
              PhosphorIconsRegular.downloadSimple,
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.54),
              size: widget.size,
            );
            break;
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _onTap(context),
          child: Padding(
            padding: const EdgeInsets.all(4.0),
            child: icon,
          ),
        );
      },
    );
  }
}
