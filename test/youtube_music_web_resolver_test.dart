import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/youtube_web/web_po_token_service.dart';
import 'package:zyp_music/data/datasources/remote/youtube_music_web_resolver.dart';

void main() {
  group('challenge parsing', () {
    final plain = [
      'msg',
      [null, 'interpreter();'],
      null,
      'hash',
      'program',
      'vmName',
      null,
      'blob',
    ];

    test('reads a plain challenge', () {
      final parsed = WebPoTokenService.parseChallenge(jsonEncode([plain]));
      expect(parsed, {
        'interpreter': 'interpreter();',
        'program': 'program',
        'globalName': 'vmName',
      });
    });

    test('reads a scrambled challenge', () {
      final scrambled = base64.encode(
        utf8.encode(jsonEncode(plain)).map((b) => (b - 97) & 0xFF).toList(),
      );
      final parsed =
          WebPoTokenService.parseChallenge(jsonEncode([null, scrambled]));
      expect(parsed['program'], 'program');
      expect(parsed['globalName'], 'vmName');
    });

    test('rejects a challenge with no interpreter', () {
      final broken = List.of(plain)..[1] = null;
      expect(
        () => WebPoTokenService.parseChallenge(jsonEncode([broken])),
        throwsFormatException,
      );
    });

    test('reads the integrity token and its lifetime', () {
      final parsed = WebPoTokenService.parseIntegrityToken(
        jsonEncode(['AQID-_8.', 43200, 100]),
      );
      expect(parsed.token, [1, 2, 3, 251, 255]);
      expect(parsed.lifetimeSeconds, 43200);
    });
  });

  group('format choice', () {
    final formats = [
      {'mimeType': 'video/mp4', 'bitrate': 900000, 'url': 'v'},
      {'mimeType': 'audio/mp4; codecs="mp4a"', 'bitrate': 130000, 'url': 'm4a'},
      {'mimeType': 'audio/webm; codecs="opus"', 'bitrate': 50000, 'url': 'lo'},
      {
        'mimeType': 'audio/webm; codecs="opus"',
        'bitrate': 160000,
        'signatureCipher': 's=abc&sp=sig&url=https%3A%2F%2Fh%2Fv%3Fn%3Dq',
      },
      {
        'mimeType': 'audio/webm; codecs="opus"',
        'bitrate': 170000,
        'url': 'dub',
        'audioTrack': {'audioIsDefault': false},
      },
    ];

    test('takes the highest bitrate original audio', () {
      final f = YoutubeMusicWebResolver.pickFormat(formats)!;
      expect(f['bitrate'], 160000);
    });

    test('honours the container and quality preferences', () {
      expect(
        YoutubeMusicWebResolver.pickFormat(formats, formatPref: 'm4a')!['url'],
        'm4a',
      );
      expect(
        YoutubeMusicWebResolver.pickFormat(formats, qualityPref: 'yt48')!['url'],
        'lo',
      );
    });

    test('returns nothing when there is no audio', () {
      expect(YoutubeMusicWebResolver.pickFormat([formats.first]), isNull);
    });
  });

  group('stream URL assembly', () {
    test('decodes a ciphered URL and adds the token', () {
      final parts = YoutubeMusicWebResolver.splitFormatUrl({
        'signatureCipher':
            's=abc&sp=sig&url=https%3A%2F%2Fhost%2Fplay%3Fn%3Dslow%26id%3D1',
      })!;
      expect(parts.signature, 'abc');
      expect(parts.signatureParam, 'sig');

      final url = YoutubeMusicWebResolver.assembleUrl(
        parts,
        solvedSignature: 'SIG',
        solvedThrottle: 'fast',
        token: 'tok',
      )!;
      final q = Uri.parse(url).queryParameters;
      expect(q, {'n': 'fast', 'id': '1', 'sig': 'SIG', 'pot': 'tok'});
    });

    test('refuses to build a URL with an undecoded value', () {
      final ciphered = YoutubeMusicWebResolver.splitFormatUrl({
        'signatureCipher': 's=abc&url=https%3A%2F%2Fhost%2Fplay%3Fid%3D1',
      })!;
      expect(YoutubeMusicWebResolver.assembleUrl(ciphered), isNull);

      final plain = YoutubeMusicWebResolver.splitFormatUrl(
        {'url': 'https://host/play?n=slow'},
      )!;
      expect(YoutubeMusicWebResolver.assembleUrl(plain), isNull);
    });

    test('leaves a plain URL with no throttle value alone', () {
      final plain = YoutubeMusicWebResolver.splitFormatUrl(
        {'url': 'https://host/play?id=1'},
      )!;
      expect(YoutubeMusicWebResolver.assembleUrl(plain), 'https://host/play?id=1');
    });
  });

  test('sign-in authorization is the timestamp and its SHA-1 hash', () {
    expect(
      YoutubeMusicWebResolver.sapisidAuthorization(
          'abc', 'https://o', 1700000000),
      'SAPISIDHASH 1700000000_0990a53dd835c1cc77bc3fa609a2c4422ac57514',
    );
  });
}
