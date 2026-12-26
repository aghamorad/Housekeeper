// Housekeeper — Shoebox Checker View
//
// Calm, plain-English project archive & build-clutter inspector following
// Housekeeper's Liquid Glass visual language and the 75-Year-Old Rule.
// Dry-run preview is always the default; moving items requires explicit
// confirmation, uses same-volume Trash only, and writes a recovery journal.

import SwiftUI
import AppKit

struct ShoeboxCheckerView: View {
    @Environment(\.uiStyle) private var style
    @StateObject private var store = ShoeboxStore.shared
    @State private var expandedCandidateIDs: Set<String> = []
    @State private var showOptionalToggles = false

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 20) {
                headerBar
                workspaceFoldersBar
                optionalCategoriesDisclosure

                if let err = store.lastError {
                    noticeBanner(title: "Could not complete action", message: err, isError: true)
                }

                if let result = store.lastMoveResult {
                    completedMoveBanner(result)
                }

                if !store.report.unavailableRoots.isEmpty {
                    unavailableRootsPanel
                }

                if store.report.symlinkCoverageIncomplete, let note = store.report.symlinkCoverageNote {
                    noticeBanner(title: "Symbolic link check incomplete", message: note, isError: false)
                }

                if store.isScanning {
                    TaskProgressCue(
                        title: "Checking your project folders…",
                        detail: "Reading releases, temporary builds, checksums, and symbolic links without changing any files.",
                        symbol: "shippingbox"
                    )
                } else if store.config.roots.isEmpty {
                    emptyNoFoldersState
                } else if store.hasCompletedInitialScan && store.report.candidates.isEmpty {
                    emptyCleanState
                } else {
                    summaryAndFilterBar
                    candidateSections
                }
            }
            .padding(28)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background { HousekeepingBackdrop(style: style) }
        .onAppear { store.scanIfNeeded() }
        .sheet(item: $store.activePreview) { preview in
            movePreviewSheet(preview)
                .environment(\.uiStyle, style)
                .housekeepingSurface(style)
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Image(systemName: "shippingbox")
                        .zoomSystemFont(size: 24, weight: .semibold)
                        .foregroundStyle(style.accent)
                    Text("Shoebox Checker")
                        .font(style.titleFont)
                        .foregroundStyle(style.text)
                }
                Text("Finds old packaged builds, leftover caches, and superseded drafts while keeping your current finished work safe. Dry-run preview first — nothing moves until you confirm.")
                    .font(style.bodyFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                ThemeButton(
                    title: "Add Folder…",
                    systemImage: "folder.badge.plus",
                    isEnabled: !store.isScanning && !store.isMoving,
                    help: "Choose a project folder to inspect read-only"
                ) {
                    store.addFolderViaPanel()
                }

                ThemeButton(
                    title: store.isScanning ? "Checking…" : "Check Now",
                    systemImage: "arrow.clockwise",
                    isPrimary: true,
                    isEnabled: !store.isScanning && !store.isMoving && !store.config.roots.isEmpty,
                    help: "Re-scan your configured folders without modifying any files"
                ) {
                    store.startScan()
                }
            }
        }
    }

    // MARK: - Folders & Retention Controls

    private var workspaceFoldersBar: some View {
        ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    Text("Watched Folders")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)

                    Spacer(minLength: 8)

                    HStack(spacing: 14) {
                        HStack(spacing: 6) {
                            Text("Keep newest releases:")
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                            Stepper(
                                "\(store.config.keepReleases)",
                                value: Binding(
                                    get: { store.config.keepReleases },
                                    set: { store.setKeepReleases($0) }
                                ),
                                in: 1...5
                            )
                            .monospacedDigit()
                            .fixedSize()
                            .accessibilityLabel("Keep newest releases count")
                        }
                    }
                }

                if store.config.roots.isEmpty {
                    Text("No project folders added yet. Click Add Folder… to pick a folder you want Housekeeper to check.")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                } else {
                    FlowWrapLayout(spacing: 8) {
                        ForEach(store.config.roots, id: \.path) { url in
                            let isUnavailable = store.report.unavailableRoots.contains { $0.path.path == url.path }
                            HStack(spacing: 6) {
                                Image(systemName: isUnavailable ? "exclamationmark.triangle" : "folder")
                                    .zoomSystemFont(size: 11, weight: .semibold)
                                    .foregroundStyle(isUnavailable ? style.caution : style.accent)
                                Text(url.lastPathComponent)
                                    .zoomSystemFont(size: 12, weight: .medium)
                                    .foregroundStyle(style.text)
                                    .lineLimit(1)
                                Button {
                                    store.removeRoot(url)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .zoomSystemFont(size: 12)
                                        .foregroundStyle(style.secondaryText)
                                }
                                .buttonStyle(.plain)
                                .help("Remove \(url.lastPathComponent) from Shoebox Checker (does not touch files on disk)")
                                .accessibilityLabel("Remove \(url.lastPathComponent)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(style.groupingBackground))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Optional Review Categories

    private var optionalCategoriesDisclosure: some View {
        ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        showOptionalToggles.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: showOptionalToggles ? "chevron.down" : "chevron.right")
                            .zoomSystemFont(size: 11, weight: .semibold)
                            .foregroundStyle(style.secondaryText)
                        Text("Optional Review Categories")
                            .font(style.labelFont)
                            .foregroundStyle(style.text)
                        Text("(\(store.config.includeOptionalCategories.count) enabled — never auto-selected)")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle optional review categories")

                if showOptionalToggles {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(ShoeboxCategory.allCases.filter(\.isOptionalReviewCategory)) { category in
                            let enabled = store.config.includeOptionalCategories.contains(category)
                            HStack(alignment: .top, spacing: 10) {
                                ThemeCheckbox(
                                    isChecked: enabled,
                                    help: "Include \(category.title) in read-only scan"
                                ) {
                                    store.toggleOptionalCategory(category)
                                }
                                .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Image(systemName: category.systemImage)
                                            .zoomSystemFont(size: 12, weight: .semibold)
                                            .foregroundStyle(style.accent)
                                        Text(category.title)
                                            .zoomSystemFont(size: 13, weight: .semibold)
                                            .foregroundStyle(style.text)
                                    }
                                    Text(category.plainExplanation)
                                        .font(style.smallFont)
                                        .foregroundStyle(style.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    // MARK: - Summary & Filter Bar

    private var summaryAndFilterBar: some View {
        let safeItems = store.report.candidates(for: .safeCandidate)
        let reviewItems = store.report.candidates(for: .needsReview)
        let protectedItems = store.report.candidates(for: .protected)
        let insufficientItems = store.report.candidates(for: .insufficientEvidence)
        let selection = store.selectedTotals

        return ThemePanel(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Dry-Run Summary")
                            .font(style.labelFont)
                            .foregroundStyle(style.text)
                        Text("Safe to recover: \(ShoeboxFormatting.bytesString(store.report.totalSafeBytes)) across \(safeItems.count) item(s). \(protectedItems.count) protected, \(insufficientItems.count) held back.")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                            .monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 10)

                    HStack(spacing: 8) {
                        if !safeItems.isEmpty {
                            ThemeButton(
                                title: "Select Safe",
                                systemImage: "checkmark.circle",
                                isEnabled: !store.isMoving,
                                help: "Select all items supported by positive safety evidence"
                            ) {
                                store.selectAllSafeCandidates()
                            }
                        }
                        if selection.count > 0 {
                            ThemeButton(
                                title: "Clear",
                                isEnabled: !store.isMoving,
                                help: "Clear current selection"
                            ) {
                                store.clearSelection()
                            }
                        }
                        ThemeButton(
                            title: selection.count > 0
                                ? "Preview Move (\(selection.count) · \(ShoeboxFormatting.bytesString(selection.bytes)))"
                                : "Preview Move…",
                            systemImage: "trash",
                            isPrimary: selection.count > 0,
                            isEnabled: selection.count > 0 && !store.isMoving,
                            help: "Review exact items, recovery journal location, and undo steps before moving anything"
                        ) {
                            store.openMovePreview()
                        }
                    }
                }

                FlowWrapLayout(spacing: 8) {
                    filterChip(title: "All", count: store.report.candidates.count, disposition: nil, tint: style.accent)
                    filterChip(title: ShoeboxDisposition.safeCandidate.title, count: safeItems.count, disposition: .safeCandidate, tint: style.positive)
                    filterChip(title: ShoeboxDisposition.needsReview.title, count: reviewItems.count, disposition: .needsReview, tint: style.caution)
                    filterChip(title: ShoeboxDisposition.protected.title, count: protectedItems.count, disposition: .protected, tint: style.accent)
                    filterChip(title: ShoeboxDisposition.insufficientEvidence.title, count: insufficientItems.count, disposition: .insufficientEvidence, tint: style.secondaryText)
                }
            }
        }
    }

    private func filterChip(title: String, count: Int, disposition: ShoeboxDisposition?, tint: Color) -> some View {
        let isActive = store.activeDispositionFilter == disposition
        return Button {
            store.activeDispositionFilter = disposition
        } label: {
            HStack(spacing: 6) {
                Text(title)
                    .zoomSystemFont(size: 12, weight: isActive ? .semibold : .medium)
                Text("\(count)")
                    .zoomSystemFont(size: 11, weight: .bold)
                    .monospacedDigit()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(isActive ? tint.opacity(0.28) : style.groupingBackground))
            }
            .foregroundStyle(isActive ? style.text : style.secondaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule().fill(isActive ? tint.opacity(0.18) : style.groupingBackground.opacity(0.6))
            )
            .overlay(
                Capsule().stroke(isActive ? tint.opacity(0.55) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count) items")
    }

    // MARK: - Candidate Sections

    private var candidateSections: some View {
        let groups: [ShoeboxDisposition] = store.activeDispositionFilter.map { [$0] }
            ?? [.safeCandidate, .needsReview, .insufficientEvidence, .protected]

        return VStack(alignment: .leading, spacing: 18) {
            ForEach(groups) { disposition in
                let items = store.report.candidates(for: disposition)
                if !items.isEmpty {
                    ThemePanel(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                Image(systemName: disposition.systemImage)
                                    .zoomSystemFont(size: 15, weight: .semibold)
                                    .foregroundStyle(color(for: disposition))
                                Text(disposition.title)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text("\(items.count)")
                                    .zoomSystemFont(size: 11, weight: .semibold)
                                    .monospacedDigit()
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(style.groupingBackground))
                                    .foregroundStyle(style.secondaryText)
                                Spacer()
                            }

                            Text(disposition.shortGuidance)
                                .font(style.smallFont)
                                .foregroundStyle(style.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)

                            Divider().opacity(0.25)

                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(items) { item in
                                    candidateRow(item)
                                    if item.id != items.last?.id {
                                        Divider().opacity(0.16)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func candidateRow(_ item: ShoeboxCandidate) -> some View {
        let isSelected = store.selectedCandidateIDs.contains(item.id)
        let isExpanded = expandedCandidateIDs.contains(item.id)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                if item.canMoveToTrash {
                    ThemeCheckbox(
                        isChecked: isSelected,
                        help: "Select \(item.displayName)"
                    ) {
                        store.toggleSelection(for: item)
                    }
                    .padding(.top, 2)
                } else {
                    Image(systemName: item.disposition.systemImage)
                        .zoomSystemFont(size: 14, weight: .semibold)
                        .foregroundStyle(color(for: item.disposition))
                        .frame(width: 18)
                        .padding(.top, 2)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.displayName)
                            .zoomSystemFont(size: 13.5, weight: .semibold)
                            .foregroundStyle(style.text)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Text(item.category.title)
                            .zoomSystemFont(size: 11, weight: .medium)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(style.groupingBackground))
                            .foregroundStyle(style.secondaryText)

                        Spacer(minLength: 8)

                        Text(ShoeboxFormatting.bytesString(item.bytes))
                            .zoomSystemFont(size: 13, weight: .semibold)
                            .monospacedDigit()
                            .foregroundStyle(style.text)
                    }

                    Text(item.explanation)
                        .font(style.smallFont)
                        .foregroundStyle(style.text.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 12) {
                        Text("Stays safe: \(item.whatRemains)")
                            .zoomSystemFont(size: 11.5)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 6)

                        Button {
                            if isExpanded {
                                expandedCandidateIDs.remove(item.id)
                            } else {
                                expandedCandidateIDs.insert(item.id)
                            }
                        } label: {
                            Text(isExpanded ? "Hide Details" : "Details")
                                .zoomSystemFont(size: 11.5, weight: .medium)
                                .foregroundStyle(style.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isExpanded ? "Hide details for \(item.displayName)" : "Show details for \(item.displayName)")
                    }
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Location: \(item.path.path)")
                        .zoomSystemFont(size: 11, design: .monospaced)
                        .foregroundStyle(style.secondaryText)
                        .textSelection(.enabled)
                    Text("Files counted (deduplicated): \(item.fileCount)")
                        .zoomSystemFont(size: 11.5)
                        .monospacedDigit()
                        .foregroundStyle(style.secondaryText)
                    Text("What could go wrong: \(item.whatCouldGoWrong)")
                        .zoomSystemFont(size: 11.5)
                        .foregroundStyle(style.secondaryText)
                    Text("How to undo: \(item.undoGuidance)")
                        .zoomSystemFont(size: 11.5)
                        .foregroundStyle(style.secondaryText)

                    if let guidance = item.signpostGuidance {
                        Text("Suggested signpost cleanup: \(guidance)")
                            .zoomSystemFont(size: 11.5, weight: .medium)
                            .foregroundStyle(style.caution)
                    }

                    if !item.dependentSymlinks.isEmpty {
                        Text("Related symbolic links (\(item.dependentSymlinks.count)):")
                            .zoomSystemFont(size: 11.5, weight: .semibold)
                            .foregroundStyle(style.text)
                        ForEach(item.dependentSymlinks.prefix(5)) { link in
                            Text("• \(link.linkPath.lastPathComponent) — \(link.note)")
                                .zoomSystemFont(size: 11)
                                .foregroundStyle(link.isLiveActiveLink ? style.caution : style.secondaryText)
                        }
                    }

                    HStack(spacing: 8) {
                        ThemeButton(
                            title: "Show in Finder",
                            systemImage: "folder",
                            help: "Reveal this item in Finder without modifying it"
                        ) {
                            store.revealCandidateInFinder(item)
                        }

                        if let lfsCmd = item.lfsPreviewCommand {
                            ThemeButton(
                                title: "Copy Dry-Run Command",
                                systemImage: "doc.on.doc",
                                help: "Copy the read-only git lfs prune --dry-run --verify-remote command"
                            ) {
                                store.copyLFSCommand(lfsCmd)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.leading, 30)
                .padding(.top, 4)
            }
        }
    }

    // MARK: - Move Preview & Confirmation Sheet

    private func movePreviewSheet(_ preview: ShoeboxMovePreview) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "trash")
                    .zoomSystemFont(size: 20, weight: .semibold)
                    .foregroundStyle(style.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Confirm Move to Recoverable Trash")
                        .font(style.titleFont)
                        .foregroundStyle(style.text)
                    Text("Nothing is permanently deleted. Every item moves only to same-volume Trash and is logged in a recovery journal.")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 16) {
                Text("Items: \(preview.selectedCandidates.count)")
                    .zoomSystemFont(size: 12.5, weight: .semibold)
                    .monospacedDigit()
                Text("Files: \(preview.deduplicatedFileCount)")
                    .zoomSystemFont(size: 12.5, weight: .semibold)
                    .monospacedDigit()
                Text("Estimated space: \(ShoeboxFormatting.bytesString(preview.deduplicatedBytes))")
                    .zoomSystemFont(size: 12.5, weight: .semibold)
                    .monospacedDigit()
                if preview.skippedNestedCount > 0 {
                    Text("(\(preview.skippedNestedCount) nested item(s) merged to prevent double counting)")
                        .zoomSystemFont(size: 11.5)
                        .foregroundStyle(style.secondaryText)
                }
            }
            .foregroundStyle(style.text)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(preview.selectedCandidates) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.category.systemImage)
                                .zoomSystemFont(size: 13)
                                .foregroundStyle(style.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.displayName)
                                    .zoomSystemFont(size: 13, weight: .semibold)
                                    .foregroundStyle(style.text)
                                Text(item.explanation)
                                    .zoomSystemFont(size: 11.5)
                                    .foregroundStyle(style.secondaryText)
                            }
                            Spacer()
                            Text(ShoeboxFormatting.bytesString(item.bytes))
                                .zoomSystemFont(size: 12, weight: .semibold)
                                .monospacedDigit()
                                .foregroundStyle(style.text)
                        }
                        Divider().opacity(0.2)
                    }

                    if !preview.bundledObsoleteSymlinks.isEmpty {
                        Text("Obsolete archive links moving to Trash together (\(preview.bundledObsoleteSymlinks.count)):")
                            .zoomSystemFont(size: 12, weight: .semibold)
                            .foregroundStyle(style.text)
                            .padding(.top, 4)
                        ForEach(preview.bundledObsoleteSymlinks) { link in
                            Text("• \(link.linkPath.path)")
                                .zoomSystemFont(size: 11, design: .monospaced)
                                .foregroundStyle(style.secondaryText)
                        }
                    }
                }
            }
            .frame(minHeight: 160, maxHeight: 280)

            VStack(alignment: .leading, spacing: 4) {
                Text("Recovery journal: \(preview.journalPreviewPath.path)")
                    .zoomSystemFont(size: 11, design: .monospaced)
                    .foregroundStyle(style.secondaryText)
                Text("To undo later, open the journal or move the folder back out of Trash in Finder. If any item changed on disk since this preview, Housekeeper will skip it automatically.")
                    .zoomSystemFont(size: 11.5)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                ThemeButton(title: "Cancel", isEnabled: !store.isMoving) {
                    store.activePreview = nil
                }
                Spacer()
                ThemeButton(
                    title: store.isMoving ? "Moving…" : "Move to Trash",
                    systemImage: "trash",
                    isDestructive: true,
                    isEnabled: !store.isMoving,
                    help: "Move these confirmed items to same-volume Trash and write the recovery journal"
                ) {
                    store.executeConfirmedPreview()
                }
            }
        }
        .padding(24)
        .frame(minWidth: 560, maxWidth: 660)
    }

    // MARK: - States & Banners

    private var emptyNoFoldersState: some View {
        ThemePanel(padding: 24) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "shippingbox.and.arrow.backward")
                        .zoomSystemFont(size: 22, weight: .semibold)
                        .foregroundStyle(style.accent)
                    Text("Choose a project folder to begin")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                }
                Text("Shoebox Checker inspects your project folders read-only to spot older releases, leftover staging builds, and rebuildable caches while leaving your final drafts and Git-tracked files untouched.")
                    .font(style.bodyFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ThemeButton(
                    title: "Add Project Folder…",
                    systemImage: "folder.badge.plus",
                    isPrimary: true,
                    help: "Pick a folder for a read-only Shoebox scan"
                ) {
                    store.addFolderViaPanel()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyCleanState: some View {
        ThemePanel(padding: 24) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .zoomSystemFont(size: 24)
                    .foregroundStyle(style.positive)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Everything looks tidy")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Text("No superseded releases, leftover temporary builds, or rebuildable caches were found in your watched folders.")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var unavailableRootsPanel: some View {
        ThemePanel(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "externaldrive.badge.exclamationmark")
                        .zoomSystemFont(size: 14, weight: .semibold)
                        .foregroundStyle(style.caution)
                    Text("Some watched folders are currently unavailable")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                }
                ForEach(store.report.unavailableRoots) { root in
                    Text("• \(root.path.lastPathComponent): \(root.reason)")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func completedMoveBanner(_ result: ShoeboxMoveResult) -> some View {
        ThemePanel(padding: 14) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: result.movedCount > 0 ? "checkmark.circle.fill" : "info.circle.fill")
                    .zoomSystemFont(size: 18)
                    .foregroundStyle(result.movedCount > 0 ? style.positive : style.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.summaryMessage)
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    if result.newDanglingSymlinksDetected == 0 {
                        Text("Verified zero newly broken symbolic links. Everything moved stays recoverable in same-volume Trash.")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    } else {
                        Text("Warning: \(result.newDanglingSymlinksDetected) newly dangling link(s) detected — open the recovery journal to review.")
                            .font(style.smallFont)
                            .foregroundStyle(style.caution)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    if result.journalPath != nil {
                        ThemeButton(title: "Open Journal", systemImage: "doc.text") {
                            store.openRecoveryJournal()
                        }
                    }
                    if result.trashBucketPath != nil {
                        ThemeButton(title: "Reveal in Trash", systemImage: "trash") {
                            store.revealTrashBucket()
                        }
                    }
                }
            }
        }
    }

    private func noticeBanner(title: String, message: String, isError: Bool) -> some View {
        ThemePanel(padding: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isError ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .zoomSystemFont(size: 16)
                    .foregroundStyle(isError ? Color.red : style.caution)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Text(message)
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
        }
    }

    private func color(for disposition: ShoeboxDisposition) -> Color {
        switch disposition {
        case .safeCandidate: return style.positive
        case .needsReview: return style.caution
        case .protected: return style.accent
        case .insufficientEvidence: return style.secondaryText
        }
    }
}

/// Lightweight wrapping layout so folder pills and filter chips never clip at narrow widths.
private struct FlowWrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 640
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}
