import SwiftUI

struct PhoneBrowserDirectory: View {
    @ObservedObject var favorites: BrowserFavorites
    let openBrowser: () -> Void
    let openSite: (URL) -> Void
    @State private var query = ""
    @State private var invalidAddress = false
    @FocusState private var isEditing: Bool

    private func submit() {
        guard let url = BrowserAddress.resolve(query) else {
            invalidAddress = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return
        }
        isEditing = false
        query = ""
        openSite(url)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(CarPlayVideoTheme.accent)
                        .accessibilityHidden(true)
                    TextField("Google’da ara veya adres gir", text: $query)
                        .keyboardType(.webSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($isEditing)
                        .onSubmit(submit)
                        .onChange(of: query) { _, _ in invalidAddress = false }
                        .accessibilityIdentifier("phone.browser.query")
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 32, height: 44)
                        }
                        .accessibilityLabel("Temizle")
                    }
                }
                .font(.subheadline)
                .padding(.leading, 14)
                .padding(.trailing, 6)
                .frame(minHeight: 48)
                .phonePanel(radius: 17)
                if query.isEmpty {
                    Button(action: openBrowser) {
                        Image(systemName: "square.on.square").frame(width: 48, height: 48)
                            .phonePanel(radius: 17)
                    }
                    .accessibilityLabel("Tarayıcıyı aç")
                    .accessibilityIdentifier("phone.browser.open")
                } else {
                    Button(action: submit) {
                        Image(systemName: "arrow.right").font(.headline)
                            .frame(width: 48, height: 48)
                            .foregroundStyle(CarPlayVideoTheme.background)
                            .background(CarPlayVideoTheme.accent, in: RoundedRectangle(cornerRadius: 17))
                    }
                    .accessibilityLabel("Git")
                    .accessibilityIdentifier("phone.browser.go")
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            if invalidAddress {
                Text("Geçerli bir web adresi veya arama sözü gir.")
                    .font(.footnote).foregroundStyle(.orange)
                    .accessibilityIdentifier("phone.browser.invalid")
            }

            BrowserStartPage(favorites: favorites, open: openSite)
        }
        .padding(.top, 12)
        .background(CarPlayVideoTheme.background.ignoresSafeArea())
        .navigationTitle("Tarayıcı")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { isEditing = false }
    }
}
