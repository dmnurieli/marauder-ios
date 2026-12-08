import XCTest
@testable import Marauder

final class MidiFramingTests: XCTestCase {

    func testRoundTripSingleFrame() {
        let frames = MidiFraming.frames(for: "scanall")
        XCTAssertEqual(frames.count, 1)
        var decoder = MidiFraming.Decoder()
        let lines = decoder.ingest(frames[0])
        XCTAssertEqual(lines.map(\.0), ["scanall"])
        XCTAssertEqual(lines.map(\.1), [.marauder])
    }

    func testRoundTripUnicodeSSID() {
        let frames = MidiFraming.frames(for: "select -a 3 ssid Café-Ünïcode")
        var decoder = MidiFraming.Decoder()
        let lines = frames.flatMap { decoder.ingest($0) }
        XCTAssertEqual(lines.map(\.0), ["select -a 3 ssid Café-Ünïcode"])
    }

    func testLongLineIsChunkedAndReassembled() {
        let long = String(repeating: "A", count: 900) + " END"
        let frames = MidiFraming.frames(for: long)
        XCTAssertGreaterThan(frames.count, 1, "a 900-byte line must span frames")
        var decoder = MidiFraming.Decoder()
        let lines = frames.flatMap { decoder.ingest($0) }
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.0, long)
    }

    func testEveryFrameIsAValidSysEx() {
        for frame in MidiFraming.frames(for: String(repeating: "x", count: 400)) {
            XCTAssertEqual(frame.first, 0xF0)
            XCTAssertEqual(frame.last, 0xF7)
            XCTAssertEqual(frame[1], 0x7D)
            // Inside a SysEx everything must be 7-bit.
            XCTAssertTrue(frame.dropFirst().dropLast().allSatisfy { $0 < 0x80 })
        }
    }

    func testDecoderIgnoresForeignKeyNoise() {
        var decoder = MidiFraming.Decoder()
        // A real MIDI device's note-on (0x90 60 100) plus a non-Marauder SysEx.
        let noise: [UInt8] = [0x90, 0x3C, 0x64, 0xF0, 0x41, 0x01, 0xF7]
        XCTAssertEqual(decoder.ingest(noise).count, 0)
        XCTAssertEqual(decoder.ingest(MidiFraming.frames(for: "info")[0]).map(\.0), ["info"])
    }

    func testLanChannelUsesItsOwnOpcodeAndRoundTrips() {
        let frames = MidiFraming.frames(for: "lan status", op: MidiFraming.upOp(.lan))
        XCTAssertEqual(frames[0][2], MidiFraming.lanUpOp)
        var decoder = MidiFraming.Decoder()
        let decoded = decoder.ingest(frames[0])
        XCTAssertEqual(decoded.map(\.1), [.lan])
        XCTAssertEqual(decoded.map(\.0), ["lan status"])
    }

    func testSplitFrameAcrossIngests() {
        let frame = MidiFraming.frames(for: "scanall")[0]
        let head = Array(frame.prefix(6))
        let tail = Array(frame.dropFirst(6))
        var decoder = MidiFraming.Decoder()
        XCTAssertEqual(decoder.ingest(head).count, 0)
        XCTAssertEqual(decoder.ingest(tail).map(\.0), ["scanall"])
    }
}

final class LineParserTests: XCTestCase {

    func testIndexPrefixedAPKeepsFirmwareIndex() {
        let p = LineParser.classify("7  -71 Ch: 6 84:70:D7:E1:4A:A4 ESSID: CafeWifi")
        XCTAssertEqual(p.kind, .ap)
        XCTAssertEqual(p.idx, 7)
        XCTAssertEqual(p.rssi, -71)
        XCTAssertEqual(p.channel, 6)
        XCTAssertEqual(p.bssid, "84:70:D7:E1:4A:A4")
    }

    func testBareAPLineStillParses() {
        let p = LineParser.classify("-59 Ch: 6 10:0C:6B:6C:AE:2B ESSID: Demo-NETGEAR")
        XCTAssertEqual(p.kind, .ap)
        XCTAssertNil(p.idx)
        XCTAssertEqual(p.essid, "Demo-NETGEAR")
    }

    func testHiddenAPIsNamed() {
        let p = LineParser.classify("-71 Ch: 6 84:70:D7:E1:4A:A4 ESSID: ")
        XCTAssertTrue(p.dtype?.hasPrefix("Hidden access point") == true)
    }

    func testStationRelationshipResolvesBothRoles() {
        let direct = LineParser.classify("1: sta: AA:BB:CC:DD:EE:FF -> ap: 11:22:33:44:55:66")
        XCTAssertEqual(direct.kind, .station)
        XCTAssertEqual(direct.bssid, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(direct.peer, "11:22:33:44:55:66")

        let reverse = LineParser.classify("2: ap: 11:22:33:44:55:66 -> sta: AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(reverse.bssid, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(reverse.peer, "11:22:33:44:55:66")
    }

    func testCrashLinesAreClassified() {
        for line in ["Guru Meditation Error: Core 0 panic'ed", "rst:0x8 (TG1WDT_SYS_RESET)",
                     "abort() was called at PC 0x400d1234"] {
            XCTAssertEqual(LineParser.classify(line).kind, .crash)
        }
    }

    func testRandomizedMACDetection() {
        XCTAssertTrue(LineParser.isRandomized("DA:12:34:56:78:90"))   // 0x02 set
        XCTAssertFalse(LineParser.isRandomized("44:BD:8D:71:A0:2C"))
        XCTAssertTrue(LineParser.isGroupMac("33:33:00:00:00:01"))      // 0x01 set
    }

    func testCSIParsingRejectsShortFrames() {
        XCTAssertNil(LineParser.parseCSI("CSI_DATA,0,aa,.."))
        let good = "CSI_DATA,0,44:BD:8D:71:A0:2C,-42,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,0,1,\"[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18]\""
        let frame = LineParser.parseCSI(good)
        XCTAssertNotNil(frame)
        XCTAssertEqual(frame?.amplitudes.count, 8, "first_word==1 drops one pair")
    }
}

final class AckMatcherTests: XCTestCase {

    func testEchoConfirms() {
        XCTAssertTrue(CommandCatalog.confirms("scanall", with: "scanall"))
    }

    func testVerbPrefixConfirms() {
        XCTAssertTrue(CommandCatalog.confirms("select -a 3", with: "Selected AP 3"))
    }

    func testUnrelatedLineDoesNotConfirm() {
        XCTAssertFalse(CommandCatalog.confirms("attack -t deauth", with: "SD card: mounted"))
    }

    func testStopscanClearsOperationAndScanallIsOne() {
        XCTAssertTrue(CommandCatalog.clearsOperation("stopscan"))
        XCTAssertTrue(CommandCatalog.isOperation("scanall"))
        XCTAssertFalse(CommandCatalog.isOperation("list -a"))
    }
}
