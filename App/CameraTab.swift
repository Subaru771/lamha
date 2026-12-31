import SwiftUI

/// Every setting that lives inside the camera itself.
struct CameraTab: View {
    @Environment(AppModel.self) private var model
    @State private var volume = 100.0
    @State private var formatting = false
    @State private var restarting = false

    var body: some View {
        if let info = model.info {
            ScrollView {
                VStack(spacing: 20) {
                    Card(title: "Picture") {
                        Line(icon: "moon.stars.fill", title: "Night view") {
                            menu(\.night, Order.night, [(.auto, "Automatic"), (.night, "Always on"), (.day, "Off")])
                        }
                        if model.hasLamp {
                            Rule()
                            Line(icon: "lightbulb.max.fill", title: "In the dark", detail: dark(info.dark)) { menu(\.dark, Order.dark, [(.plain, "Black & white"), (.colour, "Colour"), (.clever, "Smart")]) }
                        }
                        Rule()
                        Switch(icon: "arrow.up.and.down.righttriangle.up.righttriangle.down", title: "Upside down", detail: "For a camera hanging from the ceiling", value: \.flipped, order: Order.flipped)
                    }
                    Card(title: "What it notices") {
                        Line(icon: "figure.walk.motion", title: "Movement") { menu(\.sensitivity, Order.sensitivity, [(0, "Very sensitive"), (1, "Normal"), (2, "Less sensitive")]) }
                        Rule()
                        Switch(icon: "person.fill.viewfinder", title: "People only", detail: "Ignores other movement", value: \.peopleOnly, order: Order.peopleOnly)
                        if info.hasCrying { Rule(); Switch(icon: "figure.and.child.holdinghands", title: "Baby crying", value: \.crying, order: Order.crying) }
                        if info.hasLoud {
                            Rule(); Switch(icon: "ear.fill", title: "Loud sounds", value: \.loud, order: Order.loud)
                            if info.loud {
                                HStack { Text("Louder than").font(.subheadline).foregroundStyle(Look.ink); Spacer()
                                    menu(\.loudLevel, Order.loudLevel, Array(Set([30, 40, 50, 60, 70, 80, 90, info.loudLevel])).sorted().map { ($0, "\($0) dB") }) }
                                    .padding(.leading, 46).padding(.bottom, 6).transition(.opacity)
                            }
                        }
                    }
                    Card(title: "Recording") {
                        card(info)
                        if info.card != .missing {
                            Rule(); Line(icon: "record.circle", title: "Record") {
                                Picker("", selection: Binding(get: { model.recording }, set: { model.record($0) })) {
                                    Text("When it moves").tag(AppModel.Recording.moving); Text("All the time").tag(AppModel.Recording.always)
                                    if model.keeps != nil { Text("Never").tag(AppModel.Recording.never) }
                                }
                                .labelsHidden().tint(Look.accent).fixedSize()
                            }
                            Rule(); Line(icon: "eraser.fill", title: "Erase the card") { Button("Erase", role: .destructive) { formatting = true }.buttonStyle(.bordered).disabled(info.card == .formatting) }
                        }
                    }
                    Card(title: "The camera") {
                        VStack(spacing: 2) {
                            Line(icon: "mic.fill", title: "Its microphone", detail: volume < 1 ? "Silent" : "\(Int(volume))%") { EmptyView() }
                            Slider(value: $volume, in: 0...100, step: 5) { Text("Microphone volume") } onEditingChanged: { if !$0 { let v = Int(volume); model.change(.microphone(v)) { $0.microphone = v } } }.tint(Look.accent).padding(.leading, 46).padding(.bottom, 10)
                        }
                        Rule()
                        Switch(icon: "lightbulb.fill", title: "Status light", value: \.statusLight, order: Order.statusLight)
                        Rule()
                        Switch(icon: "light.beacon.max.fill", title: "Siren", detail: "Makes a noise when it notices something", value: \.siren, order: Order.siren)
                        if !model.version.isEmpty { Rule(); Line(icon: "info.circle.fill", title: "Camera software", detail: model.version.replacingOccurrences(of: "_", with: " · ")) { EmptyView() } }
                        Rule()
                        Line(icon: "arrow.clockwise", title: "Restart") { Button("Restart") { restarting = true }.buttonStyle(.bordered).tint(Look.accent) }
                    }
                }
                .padding(16).animation(.snappy, value: info.loud)
            }
            .scrollIndicators(.hidden)
            .defaultScrollAnchor(low ? .bottom : .top)
            .onAppear { volume = Double(info.microphone) }
            .onChange(of: info.microphone) { _, v in volume = Double(v) }
            .confirmationDialog("Erase everything on the camera's memory card?", isPresented: $formatting, titleVisibility: .visible) {
                Button("Erase all recordings", role: .destructive) { model.send(.format); model.note = "Erasing the card. This takes about a minute." }
            } message: { Text("Every recording on it is lost for good.") }
            .confirmationDialog("Restart the camera?", isPresented: $restarting, titleVisibility: .visible) { Button("Restart") { model.restart() } }
        } else { Waiting() }
    }
    private var low: Bool {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "demo") == "camera2"
        #else
        return false
        #endif
    }
    private func menu<T: Hashable>(_ value: WritableKeyPath<Info, T>, _ order: @escaping (T) -> Order, _ all: [(T, String)]) -> some View {
        Picker("", selection: Binding(get: { model.info?[keyPath: value] ?? all[0].0 }, set: { v in model.change(order(v)) { $0[keyPath: value] = v } })) {
            ForEach(all, id: \.0) { Text($0.1).tag($0.0) }
        }
        .labelsHidden().tint(Look.accent).fixedSize()
    }
    private func dark(_ d: Info.Dark) -> String {
        switch d { case .plain: return "Invisible light, lamp stays off"; case .colour: return "The lamp lights the room"; case .clever: return "The lamp comes on when something moves" }
    }
    @ViewBuilder private func card(_ i: Info) -> some View {
        Line(icon: "sdcard.fill", title: "Memory card", detail: words(i)) { EmptyView() }
        if i.card == .good, i.cardSize > 0 {
            GeometryReader { g in
                Capsule().fill(Look.ink.opacity(0.1)).overlay(alignment: .leading) { Capsule().fill(Look.accent).frame(width: g.size.width * CGFloat(max(0, i.cardSize - i.cardFree)) / CGFloat(i.cardSize)) }
            }
            .frame(height: 7).padding(.leading, 46).padding(.bottom, 12).accessibilityHidden(true)
        }
    }
    private func words(_ i: Info) -> String {
        switch i.card {
        case .good: return "\(size(i.cardFree)) free of \(size(i.cardSize))"
        case .slow: return "This card is too slow for video"
        case .needsFormat: return "The card must be erased before it can be used"
        case .broken: return "The card doesn't work"
        case .tooSmall: return "The card is too small"
        case .formatting: return "Erasing…"
        case .missing: return "No card in the camera"
        }
    }
    private func size(_ mb: Int) -> String { mb >= 1024 ? String(format: "%.1f GB", Double(mb) / 1024) : "\(mb) MB" }
}
