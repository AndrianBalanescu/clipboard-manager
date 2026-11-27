#!/bin/bash
# Run Flutter app with hot reload (HMR) and PocketBase server

cd "$(dirname "$0")"

echo "🚀 Starting Clipboard Manager Development Environment"
echo ""

# Check if PocketBase is already running
if lsof -Pi :8099 -sTCP:LISTEN -t >/dev/null ; then
    echo "✅ PocketBase is already running on port 8099"
else
    echo "📦 Starting PocketBase server in background..."
    ./start_pocketbase.sh > pocketbase.log 2>&1 &
    POCKETBASE_PID=$!
    echo "PocketBase PID: $POCKETBASE_PID"
    echo "Waiting for PocketBase to start..."
    sleep 3
fi

echo ""
echo "🔥 Starting Flutter with Hot Reload (HMR)..."
echo ""
echo "Hot Reload shortcuts:"
echo "  • Press 'r' in terminal to hot reload"
echo "  • Press 'R' to hot restart"
echo "  • Press 'q' to quit"
echo ""

# Run Flutter with hot reload
flutter run

# Cleanup: Kill PocketBase if we started it
if [ ! -z "$POCKETBASE_PID" ]; then
    echo ""
    echo "Stopping PocketBase server..."
    kill $POCKETBASE_PID 2>/dev/null
fi

