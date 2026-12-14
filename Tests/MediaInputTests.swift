import Foundation

// swiftc Shared/Import/Input.swift Tests/MediaInputTests.swift -o <test-executable>
// On macOS also pass App/Library/MediaLibrary.swift and -D TEST_MEDIA_LIBRARY to test persistence.
@main
struct MediaInputTests {
    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !condition() { throw Failure(message) }
    }

    @MainActor
    static func main() async throws {
        let id = "aB_12-CD34x"
        for link in [
            "https://www.youtube.com/watch?v=\(id)&t=40s",
            "https://m.youtube.com/watch?list=abc&v=\(id)",
            "https://youtu.be/\(id)?si=social",
            "https://youtube.com/shorts/\(id)",
            "https://youtube.com/live/\(id)",
            "https://www.youtube-nocookie.com/embed/\(id)",
            "youtu.be/\(id)",
            "Bu videoya bak 👇\n(https://www.youtube.com/watch?v=\(id))."
        ] {
            try expect(MediaInput.parse(link) == .youtube(id), "YouTube bağlantısı çözülemedi: " + link)
        }
        let hls = "https://media.example/test.M3U8?token=a%2Fb%2Bc"
        try expect(MediaInput.parse("Bir liste: " + hls).url.absoluteString == hls, "İmzalı HLS URL’si değişti")
        let mp4 = "https://media.example/fragman.mp4"
        try expect(MediaInput.parse("Fragman (" + mp4 + ").").url.absoluteString == mp4, "Metin içi MP4 bağlantısı")
        for suffix in ["MP3", "m4a", "aac"] {
            let link = "https://audio.example/episode.\(suffix)?key=a%2Fb"
            let input = try MediaInput.parse(link)
            try expect(input.url.absoluteString == link && MediaInput.isAudioURL(input.url), "Ses bağlantısı korunmadı")
        }
        try expect(!MediaInput.isAudioURL(URL(string: hls)!), "HLS listesi ses kaydı sayıldı")
        try expect(MediaInput.suggestedTitle(from: "Kapadokya gün batımı - YouTube\nhttps://youtu.be/" + id) == "Kapadokya gün batımı",
                   "Paylaşımın başlığı korunmadı")
        try expect(MediaInput.suggestedTitle(from: "https://youtu.be/" + id) == nil, "URL başlık olarak atandı")
        for value in [
            "ftp://media.example/test.mp4", "http://media.example/test.m3u8",
            "http://audio.example/insecure.mp3", "https://audio.example/player.html?episode=episode.m4a",
            "https://youtube.com.evil.example/watch?v=\(id)", "https://youtube.com@evil.example/watch?v=\(id)",
            "https://youtube.com/playlist?list=abc", "https://youtube.com/watch?v=abc",
            "https://youtu.be/\(id)/fragment", "https://youtube.com/channel/\(id)",
            "https://example.org/watch?v=\(id)", "https://youtube.com/embed/1234567890%2F"
        ] {
            try expect((try? MediaInput.parse(value)) == nil, "Geçersiz URL kabul edildi: " + value)
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let records = try await withThrowingTaskGroup(of: ShareInboxRecord.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let entry = ShareInboxEntry.make(.youtube(id), title: "Alınan başlık")
                    return ShareInboxRecord(account: entry.id.uuidString, group: "test", data: try JSONEncoder().encode(entry))
                }
            }
            var results: [ShareInboxRecord] = []
            for try await record in group { results.append(record) }
            return results
        }
        let malformed = ShareInboxRecord(account: UUID().uuidString, group: "test", data: Data())
        let entries = ShareInbox.ordered(records + [malformed]).map { $0.1 }
        try expect(entries.count == 16 && Set(entries.map(\.id)).count == 16, "Eşzamanlı paylaşımlar kayboldu")
        try expect(entries.allSatisfy { $0.link == MediaInput.youtube(id).url }, "Paylaşılan bağlantı değişti")
        try expect(entries.map(\.created) == entries.map(\.created).sorted(), "Paylaşımlar tarih sırasına girmedi")

        #if TEST_MEDIA_LIBRARY
        let retryStore = directory.appendingPathComponent("retry-store")
        var retryLibrary = MediaLibrary(directory: retryStore)
        do {
            try retryLibrary.consume(records + [malformed]) { _ in throw Failure("beklenen silme hatası") }
            throw Failure("Beklenen hata oluşmadı")
        } catch let error as Failure where error.description == "beklenen silme hatası" {}
        retryLibrary = MediaLibrary(directory: retryStore)
        try expect(retryLibrary.items.count == 1, "Paylaşılan kayıt silme öncesi diske yazılmadı")
        retryLibrary.remove(retryLibrary.items[0])
        var acknowledged: Set<String> = []
        try retryLibrary.consume(records + [malformed]) { record in acknowledged.insert(record.account) }
        try expect(retryLibrary.items.isEmpty && acknowledged.count == 16, "Silinmiş paylaşım tekrar arşive alındı")
        let store = directory.appendingPathComponent("library")
        let library = MediaLibrary(directory: store)
        let first = try library.addLink("Paylaşılan başlık\nhttps://youtu.be/" + id)
        try expect(first.title == "Paylaşılan başlık", "Gelen başlık arşivde kayboldu")
        library.updateProgress(41.5, for: first)
        try library.rename(first, to: "Kamp videosu")
        let second = try library.addLink("https://media.example/second.mp4")
        let same = try library.addLink("Paylaşılan başka bir başlık\nhttps://www.youtube.com/watch?v=" + id)
        try expect(first.id == same.id && library.items.count == 2, "Aynı video çoğaltıldı")
        try expect(library.items[0].position == 41.5 && same.title == "Kamp videosu", "İlerleme veya başlık kayboldu")
        library.updateProgress(.nan, for: first)
        let reopened = MediaLibrary(directory: store)
        try expect(reopened.items == library.items, "Kayıtlar uygulama yeniden açılınca değişti")
        reopened.markPlayed(second)
        try expect(reopened.items.first?.id == second.id, "Son izlenenler sırası güncellenmedi")

        let episode = try reopened.addLink("Sesli bölüm\nhttps://audio.example/show.m4a")
        let saved = MediaLibrary(directory: store)
        try expect(saved.items.filter(\.isAudio) == [episode], "Ses bağlantısı kitaplığa kaydedilmedi")
        try expect(saved.url(for: episode)?.absoluteString == episode.source, "Sesli bölümün oynatma adresi değişti")

        let source = directory.appendingPathComponent("video.mp4")
        let content = Data([0, 1, 2])
        try content.write(to: source)
        let localItem = try await reopened.importFileInBackground(source)
        guard let managedCopy = reopened.url(for: localItem) else { throw Failure("Dosya kopyalanmadı") }
        try FileManager.default.removeItem(at: source)
        try expect(Data(contentsOf: managedCopy) == content, "İçe aktarılan video kaynaktan bağımsız değil")
        reopened.remove(localItem)
        try expect(!FileManager.default.fileExists(atPath: managedCopy.path), "Silinen videonun kopyası kaldı")
        try expect(MediaLibrary(directory: store).items == reopened.items, "Silme işlemi kaydedilmedi")
        let corrupted = Data("okunamayan arşiv".utf8)
        let index = store.appendingPathComponent("library.json")
        try corrupted.write(to: index)
        let damaged = MediaLibrary(directory: store)
        try expect(damaged.errorMessage != nil, "Arşiv hatası gösterilmedi")
        var wronglyAcknowledged = false
        try? damaged.consume(records) { _ in wronglyAcknowledged = true }
        try expect(!wronglyAcknowledged, "Arşive yazılmayan paylaşım kuyruktan silindi")
        try expect((try? damaged.addLink("https://youtu.be/" + id)) == nil, "Bozuk arşiv üzerine yazıldı")
        try expect(Data(contentsOf: index) == corrupted, "Bozuk arşiv korunmadı")
        #endif
        print("CarPlayVideo medya testleri başarılı.")
    }
}
