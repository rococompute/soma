import Foundation
import SwiftUI
import WidgetKit
import OSLog

struct SomaLocation: Hashable, Codable {
    let name, parameter: String

    var widgetURL: URL? {
        guard let scheme = Bundle.main.object(forInfoDictionaryKey: "SomaNavigationScheme") as? String else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "route"
        parts.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "parameter", value: parameter)]
        return parts.url
    }
}

struct SomaSnapshot: Codable, Equatable {
    struct Rectangle: Codable, Equatable { let label, value: String }
    struct Layout: Codable, Equatable {
        let inline, circular: String?
        let rectangular: Rectangle?
    }
    let summary: String
    let layout: Layout
    var target: SomaLocation? = nil

    var faceLayout: SomaFaceLayout {
        SomaFaceLayout(inline: layout.inline, circular: layout.circular,
                       rectangular: layout.rectangular.map { ($0.label, $0.value) })
    }
}

enum SomaLiveFace {
    static let kind = "SomaLiveComplication"

    private static func file() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "SomaAppGroup") as? String,
              let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { throw CocoaError(.fileNoSuchFile) }
        return root.appendingPathComponent("soma-live-complication.json")
    }

    private static func read(_ url: URL) throws -> SomaSnapshot {
        try JSONDecoder().decode(SomaSnapshot.self, from: Data(contentsOf: url))
    }

    static var current: SomaSnapshot { (try? read(file())) ?? SomaLiveModel.initial }

#if SOMA_WATCH_FACE
    @MainActor static func publish(_ snapshot: SomaSnapshot) {
        do {
            let url = try file()
            guard (try? read(url)) != snapshot else { return }
            try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        } catch {
            Logger().error("Could not publish complication: \(error.localizedDescription)")
        }
    }
#endif
}

#if SOMA_WIDGET_EXTENSION
struct LiveEntry: TimelineEntry {
    let date = Date()
    let snapshot: SomaSnapshot
}

struct LiveProvider: TimelineProvider {
    func currentEntry() -> LiveEntry { LiveEntry(snapshot: SomaLiveFace.current) }
    func placeholder(in context: Context) -> LiveEntry { LiveEntry(snapshot: SomaLiveModel.initial) }
    func getSnapshot(in context: Context, completion: @escaping (LiveEntry) -> Void) {
        completion(currentEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LiveEntry>) -> Void) {
        getSnapshot(in: context) { completion(Timeline(entries: [$0], policy: .never)) }
    }
}

@main struct SomaLiveComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SomaLiveFace.kind, provider: LiveProvider()) { entry in
            SomaFamilyFace(summary: entry.snapshot.summary, layout: entry.snapshot.faceLayout)
                .containerBackground(.clear, for: .widget)
                .widgetURL(entry.snapshot.target?.widgetURL)
        }
        .configurationDisplayName(Text(verbatim: SomaLiveModel.title))
        .description(Text("Shows the latest value from the app."))
        .supportedFamilies([.accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}
#endif
