// Host app of the sim-shots UI-test harness. It is never shown: the UI test drives the app under test
// (by its bundle identifier). A UI-test bundle just needs some host app to exist.
import SwiftUI

@main
struct SimShotsHostApp: App {
    var body: some Scene {
        WindowGroup {
            Text("sim-shots harness")
        }
    }
}
