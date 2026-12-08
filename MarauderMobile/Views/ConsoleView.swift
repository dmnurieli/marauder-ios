//
//  ConsoleView.swift
//  The unfiltered board. If a line came off the port, it is here.
//

import SwiftUI

struct ConsoleView: View {
    @Environment(MarauderEngine.self) private var engine
    @State private var input = ""
    @State private var autoScroll = true
    @State private var filter: Filter = .all
    @FocusState private var focused: Bool

    enum Filter: String, CaseIterable {
        case all = "All"
        case ap = "APs"
        case station = "Clients"
        case probe = "Probes"
        case crash = "Errors"
        case system = "System"
    }

    private var visible: [LogEntry] {
        switch filter {
        case .all: return engine.log
        case .ap: return engine.log.filter { $0.kind == .ap }
        case .station: return engine.log.filter { $0.kind == .station }
        case .probe: return engine.log.filter { $0.kind == .probe || $0.kind == .beacon }
        case .crash: return engine.log.filter { $0.kind == .crash }
        case .system: return engine.log.filter { $0.kind == .boot || $0.kind == .sysinfo }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            logView
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { inputBar }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("SERIAL")
                        .font(Theme.microLabel)
                        .tracking(1.6)
                        .foregroundStyle(Theme.textDim)
                    Text("\(engine.health.linesIn) lines · \(engine.health.bytesIn) B in")
                        .font(Theme.mono(10.5))
                        .foregroundStyle(Theme.textFaint)
                        .monospacedDigit()
                }
                Spacer()
                Button {
                    autoScroll.toggle()
                    Haptics.tap()
                } label: {
                    Chip(text: autoScroll ? "LIVE" : "PAUSED",
                         tint: autoScroll ? Theme.signal : Theme.amber,
                         filled: autoScroll)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Filter.allCases, id: \.self) { f in
                        FilterChip(title: f.rawValue, isOn: filter == f) {
                            Haptics.tap(); filter = f
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Theme.pad)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: Log

    private var logView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(visible.suffix(1200)) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Text(entry.timecode)
                                .font(Theme.mono(8.5))
                                .foregroundStyle(Theme.textFaint.opacity(0.8))
                                .padding(.top, 2)
                            Text(entry.text)
                                .font(Theme.mono(11.5))
                                .foregroundStyle(entry.kind == .crash ? Theme.danger : textColor(entry.kind))
                                .textSelection(.enabled)
                        }
                        .id(entry.id)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .scrollIndicators(.hidden)
            .onChange(of: engine.log.count) {
                guard autoScroll, let last = visible.last else { return }
                withAnimation(.linear(duration: 0.12)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
        }
        .background(Theme.surface.opacity(0.55))
        .overlay(alignment: .top) { HairlineDivider() }
    }

    private func textColor(_ kind: LineKind) -> Color {
        switch kind {
        case .ap: return Theme.signal.opacity(0.92)
        case .station: return Theme.cyan.opacity(0.92)
        case .probe, .beacon: return Theme.amber.opacity(0.9)
        case .boot, .sysinfo: return Theme.textDim
        default: return Theme.text.opacity(0.85)
        }
    }

    // MARK: Input

    private var inputBar: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickCommands, id: \.self) { cmd in
                        Button {
                            engine.send(cmd)
                            Haptics.tap()
                        } label: {
                            Text(cmd)
                                .font(Theme.mono(10.5))
                                .foregroundStyle(Theme.textDim)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Theme.raised))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Theme.pad)
                .padding(.vertical, 8)
            }
            .background(Theme.surface)

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Text("›")
                        .font(Theme.mono(15, .semibold))
                        .foregroundStyle(Theme.textFaint)
                    TextField("command", text: $input)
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
                    .strokeBorder(focused ? Theme.textDim : Theme.hairline, lineWidth: 1))

                Button(action: submit) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(input.isEmpty ? Theme.textFaint : Theme.ink)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(input.isEmpty ? Theme.raised : Theme.signal))
                }
                .buttonStyle(.plain)
                .disabled(input.isEmpty)
            }
            .padding(.horizontal, Theme.pad)
            .padding(.vertical, 10)
            .background(Theme.surface.overlay(alignment: .top) { HairlineDivider() })
        }
    }

    private var quickCommands: [String] {
        ["list -a", "list -s", "info", "settings", "stopscan"]
    }

    private func submit() {
        let cmd = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        engine.send(cmd)
        input = ""
        Haptics.tap()
    }
}
