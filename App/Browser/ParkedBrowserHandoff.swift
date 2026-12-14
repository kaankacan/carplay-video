import Combine
import Foundation

@MainActor
final class ParkedBrowserHandoff: ObservableObject {
    struct Request: Equatable {
        let id = UUID()
        let url: URL
    }

    static let shared = ParkedBrowserHandoff()
    @Published private(set) var pending: Request?
    @Published private(set) var carMode: CarSessionMode?
    private var carOwner: UUID?
    private var requestOwner: UUID?
    private let phoneOwner = UUID()
    private weak var activeBrowser: BrowserSession?

    var allowsPhoneStart: Bool { carMode == nil || carMode == .parked }

    func updateCar(_ owner: UUID, mode: CarSessionMode) {
        if carOwner != owner || mode != .parked { clear() }
        carOwner = owner
        carMode = mode
    }

    func disconnectCar(_ owner: UUID) {
        guard carOwner == owner else { cancel(from: owner); return }
        clear()
        carOwner = nil
        carMode = nil
    }

    @discardableResult
    func request(_ url: URL, from owner: UUID) -> Bool {
        guard BrowserAddress.isWebURL(url), carOwner == nil || (carOwner == owner && carMode == .parked) else { return false }
        if requestOwner != owner { clear() }
        requestOwner = owner
        pending = Request(url: url)
        return true
    }

    @discardableResult
    func presentPending(in session: BrowserSession) -> Bool {
        guard let pending, allowsPhoneStart else { return false }
        self.pending = nil
        if activeBrowser !== session { activeBrowser?.closeParkedTab() }
        activeBrowser = session
        session.openParkedSite(pending.url)
        return true
    }

    func openFromPhone(in session: BrowserSession) -> Bool {
        openFromPhone(CarBrowser.youTubeHomeURL, in: session)
    }

    func openFromPhone(_ url: URL, in session: BrowserSession) -> Bool {
        guard allowsPhoneStart, request(url, from: carOwner ?? phoneOwner) else { return false }
        return presentPending(in: session)
    }

    func cancel(from owner: UUID) {
        if requestOwner == owner { clear() }
    }

    private func clear() {
        pending = nil
        activeBrowser?.closeParkedTab()
        activeBrowser = nil
        requestOwner = nil
    }
}
