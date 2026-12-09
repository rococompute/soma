import SwiftUI
import WidgetKit

enum SomaFace {
    static let kind = "SomaComplication"
    private static let key = "screen"

    private static var defaults: UserDefaults {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SomaAppGroup") as? String,
              let store = UserDefaults(suiteName: group) else {
            preconditionFailure("The watch app and complication must share an App Group")
        }
        return store
    }

    static var screen: Int {
        guard let saved = defaults.object(forKey: key) as? Int,
              SomaFaceModel.values.indices.contains(saved) else { return SomaFaceModel.initial }
        return saved
    }

    static func publish(_ index: Int) {
        guard screen != index else { return }
        defaults.set(index, forKey: key)
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}

#if SOMA_WIDGET_EXTENSION
struct FaceEntry: TimelineEntry {
    let date = Date()
    let screen: Int
}

struct FaceProvider: TimelineProvider {
    func placeholder(in context: Context) -> FaceEntry {
        FaceEntry(screen: SomaFaceModel.initial)
    }

    func getSnapshot(in context: Context, completion: @escaping (FaceEntry) -> Void) {
        completion(FaceEntry(screen: SomaFace.screen))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FaceEntry>) -> Void) {
        getSnapshot(in: context) { completion(Timeline(entries: [$0], policy: .never)) }
    }
}

@main struct SomaComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SomaFace.kind, provider: FaceProvider()) { entry in
            SomaFamilyFace(summary: SomaFaceModel.values[entry.screen], layout: SomaFaceModel.layout(entry.screen))
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: SomaFaceModel.title))
        .description(Text("Shows the latest value from the app."))
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}
#endif
