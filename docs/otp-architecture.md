# OTP Architecture

MiscKit's OTP tool is a launcher feature, not a standalone vault. The design goal is: **one hotkey produces a code with no unlock friction**, while secrets still live in the macOS Keychain and can be backed up without a second account system.

## Module map

```
MiscKitCore/OTP/
  OtpAuthURI.swift        models, otpauth:// parsing, manual entry
  OTPCodec.swift          Base32, HOTP/TOTP, Steam Guard
  OTPCanonical.swift      field normalization, dedup key, issuer-prefix stripping
  OTPStore.swift          single source of truth: metadata + Keychain lifecycle
  OTPKeychain.swift       SecItem wrapper, local-only preference
  SecretBytes.swift       zeroing secret buffer
  OTPLifecycle.swift      key reminders, 30-day trash rules
  OTPMigration.swift      Google Authenticator migration links
  Backup/                 envelope, Argon2id/AES-GCM, file store, manager, biometrics
  Import/                 external plaintext backup readers
MiscKit/UI/OTP/OTPPane.swift
MiscKit/App/OTPQRReader.swift
MiscKit/App/OTPScreenQRPicker.swift
```

`OTPStore` is `@MainActor` and owns all writes. Views never touch the Keychain directly. Metadata is a JSON array in `UserDefaults` (`otp.accounts.v1`), secrets are Keychain items keyed by an opaque `keychainAccount` string.

## Invariants

1. **Keychain first, metadata second.** `addDetailed` writes the secret before appending the account. A metadata write failure can leave an orphan key, but never a listed account whose key is missing.
2. **Dedup before write.** A duplicate is detected by issuer + account + normalized secret + algorithm + digits + period, case-insensitively for labels. A duplicate does not create a second Keychain item.
3. **Trash is a marker, not deletion.** `trash` sets `deletedAt` and removes the account from the active list; the secret stays. `purgeExpired` and `emptyTrash` remove secrets only after confirming the Keychain delete. `purgeOrphanSecrets` includes the trash in its keeping set.
4. **Missing key is not silently repaired.** If a listed account has no secret, the UI offers "remove the broken metadata" after an explicit confirmation. It does not invent a key.
5. **No secret in logs or errors.** `OTPEntry` has a redacted `debugDescription`; `OTPFailure` carries a label and a reason, never the secret or full URI. `SecretBytes` zeroes on release.
6. **Import is additive and idempotent.** `importEntries` reports added/duplicates/failures and never partially overwrites an existing account. A backup restore is the only path that can replace; it previews and requires per-conflict choices.

## Lifecycle

- New accounts store `addedAt`. `OTPKeyReminder.due` compares that to 30/60/180/360 days, default 180. Due accounts appear in a virtual "Key rotation due" group; they are not persisted and do not enter exports.
- Trash retains for 30 days. The list excludes trashed accounts from search, copy, export, dedup, and shortcut numbering. Restoration requires the secret to still exist.
- HOTP advances its counter after a successful copy and persists it, so the same code is not reused after relaunch.
- Drift offset is a user calibration in seconds, persisted and included in backups.

## Backup

Two layers, deliberately separate:

### Local automatic snapshot

- Trigger: `OTPStore.onBackupNeeded` fires after account/drift changes; `OTPBackupManager` debounces 2 seconds.
- Key: random 32 bytes in the Keychain (`prefersLocalOnly` to avoid iCloud sync), never derived from a password.
- Encryption: AES-256-GCM.
- File: `~/Library/Application Support/MiscKit/OTP/Backups/otp-snapshot.mkbak`, `0600`, directory `0700`. Settings exposes **Restore Last Snapshot…**; it still previews and requires LocalAuthentication.
- Write: same-directory temp file, `fsync`, atomic rename; `otp-snapshot.last-good.mkbak` is the previous authenticated snapshot.
- An unreadable old snapshot is preserved as `otp-snapshot.conflict-yyyyMMdd-HHmmss-SSS.mkbak` before a new one is written. It is never silently overwritten.

### Portable export

- User password → Argon2id (`t=3`, `m=64 MiB`, `p=1`, 32-byte salt) → AES-256-GCM.
- Reading caps KDF parameters before derivation: `t≤10`, `m≤256 MiB`, `p≤4`; file cap 16 MiB.
- Export, restore, and **Show Setup Key…** require LocalAuthentication (`.deviceOwnerAuthentication`), not on daily code copy. The setup-key sheet derives a fresh QR/`otpauth://` URI from the Keychain secret and releases it when closed.
- The file is named `MiscKit-OTP-<date>.mkbak`; it is written to a user-picked path and never uploaded.

### Restore

`OTPStore.previewRestore` classifies incoming accounts as new, duplicate, or conflict. Same label with a different secret is a key-rotation conflict; the user chooses keep-local or use-backup per item. `applyRestore` allocates fresh Keychain account names for every pending secret, writes all of them, then replaces metadata once. Failure rolls back the new keys and leaves old data in place. Unreadable/unsupported backups are rejected before any write.

## External import

`OTPImportService` chooses a format from the file structure:

- Aegis plaintext JSON
- 2FAS plaintext backup, or encrypted `servicesEncrypted` (PBKDF2-HMAC-SHA256 10,000 + AES-256-GCM)
- Bitwarden JSON (unencrypted)
- Authenticator JSON (plaintext, UUID-keyed root) or v3 encrypted (`Key` + `EncOTPStorage`, Argon2id verification + CryptoJS `Salted__`)
- CSV with an OTP column (Apple Passwords, Bitwarden CSV, others)
- Plain `otpauth://` / `otpauth-migration://` / `steam://` text

Encrypted 2FAS and Authenticator v3 files prompt for their export password and decrypt in memory. Encrypted Aegis and Bitwarden files are detected and rejected with an explicit message. Encrypted Ente/Proton formats are not recognized yet. Argon2id/AES-GCM from the backup layer is reused only where the format matches; no format is guessed. Authenticator v3 verifies the PHC hash before decrypting each `EncOTPStorage` entry and caps the PHC cost parameters and key IDs before running Argon2id.

Every format feeds one collector:

- TOTP/HOTP: 6 or 8 digits, SHA-1/256/512, positive period.
- Steam Guard and Battle.net: fixed parameters, whatever the file says.
- Unsupported entries increment `skipped`; they do not fail the file.
- File cap 16 MiB; UTF-8 only; CSV reads only OTP/name/username/URL columns and ignores password fields.
- `OTPStore.importEntries` then applies the same dedup and Keychain-first rules as manual entry.

## UI

`OTPPane` uses a `TimelineView` for the remaining-period ring and reads codes only through `OTPStore.code(for:)`. Copy uses `ClipboardGuard.copySecret(_:validFor:)` with `min(60s, remaining)`. The import sheet has one primary link/QR input area, a file button, and a QR menu (image, clipboard image, screen selection); manual entry expands inline below the primary input with a short opacity/height animation. The row context menu can reveal a setup key/QR only after LocalAuthentication; the sheet recomputes the URI from the Keychain secret and drops it on close. The screen picker captures once in memory, overlays detected QR boxes on each display, and returns only the chosen payload.

Optional site icons are off by default. When enabled, `OTPIconStore` resolves a domain from the account's explicit `iconDomain`, the issuer URL, the account email, or a small built-in service map, then fetches the service's own favicon directly from that domain: first the page `<link rel="icon">`, then `/apple-touch-icon.png`, then `/favicon.ico`. No third-party icon service is used. Successful images are cached as PNG under `~/Library/Application Support/MiscKit/OTP/Icons/` (`0600` file, `0700` directory, SHA-256(domain) filename); failures fall back to the local FNV-1a letter badge. Turning the setting off clears both memory and disk caches.

## Testing

- RFC 4226/6238 vectors and Steam/Battle fixed-parameter tests.
- P0 lifecycle tests: trash boundary, restore, dedup, canonicalization, clipboard markers and timing.
- P1 backup tests: Argon2 vectors, wrong password, tampering, KDF caps, atomic write, last-good, conflict copy, restore rollback.
- P2 import tests: each plaintext format, encrypted detection, 2FAS encrypted round-trip, Authenticator v3 Safay golden, CSV quoting, unsupported counting, no-secret failures.
- Design gates: `ContrastAuditTests`, `TypeGateTests`.
- Packaging gates: `make scan`, `swift test`, `make app`.
