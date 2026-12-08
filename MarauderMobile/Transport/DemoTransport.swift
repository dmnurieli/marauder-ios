//
//  DemoTransport.swift
//  A synthetic ESP32-S3 so the whole app can be used, reviewed and screenshotted
//  with no hardware attached. It speaks the same lines the real firmware prints,
//  including firmware indices on AP rows — which is what `select -a` expects.
//

import Foundation

@MainActor
final class DemoTransport: LinkTransport {
    let kind: LinkKind = .demo
    var onLine: ((String, LinkChannel) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?

    private(set) var isConnected = false
    private(set) var peerDescription = "Marauder S3 (simulated)"

    private var scanning = false
    private var scanTask: Task<Void, Never>?
    private var nextIndex = 0
    private var selected: Int?

    // Synthetic bench only — obviously fake SSIDs; never paste a live scan here.
    private struct MockAP {
        let essid: String
        let bssid: String
        let channel: Int
        var rssi: Int
    }

    private var aps: [MockAP] = [
        .init(essid: "Lab-Guest", bssid: "F0:9F:C2:1A:44:20", channel: 6, rssi: -47),
        .init(essid: "Lab-5G", bssid: "F0:9F:C2:1A:44:23", channel: 44, rssi: -55),
        .init(essid: "Marauder-Test", bssid: "44:BD:8D:71:A0:2D", channel: 1, rssi: -33),
        .init(essid: "Demo-NETGEAR", bssid: "10:0C:6B:6C:AE:2B", channel: 6, rssi: -71),
        .init(essid: "Demo-Fios", bssid: "C4:04:15:7A:2C:10", channel: 1, rssi: -63),
        .init(essid: "Demo-Speaker", bssid: "5C:AA:FD:98:12:77", channel: 6, rssi: -59),
        .init(essid: "Demo-DIRECT-TV", bssid: "B0:FC:36:81:2C:44", channel: 6, rssi: -67),
        .init(essid: "Demo-HP-Print", bssid: "3C:52:A1:4B:09:EE", channel: 11, rssi: -80),
        .init(essid: "Demo-Doorbell", bssid: "54:B2:7B:11:88:2B", channel: 1, rssi: -73),
        .init(essid: "xfinitywifi", bssid: "E4:F4:C6:22:9A:01", channel: 11, rssi: -76),
        .init(essid: "", bssid: "84:70:D7:E1:4A:A4", channel: 6, rssi: -83),
        .init(essid: "Demo-TPLINK", bssid: "50:C7:BF:2D:41:AA", channel: 3, rssi: -69),
        .init(essid: "Demo-ATT-Guest", bssid: "A0:40:A0:4F:2A:60", channel: 9, rssi: -78),
        .init(essid: "eduroam", bssid: "00:1B:63:84:45:E6", channel: 11, rssi: -86),
    ]

    private struct MockClient {
        let mac: String
        let ap: String
    }

    private let clients: [MockClient] = [
        .init(mac: "F0:18:98:2C:11:04", ap: "F0:9F:C2:1A:44:20"),
        .init(mac: "C8:BA:94:77:31:AE", ap: "F0:9F:C2:1A:44:23"),
        .init(mac: "9C:35:EB:4D:02:19", ap: "10:0C:6B:6C:AE:2B"),
        .init(mac: "3C:22:FB:90:12:6E", ap: "5C:AA:FD:98:12:77"),
        .init(mac: "EC:1F:72:8A:44:31", ap: "F0:9F:C2:1A:44:20"),
    ]

    // MARK: Lifecycle

    func connect() async {
        onStatus?(.connecting)
        try? await Task.sleep(nanoseconds: 700_000_000)
        isConnected = true
        onStatus?(.ready)
        bootBanner()
    }

    func disconnect() {
        scanTask?.cancel(); scanTask = nil
        scanning = false
        isConnected = false
    }

    private func emit(_ line: String, after delay: UInt64 = 60_000_000) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, self.isConnected else { return }
            self.onLine?(line, .marauder)
        }
    }

    private func emitLan(_ line: String, after delay: UInt64 = 40_000_000) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard let self, self.isConnected else { return }
            self.onLine?(line, .lan)
        }
    }

    private func bootBanner() {
        let lines = [
            "",
            "ESP32 Marauder",
            "Firmware: multiboardS3",
            "Version: v1.20.0 (20261028)",
            "Chip: ESP32-S3  MAC: 44:BD:8D:71:A0:2C",
            "SD card: mounted",
            "",
            "Ready.",
        ]
        for (i, line) in lines.enumerated() {
            emit(line, after: UInt64(i) * 90_000_000 + 60_000_000)
        }
    }

    // MARK: Command handling

    func write(_ line: String, channel: LinkChannel) {
        if channel == .lan {
            emitLan(handleLan(line))
            return
        }
        let cmd = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        emit(cmd, after: 20_000_000)          // the CLI echo the ACK matcher expects

        let verb = cmd.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        switch verb {
        case "scanall":
            startScan(mode: .scanAll)
        case "recon":
            startScan(mode: .recon)
        case "sniffbeacon":
            startScan(mode: .beacon)
        case "sniffprobe":
            startScan(mode: .probe)
        case "sniffpmkid":
            startScan(mode: .pmkid)
        case "stopscan", "stop":
            stopScan()
        case "list":
            emit("", after: 40_000_000)
            emit("Scan results:", after: 60_000_000)
            for (i, ap) in aps.sorted(by: { $0.rssi > $1.rssi }).enumerated() {
                emit("\(i)  \(ap.rssi) Ch: \(ap.channel) \(ap.bssid) ESSID: \(ap.essid)",
                     after: UInt64(90_000_000 + i * 25_000_000))
            }
            emit("", after: 500_000_000)
        case "info":
            emit("ESP32 Marauder", after: 80_000_000)
            emit("Version: v1.20.0", after: 120_000_000)
            emit("MAC: 44:BD:8D:71:A0:2C", after: 160_000_000)
            emit("Chip: ESP32-S3  Flash: 16MB  PSRAM: 8MB", after: 200_000_000)
        case "select":
            if cmd.contains("-f") {
                selected = nil
                emit("Selection cleared", after: 90_000_000)
            } else if let idx = Int(cmd.split(separator: " ").last ?? "") {
                selected = idx
                let ap = aps.sorted(by: { $0.rssi > $1.rssi })[safe: idx]
                emit("Selected AP \(idx) \(ap?.essid ?? "")", after: 90_000_000)
            }
        case "attack":
            attack(cmd)
        case "evilportal":
            emit("Starting Evil Portal...", after: 120_000_000)
            emit("Evil Portal: SSID FreeWiFi  IP 192.168.4.1", after: 420_000_000)
        case "help":
            emit("Available commands:", after: 90_000_000)
            emit("scanall  recon  sniffbeacon  sniffprobe  sniffpmkid", after: 130_000_000)
            emit("list  info  select  stopscan  attack  evilportal  reboot", after: 170_000_000)
        case "reboot":
            emit("Rebooting...", after: 100_000_000)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                self?.bootBanner()
            }
        case "settings":
            emit("SSID: Marauder", after: 80_000_000)
            emit("Channel: 1  Force PMKID: off  Save to SD: on", after: 130_000_000)
        default:
            emit("", after: 60_000_000)
        }
    }

    /// Minimal LAN model so the tab is explorable without a board.
    private func handleLan(_ line: String) -> String {
        let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ").map(String.init)
        switch parts.dropFirst().first {
        case "status": return "mode=marauder state=idle radio=sta demo=1"
        case "join": return "state=ip ip=192.168.1.77 gw=192.168.1.1 ch=6 rssi=-48"
        case "scan": return "host ip=192.168.1.10 mac=3C:22:FB:90:12:6E vendor=Apple"
        case "knock": return "knock mac=\(parts.last ?? "?") sent=5"
        default: return "err=unsupported"
        }
    }

    private func attack(_ cmd: String) {
        let kind = cmd.lowercased()
        if kind.contains("deauth") {
            emit("Starting deauth attack...", after: 150_000_000)
            for i in 0..<6 {
                emit("Deauth sent to \(aps[safe: selected ?? 0]?.bssid ?? "FF:FF:FF:FF:FF:FF")",
                     after: UInt64(500_000_000 + i * 220_000_000))
            }
        } else if kind.contains("rickroll") {
            emit("Starting Rickroll attack...", after: 150_000_000)
            for line in ["Never gonna give you up", "Never gonna let you down",
                         "Never gonna run around", "And desert you"] {
                emit("Beacon: \(line)", after: 500_000_000)
            }
        } else if kind.contains("beacon") {
            emit("Starting beacon spam...", after: 150_000_000)
            emit("Beacon sent: 120 frames", after: 800_000_000)
        } else if kind.contains("probe") {
            emit("Starting probe flood...", after: 150_000_000)
            emit("Probe sent: 240 frames", after: 800_000_000)
        } else {
            emit("Starting attack...", after: 150_000_000)
        }
    }

    // MARK: Streaming

    private enum ScanMode { case scanAll, recon, beacon, probe, pmkid }

    private func startScan(mode: ScanMode) {
        scanTask?.cancel()
        scanning = true
        nextIndex = 0

        scanTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var tick = 0
            while !Task.isCancelled {
                guard self.scanning else { return }
                switch mode {
                case .scanAll, .recon, .beacon:
                    let ordered = self.aps.sorted { $0.rssi > $1.rssi }
                    let ap = ordered[tick % ordered.count]
                    self.nextIndex += 1
                    let jitter = Int.random(in: -3...3)
                    let rssi = min(-30, max(-92, ap.rssi + jitter))
                    if let i = self.aps.firstIndex(where: { $0.bssid == ap.bssid }) {
                        self.aps[i].rssi = rssi
                    }
                    self.onLine?("\(self.nextIndex)  \(rssi) Ch: \(ap.channel) \(ap.bssid) ESSID: \(ap.essid)", .marauder)
                    if mode == .recon, tick % 4 == 1 {
                        let mac = String(format: "%02X:%02X:%02X:%02X:%02X:%02X",
                                         Int.random(in: 0...255), Int.random(in: 0...255),
                                         Int.random(in: 0...255), Int.random(in: 0...255),
                                         Int.random(in: 0...255), Int.random(in: 0...255))
                        self.onLine?("probe: \(mac) ESSID: \(ap.essid)", .marauder)
                    }
                    if tick % 6 == 3, let client = self.clients.randomElement() {
                        self.onLine?("\(tick): sta: \(client.mac) -> ap: \(client.ap)", .marauder)
                    }
                case .probe:
                    let mac = String(format: "%02X:%02X:%02X:%02X:%02X:%02X",
                                     Int.random(in: 0...255), Int.random(in: 0...255),
                                     Int.random(in: 0...255), Int.random(in: 0...255),
                                     Int.random(in: 0...255), Int.random(in: 0...255))
                    self.onLine?("probe: \(mac) ESSID: \(self.aps.randomElement()?.essid ?? "")", .marauder)
                case .pmkid:
                    self.onLine?("EAPOL: \(self.aps.randomElement()?.bssid ?? "") PMKID captured", .marauder)
                }
                tick += 1
                try? await Task.sleep(nanoseconds: 240_000_000)
            }
        }
    }

    private func stopScan() {
        scanning = false
        scanTask?.cancel(); scanTask = nil
        emit("Stopping scan...", after: 60_000_000)
        emit("", after: 220_000_000)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
