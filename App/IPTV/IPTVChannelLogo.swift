import ImageIO
import SwiftUI
import UIKit

// A provider can use thousands of different hosts. Limit all thumbnail work
// together, across the iPhone and car, and cancel obsolete waiting cells.
actor IPTVArtworkSlots {
    private var free: Int
    private var queue: [(UUID, CheckedContinuation<Bool, Never>)] = []
    init(limit: Int = 3) { free = max(1, limit) }

    func take() async -> Bool {
        guard !Task.isCancelled else { return false }
        if free > 0 { free -= 1; return true }
        let ticket = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.append((ticket, continuation))
            }
        } onCancel: {
            Task { await self.cancel(ticket) }
        }
    }

    private func cancel(_ ticket: UUID) {
        guard let index = queue.firstIndex(where: { $0.0 == ticket }) else { return }
        queue.remove(at: index).1.resume(returning: false)
    }

    func release() {
        if queue.isEmpty { free += 1 }
        else { queue.removeFirst().1.resume(returning: true) }
    }
}

// Only request the playlist's HTTPS artwork. Do not follow redirects, send cookies
// or let a server make us decode a full-resolution poster for a small tile.
private final class IPTVArtworkLoader: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = IPTVArtworkLoader()
    private let cache = NSCache<NSURL, UIImage>()
    private let slots = IPTVArtworkSlots()
    func clear() { cache.removeAllObjects() }
    private let sessionConfig: URLSessionConfiguration = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 3
        config.timeoutIntervalForResource = 8
        return config
    }()
    private var session: URLSession!

    private override init() {
        super.init()
        cache.countLimit = 96
        cache.totalCostLimit = 4 * 1024 * 1024
        session = URLSession(configuration: sessionConfig, delegate: self, delegateQueue: nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func thumbnail(_ url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        guard await slots.take() else { return nil }
        let result = await fetch(url)
        await slots.release()
        return result
    }

    private func fetch(_ url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        do {
            try Task.checkCancellation()
            let (bytes, response) = try await session.bytes(from: url)
            defer { bytes.task.cancel() }
            let limit = 768 * 1024
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.expectedContentLength <= Int64(limit), http.mimeType?.hasPrefix("image/") == true else {
                bytes.task.cancel()
                return nil
            }
            var data = Data()
            for try await byte in bytes {
                if data.count >= limit || (data.count % 4096 == 0 && Task.isCancelled) { bytes.task.cancel(); return nil }
                data.append(byte)
            }
            try Task.checkCancellation()
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(w),
                  let h = props[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(h) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 176,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let image = UIImage(cgImage: cg)
            cache.setObject(image, forKey: url as NSURL, cost: cg.bytesPerRow * cg.height)
            return image
        } catch { return nil }
    }
}

@MainActor
final class IPTVArtworkView: UIView {
    static func releaseCachedImages() { IPTVArtworkLoader.shared.clear() }
    private let logo = UIImageView()
    private let letters = UILabel()
    private var request: Task<Void, Never>?
    private var representedID: String?
    private var representedLogo: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        logo.contentMode = .scaleAspectFit
        letters.textColor = .white
        letters.font = .systemFont(ofSize: 18, weight: .heavy)
        letters.adjustsFontSizeToFitWidth = true
        letters.textAlignment = .center
        for item in [logo, letters] {
            item.translatesAutoresizingMaskIntoConstraints = false
            addSubview(item)
            NSLayoutConstraint.activate([
                item.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
                item.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
                item.topAnchor.constraint(equalTo: topAnchor, constant: 4),
                item.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
            ])
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        request?.cancel()
        request = nil
        representedID = nil
        representedLogo = nil
        logo.image = nil
        letters.isHidden = false
    }

    func show(_ channel: IPTVChannel) {
        if representedID == channel.id, representedLogo == channel.logoURL { return }
        reset()
        representedID = channel.id
        representedLogo = channel.logoURL
        let hue = CGFloat(Int(channel.id.prefix(2), radix: 16) ?? 120) / 255
        backgroundColor = UIColor(hue: hue, saturation: 0.54, brightness: 0.34, alpha: 1)
        letters.text = String(channel.name.prefix(3)).uppercased()
        letters.isHidden = false
        guard let url = IPTVChannel.validatedLogo(channel.logoURL) else { return }
        request = Task { [weak self] in
            // Skip short-lived cells during a fast scroll.
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let image = await IPTVArtworkLoader.shared.thumbnail(url),
                  !Task.isCancelled, let self, representedLogo == url else { return }
            logo.image = image
            letters.isHidden = true
            backgroundColor = UIColor(white: 0.88, alpha: 1)
        }
    }

    deinit { request?.cancel() }
}

struct IPTVChannelLogo: UIViewRepresentable {
    let channel: IPTVChannel
    func makeUIView(context: Context) -> IPTVArtworkView { IPTVArtworkView(frame: .zero) }
    func updateUIView(_ view: IPTVArtworkView, context: Context) { view.show(channel) }
    static func dismantleUIView(_ view: IPTVArtworkView, coordinator: ()) { view.reset() }
}
