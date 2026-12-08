//
//  OUI.swift
//  MAC vendor lookup.
//
//  Mirrors rf-core/src/oui.rs: `manuf.txt` (Wireshark's OUI file) is loaded when
//  it is bundled, and a small curated table keeps vendor names useful when it is
//  not. The lookup is deterministic and never blocks a frame: the big file is
//  parsed once, off the main actor.
//

import Foundation

final class OuiDB: @unchecked Sendable {
    static let shared = OuiDB()

    private var table: [String: String] = [:]
    private let lock = NSLock()
    private var loaded = false

    private init() {
        table = Self.curated
    }

    /// Load the bundled Wireshark OUI file (24/28/36-bit prefixes) once.
    func loadBundledManufIfNeeded() {
        lock.lock()
        let already = loaded
        loaded = true     // set before the work so no one queues behind us
        lock.unlock()
        guard !already else { return }

        guard let url = Bundle.main.url(forResource: "manuf", withExtension: "txt"),
              let handle = try? FileHandle(forReadingFrom: url) else { return }

        var parsed: [String: String] = [:]
        parsed.reserveCapacity(40_000)

        // Read in chunks so a 3 MB file never spikes memory.
        var carry = Data()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1 << 20)
            if chunk.isEmpty { return false }
            carry.append(chunk)
            var start = carry.startIndex
            while let nl = carry[start...].firstIndex(of: 0x0A) {
                let lineData = carry[start..<nl]
                if let line = String(data: lineData, encoding: .utf8) {
                    Self.parse(line: line, into: &parsed)
                }
                start = carry.index(after: nl)
            }
            carry = Data(carry[start...])
            return true
        }) {}

        if let line = String(data: carry, encoding: .utf8) {
            Self.parse(line: line, into: &parsed)
        }
        try? handle.close()

        lock.lock()
        // Curated wins for well-known consumer vendors; the file fills the rest.
        parsed.merge(Self.curated) { _, curated in curated }
        table = parsed
        lock.unlock()
    }

    private static func parse(line: String, into map: inout [String: String]) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return }
        // Wireshark format: "00:00:0C\tCisco Systems, Inc"
        let parts = trimmed.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return }
        let prefix = parts[0].replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .uppercased()
        guard prefix.count == 6 || prefix.count == 7 || prefix.count == 9 else { return }
        var name = String(parts[1]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        if let paren = name.firstIndex(of: "(") {
            name = String(name[..<paren]).trimmingCharacters(in: .whitespaces)
        }
        if let slash = name.range(of: " / ") { name = String(name[..<slash.lowerBound]) }
        guard !name.isEmpty else { return }
        map[prefix] = name
    }

    /// Longest-prefix (24/28/36-bit) vendor lookup, like rf-core.
    func lookup(_ mac: String) -> String? {
        let hex = mac.filter(\.isHexDigit).uppercased()
        guard hex.count >= 6 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if hex.count >= 9, let v = table[String(hex.prefix(9))] { return v }
        if hex.count >= 7, let v = table[String(hex.prefix(7))] { return v }
        return table[String(hex.prefix(6))]
    }

    // A curated fallback so the UI is useful without manuf.txt. Names are the
    // trade names a person recognises, not the legal entity.
    private static let curated: [String: String] = [
        "000C29": "VMware", "005056": "VMware", "080027": "VirtualBox",
        "3C5A37": "Apple", "3C22FB": "Apple", "A45E60": "Apple", "F01898": "Apple",
        "F0766F": "Apple", "D0034B": "Apple", "0C4DE9": "Apple", "7CD1C3": "Apple",
        "14109F": "Apple", "AC87A3": "Apple", "8C8590": "Apple", "6C709F": "Apple",
        "0C8910": "Samsung", "34AA8B": "Samsung", "E8508B": "Samsung", "8425DB": "Samsung",
        "5C0A5B": "Samsung", "FCC734": "Samsung", "78009E": "Samsung",
        "246F28": "Espressif", "7CDFA1": "Espressif", "84F3EB": "Espressif",
        "AC67B2": "Espressif", "D8A01D": "Espressif", "3C71BF": "Espressif",
        "A4CF12": "Espressif", "FCB467": "Espressif", "B4E62D": "Espressif",
        "44BD8D": "Espressif", "8CAAB5": "Espressif", "DC5475": "Espressif",
        "50C7BF": "TP-Link", "A42BB0": "TP-Link", "F4F26D": "TP-Link", "C006C3": "TP-Link",
        "B0BE76": "TP-Link", "9C5322": "Compal", "10DA43": "Netgear", "A040A0": "Netgear",
        "C40415": "Netgear", "9C3DCF": "Netgear", "44944A": "Netgear",
        "0026F2": "Netgear", "E4F4C6": "Netgear", "F8B7E2": "Cisco",
        "0050F2": "Microsoft", "7C1E52": "Microsoft", "C83F26": "Microsoft",
        "00E04C": "Realtek", "525400": "QEMU", "001A11": "Google", "F4F5D8": "Google",
        "3C5AB4": "Google", "A47733": "Google", "38E7C0": "Google", "D8A25E": "Google",
        "44650D": "Amazon", "F0272D": "Amazon", "747548": "Amazon", "A002DC": "Amazon",
        "68DBF5": "Amazon", "40B4CD": "Amazon", "0C47C9": "Amazon", "84D6D0": "Amazon",
        "B0FC36": "Roku", "CC6DA0": "Roku", "D8C46A": "Roku", "AC3A7A": "Roku",
        "5CAAFD": "Sonos", "949F3E": "Sonos", "78E7D1": "Sonos", "B8E937": "Sonos",
        "54B27B": "Ring", "0C2FB0": "Ring", "7C6166": "Ring", "AC1F6B": "Ring",
        "8C79F5": "Wyze", "2CAA8E": "Wyze", "D03F27": "Wyze",
        "3CE1A1": "Ubiquiti", "788A20": "Ubiquiti", "F09FC2": "Ubiquiti",
        "74ACB9": "Ubiquiti", "245A4C": "Ubiquiti", "687251": "Ubiquiti",
        "001B63": "Apple", "5CF9DD": "Dell", "F8BC12": "Dell", "18DBF2": "Dell",
        "B8CA3A": "Dell", "001E37": "Intel", "3CA9F4": "Intel", "7CB27D": "Intel",
        "9C7BEF": "Intel", "A0A8CD": "Intel", "F8E4E3": "Intel",
        "B827EB": "Raspberry Pi", "DCA632": "Raspberry Pi", "E45F01": "Raspberry Pi",
        "2CCF67": "Raspberry Pi", "3C6105": "Raspberry Pi",
        "0018DD": "Silicondust", "18FE34": "Espressif", "24A160": "Espressif",
        "8C4B14": "EMTAKE", "60A423": "Silicon Labs", "84FD27": "Silicon Labs",
        "00124B": "Texas Instruments",
        "DC4F22": "Espressif", "C8C9A3": "Espressif", "E8DB84": "Espressif",
        "AC0BFB": "Espressif", "D4F98D": "Espressif", "84CC63": "Espressif",
        "F412FA": "Espressif", "08B61F": "Espressif", "D8BFC0": "Espressif",
        "E0B94D": "Xiaomi", "64B473": "Xiaomi", "F0B429": "Xiaomi", "78110F": "Xiaomi",
        "8CDE52": "Xiaomi", "50EC50": "Xiaomi", "9C99A0": "Xiaomi",
        "00E0FC": "Huawei", "48DB50": "Huawei", "7C6097": "Huawei", "D07AB5": "Huawei",
        "E0247F": "Huawei", "F4C714": "Huawei", "3CDFBD": "Huawei",
        "00248C": "ASUSTek", "2C56DC": "ASUSTek", "1C872C": "ASUSTek",
        "D850E6": "ASUSTek", "F832E4": "ASUSTek",
        "001E8C": "ASUSTek", "9C5C8E": "ASUSTek",
        "3C2EFF": "LG Electronics", "A816B2": "LG Electronics", "C4366C": "LG Electronics",
        "58A2B5": "LG Electronics", "F80F41": "LG Electronics",
        "0024E4": "Withings", "0017E9": "Nintendo", "98B6E9": "Nintendo",
        "78A2A0": "Nintendo", "9CE635": "Nintendo",
        "F0D1A9": "Sony", "FC0FE6": "Sony", "0019C5": "Sony", "2C33A1": "Sony",
        "3C0771": "Sony", "00EB2D": "Sony",
        "001BFC": "HP", "3C52A1": "HP", "D48564": "HP", "F4CE46": "HP",
        "0021B7": "Lexmark", "0000AA": "Xerox", "002000": "Lexmark",
        "001B8F": "Cisco", "3C0E23": "Cisco", "58AC78": "Cisco", "F02929": "Cisco",
        "0018E7": "Canon", "002497": "Canon", "F48139": "Canon", "888717": "Canon",
        "0021B0": "Epson", "38D547": "Epson", "A4EE57": "Epson", "B0E235": "Epson",
        "0025AB": "Brother", "30055C": "Brother", "008077": "Brother",
        "0015BB": "D-Link", "1CBDB9": "D-Link", "3C1E04": "D-Link",
        "001F1F": "Edimax", "801F02": "Edimax",
        "5CE28C": "Zyxel", "001349": "Zyxel",
        "001CB3": "Apple", "C0C1C0": "Cisco", "000D93": "Apple",
        "48A6B8": "Sonos", "B482C5": "Sonos",
        "001DBA": "Sony", "0025D3": "AzureWave", "44D9E7": "Ubiquiti",
        "D8B370": "Ubiquiti", "04A151": "Ubiquiti", "68D79A": "Ubiquiti",
        "E063DA": "Ubiquiti", "B4FBE4": "Ubiquiti", "9C05D6": "Ubiquiti",
        "F8D111": "TP-Link", "B0F7C4": "TP-Link", "A0F3C1": "TP-Link",
        "0018FE": "HP", "0019A9": "Cisco", "0026BB": "Apple",
        "B0C554": "D-Link", "AC84C6": "TP-Link", "A8DA0C": "TP-Link",
        "3C84F1": "Sonos", "000E58": "Sonos", "1C4BD6": "AzureWave",
        "9C4E36": "Intel", "A4C494": "Intel", "B0A460": "Intel",
        "CC2D1B": "SFR", "6C3B6B": "Samsung", "1C5A3E": "Samsung",
        "D4D2E5": "Bosch", "18B169": "Bosch", "44C69B": "Bosch",
        "001A79": "Sagemcom", "5C7D5E": "Sagemcom",
        "00233A": "Samsung", "0021D1": "Samsung", "0026E2": "Samsung",
        "A0D795": "Apple", "30F7C5": "Apple", "68FB7E": "Apple",
        "4C57CA": "Apple", "9C35EB": "Apple", "1C9E46": "Apple",
        "EC1F72": "Samsung", "C8BA94": "Samsung", "F008F1": "Samsung",
        "8C3B32": "Samsung", "5C6677": "Huawei", "AC853D": "Huawei",
        "B0E5EF": "Apple", "F0B0E7": "Apple", "F4F15A": "Apple",
        "0017AB": "Nintendo", "E84E84": "Nintendo", "58BDA3": "Nintendo"
    ]
}
