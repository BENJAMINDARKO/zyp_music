import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../utils/app_logger.dart';
import 'js_sandbox.dart';

/// Mints the proof-of-origin tokens YouTube's web clients attach to player
/// and stream requests. It runs YouTube's own attestation program in an
/// off-screen WebView, exchanges the result for an integrity token, and then
/// mints one token per identifier (a visitor id or a video id).
class WebPoTokenService {
  WebPoTokenService._();
  static final WebPoTokenService instance = WebPoTokenService._();

  static const String _tag = 'WebPoTokenService';
  static const String _apiKey = 'AIzaSyDyT5W0Jh49F30Pqqtyfdf7pDLFKLJoAnw';
  static const String _requestKey = 'O43z0dpjhgX20SCx4KAo';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const Duration _failureBackoff = Duration(seconds: 60);

  JsSandbox? _sandbox;
  DateTime? _expiresAt;
  Future<JsSandbox>? _starting;
  DateTime? _lastFailure;
  final Map<String, String> _minted = {};

  /// A token bound to [identifier], or null if one cannot be made right now.
  Future<String?> mint(String identifier) async {
    final cached = _minted[identifier];
    if (cached != null && _isUsable) return cached;

    final failedAt = _lastFailure;
    if (failedAt != null &&
        DateTime.now().difference(failedAt) < _failureBackoff) {
      return null;
    }
    try {
      final sandbox = await _ensureSandbox();
      final out = await sandbox.call(
        '''
        const out = await window.__zypMint(new Uint8Array(bytes));
        if (!(out instanceof Uint8Array)) throw new Error('unexpected token');
        return Array.from(out);
        ''',
        arguments: {'bytes': utf8.encode(identifier)},
        timeout: const Duration(seconds: 15),
      );
      final token = base64Url.encode((out as List).cast<int>());
      _minted[identifier] = token;
      _lastFailure = null;
      return token;
    } catch (e) {
      AppLogger.log('Could not mint a token: $e', name: _tag);
      _lastFailure = DateTime.now();
      await _reset();
      return null;
    }
  }

  /// Drops every cached token so the next request mints fresh ones.
  Future<void> invalidate() async {
    _lastFailure = null;
    await _reset();
  }

  bool get _isUsable {
    final sandbox = _sandbox;
    final expires = _expiresAt;
    return sandbox != null &&
        sandbox.isAlive &&
        expires != null &&
        DateTime.now().isBefore(expires);
  }

  Future<JsSandbox> _ensureSandbox() {
    if (_isUsable) return Future.value(_sandbox!);
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<void> _reset() async {
    _minted.clear();
    _expiresAt = null;
    final old = _sandbox;
    _sandbox = null;
    await old?.close();
  }

  Future<JsSandbox> _start() async {
    await _reset();
    final sandbox = JsSandbox();
    try {
      await sandbox.start();

      final challenge = parseChallenge(
        await _post('Create', jsonEncode([_requestKey])),
      );
      final attestation = await sandbox.call(
        '''
        new Function(interpreter)();
        const vm = window[globalName];
        if (!vm || !vm.a) throw new Error('attestation VM not found');
        let snapshot = null;
        vm.a(program, function (asyncSnapshot) { snapshot = asyncSnapshot; },
            true, undefined, function () {}, [[], []]);
        for (let i = 0; i < 5000 && !snapshot; i++) {
          await new Promise(function (r) { setTimeout(r, 2); });
        }
        if (!snapshot) throw new Error('attestation VM did not start');
        window.__zypSignal = [];
        return await new Promise(function (resolve, reject) {
          try {
            snapshot(resolve, [undefined, undefined, window.__zypSignal, undefined]);
          } catch (e) { reject(e); }
        });
        ''',
        arguments: challenge,
        timeout: const Duration(seconds: 25),
      );

      final integrity = parseIntegrityToken(
        await _post('GenerateIT', jsonEncode([_requestKey, attestation])),
      );
      await sandbox.call(
        '''
        const getMinter = window.__zypSignal[0];
        if (typeof getMinter !== 'function') throw new Error('no minter');
        const mint = await getMinter(new Uint8Array(token));
        if (typeof mint !== 'function') throw new Error('minter not callable');
        window.__zypMint = mint;
        return true;
        ''',
        arguments: {'token': integrity.token},
      );

      _sandbox = sandbox;
      _expiresAt = DateTime.now()
          .add(Duration(seconds: integrity.lifetimeSeconds))
          .subtract(const Duration(minutes: 10));
      return sandbox;
    } catch (_) {
      await sandbox.close();
      rethrow;
    }
  }

  Future<String> _post(String method, String body) async {
    final resp = await http
        .post(
          Uri.parse('https://www.youtube.com/api/jnn/v1/$method'),
          headers: {
            'User-Agent': _userAgent,
            'Accept': 'application/json',
            'Content-Type': 'application/json+protobuf',
            'x-goog-api-key': _apiKey,
            'x-user-agent': 'grpc-web-javascript/0.1',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200 || resp.body.isEmpty) {
      throw StateError('attestation $method failed (${resp.statusCode})');
    }
    return resp.body;
  }

  /// Picks the interpreter script, program and VM name out of the challenge
  /// response, which is sometimes sent scrambled.
  @visibleForTesting
  static Map<String, dynamic> parseChallenge(String raw) {
    final outer = jsonDecode(raw) as List;
    final List data = outer.length > 1 && outer[1] is String
        ? jsonDecode(utf8.decode(
            _decodeBase64(outer[1] as String)
                .map((b) => (b + 97) & 0xFF)
                .toList(),
          )) as List
        : outer[0] as List;

    final scripts = data[1];
    String? interpreter;
    if (scripts is List) {
      for (final item in scripts) {
        if (interpreter == null && item is String) interpreter = item;
      }
    }
    if (interpreter == null) {
      throw const FormatException('challenge has no interpreter script');
    }
    return {
      'interpreter': interpreter,
      'program': data[4] as String,
      'globalName': data[5] as String,
    };
  }

  @visibleForTesting
  static ({List<int> token, int lifetimeSeconds}) parseIntegrityToken(
      String raw) {
    final data = jsonDecode(raw) as List;
    return (
      token: _decodeBase64(data[0] as String),
      lifetimeSeconds: (data[1] as num).toInt(),
    );
  }

  static List<int> _decodeBase64(String value) {
    final normal =
        value.replaceAll('-', '+').replaceAll('_', '/').replaceAll('.', '=');
    return base64.decode(base64.normalize(normal));
  }
}
