import WebKit

/// Local WebKit rules for the two in-app browsers. No proxy, browsing history
/// or downloaded rule updates. The dedicated embedded player uses its own config.
@MainActor
final class BrowserAdFilter {
    static let shared = BrowserAdFilter()
    nonisolated static let preferenceKey = "browser.filterThirdPartyAds"
    private let controllers = NSHashTable<WKUserContentController>.weakObjects()
    private var rules: WKContentRuleList?
    private var compiling = false
    private var enabled = UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? false

    func attach(to controller: WKUserContentController) {
        guard !controllers.contains(controller) else { return }
        controllers.add(controller)
        guard enabled else { return }
        if let rules { controller.add(rules) }
        else { prepare() }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        if let rules {
            for controller in controllers.allObjects {
                if value { controller.add(rules) }
                else { controller.remove(rules) }
            }
        } else if value { prepare() }
    }

    func prepare() {
        guard enabled, !compiling, rules == nil,
              let file = Bundle.main.url(forResource: "BrowserAds", withExtension: "json"),
              let json = try? String(contentsOf: file, encoding: .utf8),
              !json.isEmpty else { return }
        let defaultStore: WKContentRuleListStore? = WKContentRuleListStore.default()
        guard let store = defaultStore else { return }
        compiling = true
        store.compileContentRuleList(forIdentifier: "CarPlayVideo-AdHosts-v1", encodedContentRuleList: json) { [weak self] result, _ in
            guard let self else { return }
            self.compiling = false
            guard let result else { return }
            self.rules = result
            if self.enabled {
                for controller in self.controllers.allObjects { controller.add(result) }
            }
        }
    }
}
