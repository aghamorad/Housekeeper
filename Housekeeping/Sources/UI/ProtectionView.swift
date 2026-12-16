import AppKit
import SwiftUI

/// The other side of the ledger: not what Housekeeping has done, but what it has
/// agreed never to do. Every row here is a path the reader took off the table,
/// and every row offers the way back on.
struct ProtectionView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.uiStyle) private var style

    private var entries: [ProtectionList.Entry] { appState.protectionEntries }

    @State private var confirmClear = false
    var body: some View {
        VStack(spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Protected Items")
                        .font(style.titleFont)
                    Text("These files and folders are excluded from cleanup.")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                }
                Spacer()
                ThemeButton(
                    title: "Show list in Finder",
                    systemImage: "doc.text",
                    help: "Opens Finder at the plain JSON file holding this list, so you can read it or copy it without Housekeeping."
                ) { revealListFile() }
            }

            if !entries.isEmpty {
                Text("Protection includes everything inside a folder. Removing protection lets future scans suggest those files again. It does not move or delete them.")
                    .font(style.bodyFont).fixedSize(horizontal: false, vertical: true)
            }

            if let note = appState.protectionList.loadFailureNote {
                ThemePanel(padding: 10) {
                    Text(note)
                        .font(style.smallFont)
                        .foregroundColor(style.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if entries.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Text("No protected items yet")
                        .font(style.bodyFont)
                    Text("To protect a file or folder, open it in scan results and choose “Leave It Alone”.")
                        .font(style.smallFont)
                        .foregroundColor(style.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 460)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(entries) { entry in
                            entryRow(entry)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Text(entries.isEmpty
                     ? "No exclusions"
                     : "\(entries.count) path\(entries.count == 1 ? "" : "s") Housekeeping will not offer\(entries.count == 1 ? "" : ", and everything inside any of them")")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                Spacer()
                AskHousekeeperButton(topic: housekeeperTopic, closing: { appState.showProtectionList = false })
                if entries.count > 1 {
                    ThemeButton(
                        title: "Remove all protection…",
                        help: "Empties this list. It moves nothing and deletes nothing — those paths just go back to being judged like everything else."
                    ) { confirmClear = true }
                    .alert("Remove protection from all listed items?", isPresented: $confirmClear) {
                        Button("Cancel", role: .cancel) { confirmClear = false }
                        Button("Remove protection", role: .destructive) { appState.releaseAllProtection() }
                    } message: {
                        Text("Future scans may suggest these items for cleanup. No files will be moved.")
                    }
                }
                ThemeButton(title: "Done", isPrimary: true) { appState.showProtectionList = false }
            }
        }
        .padding(16)
        .frame(minWidth: 720, maxWidth: 720, minHeight: 520)
        .preferredColorScheme(style.isRetro ? .light : nil)
    }

    private func entryRow(_ entry: ProtectionList.Entry) -> some View {
        ThemePanel(padding: 10) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.name)
                        .font(style.labelFont)
                        .foregroundColor(style.text)
                        .lineLimit(1)
                    Spacer()
                    Text(entry.stillExists ? "still on disk" : "no longer at that path")
                        .font(style.smallFont)
                        .foregroundColor(entry.stillExists ? style.secondaryText : style.caution)
                        .fixedSize()
                }
                Text(entry.displayPath)
                    .font(style.pathFont)
                    .foregroundColor(style.secondaryText)
                    .textSelection(.enabled)
                    .lineLimit(2)
                Text("\(entry.kind) · left alone since \(entry.added.formatted(date: .abbreviated, time: .shortened))")
                    .font(style.smallFont)
                    .foregroundColor(style.secondaryText)
                HStack {
                    if entry.stillExists {
                        ThemeButton(
                            title: "Show It in Finder",
                            systemImage: "magnifyingglass",
                            help: "Opens Finder with this path selected, so you can see what you protected before deciding whether to release it."
                        ) {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)])
                        }
                    }
                    ThemeButton(
                        title: "Remove protection",
                        systemImage: "arrow.uturn.backward",
                        isPrimary: true,
                        help: "Takes this off the list. It does not clean anything and it does not delete anything — the path goes back to being judged like everything else."
                    ) { appState.releaseProtection(path: entry.path) }
                    Spacer()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What the housekeeper is handed when it is opened from this screen. Every
    /// fact here is a sentence this screen already says, so the model cannot be
    /// told something the reader cannot see above it.
    private var housekeeperTopic: HousekeeperTopic {
        var facts: [String] = []

        if entries.isEmpty {
            facts.append("Nothing is on the left-alone list, so Housekeeping is holding nothing back from the reader.")
        } else {
            facts.append("\(entries.count) path\(entries.count == 1 ? " is" : "s are") on the left-alone list — the list of paths the reader has told Housekeeping never to offer them.")
            let shown = entries.prefix(20)
            for entry in shown {
                facts.append("- \(entry.name) — \(entry.displayPath)\(entry.stillExists ? "" : " (no longer at that path)")")
            }
            if entries.count > shown.count {
                facts.append("- and \(entries.count - shown.count) more, which are not listed here.")
            }
        }

        facts.append("Protecting a path covers everything inside it, which is why one entry can quiet a great many findings.")
        facts.append("Nothing on this list has been moved, deleted, or touched. Taking a path off the list does not expose it to cleanup by itself — it becomes an ordinary finding again, judged the same way as everything else.")

        return HousekeeperTopic(
            id: "protection",
            title: "Your Left Alone list",
            label: entries.isEmpty ? nil : "\(entries.count) path\(entries.count == 1 ? "" : "s")",
            tone: .plain,
            facts: facts,
            opener: entries.isEmpty
                ? "What is the Left Alone list for?"
                : "What is on my Left Alone list, and what does protecting a path actually stop you doing?"
        )
    }

    /// A file that does not exist yet is worth opening the folder of rather than
    /// reporting a failure: the folder may not exist either, in which case the
    /// home folder is the useful place to land.
    private func revealListFile() {
        let fileManager = FileManager.default
        let url = appState.protectionList.fileURL
        if fileManager.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else if fileManager.fileExists(atPath: url.deletingLastPathComponent().path) {
            NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: NSHomeDirectory())])
        }
    }
}
