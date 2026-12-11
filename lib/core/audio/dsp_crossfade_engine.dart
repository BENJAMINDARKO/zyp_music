import 'dart:async';
import 'dart:math' as math;

import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/app_logger.dart';
import '../../domain/entities/video.dart';
import '../../data/datasources/local/playlist_database.dart';
import '../../service/audio_handler.dart';
import '../../service/equalizer_service.dart';
import 'gapless_queue_mixer.dart';
import 'scratch_synth.dart';

/// How Smart DJ moves from one song to the next.
enum TransitionStyle {
  /// Tempo-matched equal-power blend over several seconds.
  blend,

  /// A scratch over the outgoing song as it brakes, then the next song
  /// drops in on the beat.
  cut,
}



/// Phase 4 — Smart DJ DSP engine.
///
/// When the gapless mixer's `crossfadeReadyStream` fires (Phase
/// 3), the engine takes over playback for the overlap window
/// using **two simultaneous** [AudioPlayer] instances — the
/// existing `playerA` (the current track) and a freshly-built
/// `playerB` (the next track). The engine:
///   1. **Tempo-matches** the two tracks via pitch-corrected
///      `setSpeed` (just_audio delegates to ExoPlayer's
///      `SonicAudioProcessor` on Android, which is the
///      spec's "built-in pitch-preserving" path).
///   2. **Aligns the downbeat** of `playerB` to the next 4-beat
///      bar boundary of `playerA` (bar-quantized delay).
///   3. **Crossfades** over a 10-second window with an
///      equal-power `cos/sin` gain curve at a 16ms tick.
///   4. **Releases** `playerA` and promotes `playerB` to the
///      primary listener source via [MusicAudioHandler.replacePlayer]
///      and [GaplessQueueMixer.adoptPlayer].
///   5. **Normalizes** `playerB`'s speed back to 1.0x over a
///      4-second linear ramp so the user-facing speed indicator
///      returns to baseline (the spec's validation gate).
///
/// All control flow runs on the main isolate but yields
/// between ticks via [Future.delayed]; the actual audio
/// mixing is on the platform's render thread (managed by
/// ExoPlayer, two independent decoder instances). The spec's
/// "Dispatchers.IO for low-level audio tracking" maps in Dart
/// to: BPM lookups go through the async sqflite API (off the
/// main thread), the silence-scanner runs in a Dart `Isolate`
/// (Phase 3), and the DSP math itself is microsecond-scale
/// so it does not block the UI loop.
class DspCrossfadeEngine {
  static const String _logTag = 'DspCrossfadeEngine';

  // -- Spec constants -------------------------------------------------------

  /// Spec §4.1: "strictly within an 8% variance window".
  static const double kRateMin = 0.92;
  static const double kRateMax = 1.08;

  /// Spec §4.2: 10-second crossfade window.
  static const Duration kCrossfadeDuration = Duration(seconds: 10);

  /// Spec §4.2: 16ms tick (≈60Hz).
  static const Duration kCrossfadeTick = Duration(milliseconds: 16);

  /// Spec §4.4: 4-second normalization ramp.
  static const Duration kNormalizeRamp = Duration(seconds: 4);

  // -- Dependencies ---------------------------------------------------------

  final GaplessQueueMixer _mixer;
  final MusicAudioHandler _audioHandler;
  final PlaylistDatabase _db;

  /// Called right before playerA is stopped during crossfade.
  /// PlayerProvider uses this to cancel the completion listener
  /// so the spurious `ProcessingState.completed` from stop() is
  /// ignored.
  void Function()? onBeforeSwap;

  /// Called right after adoptPlayer completes during crossfade.
  /// PlayerProvider uses this to re-establish the completion
  /// listener on the new player's streams.
  void Function()? onAfterSwap;

  StreamSubscription<CrossfadeReadyEvent>? _sub;

  /// Token that gates the in-flight crossfade. Set on every
  /// new `crossfadeReady` event; the previous tick loops check
  /// this and bail out early if it has changed (i.e. a new
  /// crossfade has superseded the current one — user manual
  /// skip, etc.).
  int _runId = 0;

  /// Re-entry guard: true while a crossfade pipeline is
  /// in-flight. Prevents a second `crossfadeReady` event from
  /// starting a parallel pipeline that would leave an orphaned
  /// playerB decoding in the background.
  bool _isCrossfading = false;

  /// Phase 5: the engine is gated to the Smart DJ mode only.
  /// The other four active modes (Shuffle Library, Similar
  /// Songs, Same Genre, Same Artist) use the mixer's plain
  /// gapless handoff — no second decoder, no pitch correction,
  /// no crossfade. Smart DJ is the only pathway that unlocks
  /// the multi-decoder audio engine per the spec's "Hook Up
  /// crossfadeReady DSP Links" rule.
  ///
  /// `_active` mirrors the gate state. Default false so a
  /// construction without `setActive(true)` is a no-op (the
  /// subscription is wired in `start()` but the handler bails
  /// before running the crossfade pipeline).
  bool _active = false;

  /// Smart DJ's own transitions: scratch cuts as well as blends. Other
  /// modes with the DJ Engine on only blend.
  bool smartCuts = false;

  /// Cut instead of blending when Smart DJ asked for a mid-song cut, or
  /// when the tempos are too far apart to blend without clashing.
  static TransitionStyle chooseTransition({
    required bool smartCuts,
    required bool midSong,
    double? bpmA,
    double? bpmB,
  }) {
    if (!smartCuts) return TransitionStyle.blend;
    if (midSong) return TransitionStyle.cut;
    if (bpmA != null && bpmB != null && bpmA > 0 && bpmB > 0) {
      final ratio = bpmA / bpmB;
      if (ratio < kRateMin || ratio > kRateMax) return TransitionStyle.cut;
    }
    return TransitionStyle.blend;
  }

  DspCrossfadeEngine({
    required GaplessQueueMixer mixer,
    required MusicAudioHandler audioHandler,
    required PlaylistDatabase db,
  })  : _mixer = mixer,
        _audioHandler = audioHandler,
        _db = db;

  /// Subscribes to the mixer's `crossfadeReadyStream`. Each
  /// event kicks off a new crossfade — *only when the engine
  /// is active* (i.e. Smart DJ mode is currently selected).
  /// Idempotent: calling twice replaces the prior subscription.
  void start() {
    _sub?.cancel();
    _sub = _mixer.crossfadeReadyStream.listen(_onCrossfadeReady);
    AppLogger.log(
      'started, subscribed to mixer.crossfadeReadyStream '
      '(active=$_active)',
      name: _logTag,
    );
  }

  /// Phase 5: gates the engine on or off. Called by the host
  /// (PlayerProvider) when the Auto DJ mode changes:
  ///
  ///   * `setActive(true)` when the user picks Smart DJ.
  ///   * `setActive(false)` when the user picks any other mode
  ///     (or Off).
  ///
  /// Safe to call from any thread; the field is read by the
  /// event handler on the main isolate, so the worst-case race
  /// is "the very next crossfadeReady after a mode switch
  /// honours the new gate state".
  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    AppLogger.log(
      'gate flipped: active=$active',
      name: _logTag,
    );
  }

  /// True while a crossfade is running.
  bool get isCrossfading => _isCrossfading;

  /// Stops a running crossfade: the incoming player is dropped and
  /// the current one is put back at full volume. Call this before
  /// any skip, seek, pause or new song, so the listener's action
  /// isn't overridden by a stale swap.
  void cancel() {
    if (!_isCrossfading) return;
    _runId++;
    AppLogger.log('crossfade cancelled by the listener', name: _logTag);
  }

  /// True iff the engine is currently gating the crossfade
  /// pipeline. Useful for tests and for the host to verify
  /// the state after a mode switch.
  bool get isActive => _active;

  Future<void> dispose() async {
    await _sub?.cancel();
    _sub = null;
  }

  // -------------------------------------------------------------------------
  // Trigger
  // -------------------------------------------------------------------------

  Future<void> _onCrossfadeReady(CrossfadeReadyEvent event) async {
    if (!_active) {
      return;
    }
    // Re-entry guard: skip if a crossfade is already running.
    // The previous run's runId checks will bail it out, but
    // we prevent a second playerB from being constructed.
    if (_isCrossfading) {
      AppLogger.log(
        'crossfade already in-flight; skipping event for '
        'trackId=${event.trackId}',
        name: _logTag,
      );
      return;
    }
    final myRunId = ++_runId;
    _isCrossfading = true;
    AppLogger.log(
      'crossfadeReady received: trackId=${event.trackId} '
      'pos=${event.positionMs}ms threshold=${event.thresholdMs}ms '
      'source=${event.source.name}',
      name: _logTag,
    );
    final outgoing = _mixer.currentTrack;
    if (outgoing == null) {
      AppLogger.log('no current track on mixer; abort', name: _logTag);
      _isCrossfading = false;
      return;
    }
    // The next track is whatever the mixer has queued behind
    // the current one. We pick the first entry whose track id
    // is not the outgoing one.
    final queued = _mixer.queuedTracks;
    final incoming = queued.length >= 2 ? queued[1] : null;
    if (incoming == null) {
      AppLogger.log('no queued track on mixer; abort', name: _logTag);
      _isCrossfading = false;
      return;
    }
    try {
      await _runCrossfade(
        runId: myRunId,
        outgoing: outgoing,
        incoming: incoming,
        startPositionMs: event.positionMs,
        crossfadeDurationMs: event.crossfadeDurationMs,
        midSong: event.source == CrossfadeSource.midSongCut,
      );
    } catch (e, st) {
      AppLogger.log('crossfade failed: $e\n$st', name: _logTag);
    } finally {
      _isCrossfading = false;
    }
  }

  // -------------------------------------------------------------------------
  // Main crossfade pipeline
  // -------------------------------------------------------------------------

  Future<void> _runCrossfade({
    required int runId,
    required Track outgoing,
    required Track incoming,
    required int startPositionMs,
    required int crossfadeDurationMs,
    bool midSong = false,
  }) async {
    if (runId != _runId) return;
    // 4.1.1 Look up the two BPMs.
    final bpmA = await _db.getTrackBpm(outgoing.id);
    final bpmB = await _db.getTrackBpm(incoming.id);

    final style = chooseTransition(
      smartCuts: smartCuts,
      midSong: midSong,
      bpmA: bpmA,
      bpmB: bpmB,
    );
    AppLogger.log('transition: ${style.name}', name: _logTag);
    final cut = style == TransitionStyle.cut;

    // 4.1.2 Clamp the raw tempo ratio to ±8%. A cut drops the next song
    // in at its own tempo.
    final rate = cut ? 1.0 : _computeClampedRateRatio(bpmA: bpmA, bpmB: bpmB);
    AppLogger.log(
      'BPMs: A=${bpmA?.toStringAsFixed(2) ?? "?"} '
      'B=${bpmB?.toStringAsFixed(2) ?? "?"} '
      'rawRatio=${(bpmA != null && bpmB != null && bpmB > 0) ? (bpmA / bpmB).toStringAsFixed(3) : "n/a"} '
      'clampedRate=${rate.toStringAsFixed(3)}',
      name: _logTag,
    );

    // 4.1.3 Build playerB. The DSP engine does NOT touch the
    // mixer's concatenation; it constructs an independent
    // AudioPlayer for the overlap window. After the crossfade
    // finishes, the engine hands playerB back to the audio
    // handler / mixer as the new primary.
    final playerA = _mixer.player;
    final speedA = playerA.speed;
    final pitchA = playerA.pitch;
    final playerB = EqualizerService.createPlayer();
    AudioPlayer? scratch;
    var swapped = false;
    try {
      final source = await _mixer.buildSourceFor(incoming);
      final concatenationB = ConcatenatingAudioSource(children: [source]);
      await playerB.setAudioSource(concatenationB);
      await playerB.setSpeed(rate);
      await playerB.setVolume(0.0);

      // 4.3 Bar-quantized beat alignment. We must respect the
      // runId token so a user-driven manual skip during the
      // bar-wait window cancels the crossfade cleanly.
      // Never run past the end of the outgoing song: if it ends
      // first, its player moves on by itself and the swap fights it.
      final remainingMs = _remainingMs(playerA);
      var scratchMs = 0;
      if (cut) {
        try {
          scratch = AudioPlayer();
          final file = await ScratchSynth.fileFor(
            ScratchKind.values[runId % ScratchKind.values.length],
            await getTemporaryDirectory(),
            variant: runId % 4,
          );
          final d = await scratch.setFilePath(file.path);
          await scratch.setVolume(0.9);
          scratchMs = d?.inMilliseconds ?? 600;
        } catch (e) {
          // No scratch: the cut still happens, as a clean drop.
          AppLogger.log('scratch unavailable: $e', name: _logTag);
          final s = scratch;
          scratch = null;
          if (s != null) unawaited(s.dispose());
          scratchMs = 400;
        }
        crossfadeDurationMs = scratchMs;
      } else {
        crossfadeDurationMs = fitCrossfadeMs(
          requestedMs: crossfadeDurationMs,
          remainingMs: remainingMs,
        );
      }
      var delayMs = _computeBarDelayMs(
        currentBpm: bpmA,
        currentPositionMs: playerA.position.inMilliseconds,
      );
      // A cut's scratch ends on the bar, where the next song drops.
      if (cut) delayMs = math.max(0, delayMs - scratchMs);
      if (remainingMs != null &&
          delayMs + crossfadeDurationMs > remainingMs - kEndMarginMs) {
        delayMs = 0;
      }
      AppLogger.log('bar-quantized delay: ${delayMs}ms', name: _logTag);
      if (delayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (runId != _runId) {
          AppLogger.log('superseded during bar-wait; abort', name: _logTag);
          return;
        }
      }

      // 4.2 Begin the crossfade. Start playerB at volume 0,
      // then drive both volumes through the equal-power
      // gain curve. Awaiting play() ensures the native player
      // has actually entered the playing state before we start
      // ramping volume — otherwise the first few setVolume
      // calls land on a still-idle player and are dropped.
      // play() completes only when playback stops, so it isn't
      // awaited; wait until the player reports it is playing.
      unawaited(playerB.play());
      await playerB.playerStateStream
          .firstWhere((st) =>
              st.playing && st.processingState == ProcessingState.ready)
          .timeout(const Duration(seconds: 8));
      if (runId != _runId) return;

      if (cut) {
        if (!await _scratchCut(runId, playerA, playerB, scratch, scratchMs)) {
          return;
        }
      }

      var elapsedMs = 0;
      final stopwatch = Stopwatch()..start();
      while (!cut && elapsedMs < crossfadeDurationMs) {
        if (runId != _runId || !identical(_mixer.player, playerA)) {
          AppLogger.log('superseded mid-crossfade; abort', name: _logTag);
          return;
        }
        final t = elapsedMs / crossfadeDurationMs;
        final gainA = _equalPowerFadeOut(t);
        final gainB = _equalPowerFadeIn(t);

        // Awaiting prevents method-channel flooding and ensures
        // the native audio thread processes the gain changes
        // sequentially. The previous unawaited version queued
        // hundreds of platform calls per tick, causing commands
        // to execute on disposed players after the swap.
        await playerA.setVolume(gainA);
        await playerB.setVolume(gainB);

        await Future.delayed(kCrossfadeTick);
        elapsedMs = stopwatch.elapsedMilliseconds;
      }

      // 4.2 End-of-crossfade: stop + dispose playerA, swap
      // the audio handler + mixer to playerB.
      AppLogger.log(
        'crossfade window complete; swapping primary to playerB',
        name: _logTag,
      );
      // Snap the gains to their terminal values so the
      // listener doesn't notice any quantisation drift.
      await playerA.setVolume(0.0);
      await playerB.setVolume(1.0);

      // CRITICAL: Unregister playerA from EqualizerService before
      // it is disposed by adoptPlayer. Without this, the EQ
      // service retains a reference to the dead player and the
      // next slider touch throws a native IllegalStateException
      // that kills the audio session.
      try {
        EqualizerService.removePlayer(playerA);
      } catch (e) {
        AppLogger.log('Ignored error at dsp_crossfade_engine:330: $e', name: 'Ignored');
      }

      // Suspend the completion listener before stopping playerA,
      // because playerA.stop() emits a spurious
      // ProcessingState.completed that the PlayerProvider would
      // otherwise interpret as a real track-end, causing it to
      // start the NEXT track (skipping the one we just crossfaded
      // into).
      onBeforeSwap?.call();

      // Stop playerA and flush its codec buffers so all native
      // MediaCodec event-loop handlers close down cleanly before
      // the player is handed to replacePlayer / adoptPlayer for
      // disposal. This prevents background "Handler sending
      // message to a Handler on a dead thread" warnings.
      await playerA.stop();
      await playerA.setAudioSource(
        ConcatenatingAudioSource(children: []),
      );
      swapped = true;
      await _audioHandler.replacePlayer(playerB);
      await _mixer.adoptPlayer(playerB, incoming);

      // Re-establish the completion listener now that the new
      // player (playerB, now the primary) is fully wired up.
      onAfterSwap?.call();

      // 4.4 Linear tempo normalization. Ramp the rate from
      // `rate` back to 1.0 over 4 seconds, then snap to
      // exactly 1.0 to drop floating-point drift.
      var rampElapsedMs = 0;
      while (rate != 1.0 && rampElapsedMs < kNormalizeRamp.inMilliseconds) {
        if (runId != _runId) break;
        final t = rampElapsedMs / kNormalizeRamp.inMilliseconds;
        final interpolated = rate + (t * (1.0 - rate));
        await playerB.setSpeed(interpolated);
        await Future<void>.delayed(kCrossfadeTick);
        rampElapsedMs += kCrossfadeTick.inMilliseconds;
      }
      await playerB.setSpeed(1.0);
      AppLogger.log('normalization ramp complete; speed snapped to 1.0x',
          name: _logTag);
    } catch (e, st) {
      AppLogger.log('crossfade pipeline error: $e\n$st', name: _logTag);
      rethrow;
    } finally {
      final s = scratch;
      if (s != null) {
        // Let the tail of the scratch finish, then let it go.
        unawaited(Future<void>.delayed(const Duration(milliseconds: 400))
            .then((_) => s.dispose())
            .catchError((_) {}));
      }
      if (!swapped) {
        // The swap never happened: drop playerB and make sure the
        // song still playing can be heard. Leaving playerA faded
        // out is what made music play on in silence.
        await _safeDisposePlayer(playerB);
        try {
          if (identical(_mixer.player, playerA)) {
            await playerA.setVolume(1.0);
            // A cancelled cut may have left the record braking.
            if (playerA.speed != speedA) await playerA.setSpeed(speedA);
            if (playerA.pitch != pitchA) await playerA.setPitch(pitchA);
          }
        } catch (_) {}
      } else {
        try {
          await playerB.setVolume(1.0);
          await playerB.setSpeed(1.0);
        } catch (_) {}
      }
    }
  }

  /// The DJ cut: the next song runs silently while the scratch plays
  /// over the outgoing song, which brakes and drops away like a record
  /// being slowed by hand; then the next song slams in. Returns false if
  /// the listener stepped in.
  Future<bool> _scratchCut(
    int runId,
    AudioPlayer playerA,
    AudioPlayer playerB,
    AudioPlayer? scratch,
    int scratchMs,
  ) async {
    final speed0 = playerA.speed;
    final pitch0 = playerA.pitch;
    if (scratch != null) unawaited(scratch.play());
    final sw = Stopwatch()..start();
    while (sw.elapsedMilliseconds < scratchMs) {
      if (runId != _runId || !identical(_mixer.player, playerA)) {
        AppLogger.log('superseded mid-cut; abort', name: _logTag);
        try {
          await scratch?.stop();
        } catch (_) {}
        return false;
      }
      final t = sw.elapsedMilliseconds / scratchMs;
      try {
        await playerA.setVolume(1.0 - 0.8 * t);
        await playerA.setSpeed(speed0 * (1.0 - 0.3 * t));
        await playerA.setPitch(pitch0 * (1.0 - 0.3 * t));
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (runId != _runId || !identical(_mixer.player, playerA)) return false;
    // The drop.
    await playerA.setVolume(0.0);
    await playerB.setVolume(1.0);
    return true;
  }

  /// Time left in [player]'s current song, when known.
  static int? _remainingMs(AudioPlayer player) {
    final d = player.duration;
    if (d == null) return null;
    return d.inMilliseconds - player.position.inMilliseconds;
  }

  /// Leaves this much of the outgoing song after the crossfade.
  static const int kEndMarginMs = 600;

  /// The crossfade length that fits: the requested length (3–10 s),
  /// shortened so it ends before the outgoing song does.
  static int fitCrossfadeMs({required int requestedMs, required int? remainingMs}) {
    var ms = requestedMs.clamp(3000, kCrossfadeDuration.inMilliseconds);
    if (remainingMs != null) {
      ms = math.min(ms, remainingMs - kEndMarginMs);
    }
    return math.max(ms, 1000);
  }

  // -------------------------------------------------------------------------
  // DSP math (pure, testable)
  // -------------------------------------------------------------------------

  /// Spec §4.1: "rawTempoRatio = currentTrackBpm / incomingTrackBpm",
  /// clamped to [kRateMin, kRateMax]. Returns 1.0 when either BPM
  /// is unknown — the engine still runs the equal-power
  /// crossfade, just without tempo matching.
  static double _computeClampedRateRatio({
    required double? bpmA,
    required double? bpmB,
  }) {
    if (bpmA == null || bpmB == null || bpmA <= 0 || bpmB <= 0) {
      return 1.0;
    }
    final raw = bpmA / bpmB;
    return raw.clamp(kRateMin, kRateMax);
  }

  /// Spec §4.2:
  ///   Gain_A(t) = cos(t * π/2)   (fading out)
  ///   Gain_B(t) = sin(t * π/2)   (fading in)
  ///
  /// At t=0: A=cos(0)=1, B=sin(0)=0 (full A, silent B).
  /// At t=1: A=cos(π/2)=0, B=sin(π/2)=1 (silent A, full B).
  /// At t=0.5: A=B=1/√2 ≈ 0.7071 (the equal-power midpoint —
  /// the key property the spec calls out: A² + B² = 1 at every
  /// t, so the perceived acoustic energy is preserved).
  static double _equalPowerFadeOut(double t) {
    return math.cos(t * math.pi / 2.0);
  }

  static double _equalPowerFadeIn(double t) {
    return math.sin(t * math.pi / 2.0);
  }

  /// Spec §4.3: bar-quantized delay.
  ///   barDurationMs = (60000.0 / currentBpm) * 4
  ///   timeUntilNextBar = barDurationMs - (currentPos % barDurationMs)
  ///
  /// When the outgoing track's BPM is unknown the engine
  /// returns 0 (start the crossfade immediately). When the
  /// current position is already on a bar boundary the
  /// remainder is 0 → next bar is "now".
  static int _computeBarDelayMs({
    required double? currentBpm,
    required int currentPositionMs,
  }) {
    if (currentBpm == null || currentBpm <= 0) return 0;
    final barMs = (60000.0 / currentBpm) * 4.0;
    if (barMs <= 0) return 0;
    final positionInBar = currentPositionMs % barMs.toInt();
    final delta = barMs.toInt() - positionInBar;
    return delta < 0 ? 0 : delta;
  }

  /// Safely stops and disposes a player that was built for a
  /// crossfade but is no longer needed (either the crossfade was
  /// superseded or the pipeline errored before the swap). All
  /// operations are individually guarded so a failure in one step
  /// doesn't prevent the next cleanup step from running.
  Future<void> _safeDisposePlayer(AudioPlayer player) async {
    try {
      await player.stop();
    } catch (e) {
      AppLogger.log('Ignored error at dsp_crossfade_engine:447: $e', name: 'Ignored');
    }
    try {
      await player.setAudioSource(
        ConcatenatingAudioSource(children: []),
      );
    } catch (e) {
      AppLogger.log('Ignored error at dsp_crossfade_engine:452: $e', name: 'Ignored');
    }
    try {
      EqualizerService.removePlayer(player);
    } catch (e) {
      AppLogger.log('Ignored error at dsp_crossfade_engine:455: $e', name: 'Ignored');
    }
    try {
      await player.dispose();
    } catch (e) {
      AppLogger.log('Ignored error at dsp_crossfade_engine:458: $e', name: 'Ignored');
    }
  }
}

// ---------------------------------------------------------------------------
// (No extension needed — GaplessQueueMixer exposes `queuedTracks` and
// `buildSourceFor` directly for the DSP engine to consume.)
// ---------------------------------------------------------------------------
