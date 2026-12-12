import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../data/datasources/remote/youtube_remote_datasource.dart';
import '../../presentation/providers/settings_provider.dart';
import '../../service/auth_service.dart';
import '../../service/listenbrainz_service.dart';
import 'settings_screen.dart';
import 'youtube_login_webview.dart';

/// The Accounts tab of Settings.
class AccountsSettings extends StatelessWidget {
  const AccountsSettings({super.key});

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: [
        SettingGroup(title: 'YouTube', child: YoutubeAccountRow()),
        SettingGroup(title: 'Scrobbling', child: ListenBrainzSettings()),
      ],
    );
  }
}

/// A connect or disconnect button at the end of a settings row.
class _AccountButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool primary;

  const _AccountButton(this.label, this.onPressed, {this.primary = true});

  @override
  Widget build(BuildContext context) {
    final shape = RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ZypRadius.control));
    const text = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    return primary
        ? FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: ZypColors.accent,
              foregroundColor: ZypColors.onAccent,
              minimumSize: const Size(0, 44),
              shape: shape,
              textStyle: text,
            ),
            child: Text(label),
          )
        : OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: ZypColors.text,
              side: const BorderSide(color: ZypColors.lineStrong),
              minimumSize: const Size(0, 44),
              shape: shape,
              textStyle: text,
            ),
            child: Text(label),
          );
  }
}

class YoutubeAccountRow extends StatefulWidget {
  const YoutubeAccountRow({super.key});

  @override
  State<YoutubeAccountRow> createState() => _YoutubeAccountRowState();
}

class _YoutubeAccountRowState extends State<YoutubeAccountRow> {
  bool? _signedIn;
  bool _expired = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// Shows what is saved at once, then asks YouTube whether it still works.
  Future<void> _load() async {
    var cookies = await _guarded(AuthService().getStoredCookies);
    cookies ??= const [];
    if (!mounted) return;
    final signedIn = AuthService.hasSigningCookie(cookies);
    setState(() {
      _signedIn = signedIn;
      _expired = false;
    });
    if (!signedIn) return;
    final check = await AuthService.checkSession(cookies);
    if (mounted && _signedIn == true) {
      setState(() => _expired = check == SessionCheck.signedOut);
    }
  }

  static Future<T?> _guarded<T>(Future<T> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  /// Songs and recommendations loaded from now on use the new sign-in. Not
  /// waited for: it needs the network.
  void _refreshClients() =>
      unawaited(YoutubeRemoteDataSource.instance?.refreshNetworkClientHeaders());

  Future<void> _signIn() async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const YoutubeLoginWebview()),
    );
    if (done != true) return;
    _refreshClients();
    if (!mounted) return;
    setState(() {
      _signedIn = true;
      _expired = false;
    });
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('Signed in to YouTube')));
  }

  Future<void> _signOut() async {
    await AuthService().clearCookies();
    _refreshClients();
    if (!mounted) return;
    setState(() {
      _signedIn = false;
      _expired = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _signedIn;
    return SettingRow(
      title: 'YouTube account',
      subtitle: switch ((signedIn, _expired)) {
        (null, _) => 'Checking…',
        (true, true) => 'Signed out by YouTube. Sign in again.',
        (true, false) => 'Signed in. Used to load songs and recommendations.',
        (false, _) =>
          'Optional. Uses your account to load songs and recommendations.',
      },
      right: signedIn == null
          ? null
          : signedIn && !_expired
              ? _AccountButton('Sign out', _signOut, primary: false)
              : _AccountButton('Sign in', _signIn),
    );
  }
}

class ListenBrainzSettings extends StatefulWidget {
  const ListenBrainzSettings({super.key});

  @override
  State<ListenBrainzSettings> createState() => _ListenBrainzSettingsState();
}

class _ListenBrainzSettingsState extends State<ListenBrainzSettings> {
  final _service = ListenBrainzService();
  bool _connected = false;
  int _waiting = 0;

  @override
  void initState() {
    super.initState();
    _service.addListener(_load);
    unawaited(_load());
  }

  @override
  void dispose() {
    _service.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    var connected = false;
    var waiting = 0;
    try {
      connected = await _service.hasToken();
      waiting = await _service.waitingCount();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _connected = connected;
      _waiting = waiting;
    });
  }

  Future<void> _connect() => showDialog<void>(
      context: context, builder: (_) => const _ListenBrainzDialog());

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final threshold = settings.scrobbleThreshold;
    final String status;
    if (!_connected) {
      status = 'Keeps a history of the songs you play on your '
          'listenbrainz.org profile.';
    } else if (_service.tokenRejected) {
      status = 'ListenBrainz no longer accepts your token. Connect again.';
    } else if (_waiting > 0) {
      status = 'Connected. $_waiting '
          '${_waiting == 1 ? 'song' : 'songs'} waiting to be sent.';
    } else {
      status = 'Connected. Songs you play are sent to your profile.';
    }
    return Column(
      children: [
        SettingRow(
          title: 'ListenBrainz',
          subtitle: status,
          right: _connected && !_service.tokenRejected
              ? _AccountButton('Disconnect', _service.clearToken,
                  primary: false)
              : _AccountButton('Connect', _connect),
        ),
        SettingSlider(
          title: 'Scrobble after',
          subtitle: _connected
              ? 'How much of a song you have to hear before it is sent. '
                  'Skipped parts don\'t count.'
              : 'Connect ListenBrainz to use this.',
          value: threshold.toDouble(),
          min: SettingsProvider.minScrobbleThreshold.toDouble(),
          max: SettingsProvider.maxScrobbleThreshold.toDouble(),
          divisions: (SettingsProvider.maxScrobbleThreshold -
                  SettingsProvider.minScrobbleThreshold) ~/
              5,
          label: '$threshold%',
          onChanged: _connected
              ? (v) => settings.setScrobbleThreshold(v.round())
              : null,
        ),
      ],
    );
  }
}

class _ListenBrainzDialog extends StatefulWidget {
  const _ListenBrainzDialog();

  @override
  State<_ListenBrainzDialog> createState() => _ListenBrainzDialogState();
}

class _ListenBrainzDialogState extends State<_ListenBrainzDialog> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final token = _controller.text.trim();
    if (token.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final check = await ListenBrainzService().verifyToken(token);
    String? error = switch (check) {
      TokenCheck.valid => null,
      TokenCheck.invalid => 'ListenBrainz does not know this token.',
      TokenCheck.unreachable => 'ListenBrainz could not be reached. Try again.',
    };
    if (error == null) {
      try {
        await ListenBrainzService().setToken(token);
        if (mounted) Navigator.pop(context);
        return;
      } catch (_) {
        error = 'The token could not be saved.';
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: ZypColors.panel,
      title: const Text('Connect ListenBrainz',
          style: TextStyle(color: ZypColors.text, fontSize: 18)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Copy the user token from your ListenBrainz settings page and '
              'paste it here.',
              style: TextStyle(color: ZypColors.text2, fontSize: 14),
            ),
            TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => launchUrl(
                Uri.https('listenbrainz.org', '/settings/'),
                mode: LaunchMode.externalApplication,
              ),
              child: const Text('Open listenbrainz.org'),
            ),
            TextField(
              controller: _controller,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(color: ZypColors.text),
              decoration: InputDecoration(
                labelText: 'User token',
                errorText: _error,
                errorMaxLines: 3,
                filled: true,
                fillColor: ZypColors.raised2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel', style: TextStyle(color: ZypColors.text2)),
        ),
        TextButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Checking…' : 'Connect'),
        ),
      ],
    );
  }
}
