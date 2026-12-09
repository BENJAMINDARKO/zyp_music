import 'package:zyp_music/core/utils/app_logger.dart';
import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// An off-screen WebView used only to run JavaScript. The page is blank, is
/// given the YouTube origin, and cannot load anything from the network.
class JsSandbox {
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  HeadlessInAppWebView? _view;
  InAppWebViewController? _controller;
  bool _dead = false;

  /// False once the page has crashed or been closed.
  bool get isAlive => _controller != null && !_dead;

  Future<void> start() async {
    final ready = Completer<void>();
    final view = HeadlessInAppWebView(
      initialData: InAppWebViewInitialData(
        data: '<!DOCTYPE html><html><head><title></title></head>'
            '<body></body></html>',
        baseUrl: WebUri('https://www.youtube.com'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        blockNetworkLoads: true,
        domStorageEnabled: true,
        userAgent: _userAgent,
      ),
      onLoadStop: (controller, _) {
        _controller = controller;
        if (!ready.isCompleted) ready.complete();
      },
      onRenderProcessGone: (_, _) {
        _dead = true;
      },
    );
    _view = view;
    await view.run();
    await ready.future.timeout(const Duration(seconds: 15));
  }

  /// Runs [body] as the body of an async function and returns what it
  /// returns. [arguments] are visible to the body as local variables.
  Future<dynamic> call(
    String body, {
    Map<String, dynamic> arguments = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final controller = _controller;
    if (controller == null || _dead) throw StateError('sandbox is closed');
    final result = await controller
        .callAsyncJavaScript(functionBody: body, arguments: arguments)
        .timeout(timeout);
    if (result == null) throw StateError('no result from sandbox');
    if (result.error != null) throw StateError(result.error!);
    return result.value;
  }

  Future<void> close() async {
    _dead = true;
    _controller = null;
    final view = _view;
    _view = null;
    try {
      await view?.dispose();
    } catch (e) {
      AppLogger.log('Ignored error at js_sandbox:70: $e', name: 'Ignored');
    }
  }
}
