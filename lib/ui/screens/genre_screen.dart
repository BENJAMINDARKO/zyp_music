import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../presentation/providers/discovery_provider.dart';
import '../widgets/feed_sections.dart';
import '../widgets/library/detail_page.dart';

/// Songs, artists and albums for one genre or mood, opened from the Music tab.
class GenreScreen extends StatefulWidget {
  const GenreScreen({super.key, required this.id, required this.label});

  final String id;
  final String label;

  @override
  State<GenreScreen> createState() => _GenreScreenState();
}

class _GenreScreenState extends State<GenreScreen> {
  @override
  void initState() {
    super.initState();
    final discovery = context.read<DiscoveryProvider>();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => discovery.load(widget.id));
  }

  @override
  Widget build(BuildContext context) {
    return DetailPage(
      title: widget.label,
      slivers: [
        FeedSections(id: widget.id, label: widget.label),
      ],
    );
  }
}
