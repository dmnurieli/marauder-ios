// A fake Marauder board on the Mac's MIDI bus, for exercising the USB-MIDI
// transport in the iOS Simulator (the simulator shares the host MIDI system, so
// a virtual source/destination pair looks exactly like a plugged-in device).
//
// Run: swift ios/tools/midi-emulator.swift
import CoreMIDI
import Foundation

let name = "Marauder S3"
var client = MIDIClientRef()
MIDIClientCreateWithBlock("MarauderEmu" as CFString, &client) { _ in }

var destination = MIDIEndpointRef()
var source = MIDIEndpointRef()

func send(_ frame: [UInt8]) {
    guard !frame.isEmpty else { return }
    let capacity = 1024
    let raw = UnsafeMutableRawPointer.allocate(byteCount: capacity,
                                               alignment: MemoryLayout<MIDIPacketList>.alignment)
    defer { raw.deallocate() }
    let list = raw.assumingMemoryBound(to: MIDIPacketList.self)
    var packet = MIDIPacketListInit(list)
    packet = MIDIPacketListAdd(list, capacity, packet, 0, frame.count, frame)
    guard packet != nil else { return }
    MIDIReceived(source, list)
}

func emit(_ line: String) {
    let payload = Array(Data(line.utf8).base64EncodedString().utf8)
    var offset = 0
    repeat {
        let end = min(offset + 180, payload.count)
        let more: UInt8 = end < payload.count ? 0x30 : 0x31
        send([0xF0, 0x7D, 0x02, more] + payload[offset..<end] + [0xF7])
        offset = end
    } while offset < payload.count
}

var pending = ""

MIDIDestinationCreateWithBlock(client, name as CFString, &destination) { packetList, _ in
    let count = Int(packetList.pointee.numPackets)
    guard count > 0 else { return }
    var packet = packetList.pointee.packet
    var bytes: [UInt8] = []
    for _ in 0..<count {
        let length = Int(packet.length)
        withUnsafeBytes(of: packet.data) { raw in
            bytes.append(contentsOf: raw.prefix(min(length, raw.count)))
        }
        packet = MIDIPacketNext(&packet).pointee
    }

    // Decode F0 7D 01 <more> <b64> F7
    var i = 0
    while i < bytes.count {
        guard bytes[i] == 0xF0 else { i += 1; continue }
        var j = i + 1
        while j < bytes.count && bytes[j] != 0xF7 { j += 1 }
        guard j < bytes.count, j > i + 3 else { i = j + 1; continue }
        if bytes[i + 1] == 0x7D && bytes[i + 2] == 0x01 {
            let more = bytes[i + 3]
            pending += String(decoding: bytes[(i + 4)..<j], as: UTF8.self)
            if more == 0x31 {
                if let data = Data(base64Encoded: pending),
                   let text = String(data: data, encoding: .utf8) {
                    handle(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                pending = ""
            }
        }
        i = j + 1
    }
}

MIDISourceCreate(client, name as CFString, &source)

let aps: [(String, String, Int, Int)] = [
    ("Lab-Guest", "F0:9F:C2:1A:44:20", 6, -47),
    ("Demo-NETGEAR", "10:0C:6B:6C:AE:2B", 6, -66),
    ("Demo-Speaker", "5C:AA:FD:98:12:77", 6, -58),
    ("Demo-HP-Print", "3C:52:A1:4B:09:EE", 11, -79),
    ("Marauder-USB", "44:BD:8D:71:A0:2C", 1, -31),
]

func handle(_ cmd: String) {
    FileHandle.standardOutput.write("[emu] <- \(cmd)\n".data(using: .utf8)!)
    emit(cmd)   // the CLI echo the ACK matcher wants
    let verb = cmd.split(separator: " ").first.map(String.init)?.lowercased() ?? ""

    switch verb {
    case "scanall", "recon":
        for (i, ap) in aps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.35 + 0.1) {
                emit("\(i + 1)  \(ap.3) Ch: \(ap.2) \(ap.1) ESSID: \(ap.0)")
            }
        }
    case "list":
        for (i, ap) in aps.enumerated() {
            emit("\(i)  \(ap.3) Ch: \(ap.2) \(ap.1) ESSID: \(ap.0)")
        }
    case "info":
        emit("ESP32 Marauder")
        emit("Version: v1.20.0")
        emit("MAC: 44:BD:8D:71:A0:2C")
        emit("Chip: ESP32-S3")
    case "select":
        emit("Selected AP \(cmd.split(separator: " ").last ?? "?")")
    case "attack":
        emit("Starting attack...")
        emit("Attack frames sent: 64")
    case "evilportal":
        emit("Starting Evil Portal...")
    case "stopscan":
        emit("Stopping scan...")
    default:
        break
    }
}

DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
    emit("")
    emit("ESP32 Marauder")
    emit("Firmware: multiboardS3")
    emit("Version: v1.20.0 (20261028)")
    emit("Chip: ESP32-S3  MAC: 44:BD:8D:71:A0:2C")
    emit("")
    emit("Ready.")
}

print("[emu] virtual board '\(name)' published; ctrl-c to stop")
RunLoop.main.run()
