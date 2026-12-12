import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:zyp_music/core/theme/app_theme.dart';

import '../../service/auth/stored_cookie.dart';
import '../../service/auth_service.dart';

/// Signs in to YouTube on Google's own page. Pops `true` once a session has
/// been saved.
///
/// The page is never covered or blocked: anything the app has to say goes in
/// the bar underneath it.
class YoutubeLoginWebview extends StatefulWidget {
  const YoutubeLoginWebview({super.key});

  @override
  State<YoutubeLoginWebview> createState() => _YoutubeLoginWebviewState();
}

class _YoutubeLoginWebviewState extends State<YoutubeLoginWebview> {
  static final _signInUrl = Uri.https('accounts.google.com', '/ServiceLogin', {
    'service': 'youtube',
    'continue': 'https://music.youtube.com/',
  });

  InAppWebViewController? _controller;
  double _progress = 0;
  String? _message;
  bool _canRetry = false;
  bool _checking = false;
  bool _done = false;

  Future<List<StoredCookie>> _readCookies() async {
    final cookies = <Cookie>[];
    for (final host in const ['music.youtube.com', 'www.youtube.com']) {
      cookies.addAll(await CookieManager.instance()
          .getCookies(url: WebUri('https://$host/')));
    }
    return AuthService.fromWebView(cookies);
  }

  /// Runs on every page change; does something only once Google has handed
  /// over to YouTube with a session.
  Future<void> _onPage(String? url) async {
    if (_checking || _done || !AuthService.isSignedInLandingPage(url)) return;
    _checking = true;
    try {
      final cookies = await _readCookies();
      if (!AuthService.hasSigningCookie(cookies)) return;
      if (!mounted) return;
      setState(() {
        _message = 'Finishing sign-in…';
        _canRetry = false;
      });
      final result = await AuthService.checkSession(cookies);
      if (!mounted) return;
      if (result == SessionCheck.signedOut) {
        setState(() {
          _message = 'YouTube did not accept the sign-in.';
          _canRetry = true;
        });
        return;
      }
      await AuthService().saveCookies(cookies);
      _finish();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = 'The sign-in could not be saved.';
        _canRetry = true;
      });
    } finally {
      _checking = false;
    }
  }

  void _finish() {
    if (_done || !mounted) return;
    _done = true;
    Navigator.of(context).pop(true);
  }

  void _retry() {
    setState(() {
      _message = null;
      _canRetry = false;
    });
    _controller?.loadUrl(
        urlRequest: URLRequest(url: WebUri.uri(_signInUrl)));
  }

  Future<void> _paste() async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ZypColors.panel,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
      ),
      builder: (_) => const PasteSessionSheet(),
    );
    if (saved == true) _finish();
  }

  @override
  Widget build(BuildContext context) {
    final message = _message;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sign in to YouTube'),
        actions: [
          IconButton(
            tooltip: 'Paste a session instead',
            icon: const Icon(PhosphorIconsRegular.clipboardText),
            onPressed: _paste,
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: _progress < 1
              ? LinearProgressIndicator(
                  value: _progress == 0 ? null : _progress,
                  minHeight: 2,
                  color: ZypColors.accent,
                  backgroundColor: Colors.transparent,
                )
              : const SizedBox(height: 2),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri.uri(_signInUrl)),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  thirdPartyCookiesEnabled: true,
                  // With this on and no handler, the plugin reloads every
                  // step of the sign-in itself and loses form posts.
                  useShouldOverrideUrlLoading: false,
                ),
                onWebViewCreated: (c) => _controller = c,
                onProgressChanged: (_, p) {
                  if (mounted) setState(() => _progress = p / 100);
                },
                onLoadStop: (_, url) => _onPage(url?.toString()),
                onUpdateVisitedHistory: (_, url, __) => _onPage(url?.toString()),
                onReceivedError: (_, request, error) {
                  if (!mounted || request.isForMainFrame != true) return;
                  if (error.type == WebResourceErrorType.CANCELLED) return;
                  setState(() {
                    _message = 'The page could not be loaded. '
                        'Check your connection.';
                    _canRetry = true;
                  });
                },
              ),
            ),
            if (message != null)
              Container(
                width: double.infinity,
                color: ZypColors.panel,
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                constraints: const BoxConstraints(minHeight: 56),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(message,
                          style: const TextStyle(
                              color: ZypColors.text, fontSize: 14)),
                    ),
                    if (_canRetry)
                      TextButton(
                          onPressed: _retry, child: const Text('Try again')),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Takes a session copied from a browser. Pops `true` once it is saved.
class PasteSessionSheet extends StatefulWidget {
  const PasteSessionSheet({super.key});

  @override
  State<PasteSessionSheet> createState() => _PasteSessionSheetState();
}

class _PasteSessionSheetState extends State<PasteSessionSheet> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final raw = _controller.text.trim();
    if (raw.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      final cookies = AuthService.parsePasted(raw);
      if (!AuthService.hasSigningCookie(cookies)) {
        error = 'No YouTube sign-in found in that text. It has to include the '
            'SAPISID cookie.';
      } else {
        switch (await AuthService.checkSession(cookies)) {
          case SessionCheck.signedOut:
            error = 'YouTube says this session is signed out. Copy it again '
                'from a browser where you are signed in.';
          case SessionCheck.unknown:
            error = 'YouTube could not be reached to check this session.';
          case SessionCheck.signedIn:
            await AuthService().saveCookies(cookies);
            if (mounted) Navigator.of(context).pop(true);
            return;
        }
      }
    } on FormatException {
      error = 'That text could not be read.';
    } catch (_) {
      error = 'The session could not be saved.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Paste a session',
              style: TextStyle(
                  color: ZypColors.text,
                  fontSize: 18,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text(
            'On a computer, open music.youtube.com while signed in. In the '
            'developer tools, open Network, right-click the first request and '
            'choose Copy as cURL. Paste it here. The list from a cookie '
            'exporter works too.',
            style: TextStyle(color: ZypColors.text2, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            maxLines: 5,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(color: ZypColors.text, fontSize: 13),
            decoration: InputDecoration(
              labelText: 'Copied text',
              alignLabelWithHint: true,
              filled: true,
              fillColor: ZypColors.raised2,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!,
                style:
                    const TextStyle(color: ZypColors.liveText, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _submit,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: ZypColors.accent,
              foregroundColor: ZypColors.ground,
            ),
            child: Text(_busy ? 'Checking…' : 'Sign in'),
          ),
        ],
      ),
    );
  }
}
