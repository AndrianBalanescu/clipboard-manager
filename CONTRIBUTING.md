# Contributing to ClipboardApp

Thanks for your interest! The project is **macOS-first today**; Linux/Windows support is scaffolding-pending (see README roadmap).

## Getting started

```bash
flutter pub get
flutter run -d macos    # app embeds its own PocketBase on 127.0.0.1:8099
flutter test
```

See the README's Getting Started section for details. No backend setup is required — the app launches PocketBase, runs migrations, and self-authenticates.

## Project layout

| Path | What lives there |
|---|---|
| `lib/services/` | Business logic (PocketBase client, triage, transforms, shortcuts) |
| `lib/providers/` | Riverpod-style state (plain `ChangeNotifier`) |
| `lib/widgets/`, `lib/screens/` | UI |
| `db/pb_hooks/` | PocketBase JSVM hooks (JS) — capture API, AI queue, pruning |
| `db/pb_migrations/` | PocketBase schema migrations |
| `macos/` | macOS runner, Swift AppDelegate (shortcuts, status item) |

## Ground rules

- **Any change to Dart, Swift, `db/pb_hooks/`, or `db/pb_migrations/` must be followed by a rebuild + relaunch** so you're running the latest code. PocketBase reads hooks/migrations on boot — restart it if those changed.
- Port **8099** is intentional (avoids clashes with other PocketBase instances). Don't change it casually.
- Never commit secrets: superuser passwords are auto-generated per install (`.pb_admin_pass`); `.env` is gitignored.
- macOS-only APIs (OCR via Vision, Carbon shortcuts) must stay behind `Platform.isMacOS` guards.
- Tests: prefer source-level/unit tests; 60 test files exist under `test/`. New features need coverage for models/services.

## Before opening a PR

```bash
flutter analyze   # should be clean
flutter test      # all green
```

Keep PRs focused; one logical change per PR.

## Releases

Releases are maintainer-driven and fully automated — see
[docs/RELEASE.md](docs/RELEASE.md). In short: `./release.sh` runs the local
gate, bumps the version, pushes the tag, and GitHub Actions builds the
installers for macOS/Linux/Windows and publishes the homepage.
