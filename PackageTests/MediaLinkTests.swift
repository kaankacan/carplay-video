import CarVideoCore
import XCTest

final class MediaLinkTests: XCTestCase {
    func testStreamAndPlaylistUseDifferentURLPolicies() throws {
        let camera = try MediaLink.parse("rtsp://media.example/camera")
        XCTAssertEqual(MediaLink.engine(for: camera), .vlc)
        XCTAssertThrowsError(try MediaLink.playlistURL(camera.absoluteString))
        let playlist = try MediaLink.playlistURL("https://media.example/live.m3u8?lang=en")
        XCTAssertEqual(MediaLink.engine(for: playlist), .native)
        XCTAssertEqual(MediaLink.displayName(for: playlist), "media.example")
        XCTAssertThrowsError(try MediaLink.playlistURL("https://user@media.example/list.m3u"))
        XCTAssertThrowsError(try MediaLink.parse("file:///local.mp4"))
    }

    func testSharedVideoIsCanonicalizedAndRoutedToBrowser() throws {
        let shared = try SharedMediaLink("City walk\nhttps://youtu.be/aB_12-CD34x")
        XCTAssertEqual(shared.title, "City walk")
        XCTAssertEqual(shared.youtubeID, "aB_12-CD34x")
        XCTAssertEqual(shared.url.absoluteString, "https://www.youtube.com/watch?v=aB_12-CD34x")
        XCTAssertThrowsError(try MediaLink.parse(shared.url.absoluteString)) { error in
            XCTAssertEqual(error as? MediaLinkError, .webPage)
        }
        XCTAssertThrowsError(try SharedMediaLink("https://youtube.com.example/watch?v=aB_12-CD34x"))
    }

    func testSharedAudioKeepsQueryAndRecognizesMixedCaseExtensions() throws {
        let url = "https://media.example/speech.M4A?lang=en"
        let input = try SharedMediaLink(url)
        XCTAssertTrue(input.isAudio)
        XCTAssertNil(input.youtubeID)
        XCTAssertEqual(input.url.absoluteString, url)
        XCTAssertThrowsError(try SharedMediaLink("http://media.example/speech.m4a"))
    }
}
