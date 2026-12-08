"""Point the core's Serial object at the tap.

Invoked by build.sh; the core is compiled from source on every build, so the
edit is live. Idempotent: build.sh checks for the marker first.

    python3 patch_core.py <path to cores/esp32/USBCDC.cpp> <path to tap.h>
"""
import sys

core, tap = sys.argv[1], sys.argv[2]
src = open(core).read()

marker = "#include \"%s\"  // MARAUDER_IOS_BRIDGE\n" % tap
src = marker + src

# `Serial` is a macro for `tapSerial` at this point, so this defines our object.
src = src.replace("USBCDC Serial(0);", "TapSerial Serial(0);")

# The CDC function hardcodes EP numbers and confuses TinyUSB's own MIDI endpoint
# allocation, so the bridge exposes MIDI only.


open(core, "w").write(src)
print("core patched")
