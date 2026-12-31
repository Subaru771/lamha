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
    @State private var tab = Tab.move
    private var wide: Bool { height == .compact }

    var body: some View {
        ZStack {
            if wide { Color.black.ignoresSafeArea(); landscape } else { Wall(); portrait }
            if let n = model.note { Note(text: n) }
        }
        .animation(.smooth(duration: 0.35), value: model.note)
        .statusBarHidden(wide)
        .persistentSystemOverlays(wide ? .hidden : .automatic)
        .sheet(isPresented: $settings) { SettingsSheet() }
        #if DEBUG
        .task { await demo() }
        #endif
    }
    private var landscape: some View {
        ZStack {
            Picture(rounded: false).ignoresSafeArea().onTapGesture { withAnimation(.smooth) { controls.toggle() } }
            if controls {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading) { Status().foregroundStyle(.white); Spacer(); Actions(compact: true) }
                    Spacer()
                    Joystick().frame(width: 150, height: 170)
                }
                .padding(16).transition(.opacity)
            }
        }
    }
    private var portrait: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.camera?.name ?? "").font(.system(.title2, design: .rounded).weight(.bold)).foregroundStyle(Look.ink).lineLimit(1)
                    Status().foregroundStyle(Look.quiet)
                }
                Spacer()
                PowerButton()
                Button { settings = true } label: { Image(systemName: "gearshape.fill").font(.title3).frame(width: 46, height: 46).background(Look.raised, in: .circle) }
                    .foregroundStyle(Look.ink).accessibilityLabel("App settings")
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Picture(rounded: true).aspectRatio(16 / 9, contentMode: .fit).padding(.horizontal, 12)
            ZStack {
                switch tab {
                case .move: MoveTab()
                case .places: PlacesTab()
                case .history: HistoryTab()
                case .camera: CameraTab()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
            TabStrip(tab: $tab).padding(.bottom, 6)
        }
    }
    #if DEBUG
    private func demo() async {
        guard let d = UserDefaults.standard.string(forKey: "demo") else { return }
        switch d { case "settings", "awaysettings": settings = true; case "places", "auto": tab = .places; case "history", "nocard": tab = .history; case "camera", "camera2": tab = .camera; default: break }
        try? await Task.sleep(for: .seconds(3))
        if d == "turn" { model.record(); model.turn(.right) }
        if d == "talk" { model.talk(true) }
        if d == "auto" { model.patrol(true) }
        if d == "history", let c = model.clips?.dropLast(2).last { model.play(c.start + 60) }
        if d == "places", let id = model.camera?.id, let p = model.feed.photo()?.cgImage {
            for (n, name, r) in [(1, "Window", CGRect(x: 40, y: 20, width: 640, height: 360)), (2, "Sofa", CGRect(x: 440, y: 300, width: 700, height: 394)), (3, "Lamp", CGRect(x: 760, y: 60, width: 520, height: 292))] {
                if let c = p.cropping(to: r) { PlaceBook.keep(id, n, name: name, picture: UIImage(cgImage: c)) }
            }
            model.send(.ask)
        }
    }
    #endif
}

struct Note: View {
    let text: String
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack {
            Text(text).font(.subheadline.weight(.medium)).foregroundStyle(Look.ink).multilineTextAlignment(.center).padding(.horizontal, 18).padding(.vertical, 12)
                .background(Look.raised, in: .rect(cornerRadius: 18)).shadow(color: .black.opacity(0.2), radius: 12, y: 4).padding(.horizontal, 24)
            Spacer()
        }
        .padding(.top, 6).transition(.move(edge: .top).combined(with: .opacity))
        .task(id: text) { try? await Task.sleep(for: .seconds(text.count > 40 ? 6 : 2.5)); if !Task.isCancelled { model.note = nil } }
    }
}

/// Turns the camera off after asking, and back on with one tap.
struct PowerButton: View {
    @Environment(AppModel.self) private var model
    @State private var asking = false
    private var off: Bool { model.state == .asleep }
    var body: some View {
        Button { if off { model.power(true) } else { asking = true } } label: {
            Image(systemName: "power").font(.title3.weight(.bold)).foregroundStyle(off ? Color.white : Look.ink).frame(width: 46, height: 46)
                .background(off ? AnyShapeStyle(Look.accent) : AnyShapeStyle(Look.raised), in: .circle)
                .phaseAnimator(off ? [1.0, 1.08] : [1.0]) { $0.scaleEffect($1) } animation: { _ in .easeInOut(duration: 1.1) }
        }
        .buttonStyle(Press()).disabled(!off && model.state != .live).opacity(off || model.state == .live ? 1 : 0.4)
        .animation(.smooth(duration: 0.4), value: off).accessibilityLabel(off ? "Turn the camera on" : "Turn the camera off")
        .confirmationDialog("Turn the camera off?", isPresented: $asking, titleVisibility: .visible) {
            Button("Turn off", role: .destructive) { model.power(false) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It stops watching, recording and sending alerts until you turn it on again.") }
    }
}

struct Status: View {
    @Environment(AppModel.self) private var model
    private var words: String {
        if model.moment != nil { return "Watching a recording" }
        switch model.state { case .live: return model.away ? "Live · away from home" : "Live"; case .connecting, .renewing: return "Connecting"; case .searching: return "Searching"; case .asleep: return "Off"; default: return "Not connected" }
    }
    var body: some View {
        HStack(spacing: 7) {
            if let since = model.recordingSince {
                Circle().fill(Look.record).frame(width: 9, height: 9).phaseAnimator([1, 0.35]) { $0.opacity($1) } animation: { _ in .easeInOut(duration: 0.7) }
                Text("Recording \(Text(since, style: .timer).monospacedDigit())")
            } else {
                Circle().fill(model.state == .live ? Look.glow : Color.gray).frame(width: 9, height: 9)
                Text(words)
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
        .overlay(alignment: .bottomLeading) { if let m = model.moment { played(m).padding(10).transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .clipShape(.rect(cornerRadius: rounded ? 22 : 0))
        .overlay { if model.talking { RoundedRectangle(cornerRadius: rounded ? 22 : 0).strokeBorder(Look.glow, lineWidth: 3 + CGFloat(model.voiceLevel) * 6).animation(.smooth(duration: 0.15), value: model.voiceLevel).transition(.opacity).allowsHitTesting(false) } }
        .animation(.snappy, value: model.talking).animation(.snappy, value: model.moment == nil)
        .animation(.smooth, value: model.state)
        .accessibilityLabel(model.state == .live ? "Live picture" : "Camera picture")
    }
    private func played(_ m: Date) -> some View {
        HStack(spacing: 10) {
            Label { Text(m, format: .dateTime.hour().minute().second()).monospacedDigit() } icon: { Image(systemName: "clock.arrow.circlepath") }
            Button("Back to live") { model.goLive() }.fontWeight(.bold).foregroundStyle(Look.glow)
        }
        .font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 9).background(.black.opacity(0.62), in: .capsule).lineLimit(1).fixedSize()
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
            case .renewing:
                Text("The camera restarted").font(.headline)
                Text("Getting its new password from YI…").font(.footnote)
            case .notFound:
                Text("Your camera isn't answering").font(.headline)
                Text("Check that it has power and Wi‑Fi. When you're at home, Lamha also needs Local Network turned on in Settings.").font(.footnote)
                Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).tint(.white)
            case .noNetwork:
                Text("This iPhone is offline").font(.headline)
                Text("Turn on Wi‑Fi or mobile data to see the camera.").font(.footnote)
            case .refused:
                Text("The camera's password has changed").font(.headline)
                Button("Sign in again") { model.signOut() }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).tint(.white)
            case .asleep:
                Image(systemName: "power").font(.largeTitle.weight(.semibold)).foregroundStyle(Look.glow)
                Text("The camera is off").font(.headline)
                Text("It isn't watching or recording.").font(.footnote)
                Button("Turn it on") { model.power(true) }.font(.subheadline.weight(.semibold)).buttonStyle(.bordered).tint(.white)
            case .live: EmptyView()
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(.white).minimumScaleFactor(0.8)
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
                Section { LabeledContent("Address on your Wi‑Fi", value: model.camera?.lastAddress ?? "Not known yet") } footer: { Text(model.away ? "You're watching over the internet through YI's relay. HD uses about 0.25 GB an hour, SD about 0.03 GB." : "At home the picture comes straight from the camera. Away from home it comes through YI's relay, and starts in SD to save mobile data.") }
                Section { Button("Sign out", role: .destructive) { leaving = true } } footer: { Text("Removes the camera's keys and your YI sign-in from this iPhone. The camera and your YI account stay as they are.") }
            }
            .scrollContentBackground(.hidden).background(Wall()).listRowBackground(Look.raised)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Sign out of Lamha?", isPresented: $leaving, titleVisibility: .visible) { Button("Sign out", role: .destructive) { dismiss(); model.signOut() } }
        }
    }
}
