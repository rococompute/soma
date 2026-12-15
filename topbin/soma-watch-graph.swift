import SwiftUI
import WidgetKit

private struct GraphFeed: Decodable {
    struct Node: Decodable, Identifiable {
        let id, label: String
        let parent: String?
        let x, y: Double
        let rgb: UInt32
        let waiting: Bool?
    }
    struct Edge: Decodable {
        let source, target: String
        let rgb: UInt32
        let width: Double
    }
    let edges: [Edge]?
    let version: Int
    let nodes: [Node]
    let metrics: [String: Int]

    /// The feed's address, then any fallbacks (`SomaGraphFallbackURLs`, e.g.
    /// the same feed over a VPN when the watch is away from home).
    private static let addresses: [URL] = {
        let info = Bundle.main
        let primary = (info.object(forInfoDictionaryKey: "SomaGraphURL") as? String).flatMap(URL.init(string:))
        let fallbacks = (info.object(forInfoDictionaryKey: "SomaGraphFallbackURLs") as? [String] ?? []).compactMap(URL.init(string:))
        return (primary.map { [$0] } ?? []) + fallbacks
    }()
    /// The address that answered last; a new request tries it first.
    nonisolated(unsafe) private static var preferred = 0

    static func update(after revision: String? = nil) async throws -> (feed: Self?, revision: String?) {
        guard !addresses.isEmpty else { throw URLError(.badURL) }
        // A long poll stays on the address that answered; a fresh request
        // walks the others when that one can't be reached.
        let order = revision == nil
            ? (0..<addresses.count).map { (preferred + $0) % addresses.count } : [preferred]
        var failure: Error = URLError(.cannotConnectToHost)
        for index in order {
            do {
                let result = try await update(from: addresses[index], after: revision,
                                              timeout: revision != nil ? 35 : addresses.count > 1 ? 6 : 12)
                preferred = index
                return result
            } catch let error as URLError where unreachable(error) {
                failure = error
            }
        }
        throw failure
    }

    private static func unreachable(_ error: URLError) -> Bool {
        [.timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .networkConnectionLost,
         .notConnectedToInternet, .secureConnectionFailed, .appTransportSecurityRequiresSecureConnection]
            .contains(error.code)
    }

    private static func update(from url: URL, after revision: String?, timeout: TimeInterval) async throws -> (feed: Self?, revision: String?) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let revision {
            request.setValue(revision, forHTTPHeaderField: "If-None-Match")
            request.setValue("wait=20", forHTTPHeaderField: "Prefer")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 304, revision != nil { return (nil, revision) }
        guard http.statusCode == 200, data.count <= 2_097_152 else {
            throw URLError(.badServerResponse)
        }
        let feed = try JSONDecoder().decode(Self.self, from: data)
        let ids = Set(feed.nodes.map(\.id))
        guard feed.version == 1, ids.count == feed.nodes.count, feed.metrics[SomaGraphModel.metric] != nil,
              (feed.edges ?? []).allSatisfy({ ids.contains($0.source) && ids.contains($0.target) && $0.width > 0 }),
              feed.nodes.allSatisfy({ $0.parent.map(ids.contains) ?? true }) else { throw URLError(.cannotParseResponse) }
        // An ETag by itself does not imply that a server supports waiting.
        let tag = http.value(forHTTPHeaderField: "X-Soma-Graph-Wait") == "20"
            ? http.value(forHTTPHeaderField: "ETag") : nil
        return (feed, tag)
    }
}

#if !SOMA_WIDGET_EXTENSION
import WatchKit

private struct GraphHoldFeedback: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var holds = 0

    func body(content: Content) -> some View {
        if SomaGraphModel.holdFeedback {
            content
                .keyframeAnimator(initialValue: CGFloat(1), trigger: holds) { [reduceMotion] graph, scale in
                    graph.scaleEffect(reduceMotion ? 1 : scale)
                } keyframes: { _ in
                    CubicKeyframe(0.92, duration: 0.14, startVelocity: 0, endVelocity: 0)
                    CubicKeyframe(1.04, duration: 0.22, startVelocity: 0, endVelocity: 0)
                    CubicKeyframe(1, duration: 0.16, startVelocity: 0, endVelocity: 0)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                    WKInterfaceDevice.current().play(.click)
                    holds += 1
                })
        } else {
            content
        }
    }
}

private struct GraphDrawing: View {
    let nodes: [GraphFeed.Node]
    let edges: [GraphFeed.Edge]?
    let labels: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if !reduceMotion && !dimmed && phase != .background && nodes.contains(where: { $0.waiting == true }) {
            TimelineView(.animation(minimumInterval: 1.0 / 24)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6)
                drawing(pulse: (1 - cos(time * 2 * .pi / 1.6)) / 2)
            }
        } else {
            drawing(pulse: nil)
        }
    }

    private func drawing(pulse: Double?) -> some View {
        Canvas { context, size in
            guard let x0 = nodes.map(\.x).min(), let x1 = nodes.map(\.x).max(),
                  let y0 = nodes.map(\.y).min(), let y1 = nodes.map(\.y).max() else { return }
            let scale = min(max(1, size.width - 24) / max(1, x1 - x0),
                            max(1, size.height - 28) / max(1, y1 - y0))
            func point(_ node: GraphFeed.Node) -> CGPoint {
                CGPoint(x: size.width / 2 + (node.x - (x1 + x0) / 2) * scale,
                        y: size.height / 2 - 3 + (node.y - (y1 + y0) / 2) * scale)
            }
            let points = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, point($0)) })
            func color(_ rgb: UInt32) -> Color {
                Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                      blue: Double(rgb & 255) / 255)
            }
            func line(_ from: String, _ to: String, _ ink: Color, _ width: Double) {
                guard let start = points[from], let end = points[to] else { return }
                var path = Path()
                path.move(to: start)
                path.addLine(to: end)
                context.stroke(path, with: .color(ink), lineWidth: width)
            }
            if let edges {
                for edge in edges { line(edge.source, edge.target, color(edge.rgb), edge.width) }
            } else {
                for node in nodes {
                    if let parent = node.parent { line(parent, node.id, .secondary, 1) }
                }
            }
            for node in nodes {
                let p = point(node)
                let color = color(node.rgb)
                let dot = Path(ellipseIn: CGRect(x: p.x-4, y: p.y-4, width: 8, height: 8))
                if node.waiting == true {
                    let amount = pulse ?? 0
                    context.fill(dot, with: .color(color.opacity(1 - 0.60 * amount)))
                    let border = StrokeStyle(lineWidth: 3.5 - 2 * amount, dash: pulse == nil ? [2, 2] : [])
                    context.stroke(dot, with: .color(color.opacity(1 - 0.45 * amount)), style: border)
                } else {
                    context.fill(dot, with: .color(color))
                }
                if labels && !node.label.isEmpty {
                    let text = context.resolve(Text(verbatim: String(node.label.prefix(22))).font(.system(size: 10)))
                    let half = min(size.width / 2, text.measure(in: size).width / 2)
                    context.draw(text, at: CGPoint(x: max(half, min(size.width-half, p.x)), y: p.y+5), anchor: .top)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("graph")
        .accessibilityLabel(Text(verbatim: nodes.map(\.label).joined(separator: ", ")))
    }
}

struct SomaGraphView: View {
    @State private var feed: GraphFeed?
    @State private var failure: String?
    @ScaledMetric private var labelIconSize: CGFloat = 16
    @State private var labels = SomaGraphModel.initialLabels
    @Environment(\.scenePhase) private var phase
    private var hasLabelAction: Bool { SomaGraphModel.primaryAction(labels) != labels }
    private func toggle() { labels = SomaGraphModel.primaryAction(labels) }

    private var labelButton: some View {
        Button(action: toggle) {
            Image(labels ? "tag-fill" : "tag").resizable().scaledToFit()
                .frame(width: labelIconSize, height: labelIconSize)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(labels ? "Hide labels" : "Show labels")
    }

    var body: some View {
        VStack(spacing: 1) {
            if let feed {
                let graph = GraphDrawing(nodes: feed.nodes, edges: feed.edges, labels: labels)
                    .modifier(GraphHoldFeedback())
                #if SOMA_WATCH_VOICE
                    .modifier(GraphVoiceTap())
                #endif
                if hasLabelAction {
                    graph.contentShape(Rectangle()).onTapGesture(count: 2, perform: toggle)
                } else {
                    graph
                }
            } else if failure == nil {
                ProgressView()
            }
            if let failure {
                Text(feed == nil ? failure : "Showing last graph").font(.caption2)
                    .multilineTextAlignment(.center)
            }
            if hasLabelAction {
                if #available(watchOS 11, *) {
                    labelButton.handGestureShortcut(.primaryAction)
                } else { labelButton }
            }
        }
        .navigationTitle(SomaGraphModel.title)
        #if SOMA_GRAPH_ICON_FACE
        .onAppear { WidgetCenter.shared.reloadTimelines(ofKind: "SomaGraphMetric") }
        #endif
        .task(id: phase == .background) {
            guard phase != .background else { return }
            var revision: String?
            while !Task.isCancelled {
                do {
                    let update = try await GraphFeed.update(after: revision)
                    try Task.checkCancellation()
                    revision = update.revision
                    if let next = update.feed {
                        #if !SOMA_GRAPH_ICON_FACE
                        if failure != nil || next.metrics[SomaGraphModel.metric] != feed?.metrics[SomaGraphModel.metric] {
                            WidgetCenter.shared.reloadTimelines(ofKind: "SomaGraphMetric")
                        }
                        #endif
                        feed = next
                    }
                    failure = nil
                    if revision != nil { continue }
                } catch {
                    if Task.isCancelled { return }
                    failure = error.localizedDescription
                    revision = nil
                }
                do { try await Task.sleep(nanoseconds: failure == nil ? 10_000_000_000 : 2_000_000_000) } catch { return }
            }
        }
    }
}
#else
#if SOMA_GRAPH_ICON_FACE
private struct LogoEntry: TimelineEntry {
    let date = Date()
}

private struct LogoProvider: TimelineProvider {
    func placeholder(in context: Context) -> LogoEntry { LogoEntry() }
    func getSnapshot(in context: Context, completion: @escaping (LogoEntry) -> Void) {
        completion(LogoEntry())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LogoEntry>) -> Void) {
        completion(Timeline(entries: [LogoEntry()], policy: .never))
    }
}

private struct GraphFaceLogo: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    var body: some View {
        if family == .accessoryInline {
            Label { Text(verbatim: SomaGraphModel.faceTitle) } icon: { Image("FaceInline").renderingMode(.template) }
        } else if renderingMode == .fullColor {
            Image("FaceLogo").renderingMode(.original).resizable().scaledToFit().clipShape(Circle())
        } else {
            Image("FaceGlyph").renderingMode(.template).resizable().scaledToFit().padding(2)
        }
    }
}

@main struct SomaGraphMetric: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SomaGraphMetric", provider: LogoProvider()) { _ in
            GraphFaceLogo()
                .unredacted()
                .accessibilityLabel(Text(verbatim: SomaGraphModel.faceTitle))
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: SomaGraphModel.faceTitle))
        .description(Text(verbatim: SomaGraphModel.title))
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}
#else
private struct MetricEntry: TimelineEntry {
    let date: Date
    let value: Int?
}

private struct MetricProvider: TimelineProvider {
    func placeholder(in context: Context) -> MetricEntry { MetricEntry(date: Date(), value: nil) }
    func getSnapshot(in context: Context, completion: @escaping (MetricEntry) -> Void) {
        Task { completion(await read()) }
    }
    private func read() async -> MetricEntry {
        let feed = try? await GraphFeed.update().feed
        return MetricEntry(date: Date(), value: feed?.metrics[SomaGraphModel.metric])
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<MetricEntry>) -> Void) {
        Task {
            let entry = await read()
            let expiry = MetricEntry(date: entry.date.addingTimeInterval(1800), value: nil)
            completion(Timeline(entries: [entry, expiry], policy: .after(entry.date.addingTimeInterval(entry.value == nil ? 300 : 900))))
        }
    }
}

@main struct SomaGraphMetric: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SomaGraphMetric", provider: MetricProvider()) { entry in
            let value = entry.value.map(String.init) ?? "—"
            SomaFamilyFace(summary: value, layout: SomaGraphModel.layout(value))
                .accessibilityLabel(Text(verbatim: SomaGraphModel.faceTitle))
                .accessibilityValue(Text(verbatim: entry.value.map(String.init) ?? "Unavailable"))
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: SomaGraphModel.faceTitle))
        .description(Text(verbatim: SomaGraphModel.title))
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}
#endif
#endif
