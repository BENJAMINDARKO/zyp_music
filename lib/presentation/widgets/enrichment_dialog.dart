import 'dart:async';

import 'package:zyp_music/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/artist_learner.dart';
import '../../core/services/auto_dj_routing_service.dart';
import '../../core/services/genre_proximity_graph.dart';
import '../../core/utils/normalise.dart';
import '../../domain/entities/video.dart';

/// Shows a bottom-sheet modal asking the user to supply genre
/// and country for an artist no source knows. The answer is kept on this
/// device and suggested to the shared list.
Future<UserEnrichment?> showEnrichmentDialog(
  BuildContext context,
  Track track,
) async {
  final graph = context.read<GenreProximityGraph>();
  final learner = context.read<ArtistLearner>();
  final artist = leadArtist(track.author);
  final allCanonicalGenres = graph.knownGenres.toList()..sort();
  final quickShortcuts = ['Highlife', 'Hiplife', 'Asakaa', 'Afrobeats', 'Dancehall', 'Hip-Hop'];

  final selectedGenres = <String>[];
  String? selectedCountry;
  String searchQuery = '';
  final searchController = TextEditingController();

  final result = await showModalBottomSheet<UserEnrichment>(
    context: context,
    isScrollControlled: true,
    backgroundColor: ZypColors.panel,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
    ),
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setModalState) {
          final filteredSearch = searchQuery.isEmpty
              ? <String>[]
              : allCanonicalGenres
                    .where(
                      (g) => g.toLowerCase().contains(
                            searchQuery.toLowerCase(),
                          ) &&
                          !selectedGenres.contains(g),
                    )
                    .take(4)
                    .toList();

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
              top: 20,
              left: 20,
              right: 20,
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'What does ${artist.isEmpty ? 'this artist' : artist} play?',
                  style: const TextStyle(
                    color: ZypColors.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'No music database knows this artist\'s genre. Pick it here and '
                  'Auto DJ will use it.',
                  style: TextStyle(color: Colors.grey, fontSize: 13),
                ),
                const SizedBox(height: 16),

                // Country picker
                const Text('Country of origin',
                    style: TextStyle(color: ZypColors.text2, fontSize: 13)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  value: selectedCountry,
                  menuMaxHeight: 250,
                  dropdownColor: ZypColors.raised2,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: ZypColors.raised2,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    hintText: 'Select country',
                    hintStyle: const TextStyle(color: Colors.grey, fontSize: 14),
                  ),
                  style: const TextStyle(color: ZypColors.text, fontSize: 14),
                  items: [
                    'GH', 'NG', 'KE', 'ZA', 'TZ', 'UG',
                    'US', 'GB', 'CA', 'BR',
                  ].map((code) {
                    return DropdownMenuItem(
                      value: code,
                      child: Text(code),
                    );
                  }).toList(),
                  onChanged: (v) => setModalState(() => selectedCountry = v),
                ),
                const SizedBox(height: 14),

                // Quick shortcut genres
                const Text('Quick genres',
                    style: TextStyle(color: ZypColors.text2, fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: quickShortcuts.map((g) {
                    final active = selectedGenres.contains(g);
                    return GestureDetector(
                      onTap: () => setModalState(() {
                        if (active) {
                          selectedGenres.remove(g);
                        } else {
                          selectedGenres.add(g);
                        }
                      }),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: active ? ZypColors.accent : ZypColors.raised2,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          g,
                          style: TextStyle(
                            color: active ? Colors.black : Colors.white,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),

                // Search + selected chips
                TextField(
                  controller: searchController,
                  decoration: InputDecoration(
                    hintText: 'Search genres…',
                    hintStyle: const TextStyle(color: Colors.grey, fontSize: 14),
                    filled: true,
                    fillColor: ZypColors.raised2,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    suffixIcon: searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, color: Colors.grey, size: 18),
                            onPressed: () {
                              searchController.clear();
                              setModalState(() => searchQuery = '');
                            },
                          )
                        : null,
                  ),
                  style: const TextStyle(color: ZypColors.text, fontSize: 14),
                  onChanged: (v) => setModalState(() => searchQuery = v),
                ),
                if (filteredSearch.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Column(
                    children: filteredSearch.map((g) {
                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                        title: Text(g, style: const TextStyle(color: ZypColors.text, fontSize: 14)),
                        onTap: () => setModalState(() {
                          selectedGenres.add(g);
                          searchQuery = '';
                          searchController.clear();
                        }),
                      );
                    }).toList(),
                  ),
                ],
                if (selectedGenres.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: selectedGenres.map((g) {
                      return Chip(
                        label: Text(g, style: const TextStyle(color: ZypColors.text, fontSize: 12)),
                        backgroundColor: ZypColors.lineStrong,
                        deleteIcon: const Icon(Icons.close, color: Colors.grey, size: 16),
                        onDeleted: () => setModalState(() => selectedGenres.remove(g)),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 20),

                // Submit
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: ZypColors.accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: selectedGenres.isEmpty
                        ? null
                        : () {
                            final genre = selectedGenres.first;
                            final subGenres = selectedGenres.length > 1
                                ? selectedGenres.sublist(1)
                                : <String>[];
                            final country = selectedCountry ?? '';

                            unawaited(learner.saveAnswer(
                                track.author,
                                List.of(selectedGenres),
                                country.isEmpty ? null : country));

                            Navigator.of(ctx).pop(UserEnrichment(
                              genre: genre,
                              subGenres: subGenres,
                              country: country,
                            ));
                          },
                    child: const Text('Submit', style: TextStyle(fontWeight: FontWeight.w600)),
                  ),
                ),
              ],
            ),
            ),
          );
        },
      );
    },
  );
  return result;
}
