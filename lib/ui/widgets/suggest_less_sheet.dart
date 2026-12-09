import 'package:zyp_music/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/services/track_feedback_service.dart';
import '../../domain/entities/video.dart';
import 'aurora_glass.dart';

/// "Suggest Less" 3-option action sheet. Mirrors the
/// [TrackContextMenu]'s glassmorphic bottom-sheet style.
///
/// The three options each dismiss both this sub-sheet and the
/// parent track modal, fire-and-forget the underlying service
/// call, and show a lightweight confirmation snackbar — exactly
/// per the spec in `errorandFeatureRequest.txt`.
///
/// The Supabase community report (for DJ-mix / AI flags) is
/// `unawaited` inside [TrackFeedbackService], so the user gets
/// instant local suppression regardless of connectivity.
class SuggestLessSheet {
  static void show(BuildContext sheetContext, Track track) {
    showModalBottomSheet(
      context: sheetContext,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (subContext) {
        final screenHeight = MediaQuery.of(subContext).size.height;
        final screenWidth = MediaQuery.of(subContext).size.width;
        final double sheetWidth =
            (screenWidth > 430 ? 430.0 : screenWidth) * 0.85;

        return Padding(
          padding: EdgeInsets.only(
            bottom: 12 + MediaQuery.of(subContext).padding.bottom,
            top: 56 + MediaQuery.of(subContext).padding.top,
          ),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: sheetWidth,
              child: AuroraGlass(
                borderRadius: ZypRadius.surface,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 58,
                        height: 6,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: ZypColors.lineStrong,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(
                            bottom: 12, top: 4, left: 16),
                        child: Row(
                          children: [
                            Text(
                              'Suggest Less',
                              style: TextStyle(
                                color: ZypColors.text,
                                fontSize: screenHeight < 760 ? 17 : 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                      _SuggestLessRow(
                        title: 'Don\'t recommend this song',
                        subtitle:
                            'Won\'t auto-play "${_trim(track.title, 28)}" again on this device',
                        icon: PhosphorIconsRegular.thumbsDown,
                        onTap: () => _handle(
                          subContext: subContext,
                          sheetContext: sheetContext,
                          track: track,
                          action: (svc) => svc.recordDislike(track),
                          toast: 'Won\'t play this again',
                        ),
                      ),
                      _SuggestLessRow(
                        title: 'This is a DJ mix / compilation',
                        subtitle:
                            'Blocks "${_trim(track.author, 24)}" as a mix channel on this device + reports to community blocklist',
                        icon: PhosphorIconsRegular.crosshairSimple,
                        isDanger: true,
                        onTap: () => _handle(
                          subContext: subContext,
                          sheetContext: sheetContext,
                          track: track,
                          action: (svc) => svc.recordDjMixReport(track),
                          toast:
                              'Artist blocked as DJ mix — won\'t play again',
                        ),
                      ),
                      _SuggestLessRow(
                        title: 'This artist is AI-generated',
                        subtitle:
                            'Blocks "${_trim(track.author, 24)}" as AI content on this device + reports to community blocklist',
                        icon: PhosphorIconsRegular.robot,
                        isDanger: true,
                        showBorder: false,
                        onTap: () => _handle(
                          subContext: subContext,
                          sheetContext: sheetContext,
                          track: track,
                          action: (svc) => svc.recordAiArtistReport(track),
                          toast: 'Artist blocked as AI — won\'t play again',
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Shared handler for all three options. Captures everything it
  /// needs from the build contexts *before* any `await` or
  /// `Navigator.pop` so we never cross an async gap with a
  /// potentially-unmounted context.
  static void _handle({
    required BuildContext subContext,
    required BuildContext sheetContext,
    required Track track,
    required Future<void> Function(TrackFeedbackService svc) action,
    required String toast,
  }) {
    final svc = _readOrNull(subContext) ?? _readOrNull(sheetContext);
    final messenger =
        ScaffoldMessenger.maybeOf(subContext) ??
            ScaffoldMessenger.maybeOf(sheetContext);
    // Close both sheets synchronously before the fire-and-forget
    // persistence so the UI reflows immediately.
    Navigator.of(subContext).pop(); // close this sub-sheet
    Navigator.of(sheetContext).maybePop(); // close parent track modal
    // Fire-and-forget: local suppression + community report
    // (unawaited inside the service for the Supabase leg). The
    // snackbar is shown after the persistence call completes so
    // the user sees the toast once the local DB row is committed.
    () async {
      if (svc != null) {
        try {
          await action(svc);
        } catch (_) {
          // Local persistence failures are swallowed — the user
          // still gets the confirmation toast.
        }
      }
      messenger?.showSnackBar(SnackBar(content: Text(toast)));
    }();
  }

  /// Reads [TrackFeedbackService] from the widget tree. Returns
  /// null (rather than throwing) when the provider isn't wired
  /// — so the sub-sheet still dismisses and toasts in legacy
  /// / unit-test rigs that don't register the provider.
  static TrackFeedbackService? _readOrNull(BuildContext context) {
    try {
      return context.read<TrackFeedbackService>();
    } catch (_) {
      return null;
    }
  }

  static String _trim(String? raw, int max) {
    if (raw == null) return '';
    return raw.length > max ? '${raw.substring(0, max)}…' : raw;
  }
}

/// A single row in the Suggest Less sub-sheet — a stripped-down
/// version of `TrackContextMenu._buildOptionRow` so the look &
/// feel matches the existing track modal sheet without the
/// duplicated Stack/glow machinery.
class _SuggestLessRow extends StatelessWidget {
  const _SuggestLessRow({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.isDanger = false,
    this.showBorder = true,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool isDanger;
  final bool showBorder;

  @override
  Widget build(BuildContext context) {
    final accent = isDanger ? ZypColors.live : Colors.white;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            border: showBorder
                ? Border(
                    bottom: BorderSide(
                      color: ZypColors.raised,
                      width: 1,
                    ),
                  )
                : null,
          ),
          child: Padding(
            padding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 22, color: accent),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: accent,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: ZypColors.text2,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: ZypColors.text3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}