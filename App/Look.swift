import SwiftUI
import UIKit

enum Look {
    static let wall = shade((0.914, 0.925, 0.933), (0.063, 0.082, 0.106))
    static let wallLow = shade((0.827, 0.847, 0.863), (0.035, 0.047, 0.063))
    static let ink = shade((0.082, 0.118, 0.157), (0.933, 0.945, 0.957))
    static let quiet = shade((0.310, 0.361, 0.412), (0.635, 0.678, 0.718))
    static let raised = shade((0.976, 0.980, 0.984), (0.114, 0.141, 0.173))
    static let accent = shade((0.635, 0.365, 0.000), (1.000, 0.761, 0.400))
    static let glow = Color(red: 1.0, green: 0.78, blue: 0.42)
    static let record = Color(red: 0.85, green: 0.18, blue: 0.16)

    private static func shade(_ l: (Double, Double, Double), _ d: (Double, Double, Double)) -> Color {
        Color(uiColor: UIColor { t in let c = t.userInterfaceStyle == .dark ? d : l; return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1) })
    }
}

struct Wall: View {
    var body: some View {
        LinearGradient(colors: [Look.wall, Look.wallLow], startPoint: .top, endPoint: .bottom).ignoresSafeArea().accessibilityHidden(true)
    }
}

struct Solid: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View {
        c.label.font(.headline).frame(maxWidth: .infinity, minHeight: 52)
            .foregroundStyle(scheme == .dark ? Color(red: 0.1, green: 0.08, blue: 0.04) : .white)
            .background(Look.accent.opacity(on ? 1 : 0.4), in: .rect(cornerRadius: 16))
            .scaleEffect(c.isPressed ? 0.97 : 1).animation(.snappy(duration: 0.2), value: c.isPressed)
    }
}

/// The user's own camera, drawn: a white bulb with a screw cap and a round black face. `look` turns its face.
struct Bulb: View {
    var look: CGSize = .zero
    var lit: Bool
    var searching = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let r = min(g.size.width, g.size.height / 1.42) / 2
            ZStack {
                Circle().fill(RadialGradient(colors: [Look.glow.opacity(0.55), Look.glow.opacity(0)], center: .center, startRadius: r * 0.7, endRadius: r * 1.75))
                    .frame(width: r * 3.6, height: r * 3.6).opacity(lit ? 1 : 0).offset(y: r * 0.4)
                cap(r).offset(y: -r * 0.93)
                Circle().fill(RadialGradient(colors: [.white, Color(white: 0.93), Color(white: 0.74)], center: .init(x: 0.36, y: 0.26), startRadius: 0, endRadius: r * 1.75))
                    .frame(width: r * 2, height: r * 2).shadow(color: .black.opacity(0.28), radius: r * 0.16, y: r * 0.12).offset(y: r * 0.4)
                face(r).offset(x: look.width * r * 0.34, y: r * 0.4 + look.height * r * 0.34)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .animation(.easeInOut(duration: 0.8), value: lit)
        .accessibilityHidden(true)
    }
    private func cap(_ r: CGFloat) -> some View {
        VStack(spacing: r * 0.025) {
            RoundedRectangle(cornerRadius: r * 0.05).fill(Color(white: 0.24)).frame(width: r * 0.3, height: r * 0.09)
            ForEach(0..<3, id: \.self) { _ in
                Capsule().fill(LinearGradient(colors: [Color(white: 0.5), Color(white: 0.93), Color(white: 0.62), Color(white: 0.4)], startPoint: .leading, endPoint: .trailing))
                    .frame(width: r * 0.62, height: r * 0.105).rotationEffect(.degrees(-3))
            }
            UnevenRoundedRectangle(topLeadingRadius: r * 0.1, bottomLeadingRadius: r * 0.3, bottomTrailingRadius: r * 0.3, topTrailingRadius: r * 0.1)
                .fill(LinearGradient(colors: [Color(white: 0.8), .white, Color(white: 0.76)], startPoint: .leading, endPoint: .trailing)).frame(width: r * 0.92, height: r * 0.42)
        }
    }
    private func face(_ r: CGFloat) -> some View {
        ZStack {
            Circle().fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.04)], startPoint: .top, endPoint: .bottom)).frame(width: r * 1.24)
            TimelineView(.animation(paused: !searching || still)) { t in
                let turn = searching && !still ? t.date.timeIntervalSinceReferenceDate * 1.4 : 0
                ZStack { ForEach(0..<8, id: \.self) { i in
                    let a = Double(i) / 8 * 2 * .pi
                    let near = searching ? pow(max(0, cos(a - turn)), 3) : (lit ? 0.75 : 0.12)
                    Circle().fill(Color(white: 0.3)).overlay(Circle().fill(Look.glow.opacity(near)))
                        .frame(width: r * 0.105).offset(x: cos(a) * r * 0.47, y: sin(a) * r * 0.47)
                } }
                .frame(width: r * 1.24, height: r * 1.24)
            }
            Circle().fill(Color(white: 0.09)).overlay(Circle().stroke(Color(white: 0.32), lineWidth: r * 0.025)).frame(width: r * 0.58)
            Circle().fill(RadialGradient(colors: [Color(red: 0.2, green: 0.3, blue: 0.46), Color(red: 0.03, green: 0.05, blue: 0.1)], center: .init(x: 0.4, y: 0.35), startRadius: 0, endRadius: r * 0.24)).frame(width: r * 0.38)
            Circle().fill(.white.opacity(0.8)).frame(width: r * 0.07).offset(x: -r * 0.08, y: -r * 0.09)
        }
        .scaleEffect(x: 1 - abs(look.width) * 0.12, y: 1 - abs(look.height) * 0.12)
    }
}
