import SwiftUI
import WidgetKit

struct SomaFaceLayout {
    var inline: String? = nil
    var circular: String? = nil
    var rectangular: (String, String)? = nil
}

struct SomaFamilyFace: View {
    let summary: String
    let layout: SomaFaceLayout
    @Environment(\.widgetFamily) private var family
    var body: some View { content(for: family) }

    @ViewBuilder func content(for family: WidgetFamily) -> some View {
        switch family {
        case .accessoryInline:
            Text(verbatim: layout.inline ?? summary)
        case .accessoryCircular where layout.circular != nil:
            Text(verbatim: layout.circular ?? summary)
                .font(.title2.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        case .accessoryRectangular:
            if let (label, value) = layout.rectangular {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: label).font(.caption).lineLimit(1)
                    Text(verbatim: value).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                }
            } else { Text(verbatim: summary) }
        default:
            Text(verbatim: summary)
        }
    }
}
