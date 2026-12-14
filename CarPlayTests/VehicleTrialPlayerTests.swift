import AVFoundation
import AudioToolbox
import CoreMedia
import UIKit
import WebKit
import XCTest
@testable import CarPlayVideo

final class VehicleTrialPlayerTests: XCTestCase {
    @MainActor
    func testLocalWebPageOffersSilentAndAudibleClipsAndWaitsForATrustedTap() async throws {
        let silent = try XCTUnwrap(VehicleTrialMedia.url(for: .webLocal))
        let audible = try XCTUnwrap(VehicleTrialMedia.url(for: .nativeLocal))
        let page = try XCTUnwrap(VehicleTrialMedia.webPage)
        XCTAssertNotEqual(silent, audible)
        for clip in [silent, audible] {
            let asset = AVURLAsset(url: clip)
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            let videoTrack = try XCTUnwrap(videoTracks.first)
            let videoFormats = try await videoTrack.load(.formatDescriptions)
            let duration = try await asset.load(.duration)
            let size = try await videoTrack.load(.naturalSize)
            XCTAssertEqual(duration.seconds, 8, accuracy: 0.1)
            XCTAssertEqual(size, CGSize(width: 1280, height: 720))
            XCTAssertTrue(videoFormats.contains { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_H264 })
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            if clip == silent {
                XCTAssertTrue(audioTracks.isEmpty)
            } else {
                let audioTrack = try XCTUnwrap(audioTracks.first)
                let audioFormats = try await audioTrack.load(.formatDescriptions)
                XCTAssertTrue(audioFormats.contains { CMFormatDescriptionGetMediaSubType($0) == kAudioFormatMPEG4AAC })
            }
        }

        let web = VehicleTrialMedia.makeWebPlayer()
        XCTAssertTrue(web.configuration.allowsAirPlayForMediaPlayback)
        XCTAssertEqual(web.configuration.mediaTypesRequiringUserActionForPlayback, .all)
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow })
        web.frame = window.bounds
        window.addSubview(web)
        defer { web.removeFromSuperview() }
        web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(15))
        var loaded = false
        while clock.now < deadline {
            let ready = try? await web.evaluateJavaScript("""
            document.readyState !== 'loading' && !!document.title &&
            !!document.querySelector('video#clip') && ['silent','audio'].every(id => document.getElementById(id))
            """)
            if ready as? Bool == true {
                loaded = true
                break
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        guard loaded else { return XCTFail("The bundled player document, video and Play control did not load.") }
        XCTAssertEqual(web.url?.standardizedFileURL, page.standardizedFileURL)
        let raw = try await web.evaluateJavaScript("""
        (() => {
          const clip = document.querySelector('video#clip');
          const silent = document.getElementById('silent');
          const audio = document.getElementById('audio');
          silent.click();
          audio.click();
          const resolve = path => new URL(path, document.baseURI).href;
          return {src: resolve(clip.getAttribute('src')), silent: resolve(silent.dataset.src),
                  audio: resolve(audio.dataset.src), preload: clip.preload, paused: clip.paused,
                  muted: clip.muted, inline: clip.playsInline, error: clip.error?.code ?? 0};
        })()
        """)
        let info = try XCTUnwrap(raw as? [String: Any])
        for (key, expected) in [("src", silent), ("silent", silent), ("audio", audible)] {
            let source = try XCTUnwrap(info[key] as? String)
            XCTAssertEqual(URL(string: source)?.standardizedFileURL, expected.standardizedFileURL)
        }
        XCTAssertEqual(info["preload"] as? String, "auto")
        XCTAssertEqual(info["paused"] as? Bool, true)
        XCTAssertEqual(info["muted"] as? Bool, true)
        XCTAssertEqual(info["inline"] as? Bool, true)
        XCTAssertEqual(info["error"] as? Int, 0)
    }

    func testInternetTrialsDeclareDistinctHTTPSMediaFormats() throws {
        let mp4 = try XCTUnwrap(VehicleTrialMedia.url(for: .remoteMP4))
        let hls = try XCTUnwrap(VehicleTrialMedia.url(for: .remoteHLS))
        XCTAssertEqual(mp4.scheme, "https")
        XCTAssertEqual(mp4.pathExtension, "mp4")
        XCTAssertEqual(hls.scheme, "https")
        XCTAssertEqual(hls.pathExtension, "m3u8")
        XCTAssertNil(VehicleTrialMedia.url(for: .youTube))
    }
}
