import SwiftUI

enum Tab: String, CaseIterable, Identifiable {
    case move = "Move", places = "Auto", history = "History", camera = "Camera"
    var id: Self { self }
    var icon: String {
        switch self { case .move: return "arrow.up.and.down.and.arrow.left.and.right"; case .places: return "arrow.triangle.2.circlepath"; case .history: return "clock.arrow.circlepath"; case .camera: return "slider.horizontal.3" }
    }
}

struct TabStrip: View {
    @Binding var tab: Tab
    @Namespace private var space
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { t in
                Button { withAnimation(.snappy(duration: 0.3)) { tab = t } } label: {
                    VStack(spacing: 4) {
                        Image(systemName: t.icon).font(.system(size: 17, weight: .semibold)).frame(height: 21)
                        Text(t.rawValue).font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(tab == t ? Look.accent : Look.quiet)
                    .background { if tab == t { RoundedRectangle(cornerRadius: 17).fill(Look.raised).shadow(color: .black.opacity(0.1), radius: 5, y: 2).matchedGeometryEffect(id: "tab", in: space) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(tab == t ? [.isSelected] : [])
            }
        }
        .padding(4).background(Look.ink.opacity(0.07), in: .rect(cornerRadius: 21)).padding(.horizontal, 12)
        .sensoryFeedback(.selection, trigger: tab)
    }
}

/// A raised group of related controls.
struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(.headline, design: .rounded)).foregroundStyle(Look.ink).padding(.leading, 6).accessibilityAddTraits(.isHeader) }
            VStack(spacing: 0) { content }.padding(.horizontal, 14).padding(.vertical, 4).frame(maxWidth: .infinity)
                .background(Look.raised, in: .rect(cornerRadius: 20))
        }
    }
}

struct Line<Control: View>: View {
    let icon: String, title: String
    var detail: String?
    @ViewBuilder var control: Control
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Look.accent).frame(width: 34, height: 34).background(Look.glow.opacity(0.18), in: .rect(cornerRadius: 10)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(Look.ink)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Look.quiet).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.vertical, 9).frame(minHeight: 54)
    }
}

struct Rule: View { var body: some View { Rectangle().fill(Look.ink.opacity(0.08)).frame(height: 1).padding(.leading, 46) } }

/// A switch for one of the camera's own settings.
struct Switch: View {
    let icon: String, title: String
    var detail: String?
    let value: WritableKeyPath<Info, Bool>, order: (Bool) -> Order
    @Environment(AppModel.self) private var model
    var body: some View {
        Line(icon: icon, title: title, detail: detail) {
            Toggle(title, isOn: Binding(get: { model.info?[keyPath: value] ?? false }, set: { v in model.change(order(v)) { $0[keyPath: value] = v } })).labelsHidden().tint(Look.accent)
        }
    }
}

struct Waiting: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 12) {
            if model.state == .searching || model.state == .connecting || model.state == .live { ProgressView().controlSize(.large).tint(Look.accent); Text("Asking the camera…") }
            else { Image(systemName: "wifi.slash").font(.largeTitle); Text("These need the camera to be connected.") }
        }
        .font(.subheadline.weight(.medium)).foregroundStyle(Look.quiet).multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
