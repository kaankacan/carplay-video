import Foundation

enum CarBrowserPreferences {
    static let autoVideoFocusKey = "carBrowser.autoVideoFocus"
    static let pageScale: CGFloat = 0.5
    static let youTubeHomeURL = URL(string: "https://www.youtube.com/")!

    static var automaticallyFocusesVideo: Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: autoVideoFocusKey) == nil
            ? true : defaults.bool(forKey: autoVideoFocusKey)
    }
}
