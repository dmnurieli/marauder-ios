"""Register the USB-MIDI function before TinyUSB builds its descriptor set.

Static constructors run after app_main() on this core, so registering from a
constructor is too late (tinyusb_enable_interface() only works pre-init).
ESPUSB::begin() is the last point that is guaranteed to run before tusb_init().

    python3 patch_usb.py <path to cores/esp32/USB.cpp> <path to tap.h>
"""
import sys

core, tap = sys.argv[1], sys.argv[2]
src = open(core).read()

marker = '#include "%s"  // MARAUDER_IOS_BRIDGE\n' % tap
src = marker + src

needle = "bool ESPUSB::begin(){\n    if(!_started){\n"
assert needle in src, "ESPUSB::begin() shape changed"
src = src.replace(
    needle,
    needle +
    "        marauderBridgeRegister();   // MARAUDER_IOS_BRIDGE: before TinyUSB init\n",
)

open(core, "w").write(src)
print("usb core patched")
