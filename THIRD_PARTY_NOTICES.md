# Third-Party Notices

MiscKit is licensed under GPL-3.0. The following third-party components are
included in, or linked by, this repository.

## Sparkle 2

- Project: https://github.com/sparkle-project/Sparkle
- Use: macOS auto-update framework (Swift Package dependency).
- License: MIT / BSD-style terms; see the upstream repository and the
  `Sparkle.framework` bundled in release builds.

## Argon2 reference implementation

- Project: https://github.com/P-H-C/phc-winner-argon2
- Version: the reference implementation vendored under `Sources/CArgon2`.
- Use: Argon2id key derivation for password-protected OTP backups only.
- Copyright: 2015 Daniel Dinu, Dmitry Khovratovich, Jean-Philippe Aumasson,
  and Samuel Neves.
- License: Creative Commons CC0 1.0 Universal or Apache License 2.0, at your
  option. The full text is reproduced in `Sources/CArgon2/LICENSE`.

## llama.cpp

- Project: https://github.com/ggml-org/llama.cpp
- Version: b13792 (compiled into the arm64 `MiscKitTranslateHelper`).
- Use: local inference runtime for offline translation.
- Copyright: 2023-2026 The ggml authors.
- License: MIT.

No other third-party code is vendored. OTP local snapshots and portable backups
use Apple's CryptoKit for AES-256-GCM; the only non-Apple cryptographic code is
the Argon2 C target described above.
