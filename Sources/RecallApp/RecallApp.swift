import SwiftUI

@main
struct RecallApp: App {
    @NSApplicationDelegateAdaptor(RecallApplicationDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            RecallSettingsView()
        }
    }
}
