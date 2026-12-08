# marauder-ios

An iOS field console for **ESP32 Marauder**. Talk to a board over USB-C
(USB-MIDI bridge firmware) or over the local network via the
[`rf-bridge`](https://github.com/dmnurieli/marauder-gui) WebSocket in the
companion macOS repo. Includes a built-in **Demo** transport so you can
explore the UI with no hardware attached.

> **Scope notice.** These tools are for testing hardware and networks that
> **you own** or are **explicitly authorized** to test. Wireless transmit,
> deauth, beacon spam, jamming, or spoofing against networks or devices you
> do not own / are not authorized to test is illegal. Attack controls stay
> locked until you unlock them.

## What you get

| Piece | What it is |
|---|---|
| `MarauderMobile/` | SwiftUI iOS app (recon, attack gate, console, LAN, connect) |
| `firmware-ios-bridge/` | Optional ESP32-S3 USB-MIDI bridge patches + build notes |
| `tools/` | Small helpers (app icon generator, MIDI emulator) |
| `project.yml` | [XcodeGen](https://github.com/yonaskolb/XcodeGen) project spec |

## Pairing with the Mac tooling

1. Flash / run a USB-CDC Marauder build (see
   [marauder-build-notes](https://github.com/dmnurieli/marauder-build-notes)).
2. On a Mac, run `rf-bridge` from
   [marauder-gui](https://github.com/dmnurieli/marauder-gui) so the serial
   console is available on your LAN as a WebSocket.
3. In the iOS app’s Connect screen, enter that bridge URL
   (e.g. `ws://<mac-lan-ip>:7879/ws` — whatever `rf-bridge` prints).

Alternatively, use the USB-MIDI bridge firmware under `firmware-ios-bridge/`
so the phone talks to the board over USB-C with no Mac in the middle.

## Build and run

Requirements: macOS with Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen),
an Apple Developer team of your own.

```bash
# Set YOUR team id (the committed project leaves DEVELOPMENT_TEAM empty)
# edit project.yml → settings.base.DEVELOPMENT_TEAM: "YOURTEAMID"

brew install xcodegen   # if needed
xcodegen generate       # project.yml → MarauderMobile.xcodeproj
open MarauderMobile.xcodeproj
```

Select your team in Xcode signing settings, pick a simulator or device, Run.

Optional: drop a Wireshark-format `manuf.txt` next to `project.yml` for OUI
vendor names (referenced as an optional resource).

## Safety gate

- Authorization switch starts **OFF**.
- Transmit tiles stay locked until you unlock and confirm.
- Recon / sniff / console never need the gate.

## License

Apache-2.0. See `LICENSE`.
