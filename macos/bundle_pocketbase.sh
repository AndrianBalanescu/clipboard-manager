#!/bin/bash
# Bundle PocketBase binary into app bundle and sign it
# This script runs during Xcode build

set -e

# Get the app bundle path from Xcode build settings
APP_BUNDLE="${BUILT_PRODUCTS_DIR}/${PRODUCT_NAME}.app"
RESOURCES_DIR="${APP_BUNDLE}/Contents/Resources"

# Source directory for PocketBase binaries
SOURCE_DIR="${PROJECT_DIR}/../assets/pocketbase"

# Bundle the canonical migrations and hooks alongside the binary. A sandboxed
# (Release) process may read its own bundle but not the checkout it was built
# from, so the app copies these from the bundle at startup instead of reaching
# into the source tree.
DB_SOURCE_DIR="${PROJECT_DIR}/../db"
DB_DEST_DIR="${RESOURCES_DIR}/db"
if [ -d "${DB_SOURCE_DIR}" ]; then
    echo "📦 Bundling migrations and hooks into the app"
    mkdir -p "${DB_DEST_DIR}"
    for sub in pb_migrations pb_hooks; do
        if [ -d "${DB_SOURCE_DIR}/${sub}" ]; then
            cp -R "${DB_SOURCE_DIR}/${sub}" "${DB_DEST_DIR}/"
        fi
    done
else
    echo "⚠️ No db/ directory at ${DB_SOURCE_DIR}; skipping migration bundling"
fi

# Detect architecture
ARCH=$(uname -m)
if [[ "$ARCH" == "arm64" ]]; then
    BINARY_NAME="pocketbase_darwin_arm64"
elif [[ "$ARCH" == "x86_64" ]]; then
    BINARY_NAME="pocketbase_darwin_amd64"
else
    echo "⚠️ Unknown architecture: $ARCH, defaulting to arm64"
    BINARY_NAME="pocketbase_darwin_arm64"
fi

SOURCE_BINARY="${SOURCE_DIR}/${BINARY_NAME}"
DEST_BINARY="${RESOURCES_DIR}/pocketbase"

# Create Resources directory if it doesn't exist
mkdir -p "${RESOURCES_DIR}"

# Copy PocketBase binary
if [ -f "${SOURCE_BINARY}" ]; then
    echo "📦 Copying PocketBase binary: ${BINARY_NAME}"
    cp "${SOURCE_BINARY}" "${DEST_BINARY}"
    chmod +x "${DEST_BINARY}"
    
    # Sign the binary with entitlements (if code signing is enabled)
    if [ -n "${CODE_SIGN_IDENTITY}" ] && [ "${CODE_SIGN_IDENTITY}" != "-" ]; then
        ENTITLEMENTS_FILE="${PROJECT_DIR}/Runner/pocketbase.entitlements"
        
        if [ -f "${ENTITLEMENTS_FILE}" ]; then
            echo "🔐 Signing PocketBase binary..."
            codesign --force --sign "${CODE_SIGN_IDENTITY}" \
                --entitlements "${ENTITLEMENTS_FILE}" \
                --options runtime \
                "${DEST_BINARY}" || echo "⚠️ Code signing failed, continuing anyway..."
        else
            echo "⚠️ Entitlements file not found: ${ENTITLEMENTS_FILE}"
            echo "   Signing without entitlements..."
            codesign --force --sign "${CODE_SIGN_IDENTITY}" \
                --options runtime \
                "${DEST_BINARY}" || echo "⚠️ Code signing failed, continuing anyway..."
        fi
    else
        echo "ℹ️ Code signing not configured, skipping signature"
    fi
    
    echo "✅ PocketBase bundled successfully"
else
    # assets/pocketbase/ is gitignored, so a fresh clone has no binary to copy.
    # Failing the build here would make the project unbuildable without those
    # assets; the Dart side already falls back to a system PocketBase
    # (brew install pocketbase). Warn loudly and continue.
    echo "⚠️ PocketBase binary not found: ${SOURCE_BINARY}"
    echo "   Skipping bundling; the app will use a system PocketBase if present."
    echo "   To bundle it, place the binary in assets/pocketbase/."
    exit 0
fi
