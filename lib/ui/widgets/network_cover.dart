import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../../core/services/cover_cache.dart';

/// A cover from the internet or the phone. One that fails because there is
/// no internet loads by itself once there is.
class NetworkCover extends StatefulWidget {
  const NetworkCover({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit,
    this.placeholder,
    this.errorWidget,
  });

  final String imageUrl;
  final double? width;
  final double? height;
  final BoxFit? fit;
  final PlaceholderWidgetBuilder? placeholder;
  final LoadingErrorWidgetBuilder? errorWidget;

  @override
  State<NetworkCover> createState() => _NetworkCoverState();
}

class _NetworkCoverState extends State<NetworkCover> {
  int _tries = 0;
  bool _waiting = false;

  void _waitForInternet() {
    if (_waiting) return;
    _waiting = true;
    CoverCache.instance.reconnect.waitFor(widget.imageUrl, _reload);
  }

  void _stopWaiting() {
    if (!_waiting) return;
    _waiting = false;
    CoverCache.instance.reconnect.removeListener(_reload);
  }

  void _reload() {
    _stopWaiting();
    setState(() => _tries++);
  }

  @override
  void dispose() {
    _stopWaiting();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      key: ValueKey(_tries),
      imageUrl: widget.imageUrl,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      placeholder: widget.placeholder,
      errorWidget: (context, url, error) {
        if (CoverReconnect.isNoInternet(error)) _waitForInternet();
        return widget.errorWidget?.call(context, url, error) ??
            SizedBox(width: widget.width, height: widget.height);
      },
    );
  }
}
