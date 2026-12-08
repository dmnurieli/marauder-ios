//
//  ScopeView.swift
//  CSI body radar: a 2D scope driven by channel-state amplitudes. Real frames
//  arrive only when the CSI firmware is flashed and a partner radio is talking;
//  the simulator feeds the same detector so the view can be trusted either way.
//

import SwiftUI

struct ScopeView: View {
    @Environment(MarauderEngine.self) private var engine
    @State private var simulate = false

    private var readout: RadarReadout { engine.radar }

    private var stateWord: String {
        if readout.packets == 0 { return "NO SIGNAL" }
        if !readout.calibrated { return "CALIBRATING" }
        return readout.intensity > 0.34 ? "MOTION" : "QUIET"
    }

    private var stateTint: Color {
        if readout.packets == 0 { return Theme.textFaint }
        if !readout.calibrated { return Theme.amber }
        return readout.intensity > 0.34 ? Theme.danger : Theme.signal
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                scopeCard
                metrics
                simulateCard
                csiNote
            }
            .padding(.horizontal, Theme.pad)
            .padding(.top, 16)
            .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
        .onDisappear {
            if simulate { engine.setRadarSimulation(false); simulate = false }
        }
    }

    // MARK: Scope

    private var scopeCard: some View {
        VStack(spacing: 14) {
            HStack {
                SectionHeader("Body radar")
                HStack(spacing: 6) {
                    StatusDot(color: stateTint, pulsing: stateWord == "MOTION")
                    Text(stateWord)
                        .font(Theme.mono(10, .semibold))
                        .tracking(1.2)
                        .foregroundStyle(stateTint)
                }
            }

            GeometryReader { geo in
                let side = min(geo.size.width, 320)
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    Canvas { ctx, size in
                        draw(in: &ctx, size: size, date: timeline.date)
                    }
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)

            intensityBar
        }
        .instrumentCard(padding: 16, radius: 20)
    }

    private func draw(in ctx: inout GraphicsContext, size: CGSize, date: Date) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 - 6
        let circle = CGRect(x: center.x - radius, y: center.y - radius,
                            width: radius * 2, height: radius * 2)

        // Dish
        ctx.fill(Path(ellipseIn: circle),
                 with: .radialGradient(
                    Gradient(colors: [Theme.signal.opacity(0.07), Theme.signal.opacity(0.015), .clear]),
                    center: center, startRadius: 0, endRadius: radius))

        // Rings
        for i in 1...4 {
            let r = radius * CGFloat(i) / 4
            let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
            ctx.stroke(Path(ellipseIn: rect),
                       with: .color(Theme.hairline.opacity(i == 4 ? 0.9 : 0.55)),
                       lineWidth: i == 4 ? 1.2 : 0.75)
        }

        // Crosshair
        var horiz = Path()
        horiz.move(to: CGPoint(x: center.x - radius, y: center.y))
        horiz.addLine(to: CGPoint(x: center.x + radius, y: center.y))
        var vert = Path()
        vert.move(to: CGPoint(x: center.x, y: center.y - radius))
        vert.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        ctx.stroke(horiz, with: .color(Theme.hairline.opacity(0.5)), lineWidth: 0.6)
        ctx.stroke(vert, with: .color(Theme.hairline.opacity(0.5)), lineWidth: 0.6)

        // Bearing ticks
        for deg in stride(from: 0, to: 360, by: 15) {
            let a = Double(deg) * .pi / 180
            let cosA = CGFloat(Foundation.cos(a))
            let sinA = CGFloat(Foundation.sin(a))
            let inner = radius * (deg % 45 == 0 ? 0.92 : 0.96)
            var tick = Path()
            tick.move(to: CGPoint(x: center.x + cosA * inner, y: center.y + sinA * inner))
            tick.addLine(to: CGPoint(x: center.x + cosA * radius, y: center.y + sinA * radius))
            ctx.stroke(tick, with: .color(Theme.hairlineBright.opacity(deg % 90 == 0 ? 0.9 : 0.45)),
                       lineWidth: 0.8)
        }

        // Sweep: a filled sector that fades into the dish, with a bright leading
        // edge — closer to a real PPI scope than a fan of lines.
        let period: Double = 4.2
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
        let angle = phase * 2 * .pi
        let trail = 0.85

        var sector = Path()
        sector.move(to: center)
        sector.addArc(center: center, radius: radius,
                      startAngle: .radians(angle - trail), endAngle: .radians(angle),
                      clockwise: false)
        sector.closeSubpath()
        ctx.fill(sector, with: .radialGradient(
            Gradient(colors: [Theme.signal.opacity(0.015), Theme.signal.opacity(0.16)]),
            center: center, startRadius: 0, endRadius: radius))

        var edge = Path()
        edge.move(to: center)
        edge.addLine(to: CGPoint(x: center.x + CGFloat(Foundation.cos(angle)) * radius,
                                 y: center.y + CGFloat(Foundation.sin(angle)) * radius))
        ctx.stroke(edge, with: .color(Theme.signal.opacity(0.85)), lineWidth: 1.4)
        ctx.drawLayer { glow in
            glow.addFilter(.blur(radius: 6))
            glow.stroke(edge, with: .color(Theme.signal.opacity(0.55)), lineWidth: 3)
        }

        // Contact: brighter and closer to the middle as motion rises.
        let intensity = max(0, min(1, readout.intensity))
        let shown = readout.packets > 0 ? intensity : 0
        let contactAngle = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 40) / 40 * 2 * .pi
        let distance = radius * (0.68 - 0.42 * shown)
        let contact = CGPoint(x: center.x + CGFloat(Foundation.cos(contactAngle)) * distance,
                              y: center.y + CGFloat(Foundation.sin(contactAngle)) * distance)
        let blobRadius = 8 + 26 * shown

        if shown > 0.02 {
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: 14 + 10 * shown))
                let rect = CGRect(x: contact.x - blobRadius, y: contact.y - blobRadius,
                                  width: blobRadius * 2, height: blobRadius * 2)
                layer.fill(Path(ellipseIn: rect), with: .color(Theme.danger.opacity(0.55 + 0.4 * shown)))
            }
            let core = CGRect(x: contact.x - 3.5, y: contact.y - 3.5, width: 7, height: 7)
            ctx.fill(Path(ellipseIn: core), with: .color(Theme.danger))
            // Lock ring
            let lock = CGRect(x: contact.x - blobRadius - 5, y: contact.y - blobRadius - 5,
                              width: (blobRadius + 5) * 2, height: (blobRadius + 5) * 2)
            ctx.stroke(Path(ellipseIn: lock),
                       with: .color(Theme.danger.opacity(0.35 + 0.3 * shown)), lineWidth: 0.9)
        } else if readout.packets > 0 {
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)),
                     with: .color(Theme.signal.opacity(0.8)))
        }
    }

    private var intensityBar: some View {
        VStack(spacing: 7) {
            HStack {
                Text("MOTION ENERGY")
                    .font(Theme.mono(9, .semibold))
                    .tracking(1.2)
                    .foregroundStyle(Theme.textFaint)
                Spacer()
                Text(readout.packets == 0 ? "—" : "\(Int(readout.intensity * 100))%")
                    .font(Theme.mono(11, .medium))
                    .foregroundStyle(stateTint)
                    .monospacedDigit()
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(Theme.raised)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(colors: [Theme.signal, Theme.amber, Theme.danger],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(0, geo.size.width * (readout.packets == 0 ? 0 : readout.intensity)))
                        .animation(.easeOut(duration: 0.2), value: readout.intensity)
                }
            }
            .frame(height: 8)

            if readout.packets > 0 && !readout.calibrated {
                Text("Baseline \(Int(readout.calibrationProgress * 100))% — keep the room still")
                    .font(Theme.mono(9.5))
                    .foregroundStyle(Theme.amber)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: Metrics

    private var metrics: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                MetricTile(label: "Packets/s", value: String(format: "%.1f", readout.pps), tint: Theme.text)
                MetricTile(label: "Frames", value: "\(readout.packets)", tint: Theme.text)
            }
            HStack(spacing: 10) {
                MetricTile(label: "RSSI", value: readout.packets == 0 ? "—" : "\(readout.rssi)", unit: "dBm",
                           tint: readout.packets == 0 ? Theme.textFaint : Theme.signal)
                MetricTile(label: "Channel", value: readout.packets == 0 ? "—" : "\(readout.channel)", tint: Theme.text)
            }
            if readout.packets > 0 {
                HStack {
                    MicroLabel(text: "Source MAC")
                    Spacer()
                    Text(readout.mac)
                        .font(Theme.mono(11.5))
                        .foregroundStyle(Theme.textDim)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    // MARK: Simulate

    private var simulateCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(
                get: { simulate },
                set: { on in
                    simulate = on
                    engine.setRadarSimulation(on)
                    Haptics.tap()
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Simulate motion")
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text("Eight quiet seconds, then a walker crosses the room.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textFaint)
                }
            }
            .tint(Theme.signal)
        }
        .instrumentCard()
    }

    private var csiNote: some View {
        Text("Real CSI only streams when the board runs the CSI firmware and a partner radio is associated with `CSI-RADAR`. With Marauder flashed, this view stays quiet unless you simulate.")
            .font(.system(size: 11))
            .foregroundStyle(Theme.textFaint)
            .fixedSize(horizontal: false, vertical: true)
    }
}
