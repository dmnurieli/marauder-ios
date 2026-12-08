//
//  LinkTransport.swift
//  One interface for every way the app can reach a board.
//
//  Why three transports: iOS gives an app no way to open a USB CDC serial port
//  (`/dev/cu.*` is a macOS-only luxury). The board therefore has to speak
//  something iOS already has a driver for. The wired path uses class-compliant
//  USB-MIDI (CoreMIDI is public API and hot-plug is solid), the network path
//  speaks WebSocket to a bridge, and Demo synthesises a board so the whole app
//  can be exercised and reviewed without hardware.
//

import Foundation

/// Two logical channels share one cable: the Marauder console and the LAN engine.
/// Keeping them apart is what stops a LAN reply being parsed as a scan result.
enum LinkChannel: String, Sendable {
    case marauder
    case lan
}

@MainActor
protocol LinkTransport: AnyObject {
    var kind: LinkKind { get }
    /// Human-readable description of the concrete peer, e.g. "Marauder S3 · USB".
    var peerDescription: String { get }
    var isConnected: Bool { get }

    var onLine: ((String, LinkChannel) -> Void)? { get set }
    var onStatus: ((LinkStatus) -> Void)? { get set }

    func connect() async
    func disconnect()
    func write(_ line: String, channel: LinkChannel)
}

extension LinkTransport {
    /// Marauder is the default channel; only the LAN tab passes `.lan`.
    func write(_ line: String) { write(line, channel: .marauder) }
}

enum TransportError: LocalizedError {
    case notFound
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .notFound: return "No Marauder bridge found"
        case .unavailable(let why): return why
        }
    }
}

// MARK: - USB-C MIDI framing
//
// A SysEx frame carries Base64 so any UTF-8 (SSIDs, file paths) survives the
// 7-bit-only SysEx data space. 0x7D is the MIDI "non-commercial" manufacturer
// id, so no real synth on the bus will claim these frames.
//
//   F0 7D <op> <more> <base64 chunk> F7
//
// op   : 0x01 = app → board, 0x02 = board → app
// more : "0" = more frames follow for this line, "1" = final frame
//
// A long line is split into several frames; the receiver concatenates the Base64
// chunks and decodes once it sees `more == "1"`.
//
enum MidiFraming {
    static let start: UInt8 = 0xF0
    static let end: UInt8 = 0xF7
    static let manufacturer: UInt8 = 0x7D
    static let uplinkOp: UInt8 = 0x01
    static let downlinkOp: UInt8 = 0x02
    static let lanUpOp: UInt8 = 0x03
    static let lanDownOp: UInt8 = 0x04

    static func upOp(_ channel: LinkChannel) -> UInt8 {
        channel == .lan ? lanUpOp : uplinkOp
    }

    /// Either direction maps to the same channel, so the decoder is reusable for
    /// loopback tests as well as real downlink traffic.
    static func channel(forOp op: UInt8) -> LinkChannel? {
        switch op {
        case uplinkOp, downlinkOp: return .marauder
        case lanUpOp, lanDownOp: return .lan
        default: return nil
        }
    }
    static let chunkSize = 180

    static func frames(for text: String, op: UInt8 = uplinkOp) -> [[UInt8]] {
        let payload = Array(Data(text.utf8).base64EncodedString().utf8)
        var out: [[UInt8]] = []
        var offset = 0
        repeat {
            let end = min(offset + chunkSize, payload.count)
            let slice = payload[offset..<end]
            let more: UInt8 = end < payload.count ? 0x30 : 0x31   // "0" / "1"
            out.append([start, manufacturer, op, more] + slice + [MidiFraming.end])
            offset = end
        } while offset < payload.count
        return out
    }

    /// Incremental decoder: feed it bytes, get back complete (line, channel) pairs.
    struct Decoder {
        private var buffer = Data()
        private var pending = [UInt8: String]()   // op -> accumulated base64

        mutating func ingest(_ bytes: [UInt8]) -> [(String, LinkChannel)] {
            buffer.append(contentsOf: bytes)
            var lines: [(String, LinkChannel)] = []

            while let startIndex = buffer.firstIndex(of: MidiFraming.start) {
                guard let endIndex = buffer[startIndex...].firstIndex(of: MidiFraming.end) else {
                    // Keep the partial frame, drop anything before it.
                    buffer = buffer.subdata(in: startIndex..<buffer.endIndex)
                    return lines
                }
                let frame = [UInt8](buffer[buffer.index(after: startIndex)..<endIndex])
                buffer = buffer.subdata(in: buffer.index(after: endIndex)..<buffer.endIndex)

                guard frame.count >= 3, frame[0] == MidiFraming.manufacturer else { continue }
                let op = frame[1]
                let more = frame[2]
                let chunk = String(decoding: frame.dropFirst(3), as: UTF8.self)
                let accumulated = (pending[op] ?? "") + chunk

                if more == 0x31 {   // "1" — final
                    pending[op] = ""
                    guard let channel = channel(forOp: op),
                          let data = Data(base64Encoded: accumulated),
                          let text = String(data: data, encoding: .utf8) else { continue }
                    lines.append(contentsOf: text
                        .split(whereSeparator: \.isNewline)
                        .map { (String($0), channel) })
                } else {
                    pending[op] = accumulated
                    if accumulated.count > 200_000 { pending[op] = "" }
                }
            }
            // Discard a leading partial frame so the buffer cannot grow forever.
            if buffer.count > 65_536 { buffer.removeAll() }
            return lines
        }
    }
}
