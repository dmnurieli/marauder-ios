//
// tap.h — force-included into every translation unit of the Marauder bridge build.
//
// Marauder talks to the world through `Serial`. This build renames that object to
// a TapSerial, a USBCDC subclass that tees every byte to three places:
//
//   • the USB CDC interface  — a Mac terminal behaves exactly as before,
//   • UART0 (DevKit "UART" socket) — a hard-wired fallback console,
//   • USB-MIDI SysEx frames  — the transport iOS can actually drive.
//
// Bytes arriving over USB-MIDI (or CDC, or UART0) are merged back into Marauder's
// CLI reader, so any of the three can drive the board.
//
// Why MIDI: iOS exposes no USB serial API, but class-compliant USB-MIDI is
// supported by CoreMIDI with no MFi, no entitlement and reliable hot-plug.
//
#ifndef MARAUDER_IOS_BRIDGE_TAP_H
#define MARAUDER_IOS_BRIDGE_TAP_H

#include <Arduino.h>
#include <USBCDC.h>

class TapSerial : public USBCDC {
  public:
    explicit TapSerial(uint8_t itfn) : USBCDC(itfn) {}

    size_t write(uint8_t b) override;
    size_t write(const uint8_t *buffer, size_t size) override;

    int available() override;
    int read() override;
    int peek() override;

  private:
    int nextRaw();
};

extern TapSerial tapSerial;

// Called from the patched ESPUSB::begin(), before TinyUSB builds descriptors.
void marauderBridgeRegister();

// hal helpers (declared in esp32-hal-tinyusb.h, re-declared for the sketch)

#undef Serial
#define Serial tapSerial

#endif  // MARAUDER_IOS_BRIDGE_TAP_H
