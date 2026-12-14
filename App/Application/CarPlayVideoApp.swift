import SwiftUI

@main
struct CarPlayVideoApp: App {
#if CARPLAYVIDEO_CARPLAY_WINDOW
    @UIApplicationDelegateAdaptor(CarWindowAppDelegate.self) private var appDelegate
#endif
    @StateObject private var library = MediaLibrary.shared
    init() { BrowserAdFilter.shared.prepare() }

    var body: some Scene {
        WindowGroup {
#if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-test-window-browser") {
                CarWindowBrowserPreview()
            } else {
                PhoneTabs(library: library)
            }
#else
            PhoneTabs(library: library)
#endif
        }
    }
}
