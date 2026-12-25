import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/services/search_gate.dart';
import '../../core/services/genre_families.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/normalise.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../domain/entities/artist.dart';
import '../../presentation/providers/charts_provider.dart';
import '../../presentation/providers/discovery_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/settings_provider.dart';
import '../widgets/network_cover.dart';

/// Asks for a country, some artists and some genres, which is what Home needs
/// before there is any listening to go on. Shown once, and again from Settings.
///
/// The artists picked here are followed, so they are the same list as
/// "Artists you like". Nothing but the country is saved until the last step.
class WalkthroughScreen extends StatefulWidget {
  const WalkthroughScreen({super.key});

  static const fewestArtists = 3;

  @override
  State<WalkthroughScreen> createState() => _WalkthroughScreenState();
}

class _WalkthroughScreenState extends State<WalkthroughScreen> {
  int _step = 0;
  late String _country;

  /// The artists on offer. Picking one adds similar artists after it.
  List<String>? _offered;
  final _picked = <String, Artist>{};
  final _followedBefore = <String, Artist>{};

  List<GenreFamily> _genres = genreFamilies;
  final _pickedGenres = <String>{};

  final _search = TextEditingController();
  Timer? _searchSoon;
  List<Artist>? _results;

  /// Why the search had no answer, when YouTube refused it.
  String? _searchProblem;
  bool _searching = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final settings = context.read<SettingsProvider>();
    final here = PlatformDispatcher.instance.locale.countryCode;
    _country = settings.preferredGl ??
        (SettingsProvider.countryOptions.any((c) => c['code'] == here)
            ? here!
            : 'GH');
    _pickedGenres.addAll(settings.tasteGenres);
  }

  @override
  void dispose() {
    _searchSoon?.cancel();
    _search.dispose();
    super.dispose();
  }

  // --- moving between steps ---

  Future<void> _next() async {
    switch (_step) {
      case 0:
        _followedBefore.clear();
        for (final a in context.read<PlaylistProvider>().favoriteArtists) {
          _followedBefore[artistKey(a.name)] = a;
        }
        if (_picked.isEmpty) _picked.addAll(_followedBefore);
        setState(() => _step = 1);
        await _offerArtists();
      case 1:
        FocusScope.of(context).unfocus();
        setState(() => _step = 2);
        await _offerGenres();
      default:
        await _finish();
    }
  }

  void _back() {
    if (_step == 0) return;
    setState(() {
      _step--;
      if (_step == 0) _offered = null;
    });
  }

  Future<void> _leave() async {
    final settings = context.read<SettingsProvider>();
    final navigator = Navigator.of(context);
    if (settings.preferredGl == null) await settings.setPreferredGl(_country);
    await settings.finishWalkthrough();
    // From Settings it is a page to close; on first run the app swaps it out.
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _finish() async {
    setState(() => _saving = true);
    final settings = context.read<SettingsProvider>();
    final playlists = context.read<PlaylistProvider>();
    for (final a in _picked.values) {
      if (!playlists.isArtistFavorite(a.id)) {
        await playlists.toggleFavoriteArtist(a);
      }
    }
    for (final a in _followedBefore.entries) {
      if (!_picked.containsKey(a.key) &&
          playlists.isArtistFavorite(a.value.id)) {
        await playlists.toggleFavoriteArtist(a.value);
      }
    }
    await settings.setTasteGenres([
      for (final g in genreFamilies)
        if (_pickedGenres.contains(g.id)) g.id,
    ]);
    if (mounted) await _leave();
  }

  // --- step 2: artists ---

  Future<void> _offerArtists() async {
    if (_offered != null) return;
    final settings = context.read<SettingsProvider>();
    final charts = context.read<ChartsProvider>();
    final discovery = context.read<DiscoveryProvider>();
    if (settings.preferredGl != _country) {
      await settings.setPreferredGl(_country);
    }
    // The chart of the country just picked leads the list, so wait for it,
    // but not for long.
    for (var i = 0; i < 40 && charts.isLoadingRegion; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final names = await discovery.artistsToOffer(_country);
    if (!mounted) return;
    final keys = names.map(artistKey).toSet();
    setState(() => _offered = [
          for (final a in _picked.values)
            if (!keys.contains(artistKey(a.name))) a.name,
          ...names,
        ]);
  }

  void _toggle(Artist artist) {
    final key = artistKey(artist.name);
    if (_picked.remove(key) == null) {
      _picked[key] = artist;
      unawaited(_offerSimilar(artist));
    }
    setState(() {});
  }

  Future<void> _offerSimilar(Artist artist) async {
    final similar = await context
        .read<DiscoveryProvider>()
        .pages
        .similarTo(artist.name, id: artist.id);
    final offered = _offered;
    if (!mounted || offered == null) return;
    final keys = offered.map(artistKey).toSet();
    final fresh = similar.where((n) => keys.add(artistKey(n))).take(3).toList();
    if (fresh.isEmpty) return;
    final at = offered.indexWhere((n) => artistKey(n) == artistKey(artist.name));
    setState(() => _offered = [...offered]..insertAll(at + 1, fresh));
  }

  void _onSearch(String text) {
    _searchSoon?.cancel();
    final query = text.trim();
    if (query.isEmpty) {
      setState(() {
        _results = null;
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _searchSoon = Timer(const Duration(milliseconds: 400), () async {
      var found = const <Artist>[];
      String? problem;
      try {
        found = await context.read<PlaylistProvider>().searchArtists(query);
      } on SearchLimited catch (e) {
        problem = '$e';
      } catch (_) {
        // Shown as nothing found, which also says to check the connection.
      }
      if (!mounted || _search.text.trim() != query) return;
      setState(() {
        _results = found.take(12).toList();
        _searchProblem = problem;
        _searching = false;
      });
    });
  }

  void _pickResult(Artist artist) {
    final key = artistKey(artist.name);
    final offered = _offered ?? const [];
    if (!offered.any((n) => artistKey(n) == key)) {
      _offered = [artist.name, ...offered];
    }
    if (!_picked.containsKey(key)) _toggle(artist);
    _search.clear();
    FocusScope.of(context).unfocus();
    setState(() => _results = null);
  }

  // --- step 3: genres ---

  Future<void> _offerGenres() async {
    final theirs = await context
        .read<DiscoveryProvider>()
        .genresFrom(_picked.values.map((a) => a.name));
    if (!mounted) return;
    setState(() {
      if (_pickedGenres.isEmpty) {
        _pickedGenres.addAll(theirs.take(3).map((g) => g.id));
      }
      _genres = {...theirs, ...genreFamilies}.toList();
    });
  }

  // --- the page ---

  static const _steps = [
    (
      title: 'Where do you listen from?',
      detail: 'Sets the chart you see and which artists come first.',
    ),
    (
      title: 'Pick artists you like',
      detail: 'Three or more. Home and your new releases follow them.',
    ),
    (
      title: 'Which genres do you want on Home?',
      detail: 'Each of your top genres gets its own tab. The tabs change as you listen.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final step = _steps[_step];
    final missing = WalkthroughScreen.fewestArtists - _picked.length;
    final blocked = _saving || (_step == 1 && missing > 0);
    final label = switch (_step) {
      1 when missing > 0 => 'Pick $missing more',
      2 => 'Finish',
      _ => 'Next',
    };
    return PopScope(
      canPop: _step == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: ZypColors.ground,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
                child: Row(
                  children: [
                    if (_step > 0)
                      IconButton(
                        tooltip: 'Back',
                        icon: const Icon(PhosphorIconsRegular.arrowLeft),
                        onPressed: _saving ? null : _back,
                      )
                    else
                      const SizedBox(width: 12, height: 48),
                    Text(
                      'Step ${_step + 1} of ${_steps.length}',
                      style: const TextStyle(
                          fontSize: 14, color: ZypColors.text2),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: _saving ? null : _leave,
                      child: Text(
                          Navigator.canPop(context) ? 'Cancel' : 'Skip'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        step.title,
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          color: ZypColors.text,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      step.detail,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 1.4,
                        color: ZypColors.text2,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: switch (_step) {
                  0 => _countries(),
                  1 => _artists(),
                  _ => _genreChoices(),
                },
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton(
                    onPressed: blocked ? null : _next,
                    child: Text(label),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _countries() {
    return ListView(
      children: [
        for (final c in SettingsProvider.countryOptions)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            selected: c['code'] == _country,
            selectedTileColor: ZypColors.accentSoft,
            title: Text(
              c['name']!,
              style: const TextStyle(fontSize: 16, color: ZypColors.text),
            ),
            trailing: c['code'] == _country
                ? const Icon(PhosphorIconsBold.check,
                    color: ZypColors.accent, size: 20)
                : null,
            onTap: () => setState(() => _country = c['code']!),
          ),
      ],
    );
  }

  Widget _artists() {
    final offered = _offered;
    final results = _results;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: TextField(
            controller: _search,
            onChanged: _onSearch,
            textInputAction: TextInputAction.search,
            style: const TextStyle(color: ZypColors.text),
            decoration: InputDecoration(
              hintText: 'Search for an artist',
              prefixIcon: const Icon(PhosphorIconsRegular.magnifyingGlass,
                  color: ZypColors.text3, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(PhosphorIconsRegular.x, size: 18),
                      onPressed: () {
                        _search.clear();
                        _onSearch('');
                      },
                    ),
            ),
          ),
        ),
        Expanded(
          child: _searching || offered == null
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : results != null
                  ? _searchResults(results)
                  : GridView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 136,
                        mainAxisExtent: 148,
                      ),
                      itemCount: offered.length,
                      itemBuilder: (_, i) {
                        final key = artistKey(offered[i]);
                        return _ArtistChoice(
                          key: ValueKey(key),
                          name: offered[i],
                          known: _picked[key],
                          picked: _picked.containsKey(key),
                          onTap: _toggle,
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _searchResults(List<Artist> results) {
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(
          _searchProblem ??
              'No artist found. Check the spelling and your connection.',
          style: const TextStyle(fontSize: 15, color: ZypColors.text2),
        ),
      );
    }
    return ListView(
      children: [
        for (final a in results)
          ListTile(
            leading: _Portrait(url: a.thumbnailUrl, size: 44),
            title: Text(a.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: ZypColors.text)),
            trailing: _picked.containsKey(artistKey(a.name))
                ? const Icon(PhosphorIconsBold.check,
                    color: ZypColors.accent, size: 20)
                : null,
            onTap: () => _pickResult(a),
          ),
      ],
    );
  }

  Widget _genreChoices() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final g in _genres)
            FilterChip(
              label: Text(g.label),
              selected: _pickedGenres.contains(g.id),
              showCheckmark: false,
              labelStyle: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: _pickedGenres.contains(g.id)
                    ? ZypColors.onAccent
                    : ZypColors.text,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              backgroundColor: ZypColors.raised,
              selectedColor: ZypColors.accent,
              side: BorderSide(
                color: _pickedGenres.contains(g.id)
                    ? ZypColors.accent
                    : ZypColors.line,
              ),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(ZypRadius.control)),
              onSelected: (on) => setState(() =>
                  on ? _pickedGenres.add(g.id) : _pickedGenres.remove(g.id)),
            ),
        ],
      ),
    );
  }
}

/// One artist to pick. Its picture is looked up once it scrolls into view.
class _ArtistChoice extends StatefulWidget {
  const _ArtistChoice({
    super.key,
    required this.name,
    required this.known,
    required this.picked,
    required this.onTap,
  });

  final String name;
  final Artist? known;
  final bool picked;
  final void Function(Artist) onTap;

  @override
  State<_ArtistChoice> createState() => _ArtistChoiceState();
}

class _ArtistChoiceState extends State<_ArtistChoice> {
  late Artist? _artist = widget.known;
  bool _waitingToPick = false;

  @override
  void initState() {
    super.initState();
    if (_artist == null) unawaited(_find());
  }

  Future<void> _find() async {
    final found =
        await context.read<DiscoveryProvider>().pages.find(widget.name);
    if (!mounted) return;
    setState(() => _artist = found);
    if (_waitingToPick) {
      _waitingToPick = false;
      if (found != null) widget.onTap(found);
    }
  }

  void _tap() {
    if (_artist case final artist?) return widget.onTap(artist);
    // Tapped before the lookup came back: pick it when it does.
    _waitingToPick = true;
    unawaited(_find());
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: widget.picked,
      label: widget.name,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.row),
        onTap: _tap,
        child: Column(
          children: [
            const SizedBox(height: 6),
            Stack(
              children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      width: 2,
                      color: widget.picked
                          ? ZypColors.accent
                          : Colors.transparent,
                    ),
                  ),
                  child: _Portrait(
                    url: _artist?.thumbnailUrl ?? widget.known?.thumbnailUrl,
                    size: 88,
                  ),
                ),
                if (widget.picked)
                  Positioned(
                    right: 2,
                    bottom: 2,
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(
                        color: ZypColors.accent,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(PhosphorIconsBold.check,
                          color: ZypColors.onAccent, size: 15),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                widget.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: widget.picked ? ZypColors.text : ZypColors.text2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Portrait extends StatelessWidget {
  const _Portrait({required this.url, required this.size});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: size,
      height: size,
      color: ZypColors.raised2,
      child: Icon(PhosphorIconsRegular.user,
          color: ZypColors.text3, size: size * 0.4),
    );
    return ClipOval(
      child: (url?.isNotEmpty ?? false)
          ? NetworkCover(
              imageUrl: rewriteThumbnailSize(url, 240),
              width: size,
              height: size,
              fit: BoxFit.cover,
              placeholder: (_, _) => fallback,
              errorWidget: (_, _, _) => fallback,
            )
          : fallback,
    );
  }
}
