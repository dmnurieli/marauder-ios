#!/bin/bash
# Reset the board out of the ROM loader into the app, without touching buttons.
# Instantiated from bench trial: EN must be pulsed with BOOT released (DTR high).
set -euo pipefail
PORT="${1:-/dev/cu.usbmodem2101}"
PYBIN="${PYBIN:-$(cd "$(dirname "$0")/../../.." && pwd)/.venv/bin/python}"
"$PYBIN" - "$PORT" <<'PY'
import serial, sys, time
s = serial.Serial(sys.argv[1], 115200, timeout=0.2)
s.dtr = False
s.rts = True
time.sleep(1.0)
s.dtr = True
s.rts = False
time.sleep(0.2)
s.close()
PY
for _ in $(seq 1 10); do
  sleep 1
  ls /dev/cu.usbmodem* 2>/dev/null | grep -q '44BD8D71A02C1' && exit 0
done
echo "board did not come back as the app" >&2
exit 1
