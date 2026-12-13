import 'drop_synth.dart';

/// How much showing off a song change can take.
enum DjMood {
  /// Blends where possible: no drop sounds, rewinds or scratches.
  calm,

  /// Cuts are fine, rewinds aren't, and a horn is rare.
  mild,

  /// Everything, horns and rewinds included.
  hype;

  static const _hype = {
    'dancehall', 'reggae', 'roots reggae', 'dub', 'soca', //
    'hip-hop', 'hardcore hip-hop', 'conscious hip-hop',
    'underground hip-hop', 'boom bap', 'gangsta rap', 'cloud rap', 'trap',
    'drill', 'asakaa',
  };

  static const _mild = {
    'afrobeats', 'nigerian afrobeats', 'ghana afrobeats', 'afro-fusion',
    'afroswing', 'azonto', 'street pop', //
  };

  /// Songs with less energy than this are too slow for effects. Lively
  /// Afrobeats often measures only 0.4 to 0.5.
  static const double kSlowEnergy = 0.4;

  /// The mood of an artist's [genres], which come most typical first. Only
  /// the first counts: most afrobeats artists also list dancehall somewhere.
  /// A genre not named here, or none at all, is calm.
  static DjMood of(List<String> genres) {
    if (genres.isEmpty) return calm;
    final g = genres.first.trim().toLowerCase();
    if (_hype.contains(g)) return hype;
    if (_mild.contains(g)) return mild;
    return calm;
  }

  /// The mood where two songs meet: the calmer of the two.
  DjMood meet(DjMood other) => index < other.index ? this : other;

  /// Whether a song of [energy] is too slow for effects. An unmeasured one
  /// isn't held back.
  static bool isSlow(double? energy) => energy != null && energy < kSlowEnergy;

  /// Whether [sound] suits this mood.
  bool allows(DropSound sound) => switch (this) {
        calm => false,
        mild => sound == DropSound.airhorn || sound == DropSound.riser,
        hype => true,
      };
}

/// Counts every drop sound Smart DJ plays, so that they stay a surprise
/// however many places can ask for one.
class DropBudget {
  DropBudget({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final List<({DateTime at, DropSound sound})> _played = [];

  static const int kPerHour = 4;
  static const int kHornsPerHour = 2;
  static const int kMildHornsPerHour = 1;
  static const Duration kHornGap = Duration(minutes: 15);

  /// Whether [sound] may play now. Asking doesn't use anything up.
  bool allows(DropSound sound, DjMood mood) {
    if (!mood.allows(sound)) return false;
    final now = _now();
    _played.removeWhere(
        (p) => now.difference(p.at) >= const Duration(hours: 1));
    if (_played.length >= kPerHour) return false;
    if (sound != DropSound.airhorn) return true;
    final horns = [
      for (final p in _played)
        if (p.sound == DropSound.airhorn) p.at,
    ];
    final most = mood == DjMood.mild ? kMildHornsPerHour : kHornsPerHour;
    return horns.length < most &&
        (horns.isEmpty || now.difference(horns.last) >= kHornGap);
  }

  /// Notes that [sound] was heard.
  void played(DropSound sound) => _played.add((at: _now(), sound: sound));
}
