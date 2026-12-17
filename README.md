# MOTU Volume

A small macOS menu bar app that controls the **Main Out hardware volume** of a MOTU UltraLite-mk5 — the same value as the front-panel MAIN VOL knob — without touching the audio path.

Use it from the menu bar, Stream Deck, TourBox, Raycast or the terminal.

[日本語の README はこちら](README.ja.md)

> **Unofficial.** This project is not affiliated with, endorsed by, or supported by MOTU, Inc. MOTU and UltraLite are trademarks of MOTU, Inc. It relies on an undocumented local interface that may change with any firmware or software update.

## Features

- **Menu bar**: a volume slider and a mute switch, similar to the system Sound menu. The icon briefly shows ↑/↓ when the volume changes, wherever the change came from (the knob, a controller or this app).
- **Volume limit**: the volume can never be raised above a limit (default −40 dB).
- **URL scheme** `motuvol://` for Stream Deck and TourBox, protected by a random token.
- **CLI** `motu-vol` and **Raycast** script commands, over a local Unix domain socket.
- **Launch at login** (opt-in), English and Japanese UI (follows the system language).

## Safety model

Loud volume through speakers is the main risk, so the app is conservative by design ([ADR-0003](docs/adr/0003-safety-model.md)):

- Only relative 1 dB steps. There is no "set to X dB".
- Nothing is written at launch, reconnect or wake, and a saved volume is never written back.
- No write while the current value is unknown, a connection is down or the device is unexpected.
- Raising is rate-limited and refused right after the volume was changed elsewhere (for example, by the knob).
- Requests are serialized. Stale requests are dropped, and writes are never retried.
- Raising while muted does not unmute. Unmuting is refused while the volume is above the limit.
- Every write is confirmed by reading the value back on a second connection.

The safety rules live in a pure core module (`MOTUControl`) with no I/O, and they are covered by tests. The tests never touch a real device.

## Requirements

- macOS 14 or later, Swift 6 (Xcode 16 or later)
- MOTU UltraLite-mk5 connected over USB, with MOTU's software installed (it provides the local `MOTUWebSocketProxy` on `127.0.0.1:1281`)
- Tested with firmware 2.1.2 and driver 2.0.4
- An Apple Developer account to build the app. The device password hash and the URL token are stored in the data protection keychain, which requires Developer ID signing and a provisioning profile ([ADR-0005](docs/adr/0005-credential-storage.md), [ADR-0006](docs/adr/0006-packaging.md)).

## Build

```shell
swift build
swift test
```

To build the signed app:

1. In Apple Developer, create an App ID (`<TEAM_ID>.<BUNDLE_ID>`) and a Developer ID provisioning profile for it.
2. Copy `scripts/signing.local.example` to `scripts/signing.local` and fill in your values. This file is ignored by Git.
3. Run `scripts/make-app.sh`. The app is written to `dist/MOTUVolume.app`, with the CLI at `Contents/MacOS/motu-vol`.

## Usage

### Device password

If the device has a Device Password, choose **Settings > Set Password…** in the menu. Only its SHA-256 hash is stored, in the keychain (this device only, only while unlocked, not synced).

### URL scheme (Stream Deck, TourBox)

Choose **Settings > URL Settings…** and create a token. Then assign one of these URLs to each button:

```
motuvol://volume/up?steps=1&token=<token>
motuvol://volume/down?steps=1&token=<token>
motuvol://mute/on?token=<token>
motuvol://mute/off?token=<token>
motuvol://mute/toggle?token=<token>
```

- `steps` is 1 for up and 1–3 for down.
- On Stream Deck, use **System > Website**. "Open" is for files and does not pass the URL.
- On TourBox, use **Open** with the URL.

### CLI and Raycast

```shell
motu-vol status          # ok -48 dB muted=false
motu-vol down 2
motu-vol up
motu-vol toggle-mute
```

The CLI talks to the running app through `~/Library/Application Support/MOTU Volume/control.sock`. The folder is `0700`, the socket is `0600`, and the peer's user ID is checked.

For Raycast, add `scripts/raycast` as a Script Commands directory. The scripts look for the CLI in `/Applications/MOTUVolume.app`, then in this repository's `dist/`. You can also set `MOTU_VOL` to the CLI's path.

### Logs

Connections, readiness changes, sleep/wake and every write (marked 【書き込み】) are logged:

```shell
log show --last 1d --predicate 'subsystem == "<BUNDLE_ID>" AND category == "session"'
```

## Repository layout

| Path | Contents |
|---|---|
| `Sources/MOTUProtocol` | Frame decoding, password authentication, write planning |
| `Sources/MOTUControl` | The pure core: readiness, limit, serialization, rate limiting, URL and CLI parsing, UI text |
| `Sources/MOTUTransport` | WebSocket connections, keychain, device discovery (Core Audio) |
| `Sources/MOTULocalControl` | Unix domain socket between the CLI and the app |
| `Sources/MOTUVolumeApp` | The menu bar app |
| `Sources/motu-vol` | The CLI |
| `Sources/motu-probe` | Research and verification tool |
| `docs/` | Design, architecture decision records and real-device verification notes (in Japanese) |
| `scripts/` | App packaging and signing, icon, Raycast scripts |

## Disclaimer

Use at your own risk. Keep the volume limit at a level that is safe for your speakers and your ears. The software is provided "as is", without warranty of any kind. See [LICENSE](LICENSE).

## License

[MIT](LICENSE)
