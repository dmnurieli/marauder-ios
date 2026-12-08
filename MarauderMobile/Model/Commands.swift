//
//  Commands.swift
//  The command catalog. Every string here is a real Marauder CLI verb; the help
//  text is plain English so the phone can be used by someone who has never read
//  the Marauder wiki.
//

import Foundation

enum CommandTier: String, Sendable {
    case passive, transmit

    var label: String { self == .passive ? "PASSIVE" : "TRANSMIT" }
}

struct CommandSpec: Identifiable, Hashable, Sendable {
    var id: String { command }
    let title: String
    let command: String
    let help: String
    let symbol: String
    let tier: CommandTier
}

enum CommandCatalog {

    /// Receive-only. Never gated: these cannot put a frame on the air.
    static let passive: [CommandSpec] = [
        .init(title: "Recon Wi-Fi", command: "recon wifi",
              help: "Channel-hop and use active probes to find APs and clients near you.",
              symbol: "dot.radiowaves.left.and.right", tier: .passive),
        .init(title: "Scan all", command: "scanall",
              help: "Full sweep of every 2.4 GHz channel. The board streams APs as it hears them.",
              symbol: "radar", tier: .passive),
        .init(title: "Sniff beacons", command: "sniffbeacon",
              help: "Promiscuous capture of beacon frames only. Quiet and low-traffic.",
              symbol: "antenna.radiowaves.left.and.right", tier: .passive),
        .init(title: "Sniff probes", command: "sniffprobe",
              help: "Listen for probe requests — phones looking for networks they remember.",
              symbol: "wave.3.right", tier: .passive),
        .init(title: "Sniff EAPOL", command: "sniffpmkid",
              help: "Watch for WPA handshakes (PMKID). The raw material for an offline crack.",
              symbol: "key.horizontal", tier: .passive),
        .init(title: "Sniff deauth", command: "sniffdeauth",
              help: "Capture deauthentication frames — who is kicking whom off the air.",
              symbol: "bolt.slash", tier: .passive),
        .init(title: "List APs", command: "list -a",
              help: "Re-print the access-point table the board has already collected.",
              symbol: "list.bullet.rectangle", tier: .passive),
        .init(title: "List clients", command: "list -s",
              help: "Re-print stations the board has seen talking to APs.",
              symbol: "person.2", tier: .passive),
        .init(title: "Board info", command: "info",
              help: "Firmware version, MAC, SD card and current settings.",
              symbol: "info.circle", tier: .passive),
        .init(title: "Settings", command: "settings",
              help: "Dump the board's current configuration.",
              symbol: "slider.horizontal.3", tier: .passive),
    ]

    /// Puts frames on the air. Gated behind the authorization switch + confirm.
    static let transmit: [CommandSpec] = [
        .init(title: "Deauth", command: "attack -t deauth",
              help: "Send deauthentication frames to the selected AP, forcing clients off.",
              symbol: "bolt.horizontal", tier: .transmit),
        .init(title: "Beacon spam", command: "attack -t beacon",
              help: "Flood fake beacon frames so nearby scanners see phantom networks.",
              symbol: "dot.radiowaves.up.forward", tier: .transmit),
        .init(title: "Probe flood", command: "attack -t probe",
              help: "Blast probe requests to fill nearby AP logs with fake clients.",
              symbol: "wave.3.forward", tier: .transmit),
        .init(title: "Rickroll", command: "attack -t rickroll",
              help: "Beacon spam with a payload. Harmless on the air, unmistakable on a screen.",
              symbol: "music.note", tier: .transmit),
        .init(title: "Evil portal", command: "evilportal -c start",
              help: "Stand up a captive portal AP using the portal files on the SD card.",
              symbol: "rectangle.on.rectangle", tier: .transmit),
    ]

    static var all: [CommandSpec] { passive + transmit }

    /// Verbs whose commands keep the board busy producing output and can wedge —
    /// these arm the stall watchdog. One-shot commands deliberately do not.
    static func isOperation(_ command: String) -> Bool {
        let verb = command.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        return ["recon", "scanall", "sniffbeacon", "sniffprobe", "sniffpmkid",
                "sniffdeauth", "attack", "evilportal"].contains(verb)
    }

    /// `stopscan` ends any active operation and disarms the watchdog.
    static func clearsOperation(_ command: String) -> Bool {
        let verb = command.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        return verb == "stopscan" || verb == "stop"
    }

    /// The single confirmation heuristic, mirroring rf-core's `command_confirmed`.
    /// A command counts as landed if an inbound line gives any evidence:
    ///   1. the line echoes the command text,
    ///   2. the line starts with the command's verb, or
    ///   3. the line contains a word Marauder prints when it starts/stops.
    /// Deliberately generous: a false confirm only stops a retry; the watchdog
    /// still catches a subsequently wedged operation.
    static func confirms(_ command: String, with line: String) -> Bool {
        let cmd = command.trimmingCharacters(in: .whitespaces).lowercased()
        guard !cmd.isEmpty else { return true }
        let l = line.trimmingCharacters(in: .whitespaces).lowercased()
        guard !l.isEmpty else { return false }

        if l.contains(cmd) { return true }
        if let verb = cmd.split(separator: " ").first.map(String.init), !verb.isEmpty, l.hasPrefix(verb) {
            return true
        }
        let acks = ["starting", "running", "scanning", "sniff", "selected", "attack",
                    "beacon", "deauth", "rick", "evil portal", "portal", "cleared",
                    "stopped", "stopping", "found"]
        return acks.contains { l.contains($0) }
    }

    static func looksLikeBoot(_ line: String) -> Bool {
        let l = line.lowercased()
        return l.contains("esp32 marauder") || l.contains("rst:") || l.hasPrefix("ets ")
            || l.contains("esp-rom") || l.contains("boot:") || l.contains("firmware:")
            || l.contains("version:") || l.contains("cpu start") || l.contains("flipper")
            || l.contains("[wdt]")
    }
}
