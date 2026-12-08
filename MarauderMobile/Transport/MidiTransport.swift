//
//  MidiTransport.swift
//  The wired path: class-compliant USB-MIDI over the USB-C cable.
//
//  iOS exposes no serial-port API, but CoreMIDI is public, reliable and hot-plug
//  aware — so the Marauder-S3 bridge firmware presents a USB-MIDI interface and
//  we carry the console as Base64 inside SysEx frames (see MidiFraming).
//

import Foundation
import CoreMIDI
import os

@MainActor
final class MidiTransport: LinkTransport {
    let kind: LinkKind = .usbMIDI

    var onLine: ((String, LinkChannel) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?

    private(set) var isConnected = false
    private(set) var peerDescription = "Scanning for USB device"

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var destination = MIDIEndpointRef()
    private var source = MIDIEndpointRef()
    private var decoder = MidiFraming.Decoder()
    private var pollTask: Task<Void, Never>?
    private let log = Logger(subsystem: "com.dmnurieli.maraudermobile", category: "midi")

    /// Port names we accept as a Marauder bridge, most specific first.
    static let nameHints = ["marauder", "esp32", "s3 bridge"]

    // MARK: Discovery

    struct DiscoveredDevice: Identifiable, Hashable {
        let id: String
        let name: String
        let manufacturer: String?
        let isMarauder: Bool
    }

    static func discoveredDevices() -> [DiscoveredDevice] {
        var out: [DiscoveredDevice] = []
        let count = MIDIGetNumberOfDestinations()
        for i in 0..<count {
            let endpoint = MIDIGetDestination(i)
            guard endpoint != 0 else { continue }
            let name = stringProperty(endpoint, kMIDIPropertyDisplayName)
                ?? stringProperty(endpoint, kMIDIPropertyName)
                ?? "MIDI device"
            let maker = stringProperty(endpoint, kMIDIPropertyManufacturer)
            let haystack = "\(name) \(maker ?? "")".lowercased()
            let match = nameHints.contains { haystack.contains($0) }
            out.append(DiscoveredDevice(id: String(endpoint), name: name,
                                        manufacturer: maker, isMarauder: match))
        }
        return out
    }

    private static func stringProperty(_ object: MIDIObjectRef, _ key: CFString) -> String? {
        var unmanaged: Unmanaged<CFString>?
        let status = MIDIObjectGetStringProperty(object, key, &unmanaged)
        guard status == noErr, let value = unmanaged?.takeRetainedValue() else { return nil }
        let s = value as String
        return s.isEmpty ? nil : s
    }

    // MARK: Lifecycle

    func connect() async {
        disconnect()
        onStatus?(.connecting)

        let clientStatus = MIDIClientCreateWithBlock("Marauder" as CFString, &client) { [weak self] notification in
            guard notification.pointee.messageID == .msgSetupChanged else { return }
            Task { @MainActor [weak self] in
                self?.handleSetupChanged()
            }
        }
        guard clientStatus == noErr else {
            onStatus?(.failed("CoreMIDI client unavailable (\(clientStatus))"))
            return
        }

        let inStatus = MIDIInputPortCreateWithBlock(client, "Marauder in" as CFString, &inputPort) { [weak self] packetList, _ in
            let bytes = Self.flatten(packetList)
            guard !bytes.isEmpty else { return }
            Task { @MainActor [weak self] in
                self?.ingest(bytes)
            }
        }
        let outStatus = MIDIOutputPortCreate(client, "Marauder out" as CFString, &outputPort)
        guard inStatus == noErr, outStatus == noErr else {
            onStatus?(.failed("Could not open MIDI ports"))
            return
        }

        bind()

        // CoreMIDI setup notifications can lag a hot-plug; poll briefly as a belt
        // and braces while we are still unbound.
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !self.isConnected else { return }
                self.bind()
            }
        }
    }

    func disconnect() {
        pollTask?.cancel(); pollTask = nil
        if inputPort != 0, source != 0 { MIDIPortDisconnectSource(inputPort, source) }
        if inputPort != 0 { MIDIPortDispose(inputPort) }
        if outputPort != 0 { MIDIPortDispose(outputPort) }
        if client != 0 { MIDIClientDispose(client) }
        inputPort = 0; outputPort = 0; client = 0
        destination = 0; source = 0
        isConnected = false
        decoder = MidiFraming.Decoder()
        peerDescription = "Scanning for USB device"
    }

    private func handleSetupChanged() {
        guard !isConnected else { return }
        bind()
    }

    /// Find the Marauder MIDI source/sink pair and attach. A USB-MIDI device
    /// normally appears as one destination (to send to) and one source (to hear).
    private func bind() {
        guard client != 0 else { return }
        let destCount = MIDIGetNumberOfDestinations()
        guard destCount > 0 else { return }

        var chosenDest: MIDIEndpointRef = 0
        var chosenScore = -1
        var chosenName: String?

        for i in 0..<destCount {
            let endpoint = MIDIGetDestination(i)
            guard endpoint != 0 else { continue }
            let name = Self.stringProperty(endpoint, kMIDIPropertyDisplayName)
                ?? Self.stringProperty(endpoint, kMIDIPropertyName) ?? "MIDI"
            let haystack = "\(name) \(Self.stringProperty(endpoint, kMIDIPropertyManufacturer) ?? "")".lowercased()
            var score = 0
            if haystack.contains("marauder") { score = 10 }
            else if haystack.contains("esp32") { score = 6 }
            else if haystack.contains("usb midi") { score = 3 }
            if score > chosenScore { chosenScore = score; chosenDest = endpoint; chosenName = name }
        }

        // Without any hint, still accept a single attached MIDI device, because
        // that is almost certainly the cable the user just plugged in.
        if chosenScore <= 0 && destCount == 1 {
            chosenDest = MIDIGetDestination(0)
            chosenName = Self.stringProperty(chosenDest, kMIDIPropertyDisplayName) ?? "USB MIDI"
            chosenScore = 1
        }
        guard chosenScore > 0, chosenDest != 0 else { return }

        // Pair with the matching source by name, else the first source (a USB
        // MIDI gadget's IN and OUT usually share a display name).
        var chosenSource: MIDIEndpointRef = 0
        let sourceCount = MIDIGetNumberOfSources()
        for i in 0..<sourceCount {
            let s = MIDIGetSource(i)
            guard s != 0 else { continue }
            let name = Self.stringProperty(s, kMIDIPropertyDisplayName)
                ?? Self.stringProperty(s, kMIDIPropertyName) ?? ""
            if let wanted = chosenName, name == wanted { chosenSource = s; break }
            if chosenSource == 0 { chosenSource = s }
        }

        guard chosenSource != 0 else {
            onStatus?(.failed("Device found but no MIDI source"))
            return
        }

        let status = MIDIPortConnectSource(inputPort, chosenSource, nil)
        guard status == noErr else {
            onStatus?(.failed("Could not subscribe to device MIDI"))
            return
        }

        destination = chosenDest
        source = chosenSource
        isConnected = true
        peerDescription = "\(chosenName ?? "USB MIDI") · USB-C"
        onStatus?(.ready)
        log.info("MIDI bound to \(chosenName ?? "device", privacy: .public)")
    }

    // MARK: I/O

    func write(_ line: String, channel: LinkChannel) {
        guard isConnected, outputPort != 0, destination != 0 else { return }
        for frame in MidiFraming.frames(for: line, op: MidiFraming.upOp(channel)) {
            sendSysEx(frame)
        }
    }

    private func sendSysEx(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        let capacity = max(512, MemoryLayout<MIDIPacketList>.size + bytes.count)
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: capacity,
            alignment: MemoryLayout<MIDIPacketList>.alignment
        )
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: MIDIPacketList.self)
        var packet = MIDIPacketListInit(list)
        packet = MIDIPacketListAdd(list, capacity, packet, 0, bytes.count, bytes)
        guard packet != nil else { return }
        MIDISend(outputPort, destination, list)
    }

    private func ingest(_ bytes: [UInt8]) {
        for (line, channel) in decoder.ingest(bytes) {
            onLine?(line, channel)
        }
    }

    /// Flattens a MIDIPacketList into one byte stream.
    ///
    /// `MIDIPacket.data` is imported as a fixed 256-byte tuple, but a packet's
    /// real payload can be longer, so we read `length` bytes from the field's
    /// address inside the list rather than reading the tuple.
    private static func flatten(_ packetList: UnsafePointer<MIDIPacketList>) -> [UInt8] {
        var bytes: [UInt8] = []
        let count = Int(packetList.pointee.numPackets)
        guard count > 0 else { return bytes }

        let listOffset = MemoryLayout<MIDIPacketList>.offset(of: \.packet)
            ?? (MemoryLayout<MIDIPacketList>.size - MemoryLayout<MIDIPacket>.size)
        let dataOffset = MemoryLayout<MIDIPacket>.offset(of: \.data)
            ?? (MemoryLayout<MIDIPacket>.size - 256)

        var packetPtr = UnsafeMutablePointer<MIDIPacket>(
            mutating: UnsafeRawPointer(packetList)
                .advanced(by: listOffset)
                .assumingMemoryBound(to: MIDIPacket.self)
        )

        for _ in 0..<count {
            let length = Int(packetPtr.pointee.length)
            if length > 0 {
                let dataPtr = UnsafeRawPointer(packetPtr)
                    .advanced(by: dataOffset)
                    .assumingMemoryBound(to: UInt8.self)
                bytes.append(contentsOf: UnsafeBufferPointer(start: dataPtr, count: length))
            }
            packetPtr = MIDIPacketNext(packetPtr)
        }
        return bytes
    }
}
