import SwiftUI

struct MoveTab: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 8)
            Joystick().frame(maxWidth: 280, maxHeight: 310)
            Spacer(minLength: 8)
            Actions(compact: false).padding(.bottom, 12)
        }
    }
}

/// Drag the bulb and the real camera turns the same way until you let go.
struct Joystick: View {
    @Environment(AppModel.self) private var model
    @State private var look = CGSize.zero
    private var ready: Bool { model.state == .live }
    private let arrows: [(Turn, String, String, CGFloat, CGFloat)] = [(.up, "chevron.up", "Turn up", 0, -1), (.down, "chevron.down", "Turn down", 0, 1), (.left, "chevron.left", "Turn left", -1, 0), (.right, "chevron.right", "Turn right", 1, 0)]

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width, g.size.height * 0.92), r = w * 0.27
            ZStack {
                Bulb(look: shown, lit: ready, searching: [.searching, .connecting, .renewing].contains(model.state))
                    .frame(width: r * 2, height: r * 2.84)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                        guard ready else { return }
                        let x = v.translation.width / r, y = v.translation.height / r, n = max(1, hypot(x, y))
                        withAnimation(.interactiveSpring) { look = CGSize(width: x / n, height: y / n) }
                        model.turn(hypot(x, y) < 0.3 ? nil : abs(x) > abs(y) ? (x > 0 ? .right : .left) : (y > 0 ? .down : .up))
                    }.onEnded { _ in model.turn(nil); withAnimation(.spring(duration: 0.5, bounce: 0.35)) { look = .zero } })
                ForEach(arrows, id: \.1) { a in
                    Image(systemName: a.1).font(.system(size: max(17, w * 0.075), weight: .bold))
                        .foregroundStyle(model.turning == a.0 ? Look.accent : Look.ink).opacity(ready ? 1 : 0.35)
                        .scaleEffect(model.turning == a.0 ? 1.3 : 1)
                        .frame(width: max(44, w * 0.2), height: max(44, w * 0.2)).contentShape(.rect)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if ready { model.turn(a.0) } }.onEnded { _ in model.turn(nil) })
                        .accessibilityElement().accessibilityLabel(a.2).accessibilityAddTraits(.isButton).accessibilityAction { if ready { model.nudge(a.0) } }
                        .offset(x: a.3 * w * 0.41, y: a.4 * w * 0.49 + (a.3 == 0 ? 0 : r * 0.4))
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .animation(.snappy(duration: 0.25), value: model.turning)
        }
        .onChange(of: model.state) { _, s in if s != .live { model.turn(nil); look = .zero } }
        .onDisappear { model.turn(nil) }
    }
    private var shown: CGSize {
        if look != .zero { return look }
        switch model.turning { case .up: return CGSize(width: 0, height: -0.9); case .down: return CGSize(width: 0, height: 0.9); case .left: return CGSize(width: -0.9, height: 0); case .right: return CGSize(width: 0.9, height: 0); case nil: return .zero }
    }
}

/// Sound, photo, talk, record and picture quality.
struct Actions: View {
    let compact: Bool
    @Environment(AppModel.self) private var model
    private var size: CGFloat { compact ? 48 : 56 }
    var body: some View {
        @Bindable var model = model
        let live = model.state == .live, rec = model.recordingSince != nil
        HStack(alignment: .top, spacing: compact ? 10 : 6) {
            item(model.hearing ? "speaker.wave.2.fill" : "speaker.slash.fill", model.hearing ? "Sound on" : "Sound off", on: model.hearing) { model.hearing.toggle() }
            item("camera.fill", "Photo") { model.photo() }.disabled(!live)
            TalkButton(compact: compact).disabled(!live || model.moment != nil)
            item(rec ? "stop.fill" : "record.circle", rec ? "Stop" : "Record", red: rec) { model.record() }.disabled(!live)
            item(nil, model.sharp ? "Sharp" : "Light", on: false) { model.sharp.toggle() }.disabled(!live)
                .accessibilityLabel("Picture quality").accessibilityValue(model.sharp ? "HD" : "SD")
        }
    }
    private func item(_ icon: String?, _ name: String, on: Bool = false, red: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 7) {
                Group {
                    if let icon { Image(systemName: icon).font(.title3).contentTransition(.symbolEffect(.replace)) }
                    else { Text(model.sharp ? "HD" : "SD").font(.system(.headline, design: .rounded).weight(.heavy)).contentTransition(.numericText()) }
                }
                .frame(width: size, height: size)
                .foregroundStyle(red ? .white : on ? Look.accent : Look.ink).background(red ? Look.record : Look.raised, in: .circle).shadow(color: .black.opacity(0.1), radius: 6, y: 3)
                if !compact { Text(name).font(.caption.weight(.medium)).foregroundStyle(Look.quiet).lineLimit(1).minimumScaleFactor(0.8) }
            }
            .frame(width: compact ? size : 64)
        }
        .buttonStyle(Press()).accessibilityLabel(name).padding(.top, compact ? 4 : 10)
    }
}

struct Press: ButtonStyle {
    @Environment(\.isEnabled) private var on
    func makeBody(configuration c: Configuration) -> some View { c.label.opacity(on ? 1 : 0.4).scaleEffect(c.isPressed ? 0.93 : 1).animation(.snappy(duration: 0.2), value: c.isPressed) }
}

/// Hold to talk. A short tap keeps the microphone on until the next tap.
struct TalkButton: View {
    let compact: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.isEnabled) private var on
    @GestureState private var pressed = false
    @State private var began = Date.distantPast
    @State private var ending = false
    var body: some View {
        let size: CGFloat = compact ? 56 : 76, talk = model.talking
        VStack(spacing: 7) {
            ZStack {
                Circle().fill(Look.glow.opacity(0.35)).scaleEffect(talk ? 1.12 + CGFloat(model.voiceLevel) * 0.45 : 0.8).animation(.smooth(duration: 0.15), value: model.voiceLevel)
                Circle().fill(talk ? Look.glow : Look.accent).shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                Image(systemName: "mic.fill").font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(talk ? Color(red: 0.16, green: 0.1, blue: 0.02) : Color(uiColor: .systemBackground))
            }
            .frame(width: size, height: size).scaleEffect(pressed ? 0.94 : 1)
            if !compact { Text(talk ? "Talking" : "Hold to talk").font(.caption.weight(.semibold)).foregroundStyle(talk ? Look.accent : Look.quiet).lineLimit(1).fixedSize() }
        }
        .frame(width: compact ? size : 84).opacity(on ? 1 : 0.4)
        .contentShape(.rect)
        .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, p, _ in p = true })
        .onChange(of: pressed) { _, down in
            if down { guard on else { return }; began = .now; ending = model.talking; if !ending { model.talk(true) } }
            else if ending || Date.now.timeIntervalSince(began) > 0.4 { model.talk(false) }
        }
        .animation(.snappy(duration: 0.25), value: talk).animation(.snappy(duration: 0.15), value: pressed)
        .accessibilityElement().accessibilityLabel(talk ? "Stop talking" : "Talk").accessibilityAddTraits(.isButton).accessibilityAction { model.talk(!model.talking) }
    }
}
