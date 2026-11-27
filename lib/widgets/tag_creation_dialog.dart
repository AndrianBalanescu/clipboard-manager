import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/tag.dart';
import '../providers/clipboard_provider.dart';
import '../utils/theme.dart';

/// Curated tag palette. A bounded swatch grid keeps creation to two clicks and
/// guarantees a readable chip color on both light and dark card backgrounds.
const List<Color> kTagPalette = <Color>[
  Color(0xFF3B82F6),
  Color(0xFF8B5CF6),
  Color(0xFFEC4899),
  Color(0xFFEF4444),
  Color(0xFFF59E0B),
  Color(0xFF10B981),
  Color(0xFF06B6D4),
  Color(0xFF64748B),
];

/// `#RRGGBB` for [color], the format the tags collection stores.
String tagColorHex(Color color) =>
    '#${color.toARGB32().toRadixString(16).substring(2, 8)}';

/// Color for a stored `#RRGGBB` value, falling back to a neutral swatch.
Color tagColorFromHex(String hex) {
  final parsed = int.tryParse(hex.replaceFirst('#', ''), radix: 16);
  if (parsed == null) return kTagPalette.last;
  return Color(0xFF000000 | parsed);
}

/// Shows the create-tag dialog and returns the new tag, or `null` if the user
/// cancelled or creation failed.
///
/// Shared by the Tags screen and the per-card tag menu so both paths validate
/// names the same way and both surface failures instead of failing silently.
Future<Tag?> showCreateTagDialog(BuildContext context) {
  return showDialog<Tag>(
    context: context,
    builder: (_) => const _CreateTagDialog(),
  );
}

class _CreateTagDialog extends StatefulWidget {
  const _CreateTagDialog();

  @override
  State<_CreateTagDialog> createState() => _CreateTagDialogState();
}

class _CreateTagDialogState extends State<_CreateTagDialog> {
  final TextEditingController _nameController = TextEditingController();
  Color _selectedColor = kTagPalette.first;
  String? _validationMessage;
  bool _isSaving = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit(String fallbackError) async {
    final provider = context.read<ClipboardProvider>();
    final name = _nameController.text.trim();
    if (name.isEmpty || _isSaving) return;
    if (isDuplicateTagName(provider.tags, name)) return;

    setState(() => _isSaving = true);
    final created = await provider.createTag(name, tagColorHex(_selectedColor));
    if (!mounted) return;
    if (created != null) {
      Navigator.pop(context, created);
    } else {
      setState(() {
        _isSaving = false;
        _validationMessage = fallbackError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<ClipboardProvider>();
    final name = _nameController.text.trim();
    final duplicate = isDuplicateTagName(provider.tags, name);
    final errorText = _validationMessage ??
        (duplicate ? 'A tag with this name already exists.' : null);
    final canSubmit = name.isNotEmpty && !duplicate && !_isSaving;

    return AlertDialog(
      title: const Text('Create Tag'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameController,
              maxLength: 100,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _validationMessage = null),
              onSubmitted: (_) =>
                  _submit('Could not create tag. Please try again.'),
              decoration: InputDecoration(
                labelText: 'Tag Name',
                border: const OutlineInputBorder(),
                errorText: errorText,
              ),
            ),
            const Text(
              'Create tags like Skills, Ideas, or References to group items.',
              style: TextStyle(
                fontSize: 11.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            const Text('Color', style: TextStyle(fontSize: 12.5)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: kTagPalette
                  .map(
                    (color) => InkWell(
                      onTap: _isSaving
                          ? null
                          : () => setState(() => _selectedColor = color),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _selectedColor == color
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canSubmit
              ? () => _submit('Could not create tag. Please try again.')
              : null,
          child: _isSaving
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Create'),
        ),
      ],
    );
  }
}
