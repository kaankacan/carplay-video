import AVFoundation
import SwiftUI
import UIKit
import WebKit
import XCTest
@testable import CarPlayVideo

final class IPTVStressTests: XCTestCase {
    @MainActor
    private func descendants(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }

    @MainActor
    private func button(_ id: String, _ host: UIViewController) throws -> UIButton {
        try XCTUnwrap(descendants(host.view).compactMap { $0 as? UIButton }
            .first { $0.accessibilityIdentifier == id }, id)
    }

    @MainActor
    private func tap(_ id: String, in controller: UIViewController) throws {
        let control = try button(id, controller)
        XCTAssertTrue(control.isEnabled, id)
        control.sendActions(for: .touchUpInside)
        // The home grid creates its site buttons in layoutSubviews, just before
        // the first frame. Give each destination a layout pass before tapping it.
        controller.view.layoutIfNeeded()
    }

    @MainActor
    private func waitFor(_ description: String, _ ready: () -> Bool) async throws {
        for _ in 0..<500 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail(description)
        throw CancellationError()
    }

    @MainActor
    private func capture(_ view: UIView, name: String, scale: CGFloat = 2) throws {
        guard view.bounds.width > 0, view.bounds.height > 0 else { return }
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        let shot = XCTAttachment(image: image)
        shot.lifetime = .keepAlways
        shot.name = name
        add(shot)
        let folder = try XCTUnwrap(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: folder.appendingPathComponent(name + ".png"))
    }

    // Use a separate, real parked controller after the compact stress run.
    // This leaves its first-layout checks and 480-point snapshots untouched.
    @MainActor
    private func captureWideScreens(in host: UIViewController, store: IPTVStore) async throws {
        let car = CarWindowBrowserController(library: store)
        host.addChild(car)
        host.view.addSubview(car.view)
        car.view.frame = CGRect(x: 0, y: 80, width: 768, height: 440)
        car.didMove(toParent: host)
        defer {
            car.resetForInactivity()
            car.willMove(toParent: nil)
            car.view.removeFromSuperview()
            car.removeFromParent()
        }
        car.view.layoutIfNeeded()
        try tap("carWindow.parked", in: car)
        try capture(car.view, name: "carplayvideo-parked-home", scale: 3)
        try tap("carWindow.address", in: car)
        for letter in "nature" { try tap("carWindow.key." + String(letter), in: car) }
        try capture(car.view, name: "carplayvideo-parked-keyboard", scale: 3)
        try tap("carWindow.keyboard.cancel", in: car)
        try tap("carWindow.iptv", in: car)
        let library = try XCTUnwrap(car.children.compactMap { $0 as? IPTVLibraryViewController }.first)
        let grid = try XCTUnwrap(descendants(library.view).compactMap { $0 as? UICollectionView }.first)
        car.view.layoutIfNeeded()
        try await waitFor("Wide groups did not appear") {
            grid.numberOfSections == 2 && grid.numberOfItems(inSection: 1) == 13
        }
        grid.layoutIfNeeded()
        try capture(car.view, name: "carplayvideo-iptv-groups-wide", scale: 3)
        library.collectionView(grid, didSelectItemAt: IndexPath(item: 0, section: 1))
        try await waitFor("Wide channel grid did not appear") {
            grid.numberOfSections == 1 && grid.numberOfItems(inSection: 0) == 6000
        }
        grid.layoutIfNeeded()
        try capture(car.view, name: "carplayvideo-iptv-channels-wide", scale: 3)
    }

    @MainActor
    func testSixThousandChannelGridAndFastBrowserHandoffs() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let list = dir.appendingPathComponent("Television.m3u")
        let payload = await Task.detached {
            let groups = ["Entertainment", "Cinema", "Music", "News", "Sports", "Kids", "Travel", "Culture", "Science", "Series", "Local", "Nature"]
            let names = ["Atlas", "Nova", "Luna", "Vista", "Orbit", "Alpine", "Mira", "Aurora"]
            var text = "#EXTM3U\n"
            for index in 0..<6000 {
                let group = groups[index / 500]
                let name = names[index % names.count] + " " + String(index + 1)
                text += "#EXTINF:-1 group-title=\"\(group)\",\(name)\nhttps://example.invalid/\(index).m3u8\n"
            }
            return Data(text.utf8)
        }.value
        try payload.write(to: list)
        let store = IPTVStore(directory: dir)
        store.addFile(list)
        try await waitFor("Import did not finish") { !store.isLoading }
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.allChannels.count, 6000)
        for entry in store.allChannels.prefix(5) { store.didPlay(entry.id) }
        store.toggleFavorite(try XCTUnwrap(store.allChannels.first))

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive })
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = .dark
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        let car = CarWindowBrowserController(library: store)
        host.addChild(car)
        host.view.addSubview(car.view)
        car.view.frame = CGRect(x: 0, y: 80, width: 480, height: 300)
        car.didMove(toParent: host)
        defer { car.resetForInactivity(); window.isHidden = true; window.rootViewController = nil }
        car.view.layoutIfNeeded()
        try tap("carWindow.parked", in: car)
        try tap("carWindow.shortcut.youtube", in: car)
        let previousWeb = try XCTUnwrap(descendants(car.view).compactMap { $0 as? WKWebView }.first)
        previousWeb.stopLoading()
        try tap("carWindow.tab.home", in: car)
        try tap("carWindow.iptv", in: car)
        let library = try XCTUnwrap(car.children.compactMap { $0 as? IPTVLibraryViewController }.first)
        let grid = try XCTUnwrap(descendants(library.view).compactMap { $0 as? UICollectionView }.first)
        car.view.layoutIfNeeded()
        try await waitFor("Categories did not appear") {
            grid.numberOfSections == 2 && grid.numberOfItems(inSection: 1) == 13
        }
        grid.layoutIfNeeded()
        // Validate the *first* layout with five history entries. A zero-width
        // collection before layout used to collapse this entire row to one card.
        let expectedRecent = IPTVGrid.columns(for: grid.bounds.width, section: .recent)
        XCTAssertEqual(expectedRecent, 4)
        XCTAssertEqual(grid.numberOfItems(inSection: 0), expectedRecent)
        XCTAssertEqual(grid.indexPathsForVisibleItems.filter { $0.section == 0 }.count, expectedRecent)
        try capture(car.view, name: "carplayvideo-iptv-groups")
        library.collectionView(grid, didSelectItemAt: IndexPath(item: 0, section: 1))
        try await waitFor("All channels did not appear") {
            grid.numberOfSections == 1 && grid.numberOfItems(inSection: 0) == 6000
        }
        for width in [480, 768, 1024, 480] {
            car.view.frame.size.width = CGFloat(width)
            car.view.layoutIfNeeded()
            grid.layoutIfNeeded()
            let visible = try XCTUnwrap(grid.collectionViewLayout.layoutAttributesForElements(in: grid.bounds))
            let cells = visible.filter { $0.representedElementCategory == .cell }
            let rowY = try XCTUnwrap(cells.first?.frame.minY)
            let row = cells.filter { $0.frame.minY == rowY }
            XCTAssertGreaterThanOrEqual(row.count, 3)
            XCTAssertLessThanOrEqual(cells.count, 40)
            for pair in zip(row, row.dropFirst()) {
                XCTAssertLessThanOrEqual(pair.0.frame.maxX + 4, pair.1.frame.minX)
            }
            XCTAssertLessThanOrEqual(try XCTUnwrap(row.last?.frame.maxX), grid.bounds.width + 1)
            let end = try XCTUnwrap(grid.collectionViewLayout.layoutAttributesForItem(at: IndexPath(item: 5999, section: 0)))
            XCTAssertLessThanOrEqual(end.frame.maxY, grid.contentSize.height)
            XCTAssertGreaterThan(end.frame.minY, grid.bounds.height)
        }
        try capture(car.view, name: "carplayvideo-iptv-channels")
        for index in [0, 1, 2, 3000, 5999, 2, 1, 0] {
            grid.scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredVertically, animated: false)
            grid.layoutIfNeeded()
            XCTAssertLessThanOrEqual(grid.visibleCells.count, 40)
            library.collectionView(grid, didSelectItemAt: IndexPath(item: index, section: 0))
            XCTAssertEqual(car.children.compactMap { $0 as? StreamPlayerViewController }.count, 1)
            XCTAssertFalse(grid.isUserInteractionEnabled)
            car.view.layoutIfNeeded()
            let stream = try XCTUnwrap(car.children.compactMap { $0 as? StreamPlayerViewController }.first)
            XCTAssertEqual(stream.view.frame, car.view.safeAreaLayoutGuide.layoutFrame)
            let layer = try XCTUnwrap(stream.view.subviews.compactMap { $0.layer as? AVPlayerLayer }.first)
            XCTAssertEqual(layer.frame, stream.view.bounds)
            XCTAssertEqual(layer.videoGravity, .resize)
            let close = try button("stream.close", car)
            let safe = stream.view.safeAreaLayoutGuide.layoutFrame
            XCTAssertEqual(close.frame.size, CGSize(width: 44, height: 44))
            XCTAssertEqual(close.frame.minY, safe.minY, accuracy: 0.5)
            XCTAssertEqual(close.frame.maxX, safe.maxX, accuracy: 0.5)
            // The hit area extends beyond the small icon, even while the channel is loading.
            let corner = CGPoint(x: close.frame.maxX - 3, y: close.frame.minY + 3)
            XCTAssertTrue(stream.view.hitTest(corner, with: nil) === close)
            close.sendActions(for: .touchUpInside)
            close.sendActions(for: .touchUpInside)
            XCTAssertFalse(car.children.contains { $0 is StreamPlayerViewController })
            XCTAssertTrue(grid.isUserInteractionEnabled)
            XCTAssertTrue(library.parent === car)
            XCTAssertEqual(grid.numberOfItems(inSection: 0), 6000)
        }
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertFalse(car.children.contains { $0 is StreamPlayerViewController })
        try tap("carWindow.tab.browser", in: car)
        let resumed = try XCTUnwrap(descendants(car.view).compactMap { $0 as? WKWebView }.first)
        XCTAssertFalse(previousWeb === resumed)
        resumed.stopLoading()
        car.resetForInactivity()
        car.willMove(toParent: nil)
        car.view.removeFromSuperview()
        car.removeFromParent()
        try await captureWideScreens(in: host, store: store)
        let phone = UIHostingController(rootView: NavigationStack { IPTVPhoneView(store: store) }
            .preferredColorScheme(.dark))
        window.rootViewController = phone
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(650))
        try capture(phone.view, name: "carplayvideo-iptv-phone")
    }

    func testCancelledArtworkDoesNotBlockNextChannel() async {
        let slots = IPTVArtworkSlots(limit: 1)
        let first = await slots.take()
        XCTAssertTrue(first)
        let waiting = Task { await slots.take() }
        waiting.cancel()
        let cancelled = await waiting.value
        XCTAssertFalse(cancelled)
        await slots.release()
        let next = await slots.take()
        XCTAssertTrue(next)
        await slots.release()
    }
}
