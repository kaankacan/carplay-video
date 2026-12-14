import AVFoundation

/// Audio routing borrowed by an inline CarPlay channel. Deactivation alone
/// leaves the category, mode and routing policy set on the shared session.
struct ChannelAudioConfiguration: Equatable {
    private let category: AVAudioSession.Category
    private let mode: AVAudioSession.Mode
    private let policy: AVAudioSession.RouteSharingPolicy
    private let options: AVAudioSession.CategoryOptions

    init(_ session: AVAudioSession) {
        category = session.category
        mode = session.mode
        policy = session.routeSharingPolicy
        options = session.categoryOptions
    }

    func restore(on session: AVAudioSession) throws {
        guard ChannelAudioConfiguration(session) != self else { return }
        // Long-form policies don't accept explicit category options. Ambient
        // mixing is implicit and shouldn't be requested as an extra option.
        let explicit: AVAudioSession.CategoryOptions =
            policy == .default && category != .ambient && category != .soloAmbient ? options : []
        try session.setCategory(category, mode: mode, policy: policy, options: explicit)
    }

    @MainActor
    func endChannel() {
        let session = AVAudioSession.sharedInstance()
        PlaybackDiagnostics.traceChannelExit()
        var failed = false
        do {
            // This is an in-app handoff. Don't ask interrupted apps to take
            // the output back in the middle of switching to another video.
            try session.setActive(false, options: [])
        } catch {
            // isBusy can be reported even when the session became inactive.
            // Never enqueue a second deactivation against the next owner.
            failed = true
            NSLog("CarPlayVideo channel release failed (%ld)", (error as NSError).code)
        }
        do { try restore(on: session) }
        catch {
            failed = true
            NSLog("CarPlayVideo channel restore failed (%ld)", (error as NSError).code)
        }
        let restored = !failed && ChannelAudioConfiguration(session) == self
        PlaybackDiagnostics.record(restored ? .channelRestored : .channelRestoreError)
    }
}
