//
// lan.h — LAN-session engine (post-join exploitation).
//
// Sits beside Marauder, not inside it: LAN verbs arrive on the MIDI op-0x03
// channel and answers leave on op-0x04, so a LAN reply can never be mistaken for
// a scan result. While a session is up the radio belongs to this engine and
// Marauder's hopping verbs are refused.
//
// Wave 0 only answers `lan status`; later waves add join/scan/mitm/inject.
//
#ifndef MARAUDER_IOS_BRIDGE_LAN_H
#define MARAUDER_IOS_BRIDGE_LAN_H

#include <Arduino.h>

/// Implemented by tap.cpp: sends one line on the LAN downlink channel.
void tapSendLan(const char *line);

/// printf-style line on the LAN channel.
void lanEmit(const char *fmt, ...);

/// Handle one complete LAN command line (no trailing newline).
void lanHandle(const char *line);

#endif  // MARAUDER_IOS_BRIDGE_LAN_H
