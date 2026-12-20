//
//  ChargerPlugView.swift
//  DynamicIsland
//
//  The connector that slides in on the charging HUD: a MagSafe 3 head that
//  snaps on with its LED lighting up, or a USB-C plug that pushes in.
//

import SwiftUI

/// Leading side of the charging HUD: the plug graphic with the port name and
/// the adapter's wattage beneath it.
struct ChargerConnectionLabel: View {
    let connection: ChargerConnection
    let isFull: Bool

    var body: some View {
        HStack(spacing: 8) {
            ChargerPlugView(port: connection.port, isFull: isFull)

            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                if let watts = connection.adapterWatts {
                    Text("\(watts, specifier: "%.0f") W")
                        .font(.system(size: 10.5))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: accessibilityText))
    }

    private var title: String {
        switch connection.port {
        case .magSafe: return "MagSafe"
        case .usbC: return "USB-C"
        }
    }

    private var accessibilityText: String {
        if let watts = connection.adapterWatts {
            return String(localized: "Charging via \(title), \(Int(watts)) watts")
        }
        return String(localized: "Charging via \(title)")
    }
}

/// The connector that slides in on the charging HUD, drawn in the same flat
/// style as the full-battery HUD's MagSafe indicator.
struct ChargerPlugView: View {
    let port: ChargerPort
    let isFull: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inserted = false
    @State private var ledOn = false

    var body: some View {
        ChargerConnectorGlyph(
            port: port,
            ledColor: isFull ? .green : .orange,
            ledOn: ledOn,
            plugOffset: inserted ? 0 : -10,
            plugOpacity: inserted ? 1 : 0,
            scale: 0.55
        )
        .onAppear(perform: playInsertion)
        .accessibilityHidden(true)
    }

    private func playInsertion() {
        guard !reduceMotion else {
            inserted = true
            ledOn = true
            return
        }

        let travel: Animation = port == .magSafe
            // The magnet pulls the head the last bit, with a small overshoot.
            ? .spring(response: 0.38, dampingFraction: 0.55)
            : .timingCurve(0.3, 0, 0.15, 1, duration: 0.42)

        withAnimation(travel.delay(0.08)) {
            inserted = true
        }
        withAnimation(.easeOut(duration: 0.3).delay(port == .magSafe ? 0.3 : 0.46)) {
            ledOn = true
        }
    }
}

/// A charger connector meeting the side of the Mac: cable, plug, then the
/// light edge on the right. At `scale` 1 it is the full-battery HUD's size.
struct ChargerConnectorGlyph: View {
    let port: ChargerPort
    var ledColor: Color = .orange
    var ledOn = true
    /// Moves the cable and plug, not the Mac's edge.
    var plugOffset: CGFloat = 0
    var plugOpacity: Double = 1
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 0) {
            plug
                .offset(x: plugOffset)
                .opacity(plugOpacity)

            // The side of the Mac. It lights up where a USB-C plug seats.
            Rectangle()
                .fill(.white.opacity(0.4))
                .overlay {
                    if port == .usbC {
                        Rectangle()
                            .fill(ledColor)
                            .frame(height: 12 * scale)
                            .shadow(color: ledColor, radius: 4 * scale)
                            .opacity(ledOn ? 0.9 : 0)
                    }
                }
                .frame(width: 3 * scale, height: 32 * scale)
        }
    }

    @ViewBuilder
    private var plug: some View {
        switch port {
        case .magSafe:
            HStack(spacing: 0) {
                Rectangle()
                    .fill(.gray.opacity(0.15))
                    .frame(width: 30 * scale, height: 5 * scale)

                ZStack {
                    RoundedRectangle(cornerRadius: 2 * scale)
                        .fill(.gray.opacity(0.2).gradient)
                        .frame(width: 30 * scale, height: 40 * scale)

                    Circle()
                        .fill(ledColor)
                        .shadow(color: ledColor, radius: 5 * scale)
                        .frame(width: 5 * scale, height: 5 * scale)
                        .opacity(ledOn ? 1 : 0.25)
                }
            }
        case .usbC:
            HStack(spacing: 0) {
                Rectangle()
                    .fill(.gray.opacity(0.15))
                    .frame(width: 30 * scale, height: 5 * scale)

                // Overmold, narrower and longer than the MagSafe head.
                RoundedRectangle(cornerRadius: 5 * scale)
                    .fill(.gray.opacity(0.2).gradient)
                    .frame(width: 26 * scale, height: 18 * scale)

                // The oval metal tip.
                Capsule()
                    .fill(.gray.opacity(0.32).gradient)
                    .overlay(
                        Capsule()
                            .fill(.black.opacity(0.35))
                            .frame(width: 5 * scale, height: 2 * scale)
                    )
                    .frame(width: 10 * scale, height: 11 * scale)
            }
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        ChargerConnectionLabel(connection: ChargerConnection(port: .magSafe, adapterWatts: 140), isFull: false)
        ChargerConnectionLabel(connection: ChargerConnection(port: .usbC, adapterWatts: 65), isFull: false)
    }
    .padding(30)
    .background(.black)
}
