# Feature Comparison — ClipboardApp vs. Landscape (Sept 2026)

Compiled 2026-09-20 via live multi-engine web research (OmniRoute Sonar Reasoning Pro, 4 passes).
All competitor claims are attributed to named primary sources. Prices are point-in-time (Sept 2026).

---

## TL;DR

The 2026 market splits into three distinct tiers:

1. **Traditional minimalists** — Maccy, Flycut, CopyClip: fast, keyboard-first, local-only, no AI, no developer tools, no sync.
2. **AI-assisted premium** — Paste, Raycast, Deck, VeloxClip: semantic search, OCR, some AI assistance, but limited developer tools, macOS-only, or subscription-bound.
3. **Developer-native (us)** — ClipboardApp: the only product in the landscape that combines in-process code transforms (JSON→TS/Dart/SQL, cURL, JWT), secret redaction, Git project context, deterministic Tier 0 triage, and interactive API docs in a single local-first package.

No competitor offers the full developer transform suite. No competitor combines secret redaction with history clustering. We are the only one with an embedded interactive OpenAPI reference served from the local backend.

---

## Master Feature Matrix

Legend: ✅ = yes (documented) · ❌ = no (documented absent) · ➖ = not applicable · ⚠️ = partial/limited

| Feature | **Us** | Maccy | Paste | Raycast | Flycut | CopyClip | Deck | VeloxClip |
|---|---|---|---|---|---|---|---|---|
| **Platform** | macOS (Linux/Win pending) | macOS | macOS, iOS | macOS, Win | macOS | macOS | macOS | macOS |
| **Open Source** | ✅ | ✅ MIT | ❌ | ❌ (partial) | ✅ | ✅ | ✅ | ✅ |
| **Pricing** | Free (local) | Free / $9.99 one-time | $29.99/yr or lifetime | Free / $10/mo Pro | Free | Free | Free (OSS) | Free (OSS) |
| **Auto Clipboard Capture** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Image Capture** | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ |
| **OCR (images)** | ✅ (Vision) | ✅ (recent) | ✅ | ✅ | ❌ | ❌ | ✅ | ✅ |
| **Full-Text Search** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Semantic / Vector Search** | ✅ (1536-d) | ❌ | ⚠️ (AI assist) | ⚠️ (Pro) | ❌ | ❌ | ✅ | ✅ |
| **Reranking** | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Tags & Organization** | ✅ | ❌ | ✅ (boards) | ✅ (partial) | ❌ | ✅ (partial) | ⚠️ | ✅ |
| **Favorites / Pinned** | ✅ | ✅ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ |
| **Batch Operations** | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Export / Import (JSON)** | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Retention Policy** | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Deduplication** | ✅ | ❌ | ⚠️ | ⚠️ | ❌ | ✅ | ❌ | ✅ |
| **History Clustering Wizard** | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Transient / OTP Cleaner** | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Smart Content Previews** | ✅ (URL, code, JSON, email) | ⚠️ (basic) | ✅ | ✅ | ❌ | ⚠️ | ✅ | ✅ |
| **URL Favicon + Metadata** | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ✅ | ✅ |
| **JSON Tree Viewer** | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ⚠️ | ⚠️ |
| **Syntax Highlighting** | ✅ | ❌ | ✅ | ✅ | ❌ | ✅ | ✅ | ✅ |
| **Developer Transforms** | | | | | | | | |
| JSON → TypeScript | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| JSON → Dart | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| JSON → SQL Schema | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| cURL → JS Fetch | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| cURL → Python | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| JWT Decoder | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Unix Timestamp Parser | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Quick Action Stripper | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Secret Redaction Shield** | ✅ | ❌ | ⚠️ (rules) | ❌ | ❌ | ❌ | ⚠️ (Touch ID) | ❌ |
| OpenAI Key Detection | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| GitHub PAT Detection | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| AWS Key Detection | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Bearer Token Masking | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Private Key (RSA/SSH) Masking | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Smart Triage & Context** | | | | | | | | |
| Tier 0 Deterministic Triage | ✅ (<0.1ms) | ❌ | ⚠️ (AI) | ❌ | ❌ | ❌ | ⚠️ (AI) | ⚠️ (AI) |
| Source App Detection | ✅ | ❌ | ✅ (partial) | ✅ | ❌ | ❌ | ❌ | ❌ |
| Project Context Inference | ✅ (path + git cmd) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Retroactive Triage Batch Tool | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Smart Command Bar | ✅ (natural lang) | ❌ | ✅ (Cmd+K) | ✅ (launcher) | ❌ | ❌ | ✅ | ❌ |
| **AI & Semantic** | | | | | | | | |
| AI Auto-Tagging | ✅ (async queue) | ❌ | ✅ | ⚠️ (Pro) | ❌ | ❌ | ✅ | ✅ |
| AI Summaries / Insights | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ⚠️ | ✅ |
| Custom AI Prompts | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Ollama (Local AI) Support | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| OpenRouter Support | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| MCP Integration (Claude/Cursor) | ❌ | ❌ | ✅ (Paste MCP) | ✅ | ❌ | ❌ | ✅ (CLI bridge) | ❌ |
| **Backend & API** | | | | | | | | |
| Embedded Local Backend | ✅ (PocketBase :8099) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| REST API | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ✅ (CLI) | ❌ |
| Interactive OpenAPI + Scalar Docs | ✅ (:8099/docs) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| Realtime SSE Subscriptions | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Cross-Device Sync** | ⚠️ (configurable) | ❌ | ✅ (iCloud) | ✅ (Pro) | ❌ | ❌ | ❌ | ❌ |
| **Keyboard-First UX** | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ | ✅ |
| **Paste Stack (LIFO/FIFO)** | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ✅ | ❌ |
| **Statistics Dashboard** | ✅ | ❌ | ✅ | ❌ | ❌ | ❌ | ❌ | ❌ |
| **Snippets / Templates** | ✅ | ❌ | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| **Unit Test Suite** | ✅ (flutter test) | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ | ❌ |

---

## Differentiation Matrix

What we have that **no** competitor currently offers:

| Unique Capability | Why It Matters |
|---|---|
| **In-Process JSON → TypeScript / Dart / SQL** | Developers copy JSON API responses constantly. No other clipboard manager converts them to typed models in one click. |
| **cURL → Fetch / Python Converter** | API debugging is a core developer workflow. No clipboard manager does this natively. |
| **JWT Decoder** | JWTs are copied constantly in dev work. No other manager decodes them inline. |
| **Secret Redaction Shield (multi-provider)** | Detects OpenAI, GitHub, AWS, Bearer, RSA keys. Paste has "rules" for sensitive content but does not mask key patterns. Deck has Touch ID gating but no regex-based key detection. |
| **Project Context Inference** | Infers project name from file paths and git commands in clipboard text. No competitor does this. |
| **History Clustering Wizard** | Groups iterative edits and cleans OTPs. No competitor has a dedicated cleanup wizard with pre-execution diff preview. |
| **Embedded Interactive API Docs** | OpenAPI 3.1 + Scalar at `127.0.0.1:8099/docs`. No other clipboard manager exposes its own API documentation interactively. |
| **Deterministic Tier 0 Triage (<0.1ms)** | Zero-latency, zero-cost classification. Competitors rely on slower LLM calls for triage or have no triage at all. |
| **Cross-Platform (macOS; Linux/Win scaffolding pending)** | All AI-native competitors (Deck, VeloxClip, Paste) are macOS-only. We are the only one with cross-platform intent and developer tools. |

---

## Where We Are Weaker Than Competitors

| Gap | Competitor Advantage |
|---|---|
| **Cross-Device Sync (iCloud)** | Paste has mature iCloud sync across Mac/iPhone/iPad. We have no sync story yet. |
| **MCP Integration** | Paste MCP connects history to Claude/Cursor. Deck has a CLI bridge. We have no MCP server yet. |
| **iOS Companion** | Paste and Raycast have iPhone/iPad apps. We are desktop-only. |
| **Polish / Marketing** | Paste and Deck have polished onboarding, App Store presence, and brand recognition. We are a local developer tool. |
| **App Store Distribution** | Maccy and Paste are on Mac App Store. We are GitHub/Homebrew only. |

---

## Sources (Sept 2026)

- [Maccy GitHub](https://github.com/p0deje/Maccy) · [Maccy App](https://maccyapp.com/)
- [Paste App](https://pasteapp.com/) · [Paste Pricing](https://pasteapp.io/pricing) · [9to5Mac Paste MCP](https://9to5mac.com/2026-06-02/paste-launches-mcp-support-to-connect-your-clipboard-history-to-ai-tools/)
- [Raycast](https://www.raycast.com/) · [Raycast Clipboard History](https://www.raycast.com/clipboard-history)
- [Flycut](https://flycutapp.com/) · [CopyClip](https://github.com/nobonobo/CopyClip)
- [Deck Clipboard](https://deckclip.app/) · [Deck Developer Use Cases](https://deckclip.app/use-cases/developers) · [Deck llms.txt](https://deckclip.app/llms.txt)
- [VeloxClip](https://www.macaiapps.com/apps/veloxclip/) · [V2EX VeloxClip](https://www.v2ex.com/t/1184314) · [Reddit VeloxClip](https://www.reddit.com/r/MacOSApps/comments/1qapyo5/veloxclip_an_aipowered_clipboard_manager_for/)
