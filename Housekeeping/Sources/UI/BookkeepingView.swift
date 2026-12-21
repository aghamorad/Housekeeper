import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bookkeeping: merge, deduplicate, and cleanly organize Safari & Chrome bookmarks
/// into 2-level human-readable shelves with zero emojis.
struct BookkeepingView: View {
    @Environment(\.uiStyle) private var style
    @StateObject private var model = BookkeepingModel()
    @State private var isDropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                sourcesCard
                organizerCard
                if let err = model.errorMessage, !err.isEmpty {
                    errorBanner(err)
                }
                if !model.items.isEmpty {
                    summaryCard
                    if model.selectedMode == .stepByStep {
                        stepReviewCard
                    }
                    shelfBrowserCard
                    exportCard
                }
            }
            .padding(28)
            .frame(maxWidth: 980, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { HousekeepingBackdrop(style: style) }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "bookmark.square")
                    .zoomSystemFont(size: 24)
                    .foregroundStyle(style.accent)
                Text("Bookkeeping")
                    .font(style.titleFont)
            }
            Text("Merge Safari and Chrome bookmarks, strip duplicates and emojis, and organize everything into clean 2-level shelves. Original browser files are never modified.")
                .font(style.bodyFont)
                .foregroundStyle(style.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Sources Card

    private var sourcesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("1. Sources")
                    .font(style.labelFont)
                Spacer()
                Button("Refresh Profiles") {
                    model.refreshSources()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("Add Files…") {
                    chooseFiles()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if model.sources.isEmpty {
                Text("No browser bookmark files detected yet. Drop HTML, Safari ZIP, or CSV exports below.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
            } else {
                VStack(spacing: 6) {
                    ForEach(model.sources) { source in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { source.isSelected },
                                set: { _ in model.toggleSource(source.id) }
                            ))
                            .labelsHidden()
                            .disabled(!source.isReadable)

                            Image(systemName: source.kind.systemImage)
                                .foregroundStyle(source.isReadable ? style.accent : style.secondaryText)
                                .frame(width: 18)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.name)
                                    .font(style.bodyFont)
                                    .foregroundStyle(source.isReadable ? .primary : .secondary)
                                Text(source.unreadableReason ?? source.detail)
                                    .font(style.smallFont)
                                    .foregroundStyle(style.secondaryText)
                            }
                            Spacer()
                            if source.id.hasPrefix("file-") {
                                Button {
                                    model.removeSource(source.id)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(style.secondaryText)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(source.name)")
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(style.rowBackground))
                    }
                }
            }

            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isDropTargeted ? style.accent : style.border,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [6])
                )
                .background(RoundedRectangle(cornerRadius: 12).fill(isDropTargeted ? style.accent.opacity(0.08) : Color.clear))
                .frame(height: 58)
                .overlay {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down")
                            .foregroundStyle(isDropTargeted ? style.accent : style.secondaryText)
                        Text("Drop Chrome .html, Safari Export .zip, or .csv bookmark files here")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    }
                }
                .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDrop(providers)
                }
        }
        .padding(18)
        .housekeepingCard(cornerRadius: 18, highlighted: false)
    }

    // MARK: - Organizer Card

    private var organizerCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("2. Organizer")
                .font(style.labelFont)

            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Model / Engine")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                    Picker("Engine", selection: $model.selectedBrain) {
                        ForEach(BookkeepingBrainKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 300)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Workflow")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                    Picker("Mode", selection: $model.selectedMode) {
                        ForEach(BookkeepingMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 300)
                }
                Spacer()
            }

            Text(model.selectedBrain.shortSummary)
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)

            if model.selectedBrain == .appleFoundation && !BookkeepingAIOrganizer.isAppleFoundationAvailable {
                Text("Apple Foundation is not available on this macOS setup right now. Bookkeeping will fall back cleanly to Rules Only.")
                    .font(style.smallFont)
                    .foregroundStyle(.orange)
            }

            if model.selectedBrain == .localOllama || model.selectedBrain == .localOMLX || model.selectedBrain == .customAPI {
                HStack(spacing: 12) {
                    TextField("Model name (e.g. llama3.2)", text: $model.modelName)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                    if model.selectedBrain == .customAPI {
                        TextField("Endpoint URL", text: $model.customEndpointURL)
                            .textFieldStyle(.roundedBorder)
                        SecureField("API key (session only)", text: $model.customAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                    }
                }
            }

            if model.selectedBrain.usesAI {
                Text("Note: Automatic AI sorting and renaming can make mistakes. Your original files are never modified, and you can undo or adjust any item before exporting.")
                    .font(style.smallFont)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(style.rowBackground))
            }

            HStack(spacing: 12) {
                Button {
                    Task { await model.mergeAndOrganize() }
                } label: {
                    if model.isWorking {
                        ProgressView().controlSize(.small).padding(.trailing, 4)
                        Text("Organizing…")
                    } else {
                        Label("Merge & Organize", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(style.accent)
                .disabled(model.isWorking)

                if model.canUndo {
                    Button("Undo") {
                        model.undo()
                    }
                    .buttonStyle(.bordered)
                }

                if !model.statusMessage.isEmpty {
                    Text(model.statusMessage)
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .lineLimit(2)
                }
            }
        }
        .padding(18)
        .housekeepingCard(cornerRadius: 18, highlighted: true)
    }

    // MARK: - Summary & Step-by-Step Review

    private var summaryCard: some View {
        HStack(spacing: 20) {
            if let s = model.stats {
                statPill("Raw", "\(s.rawCount)")
                statPill("Unique", "\(s.uniqueCount)")
                statPill("Duplicates Removed", "\(s.duplicatesRemoved)")
                statPill("Shelves", "\(s.shelfCount)")
                statPill("Needs Review", "\(s.needsReviewCount)")
            }
            Spacer()
        }
        .padding(16)
        .housekeepingCard(cornerRadius: 16, highlighted: false)
    }

    private func statPill(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .zoomSystemFont(size: 18, weight: .semibold)
            Text(label)
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)
        }
    }

    @ViewBuilder
    private var stepReviewCard: some View {
        if let shelf = model.activeStepShelf {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Step-by-Step Review: \(shelf.displayName) (\(shelf.items.count))")
                        .font(style.labelFont)
                    Spacer()
                    Text("Shelf \(model.activeStepIndex + 1) of \(model.shelves.count)")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                }
                HStack(spacing: 10) {
                    Button("Previous") {
                        model.activeStepIndex = max(0, model.activeStepIndex - 1)
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.activeStepIndex == 0)

                    Button("Next Shelf") {
                        model.activeStepIndex = min(max(0, model.shelves.count - 1), model.activeStepIndex + 1)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(style.accent)
                    .disabled(model.activeStepIndex >= model.shelves.count - 1)

                    if model.selectedBrain.usesAI {
                        Button("Polish This Shelf with AI") {
                            Task { await model.runAIOnActiveShelf() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isWorking)
                    }
                    Spacer()
                }
            }
            .padding(16)
            .housekeepingCard(cornerRadius: 16, highlighted: false)
        }
    }

    // MARK: - Shelf Browser

    private var shelfBrowserCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("3. Review & Edit")
                    .font(style.labelFont)
                Spacer()
                TextField("Search title, domain, or shelf…", text: $model.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 280)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip("All")
                    ForEach(model.parentFolders, id: \.self) { folder in
                        filterChip(folder)
                    }
                }
            }

            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(model.filteredItems.prefix(200)) { item in
                    BookmarkRowEditor(item: item, style: style) { newTitle in
                        model.updateTitle(id: item.id, newTitle: newTitle)
                    } onMove: { parent, sub in
                        model.moveItem(id: item.id, toParent: parent, subFolder: sub)
                    }
                }
            }

            if model.filteredItems.count > 200 {
                Text("Showing the first 200 of \(model.filteredItems.count) matching bookmarks. Export to view all in CSV or HTML.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
            }
        }
        .padding(18)
        .housekeepingCard(cornerRadius: 18, highlighted: false)
    }

    private func filterChip(_ title: String) -> some View {
        let active = model.selectedParentFilter == title
        return Button(title) {
            model.selectedParentFilter = title
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(active ? style.accent : nil)
    }

    // MARK: - Export Card

    private var exportCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("4. Export & Safe Import")
                .font(style.labelFont)
            Text("Exports a clean 2-level HTML file (for Safari and Chrome import), a UTF-8 CSV (for Numbers/Excel with Persian support), and a Merge Report. Chrome and Safari cloud sync files are never overwritten directly.")
                .font(style.smallFont)
                .foregroundStyle(style.secondaryText)

            HStack(spacing: 10) {
                Button {
                    chooseExportFolder()
                } label: {
                    Label("Export HTML + CSV…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .tint(style.accent)

                if let exported = model.latestExport {
                    Button("Show in Finder") {
                        BookkeepingEngine.revealInFinder(exported.htmlURL)
                    }
                    .buttonStyle(.bordered)
                }

                Button("Open Chrome Bookmarks") {
                    BookkeepingEngine.openChromeBookmarksManager()
                }
                .buttonStyle(.bordered)

                Button("Open Safari") {
                    BookkeepingEngine.openSafari()
                }
                .buttonStyle(.bordered)
            }

            if let exported = model.latestExport {
                Text("Saved \(exported.itemCount) bookmarks to \(exported.directory.path). In Safari use File → Import From → Bookmarks HTML File. In Chrome open the ⋮ menu in Bookmarks Manager → Import bookmarks.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .textSelection(.enabled)
            }
        }
        .padding(18)
        .housekeepingCard(cornerRadius: 18, highlighted: false)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(style.smallFont)
                .foregroundStyle(.primary)
            Spacer()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.14)))
    }

    // MARK: - Pickers

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.html, .zip, .commaSeparatedText, .propertyList, .json]
        if panel.runModal() == .OK {
            model.addFileURLs(panel.urls)
        }
    }

    private func chooseExportFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        if panel.runModal() == .OK, let dir = panel.url {
            model.exportOrganized(to: dir)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                    guard let data = data as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil)
                    else { return }
                    Task { @MainActor in
                        model.addFileURLs([url])
                    }
                }
            }
        }
        return accepted
    }
}

private struct BookmarkRowEditor: View {
    let item: BookmarkItem
    let style: UIStyle
    let onRename: (String) -> Void
    let onMove: (String, String) -> Void

    @State private var draftTitle: String = ""
    @State private var isEditing = false

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if isEditing {
                    HStack(spacing: 6) {
                        TextField("Title", text: $draftTitle)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { commitRename() }
                        Button("Save") { commitRename() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button("Cancel") { isEditing = false }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                } else {
                    Text(item.title)
                        .font(style.bodyFont)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(item.shelfPath)
                        .font(style.smallFont)
                        .foregroundStyle(style.accent)
                    if !item.domain.isEmpty {
                        Text(item.domain)
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    }
                    if item.copiesMerged > 1 {
                        Text("\(item.copiesMerged) merged")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    }
                }
            }

            Spacer(minLength: 8)

            Menu {
                ForEach(BookkeepingEngine.parentOrder, id: \.self) { parent in
                    Button(parent) {
                        onMove(parent, item.parentFolder == parent ? item.subFolder : "")
                    }
                }
            } label: {
                Text("Move")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button("Rename") {
                draftTitle = item.title
                isEditing = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(style.rowBackground))
    }

    private func commitRename() {
        onRename(draftTitle)
        isEditing = false
    }
}
