# Marauder USB-MIDI bridge (ESP32-S3)

Marauder with a second USB function so an iPhone can drive the CLI. iOS has no
USB serial API; it does have CoreMIDI, so the console is carried as Base64 in
Sysex frames (see `../README.md` for the framing and the reasoning).

Nothing in Marauder's own sources is edited. `build.sh`:

1. copies `tap.h` / `tap.cpp` into the sketch,
2. force-includes `tap.h` in every translation unit (`-include`) so the `Serial`
   symbol becomes a tee that writes to **UART0 + USB CDC + USB-MIDI** and reads
   from all three,
3. patches two three-line spots in the Arduino core (backed up first, idempotent):
   - `cores/esp32/USBCDC.cpp` — the core's `Serial` object becomes the tee,
   - `cores/esp32/USB.cpp` — registers the MIDI function before TinyUSB builds
     its descriptor set (static constructors run too late on this core).

The CDC function is kept, so a Mac terminal on the same cable still works, but
its writes are skipped unless a host actually has the port open — otherwise a
phone that never opens CDC throttles every scan line to the CDC timeout.

## Build

Clone [ESP32Marauder](https://github.com/justcallmekoko/ESP32Marauder) yourself
(we do not vendor it), install arduino-esp32 **2.0.11**, then:

```bash
export MARAUDER_SKETCH=/path/to/ESP32Marauder/esp32_marauder
export ARDUINO_ESP32_CORE=/path/to/arduino-esp32/2.0.11/cores/esp32
./build.sh          # -> marauder-s3-ios-bridge.bin + sha256
```

Target: `esp32:esp32:esp32s3`, `USBMode=default` (TinyUSB), `CDCOnBoot=cdc`,
16 MB flash, OPI PSRAM.

## Flash (USB-Serial/JTAG, no BOOT dance needed while the ROM is up)

The app's own USB stack is gone once you flash, so the flashing path is the ROM:

1. **From the running app**, a 1200-baud touch drops it into the ROM bootloader:

   ```bash
   python3 - <<'PY'
   import serial, time
   s = serial.Serial('/dev/cu.usbmodem<serial>', 1200, timeout=0.3); time.sleep(0.2); s.close()
   PY
   ```

2. Flash the app image at `0x10000` (bootloader/partition table are unchanged
   from the stock S3 build):

   ```bash
   esptool --chip esp32s3 --port /dev/cu.usbmodem2101 --baud 921600 \
     --before no_reset --after hard_reset write-flash -z 0x10000 marauder-s3-ios-bridge.bin
   ```

3. `--after hard_reset` often does **not** leave download mode on USB-Serial/JTAG.
   Pulse EN, or just tap **RESET** on the board:

   ```bash
   python3 - <<'PY'
   import serial, time
   s = serial.Serial('/dev/cu.usbmodem2101', 115200, timeout=0.2)
   s.dtr = False; s.rts = True; time.sleep(0.25); s.rts = False; s.close()
   PY
   ```

If the app ever comes up with an unusable USB descriptor (no port appears at
all), hold **BOOT**, tap **RESET**, release **BOOT** to get the ROM back.

## Restore stock Marauder

The official `multiboardS3` 1.20.0 images are the safest way back; the offsets
are the same four (`0x0`, `0x8000`, `0xe000`, `0x10000`) as in
`../../STATUS.md` §3. Re-fetch them from `justcallmekoko/ESP32Marauder`
`/FlashFiles/FlipperZeroMultiBoardS3/` — they are not stored in this folder.
Restoring also means re-flashing an **unpatched** Arduino core the next time you
build the bridge; `build.sh` re-applies its patch idempotently, so nothing is
lost.

## Verified

- enumerates on macOS and iOS with a MIDI in/out pair (MIDI function present,
  `tud_midi_mounted()` true);
- the iPhone app streams `scanall` results over it;
- `attack -t rickroll` output is audible on a second device.

Known gaps: the MIDI function reports two destinations and no source on macOS
13+/26 (CoreMIDI there does not expose the IN jack), which is why the Mac-side
serial CLI is kept; iOS binds both directions normally.
