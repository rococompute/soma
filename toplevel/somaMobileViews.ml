let common = {swift|
import UIKit
import CoreText

struct MobileScreenBackground: PreferenceKey {
    static let defaultValue: Color? = nil
    static func reduce(value: inout Color?, nextValue: () -> Color?) {
        value = nextValue() ?? value
    }
}

struct MobileType: ViewModifier {
    let family: String?
    var points: CGFloat
    let weight: Font.Weight
    let gap: CGFloat
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1
    func body(content: Content) -> some View {
        let font = family.map { Font.custom($0, size: points, relativeTo: .body) }
            ?? .system(size: points * scale)
        content.font(font.weight(weight)).lineSpacing(gap * scale)
    }
}

struct MobileButton: ButtonStyle {
    let fg, bg: Color
    let edge, inset, size: CGFloat
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fixedSize(horizontal: false, vertical: true)
            .padding(inset).frame(minHeight: size).foregroundStyle(fg).background(bg)
            .border(focused ? Color.accentColor : fg, width: focused ? max(2, edge) : edge)
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.5)
    }
}
struct MobileActionRow: ButtonStyle {
    let normal, pressed: MobileButton
    func makeBody(configuration: Configuration) -> some View {
        let style = configuration.isPressed ? pressed : normal
        configuration.label
            .lineLimit(nil).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(style.inset)
            .frame(maxWidth: .infinity, minHeight: style.size, alignment: .leading)
            .foregroundStyle(style.fg).background(style.bg)
            .border(style.fg, width: style.edge).contentShape(Rectangle())
    }
}
struct MobileStates: ButtonStyle {
    let normal, pressed, focused, disabled, pending: MobileButton
    let busy: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var hasFocus
    init(normal: MobileButton, pressed: MobileButton, focused: MobileButton, disabled: MobileButton, pending: MobileButton, busy: Bool) {
        self.normal = normal; self.pressed = pressed; self.focused = focused
        self.disabled = disabled; self.pending = pending; self.busy = busy
    }
    func makeBody(configuration: Configuration) -> some View {
        let style = busy ? pending : !enabled ? disabled : configuration.isPressed ? pressed : hasFocus ? focused : normal
        configuration.label.padding(style.inset).frame(minHeight: style.size)
            .foregroundStyle(style.fg).background(style.bg).border(style.fg, width: style.edge)
    }
}
struct MobileField: View {
    let label, prompt: String
#if os(watchOS)
    enum Keyboard { case `default`, emailAddress, URL, numberPad }
    let keyboard: Keyboard
#else
    let keyboard: UIKeyboardType
#endif
    @Binding var text: String
    let error: String
    var body: some View {
        VStack(alignment: .leading) {
            Text(verbatim: label).accessibilityHidden(true)
            TextField(label, text: $text, prompt: Text(verbatim: prompt))
#if !os(watchOS)
                .keyboardType(keyboard)
#endif
                .accessibilityLabel(Text(verbatim: label)).accessibilityHint(Text(verbatim: error))
            if !error.isEmpty { Text(verbatim: error).foregroundStyle(.red) }
        }
    }
}
private struct MobileRow<Item>: Identifiable {
    let id: String
    let item: Item
}
struct MobileRows<Item, Content: View>: View {
    let items: [Item]
    let key: (Item) -> String
    @ViewBuilder let content: (Item) -> Content
    var body: some View {
        let rows = items.map { MobileRow(id: key($0), item: $0) }
        if let duplicate = duplicateKey(rows.map(\.id)) {
            Text(verbatim: "Duplicate key: " + duplicate)
        } else {
            ForEach(rows) { row in content(row.item) }
        }
    }
    private func duplicateKey(_ keys: [String]) -> String? {
        var seen = Set<String>()
        return keys.first { !seen.insert($0).inserted }
    }
}
struct MobileLink<Parameter: Hashable, Destination: View>: View {
    let title: String
    let parameter: Parameter
    @ViewBuilder let destination: (Parameter) -> Destination
    @State private var selected: Parameter?
    var body: some View {
        Button(title) { selected = parameter }
            .navigationDestination(item: $selected, destination: destination)
    }
}
struct MobileIcon: View {
    let points: [CGPoint]
    var body: some View {
        Canvas { context, rect in
            var path = Path()
            for (i,p) in points.enumerated() {
                let point = CGPoint(x: rect.width*p.x/24, y: rect.height*p.y/24)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            context.fill(path, with: .foreground)
        }.frame(width: 24, height: 24)
    }
}
struct MobileStatus: View {
    let value: String
    var body: some View {
        Text(verbatim: value).onChange(of: value) { _, next in
            AccessibilityNotification.Announcement(next).post()
        }
    }
}
final class UploadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let update: @Sendable (Int) -> Void
    init(_ update: @escaping @Sendable (Int) -> Void) { self.update = update }
    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend total: Int64) {
        if total > 0 { update(Int(Double(totalBytesSent) / Double(total) * 100)) }
    }
}
|swift}

let preview = {swift|
import AVKit
struct MobilePreview: View {
    let label, reference: String
    let audio: Bool
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var unavailable = false
    var body: some View {
        Group {
            if unavailable { Text("Media file unavailable") }
            else if let image { Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(Text(verbatim: label)) }
            else if let player { VideoPlayer(player: player).frame(height: 100).accessibilityLabel(Text(verbatim: label)) }
        }
        .task(id: reference) {
            player?.pause(); player = nil; image = nil; unavailable = false
            guard !reference.isEmpty else { return }
            do {
                let url = try MediaFiles.resolve(reference)
                if audio { player = AVPlayer(url: url) }
                else {
                    guard let photo = UIImage(contentsOfFile: url.path) else { throw CocoaError(.fileReadCorruptFile) }
                    image = photo
                }
            } catch { unavailable = true }
        }
        .onDisappear { player?.pause() }
    }
}
|swift}
