import 'package:flutter/material.dart';
import '../utils/theme.dart';
import 'package:intl/intl.dart';

class CopiedAtTimeline extends StatelessWidget {
  final List<String> copiedAt;

  const CopiedAtTimeline({super.key, required this.copiedAt});

  DateTime? _parseDateTime(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return null;
    try {
      // Try ISO format first
      return DateTime.parse(dateStr);
    } catch (e) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (copiedAt.isEmpty) {
      return const SizedBox.shrink();
    }

    final dateFormat = DateFormat('MMM dd, yyyy HH:mm:ss');
    final parsedDates = copiedAt
        .map((d) => _parseDateTime(d))
        .where((d) => d != null)
        .cast<DateTime>()
        .toList()
      ..sort((a, b) => b.compareTo(a)); // Most recent first

    if (parsedDates.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.history, size: 18, color: Colors.green.shade700),
            const SizedBox(width: 8),
            const Text(
              'Copy History',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 8),
            Chip(
              label: Text('${parsedDates.length}'),
              backgroundColor: Colors.green.shade100,
              labelStyle: TextStyle(fontSize: 11, color: Colors.green.shade700),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...parsedDates.asMap().entries.map((entry) {
          final index = entry.key;
          final date = entry.value;
          final isFirst = index == 0;
          
          return Padding(
            padding: const EdgeInsets.only(left: 12, bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: isFirst ? AppTheme.emeraldColor : AppTheme.iconMutedDark,
                        shape: BoxShape.circle,
                      ),
                    ),
                    if (index < parsedDates.length - 1)
                      Container(
                        width: 2,
                        height: 20,
                        color: AppTheme.borderDark,
                      ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    dateFormat.format(date),
                    style: TextStyle(
                      fontSize: 12,
                      color: isFirst ? AppTheme.emeraldColor : AppTheme.textSecondary,
                      fontWeight: isFirst ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }
}

