//
//  Components.swift
//  Small parts used across screens. Each one exists because the same idea
//  appears three or more times: signal meters, status dots, chips, readouts.
//

import SwiftUI

// MARK: - Status dot

struct StatusDot: View {
    var color: Color
    var pulsing: Bool = false
    @State private var animate = false

    var body: some View {
        ZStack {
            if pulsing {
                Circle()
                    .stroke(color.opacity(0.45), lineWidth: 1.5)
                    .scaleEffect(animate ? 2.1 : 1)
                    .opacity(animate ? 0 : 1)
            }
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.7), radius: 4)
        }
        .frame(width: 12, height: 12)
        .onAppear {
            guard pulsing else { return }
            withAnimation(.easeOut(duration: 1.5).repeatForever(autoreverses: false)) {
                animate = true
            }
        }
    }
}

// MARK: - Signal meter

struct SignalBars: View {
    var strength: SignalStrength
    var height: CGFloat = 22
    var showsEmpty: Bool = true

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<4, id: \.self) { i in
                let filled = i < max(strength.bars, showsEmpty ? 1 : 0)
                RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                    .fill(filled ? strength.tint.opacity(i < strength.bars ? 1 : 0.22) : Theme.hairline)
                    .frame(width: 3, height: height * (0.36 + 0.22 * CGFloat(i)))
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("Signal \(strength.bars) of 4")
    }
}

// MARK: - Chips

struct Chip: View {
    var text: String
    var tint: Color = Theme.textDim
    var filled: Bool = false
    var mono: Bool = true

    var body: some View {
        Text(text)
            .font(mono ? Theme.mono(10, .medium) : Theme.microLabel)
            .tracking(mono ? 0.3 : 0.9)
            .foregroundStyle(filled ? Theme.ink : tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(filled ? tint : tint.opacity(0.12))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(tint.opacity(filled ? 0 : 0.28), lineWidth: 1)
            )
    }
}

struct FilterChip: View {
    var title: String
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isOn ? Theme.ink : Theme.textDim)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    Capsule(style: .continuous)
                        .fill(isOn ? Theme.text : Theme.raised)
                )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Readouts

struct MetricTile: View {
    var label: String
    var value: String
    var unit: String? = nil
    var tint: Color = Theme.text
    var wide: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            MicroLabel(text: label)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(Theme.mono(22, .medium))
                    .foregroundStyle(tint)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let unit {
                    Text(unit)
                        .font(Theme.mono(10, .regular))
                        .foregroundStyle(Theme.textFaint)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }
}

struct KeyValueRow: View {
    var key: String
    var value: String
    var tint: Color = Theme.text
    var mono: Bool = true

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(key)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textDim)
            Spacer(minLength: 12)
            Text(value)
                .font(mono ? Theme.mono(12.5, .medium) : .system(size: 13, weight: .medium))
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .padding(.vertical, 7)
    }
}

struct HairlineDivider: View {
    var color: Color = Theme.hairline
    var body: some View {
        Rectangle().fill(color).frame(height: 1)
    }
}

// MARK: - Section header

struct SectionHeader: View {
    var title: String
    var trailing: AnyView? = nil

    init(_ title: String) {
        self.title = title
        self.trailing = nil
    }

    init<T: View>(_ title: String, @ViewBuilder trailing: () -> T) {
        self.title = title
        self.trailing = AnyView(trailing())
    }

    var body: some View {
        HStack(alignment: .center) {
            MicroLabel(text: title)
            Spacer()
            if let trailing { trailing }
        }
    }
}

// MARK: - Press and hold (transmit confirmation without an accidental tap)

struct HoldToFireButton: View {
    var title: String
    var subtitle: String?
    var tint: Color = Theme.danger
    var enabled: Bool
    var onFire: () -> Void

    @State private var progress: CGFloat = 0
    @State private var holding = false
    @State private var timer: Timer?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(enabled ? 0.14 : 0.05))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(enabled ? 0.55 : 0.18), lineWidth: 1)

            GeometryReader { geo in
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(tint.opacity(0.30))
                    .frame(width: geo.size.width * progress)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(enabled ? tint : Theme.textFaint)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.mono(10.5))
                        .foregroundStyle(Theme.textFaint)
                }
            }
        }
        .frame(height: 62)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in startHold() }
                .onEnded { _ in cancelHold() }
        )
        .opacity(enabled ? 1 : 0.6)
        .allowsHitTesting(enabled)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityHint("Hold to transmit")
        .accessibilityAddTraits(.isButton)
    }

    private func startHold() {
        guard enabled, !holding else { return }
        holding = true
        Haptics.tap()
        progress = 0
        withAnimation(.linear(duration: 0.65)) { progress = 1 }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: false) { _ in
            guard holding else { return }
            holding = false
            Haptics.fire()
            onFire()
            withAnimation(.easeOut(duration: 0.25)) { progress = 0 }
        }
    }

    private func cancelHold() {
        guard holding else { return }
        holding = false
        timer?.invalidate(); timer = nil
        withAnimation(.easeOut(duration: 0.18)) { progress = 0 }
    }
}

// MARK: - Empty state

struct InstrumentEmptyState: View {
    var symbol: String
    var title: String
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.textFaint)
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textDim)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(InstrumentButtonStyle(kind: .secondary))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .padding(.horizontal, 24)
    }
}

// MARK: - USB-C glyph (connect screen)

struct USCLinkGlyph: View {
    var active: Bool
    @State private var pulse = false

    var body: some View {
        Canvas { ctx, size in
            let h = size.height
            let midY = h * 0.56
            let boardRect = CGRect(x: size.width * 0.06, y: midY - 40, width: 96, height: 78)
            let phoneRect = CGRect(x: size.width * 0.74, y: midY - 52, width: 74, height: 104)

            // Board
            ctx.fill(Path(roundedRect: boardRect, cornerRadius: 12), with: .color(Theme.raised))
            ctx.stroke(Path(roundedRect: boardRect, cornerRadius: 12),
                       with: .color(Theme.hairlineBright), lineWidth: 1.2)
            // Module can
            let can = CGRect(x: boardRect.minX + 26, y: midY - 21, width: 44, height: 42)
            ctx.fill(Path(roundedRect: can, cornerRadius: 4), with: .color(Theme.surface))
            ctx.stroke(Path(roundedRect: can, cornerRadius: 4),
                       with: .color(Theme.hairline), lineWidth: 1)
            // Chip
            ctx.fill(Path(roundedRect: CGRect(x: can.midX - 8, y: midY - 8, width: 16, height: 16), cornerRadius: 2.5),
                     with: .color(active ? Theme.signal : Theme.textFaint))
            // Pin rows
            for i in 0..<5 {
                let y = can.minY + 6 + CGFloat(i) * 7.5
                ctx.fill(Path(CGRect(x: can.minX - 5, y: y, width: 4, height: 3)),
                         with: .color(Theme.hairlineBright))
                ctx.fill(Path(CGRect(x: can.maxX + 1, y: y, width: 4, height: 3)),
                         with: .color(Theme.hairlineBright))
            }
            // Antenna trace
            var ant = Path()
            ant.move(to: CGPoint(x: boardRect.minX + 12, y: boardRect.minY + 12))
            ant.addLine(to: CGPoint(x: boardRect.minX + 12, y: boardRect.minY + 4))
            ctx.stroke(ant, with: .color(Theme.hairlineBright), lineWidth: 1.2)

            // Phone
            ctx.fill(Path(roundedRect: phoneRect, cornerRadius: 16), with: .color(Theme.raised))
            ctx.stroke(Path(roundedRect: phoneRect, cornerRadius: 16),
                       with: .color(Theme.hairlineBright), lineWidth: 1.2)
            let screen = phoneRect.insetBy(dx: 5, dy: 5)
            ctx.fill(Path(roundedRect: screen, cornerRadius: 12), with: .color(Theme.ink))
            if active {
                ctx.fill(Path(roundedRect: screen.insetBy(dx: 8, dy: 26), cornerRadius: 4),
                         with: .color(Theme.signal.opacity(0.16)))
            }
            // Notch
            ctx.fill(Path(roundedRect: CGRect(x: phoneRect.midX - 12, y: phoneRect.minY + 6, width: 24, height: 5),
                          cornerRadius: 2.5),
                     with: .color(Theme.hairlineBright))

            // Cable: a gentle sag from the board's edge to the phone's socket.
            let startPoint = CGPoint(x: boardRect.maxX + 2, y: midY)
            let endPoint = CGPoint(x: phoneRect.minX - 2, y: midY)
            var cable = Path()
            cable.move(to: startPoint)
            cable.addCurve(to: endPoint,
                           control1: CGPoint(x: startPoint.x + 60, y: midY + 26),
                           control2: CGPoint(x: endPoint.x - 60, y: midY + 26))
            ctx.stroke(cable, with: .color(Theme.hairlineBright), lineWidth: 1.6)

            // USB-C plugs at both ends
            for p in [startPoint, endPoint] {
                let plug = CGRect(x: p.x - 5, y: p.y - 6, width: 10, height: 12)
                ctx.fill(Path(roundedRect: plug, cornerRadius: 3),
                         with: .color(active ? Theme.signal : Theme.textFaint))
            }

            // Travelling packets
            if active {
                for i in 0..<3 {
                    let base = pulse ? 0.0 : 1.0
                    let t = (base + Double(i) / 3.0).truncatingRemainder(dividingBy: 1.0)
                    let p = cubicPoint(startPoint, endPoint, midY: midY, t: t)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)),
                             with: .color(Theme.signal))
                }
            }
        }
        .frame(height: 118)
        .onAppear {
            withAnimation(.linear(duration: 1.8).repeatForever(autoreverses: false)) {
                pulse = true
            }
        }
    }

    /// Point on the same cubic used for the cable, so the packets ride the wire.
    private func cubicPoint(_ a: CGPoint, _ b: CGPoint, midY: CGFloat, t: Double) -> CGPoint {
        let c1 = CGPoint(x: a.x + 60, y: midY + 26)
        let c2 = CGPoint(x: b.x - 60, y: midY + 26)
        let mt = 1 - t
        let x = mt * mt * mt * a.x + 3 * mt * mt * t * c1.x + 3 * mt * t * t * c2.x + t * t * t * b.x
        let y = mt * mt * mt * a.y + 3 * mt * mt * t * c1.y + 3 * mt * t * t * c2.y + t * t * t * b.y
        return CGPoint(x: x, y: y)
    }
}
