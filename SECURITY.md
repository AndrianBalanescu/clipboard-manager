# Security Policy

## Reporting a vulnerability

Please **do not** open a public GitHub issue for security problems.

Report privately through GitHub's security advisory form:

<https://github.com/AndrianBalanescu/clipboard-manager/security/advisories/new>

Please include the affected version, your operating system, steps to
reproduce, and what you observed. A minimal reproduction helps a lot.

This is a single-maintainer project, so responses are best-effort. You will
get an acknowledgement, and you will be credited in the fix commit unless you
ask not to be.

## What this application stores

Clipboard Manager is local-first and keeps its data on your machine:

- **Clipboard history** — every text, image, and file path you copy is stored
  in a local PocketBase SQLite database under the app's Application Support
  directory. Copies of passwords and tokens end up there too.
- **API keys for AI features** — if you configure a provider, its key is
  stored in the same local database (`app_settings`, field `s1_api_key` and
  related AI fields).
- **A locally generated superuser password** — written to `.pb_admin_pass`
  in the PocketBase data directory with owner-only permissions.
- **Local network listener** — PocketBase binds to `127.0.0.1:8099`. It is
  loopback-only by design; the app never exposes it to the network by default.

Nothing is uploaded to a server we control. Outbound requests go only to
endpoints you configure (AI providers, URL metadata fetches for copied links).

## In scope

- Bypassing the local-only binding of the PocketBase port
- Secret redaction gaps that leak credentials into logs, the clipboard, or
  outbound AI requests
- Unauthorized access to the clipboard database, the admin password file, or
  stored API keys
- Remote code execution through copied content, URL metadata parsing, or the
  cURL/JSON transform features
- Supply-chain issues in the bundled PocketBase binary or the vendored
  packages under `third_party/`

## Out of scope

- The unsigned release builds: macOS warns about unsigned apps and Windows
  SmartScreen will too. That is a known, documented limitation, not a
  vulnerability.
- The app storing the content you chose to copy. It is a clipboard manager.
- Denial of service on your own machine from your own clipboard contents.

## Before you run it

Read the PocketBase section of the README. The database, the hooks, and the
admin password file are plain files on disk under the app's Application
Support directory. Back them up, and treat the machine's user account as the
trust boundary.
