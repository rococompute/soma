// Run the generated host's URL handler with the same URL as the complication.
// UI tests enter the normal SwiftUI application through SomaApp.main().
import Foundation
import SwiftUI

@main struct RouteProbe {
    @MainActor static func main() {
        // Read the previous process’s persisted route before constructing a
        // Store or showing any UI in the relaunched host.
        if let index = CommandLine.arguments.firstIndex(of: "--expect-saved-path") {
            let expected = CommandLine.arguments[index + 1]
            let data = UserDefaults.standard.data(forKey: "soma.navigation.live-status")
            let saved = data.flatMap { try? JSONDecoder().decode([SomaLocation].self, from: $0) }
            let actual = saved?.map { $0.name + "=" + $0.parameter }.joined(separator: "/")
            precondition(actual == expected, "Saved path: \(String(describing: actual)); expected: \(expected)")
        }
        guard CommandLine.arguments.contains("--verify-routes") else {
            SomaApp.main()
            return
        }
        let editor = SomaLocation(name: "editor", parameter: "value")
        let options = SomaLocation(name: "options", parameter: "status")
        let store = Store()
        store.navigate(.root)
        store.open(SomaLiveFace.current.target!.widgetURL!)
        precondition(store.path == [editor])
        store.open(options.widgetURL!)
        precondition(store.path == [options])
        store.open(SomaLocation(name: "editor", parameter: "invalid").widgetURL!)
        precondition(store.path.isEmpty)
        store.open(SomaLocation(name: "removed", parameter: "value").widgetURL!)
        precondition(store.path.isEmpty)

        // Model an earlier app version which saved a now-removed middle screen.
        store.path = [options, SomaLocation(name: "removed", parameter: ""), editor]
        precondition(Store().path == [options])
        store.path = []
        print("Verified complication route, parameter validation and restoration prefix")
    }
}
