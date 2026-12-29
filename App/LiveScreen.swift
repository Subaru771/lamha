import AVFoundation
import SwiftUI

struct Screen: UIViewRepresentable {
    let feed: Feed
    final class Holder: UIView {
        let video: CALayer
        init(_ v: CALayer) { video = v; super.init(frame: .zero); layer.addSublayer(v); isUserInteractionEnabled = false }
        required init?(coder: NSCoder) { nil }
        override func layoutSubviews() { super.layoutSubviews(); CATransaction.begin(); CATransaction.setDisableActions(true); if video.superlayer === layer { video.frame = bounds }; CATransaction.commit() }
    }
    func makeUIView(context: Context) -> Holder { Holder(feed.layer) }
    func updateUIView(_ v: Holder, context: Context) { if feed.layer.superlayer !== v.layer { v.layer.addSublayer(feed.layer) }; v.setNeedsLayout() }
}

struct LiveScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var height
    @State private var settings = false
    @State private var controls = true
    private var wide: Bool { height == .compact }

    var body: some View {
        ZStack {
            if wide { Color.black.ignoresSafeArea() } else { Wall() }
            if wide {
                Picture(rounded: false).ignoresSafeArea().onTapGesture { withAnimation(.smooth) { controls.toggle() } }
                if controls {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading) { Status().foregroundStyle(.white); Spacer(); Actions(compact: true) }
                        Spacer()
                        Joystick().frame(width: 150, height: 170)
                    }
                    .padding(16).transition(.opacity)
                }
            } else {
                VStack(spacing: 0) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(model.camera?.name ?? "").font(.system(.title2, design: .rounded).weight(.bold)).foregroundStyle(Look.ink).lineLimit(1)
                            Status().foregroundStyle(Look.quiet)
                        }
                        Spacer()
                        Button { settings = true } label: { Image(systemName: "gearshape.fill").font(.title3).frame(width: 46, height: 46).background(Look.raised, in: .circle) }
                            .foregroundStyle(Look.ink).accessibilityLabel("Settings")
                    }
                    .padding(.horizontal, 20).padding(.vertical, 12)
                    Picture(rounded: true).aspectRatio(16 / 9, contentMode: .fit).padding(.horizontal, 12)
                    Spacer(minLength: 12)
                    Joystick().frame(maxWidth: 300, maxHeight: 340)
                    Spacer(minLength: 12)
                    Actions(compact: false).padding(.bottom, 14)
                }
            }
            if let n = model.note {
                VStack { Text(n).font(.subheadline.weight(.medium)).foregroundStyle(Look.ink).padding(.horizontal, 18).padding(.vertical, 12)
                    .background(Look.raised, in: .rect(cornerRadius: 18)).shadow(color: .black.opacity(0.2), radius: 12, y: 4).padding(.horizontal, 24); Spacer() }
                    .padding(.top, 6).transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: n) { try? await Task.sleep(for: .seconds(n.count > 40 ? 6 : 2.5)); if !Task.isCancelled { model.note = nil } }
            }
        }
        .animation(.smooth(duration: 0.35), value: model.note)
        .statusBarHidden(wide)
        .persistentSystemOverlays(wide ? .hidden : .automatic)
        .sheet(isPresented: $settings) { SettingsSheet() }
        #if DEBUG
        .onAppear { if UserDefaults.standard.string(forKey: "demo") == "settings" { settings = true } }
        .task {
            guard UserDefaults.standard.string(forKey: "demo") == "turn" else { return }
            try? await Task.sleep(for: .seconds(3)); model.record(); model.turn(.right)
        }
        #endif
    }
}

struct Status: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 7) {
            if let since = model.recordingSince {
                Circle().fill(Look.record).frame(width: 9, height: 9).phaseAnimator([1, 0.35]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.7) }
                Text("Recording \(Text(since, style: .timer).monospacedDigit())")
            } else {
                Circle().fill(model.state == .live ? Look.glow : Color.gray).frame(width: 9, height: 9)
                Text(model.state == .live ? "Live" : model.state == .connecting ? "Connecting" : model.state == .searching ? "Searching" : "Not connected")
            }
        }
        .font(.subheadline.weight(.medium)).accessibilityElement(children: .combine)
    }
}

struct Picture: View {
    let rounded: Bool
    @Environment(AppModel.self) private var model
    @State private var zoom: CGFloat = 1
    @State private var pinch: CGFloat = 1
    @State private var shift = CGSize.zero
    @State private var drag = CGSize.zero
    private var scale: CGFloat { min(max(zoom * pinch, 1), 5) }

    var body: some View {
        GeometryReader { g in
            ZStack {
                Color.black
                Screen(feed: model.feed).opacity(model.state == .live ? 1 : 0.25)
                    .scaleEffect(scale).offset(clamp(CGSize(width: shift.width + drag.width, height: shift.height + drag.height), g.size))
                if model.state != .live { message.padding(16).transition(.opacity) }
            }
            .contentShape(.rect)
            .gesture(MagnifyGesture().onChanged { pinch = $0.magnification }.onEnded { _ in
                zoom = scale; pinch = 1; withAnimation(.snappy) { shift = zoom == 1 ? .zero : clamp(shift, g.size) } })
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { if zoom > 1 { drag = $0.translation } }.onEnded { _ in
                shift = clamp(CGSize(width: shift.width + drag.width, height: shift.height + drag.height), g.size); drag = .zero })
            .onTapGesture(count: 2) { withAnimation(.snappy) { zoom = zoom > 1 ? 1 : 2.2; shift = .zero } }
        }
        .clipShape(.rect(cornerRadius: rounded ? 22 : 0))
        .animation(.smooth, value: model.state)
        .accessibilityLabel(model.state == .live ? "Live picture" : "Camera picture")
    }
    private func clamp(_ s: CGSize, _ b: CGSize) -> CGSize {
        let x = b.width * (scale - 1) / 2, y = b.height * (scale - 1) / 2
        return CGSize(width: min(max(s.width, -x), x), height: min(max(s.height, -y), y))
    }
    @ViewBuilder private var message: some View {
        VStack(spacing: 10) {
            switch model.state {
            case .searching: Text("Looking for your camera…").font(.headline)
            case .connecting: Text("Camera found. Opening the picture…").font(.headline)
            case .notFound:
                Text("Your camera isn't answering").font(.headline)
                Text("Check that it's on and that this iPhone uses the same Wi‑Fi. Lamha also needs Local Network turned on in Settings.").font(.footnote)
                Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).tint(.white)
            case .noNetwork:
                Text("This iPhone isn't on Wi‑Fi").font(.headline)
                Text("Join your home Wi‑Fi to see the camera.").font(.footnote)
            case .refused:
                Text("The camera's password has changed").font(.headline)
                Button("Sign in again") { model.signOut() }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).tint(.white)
            case .live: EmptyView()
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(.white).minimumScaleFactor(0.8)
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
                Bulb(look: shown, lit: ready, searching: model.state == .searching || model.state == .connecting)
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

struct Actions: View {
    let compact: Bool
    @Environment(AppModel.self) private var model
    var body: some View {
        let live = model.state == .live, rec = model.recordingSince != nil
        HStack(spacing: compact ? 12 : 26) {
            item(model.hearing ? "speaker.wave.2.fill" : "speaker.slash.fill", model.hearing ? "Sound on" : "Sound off", on: model.hearing) { model.hearing.toggle() }
            item("camera.fill", "Photo") { model.photo() }.disabled(!live)
            item(rec ? "stop.fill" : "record.circle", rec ? "Stop" : "Record", red: rec) { model.record() }.disabled(!live)
        }
    }
    private func item(_ icon: String, _ name: String, on: Bool = false, red: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title2).contentTransition(.symbolEffect(.replace)).frame(width: compact ? 50 : 64, height: compact ? 50 : 64)
                    .foregroundStyle(red ? .white : on ? Look.accent : Look.ink).background(red ? Look.record : Look.raised, in: .circle).shadow(color: .black.opacity(0.1), radius: 6, y: 3)
                if !compact { Text(name).font(.footnote.weight(.medium)).foregroundStyle(Look.quiet) }
            }
            .frame(minWidth: compact ? 50 : 76)
        }
        .buttonStyle(Press()).accessibilityLabel(name)
    }
    private struct Press: ButtonStyle {
        @Environment(\.isEnabled) private var on
        func makeBody(configuration c: Configuration) -> some View { c.label.opacity(on ? 1 : 0.4).scaleEffect(c.isPressed ? 0.92 : 1).animation(.snappy(duration: 0.2), value: c.isPressed) }
    }
}

struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var leaving = false
    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                if model.cameras.count > 1 {
                    Section("Camera") { ForEach(model.cameras) { c in
                        Button { model.choose(c); dismiss() } label: { HStack { Text(c.name).foregroundStyle(Look.ink); Spacer(); if c.id == model.camera?.id { Image(systemName: "checkmark") } } }
                    } }
                }
                Section { Toggle("Swap left and right", isOn: $model.swapped) } footer: { Text("Turn this on if the camera turns the opposite way.") }
                Section { LabeledContent("Address on your Wi‑Fi", value: model.camera?.lastAddress ?? "Not known yet") } footer: { Text("Lamha works while this iPhone is on the same Wi‑Fi as the camera.") }
                Section { Button("Sign out", role: .destructive) { leaving = true } } footer: { Text("Removes the camera's keys from this iPhone. The camera and your YI account stay as they are.") }
            }
            .scrollContentBackground(.hidden).background(Wall()).listRowBackground(Look.raised)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Sign out of Lamha?", isPresented: $leaving, titleVisibility: .visible) { Button("Sign out", role: .destructive) { dismiss(); model.signOut() } }
        }
    }
}
