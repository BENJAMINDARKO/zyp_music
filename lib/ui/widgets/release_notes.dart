import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Release notes from GitHub, with headings, bullets and bold text drawn
/// instead of their Markdown signs.
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.text, {super.key});

  final String text;

  static final _heading = RegExp(r'^#{1,6}\s+(.*?)\s*#*$');
  static final _bullet = RegExp(r'^\s*[-*+•]\s+(.*)$');
  static final _bold = RegExp(r'\*\*(.+?)\*\*|__(.+?)__');

  /// Links keep their words; code keeps its text.
  static String _plain(String s) => s
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'`|\*\*|__'), '');

  static TextSpan _inline(String line) {
    final spans = <TextSpan>[];
    var from = 0;
    for (final m in _bold.allMatches(line)) {
      spans.add(TextSpan(text: _plain(line.substring(from, m.start))));
      spans.add(TextSpan(
        text: _plain(m[1] ?? m[2]!),
        style: const TextStyle(
            color: ZypColors.text, fontWeight: FontWeight.w600),
      ));
      from = m.end;
    }
    spans.add(TextSpan(text: _plain(line.substring(from))));
    return TextSpan(children: spans);
  }

  @override
  Widget build(BuildContext context) {
    const body = TextStyle(fontSize: 14, height: 1.4, color: ZypColors.text2);
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trimRight(),
    ];
    final children = <Widget>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final bullet = _bullet.firstMatch(line);
      final heading = _heading.firstMatch(line)?.group(1) ??
          // Notes are published without signs: there, a line above a list
          // is its heading.
          (bullet == null &&
                  i + 1 < lines.length &&
                  _bullet.hasMatch(lines[i + 1])
              ? line
              : null);
      if (heading != null) {
        children.add(Padding(
          padding: EdgeInsets.only(top: children.isEmpty ? 0 : 12, bottom: 4),
          child: Semantics(
            header: true,
            child: Text(
              _plain(heading),
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ZypColors.text,
              ),
            ),
          ),
        ));
      } else if (bullet != null) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const ExcludeSemantics(child: Text('•  ', style: body)),
              Expanded(child: Text.rich(_inline(bullet[1]!), style: body)),
            ],
          ),
        ));
      } else {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text.rich(_inline(line), style: body),
        ));
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}
