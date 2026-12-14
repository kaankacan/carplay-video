import CarPlay
import XCTest
@testable import CarPlayVideo

final class SceneRegistrationTests: XCTestCase {
    @available(iOS 27.0, *)
    @MainActor
    func testHostRegistersItsCarPlayTemplateDelegate() async throws {
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let manifest = try XCTUnwrap(info["UIApplicationSceneManifest"] as? [String: Any])
        XCTAssertEqual(manifest["UIApplicationSupportsMultipleScenes"] as? Bool, true)
        let scenes = try XCTUnwrap(manifest["UISceneConfigurations"] as? [String: Any])
        if let windows = scenes[CarWindowSceneDelegate.role.rawValue] as? [[String: Any]] {
            XCTAssertEqual(windows.count, 1)
            let window = try XCTUnwrap(windows.first)
            XCTAssertEqual(window["UISceneClassName"] as? String, "UIWindowScene")
            let delegate = try XCTUnwrap(window["UISceneDelegateClassName"] as? String)
            XCTAssertTrue(NSClassFromString(delegate) === CarWindowSceneDelegate.self)
            XCTAssertNil(scenes["CPTemplateApplicationSceneSessionRoleApplication"])
            // Registration is checked here. This test does not create a CarPlay session.
            return
        }
        let role = "CPTemplateApplicationSceneSessionRoleApplication"
        let configurations = try XCTUnwrap(scenes[role] as? [[String: Any]])
        XCTAssertEqual(configurations.count, 1)
        let configuration = try XCTUnwrap(configurations.first)
        XCTAssertEqual(configuration["UISceneClassName"] as? String, "CPTemplateApplicationScene")

        XCTAssertEqual(info["AVInitialRouteSharingPolicy"] as? String, "LongFormVideo")
        let delegateName = try XCTUnwrap(configuration["UISceneDelegateClassName"] as? String)
        let delegateClass: AnyClass = try XCTUnwrap(NSClassFromString(delegateName))
        let delegate: any CPTemplateApplicationSceneDelegate
        if delegateClass === CarAudioSceneDelegate.self {
            delegate = CarAudioSceneDelegate()
        } else if delegateClass === CarVideoSceneDelegate.self {
            delegate = CarVideoSceneDelegate()
        } else {
            return XCTFail("Unexpected CarPlay template delegate: \(delegateName)")
        }
        XCTAssertTrue(delegate.responds(to: #selector(CPTemplateApplicationSceneDelegate.templateApplicationScene(_:didConnect:))))
    }

    @MainActor
    private func rows(in template: CPListTemplate) -> [CPListItem] {
        template.sections.flatMap { $0.items.compactMap { $0 as? CPListItem } }
    }

    @available(iOS 27.0, *)
    @MainActor
    func testBothDelegatesRequireNewModeChoiceEachConnectionAndHideBrowserInAudioMode() throws {
        for scene in [CarAudioSceneDelegate(), CarVideoSceneDelegate()] {
            scene.beginSession(videoSupported: true)
            XCTAssertEqual(scene.mode, .undecided)
            let prompt = scene.makeRootTemplate(videoSupported: true)
            XCTAssertEqual(prompt.title, "Araç park halinde mi?")
            let choices = rows(in: prompt)
            XCTAssertEqual(choices.count, 2)
            XCTAssertTrue(choices.allSatisfy { $0.isEnabled && $0.handler != nil })
            XCTAssertFalse(choices.contains { $0.text == "Tarayıcı" })

            let yes = try XCTUnwrap(choices.first { $0.text == "Evet, park halindeyim" })
            let parkedAction = try XCTUnwrap(yes.handler)
            var confirmations = 0
            parkedAction(yes) { confirmations += 1 }
            XCTAssertEqual(scene.mode, .parked)
            let parked = scene.makeRootTemplate(videoSupported: true)
            XCTAssertTrue(rows(in: parked).contains { $0.text == "Tarayıcı" && $0.handler != nil })
            XCTAssertTrue(rows(in: parked).contains { $0.text == "YouTube" && $0.handler != nil && $0.playbackConfiguration == nil })
            XCTAssertEqual(parked.trailingNavigationBarButtons.first?.title, "Modu değiştir")
            scene.selectMode(.undecided)
            let no = try XCTUnwrap(rows(in: scene.makeRootTemplate(videoSupported: true))
                .first { $0.text == "Hayır, yalnızca ses" })
            let audioAction = try XCTUnwrap(no.handler)
            audioAction(no) { confirmations += 1 }
            XCTAssertEqual(confirmations, 2)
            XCTAssertEqual(scene.mode, .audioOnly)
            let audio = scene.makeRootTemplate(videoSupported: true)
            let audioRows = rows(in: audio)
            XCTAssertFalse(audioRows.contains { $0.text == "Tarayıcı" || $0.userInfo is URL })
            XCTAssertFalse(audioRows.contains { $0.playbackConfiguration?.preferredPresentation == .video })
            XCTAssertFalse(audioRows.contains { $0.text == "YouTube" })

            scene.endSession()
            XCTAssertEqual(scene.mode, .undecided)
            scene.beginSession(videoSupported: true)
            XCTAssertEqual(scene.makeRootTemplate(videoSupported: true).title, prompt.title)
            scene.endSession()
        }
    }

    @available(iOS 27.0, *)
    @MainActor
    func testBothDelegatesAcceptParkedConsentWithoutVideoAndStillOfferAudioOnly() throws {
        for scene in [CarAudioSceneDelegate(), CarVideoSceneDelegate()] {
            scene.beginSession(videoSupported: false)
            let choices = rows(in: scene.makeRootTemplate(videoSupported: false))
            XCTAssertEqual(choices.filter { $0.isEnabled && $0.handler != nil }.compactMap(\.text),
                           ["Evet, park halindeyim", "Hayır, yalnızca ses"])
            let parked = try XCTUnwrap(choices.first { $0.text == "Evet, park halindeyim" })
            try XCTUnwrap(parked.handler)(parked) {}
            XCTAssertEqual(scene.mode, .parked)
            XCTAssertFalse(scene.allowsVideo(videoSupported: false))
            let parkedRows = rows(in: scene.makeRootTemplate(videoSupported: false))
            XCTAssertTrue(parkedRows.contains { $0.text == "Tarayıcı" && $0.isEnabled && $0.handler != nil })
            XCTAssertFalse(parkedRows.contains { $0.playbackConfiguration?.preferredPresentation == .video })
            scene.selectMode(.undecided)
            let audio = try XCTUnwrap(rows(in: scene.makeRootTemplate(videoSupported: false))
                .first { $0.text == "Hayır, yalnızca ses" })
            try XCTUnwrap(audio.handler)(audio) {}
            XCTAssertEqual(scene.mode, .audioOnly)
            XCTAssertFalse(rows(in: scene.makeRootTemplate(videoSupported: false)).contains { $0.text == "Tarayıcı" })
            // A parked selection captured before the explicit audio-only choice must stay inactive.
            try XCTUnwrap(parked.handler)(parked) {}
            XCTAssertEqual(scene.mode, .audioOnly)
            scene.endSession()
            scene.beginSession(videoSupported: false)
            XCTAssertEqual(scene.mode, .undecided)
            XCTAssertEqual(scene.makeRootTemplate(videoSupported: false).title, "Araç park halinde mi?")
            scene.endSession()
        }
    }

    @available(iOS 27.0, *)
    @MainActor
    func testParkedAndAudioLibrariesPreserveSavedMediaAndChangeItsPresentation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MediaLibrary(directory: directory)
        let scene = CarAudioSceneDelegate()
        scene.beginSession(videoSupported: true)
        defer { scene.endSession() }
        scene.selectMode(.audioOnly)
        let empty = scene.librarySections(items: [], library: library, videoSupported: true)
        let samples = empty.flatMap { $0.items.compactMap { $0 as? CPListItem } }
        XCTAssertTrue(samples.contains { $0.text == "Ses test tonu" && $0.handler != nil })
        XCTAssertNotNil(Bundle.main.url(forResource: "audio-test-tone", withExtension: "m4a"))

        let podcast = try library.addLink("https://example.org/podcast.mp3")
        let direct = try library.addLink("https://example.org/klip.MP4?title=demo")
        let hls = try library.addLink("https://example.org/canli.m3u8")
        let bundled = try XCTUnwrap(Bundle.main.url(forResource: "playback-demo", withExtension: "mp4"))
        let imported = try library.importFile(bundled)
        let invalid = MediaItem(id: UUID(), title: "Web sayfası", kind: .stream, youtubeID: nil,
                                source: "https://example.org/index.html", position: 0)
        for (mode, supported) in [(CarSessionMode.parked, true), (.parked, false),
                                  (.audioOnly, true), (.audioOnly, false)] {
            scene.beginSession(videoSupported: supported)
            scene.selectMode(mode)
            let sections = scene.librarySections(items: [invalid] + library.items, library: library, videoSupported: supported)
            let rows = sections.flatMap { $0.items.compactMap { $0 as? CPListItem } }
            XCTAssertFalse(rows.contains { $0.text == invalid.title })
            let sound = try XCTUnwrap(rows.first { $0.text == podcast.title })
            XCTAssertNotNil(sound.handler)
            XCTAssertEqual(sound.playbackConfiguration?.preferredPresentation, .audio)
            for item in [direct, hls, imported] {
                let row = try XCTUnwrap(rows.first { $0.text == item.title })
                XCTAssertNotNil(row.handler)
                XCTAssertEqual(row.playbackConfiguration?.preferredPresentation, mode == .parked && supported ? .video : .audio)
            }
        }
    }

    @available(iOS 27.0, *)
    @MainActor
    func testCarBrowserSeparatesSiteLinksFromPlayableVideos() throws {
        let favorites = [
            BrowserBookmark(id: UUID(), title: "Site", url: try XCTUnwrap(URL(string: "https://example.org/"))),
            BrowserBookmark(id: UUID(), title: "Ses", url: try XCTUnwrap(URL(string: "https://example.org/podcast.mp3"))),
            BrowserBookmark(id: UUID(), title: "Yayın", url: try XCTUnwrap(URL(string: "https://example.org/live.m3u8"))),
            BrowserBookmark(id: UUID(), title: "Film", url: try XCTUnwrap(URL(string: "https://youtu.be/aqz-KE-bpKQ")))
        ]
        for supported in [false, true] {
            let delegate = CarBrowser(mode: { .parked }, supportsVideo: { supported })
            let browser = delegate.makeBrowserTemplate(favorites: favorites)
            XCTAssertEqual(browser.title, "Tarayıcı")
            let sections = browser.sections.map { $0.items.compactMap { $0 as? CPListItem } }
            let menu = try XCTUnwrap(sections.first)
            XCTAssertEqual(menu.compactMap(\.text), ["Adres gir", "Örnek site", "YouTube"])
            let example = try XCTUnwrap(menu.first { $0.text == "Örnek site" })
            XCTAssertEqual(example.userInfo as? URL, CarBrowser.examplePageURL)
            XCTAssertNotNil(example.handler)
            let address = try XCTUnwrap(menu.first { $0.text == "Adres gir" })
            XCTAssertTrue(address.isEnabled)
            XCTAssertNotNil(address.handler)
            let home = try XCTUnwrap(menu.first { $0.text == "YouTube" })
            XCTAssertEqual(home.userInfo as? URL, CarBrowser.youTubeHomeURL)
            XCTAssertEqual(home.detailText, CarAddressDestination.webPage.title)
            XCTAssertNotNil(home.handler)
            let bookmarks = try XCTUnwrap(sections.last)
            XCTAssertEqual(bookmarks.compactMap(\.text), ["Site", "Ses", "Yayın", "Film"])
            for (name, url) in [("Site", favorites[0].url), ("Film", favorites[3].url)] {
                let site = try XCTUnwrap(bookmarks.first { $0.text == name })
                XCTAssertEqual(site.userInfo as? URL, url)
                XCTAssertEqual(site.detailText, CarAddressDestination.webPage.title)
                XCTAssertNil(site.playbackConfiguration)
                XCTAssertNotNil(site.handler)
            }
            let sound = try XCTUnwrap(bookmarks.first { $0.text == "Ses" })
            XCTAssertEqual(sound.playbackConfiguration?.preferredPresentation, .audio)
            XCTAssertNotNil(sound.handler)
            let stream = try XCTUnwrap(bookmarks.first { $0.text == "Yayın" })
            XCTAssertEqual(stream.playbackConfiguration?.preferredPresentation, supported ? .video : .audio)
            XCTAssertNotNil(stream.handler)
        }
        for mode in [CarSessionMode.audioOnly, .undecided] {
            let hidden = CarBrowser(mode: { mode }).makeBrowserTemplate(favorites: favorites)
            XCTAssertTrue(rows(in: hidden).isEmpty)
        }
    }

    @available(iOS 27.0, *)
    @MainActor
    func testTypedCarAddressSeparatesWebPagesFromDirectMediaAndRejectsStaleSelections() throws {
        var mode = CarSessionMode.parked
        var supported = true
        var submitted: [URL] = []
        let entry = CarAddressEntry(canUse: { _ in mode == .parked }, supportsVideo: { supported },
                                    open: { submitted.append($0) })
        let template = entry.makeTemplate()
        func suggestions(_ text: String) -> [CPListItem] {
            var rows: [CPListItem] = []
            entry.searchTemplate(template, updatedSearchText: text) { rows = $0 }
            return rows
        }
        func select(_ row: CPListItem) {
            var completions = 0
            entry.searchTemplate(template, selectedResult: row) { completions += 1 }
            XCTAssertEqual(completions, 1)
        }

        let direct = try XCTUnwrap(URL(string: "https://media.example.org/series/42.MP4?lang=tr&ep=3"))
        let movie = try XCTUnwrap(suggestions(" media.example.org/series/42.MP4?lang=tr&ep=3 ").first)
        XCTAssertTrue(movie.isEnabled)
        XCTAssertEqual(movie.text, CarAddressDestination.video.title)
        XCTAssertEqual(movie.playbackConfiguration?.preferredPresentation, .video)
        XCTAssertEqual(movie.userInfo as? URL, direct)
        XCTAssertEqual(movie.detailText, direct.absoluteString)
        XCTAssertTrue(submitted.isEmpty)
        select(movie)
        XCTAssertEqual(submitted, [direct])

        let hls = try XCTUnwrap(URL(string: "https://media.example.org/live.m3u8"))
        let live = try XCTUnwrap(suggestions(hls.absoluteString).first)
        XCTAssertTrue(live.isEnabled)
        XCTAssertEqual(live.playbackConfiguration?.preferredPresentation, .video)
        entry.searchTemplateSearchButtonPressed(template)
        let audio = try XCTUnwrap(URL(string: "https://media.example.org/song.m4a"))
        let song = try XCTUnwrap(suggestions(audio.absoluteString).first)
        XCTAssertTrue(song.isEnabled)
        XCTAssertEqual(song.text, CarAddressDestination.audio.title)
        XCTAssertEqual(song.playbackConfiguration?.preferredPresentation, .audio)
        select(song)
        var expected = [direct, hls, audio]
        XCTAssertEqual(submitted, expected)

        supported = false
        for mediaURL in [direct, hls, audio] {
            let sound = try XCTUnwrap(suggestions(mediaURL.absoluteString).first)
            XCTAssertTrue(sound.isEnabled)
            XCTAssertEqual(sound.text, CarAddressDestination.audio.title)
            XCTAssertEqual(sound.playbackConfiguration?.preferredPresentation, .audio)
            XCTAssertEqual(sound.userInfo as? URL, mediaURL)
        }
        let shortcut = try XCTUnwrap(suggestions(" YouTube ").first)
        XCTAssertEqual(shortcut.text, CarAddressDestination.webPage.title)
        XCTAssertEqual(shortcut.userInfo as? URL, CarBrowser.youTubeHomeURL)
        XCTAssertNil(shortcut.playbackConfiguration)
        entry.searchTemplateSearchButtonPressed(template)
        expected.append(CarBrowser.youTubeHomeURL)
        for page in ["https://www.youtube.com/", "https://www.youtube.com/watch?v=jNQXAC9IVRw",
                     "https://example.org/watch?file=clip.mp4", "http://media.example.org/clip.mp4"] {
            let link = try XCTUnwrap(suggestions(page).first)
            let webURL = try XCTUnwrap(URL(string: page))
            XCTAssertTrue(link.isEnabled, page)
            XCTAssertEqual(link.text, "Okuma görünümünde aç")
            XCTAssertEqual(link.detailText, page)
            XCTAssertEqual(link.userInfo as? URL, webURL)
            XCTAssertNil(link.playbackConfiguration)
            select(link)
            expected.append(webURL)
        }
        XCTAssertEqual(submitted, expected)
        for invalid in ["", "a search term", "file:///private/example.mp4", "javascript:alert(1)",
                        "data:text/html,test", "custom://open", "https://user:secret@example.org/movie.mp4"] {
            XCTAssertTrue(suggestions(invalid).isEmpty, invalid)
        }
        select(movie)
        XCTAssertEqual(submitted, expected, "A previously valid result must expire when the address changes.")

        let fresh = try XCTUnwrap(suggestions(direct.absoluteString).first)
        for nextMode in [CarSessionMode.audioOnly, .undecided] {
            mode = nextMode
            select(fresh)
            entry.searchTemplateSearchButtonPressed(template)
        }
        mode = .parked
        entry.invalidate()
        select(fresh)
        entry.searchTemplateSearchButtonPressed(template)
        XCTAssertEqual(submitted, expected)
    }

    @available(iOS 27.0, *)
    @MainActor
    func testYouTubeCatalogUsesOnlyParkedWebPages() throws {
        let handoff = ParkedBrowserHandoff()
        var mode = CarSessionMode.parked
        let scene = CarBrowser(mode: { mode }, supportsVideo: { true }, handoff: handoff)
        scene.updatePhoneHandoffMode(mode)
        defer { scene.disconnect() }
        let firstUse = rows(in: scene.makeYouTubeTemplate(items: []))
        XCTAssertTrue(firstUse.contains { $0.text == String(localized: "YouTube’da ara") && $0.handler != nil })
        XCTAssertTrue(firstUse.contains { $0.userInfo as? URL == CarBrowser.youTubeHomeURL })
        XCTAssertTrue(firstUse.allSatisfy { $0.playbackConfiguration == nil })

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = MediaLibrary(directory: directory)
        let saved = try library.addLink("Kayıtlı film https://youtu.be/ABCDEFGHIJK")
        let other = try library.addLink("Radyo https://example.org/radio.mp3")
        let catalog = rows(in: scene.makeYouTubeTemplate(items: library.items))
        XCTAssertFalse(catalog.contains { $0.text == other.title })
        let row = try XCTUnwrap(catalog.first { $0.text == saved.title })
        let watch = try XCTUnwrap(URL(string: "https://www.youtube.com/watch?v=ABCDEFGHIJK"))
        XCTAssertEqual(row.userInfo as? URL, watch)
        XCTAssertNil(row.playbackConfiguration)
        let select = try XCTUnwrap(row.handler)
        var completions = 0
        select(row) { completions += 1 }
        XCTAssertEqual(handoff.pending?.url, watch)
        for blocked in [CarSessionMode.audioOnly, .undecided] {
            mode = blocked
            scene.updatePhoneHandoffMode(mode)
            XCTAssertNil(handoff.pending)
            XCTAssertTrue(rows(in: scene.makeYouTubeTemplate(items: library.items)).isEmpty)
            select(row) { completions += 1 }
            XCTAssertNil(handoff.pending)
        }
        mode = .parked
        scene.updatePhoneHandoffMode(mode)
        // A delayed tap must not create a request for another car session.
        handoff.updateCar(UUID(), mode: .parked)
        select(row) { completions += 1 }
        XCTAssertNil(handoff.pending)
        XCTAssertEqual(completions, 4)
    }

    @available(iOS 27.0, *)
    @MainActor
    func testSearchOffersTheTrimmedQueryAndClearsStaleSuggestions() async throws {
        var mode = CarSessionMode.parked
        let delegate = CarBrowser(mode: { mode })
        let template = CPSearchTemplate()
        var responses: [[CPListItem]] = []
        for text in ["  İstanbul + caz  ", "  \n "] {
            delegate.searchTemplate(template, updatedSearchText: text) { responses.append($0) }
        }
        XCTAssertEqual(responses.map(\.count), [1, 0])
        let submit = try XCTUnwrap(responses.first?.first)
        XCTAssertEqual(submit.text, String(localized: "YouTube’da ara"))
        XCTAssertEqual(submit.detailText, "İstanbul + caz")
        XCTAssertEqual(submit.userInfo as? String, "İstanbul + caz")
        for blocked in [CarSessionMode.audioOnly, .undecided] {
            mode = blocked
            delegate.searchTemplate(template, updatedSearchText: "song") { responses.append($0) }
        }
        XCTAssertEqual(responses.map(\.count), [1, 0, 0, 0])
    }
}
