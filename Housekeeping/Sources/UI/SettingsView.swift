// Housekeeping — SettingsView (Burgundy Liquid Glass Two-Sheet Design)
//
// Matches Housekeeper's main window chrome instead of stock macOS grouped gray
// Form cards. Every existing binding, permission probe, helper action, model
// control, update exception, and About link is preserved intact.

import SwiftUI
import AppKit

struct SettingsView: View {
    enum SectionTab: String, CaseIterable, Identifiable {
        case general = "General"
        case menuBar = "Menu Bar"
        case safety = "Permissions & Safety"
        case updatesAndAI = "Updates & AI"
        case about = "About"

        var id: String { rawValue }

        var subtitle: String {
            switch self {
            case .general: return "Appearance, text zoom, Dock visibility, and login behavior"
            case .menuBar: return "Panel size, glass opacity, presets, visible boxes, and floating chat"
            case .safety: return "Full Disk Access, one-time helper, scan scope, and Quarantine safety net"
            case .updatesAndAI: return "This Mac's compatibility, ignored updates, and Housekeeper chat model"
            case .about: return "Version, source updates, and companion apps"
            }
        }

        var icon: String {
            switch self {
            case .general: return "paintpalette.fill"
            case .menuBar: return "menubar.rectangle"
            case .safety: return "checkmark.shield.fill"
            case .updatesAndAI: return "cpu.fill"
            case .about: return "sparkles"
            }
        }

        var accent: Color {
            switch self {
            case .general: return HousekeepingInk.redLifted
            case .menuBar: return Color(red: 0.98, green: 0.76, blue: 0.40)
            case .safety: return Color(red: 0.42, green: 0.84, blue: 0.62)
            case .updatesAndAI: return Color(red: 0.78, green: 0.62, blue: 0.99)
            case .about: return Color(red: 0.45, green: 0.78, blue: 0.98)
            }
        }
    }

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var loginItem = LoginItem.shared
    @ObservedObject private var helper = PrivilegedHelper.shared
    @ObservedObject private var menuBarPrefs = MenuBarPreferences.shared
    @AppStorage(MenuBarPanel.menuBarSizeDefaultsKey) private var menuBarSizeRaw = MenuBarPanel.MenuBarSize.standard.rawValue
    @State private var activeTab: SectionTab = .general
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
        ZStack {
            HousekeepingBackdrop(style: style)
                .ignoresSafeArea()

            HStack(spacing: 12) {
                sidebarRail
                detailSheet
            }
            .padding(12)
        }
        .background(SettingsWindowChrome().frame(width: 0, height: 0))
        .frame(minWidth: 760, idealWidth: 800, maxWidth: 920, minHeight: 560, idealHeight: 600, maxHeight: 740)
        .onAppear {
            loginItem.refresh()
            hasFullDiskAccess = PermissionProbe.hasFullDiskAccess()
            helper.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = PermissionProbe.hasFullDiskAccess()
            helper.refresh()
        }
    }

    // MARK: - Left Burgundy Glass Rail

    private var sidebarRail: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Settings")
                        .zoomSystemFont(size: 16, weight: .bold)
                        .foregroundStyle(style.text)
                    Text("Housekeeper \(AppState.currentVersion.isEmpty ? "" : AppState.currentVersion)")
                        .zoomSystemFont(size: 11)
                        .foregroundStyle(style.secondaryText)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 26)
            .padding(.bottom, 10)

            ForEach(SectionTab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    HousekeepingFeedback.press()
                    withAnimation(.easeOut(duration: 0.16)) {
                        activeTab = tab
                    }
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: tab.icon)
                            .zoomSystemFont(size: 13, weight: .semibold)
                            .foregroundStyle(isSelected ? tab.accent : tab.accent.opacity(0.72))
                            .frame(width: 18)
                        Text(tab.rawValue)
                            .zoomSystemFont(size: 13, weight: isSelected ? .semibold : .medium)
                            .foregroundStyle(isSelected ? style.text : style.secondaryText)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(isSelected ? tab.accent.opacity(0.18) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(isSelected ? tab.accent.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)

            BenignMonsterWatermark(
                height: 9,
                fontSize: 8.5,
                text: "Made by Morad",
                opacity: 0.34
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
        .padding(.horizontal, 8)
        .frame(width: 204)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(style.groupingBackground.opacity(0.72))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(style.border, lineWidth: 1)
                )
        )
    }

    // MARK: - Right Detail Sheet

    private var detailSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(activeTab.accent.opacity(0.18))
                        .frame(width: 34, height: 34)
                    Image(systemName: activeTab.icon)
                        .zoomSystemFont(size: 16, weight: .semibold)
                        .foregroundStyle(activeTab.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(activeTab.rawValue)
                        .zoomSystemFont(size: 19, weight: .bold)
                        .foregroundStyle(style.text)
                    Text(activeTab.subtitle)
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                }
                Spacer()
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle()
                .fill(activeTab.accent.opacity(0.24))
                .frame(height: 1)
                .padding(.horizontal, 22)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    switch activeTab {
                    case .general: generalTab
                    case .menuBar: menuBarTab
                    case .safety: safetyTab
                    case .updatesAndAI: updatesAndAITab
                    case .about: aboutTab
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(style.groupingBackground.opacity(0.55))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(style.border, lineWidth: 1)
                )
        )
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(title: "Appearance", accent: activeTab.accent) {
                HStack(spacing: 12) {
                    Text("Theme")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Spacer()
                    glassSegmented(
                        options: [("system", "System"), ("light", "Light"), ("dark", "Dark")],
                        selection: $appearance,
                        accent: activeTab.accent
                    )
                }

                Text(themeDescription)
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                cardDivider

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Text Size (⌘+ / ⌘-)")
                            .font(style.labelFont)
                            .foregroundStyle(style.text)
                        Text("Scale text smoothly across every screen and popover.")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        ThemeButton(title: "Smaller", isEnabled: textZoomStep > -2) {
                            textZoomStep = max(-2, textZoomStep - 1)
                        }
                        ThemeButton(title: "Reset", isEnabled: textZoomStep != 0) {
                            textZoomStep = 0
                        }
                        ThemeButton(title: "Bigger", isEnabled: textZoomStep < 4) {
                            textZoomStep = min(4, textZoomStep + 1)
                        }
                    }
                }
            }

            card(title: "Startup & Dock", accent: activeTab.accent) {
                settingToggle(
                    title: "Show in Dock",
                    detail: showInDock
                        ? "Housekeeper appears in the Dock and the menu bar."
                        : "Housekeeper stays in the menu bar. Click the octopus to open the window or quit. Hidden from Dock, Dock Recents, and Command-Tab.",
                    isOn: $showInDock
                )
                .onChange(of: showInDock) { value in
                    DockVisibility.apply(showInDock: value)
                }

                cardDivider

                settingToggle(
                    title: "Open in menu bar only at login",
                    detail: startInMenuBarAtLogin
                        ? "When your Mac restarts or you log in, Housekeeper starts quietly in the menu bar without opening its main window."
                        : "Housekeeper opens its main window automatically when launched at login.",
                    isOn: $startInMenuBarAtLogin
                )

                cardDivider

                settingToggle(
                    title: "Pop up Menu Bar approval when macOS blocks a downloaded app",
                    detail: "Adds a menu bar badge and pops up a 1-click Approve & Open card when an app carries a macOS download flag.",
                    isOn: $autoPopupBlockedApps
                )

                cardDivider

                settingToggle(
                    title: "Open Housekeeper when I log in",
                    detail: loginItem.enabled
                        ? "The octopus will be in the menu bar after you log in, so the house is watched before you open anything."
                        : "Housekeeper waits until you open it. Unchecked means nothing runs at login.",
                    isOn: Binding(
                        get: { loginItem.enabled },
                        set: { loginItem.setEnabled($0) }
                    )
                )

                if loginItem.needsApproval {
                    HStack(spacing: 10) {
                        Text("macOS is holding the request until you allow it in Login Items.")
                            .font(style.smallFont)
                            .foregroundStyle(style.caution)
                        Spacer()
                        ThemeButton(title: "Open Login Items") { loginItem.openSystemSettings() }
                    }
                }

                if let problem = loginItem.problem {
                    Text(problem)
                        .font(style.smallFont)
                        .foregroundStyle(HousekeepingInk.negative)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Tab 2: Menu Bar

    private var menuBarTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(title: "Popover Style & Size", accent: activeTab.accent) {
                HStack(spacing: 12) {
                    Text("Panel Size")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Spacer()
                    glassSegmented(
                        options: MenuBarPanel.MenuBarSize.allCases.map { ($0.rawValue, $0.title) },
                        selection: $menuBarSizeRaw,
                        accent: activeTab.accent
                    )
                }

                cardDivider

                HStack(spacing: 12) {
                    Text("Glass Opacity")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Slider(value: $menuBarPrefs.cardOpacity, in: 0.50...0.96)
                        .tint(activeTab.accent)
                    Text("\(Int((menuBarPrefs.cardOpacity * 100).rounded()))%")
                        .zoomSystemFont(size: 12, weight: .semibold, design: .monospaced)
                        .foregroundStyle(style.secondaryText)
                        .frame(width: 44, alignment: .trailing)
                }

                cardDivider

                HStack(spacing: 8) {
                    Text("Presets")
                        .font(style.labelFont)
                        .foregroundStyle(style.text)
                    Spacer()
                    ForEach(MenuBarPreset.allCases) { preset in
                        ThemeButton(
                            title: preset.title,
                            isPrimary: menuBarPrefs.activePreset == preset
                        ) {
                            menuBarPrefs.applyPreset(preset)
                        }
                    }
                    ThemeButton(title: "Reset") {
                        menuBarPrefs.resetDefaults()
                    }
                }
            }

            card(title: "Visible Boxes", accent: activeTab.accent) {
                ForEach(Array(MenuBarBox.allCases.enumerated()), id: \.element.id) { index, box in
                    if index > 0 { cardDivider }
                    Toggle(isOn: menuBarPrefs.binding(for: box)) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: box.icon)
                                .zoomSystemFont(size: 13, weight: .semibold)
                                .foregroundStyle(activeTab.accent)
                                .frame(width: 18)
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(box.title)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text(box.subtitle)
                                    .font(style.smallFont)
                                    .foregroundStyle(style.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .toggleStyle(.switch)
                    .tint(HousekeepingInk.redLifted)
                }
            }

            card(title: "Floating Chat Window", accent: activeTab.accent) {
                HStack(spacing: 12) {
                    Text("Housekeeper Chat can also float in its own draggable window that stays open until you click ×.")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    ThemeButton(title: "Open Floating Chat", systemImage: "macwindow.badge.plus", isPrimary: true) {
                        FloatingChatController.shared.open()
                    }
                }
            }
        }
    }

    // MARK: - Tab 3: Permissions & Safety

    private var safetyTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(title: "Permissions", accent: activeTab.accent) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: hasFullDiskAccess ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .zoomSystemFont(size: 18)
                        .foregroundStyle(hasFullDiskAccess ? style.positive : style.caution)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(hasFullDiskAccess ? "Full Disk Access granted" : "Full Disk Access not granted yet")
                            .font(style.labelFont)
                            .foregroundStyle(style.text)
                        Text(hasFullDiskAccess
                             ? "Housekeeper can read Trash and app folders in one pass without nagging you folder by folder."
                             : "Without Full Disk Access, Housekeeper cannot read Trash and macOS may interrupt scans folder by folder.")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        ThemeButton(title: "Guided Setup…") {
                            WindowOpener.shared.withWindow {
                                NotificationCenter.default.post(name: .housekeepingOpenPermissionsSetup, object: nil)
                            }
                        }
                        ThemeButton(title: "Open Full Disk Access", isPrimary: !hasFullDiskAccess, isEnabled: !hasFullDiskAccess) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }

                cardDivider

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: helper.isAvailable ? "checkmark.shield.fill" : "key.horizontal.fill")
                        .zoomSystemFont(size: 18)
                        .foregroundStyle(helper.isAvailable ? style.positive : style.secondaryText)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(helper.isAvailable ? "One-time helper installed" : "One-time helper not installed")
                            .font(style.labelFont)
                            .foregroundStyle(style.text)
                        Text(helper.isAvailable
                             ? "Stopping root VPN services, removing VPN profiles, and resetting the network no longer open a password dialog."
                             : "Without it, every privileged action asks for your administrator password again. Installing it once removes those prompts.")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if helper.isAvailable {
                        HStack(spacing: 8) {
                            if helper.needsAssociationRepair {
                                ThemeButton(title: installingHelper ? "Merging…" : "Merge Duplicate", isPrimary: true, isEnabled: !installingHelper) {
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
                            }
                            ThemeButton(title: installingHelper ? "Removing…" : "Remove Helper", isEnabled: !installingHelper) {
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
                        }
                    } else {
                        ThemeButton(title: installingHelper ? "Installing…" : "Set Up Once", isPrimary: true, isEnabled: !installingHelper) {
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
                    }
                }

                if let helperNotice {
                    Text(helperNotice)
                        .font(style.smallFont)
                        .foregroundStyle(style.text)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("Housekeeper is signed with a stable certificate, so a Full Disk Access grant survives updates instead of silently dropping on each new build.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            card(title: "Scanning & Cleaning Safety", accent: activeTab.accent) {
                settingToggle(
                    title: "Also look in folders that belong to no app",
                    detail: appState.deepSweep
                        ? "On. Checks known app folders plus unowned folders where missing space often hides. Takes about a minute longer."
                        : "Off. Checks only known app folders for faster scans.",
                    isOn: Binding(
                        get: { appState.deepSweep },
                        set: { appState.setDeepSweep($0) }
                    )
                )

                cardDivider

                settingToggle(
                    title: "Use Quarantine Safety Net instead of macOS Trash",
                    detail: quarantineModeEnabled
                        ? "On. Clean Up and Uninstall Apps hold removed files inside ~/Housekeeper Quarantine first, with 1-click Restore."
                        : "Off (default). Items go straight to macOS Trash — simple and immediate.",
                    isOn: $quarantineModeEnabled
                )

                cardDivider

                safetyLine("Housekeeper never ticks anything without you. Personal documents, Apple containers, and AI models stay protected in both modes.", icon: "checkmark.shield")
                safetyLine("Anything Housekeeper cannot prove is replaceable is locked, with the reason stated.", icon: "lock.fill")
            }

            card(title: "Where Quarantine Lives", accent: activeTab.accent) {
                Text(CleanupEngine().quarantineURL.path)
                    .zoomSystemFont(size: 12, design: .monospaced)
                    .foregroundStyle(style.text)
                    .textSelection(.enabled)
                Text(CleanupEngine().quarantineExists
                     ? "A normal folder in plain sight at the top of your home folder. Files can be dragged back out by hand, without Housekeeper."
                     : "Not created yet because nothing has been quarantined. It sits at the top of your home folder in plain sight when used.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    ThemeButton(title: "Show Me the Folder", systemImage: "folder") {
                        CleanupEngine().revealQuarantine()
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: Updates & AI

    private var updatesAndAITab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(title: "This Mac & Compatibility", accent: activeTab.accent) {
                infoRow("Chip", HardwareProfile.displayLabel, monospaced: true)
                cardDivider
                infoRow("Homebrew Folder", "\(HardwareProfile.preferredHomebrewPrefix)/bin", monospaced: true)
                cardDivider
                infoRow("Bundled Media Runtime", HardwareProfile.bundledUniversalBinPath != nil ? "Universal (Intel + Apple Silicon)" : "Not found")
                Text(HardwareProfile.isIntel
                     ? "Running natively in Intel mode. Only Apple Intelligence and MLX are Apple-Silicon-only."
                     : "Running natively on Apple Silicon with Metal GPU acceleration for local models and universal bundled runtimes.")
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            card(title: "Ignored Updates", accent: activeTab.accent) {
                if let note = appState.updateExceptionNote {
                    Text(note)
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if appState.updateExceptionEntries.isEmpty {
                    Text("Nothing yet. Every application and package Housekeeper finds will be offered in Update Apps.")
                        .font(style.smallFont)
                        .foregroundStyle(style.secondaryText)
                } else {
                    ForEach(appState.updateExceptionEntries) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(style.labelFont)
                                    .foregroundStyle(style.text)
                                Text(entry.displayKey)
                                    .zoomSystemFont(size: 11, design: .monospaced)
                                    .foregroundStyle(style.secondaryText)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            ThemeButton(title: "Offer Again") {
                                appState.offerUpdateAgain(key: entry.key)
                            }
                        }
                    }
                    HStack {
                        Spacer()
                        ThemeButton(title: "Offer Everything Again") {
                            appState.offerAllUpdatesAgain()
                        }
                    }
                }
            }

            card(title: "Housekeeper Chat Model", accent: activeTab.accent) {
                HousekeeperModelControls(showsDownloadsInline: true)
                HStack {
                    Spacer()
                    AskHousekeeperButton(
                        topic: housekeeperTopic,
                        title: "Ask About Housekeeper"
                    )
                }
            }
        }
    }

    // MARK: - Tab 5: About

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card(title: "Housekeeper", accent: activeTab.accent) {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Housekeeper")
                            .zoomSystemFont(size: 19, weight: .bold)
                            .foregroundStyle(style.text)
                        Text("Find storage, explain it, and move nothing without you.")
                            .font(style.smallFont)
                            .foregroundStyle(style.secondaryText)
                        BenignMonsterWatermark(
                            height: 9.5,
                            fontSize: 9.5,
                            text: "Made by Morad · Benign Monster",
                            opacity: 0.45
                        )
                    }
                    Spacer()
                }

                cardDivider
                infoRow("Version", AppState.currentVersion.isEmpty ? "Unknown" : AppState.currentVersion)
                cardDivider
                updateRow
                cardDivider
                infoRow("Apps Recognized", "\(RuleEngine.shared.applications.count)")
                cardDivider
                infoRow("Studio", "Benign Monster")
                cardDivider
                infoRow("Author", "Made by Morad")
            }

            card(title: "More Apps by Morad", accent: activeTab.accent) {
                appLink("Housekeeper Mini — Android & Meta Quest", "https://github.com/aghamorad/Housekeeper-Mini")
                cardDivider
                appLink("Bookbind — macOS & Web", "https://github.com/aghamorad/bookbind")
                cardDivider
                appLink("RouteSweep — macOS", "https://github.com/aghamorad/routesweep")
                cardDivider
                appLink("MediaDock9 — macOS", "https://github.com/aghamorad/MediaDock9")
                cardDivider
                appLink("Virastar — Web, macOS & iOS", "https://github.com/aghamorad/virastar")
                cardDivider
                appLink("Jeopardy (Iranian Edition) — Web, macOS, iOS & Android", "https://github.com/aghamorad/jeopardy-iranian-edition")
            }
        }
    }

    // MARK: - Shared Liquid Glass Building Blocks

    private func card<Content: View>(
        title: String,
        accent: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accent.opacity(0.9))
                    .frame(width: 6, height: 6)
                Text(title)
                    .zoomSystemFont(size: 12, weight: .semibold)
                    .foregroundStyle(style.secondaryText)
            }
            .padding(.horizontal, 4)

            ThemePanel(padding: 15) {
                VStack(alignment: .leading, spacing: 11) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(style.border.opacity(0.65))
            .frame(height: 1)
    }

    private func settingToggle(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(style.labelFont)
                    .foregroundStyle(style.text)
                Text(detail)
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, 10)
        }
        .toggleStyle(.switch)
        .tint(HousekeepingInk.redLifted)
    }

    private func glassSegmented(
        options: [(String, String)],
        selection: Binding<String>,
        accent: Color
    ) -> some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { value, label in
                let isSelected = selection.wrappedValue == value
                Button {
                    HousekeepingFeedback.press()
                    withAnimation(.easeOut(duration: 0.14)) {
                        selection.wrappedValue = value
                    }
                } label: {
                    Text(label)
                        .zoomSystemFont(size: 12, weight: isSelected ? .semibold : .medium)
                        .foregroundStyle(isSelected ? style.text : style.secondaryText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(isSelected ? accent.opacity(0.28) : Color.clear)
                        )
                        .overlay(
                            Capsule()
                                .stroke(isSelected ? accent.opacity(0.55) : Color.clear, lineWidth: 1)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(style.groupingBackground.opacity(0.9)))
        .overlay(Capsule().stroke(style.border, lineWidth: 1))
    }

    private func infoRow(_ label: String, _ value: String, monospaced: Bool = false) -> some View {
        HStack {
            Text(label)
                .font(style.labelFont)
                .foregroundStyle(style.secondaryText)
            Spacer()
            Text(value)
                .zoomSystemFont(size: 12.5, weight: .medium, design: monospaced ? .monospaced : .default)
                .foregroundStyle(style.text)
                .textSelection(.enabled)
        }
    }

    private func appLink(_ title: String, _ urlString: String) -> some View {
        Link(destination: URL(string: urlString)!) {
            HStack {
                Text(title)
                    .font(style.labelFont)
                    .foregroundStyle(style.text)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .zoomSystemFont(size: 11, weight: .semibold)
                    .foregroundStyle(activeTab.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var updateRow: some View {
        switch appState.selfUpdateState {
        case .idle, .checking:
            infoRow("Source", "Asking the repository…")
        case .upToDate(let report):
            infoRow("Source", SelfUpdateView.behindSentence(report))
        case .available(let report):
            HStack {
                Text("Source")
                    .font(style.labelFont)
                    .foregroundStyle(style.secondaryText)
                Spacer()
                ThemeButton(title: SelfUpdateView.behindSentence(report), isPrimary: true) {
                    WindowOpener.shared.withWindow { appState.showSelfUpdate = true }
                }
            }
        case .unknown(let reason, _):
            HStack {
                Text("Source")
                    .font(style.labelFont)
                    .foregroundStyle(style.secondaryText)
                Spacer()
                Text(reason)
                    .font(style.smallFont)
                    .foregroundStyle(style.secondaryText)
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private func safetyLine(_ text: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .zoomSystemFont(size: 12, weight: .semibold)
                .foregroundStyle(activeTab.accent)
                .frame(width: 16)
                .padding(.top, 2)
            Text(text)
                .font(style.smallFont)
                .foregroundStyle(style.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var housekeeperTopic: HousekeeperTopic {
        var facts: [String] = []
        facts.append("These are Housekeeping's settings. Model downloads and removals change only Housekeeping's managed model files after the reader chooses those actions. Other settings control the app's appearance and behavior; they do not clean personal files.")
        facts.append("Theme: \(appState.currentTheme.displayName). \(themeDescription)")
        facts.append(appState.deepSweep
                     ? "It also looks in the folders that belong to no app, not just the folders it knows an app owns. That is usually where the missing space is, and it is why a scan takes about a minute longer. Anything found that way is only listed: you tick it, then confirm once."
                     : "It only looks in the folders it knows an app owns. Everything else is left alone, so a scan stays quick — and space inside those other folders will not appear in the results.")
        facts.append("The safety promises are: Housekeeping never ticks anything on the reader's behalf; cleaning moves items into Quarantine and deletes nothing, and everything moved can be put back; and anything it cannot prove is replaceable is shown but locked, with the reason stated.")
        facts.append("Quarantine is at \(CleanupEngine().quarantineURL.path), a normal folder in plain sight at the top of your home folder\(CleanupEngine().quarantineExists ? "" : " — it does not exist yet because nothing has been quarantined, and it is created the first time something is")")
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
        "Follow your Mac’s appearance or choose Light or Dark here. Housekeeper uses the burgundy Liquid Glass theme with a grouped sidebar and readable tables."
    }
}

/// Makes the system-opened Settings window wear the same transparent, edge-to-edge
/// floating-sheet titlebar as Housekeeper's main window.
private struct SettingsWindowChrome: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { [weak view] in
            guard let window = view?.window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            // Keep titlebar dragging native without triggering AppKit's whole-tree
            // `_resetDragMargins` SwiftUI hit-test walk on every redraw.
            window.isMovableByWindowBackground = false
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
