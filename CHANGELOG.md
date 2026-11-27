# Changelog — Clipboard Manager

Notable user-facing changes. Grouped by feature release.

## 2026-07-28 — Organization & Quality

### Features
- **Clipboard groups** — create, assign, filter, and batch operations on clipboard items (#16)
- **Infinite scroll pagination** — lazy-load clipboard history for large datasets (#12)
- **Usage statistics dashboard** — track clipboard activity and insights (#11)
- **Advanced search filters** — filter by content type, date range, tags (#10)
- **Export/Import** — backup and restore clipboard data via Settings UI (#9)
- **Paste stack** — LIFO/FIFO ordering for sequential paste workflows (#8)

### Fixes
- Cleared all 12 dart analyze warnings — dead code removal, unused imports (#15)
- **Deduplication** — automatic removal of duplicate clipboard items from history (#14)
- copyWith null field clearing via sentinel pattern (#7)

### Tests
- Unit tests for ClipboardItem, Tag, CustomPrompt models (#13)
- 136 total tests passing
