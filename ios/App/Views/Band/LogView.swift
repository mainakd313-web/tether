// What Tether and the band said to each other, newest first, to share when something isn't working.
import SwiftUI

struct LogView: View {
    @ObservedObject private var logbook = Logbook.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.cards) {
                Text("What Tether and your band said to each other, newest first. Share it when something isn't working.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                if logbook.lines.isEmpty {
                    Card {
                        Text("Nothing logged yet. Tether writes here as it connects to your band.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(logbook.lines.enumerated().reversed()), id: \.offset) { entry in
                            Text(entry.element)
                                .font(.caption2.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .textSelection(.enabled)
                    .padding(14)
                    .background { CardBackground(tint: nil) }
                }
            }
            .padding(.horizontal, Spacing.page)
            .padding(.bottom, 24)
        }
        .screenBackground()
        .navigationTitle("Log")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: logbook.fileURL) {
                    Label("Share the log", systemImage: "square.and.arrow.up")
                }
            }
        }
    }
}
