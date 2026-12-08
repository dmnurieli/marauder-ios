//
// tap.cpp — three-way console tee for the Marauder iOS bridge.
//
// Serial output goes to USB CDC, UART0 and USB-MIDI; input is merged from all
// three. The MIDI side is a Base64-in-SysEx pipe (Base64 keeps UTF-8 SSIDs safe
// inside the 7-bit-only SysEx data space):
//
//   F0 7D 02 <more> <base64 chunk> F7      (board -> phone)
//   F0 7D 01 <more> <base64 chunk> F7      (phone -> board)
//
// `more` is "0" while a line continues and "1" on its final frame. The phone
// mirrors this framing (ios/MarauderMobile/Transport/LinkTransport.swift).
//
#include "tap.h"
#include "lan.h"

#include <string.h>
#include <stdlib.h>

#include "tusb.h"
#include "device/usbd.h"
#include "esp32-hal-tinyusb.h"

extern "C" {
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
#include <freertos/queue.h>
}

// ---------------------------------------------------------------------------
// USB-MIDI function registration
// ---------------------------------------------------------------------------

static uint8_t dbgEpOut = 0, dbgEpIn = 0, dbgItf = 0;

static uint16_t load_midi_descriptor(uint8_t *dst, uint8_t *itf) {
    uint8_t str = tinyusb_add_string_descriptor("Marauder S3");
    // The macro wants full endpoint addresses: OUT bare, IN with the 0x80 dir bit.
    // Fixed addresses: EP0 + CDC's 0x03/0x84/0x85 are taken, so MIDI uses the
    // other free pair. Hardcoded because the hal's allocator reads uninitialised
    // FIFO state when called this early.
    uint8_t ep_out = 0x01;
    uint8_t ep_in = 0x82;
    // A USB Audio function with two interfaces expects an IAD (the device is
    // declared as a misc/composite device); without it macOS binds nothing.
    uint8_t descriptor[TUD_AUDIO_DESC_IAD_LEN + TUD_MIDI_DESC_LEN] = {
        TUD_AUDIO_DESC_IAD(*itf, 2, 0)
    };
    uint8_t midi[TUD_MIDI_DESC_LEN] = {
        TUD_MIDI_DESCRIPTOR(*itf, str, ep_out, ep_in, 64)
    };
    memcpy(descriptor + TUD_AUDIO_DESC_IAD_LEN, midi, TUD_MIDI_DESC_LEN);
    dbgEpOut = ep_out; dbgEpIn = ep_in; dbgItf = *itf;
    *itf += 2;   // audio-control + MIDI-streaming interfaces
    memcpy(dst, descriptor, sizeof(descriptor));
    return sizeof(descriptor);
}

// ---------------------------------------------------------------------------
// Outbound line queue
// ---------------------------------------------------------------------------

static QueueHandle_t lineQueue = NULL;
static String lineBuffer;
static uint32_t lastWriteMs = 0;

static const size_t kMaxLineBytes = 3000;
static const size_t kMaxQueueDepth = 24;

static void enqueueLine() {
    if (lineBuffer.length() == 0) return;
    char *copy = strdup(lineBuffer.c_str());
    lineBuffer = "";
    if (copy == NULL || lineQueue == NULL) return;
    if (xQueueSend(lineQueue, &copy, 0) != pdTRUE) {
        char *dropped = NULL;
        if (xQueueReceive(lineQueue, &dropped, 0) == pdTRUE) free(dropped);
        xQueueSend(lineQueue, &copy, 0);
    }
}

// ---------------------------------------------------------------------------
// Inbound ring (MIDI / UART -> Marauder)
// ---------------------------------------------------------------------------

static const size_t kRingSize = 8192;
static uint8_t rxRing[kRingSize];
static volatile size_t rxHead = 0;
static volatile size_t rxTail = 0;

static void ringPush(uint8_t b) {
    size_t next = (rxHead + 1) % kRingSize;
    if (next == rxTail) return;   // full: drop
    rxRing[rxHead] = b;
    rxHead = next;
}

static inline size_t ringCount() {
    return (rxHead + kRingSize - rxTail) % kRingSize;
}

static inline int ringPop() {
    if (rxHead == rxTail) return -1;
    uint8_t b = rxRing[rxTail];
    rxTail = (rxTail + 1) % kRingSize;
    return b;
}

// ---------------------------------------------------------------------------
// Base64
// ---------------------------------------------------------------------------

static const char kB64[] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static size_t b64Encode(const uint8_t *src, size_t len, char *dst) {
    size_t o = 0;
    for (size_t i = 0; i < len; i += 3) {
        uint32_t v = (uint32_t)src[i] << 16;
        if (i + 1 < len) v |= (uint32_t)src[i + 1] << 8;
        if (i + 2 < len) v |= (uint32_t)src[i + 2];
        dst[o++] = kB64[(v >> 18) & 63];
        dst[o++] = kB64[(v >> 12) & 63];
        dst[o++] = (i + 1 < len) ? kB64[(v >> 6) & 63] : '=';
        dst[o++] = (i + 2 < len) ? kB64[v & 63] : '=';
    }
    return o;
}

static int b64Value(uint8_t c) {
    if (c >= 'A' && c <= 'Z') return c - 'A';
    if (c >= 'a' && c <= 'z') return c - 'a' + 26;
    if (c >= '0' && c <= '9') return c - '0' + 52;
    if (c == '+') return 62;
    if (c == '/') return 63;
    return -1;
}

static size_t b64Decode(const uint8_t *src, size_t len, uint8_t *out, size_t cap) {
    uint32_t acc = 0;
    int bits = 0;
    size_t o = 0;
    for (size_t i = 0; i < len; i++) {
        int v = b64Value(src[i]);
        if (v < 0) continue;
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            if (o < cap) out[o++] = (uint8_t)((acc >> bits) & 0xFF);
        }
    }
    return o;
}

static void b64DecodeToRing(const uint8_t *src, size_t len) {
    uint32_t acc = 0;
    int bits = 0;
    for (size_t i = 0; i < len; i++) {
        int v = b64Value(src[i]);
        if (v < 0) continue;
        acc = (acc << 6) | (uint32_t)v;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            ringPush((uint8_t)((acc >> bits) & 0xFF));
        }
    }
}

// ---------------------------------------------------------------------------
// MIDI transmit
// ---------------------------------------------------------------------------

static bool midiWriteBytes(const uint8_t *data, size_t len) {
    size_t i = 0;
    while (i < len) {
        uint8_t packet[4] = {0, 0, 0, 0};
        size_t remain = len - i;
        if (remain >= 3) {
            packet[0] = 0x04;                    // SysEx continues, 3 bytes
            memcpy(packet + 1, data + i, 3);
            i += 3;
        } else if (remain == 2) {
            packet[0] = 0x06;                    // SysEx ends, 2 bytes
            packet[1] = data[i];
            packet[2] = data[i + 1];
            i += 2;
        } else {
            packet[0] = 0x05;                    // SysEx ends, 1 byte
            packet[1] = data[i];
            i += 1;
        }
        uint32_t guard = 0;
        while (!tud_midi_packet_write(packet)) {
            vTaskDelay(1);
            if (++guard > 500) return false;
        }
    }
    return true;
}

static bool midiSendLine(const char *line, size_t len, uint8_t op) {
    static uint8_t encoded[820];
    size_t offset = 0;
    do {
        size_t take = len - offset;
        if (take > 600) take = 600;
        size_t n = b64Encode((const uint8_t *)line + offset, take, (char *)encoded);
        offset += take;
        bool last = offset >= len;

        uint8_t header[4] = {0xF0, 0x7D, op, (uint8_t)(last ? '1' : '0')};
        if (!midiWriteBytes(header, sizeof(header))) return false;
        if (!midiWriteBytes(encoded, n)) return false;
        uint8_t terminator = 0xF7;
        if (!midiWriteBytes(&terminator, 1)) return false;
    } while (offset < len);
    return true;
}

// ---------------------------------------------------------------------------
// MIDI receive
// ---------------------------------------------------------------------------

static bool inSysEx = false;
static uint8_t frameBuf[800];
static size_t frameLen = 0;

static char lanCmd[320];
static size_t lanCmdLen = 0;

static void finishFrame() {
    if (frameLen < 4 || frameBuf[0] != 0x7D) { frameLen = 0; return; }
    uint8_t op = frameBuf[1];
    uint8_t more = frameBuf[2];
    if (op == 0x01) {
        b64DecodeToRing(frameBuf + 3, frameLen - 3);
        if (more == '1') ringPush('\n');
    } else if (op == 0x03) {
        lanCmdLen += b64Decode(frameBuf + 3, frameLen - 3,
                               (uint8_t *)lanCmd + lanCmdLen,
                               sizeof(lanCmd) - 1 - lanCmdLen);
        lanCmd[lanCmdLen] = '\0';
        if (more == '1') {
            lanHandle(lanCmd);
            lanCmdLen = 0;
            lanCmd[0] = '\0';
        }
    }
    frameLen = 0;
}

static void consumeMidiByte(uint8_t b) {
    if (b == 0xF0) { inSysEx = true; frameLen = 0; return; }
    if (b == 0xF7) { finishFrame(); inSysEx = false; return; }
    if (!inSysEx) return;
    if (frameLen < sizeof(frameBuf)) frameBuf[frameLen++] = b;
}

// ---------------------------------------------------------------------------
// Pump
// ---------------------------------------------------------------------------

static void midiTask(void *) {
    uint8_t packet[4];
    for (int i = 0; i < 4; i++) {
        vTaskDelay(pdMS_TO_TICKS(1500));
        tapSerial.printf("[bridge] itf=%u ep_out=%02X ep_in=%02X mounted=%d desc=%u\n",
                         dbgItf, dbgEpOut, dbgEpIn, (int)tud_midi_mounted(),
                         (unsigned)TUD_MIDI_DESC_LEN);
    }

    for (;;) {
        while (tud_midi_available()) {
            if (!tud_midi_packet_read(packet)) break;
            uint8_t cin = packet[0] & 0x0F;
            int n = (cin == 0x04) ? 3 : (cin == 0x06 ? 2 : (cin == 0x05 ? 1 : 0));
            for (int i = 1; i <= n; i++) consumeMidiByte(packet[i]);
        }

        while (Serial0.available()) ringPush((uint8_t)Serial0.read());

        // A prompt has no newline; flush a dangling partial line after a pause.
        if (lineBuffer.length() && (millis() - lastWriteMs) > 120) enqueueLine();

        char *line = NULL;
        if (lineQueue != NULL && xQueueReceive(lineQueue, &line, 0) == pdTRUE) {
            if (tud_midi_mounted()) midiSendLine(line, strlen(line), 0x02);
            free(line);
        }
        vTaskDelay(pdMS_TO_TICKS(4));
    }
}

// LAN lines are also mirrored on the CDC console with an RS (0x1E) prefix, so a
// Mac or the rf-bridge can use the LAN engine without MIDI. Marauder's own lines
// stay un-prefixed, so nothing is ambiguous.
void tapSendLan(const char *line) {
    if (tud_midi_mounted()) midiSendLine(line, strlen(line), 0x04);
    Serial0.write((uint8_t)0x1E);
    Serial0.write((const uint8_t *)line, strlen(line));
    Serial0.write((uint8_t)'\n');
    if (tud_cdc_connected()) {
        // Qualified call skips the tee override: this is the serial mirror only.
        tapSerial.USBCDC::write((uint8_t)0x1E);
        tapSerial.USBCDC::write((const uint8_t *)line, strlen(line));
        tapSerial.USBCDC::write((uint8_t)'\n');
    }
}

// ---------------------------------------------------------------------------
// TapSerial
// ---------------------------------------------------------------------------

void marauderBridgeRegister() {
    tinyusb_enable_interface(USB_INTERFACE_MIDI, TUD_AUDIO_DESC_IAD_LEN + TUD_MIDI_DESC_LEN, load_midi_descriptor);
}

static void tapBoot() {
    Serial0.begin(115200, SERIAL_8N1, 44, 43);   // rx=U0RXD(44), tx=U0TXD(43)
    lineQueue = xQueueCreate(kMaxQueueDepth, sizeof(char *));
    lineBuffer.reserve(kMaxLineBytes);
    xTaskCreatePinnedToCore(midiTask, "midiTap", 6144, NULL, 2, NULL, 1);
}

size_t TapSerial::write(uint8_t b) {
    lastWriteMs = millis();
    if (b == '\n') {
        enqueueLine();
    } else if (b != '\r') {
        if (lineBuffer.length() < kMaxLineBytes) lineBuffer += (char)b;
    }
    Serial0.write(b);
    if (tud_cdc_connected()) return USBCDC::write(b);
    return 1;
}

size_t TapSerial::write(const uint8_t *buffer, size_t size) {
    lastWriteMs = millis();
    for (size_t i = 0; i < size; i++) {
        char c = (char)buffer[i];
        if (c == '\n') {
            enqueueLine();
        } else if (c != '\r') {
            if (lineBuffer.length() < kMaxLineBytes) lineBuffer += c;
        }
    }
    Serial0.write(buffer, size);
    if (tud_cdc_connected()) return USBCDC::write(buffer, size);
    return size;
}

int TapSerial::available() {
    size_t n = ringCount();
    if (n) return (int)n;
    if (USBCDC::available()) return USBCDC::available();
    return Serial0.available();
}

int TapSerial::nextRaw() {
    int b = ringPop();
    if (b >= 0) return b;
    if (USBCDC::available()) return USBCDC::read();
    if (Serial0.available()) return Serial0.read();
    return -1;
}

// A CDC line starting with RS is a LAN verb, not a Marauder command. Swallow the
// whole line here so Marauder never sees it.
int TapSerial::read() {
    for (;;) {
        int b = nextRaw();
        if (b != 0x1E) return b;

        static char lanLine[300];
        size_t n = 0;
        for (;;) {
            int c = nextRaw();
            if (c < 0) { vTaskDelay(1); continue; }
            if (c == '\n' || c == '\r') break;
            if (n < sizeof(lanLine) - 1) lanLine[n++] = (char)c;
        }
        lanLine[n] = '\0';
        lanHandle(lanLine);
    }
}

int TapSerial::peek() {
    if (rxHead != rxTail) return rxRing[rxTail];
    if (USBCDC::available()) return USBCDC::peek();
    return Serial0.peek();
}

// Runs before app_main(), i.e. before USB.begin() builds the descriptor set.
__attribute__((constructor)) static void tapConstruct() {
    tapBoot();
}
