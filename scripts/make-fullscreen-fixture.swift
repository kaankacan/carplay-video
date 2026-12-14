import AVFoundation
import Foundation
import Darwin

// Run on macOS before building the simulator tests.
// swift scripts/make-fullscreen-fixture.swift Resources/silent-h264.mp4 TestResources/ParkedVideoFixture/fullscreen-long.mp4
// Uses only the existing owned clip and system AVFoundation; no media download or encoder install.
// A continuous timeline removes end-of-file/HTML loop behavior from the fullscreen regression.
enum FixtureError: Error { case invalidArguments, invalidSource, cannotCompose, cannotExport, invalidOutput }

do {
    guard #available(macOS 15.0, *) else { throw FixtureError.cannotExport }
    guard CommandLine.arguments.count == 3 else { throw FixtureError.invalidArguments }
    let input = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
    let output = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
    guard input != output, output.lastPathComponent == "fullscreen-long.mp4" else { throw FixtureError.invalidArguments }
    let asset = AVURLAsset(url: input)
    guard let source = try await asset.loadTracks(withMediaType: .video).first else { throw FixtureError.invalidSource }
    let range = try await source.load(.timeRange)
    let sourceSeconds = CMTimeGetSeconds(range.duration)
    guard sourceSeconds.isFinite, sourceSeconds > 0, sourceSeconds <= 120 else { throw FixtureError.invalidSource }
    let composition = AVMutableComposition()
    guard let track = composition.addMutableTrack(withMediaType: .video,
                                                  preferredTrackID: kCMPersistentTrackID_Invalid) else {
        throw FixtureError.cannotCompose
    }
    track.preferredTransform = try await source.load(.preferredTransform)
    let target = CMTime(seconds: 120, preferredTimescale: range.duration.timescale)
    var cursor = CMTime.zero
    var segments = 0
    while CMTimeCompare(cursor, target) < 0 {
        let remaining = CMTimeSubtract(target, cursor)
        let duration = CMTimeCompare(range.duration, remaining) <= 0 ? range.duration : remaining
        try track.insertTimeRange(CMTimeRange(start: range.start, duration: duration), of: source, at: cursor)
        cursor = CMTimeAdd(cursor, duration)
        segments += 1
    }
    guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
        throw FixtureError.cannotExport
    }
    try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: output.path) { try FileManager.default.removeItem(at: output) }
    exporter.shouldOptimizeForNetworkUse = true
    try await exporter.export(to: output, as: .mp4)
    let result = AVURLAsset(url: output)
    let resultDuration = CMTimeGetSeconds(try await result.load(.duration))
    let resultTracks = try await result.loadTracks(withMediaType: .video)
    guard resultDuration.isFinite, abs(resultDuration - 120) < 0.1, resultTracks.count == 1 else {
        throw FixtureError.invalidOutput
    }
    let data = try JSONSerialization.data(withJSONObject: [
        "sourceSeconds": sourceSeconds, "duration": resultDuration,
        "segments": segments, "videoTracks": resultTracks.count, "output": output.path
    ], options: [.sortedKeys])
    print("CARPLAYVIDEO_FULLSCREEN_FIXTURE " + String(decoding: data, as: UTF8.self))
} catch {
    FileHandle.standardError.write(Data("Fullscreen fixture generation failed: \(error)\n".utf8))
    exit(1)
}
