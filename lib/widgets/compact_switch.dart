import 'package:flutter/material.dart';
import '../utils/theme.dart';

/// A sleek, compact toggle switch styled for desktop macOS minimalism.
///
/// Much tighter footprint than standard Material 3 Switch (34x20 vs 52x32),
/// with smooth sliding thumb and low-contrast muted palette.
class CompactSwitch extends StatefulWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeTrackColor;
  final Color? inactiveTrackColor;
  final Color? activeThumbColor;
  final Color? inactiveThumbColor;

  const CompactSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeTrackColor,
    this.inactiveTrackColor,
    this.activeThumbColor,
    this.inactiveThumbColor,
  });

  @override
  State<CompactSwitch> createState() => _CompactSwitchState();
}

class _CompactSwitchState extends State<CompactSwitch> {
  bool _isHovered = false;

  void _handleTap() {
    if (widget.onChanged != null) {
      widget.onChanged!(!widget.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final enabled = widget.onChanged != null;

    final defaultActiveTrack = isDark
        ? const Color(0xFF4A4E69)
        : const Color(0xFF5B617C);
    final defaultInactiveTrack = isDark
        ? const Color(0xFF222226)
        : const Color(0xFFE2E2E6);

    final trackColor = widget.value
        ? (widget.activeTrackColor ?? defaultActiveTrack)
        : (widget.inactiveTrackColor ?? defaultInactiveTrack);

    final thumbColor = widget.value
        ? (widget.activeThumbColor ?? const Color(0xFFB4B4B4))
        : (widget.inactiveThumbColor ?? (isDark ? const Color(0xFF6B6B75) : const Color(0xFF8E8E98)));

    final borderColor = isDark
        ? (widget.value ? const Color(0x33B4B4B4) : const Color(0x22FFFFFF))
        : (widget.value ? Colors.transparent : const Color(0x1F000000));

    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(
        onTap: enabled ? _handleTap : null,
        behavior: HitTestBehavior.opaque,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 150),
          opacity: enabled ? (_isHovered ? 1.0 : 0.92) : 0.4,
          child: Container(
            width: 34,
            height: 20,
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              color: trackColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: borderColor,
                width: 1,
              ),
            ),
            child: AnimatedAlign(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeInOut,
              alignment:
                  widget.value ? Alignment.centerRight : Alignment.centerLeft,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: thumbColor,
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.baseDark.withValues(alpha: 0.25),
                      blurRadius: 2,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
