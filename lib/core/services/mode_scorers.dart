import '../../domain/entities/video.dart';
import 'country_bonus_service.dart';
import 'genre_proximity_graph.dart';

/// Immutable bundle of all the shared dependencies and anchor
/// state that the mode scorers need. Constructed once per
/// `resolveNext` call and passed to every scorer so each one
/// runs in isolation without holding a back-pointer to the
/// full `AutoDjRoutingService`.
///
/// The function fields (`cooldownPenalty`, `matrixWeight`, …)
/// are closures bound to the service's live state — they read
/// the spider-web cooldown queue, the matrix artist set, the
/// session rotation counter, etc. This keeps the scorers pure
/// while still letting them react to live session state.
class ScoringContext {
  // ── Anchor state (locked at resolveNext entry) ──
  final String? anchorGenre;
  final String? anchorCountry;
  final int? anchorYear;
  final List<String> anchorSubGenres;

  /// Full anchor genre set (primary + subGenres) used by
  /// [deepCutsScore] for the Jaccard-like overlap denominator.
  final Set<String> anchorGenres;

  /// BFS depth-1 genre set (or user-curated sub-genres) used by
  /// [sameGenreScore] as the rotation lookup. Built by the caller
  /// before constructing the context.
  final Set<String> rotationSet;

  // ── User taste signals ──
  final Set<String> topLikedArtistsLower;
  final Set<String> topLikedGenresLower;
  final Map<String, int> sessionArtistPlayCount;

  // ── Recent-session state for meta-signals ──
  final List<String> recentArtistsLower;
  final String? seedArtistLower;

  // ── Infrastructure (shared graph + country service) ──
  final GenreProximityGraph graph;
  final CountryBonusService? countryBonusService;

  // ── Service-state closures ──

  /// Artist cooldown penalty:
  ///   distance 1  → 0.0 (hard block)
  ///   distance 2-10 → 0.05
  ///   distance >10 → 1.0
  final double Function(String? author) cooldownPenalty;

  /// Matrix weight: matrix artist → 2.125, non-matrix → 1.0.
  final double Function(String? author) matrixWeight;

  /// Artist decay penalty over the last 3 plays:
  ///   history[0] → 0.15, [1] → 0.40, [2] → 0.65, else → 1.0.
  final double Function(Track candidate) artistDecayPenalty;

  /// Rotation block check: true when the artist has played
  /// ≥ 2 times this session AND < 10 unique artists seen.
  final bool Function(String? author) isRotationBlocked;

  /// Region lock check: true when the candidate is in a
  /// different region from the seed and the mutation roll
  /// has not bypassed the lock.
  final bool Function({
    required String? seedCountry,
    required String? candidateCountry,
    bool bypassCountryLock,
  }) isRegionLocked;

  /// Sub-genre match check: true when the candidate's genre
  /// is in the anchor's curated sub-genre set.
  bool subGenreMatches(String? candidateGenre) =>
      anchorSubGenres.isNotEmpty &&
      candidateGenre != null &&
      anchorSubGenres.contains(candidateGenre);

  const ScoringContext({
    required this.anchorGenre,
    required this.anchorCountry,
    required this.anchorYear,
    required this.anchorSubGenres,
    required this.anchorGenres,
    required this.rotationSet,
    required this.topLikedArtistsLower,
    required this.topLikedGenresLower,
    required this.sessionArtistPlayCount,
    required this.recentArtistsLower,
    required this.seedArtistLower,
    required this.graph,
    required this.countryBonusService,
    required this.cooldownPenalty,
    required this.matrixWeight,
    required this.artistDecayPenalty,
    required this.isRotationBlocked,
    required this.isRegionLocked,
  });
}

// ════════════════════════════════════════════════════════════════
//  PER-MODE SCORERS
//  Each returns `null` when the candidate is dropped by the
//  mode's hard gate (proximity floor, era window, country match,
//  overlap minimum, etc.). A non-null return is in [0.0, 1.0]
//  BEFORE the cooldown/matrix multipliers — those are applied
//  inside each scorer so the returned value is the final score
//  the mode would produce.
// ════════════════════════════════════════════════════════════════

/// **Similar Songs**: BFS genre proximity × regional cost ×
/// cooldown × matrix weight.
///
/// Returns `null` when:
/// - The candidate is region-locked.
/// - `genreSim < 0.30` (anti-veer gate).
/// - `finalScore <= 0.0` (hard-cooled distance-1 artist).
double? similarSongsScore(ScoringContext ctx, Track candidate,
    {bool bypassCountryLock = false}) {
  if (ctx.isRegionLocked(
    seedCountry: ctx.anchorCountry,
    candidateCountry: candidate.country,
    bypassCountryLock: bypassCountryLock,
  )) {
    return null;
  }

  double genreSim =
      ctx.graph.getTransitiveProximity(ctx.anchorGenre, candidate.genre);
  if (ctx.subGenreMatches(candidate.genre)) {
    genreSim = 1.0;
  }
  if (genreSim < 0.30) return null;

  final double regionalCost = ctx.countryBonusService
          ?.scoreFor(ctx.anchorCountry, candidate.country) ??
      1.0;
  final double cooldown = ctx.cooldownPenalty(candidate.author);
  final double matrix = ctx.matrixWeight(candidate.author);

  final double score = genreSim * regionalCost * cooldown * matrix;
  if (score <= 0.0) return null;
  return score;
}

/// **Same Genre**: max-proximity-over-rotation-set × artist decay
/// × country bonus × cooldown × matrix weight.
///
/// Returns `null` when:
/// - The candidate is region-locked.
/// - `proximity < 0.20` (anti-veer gate).
/// - `finalScore <= 0.0`.
double? sameGenreScore(ScoringContext ctx, Track candidate,
    {bool bypassCountryLock = false}) {
  if (ctx.isRegionLocked(
    seedCountry: ctx.anchorCountry,
    candidateCountry: candidate.country,
    bypassCountryLock: bypassCountryLock,
  )) {
    return null;
  }

  final normGenre = candidate.genre;
  double proximity = 0.0;
  if (normGenre != null && ctx.rotationSet.contains(normGenre)) {
    proximity = 1.0;
  } else {
    for (final g in ctx.rotationSet) {
      final p = ctx.graph.getTransitiveProximity(g, normGenre);
      if (p > proximity) proximity = p;
    }
  }
  if (ctx.subGenreMatches(normGenre)) {
    proximity = 1.0;
  }
  if (proximity < 0.20) return null;

  final double aPenalty = ctx.artistDecayPenalty(candidate);
  final double cBonus = ctx.countryBonusService
          ?.scoreFor(ctx.anchorCountry, candidate.country) ??
      1.0;
  final double cooldown = ctx.cooldownPenalty(candidate.author);
  final double matrix = ctx.matrixWeight(candidate.author);

  final double score = proximity * aPenalty * cBonus * cooldown * matrix;
  if (score <= 0.0) return null;
  return score;
}

/// **Time Travel**: era score (±5 → 1.0, ±10 → 0.5) × genre
/// boost × cooldown × matrix weight.
///
/// Returns `null` when:
/// - The candidate has no year.
/// - `yearDelta > 10` (outside era window).
/// - `finalScore <= 0.0`.
double? timeTravelScore(ScoringContext ctx, Track candidate,
    {bool bypassCountryLock = false}) {
  if (ctx.isRegionLocked(
    seedCountry: ctx.anchorCountry,
    candidateCountry: candidate.country,
    bypassCountryLock: bypassCountryLock,
  )) {
    return null;
  }

  final int? candYear = candidate.year;
  if (candYear == null || ctx.anchorYear == null) return null;
  final int yearDelta = (candYear - ctx.anchorYear!).abs();

  double eraScore;
  if (yearDelta <= 5) {
    eraScore = 1.0;
  } else if (yearDelta <= 10) {
    eraScore = 0.5;
  } else {
    return null;
  }

  // Sub-genre proximity boost (genre-agnostic mode, but a
  // re-anchored session still rewards taste alignment).
  double genreBoost = 1.0;
  if (ctx.subGenreMatches(candidate.genre)) {
    genreBoost = 1.0;
  }

  final double cooldown = ctx.cooldownPenalty(candidate.author);
  final double matrix = ctx.matrixWeight(candidate.author);

  final double score = eraScore * genreBoost * cooldown * matrix;
  if (score <= 0.0) return null;
  return score;
}

/// **Country Tour**: exact-country (1.0) or same-region (0.6) ×
/// sub-genre bonus (+0.20) × cooldown × matrix weight.
///
/// Returns `null` when:
/// - Candidate has no country.
/// - Different region / non-tour match.
/// - `finalScore <= 0.0`.
double? countryTourScore(ScoringContext ctx, Track candidate,
    {bool bypassCountryLock = false}) {
  final String? candCountry = candidate.country;
  if (candCountry == null || ctx.anchorCountry == null) return null;

  final candNorm = candCountry.trim().toUpperCase();
  final seedNorm = ctx.anchorCountry!.trim().toUpperCase();

  double countryScore;
  if (candNorm == seedNorm) {
    countryScore = 1.0;
  } else if (ctx.countryBonusService != null &&
      !bypassCountryLock &&
      ctx.countryBonusService!.regionFor(seedNorm) != null &&
      ctx.countryBonusService!.regionFor(seedNorm) ==
          ctx.countryBonusService!.regionFor(candNorm)) {
    countryScore = 0.6;
  } else {
    return null;
  }

  if (ctx.subGenreMatches(candidate.genre)) {
    countryScore = (countryScore + 0.20).clamp(0.0, 1.0);
  }

  final double cooldown = ctx.cooldownPenalty(candidate.author);
  final double matrix = ctx.matrixWeight(candidate.author);

  final double score = countryScore * cooldown * matrix;
  if (score <= 0.0) return null;
  return score;
}

/// **Deep Cuts**: Jaccard-like genre overlap × cooldown × matrix
/// weight. Blocks Top-5 Liked artists and artists played ≥ 3
/// times this session (stricter rotation cap for discovery).
///
/// Returns `null` when:
/// - Candidate has no genres.
/// - `overlap < 2` (minimum 2-genre overlap).
/// - Artist is in Top-5 Liked.
/// - Artist has been played ≥ 3 times this session.
/// - `finalScore <= 0.0`.
double? deepCutsScore(ScoringContext ctx, Track candidate,
    {List<String>? candidateGenres}) {
  final List<String> genres = candidateGenres ??
      (candidate.genre != null
          ? <String>[candidate.genre!]
          : const <String>[]);
  if (genres.isEmpty) return null;

  final Set<String> candGenreSet = genres.toSet();
  final int overlap = ctx.anchorGenres.intersection(candGenreSet).length;
  if (overlap < 2) return null;

  final String? author = candidate.author;
  if (author != null && author.trim().isNotEmpty) {
    final authorLower = author.trim().toLowerCase();
    if (ctx.topLikedArtistsLower.contains(authorLower)) return null;
    if ((ctx.sessionArtistPlayCount[authorLower] ?? 0) >= 3) return null;
  }

  final int denom = ctx.anchorGenres.length > candGenreSet.length
      ? ctx.anchorGenres.length
      : candGenreSet.length;
  final double overlapScore = overlap / denom;

  final double cooldown = ctx.cooldownPenalty(candidate.author);
  final double matrix = ctx.matrixWeight(candidate.author);

  final double score = overlapScore * cooldown * matrix;
  if (score <= 0.0) return null;
  return score;
}

/// **Same Artist**: year-distance weight for the roulette wheel.
/// Not a gate — always returns a non-negative weight.
///
///   Δ=0 → 1.0, Δ=1 → 0.7, Δ=2 → 0.55, Δ=3 → 0.4,
///   Δ=4 → 0.3, Δ≥5 → 0.2
double sameArtistWeight(ScoringContext ctx, Track candidate) {
  final int? candYear = candidate.year;
  if (candYear == null || ctx.anchorYear == null) return 0.2;
  final int delta = (candYear - ctx.anchorYear!).abs();
  switch (delta) {
    case 0:
      return 1.0;
    case 1:
      return 0.7;
    case 2:
      return 0.55;
    case 3:
      return 0.4;
    case 4:
      return 0.3;
    default:
      return 0.2;
  }
}

// ════════════════════════════════════════════════════════════════
//  SMART DJ META-CONTROLLER
// ════════════════════════════════════════════════════════════════

/// Context-aware weight set for the Smart DJ blend. The weights
/// shift based on session state — genre fatigue, session depth,
/// anchor age, and sub-genre richness all push the blend toward
/// different modes.
///
/// All weights are non-negative and sum to 1.0. The blend is a
/// simple weighted average:
///
///   finalScore = Σ (wᵢ × modeScoreᵢ)
///
/// A mode whose gate drops a candidate contributes 0.0 for that
/// candidate (not null), so the remaining modes still compete.
class SessionWeights {
  final double sameGenre;
  final double similar;
  final double timeTravel;
  final double country;
  final double deepCuts;
  final double markov;
  final double affinity;
  final double diversity;

  const SessionWeights({
    required this.sameGenre,
    required this.similar,
    required this.timeTravel,
    required this.country,
    required this.deepCuts,
    required this.markov,
    required this.affinity,
    required this.diversity,
  });

  /// Default balanced weights — close to equal contribution
  /// from each signal. Used when session context is neutral.
  static const SessionWeights balanced = SessionWeights(
    sameGenre: 0.18,
    similar: 0.18,
    timeTravel: 0.10,
    country: 0.10,
    deepCuts: 0.10,
    markov: 0.14,
    affinity: 0.10,
    diversity: 0.10,
  );

  /// Computes context-aware weights from the session state.
  ///
  /// The weight shifts are relative — each one nudges the
  /// balanced set up or down, then the whole set is re-normalised
  /// to sum to 1.0 so the blend stays a proper average.
  static SessionWeights computeFrom(SessionContext ctx) {
    double wGenre = 0.18;
    double wSimilar = 0.18;
    double wTime = 0.10;
    double wCountry = 0.10;
    double wDeep = 0.10;
    double wMarkov = 0.14;
    double wAffinity = 0.10;
    double wDiversity = 0.10;

    // Anchor is old → lean on time-travel, ease off genre.
    if (ctx.anchorIsOldSchool) {
      wTime += 0.06;
      wGenre -= 0.04;
    }

    // Genre fatigue: last N tracks all same genre → push
    // discovery (deep cuts) and pull back genre reinforcement.
    if (ctx.genreFatigue) {
      wDeep += 0.08;
      wGenre -= 0.06;
      wSimilar -= 0.04;
    }

    // User's Top-5 Liked heavily skewed to one country →
    // amplify country-tour.
    if (ctx.countrySkew) {
      wCountry += 0.04;
    }

    // Cold session (< 3 history rows): drop markov (no pattern
    // to learn from), lean on liked-affinity.
    if (ctx.isColdStart) {
      wMarkov -= 0.08;
      wAffinity += 0.06;
      wDiversity += 0.04;
    }

    // Deep session (30+ tracks): markov pattern is now
    // meaningful, and variety matters more.
    if (ctx.sessionDepth >= 30) {
      wMarkov += 0.06;
      wDeep += 0.04;
    }

    // Rich sub-genre set from enrichment modal → similar-songs
    // gets a boost (the curated sub-genres are its main input).
    if (ctx.hasRichSubGenres) {
      wSimilar += 0.06;
      wGenre += 0.02;
    }

    // Clamp negatives to 0.
    wGenre = wGenre.clamp(0.0, 1.0);
    wSimilar = wSimilar.clamp(0.0, 1.0);
    wTime = wTime.clamp(0.0, 1.0);
    wCountry = wCountry.clamp(0.0, 1.0);
    wDeep = wDeep.clamp(0.0, 1.0);
    wMarkov = wMarkov.clamp(0.0, 1.0);
    wAffinity = wAffinity.clamp(0.0, 1.0);
    wDiversity = wDiversity.clamp(0.0, 1.0);

    // Re-normalise to sum to 1.0.
    final sum = wGenre +
        wSimilar +
        wTime +
        wCountry +
        wDeep +
        wMarkov +
        wAffinity +
        wDiversity;
    if (sum <= 0.0) {
      return SessionWeights.balanced;
    }
    return SessionWeights(
      sameGenre: wGenre / sum,
      similar: wSimilar / sum,
      timeTravel: wTime / sum,
      country: wCountry / sum,
      deepCuts: wDeep / sum,
      markov: wMarkov / sum,
      affinity: wAffinity / sum,
      diversity: wDiversity / sum,
    );
  }
}

/// Session-level signals that drive [SessionWeights] computation.
/// These are computed once per `resolveNext` call from the live
/// service state and history.
class SessionContext {
  /// Anchor track was released 15+ years ago.
  final bool anchorIsOldSchool;

  /// Last 5 tracks all share the same primary genre.
  final bool genreFatigue;

  /// User's Top-5 Liked artists are 60%+ from one country.
  final bool countrySkew;

  /// Ledger has < 3 history rows (cold start).
  final bool isColdStart;

  /// Number of tracks played this session.
  final int sessionDepth;

  /// Anchor has 3+ curated sub-genres from the enrichment modal.
  final bool hasRichSubGenres;

  const SessionContext({
    required this.anchorIsOldSchool,
    required this.genreFatigue,
    required this.countrySkew,
    required this.isColdStart,
    required this.sessionDepth,
    required this.hasRichSubGenres,
  });
}

/// The per-candidate score bundle returned by the meta-controller.
/// Each field is the raw 0.0–1.0 score from that mode, or 0.0 when
/// the mode's gate dropped the candidate. The [blend] is the final
/// weighted score used for ranking.
class ModeScoreBundle {
  final double sameGenre;
  final double similar;
  final double timeTravel;
  final double country;
  final double deepCuts;
  final double markov;
  final double affinity;
  final double diversity;
  final double blend;

  const ModeScoreBundle({
    required this.sameGenre,
    required this.similar,
    required this.timeTravel,
    required this.country,
    required this.deepCuts,
    required this.markov,
    required this.affinity,
    required this.diversity,
    required this.blend,
  });
}

/// Computes the Smart DJ meta-controller score for a single
/// candidate. Delegates to each mode's scorer, then blends the
/// results with the session-context weights.
///
/// The meta-signals ([_markovScore], [_affinityScore],
/// [_diversityScore]) are computed here because no single mode
/// captures them — they're cross-cutting concerns that the
/// meta-controller owns.
ModeScoreBundle smartDjMetaScore(
  ScoringContext ctx,
  Track candidate, {
  required SessionWeights weights,
  required double Function(Track) genreSimilarity,
  required double Function(Track) likedAffinity,
  required Map<String, int> transitionFreq,
  required int temporalDenominator,
  required bool useColdStart,
  List<String>? candidateGenres,
  bool bypassCountryLock = false,
}) {
  // Mode scorers — each returns null when its gate drops the
  // candidate, which we convert to 0.0 for the blend.
  final sg = sameGenreScore(ctx, candidate, bypassCountryLock: bypassCountryLock) ?? 0.0;
  final ss = similarSongsScore(ctx, candidate, bypassCountryLock: bypassCountryLock) ?? 0.0;
  final tt = timeTravelScore(ctx, candidate, bypassCountryLock: bypassCountryLock) ?? 0.0;
  final ct = countryTourScore(ctx, candidate, bypassCountryLock: bypassCountryLock) ?? 0.0;
  final dc = deepCutsScore(ctx, candidate, candidateGenres: candidateGenres) ?? 0.0;

  // Meta-signals — computed by the controller, not delegated.
  final markov = _markovScore(ctx, candidate, genreSimilarity, transitionFreq, temporalDenominator, useColdStart);
  final affinity = _affinityScore(candidate, likedAffinity);
  final diversity = _diversityScore(ctx, candidate);

  final blend = weights.sameGenre * sg +
      weights.similar * ss +
      weights.timeTravel * tt +
      weights.country * ct +
      weights.deepCuts * dc +
      weights.markov * markov +
      weights.affinity * affinity +
      weights.diversity * diversity;

  return ModeScoreBundle(
    sameGenre: sg,
    similar: ss,
    timeTravel: tt,
    country: ct,
    deepCuts: dc,
    markov: markov,
    affinity: affinity,
    diversity: diversity,
    blend: blend,
  );
}

// ── Meta-signal implementations ──

/// Markov temporal pattern + genre similarity, mirroring the
/// existing isolate formula:
///
///   normal:  0.40·diversity + 0.40·genreSim + 0.20·temporal
///   cold:    0.50·diversity + 0.50·genreSim
///
/// Here we return just the `markov` portion (without the
/// β-affinity blend, which is applied separately as the
/// [affinity] weight).
double _markovScore(
  ScoringContext ctx,
  Track candidate,
  double Function(Track) genreSimilarity,
  Map<String, int> transitionFreq,
  int temporalDenominator,
  bool useColdStart,
) {
  final diversity = _diversityScore(ctx, candidate);
  final genreSim = genreSimilarity(candidate);

  if (useColdStart) {
    return (diversity * 0.50) + (genreSim * 0.50);
  }

  final String? artistLower = candidate.author?.toLowerCase();
  double temporal = 0.0;
  if (artistLower != null && temporalDenominator > 0) {
    final freq = transitionFreq[artistLower] ?? 0;
    temporal = (freq + 1) / temporalDenominator;
  }

  return (diversity * 0.40) + (genreSim * 0.40) + (temporal * 0.20);
}

/// Liked-song affinity (artist + genre match against Top-5 Liked).
/// Delegates to the passed-in closure which wraps the existing
/// `AutoDjRoutingService.likedAffinityFor` static helper.
double _affinityScore(Track candidate, double Function(Track) likedAffinity) {
  return likedAffinity(candidate);
}

/// Artist diversity:
///   0.0 — candidate == seed artist (avoid immediate repeats)
///   0.3 — candidate in recent session history
///   1.0 — otherwise
///   0.5 — unknown/empty artist
double _diversityScore(ScoringContext ctx, Track candidate) {
  final artistLower = candidate.author?.toLowerCase();
  if (artistLower == null || artistLower.isEmpty) {
    return 0.5;
  }
  if (ctx.seedArtistLower != null && artistLower == ctx.seedArtistLower) {
    return 0.0;
  }
  if (ctx.recentArtistsLower.contains(artistLower)) {
    return 0.3;
  }
  return 1.0;
}