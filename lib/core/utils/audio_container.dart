import 'dart:io';

/// The file extension that matches what is actually in [file], or null when
/// the container is not recognised.
Future<String?> audioFileExtension(File file) async {
  final head = <int>[];
  await for (final chunk in file.openRead(0, 12)) {
    head.addAll(chunk);
  }
  if (head.length < 4) return null;
  if (head[0] == 0x1A && head[1] == 0x45 && head[2] == 0xDF && head[3] == 0xA3) {
    return 'webm';
  }
  if (head.length >= 8 && String.fromCharCodes(head.sublist(4, 8)) == 'ftyp') {
    return 'm4a';
  }
  final tag = String.fromCharCodes(head.sublist(0, 4));
  if (tag == 'fLaC') return 'flac';
  if (tag == 'OggS') return 'ogg';
  if (tag.startsWith('ID3') || (head[0] == 0xFF && head[1] & 0xE0 == 0xE0)) {
    return 'mp3';
  }
  return null;
}
