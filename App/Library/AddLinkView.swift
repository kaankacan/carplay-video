import SwiftUI

struct AddLinkView: View {
    @ObservedObject var library: MediaLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var validation: String?
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://…", text: $input)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .submitLabel(.done)
                        .onSubmit(save)
                        .focused($focused)
                        .accessibilityLabel("Ses veya video bağlantısı")
                        .accessibilityIdentifier("link.url")
                } footer: {
                    Text(validation ?? NSLocalizedString("Ses için MP3, M4A veya AAC bağlantısını yapıştır. YouTube, MP4 ve HLS bağlantıları da desteklenir.", comment: ""))
                        .foregroundStyle(validation == nil ? CarPlayVideoTheme.secondary : CarPlayVideoTheme.accent)
                }
            }
            .phoneListBackground()
            .navigationTitle("Bağlantı ekle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Ekle", action: save)
                        .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("link.save")
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func save() {
        do {
            _ = try library.addLink(input)
            focused = false
            dismiss()
        } catch { validation = error.localizedDescription }
    }
}
