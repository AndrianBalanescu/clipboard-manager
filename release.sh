#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────
# release.sh — one-command release for ClipboardApp
#
# Usage:
#   ./release.sh [version]        # e.g. ./release.sh 1.0.2
#   ./release.sh                  # bumps patch version automatically
#
# What it does:
#   1. Verifies clean git tree & you're on main
#   2. Runs the full local gate: flutter analyze + flutter test
#   3. Bumps pubspec.yaml version, commits the release
#   4. Creates and pushes the vX.Y.Z tag
#      → GitHub Actions (.github/workflows/release.yml) then builds
#        macOS/Linux/Windows installers and attaches them to a GitHub Release
#      → push to main also deploys the homepage (homepage.yml → GitHub Pages)
#   5. Prints the live links once the run finishes (polls in background not
#      required — check with: gh run list --repo AndrianBalanescu/clipboard-manager)
# ─────────────────────────────────────────────────────────────────────────
set -euo pipefail

REPO="AndrianBalanescu/clipboard-manager"
cd "$(dirname "$0")"

# 1. Preconditions
if [[ -n "$(git status --porcelain)" ]]; then
  echo "❌ Working tree not clean. Commit or stash first."
  git status --short
  exit 1
fi
BRANCH="$(git branch --show-current)"
if [[ "$BRANCH" != "main" ]]; then
  echo "❌ You're on '$BRANCH' — releases go from main."
  exit 1
fi

# 2. Local gate
echo "▶️  flutter analyze..."
flutter analyze
echo "▶️  flutter test (369 tests)..."
flutter test

# 3. Version bump
CURRENT=$(grep -oE '^version: .*\+' pubspec.yaml | sed 's/version: //;s/+.*//')
if [[ -n "${1:-}" ]]; then
  VERSION="$1"
else
  # auto: bump patch (1.2.3 -> 1.2.4)
  IFS=. read -r MAJOR MINOR PATCH <<< "$CURRENT"
  VERSION="$MAJOR.$MINOR.$((PATCH + 1))"
fi
echo "▶️  Releasing v$VERSION (current: v$CURRENT)"
if [[ "$VERSION" == "$CURRENT" ]]; then
  echo "❌ New version must differ from $CURRENT"
  exit 1
fi

python3 - "$VERSION" <<'EOF'
import re, sys
v = sys.argv[1]
s = open('pubspec.yaml').read()
s = re.sub(r'^version: .*\+', f'version: {v}+1', s, count=1, flags=re.M)
open('pubspec.yaml','w').write(s)
EOF

git add pubspec.yaml
git commit -m "release: v$VERSION"
git tag -a "v$VERSION" -m "Release v$VERSION"

# 4. Push → triggers Release + CI + Homepage workflows
git push origin main
git push origin "v$VERSION"

echo ""
echo "✅ v$VERSION pushed. GitHub Actions is now building installers (~10 min)."
echo ""
echo "   Monitor:  gh run watch --repo $REPO \$(gh run list --repo $REPO --limit 1 --json databaseId --jq '.[0].databaseId')"
echo "   Release:  https://github.com/$REPO/releases/tag/v$VERSION"
echo "   Homepage: https://andrianbalanescu.github.io/clipboard-manager/"
echo "   Assets:   https://github.com/$REPO/releases/expanded_assets/v$VERSION"
