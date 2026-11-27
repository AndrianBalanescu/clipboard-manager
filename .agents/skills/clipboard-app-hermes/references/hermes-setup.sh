#!/bin/bash
# Hermes self-setup for ClipboardApp control
# Run once to ensure Hermes can fully control the app

echo "=== ClipboardApp Hermes Setup ==="

# 1. Ensure config has the right external_dirs
cd <project-root>

# 2. Create .hermes dir for project-level context
mkdir -p .hermes/skills
echo "✅ .hermes/skills directory ready"

# 3. Verify flutter is available
which flutter >/dev/null 2>&1
if [ $? -eq 0 ]; then
    FLUTTER_VER=$(flutter --version 2>/dev/null | head -1)
    echo "✅ Flutter: $FLUTTER_VER"
else
    echo "❌ Flutter not found in PATH"
fi

# 4. Ensure window_manager plugin is installed
grep -q "window_manager" pubspec.yaml
if [ $? -ne 0 ]; then
    flutter pub add window_manager
    echo "✅ window_manager added"
fi

# 5. Ensure hotkey_manager is installed
grep -q "hotkey_manager" pubspec.yaml
if [ $? -ne 0 ]; then
    flutter pub add hotkey_manager
    echo "✅ hotkey_manager added"
fi

# 6. Test build
flutter build macos --release 2>/dev/null
if [ $? -eq 0 ]; then
    echo "✅ Release build succeeds"
else
    echo "❌ Release build failed — run 'flutter build macos --release' for details"
fi

echo ""
echo "=== Setup complete ==="
echo "Branch A: variant-a"
echo "Branch B: variant-b"
echo "Cron job: clipboard-hermes-loop (every 2h)"
