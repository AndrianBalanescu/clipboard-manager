# Mobile Companion Architecture — ClipboardApp on iOS/Android

**Status: design doc. Nothing implemented.**
**Date: 2026-11-25**

## Why the current architecture can't just "ship" to mobile

1. **Embedded PocketBase is a Go binary.** iOS/Android sandbox policies forbid
   spawning bundled server binaries on localhost ports. The embedded-PB model
   is desktop-only by nature.
2. **Clipboard capture is native-only.** `clipboard_service.dart` reads the
   pasteboard through `clipboard_app/pasteboard` MethodChannel, implemented in
   Swift (`macos/Runner/AppDelegate.swift`). Android/iOS need their own native
   listeners.
3. **Global hotkeys, window management, multi-window settings editor** are
   desktop concepts (hotkey_manager, window_manager, desktop_multi_window).

## What already works on mobile untouched

- All UI (screens/widgets/theme) — needs responsive tweaks only.
- `jev_triage_service`, `code_transform_service`, `secret_redaction_service`,
  `history_cluster_service`, `quick_action_service`, `vector_search_service`
  (pure Dart, zero platform channels).
- `pocketbase_service` REST/SSE client — works as-is when pointed at a server.
- Models, providers, content-type detection, curl parser.

## Target architecture: thin client + shared backend

```
┌────────────── Desktop (macOS/Linux/Windows) ──────────────┐
│ Flutter app + EMBEDDED PocketBase (or remote — flag)      │
│ Writes history to PocketBase, syncs via SSE               │
└──────────────────────┬────────────────────────────────────┘
                       │ REST + SSE (already built)
┌──────────────────────▼────────────────────────────────────┐
│              PocketBase server (homelab / VPS)             │
│  Same pb_hooks (capture API, AI queue, retention)          │
│  Collection rules: auth-gated (already done)               │
└──────────────────────┬────────────────────────────────────┘
                       │
┌──────────────────────▼────────────────────────────────────┐
│              Mobile companion (iOS + Android)              │
│  Flutter app, NO embedded PB:                              │
│   • pocketbase_service → remote URL (settings field)       │
│   • ClipboardListener (native) → POST /api/clipboard       │
│   • Local cache: Drift/SQLite for offline browsing         │
└────────────────────────────────────────────────────────────┘
```

Key insight: the hooks auth work (done 2026-11-23) is what makes the remote
model safe — every collection is `@request.auth.id != ''`, so a phone with a
user token can sync without exposing history to the LAN.

## Implementation plan (order of work)

### Phase 0 — Backend reachable (½ day)
- Settings gets a "Sync endpoint" field (default: embedded for desktop, empty
  = local-only on mobile).
- `pocketbase_service` gains a mode: `embedded | remote`. In remote mode skip
  `pocketbase_manager` entirely (never spawn a binary).
- Deploy PocketBase on the homelab behind Tailscale; run migrations + copy
  pb_hooks. Phone authenticates as a `users` record (not superuser — note the
  hook ownership checks now work correctly).

### Phase 1 — Android (2–3 weeks)
- `flutter create --platforms=android .`
- **ClipboardListener.kt**: `ClipboardManager.OnPrimaryClipChangedListener`
  → on change: read text → POST `/api/clipboard` with auth token. Android 10+
  restricts background clipboard access; use a foreground service with a
  persistent notification (standard pattern for clipboard managers) — Play
  policy requires declaring `isPrimaryClipRead` use in Play Console.
- UI: reuse `home_screen` in list mode; hide dock/full-screen widgets behind
  `defaultTargetPlatform` checks.
- Drift cache (optional, Phase 1b): local mirror of last N items for offline.

### Phase 2 — iOS (2–3 weeks, more friction)
- `UIPasteboard.general.changeCount` polling timer (iOS has NO push listener;
  ~0.5s poll while app active, background fetch otherwise — same approach
  Maccy-class iOS apps use).
- Share-extension: "share to ClipboardApp" is the practical capture path.
- App Store review: clipboard access triggers the iOS paste-notice; document
  the use case honestly.

### Phase 3 — Polish
- Push sync via PocketBase SSE (client already supports subscriptions).
- Mobile-specific: pull-to-refresh, swipe actions, biometric unlock for
  CREDENTIAL tier items (reuse `secret_redaction_service` tiers).

## Total honest estimate
- Android companion: **~4 weeks**
- iOS companion: **+3 weeks** (App Store friction dominates)
- Prerequisite: homelab PocketBase deployment (hours, given the hooks/rules
  are already correct).

## What NOT to do
- Don't try to embed PocketBase on mobile (binary exec + port binding will be
  rejected).
- Don't write a separate mobile app from scratch — 70% of this codebase is
  already platform-neutral Dart.
- Don't capture clipboards silently on iOS — Apple's paste-notice will fire
  and App Review will flag it. Use share-extension as the primary capture.
