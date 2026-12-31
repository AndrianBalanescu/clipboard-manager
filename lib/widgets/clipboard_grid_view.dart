import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../models/clipboard_item.dart';
import '../providers/view_provider.dart';
import '../widgets/clipboard_item_card.dart';

class ClipboardGridView extends StatelessWidget {
  final List<ClipboardItem> items;
  final Function(ClipboardItem) onItemDetail;
  final Function(ClipboardItem) onItemEdit;
  final Function(ClipboardItem) onItemCopy;
  final Function(String) onItemDelete;
  final ScrollController? scrollController;

  const ClipboardGridView({
    super.key,
    required this.items,
    required this.onItemDetail,
    required this.onItemEdit,
    required this.onItemCopy,
    required this.onItemDelete,
    this.scrollController,
  });

  @override
  Widget build(BuildContext context) {
    final viewProvider = context.watch<ViewProvider>();
    final columns = viewProvider.getResponsiveColumns(context);

    // The masonry package caches column geometry for child indices. A filter,
    // refresh, copy, or realtime update can change any visible card's position
    // or height, and stale cached geometry is what rendered blank slots where a
    // moved card should have been. Including the column count ensures that changing
    // grid columns in Settings completely invalidates the layout cache immediately.
    final listKey = ValueKey(
      '$columns|${viewProvider.cardHeight}|'
      '${items.map((item) => '${item.id}:${item.effectiveDate.microsecondsSinceEpoch}').join('|')}',
    );

    return MasonryGridView.builder(
      key: listKey,
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 36),
      gridDelegate: SliverSimpleGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
      ),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return _DraggableItemCard(
          key: ValueKey(item.id),
          item: item,
          onDetail: () => onItemDetail(item),
          onEdit: () => onItemEdit(item),
          onCopy: () => onItemCopy(item),
          onDelete: () => onItemDelete(item.id),
        );
      },
    );
  }
}

class _DraggableItemCard extends StatelessWidget {
  final ClipboardItem item;
  final VoidCallback onDetail;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  const _DraggableItemCard({
    super.key,
    required this.item,
    required this.onDetail,
    required this.onEdit,
    required this.onCopy,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return ClipboardItemCard(
      item: item,
      onCopy: onCopy,
      onDetail: onDetail,
      onEdit: onEdit,
      onDelete: onDelete,
      dragData: item.id, // Pass drag data to card
      isGridView: true, // Mark as grid view to remove bottom margin
    );
  }
}
