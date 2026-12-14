import SwiftUI

struct StreamPlayback: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let audioOnly: Bool
    var channelID: String? = nil
}

struct StreamPlayerScreen: UIViewControllerRepresentable {
    let playback: StreamPlayback
    let onClose: () -> Void
    func makeUIViewController(context: Context) -> StreamPlayerViewController {
        StreamPlayerViewController(url: playback.url, title: playback.title, audioOnly: playback.audioOnly, channelID: playback.channelID, onClose: onClose)
    }
    func updateUIViewController(_ uiViewController: StreamPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ uiViewController: StreamPlayerViewController, coordinator: ()) { uiViewController.stop() }
}
