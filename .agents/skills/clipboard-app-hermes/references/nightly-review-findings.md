# Nightly Review Findings — June 25, 2026

This document captures the exact error transcripts and code patterns found during a night shift review of clipboardApp. Use this to avoid missing the same issues in future sessions.

## Commands Used for Quick Scan

```bash
git status --short
find lib -name '*.dart' -exec stat --format='%Y %n' {} \; | sort -rn | head -5
grep -r "catch(e)" lib/ --include="*.dart"
cat pubspec.yaml | head -35
git diff lib/models/*.dart | head -100
```

## Key Findings (What to Look For)

### 1. Bare Catch Blocks = Silent Failures

**Files affected:** 16 total, including:
- services/clipboard_service.dart *(worst offender)*
- providers/custom_prompt_provider.dart
- providers/settings_provider.dart
- providers/clipboard_provider.dart
- utils/content_type_detector.dart
- screens/settings_screen.dart
- ...

**Pattern to fix:**
```dart
// ❌ BAD: silent failure
catch (e) {
  print('Error: $e');
}

// ✅ GOOD: context + stack trace
catch (e, st) {
  final method = _currentMethod ?? 'unknown';
  print('[ERROR in $method] $e\n$st');
}
```

**Why it matters:** Without the stack trace, you can't tell where in the call chain an error occurred. With it, debugging a failing duplicate check becomes trivial.

### 2. Null-Safety Compliance Improvements Found

In `lib/models/clipboard_item.dart`, the constructor defaults were improved:

```dart
// ❌ Before: bare empty collections
})  : copiedAt = copiedAt ?? [],
      tags = tags ?? [],
      ai = ai ?? {},
      tagIds = tagIds ?? [];

// ✅ After: const for compile-time constants
})  : copiedAt = copiedAt ?? const [],
      tags = tags ?? const [],
      ai = ai ?? const {},
      tagIds = tagIds ?? const [];
```

**Rule:** Always use `const []` and `const {}` in constructor defaults. This is required by strict null-safety linters in production.

### 3. Error Handling in Data Parsing

The original `_parseRecordInternal` had an overly broad try-catch:
```dart
try {
  return _parseRecordInternal(record);
} catch (e, stackTrace) {
  print('ERROR in ClipboardItem.fromRecord: $e');
  print('Stack: $stackTrace');
  // returns fallback item instead of crashing
}
```

This was removed and replaced with explicit timestamp parsing that handles missing fields gracefully without a blanket catch-all.

## Files Modified (Recent Changes)

- `lib/models/clipboard_item.dart` — best null-safety compliance example
- `lib/services/clipboard_service.dart` — minor formatting fixes, good error handling
- `lib/widgets/top_toolbar.dart` — widget removal unrelated to bug fixes
- `lib/widgets/ai_results_section.dart` — unused import removed, UI simplification

## Dependency Health Status

- **pocketbase**: 0.23.0+1 → latest 0.24.0 (released ~31 days ago)
  - Changelog: additive features only, no breaking API changes
  - Safe to keep or upgrade

- **provider**: 6.1.1 → latest 6.1.5+1
  - Minor version with documented migration notes
  - No unexpected breaks expected

**Conclusion:** No urgent dependency updates needed.

## AI Hooks Status

`pb_hooks/` directory does not exist. No AI hooks implemented yet — no prompt injection surface to review.

If hooks are added later, remember to:
- Sanitize clipboard content before sending to AI API (strip emails, tokens)
- Add rate limiting and retry logic
- Use structured JSON output schemas in prompts

## Quick Win Identified

**Fix:** Add context logging to bare catch blocks across services/, providers/, utils/

**Effort:** 20 minutes find-and-replace

**Impact:** Dramatically easier debugging when external failures occur (API calls, file ops, AI hooks)

---

*This document is a snapshot of findings from June 25, 2026. Future sessions should run the same scan commands and compare results.*