import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/services/genre_enrichment_service.dart';
import '../../core/services/listening_backup.dart';
import '../../core/services/listening_import.dart';
import '../../core/services/story_script.dart';
import '../../core/services/takeout_reader.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_logger.dart';
import '../../domain/entities/video.dart';

/// Brings YouTube Music plays from a Google Takeout file into Stats. The
/// file is read on this phone only; a preview shows what it holds before
/// anything is written.
abstract final class TakeoutImportFlow {
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _date(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.day} ${_months[d.month - 1]} ${d.year}';
  }

  static Future<void> start(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final enrichment = context.read<GenreEnrichmentService>();
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));

    final FilePickerResult? picked;
    try {
      picked = await FilePicker.platform.pickFiles(type: FileType.any);
    } catch (e) {
      AppLogger.log('takeout pick failed: $e', name: 'TakeoutImport');
      return say("Couldn't open the file picker.");
    }
    final file = picked?.files.singleOrNull;
    if (file == null || !context.mounted) return;

    final TakeoutScan scan;
    final int musicThere, youtubeThere;
    final reading = _busy(context, 'Reading your history');
    try {
      final path = file.path;
      final Uint8List bytes =
          path != null ? await File(path).readAsBytes() : file.bytes!;
      if (ListeningBackup.looksLike(bytes)) {
        reading.close();
        if (context.mounted) await _restore(context, bytes);
        return;
      }
      scan = await compute(TakeoutReader.readMessage, (bytes, true));
      musicThere = await ListeningImport.instance.alreadyThere(scan.music);
      youtubeThere =
          await ListeningImport.instance.alreadyThere(scan.youtubeSongs);
    } on TakeoutFormatException catch (e) {
      reading.close();
      if (context.mounted) await _explain(context, e.message);
      return;
    } catch (e) {
      reading.close();
      AppLogger.log('takeout read failed: $e', name: 'TakeoutImport');
      return say("Couldn't read that file.");
    }
    reading.close();
    if (!context.mounted) return;
    if (scan.music.isEmpty && scan.youtubeSongs.isEmpty) {
      return _explain(context,
          'No songs were found in this file. It may hold only YouTube videos.');
    }

    final withYoutube = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _Preview(
        scan: scan,
        musicThere: musicThere,
        youtubeThere: youtubeThere,
        date: _date,
      ),
    );
    if (withYoutube == null || !context.mounted) return;

    final adding = _busy(context, 'Adding your plays');
    try {
      final added = await ListeningImport.instance.add(
        scan.plays(withYoutube: withYoutube),
        genreOf: (artist) async {
          final g = await enrichment
              .readNormalized(Track(id: '', title: '', author: artist));
          return g.firstOrNull;
        },
      );
      adding.close();
      say(added == 0
          ? 'Those plays were already in Stats.'
          : 'Added ${StoryScript.count(added, 'play')} to Stats.');
    } catch (e) {
      adding.close();
      AppLogger.log('takeout save failed: $e', name: 'TakeoutImport');
      say("Couldn't add them. Nothing was changed.");
    }
  }

  /// Writes this phone's listening to a file, to keep or move to another
  /// phone, and offers it to the share sheet.
  static Future<void> export(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final saving = _busy(context, 'Making your file');
    try {
      final backup = await ListeningBackup.open();
      final bytes = await backup.export();
      final d = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/zyp-listening-history-'
          '${d.year}-${two(d.month)}-${two(d.day)}.json');
      await f.writeAsBytes(bytes);
      saving.close();
      await SharePlus.instance.share(ShareParams(
        files: [XFile(f.path, mimeType: 'application/json')],
        text: 'ZYP Music listening history',
      ));
    } catch (e) {
      saving.close();
      AppLogger.log('history export failed: $e', name: 'TakeoutImport');
      messenger.showSnackBar(
          const SnackBar(content: Text("Couldn't make the file. Try again.")));
    }
  }

  /// A file made by [export]: shows what it holds, then adds what is new.
  static Future<void> _restore(BuildContext context, Uint8List bytes) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String t) => messenger.showSnackBar(SnackBar(content: Text(t)));
    final reading = _busy(context, 'Reading your file');
    final Map<String, List<Map<String, Object?>>> fresh;
    final BackupCounts all, add;
    final ListeningBackup backup;
    try {
      final parts = await compute(ListeningBackup.parse, bytes);
      if (parts == null) {
        reading.close();
        if (context.mounted) {
          await _explain(context, "This ZYP Music file couldn't be read.");
        }
        return;
      }
      backup = await ListeningBackup.open();
      fresh = await backup.fresh(parts);
      all = ListeningBackup.count(parts);
      add = ListeningBackup.count(fresh);
    } catch (e) {
      reading.close();
      AppLogger.log('history read failed: $e', name: 'TakeoutImport');
      return say("Couldn't read that file.");
    }
    reading.close();
    if (!context.mounted) return;
    String n(int v) => StoryScript.thousands(v);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Your ZYP Music history'),
        content: Text([
          if (all.first != null)
            'From ${_date(all.first!)} to ${_date(all.last!)}.',
          '${n(all.history + all.events)} songs played in ZYP Music'
              '${all.imports > 0 ? ' and ${n(all.imports)} brought in from YouTube Music' : ''}.',
          add.total == all.total
              ? 'None of it is on this phone yet.'
              : '${n(all.total - add.total)} already here, added once only.',
        ].join('\n\n')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: add.total == 0 ? null : () => Navigator.pop(context, true),
            child: Text(add.total == 0
                ? 'Nothing new'
                : 'Add ${StoryScript.count(add.total, 'play')}'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final adding = _busy(context, 'Adding your history');
    try {
      final done = await backup.restore(fresh);
      adding.close();
      say('Added ${StoryScript.count(done.total, 'play')} to Stats.');
    } catch (e) {
      adding.close();
      AppLogger.log('history restore failed: $e', name: 'TakeoutImport');
      say("Couldn't add them. Nothing was changed.");
    }
  }

  /// Asks, then takes every imported play away again.
  static Future<void> remove(BuildContext context, int count) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove imported plays?'),
        content: Text('The ${StoryScript.count(count, 'play')} from YouTube '
            'Music leave Stats. Songs played in ZYP Music stay. You can '
            'import the file again later.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep them'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final n = await ListeningImport.instance.removeAll();
    messenger.showSnackBar(SnackBar(
        content: Text('Removed ${StoryScript.count(n, 'imported play')}.')));
  }

  static Future<void> _explain(BuildContext context, String text) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text("Couldn't import this file"),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );

  static ({void Function() close}) _busy(BuildContext context, String what) {
    final nav = Navigator.of(context, rootNavigator: true);
    var open = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              const SizedBox(
                  width: 24, height: 24, child: CircularProgressIndicator()),
              const SizedBox(width: 20),
              Expanded(child: Text(what)),
            ],
          ),
        ),
      ),
    ).whenComplete(() => open = false);
    return (
      close: () {
        if (open && nav.mounted) nav.pop();
        open = false;
      },
    );
  }
}

class _Preview extends StatefulWidget {
  final TakeoutScan scan;
  final int musicThere;
  final int youtubeThere;
  final String Function(int ms) date;
  const _Preview({
    required this.scan,
    required this.musicThere,
    required this.youtubeThere,
    required this.date,
  });

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  bool _youtube = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.scan;
    final plays = s.plays(withYoutube: _youtube);
    final there = widget.musicThere + (_youtube ? widget.youtubeThere : 0);
    final fresh = plays.length - there;
    final times = [for (final p in plays) p.startedAt];
    String n(int v) => StoryScript.thousands(v);

    Widget line(String value, String label) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 76,
                child: Text(value,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                        fontFeatures: [FontFeature.tabularFigures()])),
              ),
              Expanded(
                child: Text(label,
                    style:
                        const TextStyle(fontSize: 15, color: ZypColors.text2)),
              ),
            ],
          ),
        );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your YouTube Music history',
                style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: ZypColors.text)),
            const SizedBox(height: 4),
            Text(
              times.isEmpty
                  ? 'Nothing to add with these choices.'
                  : 'From ${widget.date(times.reduce((a, b) => a < b ? a : b))} '
                      'to ${widget.date(times.reduce((a, b) => a > b ? a : b))}',
              style: const TextStyle(fontSize: 15, color: ZypColors.text2),
            ),
            const SizedBox(height: 12),
            line(n(s.music.length), 'songs played in YouTube Music'),
            if (s.skips > 0)
              line(n(s.skips),
                  'left out as skips: another song started within 30 seconds'),
            if (s.unavailable > 0)
              line(n(s.unavailable),
                  'left out: removed from YouTube, so their names are gone'),
            if (there > 0) line(n(there), 'already in Stats, added once only'),
            if (s.youtubeSongs.isNotEmpty) ...[
              const SizedBox(height: 4),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _youtube,
                onChanged: (v) => setState(() => _youtube = v),
                title: Text(
                    'Also add ${n(s.youtubeSongs.length)} songs played in YouTube'),
                subtitle: const Text(
                    'Song uploads from artist channels, not other videos'),
              ),
            ],
            const SizedBox(height: 8),
            const Text(
              'Read on this phone only. Imported plays count as songs heard, '
              'not as finished or skipped.',
              style: TextStyle(fontSize: 13, color: ZypColors.text3),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed:
                    fresh <= 0 ? null : () => Navigator.pop(context, _youtube),
                child: Text(fresh <= 0
                    ? 'All of these are in Stats already'
                    : 'Add ${StoryScript.count(fresh, 'play')}'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
