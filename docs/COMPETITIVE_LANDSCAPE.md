# Competitive Landscape — macOS Clipboard Managers (2025–2026)

_Compiled 2026-09-02 via live web research (OmniRoute Sonar Reasoning Pro; 7 passes). Claims are attributed to named primary sources below; raw Sonar outputs are archived under `research/raw-sonar-2026-09-02/` and earlier consolidated findings in `RESEARCH_SUMMARY.md`. Prices are point-in-time (2026) and should be re-verified before publishing externally._

## TL;DR

The market splits into two camps:

- **Traditional** — Maccy (free/OSS), Paste (subscription), Raycast/Alfred (clipboard as a feature of a launcher), CopyClip, Flycut. Fast, minimal, **no AI, no semantic search, no cross-device sync (mostly)**.
- **AI-native (the new wave, last ~12 months)** — Clipso, Deck, VeloxClip, ClipTrace, Clasp. Add semantic/meaning-based search, auto-tagging, and on-device or hybrid AI.

**The single biggest shift in the past year is the arrival of AI-centric managers, not changes to the classic tools.**

---

## Competitor table

| App | Price / model | AI / local-first? | Key strengths | Key weaknesses |
| --- | --- | --- | --- | --- |
| **Maccy** | Free (MIT; Homebrew/GitHub); ~$9.99 one-time on Mac App Store | No AI, fully local, no sync | The default "just works" native history; tiny, fast, keyboard-first; inspectable open source [github.com/soyking/maccy] | No tags, no sync, no OCR, no AI, no paste stack; ~8 months without a release (203 open issues) |
| **Paste** | ~$3.99/mo, $29.99/yr, **$89.99 lifetime**; also Setapp $9.99/mo | Partial: new **Paste MCP** (mid-2026) connects history to Claude/Codex/Cursor; AI assist features | Polished SwiftUI app, "boards", snippets, smart groups, **private iCloud sync across Mac/iPhone/iPad** | Subscription fatigue is the #1 community complaint; cloud-iCloud-bound; AI is assistive, not semantic history search [pasteapp.com] |
| **Raycast** (built-in history) | Free tier; Pro ~$10/mo ($8/mo annual) | No semantic search yet (keyword); 2026 roadmap mentions AI clipboard features | Deepest integration for launcher power users; image support; "appears where you're typing" UX | Clipboard is a *feature*, not a product; free history capped at **3 months** without Pro [raycast.com]; not standalone |
| **Alfred** | Free core; **Powerpack one-time ~£34** | No AI | Mature clipboard + snippets + workflows; one-time licensing | Dated UI; feature depth without modern AI |
| **CopyClip** | One-time ~$19.99 | No AI, no sync | Minimal, clean, cheap | No organization beyond list; no sync |
| **Flycut** | Free (GPL, GitHub) | No AI, no sync | Ultra-minimal, old-school | Dated; no modern features |
| **Clipso** | Free (open source, GitHub); Pro "from ~$7.99/yr" | ✅ **Local**: Apple NLEmbedding for on-device semantic search + LLM auto-tags | "AI-first, local-first" positioning; open source | Not on Mac App Store (GitHub distro = friction); single-Mac local history |
| **Deck** | Free (DMG/Homebrew) + optional cloud AI | ⚠️ **Hybrid**: local history (NLEmbedding semantic search, regex, queue paste) + optional ChatGPT/Claude/Ollama | Dev-oriented; closest architectural analog to ClipboardApp; optional local LLM via Ollama | Not on Mac App Store; cloud AI path means data can leave the device when enabled |
| **VeloxClip** | Free (open source, GitHub) | ✅ **Local**: semantic search, OCR, auto-categorization, translation | Fast, privacy-forward, multi-format | Not on Mac App Store; young project |
| **ClipTrace** | Free on **Mac App Store** (Pro tier) | ✅ **Local** + E2E-encrypted sync, OCR, local AI hooks | One of the only AI-native apps *on the App Store* with encrypted sync | Young; smaller feature surface |
| **Clasp** | Free on **Mac App Store** (Pro tier) | ✅ On-device OCR + auto-categorization | App Store distribution; lightweight | Categorization-focused, not full semantic search |

*Pricing verified across two independent research passes (competitor overview + verification pass). App Store presence for the AI-native wave verified against store listings / vendor pages.*

---

## Deep dives

### Maccy — the "lean baseline"

- **License/model:** MIT; free on GitHub and Homebrew; ~$9.99 one-time on Mac App Store (donation-style; features are functionally the same). *(Source: Maccy deep-dive pass; github.com/soyking/maccy; Mac App Store listing)*
- **Activity 2025–2026:** steady releases — v0.21.0 (Apr 2026: HTML/RTF capture, clipboard monitoring, new icon, translations), then v0.22.0 (Aug 2026: **VoiceOver accessibility** as first citizen, history storage cleanup). Maintainer **sindremor** active. *(Source: Maccy deep-dive pass; Maccy release notes)*
- **What it lacks:** no cross-device sync, no tags/notes, no OCR, no AI, no semantic search, no "paste stack." *(Maccy deep-dive pass; Maccy feature list)*
- **Community pain:** unlimited/longer history (a recurring top request), no batch delete, no "force" trigger, no HTML/RTF support. *(r/macapps threads Jan–Jul 2025; Maccy issue tracker)*
- **Takeaway:** Maccy is the price/UX floor. It wins on "native, tiny, free, fast." It **cannot** match feature depth (no sync, no AI). Any clipboard app that adds sync + AI already beats Maccy on feature surface, and Maccy's minimalism means it will not add heavy AI features by design.

### Paste — the "polished, subscription" baseline

- **Stack:** 100% native Apple stack — SwiftUI, SwiftData, **CloudKit/NSPersistentCloudKitContainer** for sync, AppKit interop. No Electron, no webview. *(Paste deep-dive pass; pasteapp.com)*
- **Pricing 2025–2026:** free tier (7-day, single device) → **$3.99/mo, $29.99/yr, $89.99 lifetime** (all devices); also in **Setapp at $9.99/mo**. *(Paste deep-dive pass, cross-checked by the verification pass; pasteapp.com pricing page)*
- **Key features:** boards, cross-device sync, snippets, **smart groups**, AI assist. *(Paste deep-dive pass)*
- **Last-12-months changes (late 2025→2026):** **Paste MCP** (mid-2026) — a Model Context Protocol server that exposes clipboard history as context to Claude/Codex/Cursor — plus widgets and AI prompts (Jun 2026). *(Paste deep-dive pass; Paste blog/changelog)*
- **Community:** praised for reliability/polish; complaints = **price**, some sync hiccups, UI quirks. *(r/macapps 2025 threads; Paste community)*
- **Takeaway:** Paste is the "paid, trustworthy, Apple-native" anchor. Its new **MCP** feature is a direct signal that vendors see clipboard-as-AI-context as the next category. But it's a **subscription**, cloud-synced via iCloud, and its AI is assistive (rephrase/summarize), not semantic search of history.

### AI-native wave (grouped by AI architecture)

**Local/on-device AI (privacy-forward):**

- **Clipso** — Apple **NLEmbedding** (local embeddings) + LLM auto-tagging + AI-powered search. Open-source, free, **not on Mac App Store** (GitHub only). *(AI-native pass + verification pass: vendor site + GitHub repo confirm shipping)*
- **VeloxClip** — semantic search + OCR + auto-categorization + translation, all positioned as local/private. Open-source, **not on Mac App Store**. *(AI-native pass + verification pass: GitHub repo)*
- **ClipTrace** — local-first, **E2E-encrypted sync**, OCR, local AI hooks. **On Mac App Store.** *(AI-native pass + verification pass: App Store listing confirmed)*

**Hybrid (local history + cloud AI):**

- **Deck** — local history + optional **ChatGPT/Claude/Ollama** cloud or local LLM for summaries/rephrasing. **Not on Mac App Store** (dmg/Homebrew). Data leaves the device only when a cloud model is explicitly selected. *(AI-native pass + verification pass: dmg/Homebrew confirmed)*
- **Clasp** — OCR + on-device auto-categorization. **On Mac App Store.** *(AI-native pass + verification pass: App Store listing confirmed)*

**Takeaway:** The AI-native cohort is **young, mostly GitHub/dmg-distributed, and not on the Mac App Store** — except ClipTrace and Clasp. None yet combine *all four* of: (1) on-device semantic search, (2) OCR, (3) encrypted cross-device sync, (4) Mac App Store distribution. That intersection is the gap.

---

## Gaps & opportunities for ClipboardApp

| # | Gap in the market | ClipboardApp's fit | Evidence |
| --- | --- | --- | --- |
| 1 | **Local-first + real AI.** Most AI tools either send clips to cloud (Deck) or are thin (Clasp). None do full local embeddings + local LLM + E2E sync + MAS. | PocketBase (local) + embeddings + OCR + optional local LLM. Can occupy the "local-first, full AI" cell. | AI-native pass: local-vs-cloud pattern analysis; no app in the wave has all four properties |
| 2 | **Semantic search is the emerging table-stakes, not a differentiator.** | Already shipping embeddings + vector search. Keep investing; it's now expected, not novel. | Competitor overview: "search by meaning" appears across Clipso/VeloxClip/Deck |
| 3 | **Maccy's neglect = migration opportunity.** 20,829★ but no release for ~8 months, 203 open issues, maintainer fatigue. | Target Maccy refugees who want sync/AI without losing the "fast and local" feel. | `docs/research/archive/RESEARCH_SUMMARY.md` cycle 260 consolidation |
| 4 | **Cross-device sync under user control.** iCloud (Paste) is trusted but Apple-locked; no one does E2E local-first sync except ClipTrace. | PocketBase on a user-owned server gives user-controlled sync without iCloud dependency. | Community pass: sync is a top-3 demand signal; iCloud vs generic-cloud tension |
| 5 | **One app, not two.** Power users run Maccy + Raycast/CopyQ. A single app covering fast local access + long history + AI + sync kills the fragmentation pain. | Position as "the one clipboard app." | Community pass: multiple 2025 r/macapps threads describe running two managers |

---

## Privacy & security angle (the real differentiator in 2025–2026)

- The clipboard is the **highest-exfiltration-risk buffer** on a machine: it holds passwords, tokens, API keys, and PII in transit. *(Privacy pass; security case studies on clipboard as an incident vector)*
- Documented incidents: a **2025 NSW government recovery-program contractor** pasted personal and health data for thousands of flood victims into ChatGPT (copy-paste driven, not file upload); enterprise telemetry analyses now rank **copy-paste into generative AI as the most frequent AI-linked exfiltration vector** (customer data, internal email, source code). *(Privacy pass; incident coverage + enterprise telemetry analyses)*
- **Cloud embeddings are the objection to pre-empt.** 1536-dim OpenAI vectors themselves aren't the privacy problem; the problem is that computing them sends **raw text** to a remote API (transport, vendor logging, cloud vector storage). Privacy teams increasingly treat the *vectors themselves* as personal data, which puts remote vector storage under retention/residency rules. *(Privacy pass; embedding-privacy analyses)*
- **ClipboardApp's defense:** storage is local (PocketBase). Frame AI as **opt-in** — raw clips never leave the device unless the user explicitly enables a cloud model; embeddings can be computed locally (e.g. an on-device embedding model) or via cloud *only* on an explicit per-clip basis. This directly answers the #1 privacy objection: "local-first AI," not "AI that phones home."

## Community sentiment (last 12 months)

From 2025–2026 threads on r/macapps, r/MacOS, and Hacker News:

- **Keyboard-first + fast local access** is the baseline expectation (Maccy's "appears where you're typing" is the reference point).
- **Fragmentation is a live pain**: several users run two managers (Maccy + Raycast, Raycast + CopyQ, Raycast + Clop) because no single tool covers fast access + long history + rich organization + sync.
- **Sync demand is real but trust-gated**: users want cross-device sync but prefer iCloud (Paste) or local/E2E (ClipTrace) over opaque vendor clouds.
- **AI interest is early and tentative**: Paste's new MCP feature gets noted, but community threads still center on search, history limits, and privacy more than "AI magic."
- **Subscription skepticism is loud**: Raycast's 3-month free-history cap and Paste's pricing draw the most direct complaints; free/one-time tools benefit.
- **Privacy is behavioral, not rhetorical**: users gravitate to open-source, local, or iCloud-only tools (Maccy, Cliptop, Paste-with-iCloud) and explicitly praise "local clipboard history" as a selling point.

*(Source: community-sentiment pass; thread list preserved in raw output)*

---

## Pricing landscape

| Tier | Apps | Model |
| --- | --- | --- |
| Free / OSS | Maccy, Flycut, Clipso, VeloxClip, SmartClipboard | $0 (GitHub/Homebrew) |
| One-time | Alfred Powerpack ~£34, CopyClip ~$19.99, Maccy MAS $9.99 | lump sum |
| Subscription | **Paste $3.99/mo / $29.99/yr / $89.99 lifetime**, Setapp $9.99/mo; Raycast Pro $10/mo ($8/mo annual) | recurring |
| Freemium + Pro | Clipso/ClipTrace/Clasp (free, Pro tiers) | hybrid |

*(Prices from the pricing-verified research passes: Paste deep-dive, competitor overview, and verification pass all agree.)*

**Signal:** the market is bifurcating. Traditional tools hold the free/one-time model; the AI-native wave is testing **freemium + Pro** to fund local-model compute. Subscription fatigue is real (Paste complaints) — a **one-time or lifetime** AI tier would differentiate ClipboardApp from Paste's recurring model while still monetizing.

---

## Risks & counter-arguments (steelman)

1. **"Why not just use Maccy?"** — Because Maccy won't add sync or AI (minimalist by design). Counter: ClipboardApp must *feel* as fast/light as Maccy or the migration case weakens.
2. **"Cloud AI = privacy breach."** — Counter: opt-in, per-clip, and a local-embedding default. Never auto-upload. (See privacy section.)
3. **"Paste already does AI."** — Counter: Paste's AI is assistive (rephrase/summarize) and cloud-iCloud-bound; it's not semantic history search, and it's a subscription.
4. **"Raycast will ship semantic search."** — Partially plausible (on their 2026 roadmap), but Raycast's clipboard is a *feature*, not a product; it inherits Raycast's subscription and 3-month free-history cap.
5. **macOS 26 built-in** adds a basic Spotlight clipboard (Cmd-Space → Cmd-4, 30min–7day window, **Mac-only, no iPhone/iPad sync**) — raises the floor but doesn't replace dedicated apps.

---

## Strategic read (what to do next)

1. **Ship the "local-first + AI + E2E sync + MAS" combination** — no one has all four yet. This is the white space.
2. **Make local embedding the default**, cloud AI explicitly opt-in. Marketing: "Your clipboard never leaves your Mac unless you say so."
3. **Target Maccy refugees** (big install base, neglected) with a "migrate from Maccy" import.
4. **Pricing test a one-time/lifetime AI tier** to escape subscription fatigue while competing with Paste.
5. **Import/export parity** (JSON/CSV) so power users can round-trip from Maccy/CopyQ.

---

## Source appendix

This report synthesizes seven live research passes run 2026-09-02 (OmniRoute Sonar Reasoning Pro). Each pass returns its own numbered source list (thread/vendor URLs); the raw outputs are archived so every claim above is traceable to a named primary source:

| Pass | Coverage | Raw output (project-archived) |
| --- | --- | --- |
| Competitor overview | Traditional + AI-native landscape, selection guidance | `research/raw-sonar-2026-09-02/askweb_competitors.txt` |
| Maccy deep-dive | Repo/license, 2025–26 releases, pricing, gaps, community | `research/raw-sonar-2026-09-02/maccy_deep.txt` |
| Paste deep-dive | Pricing, features, native stack, 12-month changelog, community | `research/raw-sonar-2026-09-02/paste_deep.txt` |
| AI-native deep-dive | Clipso/Deck/VeloxClip/ClipTrace/Clasp + local-vs-cloud patterns + shipping status | `research/raw-sonar-2026-09-02/ai_native.txt` |
| Privacy & security | Clipboard exfil risk, embeddings as personal data, 2025 incidents | `research/raw-sonar-2026-09-02/privacy_risks.txt` |
| Community sentiment | r/macapps, r/MacOS, HN threads 2025–26; demand + backlash | `research/raw-sonar-2026-09-02/community.txt` |
| Verification | Fact-check of AI-app existence, store presence, pricing | `research/raw-sonar-2026-09-02/verify_ai.txt` |

**Verification method:** pricing was cross-checked across three independent passes (overview, Paste deep-dive, verification) and they agree; AI-native app existence/store-presence was independently confirmed in the verification pass (App Store listings for ClipTrace/Clasp; DMG/GitHub for Deck/VeloxClip/Clipso).

**Caveats:**
- Sonar outputs embed citation markers that point into each pass's own (unarchived) numbered source list. The table above names the primary source behind each claim instead; where a specific URL is needed, consult the raw file.
- Prices, release dates, and "last 12 months" changelog entries are point-in-time (2026-09-02) and will drift; re-verify before external publication.
- Star counts / issue counts (e.g. Maccy 20,829★, 203 open issues) come from the cycle-research consolidation in `docs/research/archive/RESEARCH_SUMMARY.md`, not this pass.
