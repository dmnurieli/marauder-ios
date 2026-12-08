//
//  AttackView.swift
//  The transmit console. Everything here is gated twice: an authorization
//  switch that starts OFF, then a confirm sheet that names the target.
//

import SwiftUI

struct AttackView: View {
    @Environment(MarauderEngine.self) private var engine
    @Environment(Router.self) private var router

    @State private var pending: CommandSpec?
    @State private var showConfirm = false

    private var target: AccessPoint? { engine.targetAP }

    var body: some View {
        @Bindable var engine = engine

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                targetCard
                authorizationCard(engine: engine)
                attackGrid
                recentCommands
                liveTail
                scopeNote
            }
            .padding(.horizontal, Theme.pad)
            .padding(.top, 16)
            .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
        .sheet(item: $pending) { spec in
            TransmitConfirmSheet(spec: spec, target: target) {
                engine.send(spec.command)
                Haptics.success()
            }
            .presentationDetents([.height(430)])
            .presentationBackground(Theme.ink)
            .presentationDragIndicator(.visible)
        }
    }

    // MARK: Target

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Target") {
                Button {
                    Haptics.tap()
                    router.tab = .recon
                } label: {
                    Text("Change")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                }
                .buttonStyle(.plain)
            }

            if let ap = target {
                HStack(alignment: .top, spacing: 12) {
                    SignalBars(strength: ap.strength, height: 34)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(ap.displayName)
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(Theme.text)
                            .lineLimit(1)
                        Text(ap.bssid)
                            .font(Theme.mono(12))
                            .foregroundStyle(Theme.textDim)
                            .textSelection(.enabled)
                        HStack(spacing: 6) {
                            Chip(text: "CH \(ap.channel)", tint: Theme.cyan)
                            if let idx = engine.indexLabel(for: ap) {
                                Chip(text: "INDEX \(idx)", tint: Theme.textDim)
                            }
                            Chip(text: "\(ap.rssi) dBm", tint: ap.strength.tint)
                        }
                    }
                    Spacer()
                }
            } else {
                Button {
                    Haptics.tap()
                    router.tab = .recon
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "scope")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.textFaint)
                        Text("Pick an access point in Recon")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textDim)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.textFaint)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .instrumentCard()
    }

    // MARK: Authorization

    private func authorizationCard(engine: MarauderEngine) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { engine.authorized },
                set: { newValue in
                    engine.authorized = newValue
                    if newValue { Haptics.select() } else { Haptics.tap() }
                }
            )) {
                HStack(spacing: 10) {
                    Image(systemName: engine.authorized ? "lock.open.fill" : "lock.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(engine.authorized ? Theme.amber : Theme.textFaint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Authorized to transmit")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text("You own or may test the selected network")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textFaint)
                    }
                }
            }
            .tint(Theme.amber)

            if engine.authorized {
                HairlineDivider()
                Text("Armed. The next attack you choose asks for confirmation and names the SSID + BSSID before anything is sent.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.amber.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .instrumentCard()
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(engine.authorized ? Theme.amber.opacity(0.45) : Theme.hairline, lineWidth: 1)
        )
    }

    // MARK: Attack grid

    private var attackGrid: some View {
        let specs = CommandCatalog.transmit
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Transmit") {
                Text(engine.authorized ? "ARMED" : "LOCKED")
                    .font(Theme.mono(10, .semibold))
                    .tracking(1.2)
                    .foregroundStyle(engine.authorized ? Theme.amber : Theme.textFaint)
            }

            HStack(spacing: 10) {
                ForEach(Array(specs.prefix(2))) { spec in
                    AttackTile(spec: spec, enabled: engine.authorized && engine.isConnected) {
                        Haptics.tap(); pending = spec
                    }
                }
            }
            HStack(spacing: 10) {
                ForEach(Array(specs.dropFirst(2).prefix(2))) { spec in
                    AttackTile(spec: spec, enabled: engine.authorized && engine.isConnected) {
                        Haptics.tap(); pending = spec
                    }
                }
            }
            if let wide = specs.dropFirst(4).first {
                AttackWideTile(spec: wide, enabled: engine.authorized && engine.isConnected) {
                    Haptics.tap(); pending = wide
                }
            }
        }
    }

    // MARK: Recent commands

    private var recentCommands: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Command queue") {
                Text("\(engine.queueDepth) pending")
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.textFaint)
            }
            VStack(spacing: 0) {
                if engine.commands.isEmpty {
                    Text("No commands yet.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 14)
                } else {
                    ForEach(engine.commands.suffix(6).reversed()) { cmd in
                        HStack(spacing: 10) {
                            Circle().fill(cmd.state.tint).frame(width: 5, height: 5)
                            Text(cmd.text)
                                .font(Theme.mono(11.5))
                                .foregroundStyle(Theme.textDim)
                                .lineLimit(1)
                            Spacer()
                            Text(cmd.state.label)
                                .font(Theme.mono(8.5, .medium))
                                .tracking(0.6)
                                .foregroundStyle(cmd.state.tint)
                            if cmd.attempts > 1 {
                                Text("×\(cmd.attempts)")
                                    .font(Theme.mono(9))
                                    .foregroundStyle(Theme.amber)
                            }
                        }
                        .padding(.vertical, 7)
                    }
                }
            }
            .instrumentCard(padding: 14, radius: 14)
        }
    }

    /// Any line the board prints while an attack runs is shown right here, and a
    /// one-tap rescan surfaces what the attack put on the air (the board stops
    /// scanning while it transmits, so new networks cannot appear on their own).
    @ViewBuilder
    private var liveTail: some View {
        if !engine.log.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                SectionHeader("Board output") {
                    Chip(text: "LIVE", tint: Theme.signal, filled: true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(engine.log.suffix(7)) { entry in
                        Text(entry.text)
                            .font(Theme.mono(10.5))
                            .foregroundStyle(entry.kind == .crash ? Theme.danger : Theme.textDim)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .instrumentCard(padding: 12, radius: 12)

                HStack(spacing: 9) {
                    Button {
                        Haptics.tap()
                        engine.stopScan()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "stop.fill").font(.system(size: 10, weight: .bold))
                            Text("Stop attack")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(InstrumentButtonStyle(kind: .secondary))

                    Button {
                        Haptics.tap()
                        engine.send("scanall")
                        router.tab = .recon
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .bold))
                            Text("Stop + scan")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(InstrumentButtonStyle(kind: .secondary))
                }
            }
            .padding(.top, 2)
        }
    }

    private var scopeNote: some View {
        Text("Transmit tools put frames on the air. Only run them against networks you own or have written authorization to test. The radio cannot scan while it transmits, so beacon-type attacks (rickroll, beacon spam) are visible on *another* device's Wi-Fi list while they run — not in this app's own scan.")
            .font(.system(size: 11))
            .foregroundStyle(Theme.textFaint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
    }
}

// MARK: - Tiles

private struct AttackTile: View {
    var spec: CommandSpec
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: spec.symbol)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(enabled ? Theme.danger : Theme.textFaint)
                    Spacer()
                    Image(systemName: enabled ? "arrow.up.right" : "lock")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(enabled ? Theme.textFaint : Theme.textFaint.opacity(0.7))
                }
                Text(spec.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(enabled ? Theme.text : Theme.textDim)
                Text(spec.command)
                    .font(Theme.mono(9.5))
                    .foregroundStyle(Theme.textFaint)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(enabled ? Theme.raised : Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(enabled ? Theme.danger.opacity(0.28) : Theme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.72)
        .accessibilityLabel("\(spec.title). \(spec.help)")
        .accessibilityHint(enabled ? "Opens confirm" : "Locked — authorize to transmit")
    }
}

private struct AttackWideTile: View {
    var spec: CommandSpec
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: spec.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(enabled ? Theme.danger : Theme.textFaint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(spec.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(enabled ? Theme.text : Theme.textDim)
                    Text(spec.command)
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.textFaint)
                }
                Spacer()
                Image(systemName: enabled ? "arrow.up.right" : "lock")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textFaint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(enabled ? Theme.raised : Theme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(enabled ? Theme.danger.opacity(0.28) : Theme.hairline, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.72)
        .accessibilityLabel("\(spec.title). \(spec.help)")
    }
}

// MARK: - Confirm

struct TransmitConfirmSheet: View {
    var spec: CommandSpec
    var target: AccessPoint?
    var onConfirm: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Chip(text: "TRANSMIT", tint: Theme.danger, filled: true)
                Spacer()
                Text("ONE TAP TO FIRE")
                    .font(Theme.mono(9, .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textFaint)
            }

            Text(spec.title)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Theme.text)

            VStack(alignment: .leading, spacing: 2) {
                KeyValueRow(key: "Command", value: spec.command, tint: Theme.amber)
                HairlineDivider()
                KeyValueRow(key: "Network", value: target?.displayName ?? "broadcast / none selected")
                HairlineDivider()
                KeyValueRow(key: "BSSID", value: target?.bssid ?? "—")
                HairlineDivider()
                KeyValueRow(key: "Channel", value: target.map { "\($0.channel)" } ?? "—")
            }
            .instrumentCard(padding: 14, radius: 12)

            Text(spec.help)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(InstrumentButtonStyle(kind: .secondary))
                    .frame(maxWidth: .infinity)

                Button {
                    onConfirm()
                    dismiss()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "bolt.fill").font(.system(size: 11, weight: .bold))
                        Text("Transmit")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(InstrumentButtonStyle(kind: .primary, tint: Theme.danger))
            }
        }
        .padding(20)
    }
}
