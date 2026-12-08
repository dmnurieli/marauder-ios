//
//  MarauderEngine.swift
//  The one place that owns the link, the command queue and the parsed radio data.
//
//  It mirrors rf-core's reliability model:
//   • every command is tracked (Queued → Sent → Confirmed / Failed / Timed out),
//   • confirmation comes from the inbound stream, never from "we wrote bytes",
//   • unconfirmed commands are retried with 400 / 800 / 1600 ms backoff,
//   • commands are sent one at a time, in order, so a retry cannot reorder them,
//   • a stall watchdog notices an operation that went quiet and says so.
//

import Foundation
import Observation

@MainActor
@Observable
final class MarauderEngine {

    // MARK: Observed state

    private(set) var status: LinkStatus = .idle
    private(set) var linkKind: LinkKind?
    private(set) var peer = "—"
    private(set) var health = HealthSnapshot.empty
    private(set) var board = BoardInfo()

    private(set) var accessPoints: [AccessPoint] = []
    private(set) var clients: [ClientDevice] = []
    private(set) var log: [LogEntry] = []
    private(set) var commands: [TrackedCommand] = []

    private(set) var radar = RadarReadout()
    /// Raw LAN-channel lines (wave 0: surfaced by the LAN console; later parsed).
    private(set) var lanLines: [String] = []
    private(set) var lastBoardLine: String?

    /// Set when an operation has been quiet for longer than the stall window.
    private(set) var stalled = false
    private(set) var recoveries = 0

    // MARK: Target / gating

    var targetBSSID: String?
    /// OFF by default. Nothing transmit-shaped leaves the app while this is off.
    var authorized = false
    /// Off by default: a scan can legitimately be quiet while it hops channels.
    var autoRecover = false
    var stallTimeout: TimeInterval = 15

    // MARK: Internals

    @ObservationIgnored private var transport: LinkTransport?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var simTask: Task<Void, Never>?
    @ObservationIgnored private var detector = MotionDetector()

    @ObservationIgnored private var queue: [TrackedCommand] = []
    @ObservationIgnored private var inflight: TrackedCommand?
    @ObservationIgnored private var inflightAttempt = 0
    @ObservationIgnored private var inflightTask: Task<Void, Never>?
    @ObservationIgnored private var lastByteAt: Date?
    @ObservationIgnored private var recentLineTimes: [Date] = []
    @ObservationIgnored private var activeOperation: String?
    @ObservationIgnored private var nextCommandID: UInt64 = 1
    @ObservationIgnored private var isDemo = false
    /// A freshly attached board may still be booting; nothing is written until it
    /// has said something (or the grace timer expires), so the first taps are not
    /// burned on a CLI that is not listening yet.
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var readyTimer: Task<Void, Never>?

    private static let maxLogLines = 3000

    // MARK: Derived

    var isConnected: Bool { status == .ready }
    var targetAP: AccessPoint? { accessPoints.first { $0.bssid == targetBSSID } }
    var queueDepth: Int { queue.count + (inflight == nil ? 0 : 1) }
    var latestCommand: TrackedCommand? { commands.last }
    var boardLineRate: Int { recentLineTimes.count }

    var selectedIndex: Int? { targetAP?.fwIndex }

    var scanActive: Bool { activeOperation != nil }

    var sortedAccessPoints: [AccessPoint] {
        accessPoints.sorted { lhs, rhs in
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            return lhs.essid.localizedCaseInsensitiveCompare(rhs.essid) == .orderedAscending
        }
    }

    // MARK: Connect / disconnect

    func connect(_ kind: LinkKind, bridgeURL: URL? = nil) async {
        disconnect()

        let transport: LinkTransport
        switch kind {
        case .usbMIDI:
            transport = MidiTransport()
        case .bridge:
            guard let url = bridgeURL else {
                status = .failed("No bridge address")
                return
            }
            transport = WebSocketTransport(url: url)
        case .demo:
            transport = DemoTransport()
        }

        self.transport = transport
        self.isDemo = (kind == .demo)
        self.linkKind = kind
        self.status = .searching

        transport.onStatus = { [weak self] newStatus in
            guard let self else { return }
            switch newStatus {
            case .ready:
                self.peer = transport.peerDescription
                self.status = self.ready ? .ready : .connecting
            default:
                self.status = newStatus
            }
        }
        transport.onLine = { [weak self] line, channel in
            guard let self else { return }
            switch channel {
            case .marauder: self.ingest(line: line)
            case .lan: self.ingestLan(line)
            }
        }

        await transport.connect()
        peer = transport.peerDescription

        if transport.isConnected {
            // Provoke a prompt so an already-running board answers immediately,
            // and stop waiting after a grace period either way.
            transport.write("")
            readyTimer?.cancel()
            readyTimer = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled else { return }
                self.markReady()
            }
            startTicker()
            if isDemo {
                // A demo link should feel alive on open; `scanall` is receive-only.
                Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    guard let self, self.isDemo else { return }
                    self.send("scanall")
                }
            }
        }
    }

    func disconnect() {
        ticker?.cancel(); ticker = nil
        simTask?.cancel(); simTask = nil
        inflightTask?.cancel(); inflightTask = nil
        queue.removeAll()
        inflight = nil
        activeOperation = nil
        transport?.disconnect()
        transport = nil
        status = .idle
        linkKind = nil
        peer = "—"
        isDemo = false
        ready = false
        readyTimer?.cancel(); readyTimer = nil
        lastByteAt = nil
        stalled = false
        health = .empty
    }

    // MARK: Inbound

    private func ingestLan(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lastByteAt = Date()
        lanLines.append(trimmed)
        if lanLines.count > 500 { lanLines.removeFirst(lanLines.count - 500) }
    }

    /// Send on the LAN channel. Never mixed with console traffic.
    func sendLan(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let transport, transport.isConnected else { return }
        transport.write(clean, channel: .lan)
    }

    private func ingest(line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        lastByteAt = Date()
        let now = Date()
        recentLineTimes.append(now)
        if recentLineTimes.count > 60 { recentLineTimes.removeFirst(recentLineTimes.count - 60) }
        health.bytesIn += trimmed.utf8.count + 2
        health.linesIn += 1
        if stalled, !trimmed.isEmpty { stalled = false }

        guard !trimmed.isEmpty else { return }
        lastBoardLine = trimmed

        // CSI frames feed the radar, not the log.
        if trimmed.hasPrefix("CSI_DATA") {
            if let frame = LineParser.parseCSI(trimmed) {
                let intensity = detector.ingest(frame, at: now)
                radar.packets += 1
                radar.rssi = frame.rssi
                radar.channel = frame.channel
                radar.mac = frame.mac
                radar.intensity = intensity
                radar.calibrated = detector.isCalibrated
                radar.calibrationProgress = detector.calibrationProgress
                radar.pps = detector.packetsPerSecond
            }
            return
        }

        if !ready { markReady() }

        let parsed = LineParser.classify(trimmed)
        LineParser.boardFacts(from: trimmed, into: &board)
        appendLog(parsed)

        switch parsed.kind {
        case .ap:
            upsertAP(parsed, at: now)
        case .station:
            upsertClient(parsed, at: now)
        default:
            break
        }

        // Confirmation evidence for the command currently awaiting an answer.
        if let pending = inflight, CommandCatalog.confirms(pending.text, with: trimmed) {
            completeInflight(.confirmed)
        }
    }

    private func appendLog(_ parsed: ParsedLine) {
        log.append(LogEntry(kind: parsed.kind, text: parsed.raw, at: Date()))
        if log.count > Self.maxLogLines { log.removeFirst(log.count - Self.maxLogLines) }
    }

    private func upsertAP(_ p: ParsedLine, at date: Date) {
        guard let bssid = p.bssid, !bssid.isEmpty else { return }
        if let i = accessPoints.firstIndex(where: { $0.bssid == bssid }) {
            accessPoints[i].rssi = p.rssi ?? accessPoints[i].rssi
            accessPoints[i].channel = p.channel ?? accessPoints[i].channel
            if let e = p.essid, !e.isEmpty { accessPoints[i].essid = e }
            if let idx = p.idx { accessPoints[i].fwIndex = idx }
            accessPoints[i].vendor = p.vendor ?? accessPoints[i].vendor
            accessPoints[i].dtype = p.dtype ?? accessPoints[i].dtype
            accessPoints[i].lastSeen = date
            accessPoints[i].hits += 1
        } else {
            accessPoints.append(AccessPoint(
                fwIndex: p.idx,
                rssi: p.rssi ?? -100,
                channel: p.channel ?? 0,
                bssid: bssid,
                essid: p.essid ?? "",
                vendor: p.vendor,
                dtype: p.dtype ?? "Access point",
                lastSeen: date,
                hits: 1
            ))
            if accessPoints.count > 500 {
                accessPoints.sort { $0.lastSeen > $1.lastSeen }
                accessPoints.removeLast(accessPoints.count - 500)
            }
        }
    }

    private func upsertClient(_ p: ParsedLine, at date: Date) {
        guard let mac = p.bssid, !mac.isEmpty else { return }
        if let i = clients.firstIndex(where: { $0.mac == mac }) {
            clients[i].peer = p.peer ?? clients[i].peer
            clients[i].dtype = p.dtype ?? clients[i].dtype
            clients[i].lastSeen = date
            clients[i].hits += 1
        } else {
            clients.append(ClientDevice(
                mac: mac,
                vendor: p.vendor,
                dtype: p.dtype ?? "Client device",
                peer: p.peer,
                isGroup: p.isGroup,
                lastSeen: date,
                hits: 1
            ))
            if clients.count > 400 {
                clients.sort { $0.lastSeen > $1.lastSeen }
                clients.removeLast(clients.count - 400)
            }
        }
    }

    // MARK: Outbound

    /// Queue a command. Nothing is written until the queue reaches it, and every
    /// command is tracked until the board acknowledges it or the retries run out.
    func send(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var cmd = TrackedCommand(
            id: nextCommandID,
            text: clean,
            state: .queued,
            attempts: 0,
            sentAt: nil,
            confirmedAt: nil,
            isOperation: CommandCatalog.isOperation(clean)
        )
        nextCommandID += 1
        commands.append(cmd)
        if commands.count > 40 { commands.removeFirst(commands.count - 40) }
        queue.append(cmd)
        health.queueDepth = queueDepth
        pump()
        _ = cmd
    }

    private func markReady() {
        ready = true
        readyTimer?.cancel(); readyTimer = nil
        if status == .connecting || status == .searching { status = .ready }
        pump()
    }

    private func pump() {
        guard ready else { return }
        guard inflight == nil, let transport, transport.isConnected else { return }
        guard !queue.isEmpty else { health.queueDepth = 0; return }

        var cmd = queue.removeFirst()
        inflight = cmd
        inflightAttempt = 1
        cmd.state = .sent
        cmd.attempts = 1
        cmd.sentAt = Date()
        inflight = cmd
        updateCommand(cmd)
        health.queueDepth = queueDepth

        transport.write(cmd.text)
        health.bytesOut += cmd.text.utf8.count + 2

        if cmd.isOperation {
            activeOperation = cmd.text
            stalled = false
        }
        if CommandCatalog.clearsOperation(cmd.text) {
            activeOperation = nil
            stalled = false
        }

        scheduleInflightTimeout(attempt: 1)
    }

    private func scheduleInflightTimeout(attempt: Int) {
        inflightTask?.cancel()
        let window = 0.4 * pow(2, Double(attempt - 1))
        inflightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(window * 1_000_000_000))
            guard !Task.isCancelled, let self, self.inflight != nil else { return }
            self.handleInflightTimeout()
        }
    }

    private func handleInflightTimeout() {
        guard var cmd = inflight else { return }
        if inflightAttempt < 3 {
            inflightAttempt += 1
            cmd.attempts = inflightAttempt
            cmd.state = .sent
            cmd.sentAt = Date()
            inflight = cmd
            updateCommand(cmd)
            transport?.write(cmd.text)
            health.bytesOut += cmd.text.utf8.count + 2
            scheduleInflightTimeout(attempt: inflightAttempt)
        } else {
            completeInflight(.timedOut)
        }
    }

    private func completeInflight(_ state: CommandState) {
        guard var cmd = inflight else { return }
        inflightTask?.cancel(); inflightTask = nil
        cmd.state = state
        if state == .confirmed { cmd.confirmedAt = Date() }
        updateCommand(cmd)
        inflight = nil
        inflightAttempt = 0
        health.queueDepth = queueDepth
        if state != .confirmed { Haptics.warning() }
        pump()
    }

    private func updateCommand(_ cmd: TrackedCommand) {
        if let i = commands.firstIndex(where: { $0.id == cmd.id }) {
            commands[i] = cmd
        }
    }

    // MARK: Targeting

    /// The index handed to `select -a`. Firmware indices win; when the build
    /// does not print one, the host row order is used and marked with "~".
    func indexLabel(for ap: AccessPoint) -> String? {
        if let idx = ap.fwIndex { return "\(idx)" }
        guard let row = sortedAccessPoints.firstIndex(where: { $0.bssid == ap.bssid }) else { return nil }
        return "~\(row)"
    }

    func select(_ ap: AccessPoint?) {
        targetBSSID = ap?.bssid
    }

    func toggleTarget(_ ap: AccessPoint) {
        if targetBSSID == ap.bssid {
            targetBSSID = nil
            return
        }
        targetBSSID = ap.bssid
        // Tell the firmware which AP the attack means. Passive command.
        if let idx = targetIndex(for: ap) { send("select -a \(idx)") }
    }

    /// Numeric index for `select -a`: the firmware index when printed, else the
    /// host row order (the only thing left to try on builds that print none).
    func targetIndex(for ap: AccessPoint) -> Int? {
        if let idx = ap.fwIndex { return idx }
        return sortedAccessPoints.firstIndex(where: { $0.bssid == ap.bssid })
    }

    /// Stop everything the board is doing. Always allowed, never transmit.
    func stopScan() {
        send("stopscan")
        activeOperation = nil
    }

    func clearTargets() {
        accessPoints.removeAll()
        clients.removeAll()
        targetBSSID = nil
    }

    // MARK: Ticker

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        let now = Date()
        if let last = lastByteAt {
            health.lastByteAge = now.timeIntervalSince(last)
        } else {
            health.lastByteAge = .infinity
        }
        recentLineTimes.removeAll { now.timeIntervalSince($0) > 5 }
        health.queueDepth = queueDepth

        if linkKind == .demo {
            radar.pps = detector.packetsPerSecond
        }

        // Stall watchdog: an operation that has gone quiet. USB stays up when the
        // firmware wedges, so silence — not disconnect — is the signal.
        if let op = activeOperation, health.lastByteAge > stallTimeout, !stalled {
            stalled = true
            status = .ready
            Haptics.warning()
            if autoRecover {
                recoveries += 1
                health.recoveries = recoveries
                activeOperation = nil
                send("reboot")
            }
            _ = op
        }
    }

    // MARK: CSI simulation

    func setRadarSimulation(_ on: Bool) {
        simTask?.cancel(); simTask = nil
        guard on else {
            detector = MotionDetector()
            radar = RadarReadout()
            return
        }
        detector = MotionDetector()
        radar = RadarReadout()
        simTask = Task { @MainActor [weak self] in
            var t = 0.0
            var phase: Double = 0     // 0 = quiet, 1 = walking
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)   // ~12.5 fps
                guard let self else { return }
                t += 0.08
                // 8 s of quiet calibration, then a walker, then rest again.
                let cycle = t.truncatingRemainder(dividingBy: 26)
                phase = (cycle > 10 && cycle < 19) ? 1 : 0

                var amps: [Float] = []
                amps.reserveCapacity(64)
                for k in 0..<64 {
                    let base = 12 + 9 * sin(Double(k) * 0.31)
                    let noise = Double.random(in: -1.4...1.4)
                    let motion = phase * 7 * sin(Double(k) * 0.9 + t * 3.1)
                    amps.append(Float(max(0.6, base + noise + motion)))
                }
                let frame = CSIFrame(mac: "44:BD:8D:71:A0:2C",
                                     rssi: Int(-42 + (phase > 0 ? Int.random(in: -6...2) : 0)),
                                     channel: 6, amplitudes: amps)
                let intensity = self.detector.ingest(frame, at: Date())
                self.radar.packets += 1
                self.radar.rssi = frame.rssi
                self.radar.channel = frame.channel
                self.radar.mac = frame.mac
                self.radar.intensity = intensity
                self.radar.calibrated = self.detector.isCalibrated
                self.radar.calibrationProgress = self.detector.calibrationProgress
                self.radar.pps = self.detector.packetsPerSecond
            }
        }
    }

    var isSimulatingRadar: Bool { simTask != nil }

    // MARK: Health helpers

    func sendReboot() {
        send("reboot")
    }

    func clearLog() {
        log.removeAll()
    }

    func requestInfo() {
        send("info")
    }
}
