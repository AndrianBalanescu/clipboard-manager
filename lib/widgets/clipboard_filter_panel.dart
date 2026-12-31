import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/clipboard_provider.dart';
import '../utils/theme.dart';
import 'tag_creation_dialog.dart';

/// Labels for every content-type filter, in the order shown to the user.
const Map<ContentTypeFilter, String> kContentTypeFilterLabels = {
  ContentTypeFilter.all: 'All',
  ContentTypeFilter.text: 'Text',
  ContentTypeFilter.images: 'Images',
  ContentTypeFilter.urls: 'URLs',
  ContentTypeFilter.code: 'Code',
  ContentTypeFilter.json: 'JSON',
};

/// Jev Triage category options for the filter panel.
const Map<String?, String> _triageCategoryOptions = {
  null: 'All',
  'CODE': 'Code',
  'URL': 'Links',
  'DATA': 'Data',
  'CREDENTIAL': 'Secrets',
  'PROSE': 'Text',
  'TRANSIENT': 'Transient',
  'MISC': 'Other',
};

/// The filter sheet shown from the panel footer.
///
/// A real widget (not a private builder inside `HomeScreen`) so the type, tag,
/// and workspace filters can be exercised directly in tests.
class ClipboardFilterPanel extends StatelessWidget {
  const ClipboardFilterPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ClipboardProvider>();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppTheme.surfaceDark : AppTheme.cardLight,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Filter Clips',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                if (provider.hasActiveFilters)
                  TextButton(
                    onPressed: () {
                      provider.clearFilters();
                      Navigator.pop(context);
                    },
                    child: const Text('Reset All'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            // Material wrapper: ListTile paints on the nearest Material, which
            // sits behind this panel's colored Container — without one the
            // framework throws the "ink splashes may be invisible" assertion.
            Material(
              type: MaterialType.transparency,
              child: SwitchListTile(
                title: const Text('Favorites Only'),
                subtitle: const Text('Keep starred clips only'),
                value: provider.filterFavorites,
                onChanged: provider.setFilterFavorites,
              ),
            ),
            const SizedBox(height: 8),
            const Text('Type',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: kContentTypeFilterLabels.entries.map((entry) {
                return ChoiceChip(
                  label: Text(entry.value),
                  selected: provider.filterContentType == entry.key,
                  onSelected: (_) => provider.setFilterContentType(entry.key),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),
            const Text('Smart Category (S1)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            const Text('Classified locally (or via S1 Gateway): Secrets, Transient OTPs, Code, Data',
                style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _triageCategoryOptions.entries.map((entry) {
                return ChoiceChip(
                  label: Text(entry.value),
                  selected: provider.filterTriageCategory == entry.key,
                  onSelected: (_) => provider.setFilterTriageCategory(
                      provider.filterTriageCategory == entry.key ? null : entry.key),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            if (provider.filterAiTag != null) ...[
              const Text('Active AI tag'),
              InputChip(
                label: Text(provider.filterAiTag!),
                onDeleted: () => provider.setFilterAiTag(null),
              ),
              const SizedBox(height: 8),
            ],
            const Text('Tags',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            if (provider.tags.isEmpty)
              const Text(
                'No tags yet. Create one to group clips such as Skills.',
                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
              )
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: provider.tags.map((tag) {
                  final selected = provider.filterTagId == tag.id;
                  return FilterChip(
                    avatar: CircleAvatar(
                      backgroundColor:
                          tagColorFromHex(tag.color),
                      radius: 6,
                    ),
                    label: Text(tag.name),
                    selected: selected,
                    onSelected: (_) =>
                        provider.setFilterTagId(selected ? null : tag.id),
                  );
                }).toList(),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.add, size: 15),
                label: Text(
                  provider.tags.isEmpty ? 'Create your first tag' : 'New tag',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () async {
                  final created = await showCreateTagDialog(context);
                  if (created != null) {
                    provider.setFilterTagId(created.id);
                  }
                },
              ),
            ),
            if (provider.groups.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Workspaces',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: provider.groups.map((group) {
                  final selected = provider.filterGroupId == group.id;
                  return FilterChip(
                    label: Text(group.name),
                    selected: selected,
                    onSelected: (_) =>
                        provider.setFilterGroupId(selected ? null : group.id),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
