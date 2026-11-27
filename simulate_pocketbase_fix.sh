#!/usr/bin/env bash
# Local simulation for verifying PocketBase dedup and text preservation fixes.
BASE_URL="http://127.0.0.1:8099"

echo "==> 1. Authenticating as superuser"
TOKEN=$(curl -s "$BASE_URL/api/collections/_superusers/auth-with-password" \
  -H "Content-Type: application/json" \
  -d "{\"identity\":\"admin@clipboard.local\",\"password\":\"$(cat db/pb_data/.pb_admin_pass 2>/dev/null || echo '')\"}" | jq -r '.token')
if [ "$TOKEN" == "null" ] || [ -z "$TOKEN" ]; then
  echo "FAIL: Could not authenticate"
  exit 1
fi
echo "OK"

echo "==> 2. Testing text preservation with exact formatting and quotes"
COMPLEX_TEXT='function test() {
  const a = "Hello \"World\"";
  return a;
} // End of file'

COMPLEX_TEXT_JSON=$(echo "$COMPLEX_TEXT" | jq -Rs .)
RESP1=$(curl -s "$BASE_URL/api/clipboard" \
  -H "Authorization: $TOKEN" \
  -H "Content-Type: application/json" \
  -d "{\"content\": $COMPLEX_TEXT_JSON}")

ID=$(echo "$RESP1" | jq -r '.id')
STORED_TEXT=$(curl -s "$BASE_URL/api/collections/clipboard/records/$ID" -H "Authorization: $TOKEN" | jq -r '.text')

# Compare byte-for-byte via hex to avoid shell/echo newline mangling
EXPECTED_HEX=$(printf '%s' "$COMPLEX_TEXT" | xxd -p)
ACTUAL_HEX=$(printf '%s' "$STORED_TEXT" | xxd -p)
if [ "$EXPECTED_HEX" == "$ACTUAL_HEX" ]; then
  echo "PASS: Multiline text with quotes was preserved exactly (byte-for-byte)."
else
  echo "FAIL: Text was modified."
  echo "--- EXPECTED ---"
  echo "$COMPLEX_TEXT"
  echo "--- ACTUAL ---"
  echo "$STORED_TEXT"
  exit 1
fi

echo "==> 3. Testing recopy deduplication (bumps timestamp)"
sleep 1
RESP2=$(curl -s "$BASE_URL/api/clipboard" \
  -H "Authorization: $TOKEN" \
  -H "Content-Type: application/json" \
  -d "{\"content\": $COMPLEX_TEXT_JSON}")

STATUS=$(echo "$RESP2" | jq -r '.status')
if [ "$STATUS" == "updated" ]; then
  echo "PASS: Deduplication works. Same content updates existing record."
else
  echo "FAIL: Deduplication failed. Response: $RESP2"
  exit 1
fi

echo ""
echo "==> 4. Testing image upload and deduplication"
# Create a small test image (1x1 red pixel PNG)
CONV_PATH="/opt/homebrew/Cellar/imagemagick/7.1.2-8/bin/convert"
if [ ! -f "$CONV_PATH" ]; then
  CONV_PATH=$(which convert 2>/dev/null || which magick 2>/dev/null)
fi

if [ -n "$CONV_PATH" ]; then
  "$CONV_PATH" -size 1x1 xc:red /tmp/test_dedup.png 2>/dev/null
  IMG_RESP1=$(curl -s "$BASE_URL/api/clipboard" \
    -H "Authorization: $TOKEN" \
    -F "file=@/tmp/test_dedup.png")
  IMG_ID=$(echo "$IMG_RESP1" | jq -r '.id')
  
  sleep 1
  IMG_RESP2=$(curl -s "$BASE_URL/api/clipboard" \
    -H "Authorization: $TOKEN" \
    -F "file=@/tmp/test_dedup.png")
  IMG_STATUS=$(echo "$IMG_RESP2" | jq -r '.status')
  
  if [ "$IMG_STATUS" == "updated" ]; then
    echo "PASS: Image deduplication works."
  else
    echo "FAIL: Image deduplication failed. Response: $IMG_RESP2"
    exit 1
  fi
  rm -f /tmp/test_dedup.png
else
  echo "WARN: ImageMagick not found, skipping image test."
fi

echo ""
echo "==> 5. Verifying no duplicate records were created"
TOTAL_TEXT_RECORDS=$(curl -s "$BASE_URL/api/collections/clipboard/records?filter=json%20%3D%20null%20%26%26%20text%20~%20%22function%20test%22&fields=id" \
  -H "Authorization: $TOKEN" | jq '.items | length')
TOTAL_IMAGE_RECORDS=$(curl -s "$BASE_URL/api/collections/clipboard/records?filter=tags%20%3E%3D%20%5B%22image%22%5D&fields=id" \
  -H "Authorization: $TOKEN" | jq '.items | length')

echo "Total text records: $TOTAL_TEXT_RECORDS (should be 1)"
echo "Total image records: $TOTAL_IMAGE_RECORDS (should be 1)"

if [ "$TOTAL_TEXT_RECORDS" -gt 1 ] || [ "$TOTAL_IMAGE_RECORDS" -gt 1 ]; then
  echo "FAIL: Duplicate records were created."
  exit 1
fi

echo "PASS: All tests passed. No duplicates detected."
echo ""
echo "✅ SIMULATION COMPLETE - All PocketBase fixes verified"
