import AVFoundation
import XCTest
@testable import CarPlayVideo

final class CarPlayerModeTests: XCTestCase {
    @MainActor
    func testSwitchingToAudioKeepsPlayingTheSameClipWithoutVideo() async throws {
        let clip = try XCTUnwrap(Bundle.main.url(forResource: "playback-demo", withExtension: "mp4"))
        let playback = CarVideoPlayer()
        defer { playback.stop() }
        guard playback.play(url: clip, title: "Sürüş modu testi", onError: { XCTFail($0) }) else {
            return XCTFail("Bundled video could not start.")
        }
        let player = try XCTUnwrap(playback.player)
        let item = try XCTUnwrap(player.currentItem)
        let clock = ContinuousClock()
        let startDeadline = clock.now.advanced(by: .seconds(8))
        while (player.currentTime().seconds < 0.3 || item.tracks.isEmpty) && clock.now < startDeadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let before = player.currentTime().seconds
        XCTAssertGreaterThanOrEqual(before, 0.3)
        XCTAssertTrue(item.tracks.contains { $0.assetTrack?.mediaType == .video && $0.isEnabled })
        XCTAssertTrue(item.tracks.contains { $0.assetTrack?.mediaType == .audio && $0.isEnabled })

        playback.switchToAudioOnly()
        XCTAssertTrue(playback.player === player)
        XCTAssertTrue(player.currentItem === item)
        XCTAssertFalse(player.allowsExternalPlayback)
        XCTAssertGreaterThanOrEqual(player.currentTime().seconds, before - 0.05)

        let audioDeadline = clock.now.advanced(by: .seconds(4))
        while clock.now < audioDeadline {
            let videos = item.tracks.filter { $0.assetTrack?.mediaType == .video }
            let audioEnabled = item.tracks.contains { $0.assetTrack?.mediaType == .audio && $0.isEnabled }
            if !videos.isEmpty, videos.allSatisfy({ !$0.isEnabled }), audioEnabled,
               player.currentTime().seconds > before + 0.3 {
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("Expected audio to advance on the original item with every video track disabled.")
    }
}
