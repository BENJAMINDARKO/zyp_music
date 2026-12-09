import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'package:youtube_explode_dart/js_challenge.dart';

import 'js_sandbox.dart';

/// Decodes the signature and throttling parameters of web stream URLs by
/// running the solver modules against YouTube's player script in an
/// off-screen WebView.
class WebViewChallengeSolver extends BaseEJSSolver {
  WebViewChallengeSolver._();
  static final WebViewChallengeSolver instance = WebViewChallengeSolver._();

  JsSandbox? _sandbox;
  Future<JsSandbox>? _starting;

  Future<JsSandbox> _ensureSandbox() {
    final sandbox = _sandbox;
    if (sandbox != null && sandbox.isAlive) return Future.value(sandbox);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  /// The solver expects a runtime with no page behind it: it replaces
  /// `location` and stubs `document`. In a page that would navigate away, so
  /// it runs in a worker, with the worker's own `location` and `navigator`
  /// hidden first.
  static const String _workerPrelude = '''
for (const name of ['location', 'navigator']) {
  try {
    Object.defineProperty(self, name,
        { value: undefined, writable: true, configurable: true });
  } catch (e) {}
}
''';

  static const String _workerHandler = '''
self.onmessage = function (message) {
  let out;
  try {
    out = { value: (0, eval)(message.data.code) };
  } catch (e) {
    out = { error: String(e && e.stack ? e.stack : e) };
  }
  self.postMessage({ id: message.data.id, out: out });
};
''';

  /// The solver release this app uses, pinned by checksum. The release that
  /// ships inside youtube_explode_dart no longer handles the current player.
  static const String _release =
      'https://github.com/yt-dlp/ejs/releases/download/0.9.0';
  static const Map<String, String> _moduleHashes = {
    'yt.solver.lib.min.js':
        'e6fe4b2737342acc9d89fa5f92d396327f70e4eb440502559dd10698db4eeb92',
    'yt.solver.core.min.js':
        '0d53402acfb7633a0cef0f7721a4c6afcaf535e69b9929b3735cd91d86b4d304',
  };

  static String? _modules;

  /// Downloads the two solver modules, checks them, and joins them into one
  /// script that leaves the solver callable as `jsc`.
  static Future<String> _loadModules() async {
    final cached = _modules;
    if (cached != null) return cached;
    final parts = <String>[];
    for (final entry in _moduleHashes.entries) {
      final resp = await http
          .get(Uri.parse('$_release/${entry.key}'))
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200 ||
          sha256.convert(resp.bodyBytes).toString() != entry.value) {
        throw StateError('solver module ${entry.key} failed its check');
      }
      parts.add(resp.body);
    }
    return _modules = '''
${parts[0]}
Object.assign(globalThis, lib);
globalThis.require = function (name) { return lib[name]; };
${parts[1]}
jsc = jsc.default;
''';
  }

  Future<JsSandbox> _start() async {
    await _sandbox?.close();
    _sandbox = null;
    final modules = await _loadModules();
    final sandbox = JsSandbox();
    try {
      await sandbox.start();
      await sandbox.call(
        '''
        const blob = new Blob([source], { type: 'text/javascript' });
        const worker = new Worker(URL.createObjectURL(blob));
        const pending = {};
        worker.onmessage = function (message) {
          const done = pending[message.data.id];
          delete pending[message.data.id];
          if (done) done(message.data.out);
        };
        worker.onerror = function (event) {
          for (const id of Object.keys(pending)) {
            pending[id]({ error: 'worker error: ' + event.message });
            delete pending[id];
          }
        };
        window.__zypSolve = function (code) {
          return new Promise(function (resolve) {
            const id = String(Math.random());
            pending[id] = resolve;
            worker.postMessage({ id: id, code: code });
          });
        };
        return true;
        ''',
        arguments: {'source': '$_workerPrelude\n$modules\n$_workerHandler'},
      );
    } catch (_) {
      await sandbox.close();
      rethrow;
    }
    return _sandbox = sandbox;
  }

  @override
  Future<String> executeJavaScript(String jsCode) async {
    final sandbox = await _ensureSandbox();
    final result = await sandbox.call(
      '''
      const out = await window.__zypSolve(code);
      if (out.error) throw new Error(out.error);
      return out.value;
      ''',
      arguments: {'code': jsCode},
      timeout: const Duration(seconds: 40),
    );
    if (result is! String) {
      throw StateError('solver returned no result');
    }
    return result;
  }

  @override
  void dispose() {
    unawaited(_sandbox?.close());
    _sandbox = null;
  }
}
