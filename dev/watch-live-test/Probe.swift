// A simulator-only entry point in the staged extension binary. Normal
// WidgetKit launches still enter the generated widget. The probe runs the
// same provider and SwiftUI family views in the extension's own bundle.
#if SOMA_WIDGET_EXTENSION
import Foundation
import SwiftUI
import WidgetKit

@main struct SnapshotProbe {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--verify" else {
            SomaLiveComplication.main()
            return
        }
        let phase = CommandLine.arguments[2]
        let detailed = phase == "updated"
        let value = phase == "initial" ? "Ready" : (phase == "edited" ? "Edited" : "Ready!")
        let snapshot = LiveProvider().currentEntry().snapshot
        let url = snapshot.target?.widgetURL
        precondition(url?.absoluteString == "soma-" + String(Bundle.main.bundleIdentifier!.dropLast(".widget".count)) + "://route?name=editor&parameter=value")
        precondition(snapshot.summary == value)
        let face = SomaFamilyFace(summary: snapshot.summary, layout: snapshot.faceLayout)

        func pixels<V: View>(_ view: V) -> Data {
            let renderer = ImageRenderer(content: view.foregroundStyle(.white)
                .frame(width: 160, height: 52).background(Color.black))
            let image = renderer.cgImage!
            return image.dataProvider!.data! as Data
        }
        func matches<V: View>(_ family: WidgetFamily, _ expected: V) {
            let actual = pixels(face.content(for: family))
            precondition(actual != pixels(Text(verbatim: "")), "Empty rendered family")
            precondition(actual == pixels(expected), "Wrong family presentation")
        }
        if detailed {
            matches(.accessoryInline, Text(verbatim: "Now Ready!"))
            matches(.accessoryCircular, Text(verbatim: value).font(.title2.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5))
            matches(.accessoryRectangular, VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: "Status").font(.caption).lineLimit(1)
                Text(verbatim: value).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            })
        } else {
            for family: WidgetFamily in [.accessoryInline, .accessoryCircular, .accessoryRectangular] {
                matches(family, Text(verbatim: value))
            }
        }
        print("Verified \(phase) in \(Bundle.main.bundleIdentifier ?? "unknown")")
    }
}
#endif
