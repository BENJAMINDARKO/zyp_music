import 'dart:async';
import 'dart:math' as math;

import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/app_logger.dart';
import '../../domain/entities/video.dart';
import '../../data/datasources/local/playlist_database.dart';
import '../../service/audio_handler.dart';
import '../../service/equalizer_service.dart';
import '../services/audio_feature_service.dart';
import 'beat_grid.dart';
import 'dj_channel.dart';
import 'dj_effects.dart';
import 'drop_synth.dart';
import 'gapless_queue_mixer.dart';
import 'scratch_synth.dart';

/// How Smart DJ moves from one song to the next.
enum TransitionStyle {
  /// Tempo-matched equal-power blend over several seconds. The bass changes
  /// hands on a bar line and the outgoing song is filtered thin or muffled.
  blend,

  /// A scratch over the outgoing song as it brakes, then the next song
  /// drops in on the beat.
  cut,

  /// The outgoing song's last bar repeats and fades as the next song drops.
  echoOut,

  /// The outgoing song is spun backwards to a stop as the next song drops.
  backspin,

  /// The outgoing song drowns in reverb, which rings on over the drop.
  reverbWash,

  /// The next song drops in, is scratched a few seconds later, and is pulled
  /// back to its start to drop again.
  rewind,
}

/// When an exit (echo, backspin or reverb) starts, how long it runs before
/// the next song drops, and how long it rings on after. [delayMs] is the
/// time between an echo's repeats.
typedef ExitPlan = ({
  double inMs,
  double captureMs,
  double delayMs,
  double tailMs,
});

/// The beats of the two songs about to be mixed, as far as they're known.
typedef _MixBeats = ({BeatGrid? outgoing, BeatGrid? incoming});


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
///   3. **Crossfades** for up to 20 seconds, with both songs near full
///      level through the middle, at a 16ms tick.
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

  /// The longest blend, for two songs whose beats are known and line up.
  static const Duration kCrossfadeDuration = Duration(seconds: 20);

  /// A blend of songs that can't be lined up. Much longer and the two beats
  /// are heard fighting.
  static const int kLooseBlendMs = 12000;

  /// How long before the end of the music a hard change is made.
  static const int kHardChangeMs = 14000;

  /// Spare time on top of a mix, for reaching a bar line.
  static const int kMixSlackMs = 2500;

  /// Spec §4.2: 16ms tick (≈60Hz).
  static const Duration kCrossfadeTick = Duration(milliseconds: 16);

  /// Spec §4.4: 4-second normalization ramp.
  static const Duration kNormalizeRamp = Duration(seconds: 4);

  /// Each speed change makes the player drain its audio chain, so the ramp
  /// takes a few small steps (at most half a percent) and not hundreds.
  static const Duration kNormalizeStep = Duration(milliseconds: 250);

  /// Typical time from play() to sound, until one has been measured here.
  static const double kStartLatencyMs = 120;

  /// Time from play() to sound on this phone and output (Bluetooth is slower
  /// than the speaker), from the last transition.
  double _startLatencyMs = kStartLatencyMs;

  /// Speed change used to slide the incoming song onto the beat.
  static const double kNudge = 0.10;

  /// The same while the incoming song is still held silent, so it can be
  /// quick.
  static const double kSilentNudge = 0.25;

  /// The same for drift later in a blend, when both songs are heard.
  static const double kDriftNudge = 0.05;

  /// Beats closer than this sound together, so they're left alone.
  static const double kInTimeMs = 12;

  /// Past this much of a blend the outgoing song is too quiet to chase.
  static const double kNudgeUntil = 0.85;

  /// How far into the filter a blended-out song is swept.
  static const double kSweep = 0.65;

  /// How loud the airhorn and the other drop sounds are on a song change.
  /// About 5 dB under full: a horn is sharp, and many listen on headphones.
  static const double kDropVolume = 0.56;

  /// The same in the middle of a blend, where both songs are still playing.
  static const double kBlendDropVolume = 0.45;

  /// How far a song is turned down under a drop sound, so the sound carries
  /// at whatever volume the phone is set to.
  static const double kDuck = 0.6;

  /// Share of song changes that are rewinds, where they suit the genre.
  /// Never two in a row.
  static const double kRewindChance = 0.05;

  /// The blend between two calm songs whose tempos clash: long enough to be
  /// smooth, too short for the beats to be heard fighting.
  static const int kShortFadeMs = 5000;

  /// The least notice a backspin gets: it can only play back what was heard
  /// after it was asked for.
  static const double kSpinNoticeMs = 3500;

  /// Further off the beat than this, two songs can be heard to clash.
  static const double kClashMs = 40;

  /// How fast a held song comes up to the fade's level, per tick: about a
  /// third of a second in all.
  static const double kEntryStep = 0.05;

  /// The shortest blend worth delaying to reach a bar line.
  static const int kShortestBlendMs = 5000;

  // -- Dependencies ---------------------------------------------------------

  final GaplessQueueMixer _mixer;
  final MusicAudioHandler _audioHandler;
  final PlaylistDatabase _db;

  /// A song's genres, most typical first.
  final Future<List<String>> Function(Track) _genresOf;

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

  /// The run that set [_isCrossfading], and when it started.
  int _activeRun = 0;
  DateTime? _runStartedAt;

  /// The clock; tests replace it.
  DateTime Function() now = DateTime.now;

  /// No mix, with its wait for the bar and its tempo glide, takes longer.
  /// One that does is stuck on a player that stopped answering: it no
  /// longer holds the volume down, and the next mix may start.
  static const Duration kMixDeadline = Duration(seconds: 90);

  /// How long loading the next song may take before the mix is dropped.
  static const Duration kLoadTimeout = Duration(seconds: 20);

  bool get _overdue {
    final started = _runStartedAt;
    return started != null && isOverdue(now().difference(started));
  }

  /// Whether a mix running for [elapsed] is stuck.
  static bool isOverdue(Duration elapsed) => elapsed > kMixDeadline;

  /// Whether a mix may keep a song turned down: only while it runs, hasn't
  /// been cancelled and isn't stuck.
  static bool mixHoldsVolume({
    required bool running,
    required bool cancelled,
    required Duration elapsed,
  }) =>
      running && !cancelled && !isOverdue(elapsed);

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

  int _hardTurn = 0;
  int _blendTurn = 0;
  int _scratchTurn = 0;
  bool _lastWasRewind = false;
  final _random = math.Random();
  final _drops = DropBudget();

  (String, String, Future<_MixBeats>)? _prepared;
  (String, String, Future<DjMood>)? _mood;

  /// Measures the beats around the coming transition: the end of [outgoing]
  /// and the start of [incoming], which may still be downloading. Cheap to
  /// call again for the same pair.
  void prepareNext(Track outgoing, Track incoming, Duration outgoingLength) {
    if (!_active || _isCrossfading || outgoing.id == incoming.id) return;
    final p = _prepared;
    if (p != null && p.$1 == outgoing.id && p.$2 == incoming.id) return;
    if (smartCuts) unawaited(_dropsReady ??= _makeDrops());
    final genres = _genreMood(outgoing, incoming);
    _mood = (outgoing.id, incoming.id, _measureMood(genres, outgoing, incoming));
    _prepared = (
      outgoing.id,
      incoming.id,
      genres.then((mood) {
        // Calm songs play to their end, so that is where to measure.
        if (mood == DjMood.calm && smartCuts) _mixer.dropCut(outgoing.id);
        final at = _mixer.plannedTransitionMs(
            outgoing.id, outgoingLength.inMilliseconds);
        return _measureBeats(outgoing.id, incoming.id, at);
      }),
    );
  }

  Future<DjMood> _genreMood(Track outgoing, Track incoming) async {
    try {
      final a = await _genresOf(outgoing);
      final b = await _genresOf(incoming);
      return DjMood.of(a).meet(DjMood.of(b));
    } catch (e) {
      AppLogger.log('genres unavailable: $e', name: _logTag);
      return DjMood.calm;
    }
  }

  /// [genres], unless either song turns out to be a slow one.
  Future<DjMood> _measureMood(
      Future<DjMood> genres, Track outgoing, Track incoming) async {
    final mood = await genres;
    if (mood == DjMood.calm) return mood;
    try {
      final features = AudioFeatureService.instance;
      for (final t in [outgoing, incoming]) {
        final energy = (await features.ensure(t.id, streaming: true)).energy;
        if (DjMood.isSlow(energy)) return DjMood.calm;
      }
    } catch (e) {
      AppLogger.log('energy unavailable: $e', name: _logTag);
    }
    return mood;
  }

  /// The mood measured by [prepareNext]. When energy is still being
  /// measured, the genres decide alone.
  Future<DjMood> _moodFor(Track outgoing, Track incoming) async {
    const patience = Duration(milliseconds: 1500);
    final m = _mood;
    if (m != null && m.$1 == outgoing.id && m.$2 == incoming.id) {
      return m.$3.timeout(patience,
          onTimeout: () => _genreMood(outgoing, incoming)
              .timeout(patience, onTimeout: () => DjMood.calm));
    }
    return _genreMood(outgoing, incoming)
        .timeout(patience, onTimeout: () => DjMood.calm);
  }

  Future<void>? _dropsReady;

  /// Makes the drop sounds ahead of time, so no song change waits for them.
  Future<void> _makeDrops() async {
    try {
      final dir = await getTemporaryDirectory();
      for (final sound in DropSound.values) {
        await DropSynth.fileFor(sound, dir);
      }
    } catch (e) {
      AppLogger.log('drop sounds not made: $e', name: _logTag);
    }
  }

  Future<_MixBeats> _measureBeats(
      String outgoing, String incoming, int transitionMs) async {
    final features = AudioFeatureService.instance;
    final b = await features.beatGrid(incoming);
    final a = await features.beatGrid(
      outgoing,
      from: Duration(milliseconds: math.max(0, transitionMs - 25000)),
    );
    return (outgoing: a, incoming: b);
  }

  Future<_MixBeats> _beatsFor(Track outgoing, Track incoming) async {
    const none = (outgoing: null, incoming: null);
    final p = _prepared;
    if (p == null || p.$1 != outgoing.id || p.$2 != incoming.id) return none;
    return p.$3.timeout(const Duration(milliseconds: 1500),
        onTimeout: () => none);
  }

  /// Whether two known tempos are too far apart to blend without clashing.
  static bool tempoClash(double? bpmA, double? bpmB) {
    if (bpmA == null || bpmB == null || bpmA <= 0 || bpmB <= 0) return false;
    final ratio = bpmA / bpmB;
    return ratio < kRateMin || ratio > kRateMax;
  }

  /// Cut instead of blending when Smart DJ asked for a mid-song cut, or
  /// when the tempos are too far apart to blend without clashing. Calm songs
  /// always blend, except that every other clash drowns in reverb.
  static TransitionStyle chooseTransition({
    required bool smartCuts,
    required bool midSong,
    required DjMood mood,
    double? bpmA,
    double? bpmB,
    int turn = 0,
    bool rewind = false,
  }) {
    if (!smartCuts) return TransitionStyle.blend;
    final clash = tempoClash(bpmA, bpmB);
    if (mood == DjMood.calm) {
      return clash && turn.isOdd
          ? TransitionStyle.reverbWash
          : TransitionStyle.blend;
    }
    if (rewind && mood == DjMood.hype) return TransitionStyle.rewind;
    // The hard changes take turns. An echo or a wash needs the tempo.
    final timed = bpmA != null && bpmA > 0;
    final hard = switch (turn % 4) {
      0 => TransitionStyle.cut,
      1 => timed ? TransitionStyle.echoOut : TransitionStyle.cut,
      2 => TransitionStyle.backspin,
      _ => timed ? TransitionStyle.reverbWash : TransitionStyle.backspin,
    };
    return midSong || clash ? hard : TransitionStyle.blend;
  }

  /// The sampler sound for a hard change, if any: every third one gets one,
  /// so it stays a surprise.
  static DropSound? dropFor(int turn) => turn % 3 != 2
      ? null
      : DropSound.values[(turn ~/ 3) % DropSound.values.length];

  /// Blended-out songs are swept thin and muffled in turn.
  static double sweepFor(int turn) => turn.isEven ? kSweep : -kSweep;

  DspCrossfadeEngine({
    required GaplessQueueMixer mixer,
    required MusicAudioHandler audioHandler,
    required PlaylistDatabase db,
    required Future<List<String>> Function(Track) genresOf,
  })  : _mixer = mixer,
        _audioHandler = audioHandler,
        _genresOf = genresOf,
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

  /// True while a mix has turned a song down.
  /// Not once the listener has cancelled it, nor when it is stuck.
  bool get holdsVolume => mixHoldsVolume(
        running: _isCrossfading,
        cancelled: _activeRun != _runId,
        elapsed: _runStartedAt == null
            ? Duration.zero
            : now().difference(_runStartedAt!),
      );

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
    if (_isCrossfading && _overdue) {
      // The last mix is stuck; let it go so this one can run.
      AppLogger.log('the last mix is stuck; dropping it', name: _logTag);
      _runId++;
      _isCrossfading = false;
    }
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
    _activeRun = myRunId;
    _runStartedAt = now();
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
      final mood = await _moodFor(outgoing, incoming);
      final midSong = event.source == CrossfadeSource.midSongCut;
      if (midSong && mood == DjMood.calm) {
        AppLogger.log('too calm to cut; playing to the end', name: _logTag);
        _mixer.dropCut(outgoing.id);
        // The beats were measured around the cut.
        _prepared = null;
        _isCrossfading = false;
        final length = _mixer.player.duration;
        if (length != null) prepareNext(outgoing, incoming, length);
        return;
      }
      await _runCrossfade(
        runId: myRunId,
        outgoing: outgoing,
        incoming: incoming,
        mood: mood,
        startPositionMs: event.positionMs,
        crossfadeDurationMs: event.crossfadeDurationMs,
        midSong: midSong,
        musicEndMs: event.musicEndMs,
      );
      if (myRunId != _runId) _mixer.rearmMix(event.trackId);
    } catch (e, st) {
      AppLogger.log('crossfade failed: $e\n$st', name: _logTag);
    } finally {
      // A run dropped as stuck mustn't end the one that replaced it.
      if (_activeRun == myRunId) _isCrossfading = false;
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
    required DjMood mood,
    bool midSong = false,
    int? musicEndMs,
  }) async {
    if (runId != _runId) return;
    // 4.1.1 Look up the two BPMs.
    final beats = await _beatsFor(outgoing, incoming);
    final gridA = beats.outgoing;
    final gridB = beats.incoming;
    final bpmA = gridA?.bpm ?? await _db.getTrackBpm(outgoing.id);
    final bpmB = gridB?.bpm ?? await _db.getTrackBpm(incoming.id);
    if (runId != _runId) return;

    var style = chooseTransition(
      smartCuts: smartCuts,
      midSong: midSong,
      mood: mood,
      bpmA: bpmA,
      bpmB: bpmB,
      turn: _hardTurn,
      rewind: !_lastWasRewind && _random.nextDouble() < kRewindChance,
    );
    _lastWasRewind = style == TransitionStyle.rewind;
    // 4.1.2 Clamp the raw tempo ratio to ±8%. A hard change drops the
    // next song in at its own tempo.
    var blend = style == TransitionStyle.blend;
    final clash = tempoClash(bpmA, bpmB);
    var dropSound = blend ? null : dropFor(_hardTurn);
    // A DJ's rewind is often announced with a horn.
    if (style == TransitionStyle.rewind && _random.nextBool()) {
      dropSound ??= DropSound.airhorn;
    }
    if (dropSound != null && !_drops.allows(dropSound, mood)) dropSound = null;
    // A calm clash takes its turn even when it ends up as a short fade.
    if (!blend || clash) _hardTurn++;
    // Stretching a song can't hide a clash, so it is left at its own tempo.
    final rate = !blend || (smartCuts && clash)
        ? 1.0
        : _computeClampedRateRatio(bpmA: bpmA, bpmB: bpmB);
    AppLogger.log('mood: ${mood.name}${clash ? ", tempos clash" : ""}',
        name: _logTag);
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
    final deskA = DjChannel(playerA);
    final deskB = DjChannel(playerB);
    final playing = playerA.currentIndex;
    // The old song is still the one playing. Once it has ended, its player
    // has moved on to the next song by itself, and mixing that song into
    // itself would start it over.
    bool current() =>
        runId == _runId &&
        identical(_mixer.player, playerA) &&
        playerA.currentIndex == playing &&
        playerA.processingState != ProcessingState.completed;
    AudioPlayer? scratch;
    AudioPlayer? sampler;
    AudioPlayer? teaser;
    final held = _Held();
    Future<void>? aligning;
    StreamSubscription<bool>? pauses;
    var swapped = false;
    try {
      final source = await _mixer
          .buildSourceFor(incoming)
          .timeout(kLoadTimeout);
      final concatenationB = ConcatenatingAudioSource(children: [source]);
      await playerB.setAudioSource(concatenationB).timeout(kLoadTimeout);
      await playerB.setSpeed(rate);
      await playerB.setVolume(0.0);
      if (style == TransitionStyle.rewind) {
        teaser = EqualizerService.createPlayer();
        await teaser.setAudioSource(await _mixer.buildSourceFor(incoming));
        await teaser.setVolume(1.0);
      }
      if (!current()) {
        AppLogger.log('the next song loaded too late to mix in', name: _logTag);
        return;
      }

      final tempoMatched = blend &&
          bpmA != null &&
          bpmB != null &&
          (bpmA * speedA / bpmB - rate).abs() < 0.001;
      if (blend) {
        crossfadeDurationMs = blendLengthMs(
          lined: tempoMatched && gridA != null && gridB != null,
          requestedMs: musicEndMs == null ? crossfadeDurationMs : null,
        );
        if (smartCuts && clash) {
          crossfadeDurationMs = math.min(crossfadeDurationMs, kShortFadeMs);
        }
      }
      if (!midSong && musicEndMs != null) {
        // Everything is loaded with time in hand: let the song play on until
        // the mix is due.
        final wantMs =
            (blend ? crossfadeDurationMs : kHardChangeMs) + kMixSlackMs;
        while ((_remainingMs(playerA, musicEndMs) ?? 0) > wantMs) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (!current()) return;
        }
        if ((_remainingMs(playerA, musicEndMs) ?? 0) < kShortestBlendMs) return;
      }

      // A pause, whether from the app, a headset or a phone call, only
      // reaches the old song's player. Stop the mix with it, or the next song
      // would play on.
      pauses = playerA.playingStream.listen((playing) {
        if (!playing && !swapped && runId == _runId) cancel();
      });

      // 4.3 Bar-quantized beat alignment. We must respect the
      // runId token so a user-driven manual skip during the
      // bar-wait window cancels the crossfade cleanly.
      // Never run past the end of the outgoing song: if it ends
      // first, its player moves on by itself and the swap fights it.
      final remainingMs = _remainingMs(playerA, musicEndMs);
      final positionMs = (await deskA.clock())?.positionMs ??
          playerA.position.inMilliseconds.toDouble();
      final sinceRead = Stopwatch()..start();
      var scratchMs = 0;
      ExitPlan? exit;
      final teaseMs = rewindAtMs(gridB, bpmB);
      if (style == TransitionStyle.rewind) {
        final needs = teaseMs + ScratchSynth.lengthMs(bpmB) + 3500;
        if (remainingMs != null && remainingMs < needs) {
          style = TransitionStyle.cut;
        }
      } else if (!blend && style != TransitionStyle.cut) {
        exit = planExit(
          style: style,
          bpm: bpmA,
          untilBarMs: gridA?.untilBar(positionMs, speed: speedA) ??
              _computeBarDelayMs(
                currentBpm: bpmA,
                currentPositionMs: positionMs.round(),
              ).toDouble(),
          remainingMs: remainingMs,
        );
        // Too close to the end for the effect to play out: cut instead, or
        // fade quickly between calm songs.
        if (exit == null) {
          blend = mood == DjMood.calm;
          style = blend ? TransitionStyle.blend : TransitionStyle.cut;
          if (blend) crossfadeDurationMs = kShortFadeMs;
        }
      }
      final cut = style == TransitionStyle.cut;
      final rewind = style == TransitionStyle.rewind;
      AppLogger.log('transition: ${style.name}', name: _logTag);
      // The scratch player takes as long to be heard as any other.
      final scratchLeadMs = cut ? _startLatencyMs.round() : 0;
      if (cut) {
        try {
          const kinds = ScratchKind.values;
          final turn = _scratchTurn++;
          // In time with the song it is scratched over.
          final tempo = bpmA == null ? null : bpmA * speedA;
          scratch = AudioPlayer();
          final file = await ScratchSynth.fileFor(
            kinds[turn % kinds.length],
            await getTemporaryDirectory(),
            variant: turn ~/ kinds.length % 4,
            bpm: tempo,
          );
          await scratch.setFilePath(file.path);
          await scratch.setVolume(1.0);
          scratchMs = ScratchSynth.lengthMs(tempo).round();
        } catch (e) {
          // No scratch: the cut still happens, as a clean drop.
          AppLogger.log('scratch unavailable: $e', name: _logTag);
          final s = scratch;
          scratch = null;
          if (s != null) unawaited(s.dispose());
          scratchMs = 400;
        }
        crossfadeDurationMs = scratchLeadMs + scratchMs;
      } else {
        crossfadeDurationMs = fitCrossfadeMs(
          requestedMs: crossfadeDurationMs,
          remainingMs: remainingMs,
        );
      }
      if (dropSound != null) {
        // A sound that builds up to the drop needs the time to do it.
        final leadIn = exit == null ? 0 : exit.inMs + exit.captureMs;
        if (dropSound.leadMs > 0 && dropSound.leadMs > leadIn - 1000) {
          dropSound =
              _drops.allows(DropSound.laser, mood) ? DropSound.laser : null;
        }
        if (dropSound != null) sampler = await _loadDrop(dropSound);
      }
      // Loading the scratch takes a moment; the song has moved on since.
      final nowMs = positionMs + sinceRead.elapsedMilliseconds * speedA;
      var delayMs = gridA != null
          ? _barDelayFor(
              gridA,
              nowMs,
              speedA,
              // What plays before the moment that should land on the bar: the
              // scratch, or the next song's opening up to its first bar line.
              leadMs: cut
                  ? (scratchLeadMs + scratchMs).toDouble()
                  : _startLatencyMs +
                      (tempoMatched && gridB != null ? gridB.barMs / rate : 0),
            )
          : _computeBarDelayMs(
              currentBpm: bpmA,
              currentPositionMs: nowMs.round(),
            );
      // A cut's scratch ends on the bar, where the next song drops.
      if (cut && gridA == null) {
        delayMs = math.max(0, delayMs - scratchLeadMs - scratchMs);
      }
      if (blend) {
        (delayMs, crossfadeDurationMs) = fitBarDelay(
          delayMs: delayMs,
          crossfadeMs: crossfadeDurationMs,
          remainingMs: remainingMs,
        );
      } else if (!rewind &&
          remainingMs != null &&
          delayMs + crossfadeDurationMs > remainingMs - kEndMarginMs) {
        delayMs = 0;
      }
      if (exit != null) {
        // The effect is posted now and timed natively; the next song starts
        // just before the drop.
        exit = catchUp(
          exit,
          lateMs: sinceRead.elapsedMilliseconds,
          remainingMs: remainingMs,
        );
        unawaited(switch (style) {
          TransitionStyle.backspin =>
            deskA.backspin(inMs: exit.inMs, spinMs: exit.captureMs),
          TransitionStyle.reverbWash =>
            deskA.reverbWash(inMs: exit.inMs, captureMs: exit.captureMs),
          _ => deskA.echoOut(
              inMs: exit.inMs,
              captureMs: exit.captureMs,
              delayMs: exit.delayMs,
            ),
        });
        delayMs = math.max(
            0, (exit.inMs + exit.captureMs - _startLatencyMs - 130).round());
      }
      final sinceStart = Stopwatch()..start();
      AppLogger.log('bar-quantized delay: ${delayMs}ms', name: _logTag);
      if (sampler != null && exit != null) {
        unawaited(_playDrop(
          runId,
          sampler,
          dropSound!,
          inMs: exit.inMs + exit.captureMs,
        ));
      }
      if (delayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (!current()) {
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
      final swapBass = blend && crossfadeDurationMs >= 3000;
      if (swapBass) await deskB.move(bassDb: DjChannel.kBassCutDb);
      Future<void> startB() async {
        final sincePlay = Stopwatch()..start();
        unawaited(playerB.play());
        unawaited(_measureStartLatency(deskB, sincePlay, rate));
        await playerB.playerStateStream
            .firstWhere((st) =>
                st.playing && st.processingState == ProcessingState.ready)
            .timeout(const Duration(seconds: 8));
      }

      // A cut starts the next song during the scratch, so that its opening
      // isn't lost underneath.
      if (!cut && !rewind) await startB();
      if (!current()) return;
      if (rewind) {
        if (!await _rewindDrop(runId, current, playerA, playerB, teaser!,
            teaseMs, bpmB, startB, sampler, dropSound)) {
          return;
        }
      }

      if (cut) {
        if (sampler != null) {
          unawaited(_playDrop(runId, sampler, dropSound!,
              inMs: (scratchLeadMs + scratchMs).toDouble()));
        }
        if (!await _scratchCut(
            current, playerA, playerB, scratch, scratchLeadMs, scratchMs,
            startB)) {
          return;
        }
      }
      if (exit != null) {
        final dropMs = (exit.inMs + exit.captureMs).round();
        if (!await _exitDrop(current, playerB, sinceStart, dropMs,
            exit.tailMs.round())) {
          return;
        }
      }
      // Until its beats land, the incoming song stays silent.
      if (blend && tempoMatched && gridA != null && gridB != null) {
        // A short blend has no time to spare for it.
        held.silent = crossfadeDurationMs >= kShortestBlendMs;
        aligning = _alignBeats(
            runId, playerB, deskA, deskB, gridA, gridB, speedA, rate, held);
      }
      if (swapBass) {
        final now = (await deskA.clock())?.positionMs;
        final middle = crossfadeDurationMs / 2;
        final swapIn = now == null || gridA == null
            ? middle
            : gridA.barNearest(now, middle, speed: speedA);
        final beatMs = bpmA == null || bpmA <= 0 ? 500.0 : 60000 / bpmA;
        AppLogger.log(
          'bass swap in ${swapIn.round()}ms of ${crossfadeDurationMs}ms'
          '${gridA != null ? " (on the bar)" : ""}',
          name: _logTag,
        );
        // The bass changes hands within one beat, then the outgoing song
        // is filtered away until it has gone.
        final sweep = sweepFor(_blendTurn++);
        AppLogger.log('sweeping out ${sweep > 0 ? "thin" : "muffled"}',
            name: _logTag);
        unawaited(deskA.move(
            inMs: swapIn, rampMs: beatMs, bassDb: DjChannel.kBassCutDb));
        unawaited(deskB.move(inMs: swapIn, rampMs: beatMs, bassDb: 0));
        unawaited(deskA.move(
          inMs: swapIn,
          rampMs: math.max(500, crossfadeDurationMs - swapIn),
          filter: sweep,
        ));
      }

      if (swapBass && tempoMatched && gridA != null && smartCuts) {
        // The bass changing hands is a blend's drop, so it can be marked too.
        final sound = blendSoundFor(_blendTurn);
        if (sound != null && _drops.allows(sound, mood)) {
          final loaded = await _loadDrop(sound, volume: kBlendDropVolume);
          if (loaded != null) {
            final now = (await deskA.clock())?.positionMs;
            unawaited(_playDrop(runId, loaded, sound,
                inMs: now == null
                    ? crossfadeDurationMs / 2
                    : gridA.barNearest(now, crossfadeDurationMs / 2,
                        speed: speedA)));
          }
        }
      }

      var elapsedMs = 0;
      var entry = 0.0;
      final stopwatch = Stopwatch()..start();
      while (blend && elapsedMs < crossfadeDurationMs) {
        if (!current()) {
          final ended = runId == _runId && identical(_mixer.player, playerA);
          // The old song ran out with the new one already up: carry on with
          // the new one.
          if (ended && elapsedMs > crossfadeDurationMs * 0.4) break;
          AppLogger.log('superseded mid-crossfade; abort', name: _logTag);
          return;
        }
        final t = elapsedMs / crossfadeDurationMs;
        if (t >= kNudgeUntil) held.over = true;
        final gainA = fadeOut(t);
        // Let go of a held song gently, not at the level the fade is at.
        if (!held.silent) entry = math.min(1.0, entry + kEntryStep);
        final gainB = fadeIn(t) * entry;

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
      if (blend) await playerB.setVolume(1.0);
      // After a hard change the new song is ducked under the drop sound.
      final ducking = !blend && sampler != null
          ? _duck(() => runId == _runId, playerB,
              (sampler.duration?.inMilliseconds ?? 2000) - dropSound!.leadMs)
          : null;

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
      //
      // Once the old song is silenced every step must run, whatever fails:
      // the mixer and the notification move to the new song, and the
      // completion listener comes back, or the queue stops after this song.
      swapped = true;
      try {
        _audioHandler.handingOver = true;
        try {
          await playerA.stop();
          await playerA.setAudioSource(
            ConcatenatingAudioSource(children: []),
          );
        } catch (e) {
          // The old song is already silent; the new one must still take over.
          AppLogger.log('retiring the old player: $e', name: _logTag);
        }
        try {
          await _audioHandler.replacePlayer(playerB);
        } catch (e, st) {
          AppLogger.log('handing the new song to the handler: $e\n$st',
              name: _logTag);
        } finally {
          _audioHandler.handingOver = false;
        }
        try {
          await _mixer.adoptPlayer(playerB, incoming, source: source);
        } catch (e, st) {
          AppLogger.log('handing the new song to the mixer: $e\n$st',
              name: _logTag);
        }
      } finally {
        // Re-establish the completion listener now that the new
        // player (playerB, now the primary) is fully wired up.
        onAfterSwap?.call();
      }

      await deskB.reset(rampMs: 300);
      await aligning;
      await ducking;

      // 4.4 Linear tempo normalization. Ramp the rate from
      // `rate` back to 1.0 over 4 seconds, then snap to
      // exactly 1.0 to drop floating-point drift.
      var rampElapsedMs = 0;
      while (rate != 1.0 && rampElapsedMs < kNormalizeRamp.inMilliseconds) {
        if (runId != _runId) break;
        final t = rampElapsedMs / kNormalizeRamp.inMilliseconds;
        final interpolated = rate + (t * (1.0 - rate));
        await playerB.setSpeed(interpolated);
        await Future<void>.delayed(kNormalizeStep);
        rampElapsedMs += kNormalizeStep.inMilliseconds;
      }
      await playerB.setSpeed(1.0);
      AppLogger.log('normalization ramp complete; speed snapped to 1.0x',
          name: _logTag);
    } catch (e, st) {
      AppLogger.log('crossfade pipeline error: $e\n$st', name: _logTag);
      rethrow;
    } finally {
      held.over = true;
      unawaited(pauses?.cancel());
      final t = teaser;
      if (t != null) unawaited(_safeDisposePlayer(t));
      if (!swapped && sampler != null) {
        unawaited(sampler.dispose().catchError((_) {}));
      }
      final s = scratch;
      if (s != null) {
        // Let the tail of the scratch finish, then let it go.
        unawaited(Future<void>.delayed(const Duration(milliseconds: 400))
            .then((_) => s.dispose())
            .catchError((_) {}));
      }
      if (!swapped) {
        // The swap never happened: make sure the song still playing can be
        // heard, then drop playerB. Leaving playerA faded out is what made
        // music play on in silence. The song comes back first: letting a
        // player go can wait on a load that never finishes.
        if (identical(_mixer.player, playerA)) {
          for (final step in <Future<void> Function()>[
            () => playerA.setVolume(1.0),
            () => deskA.reset(),
            // A cancelled cut may have left the record braking.
            () async {
              if (playerA.speed != speedA) await playerA.setSpeed(speedA);
            },
            () async {
              if (playerA.pitch != pitchA) await playerA.setPitch(pitchA);
            },
          ]) {
            try {
              await step().timeout(const Duration(seconds: 2));
            } catch (_) {}
          }
        }
        unawaited(_safeDisposePlayer(playerB));
      } else {
        try {
          await playerB.setVolume(1.0);
          await playerB.setSpeed(1.0);
        } catch (_) {}
      }
    }
  }

  /// The DJ cut: the next song runs silently while the scratch plays
  /// over the outgoing song, which drops away and then brakes like a record
  /// being slowed by hand; then the next song slams in. The scratch is heard
  /// [leadMs] after it is started. Returns false if the listener stepped in.
  Future<bool> _scratchCut(
    bool Function() current,
    AudioPlayer playerA,
    AudioPlayer playerB,
    AudioPlayer? scratch,
    int leadMs,
    int scratchMs,
    Future<void> Function() startB,
  ) async {
    final speed0 = playerA.speed;
    final pitch0 = playerA.pitch;
    if (scratch != null) unawaited(scratch.play());
    final sw = Stopwatch()..start();
    Future<bool>? started;
    final dropMs = leadMs + scratchMs;
    while (sw.elapsedMilliseconds < dropMs) {
      if (sw.elapsedMilliseconds >= dropMs - _startLatencyMs - 60) {
        started ??= startB().then((_) => true, onError: (_) => false);
      }
      if (!current()) {
        AppLogger.log('superseded mid-cut; abort', name: _logTag);
        try {
          await scratch?.stop();
        } catch (_) {}
        return false;
      }
      final t = math.max(0, sw.elapsedMilliseconds - leadMs) / scratchMs;
      // The song keeps its beat for the first half, so that the scratch is
      // heard in time with it.
      final brake = math.max(0.0, t * 2 - 1);
      try {
        await playerA.setVolume(1.0 - 0.8 * t);
        if (brake > 0) {
          await playerA.setSpeed(speed0 * (1.0 - 0.3 * brake));
          await playerA.setPitch(pitch0 * (1.0 - 0.3 * brake));
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    started ??= startB().then((_) => true, onError: (_) => false);
    if (!await started || !current()) return false;
    // The drop.
    await playerA.setVolume(0.0);
    await playerB.setVolume(1.0);
    return true;
  }

  /// How far into the next song a rewind scratches it: on a bar line, a few
  /// seconds in.
  static double rewindAtMs(BeatGrid? grid, double? bpm) {
    if (grid == null && (bpm == null || bpm <= 0)) return 4000;
    final bar = 240000 / (grid?.bpm ?? bpm!);
    var at = (grid?.barMs ?? 0) % bar;
    while (at < 3000) {
      at += bar;
    }
    return at;
  }

  /// The rewind: [teaser] plays the next song over the cut-off old one, is
  /// scratched to its own beat at [teaseMs] and falls silent, and [playerB]
  /// drops it again from the start. Returns false if the listener stepped in.
  Future<bool> _rewindDrop(
    int runId,
    bool Function() current,
    AudioPlayer playerA,
    AudioPlayer playerB,
    AudioPlayer teaser,
    double teaseMs,
    double? bpm,
    Future<void> Function() startB,
    AudioPlayer? sampler,
    DropSound? dropSound,
  ) async {
    unawaited(teaser.play());
    final desk = DjChannel(teaser);
    await teaser.playerStateStream
        .firstWhere(
            (st) => st.playing && st.processingState == ProcessingState.ready)
        .timeout(const Duration(seconds: 8));
    await Future<void>.delayed(
        Duration(milliseconds: math.max(0, _startLatencyMs.round() - 60)));
    for (var v = 0.75; v >= 0; v -= 0.25) {
      if (!current()) return false;
      await playerA.setVolume(v);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    // The position settles shortly after playback starts.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!current()) return false;
    final at = (await desk.clock())?.positionMs ??
        teaser.position.inMilliseconds.toDouble();
    final since = Stopwatch()..start();
    final inMs = math.max(600.0, teaseMs - at);
    final scratchMs = ScratchSynth.lengthMs(bpm);
    unawaited(desk.scratch(
        inMs: inMs, scratchMs: scratchMs, beats: ScratchSynth.timing(bpm).beats));
    AppLogger.log('rewind: scratching in ${inMs.round()}ms', name: _logTag);
    final dropMs = (inMs + scratchMs).round();
    if (sampler != null) {
      unawaited(_playDrop(runId, sampler, dropSound!, inMs: dropMs.toDouble()));
    }
    while (since.elapsedMilliseconds < dropMs - _startLatencyMs - 60) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      if (!current()) return false;
    }
    await startB();
    if (!current()) return false;
    return _exitDrop(current, playerB, since, dropMs, 0);
  }

  /// The drop after an exit: the next song starts silently and comes up at [dropMs]
  /// on [since], the moment the outgoing song is natively cut to its effect.
  /// Returns once that has faded, or false if the listener stepped in.
  Future<bool> _exitDrop(
    bool Function() current,
    AudioPlayer playerB,
    Stopwatch since,
    int dropMs,
    int tailMs,
  ) async {
    final wait = dropMs - since.elapsedMilliseconds;
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    if (!current()) return false;
    await playerB.setVolume(1.0);
    AppLogger.log('drop, ${since.elapsedMilliseconds - dropMs}ms late',
        name: _logTag);
    while (since.elapsedMilliseconds < dropMs + tailMs) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (!current()) return false;
    }
    return true;
  }

  /// Turns [player] down for about [ms] while a drop sound plays over it,
  /// then brings it back up.
  Future<void> _duck(
      bool Function() keep, AudioPlayer player, int ms) async {
    const upMs = 500;
    final sw = Stopwatch()..start();
    try {
      await player.setVolume(kDuck);
      while (sw.elapsedMilliseconds < ms) {
        if (!keep()) return;
        final up = (sw.elapsedMilliseconds - (ms - upMs)) / upMs;
        if (up > 0) {
          await player.setVolume(kDuck + (1 - kDuck) * math.min(1.0, up));
        }
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
      await player.setVolume(1.0);
    } catch (_) {}
  }

  /// What marks the bass changing hands in a blend: a riser into every
  /// third one.
  static DropSound? blendSoundFor(int turn) =>
      turn % 3 == 1 ? DropSound.riser : null;

  Future<AudioPlayer?> _loadDrop(DropSound sound,
      {double volume = kDropVolume}) async {
    final player = AudioPlayer();
    try {
      final file = await DropSynth.fileFor(sound, await getTemporaryDirectory());
      await player.setFilePath(file.path);
      await player.setVolume(volume);
      return player;
    } catch (e) {
      // The change still happens, just without the sound.
      AppLogger.log('drop sound unavailable: $e', name: _logTag);
      unawaited(player.dispose().catchError((_) {}));
      return null;
    }
  }

  /// Plays a loaded [sound] so that it hits [inMs] from now, then lets the
  /// player go. Stops early if the listener steps in.
  Future<void> _playDrop(int runId, AudioPlayer player, DropSound sound,
      {required double inMs}) async {
    bool going() => runId == _runId;
    try {
      final wait = (inMs - sound.leadMs - _startLatencyMs).round();
      if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
      if (!going()) return;
      AppLogger.log('drop sound: ${sound.name}', name: _logTag);
      _drops.played(sound);
      unawaited(player.play().catchError((_) {}));
      final length = player.duration?.inMilliseconds ?? 2000;
      final playing = Stopwatch()..start();
      while (playing.elapsedMilliseconds < length + _startLatencyMs + 200) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (!going()) return;
      }
    } catch (e) {
      AppLogger.log('drop sound stopped: $e', name: _logTag);
    } finally {
      unawaited(player.dispose().catchError((_) {}));
    }
  }

  /// Works out how long the player took from play() to sound, so the next
  /// transition can start its song on time.
  Future<void> _measureStartLatency(
      DjChannel desk, Stopwatch sincePlay, double speed) async {
    // The position settles shortly after playback starts.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final before = sincePlay.elapsedMicroseconds;
    final clock = await desk.clock();
    if (clock == null) return;
    final at = (before + sincePlay.elapsedMicroseconds) / 2000;
    final ms = startLatency(
        elapsedMs: at, positionMs: clock.positionMs, speed: speed);
    if (ms == null) return;
    _startLatencyMs = ms;
    AppLogger.log('start latency ${ms.round()}ms', name: _logTag);
  }

  /// The wait before sound, given where the song had got to [elapsedMs] after
  /// play(). Null when the numbers can't be right.
  static double? startLatency({
    required double elapsedMs,
    required double positionMs,
    required double speed,
  }) {
    if (positionMs <= 0 || speed <= 0) return null;
    final ms = elapsedMs - positionMs / speed;
    return ms < 0 || ms > 1500 ? null : ms;
  }

  /// Slides the incoming song onto the outgoing one's beat, by playing it
  /// slightly fast or slow for a moment. It stays silent through [held] until
  /// it is close enough not to clash, and is kept there until the blend is
  /// nearly over.
  Future<void> _alignBeats(
    int runId,
    AudioPlayer playerB,
    DjChannel deskA,
    DjChannel deskB,
    BeatGrid gridA,
    BeatGrid gridB,
    double speedA,
    double rate,
    _Held held,
  ) async {
    Future<double?> error() async {
      final (a, b) = await (deskA.clock(), deskB.clock()).wait;
      if (a == null || b == null) return null;
      return BeatGrid.beatErrorMs(
        outgoing: gridA,
        outgoingMs: a.positionMs + (b.nanos - a.nanos) / 1e6 * speedA,
        incoming: gridB,
        incomingMs: b.positionMs,
      );
    }

    Future<void> pause(int ms) =>
        Future<void>.delayed(Duration(milliseconds: ms));

    try {
      // The position settles shortly after playback starts.
      await pause(700);
      for (var pass = 0; runId == _runId && !held.over; pass++) {
        final off = await error();
        if (off == null) return;
        AppLogger.log('beats ${off.toStringAsFixed(0)}ms apart', name: _logTag);
        // Two tries in silence; after that, late is better than absent.
        if (off.abs() <= kClashMs || pass >= 2) held.silent = false;
        final nudge = nudgeFor(off, pass: pass, silent: held.silent);
        if (nudge == 0) {
          await pause(1000);
          continue;
        }
        await playerB.setSpeed(rate + nudge);
        await pause((off / nudge).round());
        if (runId != _runId) return;
        await playerB.setSpeed(rate);
        // Let the change work through the player's buffer before checking.
        await pause(900);
      }
    } catch (e) {
      AppLogger.log('beat alignment stopped: $e', name: _logTag);
    } finally {
      held.silent = false;
    }
  }

  /// The speed change that closes a gap of [off] ms between the beats: quick
  /// while the song is still silent, gentler once it is heard, none when it
  /// is close enough.
  static double nudgeFor(double off, {required int pass, required bool silent}) {
    if (off.abs() < kInTimeMs) return 0;
    final size = silent
        ? kSilentNudge
        : pass < 2
            ? kNudge
            : kDriftNudge;
    return size * off.sign;
  }

  static int _barDelayFor(BeatGrid grid, double positionMs, double speed,
          {required double leadMs}) =>
      (grid.untilBar(positionMs, speed: speed, leadMs: leadMs) - leadMs)
          .round();

  /// Makes room for the wait until the bar line by shortening the blend,
  /// unless that would leave less than [kShortestBlendMs] of it.
  static (int, int) fitBarDelay({
    required int delayMs,
    required int crossfadeMs,
    required int? remainingMs,
  }) {
    if (remainingMs == null) return (delayMs, crossfadeMs);
    final room = remainingMs - kEndMarginMs - delayMs;
    if (room >= crossfadeMs) return (delayMs, crossfadeMs);
    if (room >= kShortestBlendMs) return (delayMs, room);
    return (0, crossfadeMs);
  }

  /// Times an exit so the next song drops on a bar line. An echo or a wash
  /// takes two bars of the outgoing song (less when time is short) and then
  /// fades; a backspin takes four beats and leaves nothing behind. Null
  /// when the outgoing song ends too soon, or an echo has no tempo.
  static ExitPlan? planExit({
    required TransitionStyle style,
    required double? bpm,
    required double untilBarMs,
    required int? remainingMs,
  }) {
    final spin = style == TransitionStyle.backspin;
    final timed = bpm != null && bpm > 0;
    if (!timed && !spin) return null;
    final beat = timed ? 60000 / bpm : 500.0;
    final bar = 4 * beat;
    final delay = 0.75 * beat;
    final tail = switch (style) {
      TransitionStyle.backspin => 150.0,
      TransitionStyle.reverbWash => 6000.0,
      _ => math.min(12 * delay, 6000.0),
    };
    final captures =
        spin ? [(4 * beat).clamp(1400.0, 2200.0)] : [2 * bar, bar, bar / 2];
    final notice = spin ? kSpinNoticeMs : 0.0;
    for (final capture in captures) {
      final start = notice + (untilBarMs - capture - notice) % bar;
      if (remainingMs == null ||
          start + capture + tail <= remainingMs - kEndMarginMs) {
        return (inMs: start, captureMs: capture, delayMs: delay, tailMs: tail);
      }
    }
    return null;
  }

  /// Takes the time spent loading off the wait. When that has used it all up,
  /// the exit moves to the next bar line if the song lasts that long.
  static ExitPlan catchUp(
    ExitPlan plan, {
    required int lateMs,
    required int? remainingMs,
  }) {
    var start = plan.inMs;
    final bar = plan.delayMs / 0.75 * 4;
    if (start < lateMs &&
        (remainingMs == null ||
            start + bar + plan.captureMs + plan.tailMs <=
                remainingMs - kEndMarginMs)) {
      start += bar;
    }
    return (
      inMs: math.max(0, start - lateMs),
      captureMs: plan.captureMs,
      delayMs: plan.delayMs,
      tailMs: plan.tailMs,
    );
  }

  /// Time left in [player]'s current song, when known.
  static int? _remainingMs(AudioPlayer player, [int? musicEndMs]) {
    final d = player.duration?.inMilliseconds;
    if (d == null) return null;
    return math.min(d, musicEndMs ?? d) - player.position.inMilliseconds;
  }

  /// Leaves this much of the outgoing song after the crossfade.
  static const int kEndMarginMs = 600;

  /// The crossfade length that fits: the requested length (3–20 s),
  /// shortened so it ends before the outgoing song does.
  /// How long a blend should be. [lined] songs keep time with each other, so
  /// they can run together for long.
  static int blendLengthMs({required bool lined, int? requestedMs}) {
    final most = lined ? kCrossfadeDuration.inMilliseconds : kLooseBlendMs;
    return requestedMs == null ? most : math.min(most, requestedMs);
  }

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

  /// The old song's level through a blend. It holds nearly full until the
  /// new one is well established, so both are clearly heard together, and
  /// then goes.
  static double fadeOut(double t) => fadeIn(1 - t);

  /// The new song's level through a blend: up to [kTogether] in the first
  /// third, level with the old song through the middle, then full.
  static double fadeIn(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    if (t < 0.35) return kTogether * math.sin(t / 0.35 * math.pi / 2);
    if (t < 0.65) return kTogether;
    return kTogether + (1 - kTogether) * (t - 0.65) / 0.35;
  }

  /// How loud each song is while both play. Their basses never play at once,
  /// which leaves room for them to be this loud.
  static const double kTogether = 0.85;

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

/// Whether the incoming song is being kept silent while it finds the beat.
class _Held {
  bool silent = false;

  /// The blend is ending, so there is nothing left to line up with.
  bool over = false;
}
