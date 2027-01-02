import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/todo_item.dart';
import '../models/clipboard_item.dart';
import '../providers/clipboard_provider.dart';
import '../providers/todo_provider.dart';
import '../utils/theme.dart';
import 'item_detail_screen.dart';

/// The TODO view: tasks grouped into Overdue / Today / Upcoming / No date /
/// Done. Each task holds a snapshot of its clipboard content, so it is not
/// affected by clipboard history pruning.
class TodosScreen extends StatefulWidget {
  const TodosScreen({super.key});

  @override
  State<TodosScreen> createState() => _TodosScreenState();
}

class _TodosScreenState extends State<TodosScreen> {
  bool _showDone = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<TodoProvider>().loadTodos();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: isDark ? AppTheme.baseDark : AppTheme.surfaceLight,
      appBar: AppBar(
        title: const Text(
          'Todos',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.add, size: 18),
            tooltip: 'New task',
            onPressed: () => _showEditDialog(context),
          ),
        ],
      ),
      body: Consumer<TodoProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.todos.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }
          final now = DateTime.now();
          final overdue = provider.itemsIn(TodoSection.overdue, now: now);
          final today = provider.itemsIn(TodoSection.today, now: now);
          final upcoming = provider.itemsIn(TodoSection.upcoming, now: now);
          final someday = provider.itemsIn(TodoSection.someday, now: now);
          final done = provider.itemsIn(TodoSection.done, now: now);
          final openTotal = overdue.length +
              today.length +
              upcoming.length +
              someday.length;

          if (provider.todos.isEmpty) {
            return _buildEmptyState(context);
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
            children: [
              if (provider.error != null)
                _ErrorBanner(message: provider.error!),
              if (openTotal == 0 && done.isNotEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: Text(
                      'All tasks done 🎉',
                      style: TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                ),
              ..._buildSection(context, provider, 'Overdue', overdue,
                  AppTheme.coralColor, now),
              ..._buildSection(context, provider, 'Today', today,
                  AppTheme.amberColor, now),
              ..._buildSection(context, provider, 'Upcoming', upcoming,
                  AppTheme.primaryColor, now),
              ..._buildSection(context, provider, 'No date', someday,
                  AppTheme.textSecondary, now),
              if (done.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: InkWell(
                    onTap: () => setState(() => _showDone = !_showDone),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 8),
                      child: Row(
                        children: [
                          Icon(
                            _showDone
                                ? Icons.expand_more
                                : Icons.chevron_right,
                            size: 16,
                            color: AppTheme.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Done (${done.length})',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              if (_showDone) ..._buildSection(context, provider, null, done,
                  AppTheme.textFaint, now),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _buildSection(
    BuildContext context,
    TodoProvider provider,
    String? label,
    List<TodoItem> items,
    Color color,
    DateTime now,
  ) {
    if (items.isEmpty) return const [];
    final isDone = label == null;
    final canReorder = !isDone && items.length > 1;

    final rows = <Widget>[];
    if (canReorder) {
      rows.add(
        ReorderableListView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          buildDefaultDragHandles: false,
          itemCount: items.length,
          onReorder: (oldIndex, newIndex) {
            final list = List<TodoItem>.from(items);
            if (newIndex > oldIndex) newIndex -= 1;
            final moved = list.removeAt(oldIndex);
            list.insert(newIndex, moved);
            provider.applyReorder(list);
          },
          itemBuilder: (context, index) {
            final todo = items[index];
            return _TodoRow(
              key: ValueKey(todo.id),
              todo: todo,
              now: now,
              isDone: isDone,
              provider: provider,
              trailingHandleIndex: index,
            );
          },
        ),
      );
    } else {
      for (final todo in items) {
        rows.add(_TodoRow(
          key: ValueKey(todo.id),
          todo: todo,
          now: now,
          isDone: isDone,
          provider: provider,
        ));
      }
    }

    return [
      if (label != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(
                '$label (${items.length})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ...rows,
    ];
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.checklist_rtl,
              size: 64, color: AppTheme.iconMutedDark),
          const SizedBox(height: 16),
          const Text(
            'No tasks yet',
            style: TextStyle(color: AppTheme.textSecondary, fontSize: 16),
          ),
          const SizedBox(height: 8),
          const Text(
            'Use the tag menu on a clip, or add one here.',
            style: TextStyle(color: AppTheme.textFaint, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const Icon(Icons.add),
            label: const Text('Add Task'),
            onPressed: () => _showEditDialog(context),
          ),
        ],
      ),
    );
  }

  void _showEditDialog(BuildContext context, {TodoItem? todo}) {
    showDialog(
      context: context,
      builder: (_) => _TodoEditDialog(todo: todo),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  final String message;

  const _ErrorBanner({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.coralColor.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppTheme.coralColor.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline,
              size: 14, color: AppTheme.coralColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Could not save changes: $message',
              style: const TextStyle(fontSize: 11.5),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _TodoRow extends StatelessWidget {
  final TodoItem todo;
  final DateTime now;
  final bool isDone;
  final TodoProvider provider;
  final int? trailingHandleIndex;

  const _TodoRow({
    super.key,
    required this.todo,
    required this.now,
    required this.isDone,
    required this.provider,
    this.trailingHandleIndex,
  });

  IconData get _statusIcon {
    switch (todo.status) {
      case TodoStatus.open:
        return Icons.radio_button_unchecked;
      case TodoStatus.doing:
        return Icons.timelapse_rounded;
      case TodoStatus.done:
        return Icons.check_circle_rounded;
    }
  }

  Color _statusColor() {
    switch (todo.status) {
      case TodoStatus.open:
        return AppTheme.textSecondary;
      case TodoStatus.doing:
        return AppTheme.amberColor;
      case TodoStatus.done:
        return AppTheme.emeraldColor;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final due = todo.dueAt;
    final overdue = todo.isOverdue(now);
    final hasContent = todo.content.trim().isNotEmpty;
    final oneLineContent = todo.content.replaceAll(RegExp(r'\s+'), ' ').trim();

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.cardDark : AppTheme.cardLight,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? AppTheme.borderDark : AppTheme.borderLight,
          width: 0.8,
        ),
      ),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
        leading: IconButton(
          icon: Icon(_statusIcon, size: 20, color: _statusColor()),
          tooltip: todo.status == TodoStatus.open
              ? 'Mark as in progress'
              : todo.status == TodoStatus.doing
                  ? 'Mark as done'
                  : 'Reopen',
          onPressed: () => provider.cycleStatus(todo),
        ),
        title: Text(
          todo.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            decoration: isDone ? TextDecoration.lineThrough : null,
            color: isDone ? AppTheme.textFaint : null,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasContent)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  oneLineContent,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  if (due != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: (overdue
                                ? AppTheme.coralColor
                                : AppTheme.primaryColor)
                            .withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        overdue
                            ? 'Overdue · ${DateFormat('MMM d').format(due)}'
                            : DateFormat('MMM d').format(due),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: overdue
                              ? AppTheme.coralColor
                              : AppTheme.primaryColor,
                        ),
                      ),
                    ),
                  if (todo.priority > 0)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Icon(
                        todo.priority >= 2
                            ? Icons.priority_high_rounded
                            : Icons.flag_outlined,
                        size: 13,
                        color: todo.priority >= 2
                            ? AppTheme.coralColor
                            : AppTheme.amberColor,
                      ),
                    ),
                  if (hasContent)
                    const Padding(
                      padding: EdgeInsets.only(left: 6),
                      child: Icon(Icons.content_paste_rounded,
                          size: 12, color: AppTheme.textFaint),
                    ),
                ],
              ),
            ),
          ],
        ),
        onTap: hasContent ? () => _copyContent(context) : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (trailingHandleIndex != null)
              ReorderableDragStartListener(
                index: trailingHandleIndex!,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 2),
                  child: Icon(Icons.drag_handle,
                      size: 16, color: AppTheme.textFaint),
                ),
              ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              onSelected: (action) => _handleMenu(context, action),
              itemBuilder: (_) => [
                const PopupMenuItem(
                    value: 'copy', child: Text('Copy content')),
                if (todo.clipId != null && todo.clipId!.isNotEmpty)
                  const PopupMenuItem(
                      value: 'source', child: Text('Open source clip')),
                const PopupMenuItem(value: 'edit', child: Text('Edit')),
                const PopupMenuItem(
                    value: 'due', child: Text('Set due date…')),
                const PopupMenuItem(
                    value: 'clear_due', child: Text('Clear due date')),
                const PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete', style: TextStyle(color: Colors.red)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _copyContent(BuildContext context) {
    Clipboard.setData(ClipboardData(text: todo.content));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied: ${todo.title}'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _handleMenu(BuildContext context, String action) async {
    switch (action) {
      case 'copy':
        _copyContent(context);
        break;
      case 'source':
        await _openSourceClip(context);
        break;
      case 'edit':
        showDialog(
          context: context,
          builder: (_) => _TodoEditDialog(todo: todo),
        );
        break;
      case 'due':
        final picked = await showDatePicker(
          context: context,
          initialDate: todo.dueAt ?? DateTime.now(),
          firstDate: DateTime(2020),
          lastDate: DateTime(2100),
        );
        if (picked != null) {
          await provider.updateTodo(todo.copyWith(dueAt: picked));
        }
        break;
      case 'clear_due':
        await provider.updateTodo(todo.copyWith(dueAt: null));
        break;
      case 'delete':
        await provider.deleteTodo(todo.id);
        break;
    }
  }

  /// Opens the clipboard record this task was made from. The clip may have been
  /// pruned by history_limit / retention_days since — that is exactly why the
  /// task keeps its own content snapshot — so a missing clip is reported, not
  /// treated as an error.
  Future<void> _openSourceClip(BuildContext context) async {
    final clipId = todo.clipId;
    if (clipId == null || clipId.isEmpty) return;
    final clipboard = context.read<ClipboardProvider?>();
    if (clipboard == null) return;
    ClipboardItem? item;
    for (final candidate in clipboard.items) {
      if (candidate.id == clipId) {
        item = candidate;
        break;
      }
    }
    if (item == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Source clip is no longer in history '
              '(pruned by history limit or retention)'),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ItemDetailScreen(item: item!)),
    );
  }
}

class _TodoEditDialog extends StatefulWidget {
  final TodoItem? todo;

  const _TodoEditDialog({this.todo});

  @override
  State<_TodoEditDialog> createState() => _TodoEditDialogState();
}

class _TodoEditDialogState extends State<_TodoEditDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _contentCtrl;
  DateTime? _dueAt;
  int _priority = 0;
  final _formKey = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController(text: widget.todo?.title ?? '');
    _contentCtrl = TextEditingController(text: widget.todo?.content ?? '');
    _dueAt = widget.todo?.dueAt;
    _priority = widget.todo?.priority ?? 0;
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _contentCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.todo != null;
    return AlertDialog(
      title: Text(isEdit ? 'Edit Task' : 'New Task'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _titleCtrl,
                  autofocus: !isEdit,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    border: OutlineInputBorder(),
                  ),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _contentCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Content (optional)',
                    border: OutlineInputBorder(),
                  ),
                  maxLines: 4,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.event, size: 16),
                        label: Text(
                          _dueAt == null
                              ? 'No due date'
                              : DateFormat('MMM d, yyyy').format(_dueAt!),
                        ),
                        onPressed: _pickDueDate,
                      ),
                    ),
                    if (_dueAt != null)
                      IconButton(
                        tooltip: 'Clear due date',
                        icon: const Icon(Icons.clear, size: 16),
                        onPressed: () => setState(() => _dueAt = null),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Normal')),
                    ButtonSegment(value: 1, label: Text('High')),
                    ButtonSegment(value: 2, label: Text('Urgent')),
                  ],
                  selected: {_priority},
                  onSelectionChanged: (s) =>
                      setState(() => _priority = s.first),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(isEdit ? 'Update' : 'Create'),
        ),
      ],
    );
  }

  Future<void> _pickDueDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueAt ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _dueAt = picked);
  }

  void _save() {
    if (!_formKey.currentState!.validate()) return;
    final provider = context.read<TodoProvider>();
    final title = _titleCtrl.text.trim();
    final content = _contentCtrl.text;

    if (widget.todo == null) {
      provider.addTodo(
        title: title,
        content: content,
        dueAt: _dueAt,
        priority: _priority,
      );
    } else {
      provider.updateTodo(widget.todo!.copyWith(
        title: title,
        content: content,
        dueAt: _dueAt,
        priority: _priority,
      ));
    }
    Navigator.pop(context);
  }
}
