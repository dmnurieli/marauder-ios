//
//  ConnectView.swift
//  The "plug it in" screen. It is also the whole onboarding story: what the app
//  is, what the cable does, and what the board must be running.
//

import SwiftUI

struct ConnectView: View {
    @Environment(MarauderEngine.self) private var engine
    @AppStorage("bridgeURL") private var bridgeURLString = ""
    @State private var devices: [MidiTransport.DiscoveredDevice] = []
    @State private var connectingKind: LinkKind?
    @State private var scanTimer: Timer?

    private var marauderDevice: MidiTransport.DiscoveredDevice? {
        devices.first(where: \.isMarauder) ?? (devices.count == 1 ? devices.first : nil)
    }

    private var bridgeURL: URL? {
        var raw = bridgeURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.contains("://") { raw = "ws://" + raw }
        if !raw.contains("/ws"), var comps = URLComponents(string: raw) {
            comps.path = comps.path.isEmpty ? "/ws" : comps.path
            return comps.url
        }
        return URL(string: raw)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                usbCard
                bridgeCard
                demoCard
                safetyFooter
            }
            .padding(.horizontal, Theme.pad)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.hidden)
        .background(Theme.ink)
        .onAppear(perform: startScanning)
        .onDisappear { scanTimer?.invalidate(); scanTimer = nil }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 5) {
                Text("MARAUDER")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(5.5)
                    .foregroundStyle(Theme.text)
                Text("FIELD CONSOLE · iOS")
                    .font(Theme.microLabel)
                    .tracking(2.2)
                    .foregroundStyle(Theme.textFaint)
            }
            Spacer()
            Text("v1.0")
                .font(Theme.mono(10.5))
                .foregroundStyle(Theme.textFaint)
        }
        .padding(.top, 4)
    }

    // MARK: USB

    private var usbCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            USCLinkGlyph(active: marauderDevice != nil)

            VStack(alignment: .leading, spacing: 6) {
                Text("Connect over USB-C")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text("Plug the ESP32-S3 into the phone with a USB-C cable. Power and the console ride the same cable.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                StatusDot(color: marauderDevice != nil ? Theme.signal : Theme.textFaint,
                          pulsing: marauderDevice == nil)
                Text(marauderDevice?.name ?? "Waiting for the board")
                    .font(Theme.mono(11.5, .medium))
                    .foregroundStyle(marauderDevice != nil ? Theme.signal : Theme.textFaint)
                    .lineLimit(1)
                Spacer()
                if marauderDevice != nil {
                    Chip(text: "USB MIDI", tint: Theme.signal)
                }
            }

            Button {
                guard let device = marauderDevice else { return }
                _ = device
                connectingKind = .usbMIDI
                Task {
                    await engine.connect(.usbMIDI)
                    connectingKind = nil
                }
            } label: {
                HStack {
                    if connectingKind == .usbMIDI { ProgressView().tint(Theme.ink) }
                    Text(connectingKind == .usbMIDI ? "Linking…" : "Connect USB-C")
                    Spacer()
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(InstrumentButtonStyle(kind: .primary, tint: Theme.signal))
            .disabled(marauderDevice == nil || connectingKind != nil)
            .opacity(marauderDevice == nil ? 0.55 : 1)

            Text("The board must run the Marauder USB bridge build — stock Marauder only speaks CDC serial, which iOS does not expose. Use the network bridge below for a stock board.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .instrumentCard(padding: 18, radius: 20)
    }

    // MARK: Bridge

    private var bridgeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader("Network bridge")
                if engine.status == .failed("Bridge unreachable") {
                    Chip(text: "FAILED", tint: Theme.danger)
                }
            }

            Text("Same console over WebSocket — point it at an ESP32-S3 running the Wi-Fi bridge, or at the Mac rf-bridge with the board on USB.")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textDim)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                TextField("192.168.4.1:81/ws", text: $bridgeURLString)
                    .font(Theme.mono(13))
                    .foregroundStyle(Theme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Theme.raised)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Theme.hairlineBright, lineWidth: 1)
                    )

                Button {
                    guard let url = bridgeURL else { return }
                    connectingKind = .bridge
                    Task {
                        await engine.connect(.bridge, bridgeURL: url)
                        connectingKind = nil
                    }
                } label: {
                    if connectingKind == .bridge {
                        ProgressView().tint(Theme.text)
                    } else {
                        Text("Link")
                    }
                }
                .buttonStyle(InstrumentButtonStyle(kind: .secondary))
                .disabled(bridgeURL == nil || connectingKind != nil)
            }
        }
        .instrumentCard(padding: 18, radius: 18)
    }

    // MARK: Demo

    private var demoCard: some View {
        Button {
            connectingKind = .demo
            Task {
                await engine.connect(.demo)
                connectingKind = nil
            }
        } label: {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.raised)
                        .frame(width: 44, height: 44)
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(Theme.cyan)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Explore the demo board")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("A simulated S3 with live scans. No hardware.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textDim)
                }
                Spacer()
                if connectingKind == .demo {
                    ProgressView().tint(Theme.textDim)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textFaint)
                }
            }
            .instrumentCard(padding: 14, radius: 18)
        }
        .buttonStyle(.plain)
    }

    private var safetyFooter: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.signal)
            Text("Passive by default. Every transmit command stays locked behind an authorization switch and a confirm step.")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.textFaint)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
    }

    // MARK: Discovery

    private func startScanning() {
        refresh()
        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in refresh() }
        }
    }

    private func refresh() {
        devices = MidiTransport.discoveredDevices()
        OuiDB.shared.loadBundledManufIfNeeded()
    }
}
