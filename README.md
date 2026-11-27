# Clipboard Manager

> **Flutter + PocketBase (:8099) · macOS (full) · Linux/Windows (text/image capture works; source-app attribution & global hotkey paste pending) · Mobile (companion planned)**

A developer-grade, high-performance clipboard manager built with Flutter and an embedded PocketBase backend. Designed for speed (<2ms capture latency), privacy (local-first deterministic triage, secret redaction, and local AI options), and developer workflows (in-process code transforms, interactive OpenAPI/Scalar docs, and smart clustering).

---

## ⚡ What's Implemented & Verified

### 1. Developer Productivity & In-Process Transforms
- **JSON & Data Converters**: Instant pure-Dart transformation of JSON into TypeScript interfaces, Dart models with `fromJson`/`toJson`, or SQL `CREATE TABLE` schemas.
- **cURL Converter**: Converts complex cURL requests into JavaScript `fetch()` or Python `requests` snippets.
- **JWT & Unix Time Inspector**: Instant payload decoding and timestamp parsing.
- **Secret Redaction Shield**: Regex-based masking for OpenAI API keys, GitHub PATs, AWS Access Keys, Bearer tokens, and RSA/SSH private keys with one-click copy of clean sanitized versions.

### 2. Smart Triage & Context Awareness
- **Tier 0 Deterministic Triage**: Real-time (<0.1ms) zero-dependency heuristic classification (`CODE`, `URL`, `DATA`, `CREDENTIAL`, `TRANSIENT`, `PROSE`) using content structure and macOS `source_app` detection (Terminal, VS Code, Chrome, etc.).
- **Project Context Inference**: Infers the active project name from file paths and `git clone/checkout` commands in clipboard text, storing it in `ai._triage.project`.
- **Retroactive Triage Batch Tool**: Re-triages older unclassified clipboard items in bulk with real-time UI progress.
- **Smart Command Bar**: Natural-language batch filtering dialog ("show code", "from terminal") for triage category, source app, and content type.

### 3. History Clean & Cluster Wizard
- **Iterative Edit Deduplication**: Groups rapid successive edits into clusters and keeps the final state, preventing clipboard bloat.
- **Transient Cleaner**: Detects and purges temporary verification codes (OTPs) and noisy short-lived snippets.
- **Safe Review**: Non-destructive review UI with pre-execution diff preview.

### 4. PocketBase Backend & API Docs
- **Embedded Instance**: PocketBase runs on unique port `8099` (`127.0.0.1:8099`) with asynchronous background AI queues and retention pruning in Goja hooks.
- **Scalar OpenAPI Reference**: Interactive OpenAPI 3.1 schema and Scalar docs served directly at `http://127.0.0.1:8099/docs` and `/api/openapi.json`.
- **Live AI Diagnostics**: Real-time diagnostic latency probes for Ollama/OpenRouter connections, BGE-M3/text-embedding-3-small embeddings, and reranker endpoints.

---

## 🏗️ Architecture

```
Flutter Client (macOS; Linux/Windows pending)
  │
  ├──► Local Services (<2ms in-process Dart)
  │      ├── CodeTransformService (JSON/cURL/JWT/Timestamp)
  │      ├── SecretRedactionService (API Keys, Bearer, RSA)
  │      ├── JevTriageService (Tier 0 Rule Engine + Source App)
  │      ├── ProjectContextService (Path & Git Command Inference)
  │      └── HistoryClusterService (Similarity & Edit Deduplication)
  │
  └──► Embedded PocketBase (:8099)
         ├── REST API + Realtime SSE Subscriptions
         ├── /docs (Embedded Scalar OpenAPI 3.1 Docs)
         └── pb_hooks/ (Async AI Queue, Retention, Cron Pruning)
```

---

---

## 📚 Documentation

- **[Features & Capabilities](docs/FEATURES.md)** — Detailed breakdown of transforms, triage, search, and cleanup tools.
- **[Feature Comparison Matrix](docs/FEATURE_COMPARISON.md)** — ClipboardApp vs. Maccy, Raycast, Paste, CleanClip, and PastePal.
- **[Architecture & Performance Audit](docs/ARCHITECTURE_AUDIT.md)** — PocketBase hooks, latency budgets, and concurrency architecture.
- **[Audit & Remediation Report](docs/AUDIT_FALLACIES_2026-09-20.md)** — 2026-09 remediation summary with test and endpoint verification.
- **[PocketBase Bundling Runbook](docs/POCKETBASE_BUNDLING_SETUP.md)** — Packaging, sandbox entitlements, and standalone macOS distribution.
- **[Competitive Research](docs/COMPETITIVE_LANDSCAPE.md)** — Deep dive into the macOS clipboard landscape.

---

## 🚀 Getting Started

> **Platform status: macOS works today. Linux and Windows are *beta* — scaffolded, capture works, source-app/OCR pending.** (see Roadmap)

### Option A — prebuilt binaries
Grab the latest installers from [GitHub Releases](../../releases/latest): macOS `.zip` (~100 MB, unsigned — right-click → Open on first launch), Linux/Windows `.zip`/`.tar.gz`.

### Option B — run from source

#### Prerequisites
- [Flutter SDK](https://docs.flutter.dev/get-started/install) ≥ 3.x (macOS desktop enabled)
- Xcode + CocoaPods (macOS build)

### Run it (macOS)
```bash
git clone <this-repo> && cd clipboardApp
flutter pub get
flutter run -d macos
```

The app **embeds and launches its own PocketBase** on `127.0.0.1:8099` — no backend setup needed. On first boot it generates a random superuser password (stored in the app's data dir as `.pb_admin_pass`), runs all migrations, and self-authenticates. AI features are optional and off by default; configure Ollama/OpenRouter in Settings.

### Development helper
```bash
./run_dev.sh   # starts PocketBase + flutter run with hot reload
flutter test   # 60 test files / ~320 tests
```

---

## 🧪 Verification & Testing

- **Unit & Widget Suite**: Full test coverage across models, services, UI cards, providers, and integration flows. Run `flutter test` to verify.
- **Test Command**:
  ```bash
  flutter test
  ```
- **Launch Native App (macOS)**:
  ```bash
  flutter run -d macos
  ```

---

## 📋 What Remains / Roadmap

1. **Linux & Windows support**:
   - ✅ Platform runners exist (`linux/`, `windows/`), all plugins have native implementations, PocketBase binaries are bundled.
   - ⏳ Pending on Linux/Windows: `source_app` attribution (which app was copied from), the pasteboard change-counter (we fall back to content-hash detection), and OCR. Text and image **capture works** through `super_clipboard`'s Rust core with MD5-based change detection, and global hotkeys (toggle + ⌘1–9 quick paste) work through `hotkey_manager`'s cross-platform implementations.
2. **Mobile companion (iOS/Android)**:
   - Pure-Dart layers (UI, triage, transforms, clustering) are mobile-ready today. Data layer needs a swap: embedded PocketBase cannot run on mobile — point the client at a remote/self-hosted PocketBase instance, or add a Drift/SQLite local store. Clipboard capture requires native Kotlin (`ClipboardManager`) and Swift (`UIPasteboard`) implementations.
3. **Optional Cloud Fallback (Tier 1 Jev / LLM)**:
   - Optional API key input in Settings for cloud-based classification of ambiguous text when Tier 0 confidence is $<0.85$.
4. **Multi-device Sync (Optional P2P / Remote PB)**:
   - Point PocketBase client to a remote synchronized instance or local homelab replica.
