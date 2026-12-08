//
//  LanView.swift
//  LAN session console. Wave 0: raw verbs + channel plumbing. Waves 1-5 grow the
//  host table, flow log and actions inside this same screen.
//

import SwiftUI

struct LanView: View {
    @Environment(MarauderEngine.self) private var engine
    @State private var input = ""
    @FocusState private var focused: Bool

    private var lastStatus: String? {
        engine.lanLines.last { $0.hasPrefix("mode=") }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            output
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
        .task {
            // Ask once so the panel is never blank on entry.
            if engine.lanLines.isEmpty { engine.sendLan("lan status") }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("LAN SESSION")
                        .font(Theme.microLabel)
                        .tracking(1.6)
                        .foregroundStyle(Theme.textDim)
                    Text(lastStatus.map(Self.pretty) ?? "not started")
                        .font(Theme.mono(11))
                        .foregroundStyle(Theme.textFaint)
                }
                Spacer()
                Text("WAVE 0")
                    .font(Theme.mono(9, .semibold))
                    .tracking(1)
                    .foregroundStyle(Theme.cyan)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.cyan.opacity(0.12)))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quick, id: \.self) { verb in
                        Button {
                            Haptics.tap()
                            engine.sendLan(verb)
                        } label: {
                            Text(verb)
                                .font(Theme.mono(10.5))
                                .foregroundStyle(Theme.textDim)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Theme.raised))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var output: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 3) {
                if engine.lanLines.isEmpty {
                    InstrumentEmptyState(
                        symbol: "network",
                        title: "No LAN session",
                        message: "The engine is idle. `lan join <ssid> <psk>` associates to an AP you are authorized to test; `lan status` reports the session."
                    )
                }
                ForEach(Array(engine.lanLines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(Theme.mono(11))
                        .foregroundStyle(line.hasPrefix("err=") ? Theme.danger : Theme.textDim)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .scrollIndicators(.hidden)
        .background(Theme.surface.opacity(0.55))
        .overlay(alignment: .top) { HairlineDivider() }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text("lan")
                    .font(Theme.mono(11, .semibold))
                    .foregroundStyle(Theme.cyan)
                TextField("status", text: $input)
                    .font(Theme.mono(13))
                    .foregroundStyle(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(submit)
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.raised))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(focused ? Theme.cyan.opacity(0.6) : Theme.hairline, lineWidth: 1))

            Button(action: submit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(input.isEmpty ? Theme.textFaint : Theme.ink)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(input.isEmpty ? Theme.raised : Theme.cyan))
            }
            .buttonStyle(.plain)
            .disabled(input.isEmpty)
        }
        .padding(.horizontal, Theme.pad)
        .padding(.vertical, 10)
        .background(Theme.surface.overlay(alignment: .top) { HairlineDivider() })
    }

    private var quick: [String] {
        ["lan status", "lan help"]
    }

    private func submit() {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        engine.sendLan(raw.hasPrefix("lan ") ? raw : "lan \(raw)")
        input = ""
        Haptics.tap()
    }

    private static func pretty(_ status: String) -> String {
        var parts: [String] = []
        for pair in status.split(separator: " ") {
            let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "state": parts.append("state \(kv[1])")
            case "radio": parts.append("radio \(kv[1])")
            case "ip": if kv[1] != "-" { parts.append("ip \(kv[1])") }
            case "ch": if kv[1] != "0" { parts.append("ch \(kv[1])") }
            default: break
            }
        }
        return parts.isEmpty ? status : parts.joined(separator: " · ")
    }
}
