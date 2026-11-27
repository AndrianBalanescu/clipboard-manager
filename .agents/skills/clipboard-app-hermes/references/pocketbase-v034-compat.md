# PocketBase v0.34+ Compatibility Notes (clipboardApp)

## Auth Endpoint Change

PB v0.23+ moved from old admin API to superuser API:

| Version | Auth endpoint | Collection ref |
|---------|--------------|----------------|
| < v0.23 | `POST /api/admins/auth-with-password` | `_superusers` collection |
| ≥ v0.23 | `POST /api/superusers/auth-with-password` | `_superusers` collection (same name, different API path) |

**Impact:** The Flutter app's `pocketbase_manager.dart` and `pocketbase_service.dart` reference `admin@clipboard.local` — these creds must be created as a superuser in the new API. The old migration code that references `_superusers` by table name still works in v0.34, but the API routing changed.

## Sort Field Compatibility

Migration `1734000000_create_ai_models_collection.js` uses:
```js
"sort": "created"
```
This fails on PB v0.34 with `invalid sort field "created"`. The internal field name in newer PB versions requires matching the schema field name exactly. Workaround: remove the `sort` parameter from the migration query or use the correct internal field name.

**Symptom:** Migration runs but prints error to console. Server doesn't crash, but `ai_models` collection may not be seeded with default models, causing AI to fail silently.

## How to Check PB Version

```bash
/opt/homebrew/bin/pocketbase version
# or
# Start PB and check /api/health response
curl -s http://127.0.0.1:8090/api/health
```

## Byte Array Glitch

`getAppSetting()` in `utils.js` handles a PB quirk where stored JSON values return as byte arrays instead of parsed objects. The fallback code (`String.fromCharCode.apply(null, byteArray)`) works but is fragile — if PB changes internal storage format, this breaks silently.

## Key Verification Steps

When debugging PocketBase issues:

1. Check PB version: `pocketbase version`
2. Check superuser login works: `POST /api/superusers/auth-with-password`
3. Check collections exist: `sqlite3 pb_data/data.db ".tables"` (only if DB is not in use)
4. Check collection schema: `sqlite3 pb_data/data.db "SELECT name, schema FROM _collections WHERE name='clipboard';"`
5. Check records exist: direct SQL on the actual table name from `_collections.tableName`
