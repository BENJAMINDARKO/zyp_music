import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../../../core/theme/app_theme.dart';
import '../aurora_glass.dart';

class LibraryToolbar extends StatelessWidget {
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onSortPressed;
  final VoidCallback onFilterPressed;
  final String hintText;

  const LibraryToolbar({
    super.key,
    required this.searchController,
    required this.onSearchChanged,
    required this.onSortPressed,
    required this.onFilterPressed,
    this.hintText = 'Search your library...',
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          // 1. Search Box Pill
          Expanded(
            child: AuroraGlass(
              borderRadius: ZypRadius.surface,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    PhosphorIconsRegular.magnifyingGlass,
                    color: ZypColors.text2,
                    size: 18,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: searchController,
                      onChanged: onSearchChanged,
                      style: const TextStyle(color: ZypColors.text, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: hintText,
                        hintStyle: TextStyle(color: ZypColors.text3),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      ),
                    ),
                  ),
                  if (searchController.text.isNotEmpty)
                    GestureDetector(
                      onTap: () {
                        searchController.clear();
                        onSearchChanged('');
                      },
                      child: Icon(
                        PhosphorIconsRegular.x,
                        color: ZypColors.text2,
                        size: 16,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),

          // 2. Sort Button
          GestureDetector(
            onTap: onSortPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: AuroraGlass(
                borderRadius: ZypRadius.surface,
                padding: EdgeInsets.zero,
                child: Center(
                  child: Icon(
                    PhosphorIconsRegular.sortAscending,
                    color: ZypColors.text2,
                    size: 18,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // 3. Filter Button
          GestureDetector(
            onTap: onFilterPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: AuroraGlass(
                borderRadius: ZypRadius.surface,
                padding: EdgeInsets.zero,
                child: Center(
                  child: Icon(
                    PhosphorIconsRegular.funnel,
                    color: ZypColors.text2,
                    size: 18,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
