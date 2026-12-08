//
//  RootView.swift
//  The instrument shell: status rail, tab content, thumb bar.
//

import SwiftUI

enum InstrumentTab: String, CaseIterable, Identifiable {
    case recon, attack, lan, scope, console

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recon: return "Recon"
        case .attack: return "Attack"
        case .lan: return "LAN"
        case .scope: return "Scope"
        case .console: return "Console"
        }
    }

    var symbol: String {
        switch self {
        case .recon: return "dot.radiowaves.left.and.right"
        case .attack: return "bolt.fill"
        case .lan: return "network"
        case .scope: return "scope"
        case .console: return "terminal"
        }
    }
}

struct RootView: View {
    @Environment(MarauderEngine.self) private var engine
    @Environment(Router.self) private var router
    @State private var showLink = false

    var body: some View {
        ZStack {
            Theme.ink.ignoresSafeArea()

            if engine.isConnected {
                instrument
                    .transition(.opacity.combined(with: .scale(scale: 1.01)))
            } else {
                ConnectView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: engine.isConnected)
        .sheet(isPresented: $showLink) {
            LinkSheet()
                .presentationBackground(Theme.ink)
                .presentationDragIndicator(.visible)
        }
        .task { await autoConnectForReview() }
    }

    /// Review hook mirroring the desktop app's `MARAUDER_TAB` / demo switches so
    /// screenshots and simulator checks can land directly on any screen.
    private func autoConnectForReview() async {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        func value(_ key: String) -> String? { env[key] ?? env["SIMCTL_CHILD_" + key] }
        let auto = value("MARAUDER_AUTO")
        guard let auto, !engine.isConnected else { return }
        if auto == "demo" {
            await engine.connect(.demo)
        } else if auto == "usb" {
            await engine.connect(.usbMIDI)
        } else if auto == "bridge" {
            if let raw = value("MARAUDER_BRIDGE_URL"), let url = URL(string: raw) {
                await engine.connect(.bridge, bridgeURL: url)
            }
        } else {
            return
        }

        if value("MARAUDER_ARM") == "1" { engine.authorized = true }
        if let target = value("MARAUDER_TARGET"), let idx = Int(target) {
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if let ap = engine.sortedAccessPoints.first(where: { $0.fwIndex == idx }) {
                engine.select(ap)
            }
        }
        if let verb = value("MARAUDER_LAN") {
            try? await Task.sleep(nanoseconds: 900_000_000)
            engine.sendLan("lan \(verb)")
        }
        if value("MARAUDER_SIM_RADAR") == "1" {
            engine.setRadarSimulation(true)
        }
        if value("MARAUDER_SHEET") == "link" {
            try? await Task.sleep(nanoseconds: 900_000_000)
            showLink = true
        }
        #endif
    }

    private var instrument: some View {
        @Bindable var router = router
        return Group {
            switch router.tab {
            case .recon:
                ReconView()
            case .attack:
                AttackView()
            case .lan:
                LanView()
            case .scope:
                ScopeView()
            case .console:
                ConsoleView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .top, spacing: 0) {
            LinkRail(onTap: { showLink = true })
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            InstrumentTabBar(selection: $router.tab)
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }
}

// MARK: - Status rail

struct LinkRail: View {
    @Environment(MarauderEngine.self) private var engine
    var onTap: () -> Void

    @State private var sweep = false

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    StatusDot(color: engine.status.tint,
                              pulsing: engine.status != .ready)

                    Text(engine.status.label)
                        .font(Theme.mono(10.5, .semibold))
                        .tracking(1.1)
                        .foregroundStyle(engine.status.tint)

                    Text(engine.peer)
                        .font(Theme.mono(10.5))
                        .foregroundStyle(Theme.textFaint)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 6)

                    if engine.scanActive {
                        Text("\(engine.accessPoints.count)")
                            .font(Theme.mono(11, .medium))
                            .foregroundStyle(Theme.textDim)
                            .monospacedDigit()
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Theme.signal)
                    }

                    if engine.queueDepth > 0 {
                        Chip(text: "Q\(engine.queueDepth)", tint: Theme.amber)
                    }

                    ageReadout
                }
                .padding(.horizontal, Theme.pad)
                .frame(height: 46)

                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.hairline).frame(height: 1)
                    if engine.scanActive {
                        GeometryReader { geo in
                            Rectangle()
                                .fill(LinearGradient(colors: [.clear, Theme.signal.opacity(0.8), .clear],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: 90)
                                .offset(x: sweep ? geo.size.width : -90)
                        }
                        .frame(height: 1)
                    }
                }
                .frame(height: 1)
            }
            .background(Theme.ink.opacity(0.98))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onAppear {
            withAnimation(.linear(duration: 2.2).repeatForever(autoreverses: false)) {
                sweep = true
            }
        }
        .accessibilityLabel("Link status \(engine.status.label), \(engine.peer)")
        .accessibilityHint("Shows link health and command queue")
    }

    private var ageReadout: some View {
        let age = engine.health.lastByteAge
        let tint: Color = age < 2 ? Theme.signal : (age > engine.stallTimeout ? Theme.danger : Theme.amber)
        return HStack(spacing: 4) {
            Circle().fill(tint).frame(width: 3.5, height: 3.5)
            Text(age.isFinite ? String(format: "%.1fs", age) : "—")
                .font(Theme.mono(10, .medium))
                .foregroundStyle(tint)
                .monospacedDigit()
        }
        .frame(minWidth: 44, alignment: .trailing)
    }
}

// MARK: - Tab bar

struct InstrumentTabBar: View {
    @Binding var selection: InstrumentTab
    @Environment(MarauderEngine.self) private var engine

    var body: some View {
        HStack(spacing: 0) {
            ForEach(InstrumentTab.allCases) { tab in
                Button {
                    guard selection != tab else { return }
                    Haptics.tap()
                    selection = tab
                } label: {
                    VStack(spacing: 5) {
                        ZStack(alignment: .top) {
                            Rectangle()
                                .fill(selection == tab ? Theme.text : .clear)
                                .frame(width: 18, height: 2)
                                .offset(y: -9)
                            Image(systemName: tab.symbol)
                                .font(.system(size: 17, weight: selection == tab ? .semibold : .regular))
                                .frame(height: 20)
                                .foregroundStyle(selection == tab ? Theme.text : Theme.textFaint)
                        }
                        Text(tab.title)
                            .font(.system(size: 10.5, weight: selection == tab ? .semibold : .medium))
                            .foregroundStyle(selection == tab ? Theme.text : Theme.textFaint)
                        if tab == .attack {
                            Circle()
                                .fill(engine.authorized ? Theme.danger : .clear)
                                .frame(width: 3, height: 3)
                                .offset(y: -2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.surface)
        .overlay(alignment: .top) { HairlineDivider() }
    }
}
