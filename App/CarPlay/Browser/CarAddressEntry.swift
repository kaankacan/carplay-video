import CarPlay
import CoreMedia

enum CarAddressDestination: Equatable {
    case webPage, audio, video

    init(url: URL, supportsVideo: Bool) {
        guard case let .stream(stream)? = try? MediaInput.parse(url.absoluteString), stream == url else {
            self = .webPage
            return
        }
        self = supportsVideo && !MediaInput.isAudioURL(url) ? .video : .audio
    }

    var title: String {
        switch self {
        case .webPage: return "Okuma görünümünde aç"
        case .audio: return "Araçta sesini çal"
        case .video: return "Araçta videoyu oynat"
        }
    }

    @MainActor
    func configurePlayback(on row: CPListItem) {
        guard #available(iOS 27.0, *), self != .webPage else { return }
        row.playbackConfiguration = CPPlaybackConfiguration(
            preferredPresentation: self == .video ? .video : .audio,
            playbackAction: .play, elapsedTime: .zero, duration: .zero)
    }
}

@MainActor
final class CarAddressEntry: NSObject, CPSearchTemplateDelegate {
    private let canUse: (CPSearchTemplate) -> Bool
    private let supportsVideo: () -> Bool
    private let open: (URL) -> Void
    private weak var template: CPSearchTemplate?
    private var destination: URL?

    init(canUse: @escaping (CPSearchTemplate) -> Bool, supportsVideo: @escaping () -> Bool = { false },
         open: @escaping (URL) -> Void) {
        self.canUse = canUse
        self.supportsVideo = supportsVideo
        self.open = open
        super.init()
    }

    func makeTemplate() -> CPSearchTemplate {
        invalidate()
        let entry = CPSearchTemplate()
        entry.delegate = self
        template = entry
        return entry
    }

    func invalidate() {
        template?.delegate = nil
        template = nil
        destination = nil
    }

    func searchTemplate(_ template: CPSearchTemplate, updatedSearchText text: String,
                        completionHandler: @escaping ([CPListItem]) -> Void) {
        guard template === self.template, canUse(template) else { completionHandler([]); return }
        destination = nil
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = input.lowercased() == "youtube" ? CarBrowser.youTubeHomeURL.absoluteString : input
        guard let url = BrowserAddress.resolve(address, allowSearch: false) else { completionHandler([]); return }
        destination = url
        let target = CarAddressDestination(url: url, supportsVideo: supportsVideo())
        let result = CPListItem(text: target.title, detailText: url.absoluteString)
        result.userInfo = url
        target.configurePlayback(on: result)
        completionHandler([result])
    }

    func searchTemplate(_ template: CPSearchTemplate, selectedResult item: CPListItem,
                        completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        guard let url = item.userInfo as? URL, url == destination else { return }
        searchTemplateSearchButtonPressed(template)
    }

    func searchTemplateSearchButtonPressed(_ template: CPSearchTemplate) {
        guard template === self.template, canUse(template), let destination else { return }
        open(destination)
    }
}
