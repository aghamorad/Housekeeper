#!/usr/bin/env python3
"""Housekeeper (macOS) Harness & Drift Checker (stdlib-only)."""
from __future__ import annotations
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
ERRORS: list[str] = []
CHECKS: list[str] = []

def ok(m: str) -> None: CHECKS.append(f"[PASS] {m}")
def fail(m: str) -> None: ERRORS.append(f"[FAIL] {m}")
def read(rel: str) -> str:
    p = ROOT / rel
    if not p.exists(): fail(f"Missing {rel}"); return ""
    return p.read_text(encoding="utf-8")

plist = read("Housekeeping/Info.plist")
mv = re.search(r"<key>CFBundleShortVersionString</key>\s*<string>([^<]+)</string>", plist)
mb = re.search(r"<key>CFBundleVersion</key>\s*<string>([^<]+)</string>", plist)
if mv and mb: ok(f"Info.plist version {mv.group(1)} (build {mb.group(1)})")
else: fail("Info.plist missing version/build")

swift_files = list((ROOT / "Housekeeping/Sources").rglob("*.swift"))
banned = [
    (r"codesign.*--force", "App re-signing banned"),
    (r"spctl.*master-disable", "Disabling Gatekeeper banned"),
    (r"NSApp\.applicationIconImage\s*=", "Runtime Dock icon override causes macOS 26 white box"),
    (r"rant-game", "Private RANT repo must never be linked"),
]
hits = []
for f in swift_files:
    txt = f.read_text(encoding="utf-8")
    for pat, why in banned:
        if re.search(pat, txt):
            hits.append(f"{f.relative_to(ROOT)}: {why}")
if hits:
    for h in hits: fail(h)
else: ok(f"Safety & Dock-icon invariants clean across {len(swift_files)} Swift files")

rm = read("Housekeeping/Sources/Routes/RouteModels.swift")
if 'if s.contains("disconnecting") { return .disconnecting }' not in rm:
    fail("RouteModels.swift missing TunnelState disconnecting-before-connecting guard")
else:
    ok("TunnelState disconnecting guard verified in RouteModels.swift")

# Route Sweep advanced-mode & narrow-window regressions (failure 010):
# the list collapsed to zero height and Advanced stayed grouped by city.
rv = read("Housekeeping/Sources/UI/RoutesView.swift")
rs = read("Housekeeping/Sources/Routes/RoutesModel.swift")
if "enum RouteSelectionPolicy" not in rm:
    fail("RouteModels.swift missing RouteSelectionPolicy (Advanced datacenter selection guard)")
else:
    ok("RouteSelectionPolicy verified in RouteModels.swift")
if "granularity = .datacenter" not in rs or "enterAdvancedMode" not in rs:
    fail("RoutesModel must switch Advanced to individual datacenters")
else:
    ok("Advanced mode opens on individual datacenters (RoutesModel)")
if "GeometryReader" not in rv or "isCompact = proxy.size.width < 860" not in rv:
    fail("RoutesView must switch to a compact single-pane layout below 860pt")
else:
    ok("Route Sweep compact single-pane layout verified (RoutesView)")
if "advancedSettings(compact:" not in rv or "The list is NOT in its own small scroll view" not in rv:
    fail("Route Sweep advanced list must live in the outer settings scroll view (never collapse to zero height)")
else:
    ok("Route Sweep advanced list uses the single outer scroll view")
if "iconOnly: compact" not in rv:
    fail("Route Sweep toolbar must collapse secondary buttons to icon-only capsules in narrow windows")
else:
    ok("Route Sweep toolbar icon-only collapse verified")

# Menu-bar-only activation & Dock Recents cleanup (failure 011)
ad = read("Housekeeping/Sources/AppDelegate.swift")
plist_all = read("Housekeeping/Info.plist")
dr = read("Housekeeping/Sources/Core/DockRecentsPolicy.swift")
st = read("HousekeepingTests/SafetyTests.swift")
if "<key>LSUIElement</key>\n\t<true/>" not in plist_all:
    fail("Info.plist must set LSUIElement so menu-bar-only launches never bounce into the Dock")
else:
    ok("LSUIElement present: Housekeeper starts without a Dock/Command-Tab presence")
if "DockRecentApps.removeHousekeeper()" not in ad or "recent-apps" not in ad:
    fail("DockVisibility must remove Housekeeper from the Dock's recent-apps list when Show in Dock is off")
else:
    ok("Dock Recents cleanup wired into DockVisibility")
if "enum DockRecentsPolicy" not in dr or "filteredRecentApps" not in dr or "DockRecentsPolicy.filteredRecentApps" not in st:
    fail("DockRecentsPolicy pure filter and its regression test are required")
else:
    ok("DockRecentsPolicy filter + regression test verified")

# Text zoom & hideable sidebar (failure 012)
tz = read("Housekeeping/Sources/Core/TextZoom.swift")
fixed_font_hits = []
for f in swift_files:
    if f.name == "TextZoom.swift":
        continue
    for i, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
        if ".font(.system(size:" in line and "content.font" not in line:
            fixed_font_hits.append(f"{f.relative_to(ROOT)}:{i}")
if "enum TextZoom" not in tz or "func zoomSystemFont" not in tz or "\.textZoomScale" not in tz:
    fail("TextZoom must expose the environment-driven zoom fonts")
elif "TextZoom.scale(for: 0) == 1" not in st:
    fail("SafetyTests must cover the text zoom scale")
elif fixed_font_hits:
    fail("Explicit fixed fonts bypass text zoom: " + ", ".join(fixed_font_hits[:5]))
else:
    ok("All explicit point-size fonts follow the app-wide text zoom")
if "housekeeper.sidebarHidden" not in read("Housekeeping/Sources/UI/ContentView.swift"):
    fail("ScreenChrome must support hiding the sidebar (housekeeper.sidebarHidden)")
elif "keyboardShortcut(\"s\", modifiers: [.command, .option])" not in read("Housekeeping/Sources/HousekeepingApp.swift"):
    fail("View menu must offer Show/Hide Sidebar with ⌥⌘S")
elif "case 24, 69:" not in ad:
    fail("Keyboard monitor must handle ⌘= / ⌘+ / ⌘-")
elif "event.keyCode == 29 || event.keyCode == 82" not in ad or "case 29, 82:" in ad:
    fail("Keyboard monitor must leave ⌘0 to Dashboard and only reset text size with ⌥⌘0")
else:
    ok("Hideable sidebar toggle + working ⌘+/- / ⌥⌘0 keyboard monitor verified (⌘0 stays Dashboard)")
_content_view = read("Housekeeping/Sources/UI/ContentView.swift")
if "@AppStorage(\"housekeeper.networkExpanded\")" not in _content_view or \
        "@AppStorage(\"housekeeper.sidebarMoreTools\")" not in _content_view:
    fail("Sidebar disclosures must keep the original preference keys so saved open/closed state survives updates")
elif "housekeeper.networkExpanded.v2" in _content_view or "housekeeper.sidebarMoreTools.v2" in _content_view:
    fail("Sidebar disclosures must not use reset .v2 keys")
elif "housekeeper.showAllToolsOnDeck.v2" not in read("Housekeeping/Sources/UI/OverviewView.swift"):
    fail("Dashboard utility list must default collapsed via v2 key")
elif 'DisclosureGroup("Network and system"' in _content_view or \
        'sidebarDisclosure("Network", accent:' not in _content_view or \
        'sidebarDisclosure("AI & Agents", accent:' not in _content_view or \
        'sidebarDisclosure("System", accent:' not in _content_view or \
        'sidebarDisclosure("More Tools", accent:' not in _content_view:
    fail("Sidebar must use separate color-coded sidebarDisclosure sections (Network, AI & Agents, System, More Tools), never DisclosureGroup")
elif "private func sidebarDisclosure" not in _content_view or \
        "contentShape(Rectangle())" not in _content_view:
    fail("sidebarDisclosure must make the whole row clickable")
else:
    ok("Sidebar groups: separate color-coded disclosures (Network, AI & Agents, System, More Tools) with hairline separators")

sce = read("Housekeeping/Sources/Cleanup/SafeCleanupEngine.swift")
if 'static let quarantineFolderName = "Housekeeper Quarantine"' not in sce:
    fail('SafeCleanupEngine.quarantineFolderName must stay "Housekeeper Quarantine"')
else:
    ok('Quarantine folder invariant verified ("Housekeeper Quarantine")')

allowed_legacy_q = {
    "Housekeeping/Sources/Cleanup/SafeCleanupEngine.swift",
    "Housekeeping/Sources/Cleaner/CleanerScanner.swift",
}
bad_q_hits = [
    str(f.relative_to(ROOT))
    for f in swift_files
    if str(f.relative_to(ROOT)) not in allowed_legacy_q
    and "Housekeeping Quarantine" in f.read_text(encoding="utf-8")
]
if bad_q_hits:
    fail(f'"Housekeeping Quarantine" string regression in: {", ".join(bad_q_hits)}')
else:
    ok('No stale "Housekeeping Quarantine" strings outside legacy migration/skip helpers')

notes = sorted((ROOT / "docs/failures").glob("*.md")) if (ROOT / "docs/failures").exists() else []
if len(notes) < 3: fail("Expected >= 3 failure memory notes in docs/failures/")
else: ok(f"Failure memory verified ({len(notes)} notes)")

# Memory accounting invariants (failure 005)
mb_src = read("Housekeeping/Sources/Core/MemoryBreakdown.swift")
if "external_page_count" in mb_src and "internal_page_count" in mb_src and "appBytes &+ wiredBytes &+ compressedBytes" in mb_src:
    ok("MemoryBreakdown matches Activity Monitor formula (excludes cached files from usedBytes)")
else:
    fail("MemoryBreakdown.swift missing Activity Monitor accounting formula")

mbp_src = read("Housekeeping/Sources/MenuBar/MenuBarPanel.swift")
ht_src = read("Housekeeping/Sources/Housekeeper/HousekeeperTopic.swift")
if "memoryUsed) / 1_000_000_000" in mbp_src or "memoryUsed) / 1_000_000_000" in ht_src:
    fail("Decimal 1_000_000_000 divisor regression on binary GiB memoryUsed")
else:
    ok("No decimal-vs-binary GiB mismatch on memoryUsed")

ba_src = read("Housekeeping/Sources/Network/BackgroundActivity.swift")
if "ri_phys_footprint" in ba_src:
    ok("BackgroundActivity uses ri_phys_footprint for Apple Silicon Metal/GPU memory")
else:
    fail("BackgroundActivity.swift regressed to RSS-only memory accounting")

lm_src = read("Housekeeping/Sources/Models/LocalModels.swift")
if "loadInOMLX(" in lm_src and "unloadFromOMLX(" in lm_src and "admin/api/models" in lm_src:
    ok("LocalModels wired to live oMLX.app admin API load/unload")
else:
    fail("LocalModels.swift missing live oMLX.app load/unload wiring")

su_eng = read("Housekeeping/Sources/SelfUpdate/SelfUpdateEngine.swift")
su_chk = read("Housekeeping/Sources/SelfUpdate/SelfUpdateCheck.swift")
su_view = read("Housekeeping/Sources/UI/SelfUpdateView.swift")
if "performReleaseInstall(" in su_eng and "parseExpectedSHA256(" in su_chk and "releases/latest" in su_chk:
    ok("True 1-click in-app binary Release self-updater (SHA-256 + detached swap) verified")
else:
    fail("SelfUpdate regressed to developer-only git rebuild or missing SHA-256 verification")

if 'title: "Close"' in su_view and ".onExitCommand" in su_view and "showSelfUpdate = false" in su_view:
    ok("SelfUpdateView includes Close button and Escape dismissal (never traps user)")
else:
    fail("SelfUpdateView missing Close button or Escape dismissal")

models_src = read("Housekeeping/Sources/Core/Models.swift")
app_del = read("Housekeeping/Sources/AppDelegate.swift")
sic_src = read("Housekeeping/Sources/MenuBar/StatusItemController.swift")
if "loginwindow" in models_src and "lsappinfo" in app_del and "didUpdateNotification" in sic_src:
    ok("Background login startup detects loginwindow ParentASN and suppresses initial window")
else:
    fail("Login background suppression missing loginwindow or didUpdateNotification guard")

cv_src = read("Housekeeping/Sources/UI/ContentView.swift")
sv_src = read("Housekeeping/Sources/UI/SettingsView.swift")
if "PermissionProbe" in models_src and "HousekeeperSetupSheet" in cv_src and "hasFullDiskAccess" in sv_src:
    ok("Guided one-time Permissions Setup and live Full Disk Access status verified")
else:
    fail("Missing PermissionProbe, HousekeeperSetupSheet, or live Full Disk Access status in Settings")

for key in ["NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription", "NSDownloadsFolderUsageDescription", "NSAppleEventsUsageDescription"]:
    if key not in plist:
        fail(f"Info.plist missing {key}")
if all(k in plist for k in ["NSDesktopFolderUsageDescription", "NSDocumentsFolderUsageDescription", "NSDownloadsFolderUsageDescription", "NSAppleEventsUsageDescription"]):
    ok("Info.plist macOS privacy usage descriptions present")

dh_eng = read("Housekeeping/Sources/Hardware/DriveHealthEngine.swift")
dh_view = read("Housekeeping/Sources/UI/DriveHealthView.swift")
baw_src = read("Housekeeping/Sources/AppRepair/BlockedAppWatcher.swift")
if "parseDiskutilInfoPlist(" in dh_eng and "parseSmartctlJSON(" in dh_eng and "DriveHealthEngine" in dh_view:
    ok("DriveHealthEngine & DriveHealthView SMART + USB telemetry verified")
else:
    fail("DriveHealthEngine or DriveHealthView missing SMART parsing")

if "isUnapprovedQuarantineAttribute(" in baw_src and "updateStatusItemIndicator(" in sic_src and "blockedAppBanner(" in mbp_src:
    ok("Menu bar BlockedAppWatcher badge and 1-click Approve & Open prompt verified")
else:
    fail("Missing BlockedAppWatcher, menu bar badge, or MenuBarPanel approval banner")

# Playbooks & read-only chat probes (failure 008)
pb_json_text = read("Housekeeping/Resources/TroubleshootingPlaybooks.json")
pb_src = read("Housekeeping/Sources/Housekeeper/HousekeeperPlaybooks.swift")
hd_src = read("Housekeeping/Sources/Housekeeper/HousekeeperDiagnostics.swift")
hc_src = read("Housekeeping/Sources/Housekeeper/HousekeeperConversation.swift")
pkg_sh = read("script/package_release.sh")
if pb_json_text and "HousekeeperPlaybooks" in hc_src and "HousekeeperDiagnostics" in read("Housekeeping/Sources/Housekeeper/Housekeeper.swift") and "TroubleshootingPlaybooks.json" in pkg_sh:
    import json
    pb_data = json.loads(pb_json_text)
    pb_count = len(pb_data.get("playbooks", []))
    import os
    private_markers = ["192.168.", "@icloud.com", "@gmail.com", "/users/", "/volumes/"]
    private_markers += [tok.lower() for tok in os.environ.get("HOUSEKEEPER_PRIVATE_MARKERS", "").splitlines() if tok]
    leaked = [tok for tok in private_markers if tok in pb_json_text.lower()]
    if pb_count >= 9 and not leaked and "restartUniversalControl" in hd_src and "HousekeeperPlaybooks" in pb_src:
        ok(f"Privacy-clean troubleshooting playbooks ({pb_count}) & read-only chat probes verified")
    else:
        fail(f"Playbooks check failed (count={pb_count}, private_matches={len(leaked)})")
else:
    fail("Missing TroubleshootingPlaybooks.json wiring in HousekeeperConversation, Housekeeper, or package_release.sh")

# Liquid Glass unified traffic-light inset (failure 009)
app_swift = read("Housekeeping/Sources/HousekeepingApp.swift")
if "window.toolbarStyle = .unified" in app_del and "ToolbarView" in app_del and "CommandGroup(replacing: .toolbar)" in app_swift:
    ok("Liquid Glass unified toolbar traffic-light inset & clean View menu verified")
else:
    fail("Missing unified toolbar traffic-light inset in AppDelegate.swift or CommandGroup(replacing: .toolbar) in HousekeepingApp.swift")

# MediaDock setup detection, Chrome profiles & actionable error recovery (failure 016)
md_diag = read("Housekeeping/Sources/MediaDock/MediaDockDiagnostics.swift")
md_app = read("Housekeeping/Sources/MediaDock/AppModel.swift")
md_rt = read("Housekeeping/Sources/MediaDock/CommandRuntime.swift")
md_root = read("Housekeeping/Sources/MediaDock/RootView.swift")
md_models = read("Housekeeping/Sources/MediaDock/MediaDockModels.swift")
if ("parsePipxManagedPackages" in md_diag
        and "parseUVManagedTools" in md_diag
        and "parseChromiumProfiles" in md_diag
        and "ytDlpCookieArgument" in md_diag
        and "diagnosePreFlightBrowserIssue" in md_diag
        and "MediaDockManagedVenv" in md_rt
        and "parseUVManagedTools" in md_rt
        and 'case .gamdl: return "gamdl"' in md_models
        and "case .pipx" not in md_models
        and "didBecomeActiveNotification" in md_app
        and "requestInstallMissing" in md_app
        and "RecoveryBanner" in md_root
        and "mediaDockTests" in st):
    ok("MediaDock zero-pipx setup, Chrome profile picker, permission probe & recovery banner verified")
else:
    fail("MediaDock failure-016 guards incomplete (check MediaDockDiagnostics, MediaDockModels, AppModel, CommandRuntime, RootView, SafetyTests)")

# Muse Glimmer 1.5 standalone RAM attribution & clear CPU label (2026-12-20)
pk_src = read("Housekeeping/Sources/MenuBar/ProcessKnowledge.swift")
sv_src = read("Housekeeping/Sources/MenuBar/SystemVitals.swift")
mbp_src = read("Housekeeping/Sources/MenuBar/MenuBarPanel.swift")
if ('"muse_glimmer_batching_worker"' in pk_src
        and "pti_resident_size" in sv_src
        and 'case cpu = "CPU"' in mbp_src):
    ok("Muse Glimmer 1.5 standalone RSS/RAM attribution & clear CPU tab label verified")
else:
    fail("Missing Muse Glimmer 1.5 standalone ProcessKnowledge/RSS fix or CPU tab label")

# Menu bar ScrollView clipping & App Updates icons/categories/greedy casks (2026-12-22)
uv_src = read("Housekeeping/Sources/Update/UpdateView.swift")
um_src = read("Housekeeping/Sources/Update/UpdateModels.swift")
aue_src = read("Housekeeping/Sources/Update/AppUpdateEngine.swift")
if (".clipped()" in mbp_src
        and "door\n                    .zIndex(2)" in mbp_src
        and "LiquidGlassGroup(spacing: menuBarSize.sectionSpacing)" not in mbp_src):
    ok("Menu bar ScrollView clipped outside outer GlassEffectContainer with pinned header/footer")
else:
    fail("Menu bar ScrollView clipping or GlassEffectContainer separation missing in MenuBarPanel.swift")

if ("NSWorkspace.shared.icon(forFile: path)" in uv_src
        and "enum UpdateCategory:" in um_src
        and all(label in um_src for label in ['"Homebrew"', '"Apps"', '"App Store Apps"', '"Unknown Origins"', '"Likely Pirated"', '"Native Mac Apps"'])
        and '"--greedy"' in aue_src
        and "updateCategoryAndActionTests" in st):
    ok("App Updates real icons, 6-category separation, greedy cask upgrades & regression tests verified")
else:
    fail("App Updates icons, UpdateCategory separation, --greedy cask upgrades, or SafetyTests missing")

# Release scripts compile the Swift source tree, not just Xcode's target list.
# Catch membership drift before it reaches someone opening the Xcode project.
if sys.platform == "darwin":
    import subprocess
    from collections import Counter

    try:
        project = ROOT / "Housekeeping.xcodeproj/project.pbxproj"
        plist = subprocess.check_output(
            ["/usr/bin/plutil", "-convert", "json", "-o", "-", str(project)], text=True
        )
        objects = json.loads(plist)["objects"]
        target = next(obj for obj in objects.values()
                      if obj.get("isa") == "PBXNativeTarget" and obj.get("name") == "Housekeeping")
        phase = next(objects[key] for key in target["buildPhases"]
                     if objects[key].get("isa") == "PBXSourcesBuildPhase")
        refs = Counter(objects[objects[key]["fileRef"]]["path"] for key in phase["files"])
        expected = {str(file.relative_to(ROOT / "Housekeeping"))
                    for file in (ROOT / "Housekeeping/Sources").rglob("*.swift")}
        missing = sorted(expected - refs.keys())
        extra = sorted(refs.keys() - expected)
        duplicates = sorted(name for name, count in refs.items() if count > 1)
        hk_group = next(obj for obj in objects.values()
                        if obj.get("isa") == "PBXGroup" and obj.get("path") == "Housekeeping")
        group_children = set(hk_group.get("children", []))
        unparented = sorted(
            objects[objects[key]["fileRef"]]["path"]
            for key in phase["files"]
            if objects[key]["fileRef"] not in group_children
        )
        if missing or extra or duplicates or unparented:
            fail(f"Xcode source membership drift: missing={missing}, extra={extra}, duplicates={duplicates}, unparented={unparented}")
        else:
            ok(f"Xcode target includes all {len(expected)} Swift sources exactly once and parented in Housekeeping group")
    except (subprocess.SubprocessError, OSError, KeyError, StopIteration, ValueError) as exc:
        fail(f"Could not verify Xcode source membership: {exc}")

upd_src = read("Housekeeping/Sources/SelfUpdate/SelfUpdateEngine.swift")
if "isAllowedUpdateURL" in upd_src and "guard let sumsURL = release.checksumsURL" in upd_src and 'done("checked")' not in upd_src:
    ok("SelfUpdateEngine enforces fail-closed SHA256SUMS.txt & official GitHub HTTPS host check")
else:
    fail("SelfUpdateEngine must strictly require SHA256SUMS.txt and validate official GitHub HTTPS hosts")

# Route Sweep failure-017 catalog honesty, live-tunnel consent, cancellation & 940pt header guard
re_src = read("Housekeeping/Sources/Routes/RouteEngine.swift")
rmod_src = read("Housekeeping/Sources/Routes/RoutesModel.swift")
if ("let connectIdentifier: String" in rm
        and "enum ProtocolAvailability" in rm
        and "enum VerificationMode" in rm
        and "struct RouteAccounting" in rm
        and "func requestStartSweep()" in rmod_src
        and "func waitForIdle()" in re_src
        and "let toolbarCompact = proxy.size.width < 1140" in rv):
    ok("Route Sweep failure-017 catalog honesty, live-tunnel consent, cancellation & 940pt header guards verified")
else:
    fail("Missing Route Sweep failure-017 guards (connectIdentifier, ProtocolAvailability, VerificationMode, RouteAccounting, requestStartSweep, waitForIdle, or toolbarCompact)")

# Route Sweep failure-021 Pass-5 standalone parity: parser honesty, port validation, subdir alignment & baseline stop isolation
rp_src = read("Housekeeping/Sources/Routes/RouteProviders.swift")
if ('s.contains("not connected")' in rm
        and "static func parsePortList(" in rp_src
        and "allowedSubdirs: policy.allowedRelativeSubdirs" in rp_src
        and "Unsupported protocol" in rp_src
        and "degradedReason: String? = nil" in rp_src
        and "var completedCount: Int { accounting.processed }" in re_src
        and "isMeasuringBaseline" in re_src):
    ok("Route Sweep failure-021 Pass-5 parity (Not connected, parsePortList, Resources/bin, unsupported proto, degradedReason, baseline stop) verified")
else:
    fail("Missing Route Sweep failure-021 parity guards in RouteModels, RouteProviders, or RouteEngine")

# Clutter Dash 74x74 active Safe Clean Up banner invariant (v0.38.31)
cd_src = read("Housekeeping/Sources/UI/ClutterDashMascotView.swift")
cv_src = read("Housekeeping/Sources/UI/CleanerView.swift")
sb_src = read("Housekeeping/Sources/UI/HousekeeperScanningBanner.swift")
pkg_src = read("script/package_release.sh")
if (
    "struct ClutterDashBannerMascotView" in cd_src
    and "loadAtlasOnDemandIfEligible()" in cd_src
    and "purgeDecodedImages()" in cd_src
    and "HousekeeperMascot.loadClutterCleaning()" in cd_src
    and "/Users/" not in cd_src
    and "/Volumes/" not in cd_src
    and "var mascotStyle: BannerMascotStyle = .animatedStage" in sb_src
    and "mascotStyle: .clutterDash" in cv_src
    and ".frame(width: 44, height: 44)" in cv_src
    and "Resources/MascotMotion" in pkg_src
    and (ROOT / "Housekeeping/Resources/MascotMotion/clutter_dash.png").is_file()
    and (ROOT / "Housekeeping/Resources/MascotMotion/clutter_dash_timings.json").is_file()
):
    ok("Clutter Dash 74x74 active Safe Clean Up banner, bundled MascotMotion resources & 44x44 header preservation verified")
else:
    fail("Missing Clutter Dash active banner, MascotMotion resources, on-demand decode, or 44x44 header preservation guard")

# AI worker naming, WebKit lsappinfo attribution, real Clean Up RAM, GPU bloat, MCP waste & LaunchAgent fast-loop guards (failure 026)
aia_src = read("Housekeeping/Sources/AIWorkstation/AIWorkstationAuditor.swift")
if (
    "/usr/sbin/purge" not in sv_src
    and "scanCleanableRAM(" in sv_src
    and "executeRAMCleanup(" in sv_src
    and "scanBackgroundAIBloat(" in sv_src
    and "case gpuMemoryBloat(" in sv_src
    and "classifyWorker(" in pk_src
    and "parseLSAppInfoWebKitOwner(" in pk_src
    and "enum AIWorkerActivityState" in pk_src
    and "struct AIMemoryBloatTracker" in pk_src
    and "struct GPUBloatNotificationGate" in pk_src
    and "struct AIMCPWasteFlag" in aia_src
    and "parseLaunchAgentDiagnostics(" in aia_src
    and "ramCleanupPage" in mbp_src
):
    ok("AI worker naming, WebKit owner lookup, real Clean Up RAM (no placebo purge), active GPU bloat alerting, MCP waste & LaunchAgent fast-loop guards verified")
else:
    fail("Missing failure-026 / active GPU bloat alerting guards in SystemVitals, ProcessKnowledge, AIWorkstationAuditor, or MenuBarPanel")

# Lean runtime performance, off-main-thread sampling, on-demand FanController & drag-region CPU guards (failure 027)
motion_src = read("Housekeeping/Sources/UI/Motion.swift")
fan_src = read("Housekeeping/Sources/Hardware/FanController.swift")
settings_src = read("Housekeeping/Sources/UI/SettingsView.swift")
ov_src = read("Housekeeping/Sources/UI/OverviewView.swift")
dns_src = read("Housekeeping/Sources/Network/DNSEngine.swift")
as_src = read("Housekeeping/Sources/AppState.swift")
sp_src = read("Housekeeping/Sources/Cleanup/SafetyPolicy.swift")
bs_src = read("Housekeeping/Sources/Scanner/BoundedScanner.swift")
content_src = read("Housekeeping/Sources/UI/ContentView.swift")
fan_init_block = fan_src.split("public init()", 1)[1].split("public func", 1)[0] if "public init()" in fan_src else ""
consumer_row_block = mbp_src.split("private func consumerRow(", 1)[1][:1500] if "private func consumerRow(" in mbp_src else ""
icon_view_block = mbp_src.split("struct ProcessIconView: View", 1)[1][:1500] if "struct ProcessIconView: View" in mbp_src else ""
if (
    "window.isMovableByWindowBackground = true" not in app_del
    and "window.isMovableByWindowBackground = true" not in settings_src
    and "object: NSApp" in motion_src
    and "disablesAnimations = true" in motion_src
    and "startMonitoring()" not in fan_init_block
    and "refreshInFlight" in fan_src
    and "beginMonitoring(owner:" in fan_src
    and "private let lock = NSLock()" in fan_src
    and "Thread.sleep" not in pk_src
    and "Thread.sleep" not in sv_src
    and "Thread.isMainThread" in pk_src
    and "identityCache" in pk_src
    and "collectSampleOffMain(" in sv_src
    and "isSamplingInFlight" in sv_src
    and "isBackgroundBloatInFlight" in sv_src
    and 'FanController.shared.endMonitoring(owner: "menuBarPanel")' in sv_src
    and "ProcessKnowledge.resolve(" not in consumer_row_block
    and "ProcessKnowledge.resolve(" not in icon_view_block
    and "CachedIconEntry" in mbp_src
    and "LazyVStack(spacing: 6)" in mbp_src
    and "MenuBarDiskDriveHealthSection" in mbp_src
    and "probeTCPReachable(" in aia_src
    and '"/usr/bin/nc"' not in aia_src
    and "refreshInBackgroundIfNeeded(" in ov_src
    and "volumeAvailableCapacityForImportantUsageKey" in ov_src
    and "volumeAvailableCapacityForImportantUsageKey" in sv_src
    and "diskGigabytes(" in sv_src
    and "timeout: TimeInterval = 5.0" in hd_src
    and "runBounded(" in dns_src
    and "func assessAll(" in sp_src
    and "scanResultsRevision" in as_src
    and "assessmentCache" in as_src
    and "recomputeListCache(" in content_src
    and "Identify & Remember" in content_src
    and '".cache", ".omlx"' in bs_src
    and (ROOT / "Housekeeping/Sources/Cleanup/LearnedPathMemory.swift").is_file()
    and (ROOT / "Housekeeping/Resources/Rules/omlx.json").is_file()
    and (ROOT / "Housekeeping/Resources/Rules/hermes.json").is_file()
    and (ROOT / "Housekeeping/Resources/Rules/voicestudio.json").is_file()
    and (ROOT / "script/test_runtime_perf.py").is_file()
):
    ok("Lean runtime guards (off-main-thread sampling, O(1) Findings selection cache, LazyVStack popover, parallel AI Workstation + POSIX TCP probes, async Dashboard Spotlight, bounded CLI timeouts, on-demand FanController, oMLX/.cache rules, no background drag-region thrash) verified")
else:
    fail("Missing failure-027/0.38.38 lean runtime performance guards in AppDelegate, Motion, FanController, ProcessKnowledge, SystemVitals, MenuBarPanel, AIWorkstationAuditor, OverviewView, HousekeeperDiagnostics, DNSEngine, SafetyPolicy, AppState, ContentView, BoundedScanner, omlx.json, or script/test_runtime_perf.py")

for c in CHECKS: print(c)
for e in ERRORS: print(e, file=sys.stderr)
print(f"\nHarness Check Summary: {len(CHECKS)} passed, {len(ERRORS)} failed")
sys.exit(0 if not ERRORS else 1)
