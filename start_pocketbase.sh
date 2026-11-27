#!/bin/bash
# Start PocketBase server for Clipboard Manager

cd "$(dirname "$0")"

# Load environment variables from .env file if it exists
if [ -f .env ]; then
    echo "📄 Loading environment variables from .env file..."
    export $(grep -v '^#' .env | xargs)
fi

if [[ "$1" == "clean" ]]; then
    echo "🧹 Cleaning pb_data directory..."
    rm -rf "./db/pb_data"
fi

echo "Starting PocketBase server..."
echo "Admin UI: http://127.0.0.1:8099/_/"
echo "API: http://127.0.0.1:8099/api/"
echo ""
echo "📦 Migrations will be applied automatically from db/pb_migrations/"
echo ""
echo "👤 Default Superuser Credentials:"
echo "   Email: ${PB_SUPERUSER_EMAIL:-admin@clipboard.local}"
# Generate or reuse a per-install random password
DATA_DIR="./db/pb_data"
PASS_FILE="$DATA_DIR/.pb_admin_pass"
if [ -f "$PASS_FILE" ]; then
  ADMIN_PASS=$(cat "$PASS_FILE")
else
  ADMIN_PASS=$(openssl rand -base64 24)
  echo "$ADMIN_PASS" > "$PASS_FILE"
  chmod 600 "$PASS_FILE"
fi
echo "   Password: (stored in $PASS_FILE)"
echo "   (The superuser is created at startup; see db/pb_migrations/1730500000_create_all_collections.js)"
echo ""
echo "⚠️  IMPORTANT for Web Apps:"
echo "1. Open Admin UI: http://127.0.0.1:8099/_/"
echo "2. Go to Settings → API Settings"
echo "3. Add CORS origins: http://localhost:* and http://127.0.0.1:*"
echo "4. Click Save"
echo ""
echo "Press Ctrl+C to stop the server"
echo ""

cd db
ls -la
# Start PocketBase with migrations directory on the app's port (8099)
pocketbase superuser create "${PB_SUPERUSER_EMAIL:-admin@clipboard.local}" "$ADMIN_PASS"
pocketbase serve --http=127.0.0.1:8099 --migrationsDir=./pb_migrations --dir=./pb_data
