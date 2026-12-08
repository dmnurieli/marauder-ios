#!/usr/bin/env bash
# Build the Marauder iOS bridge for ESP32-S3 (N16R8).
#
# What this build changes vs the stock firmware:
#   • USB-OTG (TinyUSB) instead of USB-Serial/JTAG, so a USB-MIDI interface can
#     exist at all. USB-MIDI is the transport iOS can drive without MFi.
#   • A CDC interface is still exposed (USB serial for a Mac terminal).
#   • Marauder's CLI is teed: UART0 + USB-MIDI (+ CDC when a host has it open).
#
# Nothing else in Marauder is modified: the tee is force-included (tap.h) and
# only replaces the `Serial` symbol.
#
# Prerequisites:
#   - Clone justcallmekoko/ESP32Marauder (recommended tag v1.20.0)
#   - Point MARAUDER_SKETCH at .../ESP32Marauder/esp32_marauder
#   - Point ARDUINO_ESP32_CORE at the arduino-esp32 2.0.11 cores/esp32 dir
#     (or set BUILD_ROOT to a tree that contains both, as documented below)
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"

# Preferred: explicit paths
#   MARAUDER_SKETCH=/path/to/ESP32Marauder/esp32_marauder
#   ARDUINO_ESP32_CORE=/path/to/arduino-esp32/2.0.11/cores/esp32
# Fallback layout (optional): BUILD_ROOT with src/ESP32Marauder and arduino/ data
BUILD_ROOT="${BUILD_ROOT:-}"
if [ -n "${MARAUDER_SKETCH:-}" ]; then
  SKETCH="$MARAUDER_SKETCH"
elif [ -n "$BUILD_ROOT" ]; then
  SKETCH="$BUILD_ROOT/src/ESP32Marauder/esp32_marauder"
else
  echo "Set MARAUDER_SKETCH to your ESP32Marauder/esp32_marauder directory" >&2
  echo "(clone https://github.com/justcallmekoko/ESP32Marauder — we do not vendor it)." >&2
  exit 1
fi

if [ ! -d "$SKETCH" ]; then
  echo "Marauder sketch not found at $SKETCH" >&2
  exit 1
fi

if [ -n "${ARDUINO_ESP32_CORE:-}" ]; then
  CORE_DIR="$ARDUINO_ESP32_CORE"
elif [ -n "$BUILD_ROOT" ]; then
  CORE_DIR="$BUILD_ROOT/arduino/data/packages/esp32/hardware/esp32/2.0.11/cores/esp32"
else
  echo "Set ARDUINO_ESP32_CORE to arduino-esp32 2.0.11 cores/esp32" >&2
  exit 1
fi

cp "$HERE/tap.h" "$SKETCH/tap.h"
cp "$HERE/tap.cpp" "$SKETCH/tap.cpp"
cp "$HERE/lan.h" "$SKETCH/lan.h"
cp "$HERE/lan.cpp" "$SKETCH/lan.cpp"

CORE="$CORE_DIR/USBCDC.cpp"
if [ ! -f "$CORE" ]; then
  echo "Missing $CORE — check ARDUINO_ESP32_CORE" >&2
  exit 1
fi
if ! grep -q MARAUDER_IOS_BRIDGE "$CORE"; then
  cp "$CORE" "$CORE.bak-prebridge"
  python3 "$HERE/patch_core.py" "$CORE" "$SKETCH/tap.h"
  echo "patched $CORE (backup beside it)"
fi

CORE_USB="$CORE_DIR/USB.cpp"
if ! grep -q MARAUDER_IOS_BRIDGE "$CORE_USB"; then
  cp "$CORE_USB" "$CORE_USB.bak-prebridge"
  python3 "$HERE/patch_usb.py" "$CORE_USB" "$SKETCH/tap.h"
  echo "patched $CORE_USB (backup beside it)"
fi

if [ -n "$BUILD_ROOT" ] && [ -f "$BUILD_ROOT/arduino/arduino-cli.yaml" ]; then
  export ARDUINO_CONFIG_FILE="$BUILD_ROOT/arduino/arduino-cli.yaml"
fi

OUT="$HERE/build"
mkdir -p "$OUT"

arduino-cli compile \
  --fqbn 'esp32:esp32:esp32s3:USBMode=default,CDCOnBoot=cdc,FlashSize=16M,PSRAM=opi,PartitionScheme=default' \
  --warnings none \
  --build-property "compiler.cpp.extra_flags=-include $SKETCH/tap.h" \
  --build-path "$OUT" \
  "$SKETCH"

cp "$OUT/esp32_marauder.ino.bin" "$HERE/marauder-s3-ios-bridge.bin"
echo
echo "built: $HERE/marauder-s3-ios-bridge.bin"
shasum -a 256 "$HERE/marauder-s3-ios-bridge.bin"
