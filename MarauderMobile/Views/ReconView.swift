//
//  ReconView.swift
//  What is in the air: access points and the devices talking to them.
//

import SwiftUI

struct ReconView: View {
    @Environment(MarauderEngine.self) private var engine
    @State private var mode: Mode = .accessPoints
    @State private var query = ""
    @State private var showSearch = false
    @State private var sort: SortOrder = .strongest
    @State private var filter: Filter = .all

    enum Mode: String, CaseIterable { case accessPoints = "APs", clients = "Clients" }
    enum SortOrder: String, CaseIterable {
        case strongest = "Strongest first"
        case name = "Name"
        case channel = "Channel"
        case newest = "Newest"
    }
    enum Filter: String, CaseIterable {
        case all = "All"
        case strong = "Strong"
        case hidden = "Hidden"
        case band24 = "2.4 GHz"
        case band5 = "5 GHz"
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if showSearch { searchField }
            segmented

            switch mode {
            case .accessPoints: apList
            case .clients: clientList
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { scanBar }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(mode == .accessPoints ? engine.accessPoints.count : engine.clients.count)")
                        .font(Theme.mono(36, .medium))
                        .foregroundStyle(Theme.text)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mode == .accessPoints ? "ACCESS POINTS" : "CLIENT DEVICES")
                            .font(Theme.microLabel)
                            .tracking(1.6)
                            .foregroundStyle(Theme.textDim)
                        Text(engine.scanActive ? "Listening…" : "Idle")
                            .font(Theme.mono(11))
                            .foregroundStyle(engine.scanActive ? Theme.signal : Theme.textFaint)
                    }
                }
                Spacer()
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { showSearch.toggle() }
                        if !showSearch { query = "" }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(showSearch ? Theme.text : Theme.textDim)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Theme.raised))
                    }
                    .buttonStyle(.plain)

                    Menu {
                        Picker("Sort", selection: $sort) {
                            ForEach(SortOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        Button("Clear tables", systemImage: "trash") {
                            engine.clearTargets()
                        }
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textDim)
                            .frame(width: 36, height: 36)
                            .background(Circle().fill(Theme.raised))
                    }
                }
            }

            if mode == .accessPoints {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Filter.allCases, id: \.self) { f in
                            FilterChip(title: f.rawValue, isOn: filter == f) {
                                Haptics.tap()
                                filter = f
                            }
                        }
                        Color.clear.frame(width: 6, height: 1)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textFaint)
            TextField("SSID, BSSID or vendor", text: $query)
                .font(Theme.mono(13))
                .foregroundStyle(Theme.text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textFaint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
            .strokeBorder(Theme.hairline, lineWidth: 1))
        .padding(.horizontal, Theme.pad)
        .padding(.bottom, 10)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var segmented: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases, id: \.self) { m in
                Button {
                    Haptics.tap()
                    withAnimation(.easeInOut(duration: 0.15)) { mode = m }
                } label: {
                    Text(m.rawValue)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(mode == m ? Theme.text : Theme.textFaint)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(mode == m ? Theme.raisedAlt : .clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surface))
        .padding(.horizontal, Theme.pad)
        .padding(.bottom, 12)
    }

    // MARK: Filtering

    private var filteredAPs: [AccessPoint] {
        var rows = engine.accessPoints
        switch filter {
        case .all: break
        case .strong: rows = rows.filter { $0.rssi >= -60 }
        case .hidden: rows = rows.filter(\.hidden)
        case .band24: rows = rows.filter { $0.channel <= 14 }
        case .band5: rows = rows.filter { $0.channel > 14 }
        }
        if !query.isEmpty {
            let q = query.lowercased()
            rows = rows.filter {
                $0.essid.lowercased().contains(q)
                    || $0.bssid.lowercased().contains(q)
                    || ($0.vendor ?? "").lowercased().contains(q)
            }
        }
        switch sort {
        case .strongest: rows.sort { $0.rssi > $1.rssi }
        case .name: rows.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case .channel: rows.sort { $0.channel < $1.channel }
        case .newest: rows.sort { $0.lastSeen > $1.lastSeen }
        }
        return rows
    }

    private var filteredClients: [ClientDevice] {
        var rows = engine.clients
        if !query.isEmpty {
            let q = query.lowercased()
            rows = rows.filter {
                $0.mac.lowercased().contains(q) || ($0.vendor ?? "").lowercased().contains(q)
            }
        }
        return rows.sorted { $0.lastSeen > $1.lastSeen }
    }

    // MARK: Lists

    private var apList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if filteredAPs.isEmpty {
                    InstrumentEmptyState(
                        symbol: "dot.radiowaves.left.and.right",
                        title: engine.accessPoints.isEmpty ? "Nothing heard yet" : "No matches",
                        message: engine.accessPoints.isEmpty
                            ? "Run a scan. The board streams every access point it hears, with channel and RSSI."
                            : "Loosen the filter or clear the search.",
                        actionTitle: engine.accessPoints.isEmpty ? "Start scan" : nil,
                        action: engine.accessPoints.isEmpty ? { engine.send("scanall") } : nil
                    )
                }
                ForEach(filteredAPs) { ap in
                    APRow(ap: ap,
                          selected: engine.targetBSSID == ap.bssid,
                          targetLabel: targetLabel(for: ap))
                        .onTapGesture {
                            Haptics.select()
                            engine.toggleTarget(ap)
                        }
                        .contextMenu {
                            Button(engine.targetBSSID == ap.bssid ? "Clear target" : "Use as target",
                                   systemImage: "scope") {
                                engine.toggleTarget(ap)
                            }
                            Button("Copy BSSID", systemImage: "doc.on.doc") {
                                UIPasteboard.general.string = ap.bssid
                                Haptics.success()
                            }
                            if !ap.hidden {
                                Button("Copy SSID", systemImage: "textformat") {
                                    UIPasteboard.general.string = ap.essid
                                    Haptics.success()
                                }
                            }
                        }
                    HairlineDivider().padding(.leading, Theme.pad + 26)
                }
            }
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func targetLabel(for ap: AccessPoint) -> String? {
        guard let idx = ap.fwIndex else { return nil }
        return "#\(idx)"
    }

    private var clientList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if filteredClients.isEmpty {
                    InstrumentEmptyState(
                        symbol: "person.2",
                        title: "No clients yet",
                        message: "Clients appear when the board sees a station talking to an access point. Run `recon wifi` for association data."
                    )
                }
                ForEach(filteredClients) { client in
                    ClientRow(client: client, apName: name(for: client.peer))
                    HairlineDivider().padding(.leading, Theme.pad + 26)
                }
            }
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
    }

    private func name(for bssid: String?) -> String? {
        guard let bssid else { return nil }
        if let ap = engine.accessPoints.first(where: { $0.bssid == bssid }) {
            return ap.hidden ? "hidden network" : ap.essid
        }
        return nil
    }

    // MARK: Scan bar

    private var scanBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(engine.scanActive ? "CAPTURING" : "READY")
                    .font(Theme.mono(10, .semibold))
                    .tracking(1.4)
                    .foregroundStyle(engine.scanActive ? Theme.signal : Theme.textFaint)
                Text(engine.scanActive
                     ? "\(engine.health.linesIn) lines · \(String(format: "%.1f", Double(engine.boardLineRate) / 5)) /s"
                     : "Tap scan to listen")
                    .font(Theme.mono(10.5))
                    .foregroundStyle(Theme.textDim)
                    .monospacedDigit()
            }

            Spacer()

            if engine.scanActive {
                Button {
                    Haptics.tap()
                    engine.stopScan()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold))
                        Text("Stop").font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 20)
                    .frame(height: 44)
                    .background(Capsule().fill(Theme.text))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    Haptics.tap()
                    engine.send("scanall")
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                        Text("Scan").font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 22)
                    .frame(height: 44)
                    .background(Capsule().fill(Theme.signal))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(
            Theme.surface
                .overlay(alignment: .top) { HairlineDivider() }
        )
    }
}

// MARK: - Rows

private struct APRow: View {
    var ap: AccessPoint
    var selected: Bool
    var targetLabel: String?

    private var stale: Bool { Date().timeIntervalSince(ap.lastSeen) > 30 }

    var body: some View {
        HStack(spacing: 12) {
            SignalBars(strength: ap.strength)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(ap.displayName)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(stale ? Theme.textDim : Theme.text)
                        .lineLimit(1)
                    if ap.hidden { Chip(text: "HIDDEN", tint: Theme.textFaint) }
                }
                HStack(spacing: 6) {
                    Text(ap.bssid)
                        .font(Theme.mono(10.5))
                        .foregroundStyle(Theme.textFaint)
                    if let vendor = ap.vendor {
                        Text("·").foregroundStyle(Theme.textFaint)
                        Text(vendor)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Theme.textFaint)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 5) {
                HStack(spacing: 4) {
                    Text("\(ap.rssi)")
                        .font(Theme.mono(13, .medium))
                        .foregroundStyle(ap.strength.tint)
                        .monospacedDigit()
                    Text("dBm")
                        .font(Theme.mono(8.5))
                        .foregroundStyle(Theme.textFaint)
                }
                HStack(spacing: 4) {
                    if let targetLabel {
                        Text(targetLabel)
                            .font(Theme.mono(9))
                            .foregroundStyle(Theme.textFaint)
                    }
                    Text("CH \(ap.channel)")
                        .font(Theme.mono(9.5, .medium))
                        .foregroundStyle(Theme.textDim)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.raised))
                }
            }

            if selected {
                Image(systemName: "scope")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.cyan)
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.vertical, 11)
        .background(selected ? Theme.cyan.opacity(0.08) : .clear)
        .overlay(alignment: .leading) {
            if selected {
                Rectangle().fill(Theme.cyan).frame(width: 2)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(ap.displayName), \(ap.rssi) dBm, channel \(ap.channel)\(selected ? ", selected" : "")")
    }
}

private struct ClientRow: View {
    var client: ClientDevice
    var apName: String?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.raised).frame(width: 30, height: 30)
                Image(systemName: client.isGroup ? "dot.radiowaves.left.and.right" : "iphone")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(client.isGroup ? Theme.amber : Theme.cyan)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(client.mac)
                    .font(Theme.mono(13, .medium))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textFaint)
                    .lineLimit(1)
            }
            Spacer()
            Text("\(client.hits)×")
                .font(Theme.mono(10))
                .foregroundStyle(Theme.textFaint)
        }
        .padding(.horizontal, Theme.pad)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts: [String] = []
        if let v = client.vendor { parts.append(v) }
        if let apName { parts.append("→ \(apName)") }
        if client.dtype.contains("private") { parts.append("private MAC") }
        return parts.isEmpty ? client.dtype : parts.joined(separator: " · ")
    }
}
