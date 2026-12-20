// Housekeeping — SettingsView

import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var loginItem = LoginItem.shared
    @ObservedObject private var helper = PrivilegedHelper.shared
    @ObservedObject private var menuBarPrefs = MenuBarPreferences.shared
    @AppStorage(MenuBarPanel.menuBarSizeDefaultsKey) private var menuBarSizeRaw = MenuBarPanel.MenuBarSize.standard.rawValue
    @State private var helperNotice: String?
    @State private var installingHelper = false
    @State private var hasFullDiskAccess = PermissionProbe.hasFullDiskAccess()
    @Environment(\.uiStyle) private var style
    @AppStorage("housekeeping.appearance") private var appearance = "system"
    @AppStorage("housekeeping.textZoomStep") private var textZoomStep = 0
    @AppStorage("housekeeping.showInDock") private var showInDock = true
    @AppStorage("housekeeping.startInMenuBarAtLogin") private var startInMenuBarAtLogin = true
    @AppStorage(BlockedAppWatcher.autoPopupKey) private var autoPopupBlockedApps = true
    @AppStorage(CleanupModeSettings.quarantineModeKey) private var quarantineModeEnabled = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: Binding(
                    get: { appState.currentTheme },
                    set: { appState.setTheme($0) }
                )) {
                    ForEach(AppState.Theme.allCases) { theme in
                        Text(theme.displayName).tag(theme)
                    }
                }
                .pickerStyle(.segmented)

                if !style.isRetro {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }.pickerStyle(.segmented)
                }

                Text(themeDescription)
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Text("Text Size (⌘+ / ⌘-)")
                    Spacer()
                    Button("Smaller") { textZoomStep = max(-2, textZoomStep - 1) }
                        .disabled(textZoomStep <= -2)
                    Button("Reset") { textZoomStep = 0 }
                        .disabled(textZoomStep == 0)
                    Button("Bigger") { textZoomStep = min(4, textZoomStep + 1) }
                        .disabled(textZoomStep >= 4)
                }
            }

            Section("Startup") {
                Toggle("Show in Dock", isOn: $showInDock)
                    .onChange(of: showInDock) { value in
                        DockVisibility.apply(showInDock: value)
                    }

                Text(showInDock
                     ? "Housekeeper appears in the Dock and the menu bar."
                     : "Housekeeper stays in the menu bar. Click the octopus to open the window or quit. It is hidden from the Dock, Dock Recents, and Command-Tab.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Open in menu bar only at login", isOn: $startInMenuBarAtLogin)

                Text(startInMenuBarAtLogin
                     ? "When your Mac restarts or you log in, Housekeeper starts quietly in the menu bar without opening its main window."
                     : "Housekeeper opens its main window automatically when launched at login.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Pop up Menu Bar approval when macOS blocks a downloaded app", isOn: $autoPopupBlockedApps)

                Text("When you try to open an app with a macOS internet download flag, Housekeeper adds a menu bar badge and pops up a 1-click Approve & Open card.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Open Housekeeper when I log in", isOn: Binding(
                    get: { loginItem.enabled },
                    set: { loginItem.setEnabled($0) }
                ))

                Text(loginItem.enabled
                     ? "The octopus will be in the menu bar after you log in, so the house is being watched before you open anything."
                     : "Housekeeper waits until you open it. Unchecked here means nothing runs at login.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                if loginItem.needsApproval {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("macOS is holding the request until you allow it in Login Items.")
                            .font(.callout)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Open Login Items") { loginItem.openSystemSettings() }
                    }
                }

                if let problem = loginItem.problem {
                    Text(problem)
                        .font(.callout)
                        .foregroundStyle(HousekeepingInk.negative)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Menu Bar") {
                Picker("Panel Size", selection: $menuBarSizeRaw) {
                    ForEach(MenuBarPanel.MenuBarSize.allCases) { size in
                        Text(size.title).tag(size.rawValue)
                    }
                }
                .pickerStyle(.segmented)

                HStack(spacing: 8) {
                    Text("Presets")
                        .font(.callout)
                        .foregroundStyle(style.secondaryText)
                    ForEach(MenuBarPreset.allCases) { preset in
                        Button(preset.title) {
                            menuBarPrefs.applyPreset(preset)
                        }
                        .buttonStyle(.bordered)
                        .tint(menuBarPrefs.activePreset == preset ? HousekeepingInk.redLifted : nil)
                    }
                    Spacer()
                    Button("Reset") {
                        menuBarPrefs.resetDefaults()
                    }
                }

                ForEach(MenuBarBox.allCases) { box in
                    Toggle(isOn: menuBarPrefs.binding(for: box)) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: box.icon)
                                .foregroundStyle(HousekeepingInk.redLifted)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(box.title)
                                Text(box.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(style.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                HStack {
                    Text("Housekeeper Chat can also float in its own draggable window that stays open until you click ×.")
                        .font(.callout)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Open Floating Chat") {
                        FloatingChatController.shared.open()
                    }
                }
            }

            Section("Permissions") {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .foregroundStyle(hasFullDiskAccess ? .green : .orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hasFullDiskAccess ? "Full Disk Access granted" : "Full Disk Access not granted yet")
                            .font(.headline)
                        Text(hasFullDiskAccess
                             ? "Housekeeper can read Trash and app folders in one pass without nagging you folder by folder."
                             : "Without Full Disk Access, Housekeeper cannot read Trash and macOS may interrupt scans folder by folder.")
                            .font(.callout)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Button("Guided Setup…") {
                            WindowOpener.shared.withWindow {
                                NotificationCenter.default.post(name: .housekeepingOpenPermissionsSetup, object: nil)
                            }
                        }
                        Button("Open Full Disk Access") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(hasFullDiskAccess)
                    }
                }

                Divider()

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: helper.isAvailable ? "checkmark.shield.fill" : "key.horizontal.fill")
                        .foregroundStyle(helper.isAvailable ? .green : style.secondaryText)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(helper.isAvailable ? "One-time helper installed" : "One-time helper not installed")
                            .font(.headline)
                        Text(helper.isAvailable
                             ? "Stopping root VPN services, removing VPN profiles and resetting the network no longer open a password dialog."
                             : "Without it, every privileged action asks for your administrator password again. Installing it once removes those prompts.")
                            .font(.callout)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if helper.isAvailable {
                        HStack(spacing: 8) {
                            if helper.needsAssociationRepair {
                                Button(installingHelper ? "Merging…" : "Merge Duplicate Background Item") {
                                    installingHelper = true
                                    Task {
                                        do {
                                            try await helper.install()
                                            helperNotice = "Updated helper registration. macOS Login Items & Extensions now groups everything under one Housekeeper entry."
                                        } catch {
                                            helperNotice = error.localizedDescription
                                        }
                                        installingHelper = false
                                        helper.refresh()
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(installingHelper)
                            }
                            Button(installingHelper ? "Removing…" : "Remove Helper") {
                                installingHelper = true
                                Task {
                                    do {
                                        try await helper.uninstall()
                                        helperNotice = "The helper was removed. Privileged actions will ask for a password again."
                                    } catch {
                                        helperNotice = error.localizedDescription
                                    }
                                    installingHelper = false
                                    helper.refresh()
                                }
                            }
                            .disabled(installingHelper)
                        }
                    } else {
                        Button(installingHelper ? "Installing…" : "Set Up Once") {
                            installingHelper = true
                            Task {
                                do {
                                    try await helper.install()
                                    helperNotice = "Installed. This Mac will not ask for the administrator password for these actions again."
                                } catch {
                                    helperNotice = error.localizedDescription
                                }
                                installingHelper = false
                                helper.refresh()
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(installingHelper)
                    }
                }

                if let helperNotice {
                    Text(helperNotice)
                        .font(.callout)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Housekeeper is signed with a stable local certificate, so a Full Disk Access grant survives updates. Before this, every new build looked like a different app to macOS and the permission was silently dropped.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .onAppear {
                hasFullDiskAccess = PermissionProbe.hasFullDiskAccess()
                helper.refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                hasFullDiskAccess = PermissionProbe.hasFullDiskAccess()
                helper.refresh()
            }

            Section("This Mac & Compatibility") {
                LabeledContent("Chip") {
                    Text(HardwareProfile.displayLabel)
                        .font(.callout.monospaced())
                }
                LabeledContent("Homebrew Folder") {
                    Text("\(HardwareProfile.preferredHomebrewPrefix)/bin")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                }
                LabeledContent("Bundled Media Runtime") {
                    Text(HardwareProfile.bundledUniversalBinPath != nil ? "Universal (Intel + Apple Silicon)" : "Not found")
                        .foregroundStyle(HardwareProfile.bundledUniversalBinPath != nil ? .green : .secondary)
                }
                Text(HardwareProfile.isIntel
                     ? "Housekeeper automatically runs in Intel mode: Clean Up, Space Lens, Uninstaller, Media Studio (with bundled FFmpeg), Bookbind Studio, Cloudflare Clean VPN, Route Sweep, Speed Test, DNS Switcher, Fan Control (SMC), and GGUF local chat all work natively. Only Apple Intelligence and MLX are Apple-Silicon-only."
                     : "Housekeeper runs natively on Apple Silicon with Metal GPU acceleration for local models and universal bundled runtimes.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Scanning") {
                Toggle("Also look in folders that belong to no app", isOn: Binding(
                    get: { appState.deepSweep },
                    set: { appState.setDeepSweep($0) }
                ))

                Text(appState.deepSweep
                     ? "On. Housekeeper checks the folders it knows an app owns, and also opens the folders that belong to no app — usually where missing space is hiding, because nothing else reports it. A scan takes about a minute longer. Anything found that way is only listed: you tick it, then confirm once."
                     : "Off. Housekeeper only checks the folders it knows an app owns, so a scan stays quick — but space inside other folders won't show up in the results.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Cleaning & Safety") {
                Toggle("Use Quarantine Safety Net instead of macOS Trash", isOn: $quarantineModeEnabled)

                Text(quarantineModeEnabled
                     ? "On. Clean Up and Uninstall Apps hold removed files inside ~/Housekeeper Quarantine first, with 1-click Restore and a sidebar entry."
                     : "Off (default). Clean Up and Uninstall Apps send items straight to macOS Trash — simple and immediate, with no extra Quarantine folder.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                safetyLine("Housekeeper never ticks anything without you. Personal documents, Apple containers, and AI models stay protected in both modes.", icon: "checkmark.shield")
                safetyLine("Anything Housekeeper cannot prove is replaceable is locked, with the reason stated.", icon: "lock.fill")
            }

            // Where the "ignore this one from now on" choice is undone. The choice
            // is made on the update screen, which is the right place for it, but a
            // decision with no way back is a trap — so the way back lives here,
            // with the other things that are about the whole app rather than one
            // screen, and it names every entry rather than offering a reset.
            Section("Updates you have told Housekeeper to leave alone") {
                if let note = appState.updateExceptionNote {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if appState.updateExceptionEntries.isEmpty {
                    Text("Nothing yet. Every application and package Housekeeper finds will be offered the next time you open Update Apps.")
                        .font(.callout)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(appState.updateExceptionEntries) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.callout)
                                Text(entry.displayKey)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(style.secondaryText)
                                    .textSelection(.enabled)
                            }
                            Spacer(minLength: 8)
                            Button("Offer Again") { appState.offerUpdateAgain(key: entry.key) }
                                .help("Put this back in the update list. Nothing is installed by doing this — it only stops Housekeeper from hiding it.")
                        }
                    }

                    Button("Offer Everything Again") { appState.offerAllUpdatesAgain() }
                        .help("Put every one of these back in the update list at once.")
                }
            }

            Section("Where quarantine lives") {
                Text(CleanupEngine().quarantineURL.path)
                    .font(.callout.monospaced())
                    .textSelection(.enabled)

                Text(CleanupEngine().quarantineExists
                     ? "That is the whole path. It is a normal folder at the top of your home folder, in plain sight — not hidden inside Library or an application support folder. Things can be dragged back out of it by hand, without Housekeeper."
                     : "That is where it will be. The folder does not exist yet because nothing has been quarantined; it is created the first time you clean something. It sits at the top of your home folder in plain sight — not hidden inside Library.")
                    .font(.callout)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Button("Show Me the Folder") { CleanupEngine().revealQuarantine() }
                    .help("Open Housekeeper's Quarantine in the Finder. It is an ordinary folder you can browse, and files can be dragged back out of it by hand without the app.")
            }

            Section("Housekeeper") {
                HousekeeperModelControls(showsDownloadsInline: true)

                AskHousekeeperButton(
                    topic: housekeeperTopic,
                    title: "Ask About Housekeeper"
                )
            }

            Section("About") {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Housekeeper")
                            .zoomSystemFont(size: 16, weight: .bold)
                        Text("Made by Morad · Benign Monster Works")
                            .zoomSystemFont(size: 12)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                LabeledContent("App", value: "Housekeeper")
                LabeledContent("Version", value: AppState.currentVersion.isEmpty ? "Unknown" : AppState.currentVersion)
                updateRow
                LabeledContent("Apps it knows", value: "\(RuleEngine.shared.applications.count)")
                LabeledContent("Purpose", value: "Find storage, explain it, and move nothing without you.")
                LabeledContent("Studio", value: "Benign Monster Works")
                LabeledContent("Author", value: "Made by Morad")
            }

            Section("More Apps by Morad") {
                Link("Housekeeper Mini — Android & Meta Quest", destination: URL(string: "https://github.com/aghamorad/Housekeeper-Mini")!)
                Link("Bookbind — macOS & Web", destination: URL(string: "https://github.com/aghamorad/bookbind")!)
                Link("RouteSweep — macOS", destination: URL(string: "https://github.com/aghamorad/routesweep")!)
                Link("MediaDock9 — macOS", destination: URL(string: "https://github.com/aghamorad/MediaDock9")!)
                Link("Virastar — Web, macOS & iOS", destination: URL(string: "https://github.com/aghamorad/virastar")!)
                Link("Jeopardy (Iranian Edition) — Web, macOS, iOS & Android", destination: URL(string: "https://github.com/aghamorad/jeopardy-iranian-edition")!)
            }
        }
        .formStyle(.grouped)
        // The grouped form draws the system's own panel behind its sections.
        // Left on, this window is grey cards on a red window; off, the surface
        // the rest of the app wears comes through.
        .scrollContentBackground(.hidden)
        .padding(20)
        .frame(width: 540, height: 640)
        .onAppear { loginItem.refresh() }
    }

    /// Four states, said four ways. "Could not check" is not "up to date", and a
    /// row that claimed the second while holding the first would be telling
    /// someone on an old copy to sit still.
    ///
    /// The button opens the update screen rather than starting anything. This
    /// window is not where a reader would expect their app to be replaced, and the
    /// screen says what replacing it involves before it offers to.
    @ViewBuilder
    private var updateRow: some View {
        switch appState.selfUpdateState {
        case .idle, .checking:
            LabeledContent("Source", value: "Asking the repository…")

        case .upToDate(let report):
            LabeledContent("Source") {
                Text(SelfUpdateView.behindSentence(report))
            }

        case .available(let report):
            LabeledContent("Source") {
                Button {
                    WindowOpener.shared.withWindow { appState.showSelfUpdate = true }
                } label: {
                    Text(SelfUpdateView.behindSentence(report))
                }
                .buttonStyle(.link)
            }

        case .unknown(let reason, _):
            LabeledContent("Source") {
                Text(reason)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func safetyLine(_ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(style.secondaryText)
                .frame(width: 16)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What the housekeeper is handed when it is opened from Settings. This screen
    /// is in a window of its own, so the button routes through `WindowOpener`
    /// rather than stepping a sheet aside — there is no sheet here to step aside.
    private var housekeeperTopic: HousekeeperTopic {
        var facts: [String] = []
        facts.append("These are Housekeeping's settings. Model downloads and removals change only Housekeeping's managed model files after the reader chooses those actions. Other settings control the app's appearance and behavior; they do not clean personal files.")
        facts.append("Theme: \(appState.currentTheme.displayName). \(themeDescription)")
        facts.append(appState.deepSweep
                     ? "It also looks in the folders that belong to no app, not just the folders it knows an app owns. That is usually where the missing space is, and it is why a scan takes about a minute longer. Anything found that way is only listed: you tick it, then confirm once."
                     : "It only looks in the folders it knows an app owns. Everything else is left alone, so a scan stays quick — and space inside those other folders will not appear in the results.")
        facts.append("The safety promises are: Housekeeping never ticks anything on the reader's behalf; cleaning moves items into Quarantine and deletes nothing, and everything moved can be put back; and anything it cannot prove is replaceable is shown but locked, with the reason stated.")
        facts.append("Quarantine is at \(CleanupEngine().quarantineURL.path), a normal folder in plain sight at the top of the home folder\(CleanupEngine().quarantineExists ? "" : " — it does not exist yet because nothing has been quarantined, and it is created the first time something is")")
        if appState.updateExceptionEntries.isEmpty {
            facts.append("Nothing has been told to leave alone in the update list, so every application and package found will be offered next time.")
        } else {
            facts.append("Told to leave alone in the update list: \(appState.updateExceptionEntries.count).")
            for entry in appState.updateExceptionEntries.prefix(15) {
                facts.append("- \(entry.name) — \(entry.displayKey)")
            }
            facts.append("“Offer Again” puts one back in the list. It installs nothing; it only stops Housekeeping from hiding it.")
        }
        facts.append("This is Housekeeping \(AppState.currentVersion.isEmpty ? "of unknown version" : AppState.currentVersion), and it knows \(RuleEngine.shared.applications.count) apps and tools by name.")

        return HousekeeperTopic(
            id: "settings",
            title: "Housekeeping's settings",
            label: appState.currentTheme.displayName,
            tone: .plain,
            facts: facts,
            opener: "What do these settings change, and what does Housekeeping never do?"
        )
    }

    private var themeDescription: String {
        switch appState.currentTheme {
        case .classic9:
            return "Platinum uses compact system type, beveled controls, gray panels, and a striped title bar. The same tools stay visible in a toolbar across the top of the window."
        case .liquidGlass:
            return "Modern keeps the burgundy palette with a grouped sidebar, readable tables, and restrained controls. Follow your Mac’s appearance or choose Light or Dark here."
        }
    }
}
