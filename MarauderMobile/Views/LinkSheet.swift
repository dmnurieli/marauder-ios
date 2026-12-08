//
//  LinkSheet.swift
//  Link health, board identity, the command queue and the two reliability
//  controls. This is the "is the instrument healthy?" panel.
//

import SwiftUI

struct LinkSheet: View {
    @Environment(MarauderEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var engine = engine

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                metrics
                boardCard
                reliability(engine: engine)
                queue
                actions
            }
            .padding(Theme.pad)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        .background(Theme.ink)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    StatusDot(color: engine.status.tint)
                    Text(engine.status.label)
                        .font(Theme.mono(11, .semibold))
                        .tracking(1.4)
                        .foregroundStyle(engine.status.tint)
                    if let kind = engine.linkKind {
                        Chip(text: kind.title.uppercased(), tint: Theme.textDim)
                    }
                }
                Text(engine.peer)
                    .font(Theme.mono(11.5))
                    .foregroundStyle(Theme.textDim)
            }
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.textDim)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Theme.raised))
            }
            .buttonStyle(.plain)
        }
    }

    private var metrics: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MetricTile(label: "Last byte",
                           value: engine.health.lastByteAge.isFinite
                                ? String(format: "%.1f", engine.health.lastByteAge) : "—",
                           unit: "s",
                           tint: ageTint)
                MetricTile(label: "Queue", value: "\(engine.queueDepth)", tint: engine.queueDepth > 0 ? Theme.amber : Theme.text)
            }
            HStack(spacing: 10) {
                MetricTile(label: "Lines in", value: "\(engine.health.linesIn)", tint: Theme.text)
                MetricTile(label: "Recoveries", value: "\(engine.recoveries)", tint: engine.recoveries > 0 ? Theme.amber : Theme.text)
            }
        }
    }

    private var ageTint: Color {
        let age = engine.health.lastByteAge
        if !age.isFinite { return Theme.textFaint }
        return age < 2 ? Theme.signal : (age > engine.stallTimeout ? Theme.danger : Theme.amber)
    }

    private var boardCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader("Board") {
                Button("Request info") {
                    engine.requestInfo()
                    Haptics.tap()
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.cyan)
            }
            .padding(.bottom, 6)
            KeyValueRow(key: "Firmware", value: engine.board.firmware ?? "—")
            HairlineDivider()
            KeyValueRow(key: "Version", value: engine.board.version ?? "—")
            HairlineDivider()
            KeyValueRow(key: "MAC", value: engine.board.mac ?? "—")
            HairlineDivider()
            KeyValueRow(key: "Chip", value: engine.board.device ?? "—")
        }
        .instrumentCard(padding: 14, radius: 14)
    }

    private func reliability(engine: MarauderEngine) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Reliability")
            Toggle(isOn: Binding(get: { engine.autoRecover }, set: { engine.autoRecover = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-recover a quiet board")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Theme.text)
                    Text("Sends `reboot` once when a running operation goes silent.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textFaint)
                }
            }
            .tint(Theme.signal)

            HairlineDivider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Stall window")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textDim)
                    Spacer()
                    Text("\(Int(engine.stallTimeout)) s")
                        .font(Theme.mono(12, .medium))
                        .foregroundStyle(Theme.text)
                }
                Slider(value: Binding(get: { engine.stallTimeout },
                                      set: { engine.stallTimeout = $0 }),
                       in: 2...15, step: 1)
                    .tint(Theme.amber)
            }

            if engine.stalled {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.amber)
                    Text("The board went quiet. If it does not answer, press RESET on the board or reseat the cable — the command queue is preserved.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.amber.opacity(0.09)))
            }
        }
        .instrumentCard(padding: 14, radius: 14)
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Recent commands")
            VStack(spacing: 0) {
                if engine.commands.isEmpty {
                    Text("Nothing sent yet.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.textFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                } else {
                    ForEach(engine.commands.suffix(8).reversed()) { cmd in
                        HStack(spacing: 9) {
                            Text(cmd.state.label)
                                .font(Theme.mono(8, .semibold))
                                .tracking(0.5)
                                .foregroundStyle(cmd.state.tint)
                                .frame(width: 62, alignment: .leading)
                            Text(cmd.text)
                                .font(Theme.mono(11))
                                .foregroundStyle(Theme.textDim)
                                .lineLimit(1)
                            Spacer()
                            if cmd.attempts > 1 {
                                Text("×\(cmd.attempts)")
                                    .font(Theme.mono(9))
                                    .foregroundStyle(Theme.amber)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            .instrumentCard(padding: 12, radius: 12)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                engine.sendReboot()
                Haptics.warning()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .bold))
                    Text("Reboot board")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(InstrumentButtonStyle(kind: .secondary))

            Button {
                engine.disconnect()
                dismiss()
            } label: {
                Text("Disconnect")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(InstrumentButtonStyle(kind: .primary, tint: Theme.danger))
        }
    }
}
