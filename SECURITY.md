# Security & Privacy

MiscKit is a local macOS launcher, not a hosted service. This document states what data exists, where it lives, which network requests are possible, which permissions are used, and what the security model does **not** protect against.

The OTP subsystem has a separate architecture note: [docs/otp-architecture.md](docs/otp-architecture.md).

## Scope

**In scope**

- OTP secrets, account metadata, notes, local snapshots, and password-protected exports.
- Clipboard handling of one-time codes.
- Hosts file editing and its backups.
- Memos, text snippets, quicklinks, scratchpad sheets, and their user-selected plaintext backups.
- The update channel and build/release gates.
- Permissions requested by the app.

**Out of scope**

- Malware already running as the logged-in user, a keylogger, or a compromised macOS.
- An attacker with physical access to an unlocked session.
- iCloud Keychain's own security and availability.
- Cloud storage chosen by the user for a portable export; MiscKit never uploads backups itself.

## Data at rest

| Data | Location | Protection |
|---|---|---|
| OTP secrets | macOS Keychain (`SecItem*`) | Keychain ACL; no secret in UserDefaults or logs |
| GitHub personal access token | macOS Keychain, independent service `app.misckit.github-stars` (`.dev` / `.cli` variants for non-release bundles) | Keychain ACL; never written to cache, backups, logs or error messages |
| OTP account metadata (issuer, account name, note, order, drift, trash timestamp) | `~/Library/Application Support/MiscKit/Features/otp/accounts.json` | **Plaintext JSON**. It does not contain secrets, but it does reveal service/account names. |
| OTP local snapshots | `~/Library/Application Support/MiscKit/Features/otp/Backups/otp-snapshot.mkbak` | AES-256-GCM under a random 32-byte key in Keychain; `0600` file, `0700` directory; `last-good` copy |
| OTP portable exports | User-selected path | Argon2id (`t=3`, `m=64 MiB`, `p=1`) + AES-256-GCM; user password required |
| Hosts backups | `~/Library/Application Support/MiscKit/Features/hosts/` | Local files created before privileged writes |
| File index, app snapshot, settings-pane cache, Hosts state | `~/Library/Application Support/MiscKit/Features/<feature-id>/` | Local app data; not part of OTP backups |
| Memos, text snippets, quicklinks | `~/Library/Application Support/MiscKit/Features/memo/`, `Features/snippet/`, `Features/quicklink/` | **Plaintext JSON**; failed writes do not commit in-memory changes |
| GitHub stars cache (`cache.json`), user data (`user.json`: tags, aliases, notes, release subscriptions and read states) and release cache (`releases.json`: release history/latest anchors) | `~/Library/Application Support/MiscKit/Features/githubStars/` | **Plaintext JSON**; repository cache, user data and release cache are separate files; token is never included |
| Global preferences, panel settings and hotkeys | `UserDefaults` | Local app data |
| Feature settings (e.g. calculator, reminders, OTP, Network Monitor, GitHub Stars) | `~/Library/Application Support/MiscKit/Features/<feature-id>/settings.json` | Local JSON preferences; no secrets |
| Network Monitor traffic database | `~/Library/Application Support/MiscKit/Features/networkMonitor/traffic.sqlite` | **Plaintext SQLite**; per-app / per-process outgoing and incoming byte totals, minute detail kept for 3 days, daily and per-boot totals kept long-term; never uploaded or included in backups |
| Offline translation model | `~/Library/Application Support/MiscKit/Models/` | Local GGUF model file (Hy-MT3 1.8B, about 1.3 GB), SHA-256 verified after download |
| Ordinary user-content exports | User-selected path | **Plaintext**, versioned JSON (format v2, v1 readable), 64 MiB limit; contains memos, snippets, quicklinks, scratchpad, and GitHub user data (tags, aliases, notes, release subscriptions/read states) only (no token or repository/release cache) |

OTP backups contain account metadata, all secrets, notes, drift offset, and the trash. They do **not** contain hotkeys, Hosts, file indexes, or UI settings.

### Ordinary user-content backups

- **Settings → Data & Permissions → Data Backup** exports memos, text snippets, quicklinks, scratchpad sheets and GitHub user data (tags, aliases, notes, release subscriptions and read states) to a user-selected plaintext JSON file. OTP secrets/metadata, Hosts, UI settings, permissions, indexes, the GitHub token and the GitHub repository/release caches are excluded.
- The format has an explicit identifier and version (currently 2; version 1 backups remain readable and restorable). Unknown versions, malformed content, duplicate IDs/keywords, unsafe quicklink schemes and files over 64 MiB are rejected. Validation of the complete payload happens before any store is modified.
- Restore is additive and idempotent: the user sees the number of additions first; duplicate IDs or keywords keep local content, and GitHub user data merges additively without overwriting local values (invalid tag appearance, duplicate subscriptions/read states or unknown tag references are rejected). If a later write fails, retrying is safe because already imported items are skipped. A failed restore is reported as incomplete rather than as success.
- These files are intentionally portable and **not encrypted**. Do not store secrets in memos, snippets, quicklinks or scratchpad if the export may leave the Mac.

### Keys and passwords

- OTP secrets are written to the Keychain first; metadata is written only after the secret succeeds. A failed metadata write can leave an unreferenced Keychain item, but never a listed account with no secret.
- Deleting an account only sets `deletedAt`; the secret remains in Keychain for 30 days so it can be restored. Expiry, "delete now", or "empty trash" removes the secret.
- The local snapshot key is generated randomly and stored in the Keychain, not derived from a user password. It cannot move to another Mac.
- A portable export is protected by a user password. Argon2id parameters read from a file are bounded (`t≤10`, `m≤256 MiB`, `p≤4`) before any work is done. A wrong password is reported as an authentication failure; a correctly decrypted but malformed payload is reported as corruption.
- Writes use a same-directory temporary file, `fsync`, and atomic rename. An unreadable existing snapshot is copied to a conflict file before a new snapshot replaces it.
- Restore is two-phase: allocate new Keychain accounts and write all secrets first; only after every write succeeds replace metadata. On failure, newly written keys are removed and old data is left untouched.
- The GitHub token is validated against `GET https://api.github.com/user` before being saved, then stored in its own Keychain service (cloud sync disabled). It is sent only to `api.github.com` over HTTPS; redirects that leave that host are rejected. Disconnecting deletes the token but keeps the local cache and user metadata; clearing the cache keeps the token and user metadata.

## Network

Network Monitor makes **no network requests**. It reads local network interface byte counters (IFMIB) and, on a best-effort basis, per-connection counters through macOS's private `NetworkStatistics` framework loaded at runtime; if that interface is unavailable on a system, MiscKit degrades to showing total rates only. New-app-online alerts are local `UNUserNotificationCenter` notifications. Nothing observed by Network Monitor leaves the Mac.

The only background network request is Sparkle's update check: once a day against the GitHub Releases `appcast.xml`, with EdDSA signature verification. GitHub Stars contacts `https://api.github.com` over HTTPS only for token validation, sync (on connect, on workspace open/interval per preferences, or manual sync), release update checks, and loading README/release lists; there is no timer or background refresh when the workspace is closed. A complete sync replaces the local cache atomically; a failed or cancelled sync keeps the previous cache. Local translation downloads the Hy-MT3 model only when the user chooses Download Model in Translation settings: HTTPS from ModelScope (Hugging Face as fallback), with SHA-256 verification before the file is moved into place; translations run in a bundled llama.cpp child process over stdin/stdout JSON and no text is sent to third parties. The helper exits after 5 minutes idle, when the feature is turned off, when the model is deleted, or on app termination. Optional System Translation uses Apple's Translation framework, where macOS downloads language packs on first use. No third-party translation websites are loaded. The current UI makes no AI analysis requests. There is no analytics, telemetry, crash upload, or account service.

- The GitHub token is stored only in the Keychain and is never written to `cache.json`, `user.json`, `releases.json`, ordinary user-content backups, logs or user-facing error messages.
- OTP backups never upload themselves.
- Portable OTP and ordinary user-content exports are written only to a path the user picks; neither is uploaded by MiscKit.
- The OTP screen QR picker captures locally and recognizes in memory; it does not upload anything.
- Local letter badges are computed from the service name; no favicon fetch is implemented.
- Hosts editing and file search are local.

## Permissions

| Permission | When | Notes |
|---|---|---|
| Input Monitoring | Optional: double-tap modifier to summon | Uses `NSEvent` global monitoring, not Accessibility |
| Screen Recording | Only when the user clicks **Choose QR on Screen…** | One capture, held in memory; no file is written. TCC may require an app restart after granting. |
| Files & Folders | When file search/index first reads Desktop, Documents, or Downloads | macOS prompts on first access; MiscKit does not claim to know the TCC state |
| Keychain | OTP secret reads/writes; GitHub token save/read/delete | Standard macOS Keychain access |
| LocalAuthentication | Before portable export, restore, or showing a setup key | `.deviceOwnerAuthentication`: Touch ID or device password. Daily code copying deliberately does **not** prompt. |
| Administrator authorization | Applying `/etc/hosts` | Uses `osascript`; credentials are never stored or cached |
| Notifications | Optional: Network Monitor notifies when a new app first goes online (toggle on by default; macOS asks once) | Local notifications only; the feature can also be turned off in Network Monitor settings |

The app does **not** request Camera or Accessibility permission. Camera scanning, a menu-bar mini panel, Raycast/Alfred bridges, and a master-password vault are intentionally not implemented.

## Feature and capability gates

Settings feature switches remove disabled tools from matching and entry rows. Disabling Apps or Files also stops its watcher, scans and pending index work; re-enabling resumes the same local index. `CapabilityGrant` is an in-process **participation gate** for built-in tools, not a macOS sandbox or a permission boundary. Keychain, Hosts, Screen Recording and filesystem APIs must still perform their own authorization and validation.

## Clipboard

When copying an OTP code, MiscKit writes both `org.nspasteboard.ConcealedType` and `org.nspasteboard.TransientType`, so clipboard managers that honor these markers can skip it. The code is cleared at `min(60 seconds, remaining time in the current period)`, with a minimum of one second, and only if the pasteboard still contains the content MiscKit wrote. A user's newer clipboard content is never erased.

## OTP input and import

- `otpauth://` links, Google Authenticator migration links, QR images, and plaintext exports from Aegis, 2FAS, Bitwarden, Authenticator, and password-manager CSV files are supported.
- Plaintext and encrypted 2FAS backups are supported; Authenticator v3 encrypted backups are supported with its Argon2id verification and CryptoJS-compatible decryption. The password is used only in memory, never written to disk or logs. Encrypted Aegis and Bitwarden exports are identified and rejected with an explicit message; encrypted Ente/Proton formats are not recognized yet. No format is guessed or brute-forced.
- Import files are capped at 16 MiB. Format is chosen from structure, not only the extension. Unsupported entries are skipped and counted without failing the whole file.
- CSV reads only the OTP, name, username, and website columns; password and other columns are not read. Parsed fields are dropped after the row is consumed. Failure messages never contain the secret or the full `otpauth://` URI.
- Imported secrets are held in `SecretBytes`, which zeroes its buffer when released, and are written through the same Keychain-first path as manual entries.
- On macOS 15.4 and later, the system may gate programmatic clipboard reads under **System Settings → Privacy & Security → Paste from Other Apps**. MiscKit reads clipboard text only when the optional prefill setting is on and the panel is summoned shortly after a copy, when the user presses **Paste Image**, or when a snippet containing `{clipboard}` is actually copied. Searching and previewing snippets never read the clipboard; they show a deferred-insertion label instead. Explicit Command-V inside a text field is handled by AppKit and does not prompt. If access is set to Deny, the import sheet points back to that setting instead of silently reporting an empty clipboard.

## Screen QR

**Choose QR on Screen…** uses ScreenCaptureKit to capture each display once. The image stays in memory, Vision detects QR codes, and a borderless overlay lets the user click one code or press Esc. The overlay and captured images are released when the selection ends. No screenshot is written to disk, no camera is opened, and no frame is retained after import.

## Update chain and release

- CI builds separate `arm64` and `x86_64` DMGs. Local development builds use a separate bundle id and data directory.
- With the Apple signing-certificate secrets configured, CI requires both packages to use that stable identity. Without them, CI explicitly falls back to ad-hoc signing and warns that folder permissions and Keychain grants may be requested again after reinstall/update. Neither path is Apple-notarized, so first launch may require a one-time Gatekeeper override.
- Sparkle updates are EdDSA-signed; the appcast and archive are produced by CI. The app does not install an update without signature verification.
- CI runs the secret scan (`Scripts/scan-secrets.sh`) and the test suite; local release gates expect `make scan` and the full `swift test` before packaging. See the [release acceptance checklist](docs/release-acceptance.md) for signing, runtime, accessibility and performance gates.

## Known limits

- **Account metadata is plaintext** in `Features/otp/accounts.json`. This is a known hardening gap, not a secret leak: OTP secrets remain in Keychain.
- **Ad-hoc signing and iCloud Keychain**: iCloud Keychain synchronization may be unavailable for ad-hoc builds. This is one reason encrypted backups exist.
- **No master-password vault or auto-lock**: MiscKit is a launcher; adding a vault unlock would break the one-hotkey experience. OTP secrets are protected by the Keychain, not by an app-level vault.
- **Screen Recording TCC state**: macOS has no public API to distinguish "never asked" from "denied". The Settings row may show "not determined" until the user requests it.
- **Backups do not protect against malware running as the user**. They protect against accidental deletion, bad imports, disk corruption, and moving to another Mac via a portable export.
- **Ordinary user-content exports are plaintext**. Their confidentiality depends on the destination chosen by the user; they are not a substitute for the encrypted OTP backup.
- **No cloud sync, WebDAV, Dropbox, OneDrive, Google Drive, or multi-device merge engine**.

## Reporting

Report vulnerabilities privately through GitHub Security Advisories or the maintainer contact, not in a public issue with exploit details. Please include the affected version, steps to reproduce, and impact.
