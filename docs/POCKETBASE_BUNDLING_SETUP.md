# PocketBase Bundling & Distribution Setup

## Overview

This document covers the complete setup for bundling PocketBase with the clipboard app for macOS distribution, including sandbox considerations and build configuration.

## Distribution Options

### Option 1: Direct Distribution (Outside App Store) ✅ EASIEST
- **Disable sandbox** in `Release.entitlements`
- App can execute PocketBase directly
- **Trade-off**: Less secure, but works immediately
- **Use case**: Direct download from your website

### Option 2: App Store Distribution (Requires Sandbox) ⚠️ COMPLEX
- Bundle PocketBase inside app bundle (`Contents/Resources/`)
- Sign PocketBase binary with sandbox entitlements
- Use build script to copy and sign during build
- Execute from within bundle

**Recommendation**: For MVP/Initial Release, use Option 1. For App Store later, implement Option 2.

## What's Been Implemented

### ✅ 1. Build Script Created
- **File**: `macos/bundle_pocketbase.sh`
- **Purpose**: Copies PocketBase binary to app bundle and signs it
- **Location**: Copies to `Contents/Resources/pocketbase`

### ✅ 2. PocketBase Entitlements Created
- **File**: `macos/Runner/pocketbase.entitlements`
- **Purpose**: Sandbox entitlements for PocketBase binary
- **Required**: For App Store distribution

### ✅ 3. PocketBaseManager Updated
- **Priority Order**:
  1. App bundle (`Contents/Resources/pocketbase`) - **Production**
  2. System PocketBase (`which pocketbase`) - **Development**
  3. Common locations (`/opt/homebrew/bin/pocketbase`, etc.)
  4. Extract from assets (fallback)

### ✅ 4. Sandbox Re-enabled
- **File**: `macos/Runner/Release.entitlements`
- **Status**: Sandbox enabled for App Store compliance

## What You Need to Do

### Add Build Script Phase to Xcode

**Option A: Manual (Recommended)**

1. Open Xcode:
   ```bash
   open macos/Runner.xcodeproj
   ```

2. Select Runner target:
   - Click "Runner" in project navigator
   - Select "Runner" target (not project)

3. Add Build Phase:
   - Go to "Build Phases" tab
   - Click "+" → "New Run Script Phase"
   - Name it "Bundle PocketBase"
   - **Drag it to run AFTER "Bundle Framework"** (before "Embed Pods")

4. Add Script:
   ```bash
   "${PROJECT_DIR}/bundle_pocketbase.sh"
   ```

5. Save and test:
   ```bash
   flutter build macos --release
   ```

**Option B: Use Flutter Build Hook (Alternative)**

You can also run the script manually before building:
```bash
./macos/bundle_pocketbase.sh
flutter build macos --release
```

## Verification

After building, verify PocketBase is bundled:

```bash
# Check if binary exists
ls -la build/macos/Build/Products/Release/clipboard_manager.app/Contents/Resources/pocketbase

# Check if it's signed (if code signing is configured)
codesign -dvvv build/macos/Build/Products/Release/clipboard_manager.app/Contents/Resources/pocketbase
```

## How It Works

1. **During Build:**
   - Build script runs automatically
   - Detects architecture (ARM64/AMD64)
   - Copies correct PocketBase binary
   - Signs it with sandbox entitlements

2. **At Runtime:**
   - App looks in `Contents/Resources/pocketbase` first
   - Falls back to system PocketBase for development
   - Works in sandboxed environment

3. **For Development:**
   - Still uses system PocketBase (if installed)
   - Faster iteration, no build script needed

## Testing

### Development (Sandbox Disabled)
```bash
flutter run -d macos
# Uses system PocketBase
```

### Production Build (Sandbox Enabled)
```bash
flutter build macos --release
# Uses bundled PocketBase from app bundle
```

## Troubleshooting

**"Operation not permitted" error:**
- Make sure build script ran during build
- Check binary exists in `Contents/Resources/`
- Verify binary is signed (if code signing enabled)

**Binary not found:**
- Check `assets/pocketbase/` has the correct binaries
- Verify build script has execute permissions: `chmod +x macos/bundle_pocketbase.sh`

**Code signing issues:**
- Build script will skip signing if `CODE_SIGN_IDENTITY` is not set
- For App Store, you'll need proper code signing configured

## Current Status

- ✅ Works in development (sandbox disabled)
- ✅ Has bundled PocketBase binaries ready
- ✅ Build script created (`macos/bundle_pocketbase.sh`)
- ✅ PocketBase entitlements created
- ✅ PocketBaseManager updated to check bundle first
- ⚠️ Production strategy decision needed (Direct vs App Store)

## Next Steps

1. **Decide distribution method:**
   - Direct download → Disable sandbox in `Release.entitlements`
   - App Store → Add build script phase in Xcode (manual step)

2. **If direct distribution:**
   - Update `Release.entitlements` to disable sandbox
   - Test production build

3. **If App Store:**
   - Add build script phase in Xcode (see "What You Need to Do" above)
   - Test release build
   - Verify PocketBase runs in sandboxed app
   - Submit to App Store (when ready)
