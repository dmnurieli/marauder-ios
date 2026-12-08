//
// lan.cpp — LAN-session engine.
//
// Wave 0: session state + `lan status`. The radio is not touched yet, so this
// node is safe to verify with Marauder still running normally.
//
#include "lan.h"

#include <WiFi.h>
#include <esp_wifi.h>
#include <esp_netif.h>
#include "esp_netif_net_stack.h"

#include "lwip/etharp.h"
#include "lwip/netif.h"
#include "lwip/priv/tcpip_priv.h"

// Arduino core loop task (defined in cores/esp32/main.cpp). Marauder's loop()
// touches the WiFi API from another task; suspending it makes our radio work
// deterministic instead of racing it.
extern TaskHandle_t loopTaskHandle;

#include <stdarg.h>
#include <stdio.h>
#include <string.h>

namespace {

enum LanState { LAN_IDLE, LAN_JOINING, LAN_IP, LAN_ERROR };
enum LanRadio { RADIO_MARAUDER, RADIO_STA, RADIO_APSTA };

LanState state = LAN_IDLE;
LanRadio radio = RADIO_MARAUDER;
char lastError[96] = "";
char ssid[33] = "";
char ip[16] = "";
char gateway[16] = "";
uint8_t channel = 0;
int8_t rssi = 0;

const char *stateName(LanState s) {
    switch (s) {
        case LAN_IDLE: return "idle";
        case LAN_JOINING: return "joining";
        case LAN_IP: return "ip";
        case LAN_ERROR: return "error";
    }
    return "?";
}

const char *radioName(LanRadio r) {
    switch (r) {
        case RADIO_MARAUDER: return "marauder";
        case RADIO_STA: return "sta";
        case RADIO_APSTA: return "apsta";
    }
    return "?";
}

const char *authName(wifi_auth_mode_t mode) {
    switch (mode) {
        case WIFI_AUTH_OPEN: return "open";
        case WIFI_AUTH_WEP: return "wep";
        case WIFI_AUTH_WPA_PSK: return "wpa";
        case WIFI_AUTH_WPA2_PSK: return "wpa2";
        case WIFI_AUTH_WPA_WPA2_PSK: return "wpa/wpa2";
        case WIFI_AUTH_WPA2_ENTERPRISE: return "wpa2-ent";
        case WIFI_AUTH_WPA3_PSK: return "wpa3";
        case WIFI_AUTH_WPA2_WPA3_PSK: return "wpa2/wpa3";
        default: return "?";
    }
}

const char *modeName() { return (radio == RADIO_MARAUDER) ? "marauder" : "lan"; }

wifi_auth_mode_t connectedAuth() {
    wifi_ap_record_t info;
    if (esp_wifi_sta_get_ap_info(&info) == ESP_OK) return info.authmode;
    return WIFI_AUTH_OPEN;
}

struct LoopPause {
    bool held = false;
    LoopPause() {
        TaskHandle_t self = xTaskGetCurrentTaskHandle();
        if (loopTaskHandle && loopTaskHandle != self) {
            vTaskSuspend(loopTaskHandle);
            held = true;
        }
    }
    ~LoopPause() {
        if (held) vTaskResume(loopTaskHandle);
    }
};

void emitStatus() {
    lanEmit("mode=%s state=%s radio=%s ssid=%s ip=%s gw=%s ch=%u rssi=%d auth=%s ver=0.1",
            modeName(), stateName(state), radioName(radio),
            ssid[0] ? ssid : "-", ip[0] ? ip : "-", gateway[0] ? gateway : "-",
            (unsigned)channel, (int)rssi, authName(connectedAuth()));
}

/// `lan join ssid=<ssid> psk=<psk>`  (SSID may contain spaces)
/// `lan join <ssid> <psk>`           (only when the SSID has no spaces)
void doJoin(const char *args) {
    if (!args || !*args) { lanEmit("err=usage join ssid=<ssid> psk=<psk>"); return; }

    char wantSsid[33] = "";
    char wantPsk[65] = "";

    const char *ssidKey = strstr(args, "ssid=");
    const char *pskKey = strstr(args, "psk=");
    if (ssidKey) {
        ssidKey += 5;
        const char *endp = pskKey ? pskKey : (args + strlen(args));
        size_t n = (size_t)(endp - ssidKey);
        while (n > 0 && ssidKey[n - 1] == ' ') n--;
        if (n > 32) n = 32;
        memcpy(wantSsid, ssidKey, n); wantSsid[n] = 0;
    }
    if (pskKey) {
        pskKey += 4;
        size_t n = strlen(pskKey);
        if (n > 64) n = 64;
        memcpy(wantPsk, pskKey, n); wantPsk[n] = 0;
    }

    if (!wantSsid[0]) {
        // positional fallback: "<ssid> <psk>"
        const char *sp = strchr(args, ' ');
        size_t n = sp ? (size_t)(sp - args) : strlen(args);
        if (n > 32) n = 32;
        memcpy(wantSsid, args, n); wantSsid[n] = 0;
        if (sp) { size_t m = strlen(sp + 1); if (m > 64) m = 64; memcpy(wantPsk, sp + 1, m); wantPsk[m] = 0; }
    }

    strncpy(ssid, wantSsid, sizeof(ssid) - 1);
    ip[0] = gateway[0] = 0;
    state = LAN_JOINING;
    radio = RADIO_STA;
    lanEmit("state=joining ssid=%s", ssid);

    lanEmit("step=pre");
    WiFi.persistent(false);
    lanEmit("step=persist");
    WiFi.mode(WIFI_STA);
    lanEmit("step=mode");
    WiFi.begin(wantSsid, wantPsk[0] ? wantPsk : NULL);
    lanEmit("step=begin");

    uint32_t start = millis();
    int lastStatus = -1;
    while (WiFi.status() != WL_CONNECTED && millis() - start < 15000) {
        int st = (int)WiFi.status();
        if (st != lastStatus) { lastStatus = st; lanEmit("step=status %d", st); }
        vTaskDelay(pdMS_TO_TICKS(150));
    }

    if (WiFi.status() != WL_CONNECTED) {
        state = LAN_ERROR;
        snprintf(lastError, sizeof(lastError), "join timeout status=%d", (int)WiFi.status());
        lanEmit("err=join-timeout status=%d ssid=%s", (int)WiFi.status(), ssid);
        return;
    }

    state = LAN_IP;
    strncpy(ip, WiFi.localIP().toString().c_str(), sizeof(ip) - 1);
    strncpy(gateway, WiFi.gatewayIP().toString().c_str(), sizeof(gateway) - 1);
    channel = WiFi.channel();
    rssi = (int8_t)WiFi.RSSI();
    lanEmit("state=ip ssid=%s ip=%s gw=%s ch=%u rssi=%d auth=%s", ssid, ip, gateway,
            (unsigned)channel, (int)rssi, authName(connectedAuth()));
}

/// `lan scan [first-last]` — ARP sweep of the /24. Presence comes from the ARP
/// table, not from ICMP, so a host with all ports closed is still found.
void doScan(const char *args) {
    if (state != LAN_IP) { lanEmit("err=no-session state=%s", stateName(state)); return; }

    esp_netif_t *netif = esp_netif_get_handle_from_ifkey("WIFI_STA_DEF");
    if (!netif) { lanEmit("err=no-netif"); return; }
    struct netif *lw = (struct netif *)esp_netif_get_netif_impl(netif);

    lanEmit("dbg netif=%p lw=%p", netif, (void*)lw);
    uint32_t self = (uint32_t)WiFi.localIP();
    uint32_t gw = (uint32_t)WiFi.gatewayIP();
    uint8_t base = self & 0xFF;   // little-endian: low byte is the last octet

    uint32_t start = 1, stop = 254;
    if (args && *args) {
        int a = 0, b = 0;
        if (sscanf(args, "%d-%d", &a, &b) == 2 && a > 0 && b <= 254 && a <= b) { start = a; stop = b; }
    }

    lanEmit("scan=start range=%s/%u", WiFi.localIP().toString().c_str(), (unsigned)stop);

    // lwIP only queues three ARP requests, so pace them; two rounds catch drops.
    for (int round = 0; round < 2; round++) {
        for (uint32_t i = start; i <= stop; i++) {
            uint32_t host = (self & 0x00FFFFFF) | (i << 24);
            if (host == self) continue;
            ip4_addr_t target;
            target.addr = host;
            if (lw) {
                LOCK_TCPIP_CORE();
                etharp_request(lw, &target);
                UNLOCK_TCPIP_CORE();
            }
            vTaskDelay(pdMS_TO_TICKS(7));
        }
        vTaskDelay(pdMS_TO_TICKS(250));
    }

    int found = 0;
    LOCK_TCPIP_CORE();
    for (u8_t i = 0; i < ARP_TABLE_SIZE; i++) {
        ip4_addr_t *ip = NULL;
        struct netif *n = NULL;
        struct eth_addr *eth = NULL;
        if (etharp_get_entry(i, &ip, &n, &eth) != ERR_OK || !ip) continue;
        if (ip->addr == 0) continue;
        if (!eth) {
            lanEmit("host ip=%s mac=- state=pending", ip4addr_ntoa(ip));
            continue;
        }
        if (ip->addr == gw) {
            lanEmit("host ip=%s mac=%02X:%02X:%02X:%02X:%02X:%02X role=gateway", ip4addr_ntoa(ip),
                    eth->addr[0], eth->addr[1], eth->addr[2], eth->addr[3], eth->addr[4], eth->addr[5]);
            found++;
            continue;
        }
        lanEmit("host ip=%s mac=%02X:%02X:%02X:%02X:%02X:%02X", ip4addr_ntoa(ip),
                eth->addr[0], eth->addr[1], eth->addr[2], eth->addr[3], eth->addr[4], eth->addr[5]);
        found++;
    }
    UNLOCK_TCPIP_CORE();

    // Touch the gateway so at least the router is resolved even under isolation.
    { WiFiClient probe; probe.connect(WiFi.gatewayIP(), 80, 400); probe.stop(); }
    lanEmit("scan=done hosts=%d", found);
}

void doLeave() {
    LoopPause pause;
    WiFi.disconnect(true);
    WiFi.mode(WIFI_OFF);
    state = LAN_IDLE;
    radio = RADIO_MARAUDER;
    ip[0] = gateway[0] = ssid[0] = 0;
    channel = 0; rssi = 0;
    lanEmit("state=idle radio=marauder");
}

/// Verbs land here. Unknown verbs answer with err= so the app can surface it
/// instead of hanging on a silent channel.
void dispatch(const char *verb, const char *args) {
    if (strcmp(verb, "join") == 0) { doJoin(args); return; }
    if (strcmp(verb, "scan") == 0) { doScan(args); return; }
    if (strcmp(verb, "leave") == 0) { doLeave(); return; }

    if (strcmp(verb, "status") == 0) {
        emitStatus();
        return;
    }
    if (strcmp(verb, "help") == 0) {
        lanEmit("verbs: status help join leave scan discover watch knock csa flood block");
        return;
    }

    lanEmit("err=unsupported verb=%s", verb);
}

}  // namespace

void lanEmit(const char *fmt, ...) {
    char buf[320];
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    tapSendLan(buf);
}

void lanHandle(const char *line) {
    while (*line == ' ') line++;
    if (*line == '\0') return;

    const char *rest = strchr(line, ' ');
    size_t verbLen = rest ? (size_t)(rest - line) : strlen(line);
    char verb[24];
    if (verbLen >= sizeof(verb)) verbLen = sizeof(verb) - 1;
    memcpy(verb, line, verbLen);
    verb[verbLen] = '\0';
    while (rest && *rest == ' ') rest++;

    // Accept both "status" and "lan status" so the app and a human agree.
    if (strcmp(verb, "lan") == 0 && rest && *rest) {
        const char *second = rest;
        const char *sp2 = strchr(second, ' ');
        size_t vlen = sp2 ? (size_t)(sp2 - second) : strlen(second);
        if (vlen >= sizeof(verb)) vlen = sizeof(verb) - 1;
        memcpy(verb, second, vlen);
        verb[vlen] = '\0';
        while (sp2 && *sp2 == ' ') sp2++;
        dispatch(verb, sp2 ? sp2 : "");
        return;
    }

    dispatch(verb, rest ? rest : "");
}
