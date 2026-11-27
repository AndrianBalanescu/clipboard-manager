# ClipboardApp — Agent Instructions

## Build & Testing
Every build should actually build and launch the native macOS app (`flutter run -d macos`) so the user can test it live.

**MANDATORY — REBUILD AFTER EVERY CODE CHANGE:** Any Dart, Swift, hook (`db/pb_hooks/`), or migration change MUST be followed by a rebuild + relaunch so the user is always running the latest binary. Never leave a stale build running while claiming a fix is live — verify the binary mtime is newer than the newest source file after building:
```sh
flutter build macos --debug
kill $(pgrep -f "clipboard_manager.app/Contents/MacOS") 2>/dev/null
open build/macos/Build/Products/Debug/clipboard_manager.app
```
If PocketBase also needs the new hooks/migrations, restart it too (it reads `db/pb_hooks/` + `db/pb_migrations/` on boot).

## Configuration
- PocketBase runs on custom unique port `8099` (not standard 8090) to prevent conflicts with other PocketBase instances.

## Skills
Project skills live under `.agents/skills/` (e.g. `clipboard-app-hermes`). Do not copy into `~/.agents/skills/`.

## Desktop Safety
- Never use `macos_computer_use`, AppleScript/JXA, keyboard/mouse injection, screenshots, or any other interactive desktop automation in this project.
- The user actively works on this desktop. Do not focus windows, type into inputs, press shortcuts, click, open apps, or otherwise affect the desktop.
- Validate only through non-interactive commands, source-level tests, and isolated project processes. If visual end-user validation is needed, ask the user to perform it.

## Cross-Platform Status (as of 2026-09)
- **macOS**: Fully supported and verified (`flutter run -d macos`).
- **Linux/Windows**: Code paths exist (`Platform.isWindows` / `Platform.isLinux` in `pocketbase_manager.dart`), binaries bundled, but no `linux/` or `windows/` Flutter platform folders yet — run `flutter create --platforms=linux,windows .` to scaffold, then verify.
- **macOS-only features** (guard before calling on other platforms): OCR via Vision framework (`ocr_service.dart`), Carbon-based shortcut availability check (`shortcut_service.dart`).