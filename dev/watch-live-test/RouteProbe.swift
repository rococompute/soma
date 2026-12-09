// Run the generated host's URL handler with the same URL as the complication.
// UI tests enter the normal SwiftUI application through SomaApp.main().
import Foundation
import SwiftUI

@main struct RouteProbe {
    @MainActor static func main() {
        guard CommandLine.arguments.contains("--verify-routes") else {
            SomaApp.main()
            return
        }
        let editor = SomaLocation(name: "editor", parameter: "value")
        let options = SomaLocation(name: "options", parameter: "status")
        let store = Store()
        precondition(store.path.isEmpty)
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
