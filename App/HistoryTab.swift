import SwiftUI

/// Recordings on the camera's memory card, along a strip of time.
struct HistoryTab: View {
    @Environment(AppModel.self) private var model
    @State private var at = 0.0
    @State private var held: Double?
    @State private var late = false
    private let perHour: CGFloat = 220
    private var clips: [Clip] { model.clips ?? [] }
    private var first: Double { clips.first?.start.timeIntervalSince1970 ?? 0 }
    private var last: Double { clips.last?.end.timeIntervalSince1970 ?? 0 }

    var body: some View {
        if let info = model.info {
            Group {
                if info.card == .missing { empty("sdcard", "No memory card in the camera", "Recordings are kept on a microSD card inside the camera. Put one in and they will appear here.") }
                else if model.clips == nil {
                    if late { VStack(spacing: 14) { empty("questionmark.video", "The camera didn't send its recordings", "It may be busy with the card."); Button("Try again") { late = false; model.loadClips() }.buttonStyle(.bordered).tint(Look.accent) } } else { Waiting() }
                }
                else if clips.isEmpty { empty("film", "Nothing recorded yet", "Recordings appear here as soon as the camera saves one.") }
                else { timeline }
            }
            .task(id: late) { guard info.card != .missing, model.clips == nil, !late else { return }; model.loadClips(); try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled, model.clips == nil { late = true } }
        } else { Waiting() }
    }

    private var timeline: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 4)
            VStack(spacing: 2) {
                Text(Date(timeIntervalSince1970: at), format: .dateTime.hour().minute().second()).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(Look.ink).contentTransition(.numericText())
                Text(Date(timeIntervalSince1970: at), format: .dateTime.weekday(.wide).day().month(.wide)).font(.subheadline.weight(.medium)).foregroundStyle(Look.quiet)
            }
            .accessibilityElement(children: .combine)
            Ruler(at: at, clips: clips, perHour: perHour).frame(height: 92).background(Look.raised)
                .overlay { VStack(spacing: 0) { Image(systemName: "arrowtriangle.down.fill").font(.system(size: 12)); Rectangle().frame(width: 2) }.foregroundStyle(Look.record).allowsHitTesting(false) }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 3).onChanged { v in
                    if held == nil { held = at }
                    at = limit(held! - Double(v.translation.width / perHour) * 3600)
                }.onEnded { v in
                    let to = limit((held ?? at) - Double(v.predictedEndTranslation.width / perHour) * 3600)
                    withAnimation(.smooth(duration: 0.5)) { at = to }
                    held = nil; model.play(Date(timeIntervalSince1970: to))
                })
                .accessibilityElement().accessibilityLabel("Time").accessibilityAdjustableAction { model.skip($0 == .increment) }
            HStack(spacing: 10) {
                round("camera.fill", "Photo") { model.photo() }.disabled(model.moment == nil)
                round("backward.end.fill", "Earlier recording") { model.skip(false) }
                Button { if model.moment == nil { model.play(Date(timeIntervalSince1970: at)) } else { model.goLive() } } label: {
                    Label(model.moment == nil ? "Play" : "Live", systemImage: model.moment == nil ? "play.fill" : "dot.radiowaves.left.and.right").font(.headline).frame(width: 104, height: 54)
                        .foregroundStyle(Color(uiColor: .systemBackground)).background(Look.accent, in: .capsule)
                }
                .buttonStyle(Press())
                round("forward.end.fill", "Later recording") { model.skip(true) }
                round(model.recordingSince == nil ? "square.and.arrow.down" : "stop.fill", model.recordingSince == nil ? "Save this part to Photos" : "Stop saving", red: model.recordingSince != nil) { model.record() }.disabled(model.moment == nil)
            }
            days
            Spacer(minLength: 4)
        }
        .disabled(model.state != .live).opacity(model.state == .live ? 1 : 0.5)
        .onAppear { if at == 0 { at = model.moment?.timeIntervalSince1970 ?? clips.last?.start.timeIntervalSince1970 ?? 0 } }
        .onChange(of: model.moment) { _, m in
            guard held == nil, let t = m?.timeIntervalSince1970 else { return }
            withAnimation(abs(t - at) < 3 ? .linear(duration: 1) : .smooth(duration: 0.5)) { at = t }
        }
    }
    private var days: some View {
        let all = Array(Set(clips.map { Calendar.current.startOfDay(for: $0.start) })).sorted(by: >)
        let now = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: at))
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(all, id: \.self) { d in
                    Button { if let c = clips.first(where: { Calendar.current.isDate($0.start, inSameDayAs: d) }) { model.play(c.start) } } label: {
                        Text(name(d)).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 44)
                            .foregroundStyle(d == now ? Color(uiColor: .systemBackground) : Look.ink).background(d == now ? Look.ink : Look.raised, in: .capsule)
                    }
                    .buttonStyle(Press()).accessibilityAddTraits(d == now ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
    private func name(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
    private func limit(_ t: Double) -> Double { min(max(t, first), max(first, last - 1)) }
    private func round(_ icon: String, _ name: String, red: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.body.weight(.semibold)).contentTransition(.symbolEffect(.replace)).frame(width: 50, height: 50).foregroundStyle(red ? .white : Look.ink).background(red ? Look.record : Look.raised, in: .circle) }
            .buttonStyle(Press()).accessibilityLabel(name)
    }
    private func empty(_ icon: String, _ title: String, _ text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 42, weight: .medium)).foregroundStyle(Look.accent).frame(width: 92, height: 92).background(Look.glow.opacity(0.18), in: .circle).padding(.bottom, 6)
            Text(title).font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(Look.ink)
            Text(text).font(.subheadline).foregroundStyle(Look.quiet)
        }
        .multilineTextAlignment(.center).padding(28)
    }
}

/// Hours slide under a fixed needle; amber marks what was recorded.
struct Ruler: View, Animatable {
    var at: Double
    let clips: [Clip], perHour: CGFloat
    var animatableData: Double { get { at } set { at = newValue } }
    var body: some View {
        Canvas { c, size in
            let px = Double(perHour) / 3600, mid = Double(size.width) / 2, from = at - mid / px, to = at + mid / px
            for k in clips {
                let a = k.start.timeIntervalSince1970, b = k.end.timeIntervalSince1970
                guard b > from, a < to else { continue }
                let box = CGRect(x: mid + (a - at) * px, y: 14, width: max((b - a) * px, 3), height: 40)
                c.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(Look.glow))
            }
            let shift = Double(TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: at)))
            var t = ((from + shift) / 600).rounded(.down) * 600 - shift
            while t < to {
                let hour = Int(t + shift) % 3600 == 0, x = mid + (t - at) * px
                c.fill(Path(CGRect(x: x, y: 60, width: hour ? 2 : 1, height: hour ? 10 : 5)), with: .color(Look.quiet.opacity(hour ? 0.9 : 0.45)))
                if hour { c.draw(Text(Date(timeIntervalSince1970: t), format: .dateTime.hour().minute()).font(.caption2.weight(.semibold)).foregroundStyle(Look.quiet), at: CGPoint(x: x, y: 80)) }
                t += 600
            }
        }
    }
}
