//
//  Parsing.swift
//  The single place that turns raw serial text into structured radio data.
//
//  Ported 1:1 from rf-core/src/classify.rs and rf-core/src/csi.rs so the iPhone
//  app and the desktop egui app agree on every line, every index and every
//  plain-English device description.
//

import Foundation

struct ParsedLine: Sendable {
    var kind: LineKind
    var raw: String
    /// The `#` the firmware printed for this AP, when it prints one.
    /// `select -a` speaks firmware indices, so this is the index that counts.
    var idx: Int?
    var rssi: Int?
    var channel: Int?
    var bssid: String?
    var essid: String?
    var vendor: String?
    var dtype: String?
    var peer: String?
    var isGroup: Bool

    static func bare(_ kind: LineKind, _ raw: String) -> ParsedLine {
        ParsedLine(kind: kind, raw: raw, idx: nil, rssi: nil, channel: nil,
                   bssid: nil, essid: nil, vendor: nil, dtype: nil, peer: nil,
                   isGroup: false)
    }
}

enum LineParser {

    // MARK: Regexes (same patterns as rf-core)

    private static let apRegex: NSRegularExpression = {
        // Optional leading firmware index, then the RSSI/Ch/BSSID/ESSID body that
        // `recon wifi` and `scanall` print.
        try! NSRegularExpression(
            pattern: #"^(?:(\d+)\s+)?(-?\d+)\s+Ch:\s*(\d+)\s+([0-9a-fA-F:]{17})\s+ESSID:\s*(.*)$"#
        )
    }()

    private static let relRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"^\d+:\s*(sta|ap):\s*([0-9a-fA-F:]{17})\s*->\s*(sta|ap):\s*([0-9a-fA-F:]{17})"#
        )
    }()

    // MARK: MAC facts

    private static func macHex(_ mac: String) -> String {
        mac.filter(\.isHexDigit).uppercased()
    }

    /// Locally-administered (randomized / private) MAC: bit 0x02 of octet 1.
    static func isRandomized(_ mac: String) -> Bool {
        let hex = macHex(mac)
        guard hex.count >= 2, let b = UInt8(hex.prefix(2), radix: 16) else { return false }
        return b & 0x02 != 0
    }

    /// Multicast / broadcast (group) MAC: bit 0x01 of octet 1.
    static func isGroupMac(_ mac: String) -> Bool {
        let hex = macHex(mac)
        guard hex.count >= 2, let b = UInt8(hex.prefix(2), radix: 16) else { return false }
        return b & 0x01 != 0
    }

    /// Deterministic device hints from the network name and vendor.
    static func deviceKind(essid: String, vendor: String?) -> String? {
        let e = essid.lowercased()
        let v = (vendor ?? "").lowercased()
        func any(_ s: String, _ pats: [String]) -> Bool { pats.contains { s.contains($0) } }

        if any(e, ["envy", "officejet", "deskjet", "laserjet", "printer"])
            || any(e, ["canon", "epson", "brother"])
            || (e.hasPrefix("direct-") && e.contains("hp")) {
            return "Printer"
        }
        if any(e, ["refrigerator", "fridge", "oven", "dishwasher", "washer", "dryer", "microwave"])
            || e.contains("lg_") || any(e, ["thermostat", "nest", "ecobee"]) {
            return "Appliance / IoT"
        }
        if any(e, ["roku", "firetv", "fire tv", "chromecast", "bravia", "vizio", "webos", "appletv", "apple tv"])
            || e.contains(" tv") || e.hasSuffix("tv") {
            return "TV / streaming"
        }
        if any(e, ["ring", "wyze", "arlo", "camera", "nestcam"]) { return "Camera" }
        if any(e, ["echo", "alexa", "sonos", "homepod", "googlehome", "google home", "nestaudio"]) {
            return "Smart speaker"
        }
        if any(v, ["hewlett", "hp inc", "canon", "epson", "brother", "lexmark", "zebra"]) {
            return "Printer"
        }
        return nil
    }

    // MARK: Classification

    static func classify(_ line: String, oui: OuiDB = .shared) -> ParsedLine {
        let l = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = l as NSString
        let full = NSRange(location: 0, length: ns.length)

        if let m = apRegex.firstMatch(in: l, range: full) {
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            let idx = group(1).flatMap { Int($0) }
            let rssi = Int(group(2) ?? "") ?? 0
            let channel = Int(group(3) ?? "") ?? 0
            let bssid = group(4) ?? ""
            // `scanall` appends two trailing hex flags after the ESSID
            // ("CafeWifi  31 14"). They are not part of the name.
            var essid = group(5) ?? ""
            essid = essid.replacingOccurrences(
                of: #"\s+[0-9a-fA-F]{2}\s+[0-9a-fA-F]{2}\s*$"#,
                with: "", options: .regularExpression)
            essid = essid.trimmingCharacters(in: .whitespaces)
            let vendor = oui.lookup(bssid)

            let nameClean = essid.trimmingCharacters(in: .whitespaces)
            let hidden = nameClean.isEmpty
                || nameClean.lowercased().hasPrefix(bssid.lowercased())

            var parts: [String] = [hidden ? "Hidden access point" : "Access point"]
            if let kind = deviceKind(essid: essid, vendor: vendor) { parts.append(kind) }
            if let v = vendor { parts.append(v) }
            if isRandomized(bssid) { parts.append("private MAC") }

            var p = ParsedLine.bare(.ap, l)
            p.idx = idx
            p.rssi = rssi
            p.channel = channel
            p.bssid = bssid
            p.essid = essid
            p.vendor = vendor
            p.dtype = parts.joined(separator: " · ")
            return p
        }

        if let m = relRegex.firstMatch(in: l, range: full) {
            func group(_ i: Int) -> String {
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            let aRole = group(1), aMac = group(2), bRole = group(3), bMac = group(4)
            let (devMac, apMac) = aRole == "sta" ? (aMac, bMac) : (bMac, aMac)
            _ = bRole
            let grp = isGroupMac(devMac)
            let dtype: String
            if grp {
                dtype = "Multicast / broadcast (not a single device)"
            } else {
                var parts = ["Client device"]
                if let v = oui.lookup(devMac) { parts.append(v) }
                if isRandomized(devMac) { parts.append("private/randomized MAC (often a phone)") }
                dtype = parts.joined(separator: " · ")
            }
            var p = ParsedLine.bare(.station, l)
            p.bssid = devMac
            p.vendor = grp ? nil : oui.lookup(devMac)
            p.dtype = dtype
            p.peer = apMac
            p.isGroup = grp
            return p
        }

        let lower = l.lowercased()
        let kind: LineKind
        if lower.contains("guru meditation") || lower.contains("rst:")
            || lower.contains("backtrace") || lower.contains("brownout")
            || lower.contains("panic") || lower.contains("abort()") {
            kind = .crash
        } else if lower.contains("sta:") {
            kind = .station
        } else if lower.contains("probe") {
            kind = .probe
        } else if lower.contains("beacon") {
            kind = .beacon
        } else if lower.contains("esp32 marauder") || lower.contains("firmware:")
            || lower.contains("version:") {
            kind = .boot
        } else if lower.contains("sd card") || lower.contains("gps") {
            kind = .sysinfo
        } else {
            kind = .line
        }
        return ParsedLine.bare(kind, l)
    }

    // MARK: Board identity

    /// Pull firmware / version / MAC out of an `info` or boot banner.
    static func boardFacts(from line: String, into info: inout BoardInfo) {
        let lower = line.lowercased()
        info.raw.append(line)
        if info.raw.count > 24 { info.raw.removeFirst(info.raw.count - 24) }

        func value(after key: String) -> String? {
            guard let r = lower.range(of: key) else { return nil }
            let rest = line[r.upperBound...]
            // Strip separators the firmware uses: ":", "=", " - ".
            let cleaned = rest.drop { ":=\t ".contains($0) }
            let token = cleaned.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).first.map(String.init) ?? ""
            let t = token.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : t
        }

        if lower.contains("esp32 marauder") || lower.contains("firmware") {
            if info.firmware == nil, lower.contains("marauder") { info.firmware = "ESP32 Marauder" }
        }
        if let v = value(after: "version") ?? value(after: "firmware version") {
            info.version = String(v.prefix(40))
        }
        if lower.contains("mac") {
            let hex = line.filter(\.isHexDigit)
            if line.range(of: #"([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}"#, options: .regularExpression) != nil,
               let range = line.range(of: #"([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}"#, options: .regularExpression) {
                info.mac = String(line[range])
            }
            _ = hex
        }
        if lower.contains("esp32") {
            info.device = "ESP32"
            if lower.contains("s3") { info.device = "ESP32-S3" }
            else if lower.contains("s2") { info.device = "ESP32-S2" }
            else if lower.contains("c6") { info.device = "ESP32-C6" }
        }
        if info.firmware == nil, lower.contains("esp32 marauder") { info.firmware = "ESP32 Marauder" }
    }

    // MARK: CSI

    /// Parse a `CSI_DATA` line. Field layout mirrors rf-core/src/csi.rs:
    /// id=1, mac=2, rssi=3, channel=16, first-word = second-to-last, data = last.
    static func parseCSI(_ line: String) -> CSIFrame? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("CSI_DATA") else { return nil }
        let fields = splitCSV(trimmed)
        guard fields.count >= 19 else { return nil }

        let mac = fields[2]
        let rssi = Int(fields[3]) ?? 0
        let channel = Int(fields[16]) ?? 0
        let firstWord = Int(fields[fields.count - 2]) ?? 0

        var dataString = fields[fields.count - 1].trimmingCharacters(in: .whitespaces)
        if dataString.hasPrefix("\"") { dataString.removeFirst() }
        if dataString.hasSuffix("\"") { dataString.removeLast() }
        if dataString.hasPrefix("[") { dataString.removeFirst() }
        if dataString.hasSuffix("]") { dataString.removeLast() }

        let values = dataString.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        var pairs = stride(from: 0, to: values.count - 1, by: 2).map { (values[$0], values[$0 + 1]) }
        // `first_word == 1` means the first pair is junk.
        if firstWord == 1 && !pairs.isEmpty { pairs.removeFirst() }

        var amps: [Float] = []
        amps.reserveCapacity(pairs.count)
        for (imag, real) in pairs {
            let a = hypotf(Float(imag), Float(real))
            amps.append(a > 0 ? a : .nan)
        }
        guard amps.filter({ $0.isFinite }).count >= 8 else { return nil }
        return CSIFrame(mac: mac, rssi: rssi, channel: channel, amplitudes: amps)
    }

    /// Splits CSV while respecting a quoted tail field.
    private static func splitCSV(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var inQuotes = false
        for ch in s {
            if ch == "\"" { inQuotes.toggle(); current.append(ch); continue }
            if ch == "," && !inQuotes { out.append(current); current = ""; continue }
            current.append(ch)
        }
        out.append(current)
        return out
    }
}

// MARK: - Motion detection (port of the 8 s baseline + windowed variance idea)

struct MotionDetector {
    private var baseline: [Float] = []
    private var calibrationStart: Date?
    private var window: [[Float]] = []
    private var smoothed: Double = 0
    private var packetTimes: [Date] = []

    let calibrationSeconds: Double = 8
    let windowFrames = 12

    var isCalibrated: Bool { calibrationStart != nil && baseline.count > 0 && Date().timeIntervalSince(calibrationStart!) >= calibrationSeconds }

    var calibrationProgress: Double {
        guard let start = calibrationStart else { return 0 }
        return min(1, Date().timeIntervalSince(start) / calibrationSeconds)
    }

    mutating func ingest(_ frame: CSIFrame, at date: Date = Date()) -> Double {
        if calibrationStart == nil { calibrationStart = date }

        let normalized = normalize(frame.amplitudes)
        packetTimes.append(date)
        packetTimes.removeAll { date.timeIntervalSince($0) > 2 }

        if date.timeIntervalSince(calibrationStart!) < calibrationSeconds || baseline.isEmpty {
            if baseline.isEmpty {
                baseline = normalized
            } else if baseline.count == normalized.count {
                for i in baseline.indices { baseline[i] = (baseline[i] * 0.85) + (normalized[i] * 0.15) }
            }
            smoothed *= 0.8
            return smoothed
        }

        guard normalized.count == baseline.count else { return smoothed }
        window.append(normalized)
        if window.count > windowFrames { window.removeFirst() }

        var total: Double = 0
        var counted = 0
        for i in normalized.indices {
            let base = Double(baseline[i])
            guard base.isFinite, abs(base) > 1e-6 else { continue }
            var mean: Double = 0
            for f in window { mean += Double(f[i]) }
            mean /= Double(window.count)
            let variance = (mean - base) * (mean - base) / (base * base)
            total += variance
            counted += 1
        }
        let raw = counted > 0 ? min(1, sqrt(total / Double(counted)) * 6) : 0
        smoothed = smoothed * 0.72 + raw * 0.28
        return smoothed
    }

    var packetsPerSecond: Double {
        let cutoff = Date().addingTimeInterval(-1)
        return Double(packetTimes.filter { $0 > cutoff }.count)
    }

    private func normalize(_ amps: [Float]) -> [Float] {
        let finite = amps.filter { $0.isFinite }
        guard !finite.isEmpty else { return amps }
        let mean = finite.reduce(0, +) / Float(finite.count)
        guard mean > 0 else { return amps }
        return amps.map { $0.isFinite ? $0 / mean : .nan }
    }
}
