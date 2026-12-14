import SwiftUI

/// License text ships with the app. Only an explicit source link opens GitHub.
struct LibraryCreditsView: View {
    private struct Credit: Identifiable {
        let id: String
        let version: String
        let terms: String
        let repository: String
        let tag: String

        var fileName: String { "CarPlayVideo-License-" + id }
        var sourceURL: URL? { URL(string: "https://github.com/" + repository + "/tree/" + tag) }
    }

    private static let credits = [
        Credit(id: "SwiftSoup", version: "2.14.5", terms: "MIT",
               repository: "scinfu/SwiftSoup", tag: "2.14.5"),
        Credit(id: "VLCKit", version: "4.0.0-a27", terms: "LGPL-2.1-or-later",
               repository: "videolan/vlckit", tag: "4.0.0-a27"),
        Credit(id: "libVLC", version: "4.0.0-dev", terms: "FLAC · Opus · Vorbis · libarchive · FriBidi · Libgcrypt",
               repository: "videolan/vlckit", tag: "4.0.0-a27/libvlc/patches")
    ]

    var body: some View {
        List(Self.credits) { credit in
            NavigationLink {
                LicenseDocument(credit: credit)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: credit.id + "  " + credit.version)
                        .font(.headline)
                    Text(verbatim: credit.terms)
                        .font(.subheadline)
                        .foregroundStyle(CarPlayVideoTheme.secondary)
                }
                .padding(.vertical, 5)
            }
            .accessibilityIdentifier("credits." + credit.id)
        }
        .phoneListBackground()
        .navigationBarTitleDisplayMode(.inline)
    }

    private struct LicenseDocument: View {
        let credit: Credit
        @State private var text: String?
        @State private var failed = false

        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: credit.version + "  ·  " + credit.terms)
                        .font(.headline)
                    if credit.id == "VLCKit" {
                        Text(verbatim: """
                        VLCKit · libVLC
                        Copyright (C) 2007-2010 Pierre d'Herbemont
                        Copyright (C) 2007, 2013-2025 VLC authors and VideoLAN
                        Copyright (C) the VideoLAN VLC media player developers
                        """)
                        .font(.footnote)
                    }
                    if let url = credit.sourceURL {
                        Link(destination: url) {
                            Label {
                                Text(verbatim: credit.repository)
                            } icon: {
                                Image(systemName: "arrow.up.right.square")
                            }
                        }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("credits.source." + credit.id)
                    }
                    Divider()
                    if let text {
                        Text(verbatim: text)
                            .font(.callout)
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("credits.text." + credit.id)
                    } else if failed {
                        Label {
                            Text(verbatim: credit.fileName + ".txt")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                    } else {
                        ProgressView()
                    }
                }
                .padding(20)
                .frame(maxWidth: 660, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(CarPlayVideoTheme.background)
            .navigationTitle(Text(verbatim: credit.id))
            .navigationBarTitleDisplayMode(.inline)
            .task(id: credit.id) {
                text = nil
                failed = false
                if let file = Bundle.main.url(forResource: credit.fileName, withExtension: "txt"),
                   let contents = try? String(contentsOf: file, encoding: .utf8), !contents.isEmpty {
                    text = contents
                } else {
                    failed = true
                }
            }
        }
    }
}
