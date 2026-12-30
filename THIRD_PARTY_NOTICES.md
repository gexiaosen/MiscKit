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

## NetTick

- Project: https://github.com/lifedever/NetTick
- Use: traffic accounting engine and local storage design adapted for
  MiscKit's built-in Network Monitor feature. The menu bar rate status item
  and the traffic pipeline are derived from NetTick; UI and integration were
  rewritten for MiscKit.
- Copyright: 2026 lifedever.
- License: MIT (full text below).

```
MIT License

Copyright (c) 2026 lifedever

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

No other third-party code is vendored. OTP local snapshots and portable backups
use Apple's CryptoKit for AES-256-GCM; the only non-Apple cryptographic code is
the Argon2 C target described above.
