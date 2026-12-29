import SwiftUI

/// Views the camera can turn back to, and the ways it can move by itself.
struct PlacesTab: View {
    @Environment(AppModel.self) private var model
    @State private var naming = false
    @State private var name = ""
    @State private var renaming: Place?
    @State private var going: Int?

    var body: some View {
        if let info = model.info {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(model.places) { tile($0) }
                        if model.places.count < 8 { add }
                    }
                    Card(title: "On its own") {
                        Switch(icon: "figure.walk", title: "Follow movement", detail: "Turns to keep what moves in view", value: \.following, order: Order.following)
                        Rule()
                        Switch(icon: "arrow.triangle.2.circlepath", title: "Patrol", detail: info.patrolsAround ? "Looks all the way around" : "Visits your saved places", value: \.patrolling, order: Order.patrolling)
                        if info.patrolling { patrol(info).transition(.opacity.combined(with: .move(edge: .top))) }
                        Rule()
                        Line(icon: "scope", title: "Look straight ahead") { Button("Centre") { going = nil; model.send(.centre) }.buttonStyle(.bordered).tint(Look.accent) }
                    }
                }
                .padding(16).animation(.snappy, value: info.patrolling)
            }
            .scrollIndicators(.hidden).disabled(model.state != .live).opacity(model.state == .live ? 1 : 0.5)
            .alert("Name this view", isPresented: $naming) {
                TextField("Front door", text: $name)
                Button("Save") { model.savePlace(clean(name, "Place \(model.places.count + 1)")) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("New name", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
                TextField(p.name, text: $name)
                Button("Save") { model.rename(p, clean(name, p.name)) }
                Button("Cancel", role: .cancel) {}
            }
        } else { Waiting() }
    }
    private func clean(_ s: String, _ other: String) -> String { let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? other : String(t.prefix(30)) }

    private func tile(_ p: Place) -> some View {
        Button { going = p.id; model.go(p) } label: {
            Color(white: 0.16).aspectRatio(16 / 10, contentMode: .fit)
                .overlay { if let i = model.picture(p) { Image(uiImage: i).resizable().scaledToFill() } else { Image(systemName: "mappin.and.ellipse").font(.title).foregroundStyle(.white.opacity(0.5)) } }
                .overlay(alignment: .bottomLeading) {
                    Text(p.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1).padding(.horizontal, 12).padding(.bottom, 9).padding(.top, 26).frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                }
                .clipShape(.rect(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Look.glow, lineWidth: going == p.id ? 3 : 0).animation(.snappy, value: going) }
        }
        .buttonStyle(Press()).accessibilityLabel("Turn to \(p.name)")
        .overlay(alignment: .topTrailing) {
            Menu {
                Button("Rename", systemImage: "pencil") { name = p.name; renaming = p }
                Button("Delete", systemImage: "trash", role: .destructive) { model.remove(p) }
            } label: { Image(systemName: "ellipsis").font(.footnote.weight(.bold)).foregroundStyle(.white).frame(width: 30, height: 30).background(.black.opacity(0.5), in: .circle).frame(width: 44, height: 44).contentShape(.rect) }
                .accessibilityLabel("Options for \(p.name)")
        }
    }
    private var add: some View {
        Button { name = ""; naming = true } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 18).fill(Look.raised.opacity(0.6))
                RoundedRectangle(cornerRadius: 18).strokeBorder(Look.accent.opacity(0.6), style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                VStack(spacing: 7) {
                    if model.saving { ProgressView().tint(Look.accent) } else { Image(systemName: "plus.viewfinder").font(.title2.weight(.semibold)) }
                    Text(model.saving ? "Saving" : "Save this view").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Look.accent)
            }
            .aspectRatio(16 / 10, contentMode: .fit)
        }
        .buttonStyle(Press()).disabled(model.saving)
    }
    @ViewBuilder private func patrol(_ i: Info) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Route", selection: Binding(get: { model.info?.patrolsAround ?? true }, set: { v in route(v, model.info?.patrolStay ?? 10) })) {
                Text("All around").tag(true); Text("Saved places").tag(false)
            }
            .pickerStyle(.segmented)
            HStack {
                Text("Stay at each stop").font(.subheadline).foregroundStyle(Look.ink); Spacer()
                Picker("Stay at each stop", selection: Binding(get: { model.info?.patrolStay ?? 10 }, set: { v in route(model.info?.patrolsAround ?? true, v) })) {
                    ForEach(Array(Set([5, 10, 15, 30, 60, i.patrolStay])).sorted(), id: \.self) { Text("\($0) seconds").tag($0) }
                }
                .labelsHidden().tint(Look.accent)
            }
        }
        .padding(.leading, 46).padding(.bottom, 10)
    }
    private func route(_ around: Bool, _ stay: Int) { model.change(.patrol(around: around, stay: stay)) { $0.patrolsAround = around; $0.patrolStay = stay } }
}
