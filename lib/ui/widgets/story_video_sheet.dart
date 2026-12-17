import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../core/services/story_export.dart';
import '../../core/theme/app_theme.dart';

/// Picks how the story's video is made: size, bitrate, how long, and one
/// file or several short ones. Pops with the choice.
class StoryVideoSheet extends StatefulWidget {
  final List<StoryVideoSize> sizes;
  final StoryVideoChoice first;
  final StoryExport export;

  /// The song that will be heard.
  final String? song;

  const StoryVideoSheet({
    super.key,
    required this.sizes,
    required this.first,
    required this.export,
    this.song,
  });

  @override
  State<StoryVideoSheet> createState() => _StoryVideoSheetState();
}

class _StoryVideoSheetState extends State<StoryVideoSheet> {
  late StoryVideoSize _size = widget.sizes.contains(widget.first.size)
      ? widget.first.size
      : widget.sizes.last;
  late double _mbps = _size.rates.contains(widget.first.mbps)
      ? widget.first.mbps
      : _size.suggested;
  late bool _parts = widget.first.parts;

  /// Only lengths shorter than the story's own are offered.
  late final List<double> _fits = [
    for (final f in StoryVideoChoice.fits)
      if (f < widget.export.seconds - 1) f,
  ];
  late double? _fit = _fits.contains(widget.first.fit) ? widget.first.fit : null;

  int get _partCount => widget.export.cuts(parts: true, fit: _fit).length - 1;
  double get _seconds => widget.export.secondsFor(_fit);

  StoryVideoChoice get _choice =>
      StoryVideoChoice(_size, _mbps, parts: _parts && _partCount > 1, fit: _fit);

  static String _rate(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : '$v';

  static String _length(double s) {
    final t = s.round();
    return '${t ~/ 60}:${(t % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final mb = _choice.megabytes(_seconds);
    final slides = widget.export.script.beats.length + 1;
    final perSlide = (_seconds / slides).round();
    final size = mb >= 1000
        ? '${(mb / 1000).toStringAsFixed(1)} GB'
        : '${mb.round()} MB';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Make a video',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            if (widget.song != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(PhosphorIconsRegular.musicNotes,
                      size: 16, color: ZypColors.text2),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('With ${widget.song}, from where it is now',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, color: ZypColors.text2)),
                  ),
                ],
              ),
            ],
            _title('Resolution'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final v in widget.sizes.reversed)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(v.label),
                    selected: v == _size,
                    onSelected: (_) => setState(() {
                      _size = v;
                      _mbps = v.suggested;
                    }),
                  ),
              ],
            ),
            _title('Bitrate, Mbps'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final v in _size.rates)
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(_rate(v)),
                    selected: v == _mbps,
                    onSelected: (_) => setState(() => _mbps = v),
                  ),
              ],
            ),
            _title('Length'),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final f in [..._fits, null])
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text(f == null
                        ? 'Full, ${_length(widget.export.seconds)}'
                        : _length(f)),
                    selected: f == _fit,
                    onSelected: (_) => setState(() => _fit = f),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _fit == null
                  ? 'At the pace you watch it, about $perSlide seconds a slide.'
                  : 'Played faster to fit: about $perSlide seconds a slide.',
              style: const TextStyle(fontSize: 13, color: ZypColors.text2),
            ),
            if (_partCount > 1) ...[
              _title('Files'),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  ChoiceChip(
                    showCheckmark: false,
                    label: const Text('One video'),
                    selected: !_parts,
                    onSelected: (_) => setState(() => _parts = false),
                  ),
                  ChoiceChip(
                    showCheckmark: false,
                    label: Text('$_partCount parts for a status'),
                    selected: _parts,
                    onSelected: (_) => setState(() => _parts = true),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 20),
            Text(
              '${_length(_seconds)} in all, up to $size.'
              '${_size.height > 1920 ? ' This size takes a while to make.' : ''}',
              style: const TextStyle(fontSize: 14, color: ZypColors.text2),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(context, _choice),
              child: const Text('Make video'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _title(String text) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Text(text,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
      );
}
