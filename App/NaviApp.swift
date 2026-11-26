import NaviAppUI
import NaviLexicon
import SwiftUI

@main
struct NaviApp: App {
    init() {
        _ = NaviLexicon.bundle
    }

    var body: some Scene {
        WindowGroup {
            NaviAppRootView()
        }
    }
}
