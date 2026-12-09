# Venus Mac

An unofficial macOS configuration app for the **UtechSmart Venus Pro** MMO mouse
(wireless receiver `25a7:fa07`, USB cable `25a7:fa08`). UtechSmart's own driver
is Windows-only.

It stores settings on the mouse itself, so they keep working on any computer
without this app running:

- **Buttons:** all 12 side keys plus left, right, middle and fire. Each can be
  a mouse button, a keyboard shortcut (with ⌃⌥⇧⌘), a media key, DPI
  cycle/up/down, rapid fire or double/triple click, a hardware macro, polling
  rate cycle, lighting toggle, or disabled.
- **DPI:** 1–5 stages, using the sensor's own lookup table (PMW3335: 100–16000).
- **Polling rate:** 125/250/500/1000 Hz.
- **Lighting:** off, steady, breathing or neon, with color, brightness and speed.
- **Macros:** 16 hardware slots of up to 69 events each. You can record
  keystrokes, type text, add mouse clicks and edit delays.
- **Battery** level, and **factory reset**.

The two DPI buttons behind the scroll wheel are fixed in firmware and can't
be remapped.

## Install

Download the latest `Venus-Mac-<version>.dmg` from
[Releases](https://github.com/jimmybaker/venus-mac/releases), open it and drag
**Venus Mac** into Applications. It's signed and notarized by Apple, and runs
on Apple silicon and Intel Macs with macOS 14 (Sonoma) or later.

On first launch, click **Allow Access…** and turn on Venus Mac under System
Settings → Privacy & Security → Input Monitoring (see [Permission](#permission)).

## Build

You only need the Xcode Command Line Tools (`xcode-select --install`).

```bash
./scripts/build-app.sh
```

This produces `build/Venus Mac.app` and a `build/venusctl` command-line tool.
Run the protocol tests with:

```bash
swift test
```

## Making a release

`scripts/release.sh` builds a universal app, signs it with your Developer ID,
has Apple notarize it, packs it in a DMG and publishes a GitHub Release.

One-time setup:

1. **Developer ID certificate.** In your Apple Developer account, under
   Certificates, IDs & Profiles, create a **Developer ID Application**
   certificate (only the team's Account Holder can) and install it in your
   login keychain. `security find-identity -v -p codesigning` should list it.
2. **Notary credentials.** Make an app-specific password at
   [account.apple.com](https://account.apple.com) → Sign-In and Security, then:

   ```bash
   xcrun notarytool store-credentials venus-mac-notary --apple-id <your Apple ID> --team-id <your Team ID>
   ```

3. **GitHub CLI** signed in: `gh auth login`.

Then, from a clean, pushed `main`:

```bash
./scripts/release.sh 1.0.0
```

Use `--no-publish` to build and notarize without creating the GitHub Release,
or `--dry-run` to test the build and DMG without any certificates.

## Permission

The mouse's settings channel shares a USB interface with its keyboard keys.
Because of that, macOS requires **Input Monitoring** permission before any app
can talk to it. The first time you launch the app, click **Allow Access…**, then
turn on Venus Mac in System Settings → Privacy & Security → Input Monitoring.

macOS ties the permission to the app's code signature. To keep the signature
stable, create a local self-signed certificate once:

```bash
./scripts/make-signing-cert.sh
```

After that, `build-app.sh` signs with it automatically, and the permission
survives rebuilds. Without the certificate, the build is signed ad-hoc and you
have to re-enable Input Monitoring after every rebuild.

## venusctl

```text
venusctl list | status | read | macro <1-16>
venusctl polling <125|250|500|1000>
venusctl dpi <stage1> [... stage5]
venusctl light off | light <steady|breathing|neon> [RRGGBB] [brightness 1-255] [speed 1-5]
```

When you run it from a terminal, macOS checks the terminal app's Input
Monitoring permission, not Venus Mac's.

## Layout

| Path | Purpose |
|---|---|
| `Sources/VenusKit/Protocol.swift` | 17-byte report framing, checksums, EEPROM map |
| `Sources/VenusKit/Config.swift` | Buttons, DPI, polling and lighting: encode and decode |
| `Sources/VenusKit/Macro.swift` | Macro slot format, text-to-keystroke builder |
| `Sources/VenusKit/HIDConnection.swift` | IOKit HID discovery and report I/O |
| `Sources/VenusKit/VenusDevice.swift` | Handshake, reads and acknowledged writes |
| `Sources/VenusMac/` | SwiftUI app |
| `Tests/VenusKitTests/` | Byte-level tests against packets captured from the Windows driver |

## Credits

The protocol comes from the reverse-engineering work in
[Es00bac/UtechSmart-Venus-Pro-Linux-MMO-Mouse-Utility](https://github.com/Es00bac/UtechSmart-Venus-Pro-Linux-MMO-Mouse-Utility)
(MIT License), in particular its `PROTOCOL.md`. Its license notice is in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

This is an unofficial, independent project. It is not affiliated with or
endorsed by UtechSmart. "UtechSmart" and "Venus" are used only to identify the
mouse this app works with.

## License

MIT. See [LICENSE](LICENSE).
