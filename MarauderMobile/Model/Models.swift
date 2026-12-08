//
//  Models.swift
//  The data the radio produced, and the state of the link that produced it.
//

import Foundation
import SwiftUI

// MARK: - Console line classification (mirrors rf-core/src/classify.rs)

enum LineKind: String, CaseIterable, Sendable {
    case ap, station, probe, beacon, crash, boot, sysinfo, line

    var label: String {
        switch self {
        case .ap: return "AP"
        case .station: return "STA"
        case .probe: return "PROBE"
        case .beacon: return "BEACON"
        case .crash: return "CRASH"
        case .boot: return "BOOT"
        case .sysinfo: return "SYS"
        case .line: return "LINE"
        }
    }

    var tint: Color {
        switch self {
        case .ap: return Theme.signal
        case .station: return Theme.cyan
        case .probe, .beacon: return Theme.amber
        case .crash: return Theme.danger
        case .boot: return Theme.textDim
        case .sysinfo: return Theme.textFaint
        case .line: return Theme.textDim
        }
    }
}

struct LogEntry: Identifiable, Hashable, Sendable {
    let id = UUID()
    let kind: LineKind
    let text: String
    let at: Date

    var timecode: String { Self.timeFormatter.string(from: at) }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}

// MARK: - Access points / clients

struct AccessPoint: Identifiable, Hashable, Sendable {
    /// `select -a` speaks firmware indices, so `fwIndex` is the one that counts.
    var fwIndex: Int?
    var rssi: Int
    var channel: Int
    var bssid: String
    var essid: String
    var vendor: String?
    var dtype: String
    var lastSeen: Date
    var hits: Int

    var id: String { bssid }
    var hidden: Bool { essid.trimmingCharacters(in: .whitespaces).isEmpty }

    var displayName: String {
        hidden ? "Hidden network" : essid
    }

    /// The index a `select -a` command must use. Firmware index wins; the host
    /// row order is only a fallback and is flagged in the UI with a "~".
    var selectIndex: Int? { fwIndex }

    var band: String {
        if channel <= 14 { return "2.4" }
        if channel >= 32 && channel <= 177 { return "5" }
        return "?"
    }

    var strength: SignalStrength { SignalStrength(rssi: rssi) }
}

struct ClientDevice: Identifiable, Hashable, Sendable {
    var mac: String
    var vendor: String?
    var dtype: String
    var peer: String?
    var isGroup: Bool
    var lastSeen: Date
    var hits: Int

    var id: String { mac }
}

enum SignalStrength: Int, Comparable {
    case none = 0, weak, fair, good, strong

    init(rssi: Int) {
        switch rssi {
        case (-55)...: self = .strong
        case (-67)...: self = .good
        case (-78)...: self = .fair
        default: self = .weak
        }
    }

    static func < (a: SignalStrength, b: SignalStrength) -> Bool { a.rawValue < b.rawValue }

    var bars: Int { rawValue }

    var tint: Color {
        switch self {
        case .strong: return Theme.signal
        case .good: return Theme.signal.opacity(0.85)
        case .fair: return Theme.amber
        case .weak: return Theme.danger
        case .none: return Theme.textFaint
        }
    }
}

// MARK: - Command tracking (mirrors rf-core R1)

enum CommandState: String, Sendable {
    case queued, sent, confirmed, failed, timedOut

    var label: String {
        switch self {
        case .queued: return "QUEUED"
        case .sent: return "SENT"
        case .confirmed: return "CONFIRMED"
        case .failed: return "FAILED"
        case .timedOut: return "TIMED OUT"
        }
    }

    var tint: Color {
        switch self {
        case .queued: return Theme.textFaint
        case .sent: return Theme.amber
        case .confirmed: return Theme.signal
        case .failed, .timedOut: return Theme.danger
        }
    }
}

struct TrackedCommand: Identifiable, Hashable, Sendable {
    let id: UInt64
    var text: String
    var state: CommandState
    var attempts: Int
    var sentAt: Date?
    var confirmedAt: Date?
    /// An operation keeps the board busy and can wedge; it arms the watchdog.
    var isOperation: Bool
}

// MARK: - Link

enum LinkKind: String, CaseIterable, Identifiable, Sendable {
    case usbMIDI, bridge, demo
    var id: String { rawValue }

    var title: String {
        switch self {
        case .usbMIDI: return "USB-C"
        case .bridge: return "Network"
        case .demo: return "Demo"
        }
    }

    var subtitle: String {
        switch self {
        case .usbMIDI: return "Cable to the board"
        case .bridge: return "Wi-Fi / Mac bridge"
        case .demo: return "No hardware"
        }
    }

    var symbol: String {
        switch self {
        case .usbMIDI: return "cable.connector"
        case .bridge: return "wifi"
        case .demo: return "waveform.path.ecg"
        }
    }
}

enum LinkStatus: Equatable, Sendable {
    case idle
    case searching
    case connecting
    case ready
    case failed(String)

    var isReady: Bool { self == .ready }

    var label: String {
        switch self {
        case .idle: return "OFFLINE"
        case .searching: return "SEARCHING"
        case .connecting: return "LINKING"
        case .ready: return "ONLINE"
        case .failed: return "NO LINK"
        }
    }

    var tint: Color {
        switch self {
        case .ready: return Theme.signal
        case .searching, .connecting: return Theme.amber
        case .failed: return Theme.danger
        case .idle: return Theme.textFaint
        }
    }
}

struct HealthSnapshot: Sendable {
    var lastByteAge: TimeInterval = .infinity
    var reconnects: Int = 0
    var recoveries: Int = 0
    var queueDepth: Int = 0
    var bytesIn: Int = 0
    var bytesOut: Int = 0
    var linesIn: Int = 0

    static let empty = HealthSnapshot()
}

// MARK: - Board identity

struct BoardInfo: Sendable, Equatable {
    var firmware: String?
    var version: String?
    var mac: String?
    var device: String?
    var raw: [String] = []

    var isIdentified: Bool { firmware != nil || version != nil }

    var summary: String {
        let fw = firmware ?? "Marauder"
        if let v = version { return "\(fw) · \(v)" }
        return fw
    }
}

// MARK: - CSI radar

struct CSIFrame: Sendable {
    var mac: String
    var rssi: Int
    var channel: Int
    var amplitudes: [Float]
}

struct RadarReadout: Sendable {
    var packets: Int = 0
    var pps: Double = 0
    var rssi: Int = 0
    var channel: Int = 0
    var mac: String = "—"
    var intensity: Double = 0        // 0…1 smoothed motion
    var calibrated: Bool = false
    var calibrationProgress: Double = 0
}
