import Foundation

/// The v2 file is a length-prefixed JSON header followed by batches of channels.
/// Never build a second, library-sized JSON tree during a save or restore.
struct IPTVCatalogArchive: Codable, Sendable {
    let playlists: [IPTVPlaylist]
    let favorites: Set<String>

    private struct Header: Codable {
        let lists: [IPTVPlaylist]  // Metadata only
        let counts: [Int]
        let favorites: Set<String>
    }

    static let fileName = "library-v2.dat"
    static let legacyName = "library-v1.json"
    private static let batchSize = 256

    static func exists(in directory: URL) -> Bool {
        [fileName, legacyName].contains { FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path) }
    }

    static func read(from directory: URL) throws -> Self {
        let url = directory.appendingPathComponent(fileName)
        let decoder = JSONDecoder()
        guard FileManager.default.fileExists(atPath: url.path) else {
            let legacy = directory.appendingPathComponent(legacyName)
            return try decoder.decode(Self.self, from: Data(contentsOf: legacy, options: .mappedIfSafe))
        }

        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let end = try input.seekToEnd()
        try input.seek(toOffset: 0)
        func nextRecord() throws -> Data {
            guard let bytes = try input.read(upToCount: 8), bytes.count == 8 else {
                throw MediaLinkError.storageUnavailable
            }
            let size = bytes.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
            let offset = try input.offset()
            guard size > 0, offset <= end, size <= end - offset, let length = Int(exactly: size),
                  let record = try input.read(upToCount: length), record.count == length else {
                throw MediaLinkError.storageUnavailable
            }
            return record
        }

        let header = try decoder.decode(Header.self, from: nextRecord())
        var lists = header.lists
        guard header.counts.count == lists.count else { throw MediaLinkError.storageUnavailable }
        for i in lists.indices {
            let count = header.counts[i]
            guard count >= 0, lists[i].channels.isEmpty else { throw MediaLinkError.storageUnavailable }
            while lists[i].channels.count < count {
                try Task.checkCancellation()
                try autoreleasepool {
                    let channels = try decoder.decode([IPTVChannel].self, from: nextRecord())
                    guard !channels.isEmpty, channels.count <= count - lists[i].channels.count else {
                        throw MediaLinkError.storageUnavailable
                    }
                    lists[i].channels.append(contentsOf: channels)
                }
            }
        }
        guard try input.offset() == end else { throw MediaLinkError.storageUnavailable }
        return Self(playlists: lists, favorites: header.favorites)
    }

    func save(in directory: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        var pending = directory.appendingPathComponent(".import-\(UUID().uuidString)")
        let destination = directory.appendingPathComponent(Self.fileName)
        defer { try? manager.removeItem(at: pending) }
        try Data().write(to: pending, options: .completeFileProtectionUntilFirstUserAuthentication)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try pending.setResourceValues(flags)
        let handle = try FileHandle(forWritingTo: pending)
        let encoder = JSONEncoder()
        func writeRecord<T: Encodable>(_ value: T) throws {
            let bytes = try encoder.encode(value)
            var length = UInt64(bytes.count).littleEndian
            let prefix = withUnsafeBytes(of: &length) { Data($0) }
            try handle.write(contentsOf: prefix)
            try handle.write(contentsOf: bytes)
        }
        do {
            var metadata = playlists
            for index in metadata.indices { metadata[index].channels = [] }
            try writeRecord(Header(lists: metadata, counts: playlists.map { $0.channels.count }, favorites: favorites))
            for list in playlists {
                for start in stride(from: 0, to: list.channels.count, by: Self.batchSize) {
                    try Task.checkCancellation()
                    let end = min(start + Self.batchSize, list.channels.count)
                    try autoreleasepool { try writeRecord(Array(list.channels[start..<end])) }
                }
            }
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw error
        }

        // Publish only the completed file. A failed refresh keeps the previous catalog.
        try Task.checkCancellation()
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: pending, options: .usingNewMetadataOnly)
        } else {
            try manager.moveItem(at: pending, to: destination)
        }
        try? manager.removeItem(at: directory.appendingPathComponent(Self.legacyName))
    }
}
