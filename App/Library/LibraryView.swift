import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var library: MediaLibrary
    @Binding var incomingURL: URL?
    @State private var playing: MediaItem?
    @State private var addsLink = false
    @State private var importsFile = false
    @State private var importing = false
    @State private var editing: MediaItem?
    @State private var newTitle = ""
    @State private var pendingRemoval: MediaItem?
    @State private var showsInfo = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 25) {
                    header
                    if let resume = library.items.first(where: { $0.position >= 1 }) {
                        Button { play(resume) } label: {
                            HStack(spacing: 15) {
                                Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(CarPlayVideoTheme.accent)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("Kaldığın yerden devam et").font(.caption.weight(.semibold)).foregroundStyle(CarPlayVideoTheme.secondary)
                                    Text(resume.title).font(.headline).lineLimit(2).foregroundStyle(CarPlayVideoTheme.foreground)
                                }
                                Spacer()
                            }
                            .padding(18)
                            .phonePanel()
                        }
                        .buttonStyle(.plain)
                    }
                    sourceButtons
                    queue
                }
                .padding(.horizontal, 21)
                .padding(.vertical, 16)
                .frame(maxWidth: 700)
                .frame(maxWidth: .infinity)
            }
            .background(CarPlayVideoTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .onReceive(NotificationCenter.default.publisher(for: CarVideoPlayer.willTakePlayback)) { _ in
            playing = nil
        }
        .onChange(of: incomingURL, initial: true) { _, value in
            guard let url = value else { return }
            incomingURL = nil
            if url.isFileURL {
                importVideo(url)
            } else {
                do { play(try library.addLink(url.absoluteString)) }
                catch { library.errorMessage = error.localizedDescription }
            }
        }
        .fileImporter(isPresented: $importsFile, allowedContentTypes: [.mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "m4v") ?? .mpeg4Movie]) { result in
            do { importVideo(try result.get()) }
            catch { showUnlessCancelled(error) }
        }
        .sheet(isPresented: $addsLink) {
            AddLinkView(library: library)
        }
        .sheet(isPresented: $showsInfo) {
            NavigationStack {
                PhoneSettingsView()
                    .navigationTitle("CarPlayVideo hakkında")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { showsInfo = false } } }
            }
        }
        .fullScreenCover(item: $playing) { item in
            NavigationStack {
                PlaybackView(item: item, library: library)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { playing = nil } label: {
                                Label("Kitaplık", systemImage: "chevron.down")
                            }
                        }
                    }
            }
            .tint(CarPlayVideoTheme.accent)
        }
        .alert("Başlığı değiştir", isPresented: isRenaming, presenting: editing) { item in
            TextField("Başlık", text: $newTitle)
            Button("Kaydet") {
                do { try library.rename(item, to: newTitle) }
                catch { library.errorMessage = error.localizedDescription }
                editing = nil
            }
            Button("Vazgeç", role: .cancel) { editing = nil }
        } message: { _ in Text("En fazla 120 karakter kullanabilirsin.") }
        .confirmationDialog("Bu kayıt listeden kaldırılsın mı?", isPresented: isRemoving, titleVisibility: .visible, presenting: pendingRemoval) { item in
            Button("Listeden kaldır", role: .destructive) {
                library.remove(item)
                pendingRemoval = nil
            }
            Button("Vazgeç", role: .cancel) { pendingRemoval = nil }
        } message: { item in
            Text(item.kind == .file ? NSLocalizedString("İçe aktarılan kopya da silinir. Dosyalar’daki asıl video korunur.", comment: "") : item.title)
        }
        .alert("CarPlayVideo", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
            Button("Tamam", role: .cancel) { library.errorMessage = nil }
        } message: { Text(library.errorMessage ?? "") }
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })
    }

    private var isRemoving: Binding<Bool> {
        Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Kitaplığım")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .foregroundStyle(CarPlayVideoTheme.foreground)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Menu {
                Button("Görüntü ve ses testi", systemImage: "airplayvideo") {
                    do { play(try library.demoItem()) }
                    catch { library.errorMessage = error.localizedDescription }
                }
                Button("Yardım ve gizlilik", systemImage: "info.circle") { showsInfo = true }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title2).foregroundStyle(CarPlayVideoTheme.secondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("CarPlayVideo menüsü")
        }
    }

    private var sourceButtons: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { linkButton; fileButton }
            VStack(spacing: 10) { linkButton; fileButton }
        }
    }

    private var linkButton: some View {
        Button { addsLink = true } label: {
            Label("Bağlantı ekle", systemImage: "link")
                .modifier(SourceButtonStyle(primary: true))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("library.addLink")
    }

    private var fileButton: some View {
        Button { importsFile = true } label: {
            Label(importing ? NSLocalizedString("Aktarılıyor…", comment: "") : NSLocalizedString("Dosya seç", comment: ""), systemImage: "folder")
                .modifier(SourceButtonStyle(primary: false))
        }
        .disabled(importing)
        .buttonStyle(.plain)
    }

    private var queue: some View {
        VStack(alignment: .leading, spacing: 12) {
            if library.items.isEmpty {
                ContentUnavailableView {
                    Label("Kitaplığın boş", systemImage: "folder")
                } description: {
                    Text("Bir bağlantı ekle veya Dosyalar’dan bir video seç. Paylaş menüsüyle de CarPlayVideo’ya kaydedebilirsin.")
                }
            } else {
                Text(String(localized: "Öğe sayısı") + " · " + library.items.count.formatted())
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(CarPlayVideoTheme.secondary)
                LazyVStack(spacing: 0) {
                    ForEach(library.items) { item in
                        HStack(spacing: 6) {
                            Button { play(item) } label: {
                                LibraryRow(item: item)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("library.item")
                            Menu {
                                Button("Adını değiştir", systemImage: "pencil") {
                                    newTitle = item.title
                                    editing = item
                                }
                                Button("Listeden kaldır", systemImage: "trash", role: .destructive) { pendingRemoval = item }
                            } label: {
                                Image(systemName: "ellipsis").frame(width: 44, height: 44)
                            }
                            .accessibilityLabel(item.title + ", " + String(localized: "Seçenekler"))
                        }
                        Divider().overlay(.white.opacity(0.08))
                    }
                }
            }
        }
        .foregroundStyle(CarPlayVideoTheme.foreground)
    }

    private func play(_ item: MediaItem) {
        library.markPlayed(item)
        playing = item
    }

    private func importVideo(_ url: URL) {
        guard !importing else { return }
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do { play(try await library.importFileInBackground(url)) }
            catch { showUnlessCancelled(error) }
        }
    }

    private func showUnlessCancelled(_ error: Error) {
        let nsError = error as NSError
        if nsError.domain != NSCocoaErrorDomain || nsError.code != NSUserCancelledError {
            library.errorMessage = error.localizedDescription
        }
    }
}

private struct SourceButtonStyle: ViewModifier {
    let primary: Bool
    func body(content: Content) -> some View {
        content.font(.headline)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 49)
            .foregroundStyle(primary ? CarPlayVideoTheme.background : CarPlayVideoTheme.foreground)
            .background(primary ? CarPlayVideoTheme.accent : CarPlayVideoTheme.surface, in: RoundedRectangle(cornerRadius: 13))
    }
}

private struct LibraryRow: View {
    let item: MediaItem

    private var source: (name: String, icon: String) {
        switch item.kind {
        case .youtube: return ("YouTube", "play.rectangle.fill")
        case .stream: return item.isAudio ? (NSLocalizedString("Ses bağlantısı", comment: ""), "waveform") : (NSLocalizedString("Yayın bağlantısı", comment: ""), "network")
        case .file: return (NSLocalizedString("Dosya", comment: ""), "film")
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: source.icon)
                .font(.title3)
                .foregroundStyle(CarPlayVideoTheme.accent)
                .frame(width: 46, height: 46)
                .background(CarPlayVideoTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.headline).lineLimit(2)
                HStack(spacing: 6) {
                    Text(source.name)
                    if item.position >= 1, item.position < Double(Int32.max) {
                        let seconds = Int(item.position)
                        Text("· \(seconds / 60):\(String(format: "%02d", seconds % 60))")
                            .monospacedDigit()
                    }
                }
                .font(.caption).foregroundStyle(CarPlayVideoTheme.secondary)
            }
            Spacer(minLength: 1)
        }
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}
