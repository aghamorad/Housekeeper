// Housekeeper — Shoebox Checker Adversarial Safety & Retention Test Suite
//
// Exercises all retention categories (A–G + Signpost Hygiene), Symlink-First Guard,
// deduplicated hardlink/nested sizing, preview-to-execution revalidation, same-volume
// Trash recovery, permission/journal/cross-volume/collision/interruption failures,
// and Unicode/Persian paths using isolated disposable fixtures in /private/tmp.

import Foundation
import Darwin

var passed = 0
var failed = 0

func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
    }
}

func makeTempFixtureRoot(_ tag: String) -> URL {
    let base = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appendingPathComponent("shoebox-test-\(tag)-\(UUID().uuidString)", isDirectory: true)
    try! FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    return base
}

func writeFile(_ url: URL, content: String = "fixture-data") {
    let fm = FileManager.default
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! content.write(to: url, atomically: true, encoding: .utf8)
}

func setOldMtime(_ url: URL, secondsAgo: TimeInterval = 3600) {
    let oldDate = Date().addingTimeInterval(-secondsAgo)
    try? FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
}

func makeTrashDir(in root: URL) -> URL {
    let t = root.appendingPathComponent("_TestTrash", isDirectory: true)
    try! FileManager.default.createDirectory(at: t, withIntermediateDirectories: true)
    return t
}

func makeJournalDir(in root: URL) -> URL {
    let j = root.appendingPathComponent("_TestJournals", isDirectory: true)
    try! FileManager.default.createDirectory(at: j, withIntermediateDirectories: true)
    return j
}

func runGit(_ args: [String], in dir: URL) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    p.arguments = args
    p.currentDirectoryURL = dir
    p.standardOutput = Pipe()
    p.standardError = Pipe()
    try! p.run()
    p.waitUntilExit()
}

@main
enum ShoeboxTestsMain {
static func main() {
// MARK: - 1. Category A: Valid/invalid retention families, ambiguous versions, deployed & pinned releases

do {
    let root = makeTempFixtureRoot("catA")
    defer { try? FileManager.default.removeItem(at: root) }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let proj = projects.appendingPathComponent("WidgetApp", isDirectory: true)
    let dist = proj.appendingPathComponent("dist", isDirectory: true)

    // Clean releases + prerelease + pinned + deployed + unrelated product + ambiguous
    writeFile(dist.appendingPathComponent("v1.0.0/app.bin"), content: String(repeating: "A", count: 1024))
    writeFile(dist.appendingPathComponent("v1.1.0/app.bin"), content: String(repeating: "B", count: 1024))
    writeFile(dist.appendingPathComponent("v1.1.0/.shoebox-pin"), content: "pin")
    writeFile(dist.appendingPathComponent("v1.2.0/app.bin"), content: String(repeating: "C", count: 1024))
    writeFile(dist.appendingPathComponent("v1.3.0/app.bin"), content: String(repeating: "D", count: 1024))
    writeFile(dist.appendingPathComponent("v1.3.0-rc1/app.bin"), content: String(repeating: "R", count: 1024))
    writeFile(dist.appendingPathComponent("v1.4.0-beta1/app.bin"), content: String(repeating: "N", count: 1024))
    writeFile(dist.appendingPathComponent("v2-final-maybe/app.bin"), content: String(repeating: "X", count: 512))
    writeFile(dist.appendingPathComponent("OtherTool-1.0.0-universal.zip"), content: String(repeating: "O", count: 512))
    writeFile(dist.appendingPathComponent("WidgetApp-1.2.0-universal.zip"), content: String(repeating: "Z", count: 512))
    writeFile(dist.appendingPathComponent("WidgetApp-1.3.0-universal.zip"), content: String(repeating: "W", count: 512))

    // Fake Applications directory with WidgetApp 1.0.0 currently deployed!
    let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
    let plistContent = """
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0"><dict>
      <key>CFBundleName</key><string>WidgetApp</string>
      <key>CFBundleShortVersionString</key><string>1.0.0</string>
    </dict></plist>
    """
    writeFile(appsDir.appendingPathComponent("WidgetApp.app/Contents/Info.plist"), content: plistContent)

    var cfg = ShoeboxScanConfig(roots: [projects])
    cfg.keepReleases = 1
    cfg.deployedAppDirectories = [appsDir]

    let report = ShoeboxEngine.scan(config: cfg)
    let byName = Dictionary(uniqueKeysWithValues: report.candidates.map { ($0.path.lastPathComponent, $0) })

    expect(byName["v1.3.0"]?.disposition == .protected, "Newest clean release v1.3.0 must stay protected")
    expect(byName["v1.2.0"]?.disposition == .safeCandidate, "Superseded clean release v1.2.0 should be safe candidate")
    expect(byName["v1.1.0"]?.disposition == .protected, "Pinned release v1.1.0 must stay protected")
    expect(byName["v1.0.0"]?.disposition == .protected, "Currently deployed release v1.0.0 must stay protected")
    expect(byName["v1.3.0-rc1"]?.disposition == .safeCandidate, "Superseded prerelease v1.3.0-rc1 replaced by v1.3.0 should be safe")
    expect(byName["v1.4.0-beta1"]?.disposition == .protected, "Newer prerelease v1.4.0-beta1 must stay protected")
    expect(byName["v2-final-maybe"]?.disposition == .insufficientEvidence, "Ambiguous version name must be held back conservatively")
    expect(byName["OtherTool-1.0.0-universal.zip"]?.disposition == .protected, "Unrelated product OtherTool must not be mixed with WidgetApp")
    expect(byName["WidgetApp-1.2.0-universal.zip"]?.disposition == .safeCandidate, "Older WidgetApp zip should be safe candidate")
    expect(byName["WidgetApp-1.3.0-universal.zip"]?.disposition == .protected, "Newest WidgetApp zip must stay protected")
    expect(byName["v1.2.0"]?.whatRemains.contains("v1.3.0") == true, "whatRemains must name retained version v1.3.0")
}

// MARK: - 2. Category B: Ephemeral builds (active vs idle, git-tracked)

do {
    let root = makeTempFixtureRoot("catB")
    defer { try? FileManager.default.removeItem(at: root) }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let proj = projects.appendingPathComponent("BuildDemo", isDirectory: true)
    let idleCand = proj.appendingPathComponent(".build/candidate-old", isDirectory: true)
    let activeLock = proj.appendingPathComponent(".build/candidate-running", isDirectory: true)
    let recentCand = proj.appendingPathComponent(".build/candidate-recent", isDirectory: true)
    let trackedStaging = proj.appendingPathComponent("dist/tracked-staging", isDirectory: true)

    writeFile(idleCand.appendingPathComponent("out.o"), content: "old")
    setOldMtime(idleCand, secondsAgo: 7200)

    writeFile(activeLock.appendingPathComponent(".lock"), content: "pid")
    setOldMtime(activeLock, secondsAgo: 7200)

    writeFile(recentCand.appendingPathComponent("fresh.o"), content: "fresh")
    writeFile(trackedStaging.appendingPathComponent("keep.txt"), content: "tracked")
    setOldMtime(trackedStaging, secondsAgo: 7200)

    runGit(["init", "-q"], in: proj)
    runGit(["add", "dist/tracked-staging/keep.txt"], in: proj)

    var cfg = ShoeboxScanConfig(roots: [projects])
    cfg.activeBuildGraceSeconds = 600
    let report = ShoeboxEngine.scan(config: cfg)
    let byName = Dictionary(uniqueKeysWithValues: report.candidates.map { ($0.path.lastPathComponent, $0) })

    expect(byName["candidate-old"]?.disposition == .safeCandidate, "Idle candidate build should be safe")
    expect(byName["candidate-running"]?.disposition == .protected, "Locked active build must stay protected")
    expect(byName["candidate-recent"]?.disposition == .protected, "Recently modified build must stay protected")
    expect(byName["tracked-staging"]?.disposition == .protected, "Git-tracked staging folder must stay protected")
}

// MARK: - 3. Category C: Reproducible caches & SHA256SUMS validation

do {
    let root = makeTempFixtureRoot("catC")
    defer { try? FileManager.default.removeItem(at: root) }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let good = projects.appendingPathComponent("GoodCache", isDirectory: true)
    let missingSums = projects.appendingPathComponent("MissingSums", isDirectory: true)
    let malformedSums = projects.appendingPathComponent("MalformedSums", isDirectory: true)
    let danglingSums = projects.appendingPathComponent("DanglingSums", isDirectory: true)
    let traversalSums = projects.appendingPathComponent("TraversalSums", isDirectory: true)

    let validHash = String(repeating: "a", count: 64)
    writeFile(good.appendingPathComponent("build/tmp.o"), content: "cache")
    writeFile(good.appendingPathComponent("dist/release.zip"), content: "zipdata")
    writeFile(good.appendingPathComponent("dist/SHA256SUMS.txt"), content: "\(validHash)  release.zip\n")

    writeFile(missingSums.appendingPathComponent("build/tmp.o"), content: "cache")
    writeFile(missingSums.appendingPathComponent("dist/release.zip"), content: "zipdata")

    writeFile(malformedSums.appendingPathComponent("build/tmp.o"), content: "cache")
    writeFile(malformedSums.appendingPathComponent("dist/release.zip"), content: "zipdata")
    writeFile(malformedSums.appendingPathComponent("dist/SHA256SUMS.txt"), content: "not-a-valid-sha  release.zip\n")

    writeFile(danglingSums.appendingPathComponent("build/tmp.o"), content: "cache")
    writeFile(danglingSums.appendingPathComponent("dist/SHA256SUMS.txt"), content: "\(validHash)  nonexistent.zip\n")

    writeFile(traversalSums.appendingPathComponent("build/tmp.o"), content: "cache")
    writeFile(traversalSums.appendingPathComponent("secret.txt"), content: "nope")
    writeFile(traversalSums.appendingPathComponent("dist/SHA256SUMS.txt"), content: "\(validHash)  ../secret.txt\n")

    let report = ShoeboxEngine.scan(config: ShoeboxScanConfig(roots: [projects]))
    let cacheCandidates = report.candidates.filter { $0.category == .reproducibleCaches }
    let byProj = Dictionary(uniqueKeysWithValues: cacheCandidates.map { ($0.projectName, $0) })

    expect(byProj["GoodCache"]?.disposition == .safeCandidate, "Valid SHA256SUMS.txt with real artifact makes build/ safe")
    expect(byProj["MissingSums"]?.disposition == .insufficientEvidence, "Missing SHA256SUMS.txt must hold back build/")
    expect(byProj["MalformedSums"]?.disposition == .insufficientEvidence, "Malformed SHA256SUMS.txt must hold back build/")
    expect(byProj["DanglingSums"]?.disposition == .insufficientEvidence, "SHA256SUMS referencing missing file must hold back build/")
    expect(byProj["TraversalSums"]?.disposition == .insufficientEvidence, "SHA256SUMS path traversal must be rejected")
}

// MARK: - 4. Category D (Media), E (Git LFS), F (Closed Proofs + Independent Backup), G (Dated Snapshots), Signpost Hygiene

do {
    let root = makeTempFixtureRoot("catDEFG")
    defer { try? FileManager.default.removeItem(at: root) }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)

    // D: Media project with documented current cut + raw WAV protected folder
    let film = projects.appendingPathComponent("FilmProject", isDirectory: true)
    writeFile(film.appendingPathComponent("HANDOFF.md"), content: "Current cut is locked.\nMissing ref: `OldRemovedDir/`\n")
    writeFile(film.appendingPathComponent("New Score/score.mp3"), content: "new")
    writeFile(film.appendingPathComponent("Old Score/draft.mp3"), content: "old-mp3")
    writeFile(film.appendingPathComponent("Score/voice_take.wav"), content: "raw-wav")

    // E: Git LFS project without remote + with disabled lfs probe
    let lfsProj = projects.appendingPathComponent("LFSProject", isDirectory: true)
    try! FileManager.default.createDirectory(at: lfsProj, withIntermediateDirectories: true)
    runGit(["init", "-q"], in: lfsProj)
    writeFile(lfsProj.appendingPathComponent(".git/lfs/objects/ab/cd/blob"), content: "lfsdata")

    // F: Closed proof history with (1) missing backup, (2) same-file symlink backup, (3) real separate backup
    let bookNoBackup = projects.appendingPathComponent("BookNoBackup", isDirectory: true)
    writeFile(bookNoBackup.appendingPathComponent("Production Workbench/book.typ"), content: "src")
    writeFile(bookNoBackup.appendingPathComponent("Publications/proof.pdf"), content: "pdf1")

    let bookSameBackup = projects.appendingPathComponent("BookSameBackup", isDirectory: true)
    writeFile(bookSameBackup.appendingPathComponent("Production Workbench/book.typ"), content: "src")
    writeFile(bookSameBackup.appendingPathComponent("Publications/proof.pdf"), content: "pdf2")
    let fakeBackupRoot = root.appendingPathComponent("FakeBackups", isDirectory: true)
    try! FileManager.default.createDirectory(at: fakeBackupRoot.appendingPathComponent("BookSameBackup"), withIntermediateDirectories: true)
    try! FileManager.default.createSymbolicLink(
        at: fakeBackupRoot.appendingPathComponent("BookSameBackup/Publications"),
        withDestinationURL: bookSameBackup.appendingPathComponent("Publications")
    )

    let bookRealBackup = projects.appendingPathComponent("BookRealBackup", isDirectory: true)
    writeFile(bookRealBackup.appendingPathComponent("Production Workbench/book.typ"), content: "src")
    writeFile(bookRealBackup.appendingPathComponent("Publications/proof.pdf"), content: "pdf3")
    let realBackupRoot = root.appendingPathComponent("RealBackups", isDirectory: true)
    writeFile(realBackupRoot.appendingPathComponent("BookRealBackup/Publications/proof.pdf"), content: "pdf3-independent-copy")

    // G: Dated snapshots + ambiguous snapshot
    let snapProj = projects.appendingPathComponent("SnapProject", isDirectory: true)
    writeFile(snapProj.appendingPathComponent("Updates - 2026-10-01/a.bin"), content: "1")
    writeFile(snapProj.appendingPathComponent("Updates - 2026-11-01/a.bin"), content: "2")
    writeFile(snapProj.appendingPathComponent("Updates - 2026-12-01/a.bin"), content: "3")
    writeFile(snapProj.appendingPathComponent("Backups - special/a.bin"), content: "special")

    var cfg = ShoeboxScanConfig(roots: [projects])
    cfg.includeOptionalCategories = [.oldMediaRenders, .gitLFSCache, .closedProofHistory, .datedSnapshots, .signpostHygiene]
    cfg.keepSnapshots = 2
    cfg.independentBackupRoots = [fakeBackupRoot, realBackupRoot]
    cfg.allowSystemGitLFSProbe = false

    let report = ShoeboxEngine.scan(config: cfg)

    let oldScore = report.candidates.first { $0.projectName == "FilmProject" && $0.path.lastPathComponent == "Old Score" }
    let rawWavScore = report.candidates.first { $0.projectName == "FilmProject" && $0.path.lastPathComponent == "Score" }
    let lfsItem = report.candidates.first { $0.projectName == "LFSProject" && $0.category == .gitLFSCache }
    let noBackupItem = report.candidates.first { $0.projectName == "BookNoBackup" && $0.category == .closedProofHistory }
    let sameBackupItem = report.candidates.first { $0.projectName == "BookSameBackup" && $0.category == .closedProofHistory }
    let realBackupItem = report.candidates.first { $0.projectName == "BookRealBackup" && $0.category == .closedProofHistory }
    let oldSnap = report.candidates.first { $0.projectName == "SnapProject" && $0.path.lastPathComponent == "Updates - 2026-10-01" }
    let newSnap = report.candidates.first { $0.projectName == "SnapProject" && $0.path.lastPathComponent == "Updates - 2026-12-01" }
    let ambSnap = report.candidates.first { $0.projectName == "SnapProject" && $0.path.lastPathComponent == "Backups - special" }
    let signpost = report.candidates.first { $0.projectName == "FilmProject" && $0.category == .signpostHygiene }

    expect(oldScore?.disposition == .needsReview, "Old Score beside New Score should be needsReview (never safeCandidate)")
    expect(rawWavScore?.disposition == .protected, "Folder with raw WAV audio must stay protected")
    expect(lfsItem?.disposition == .insufficientEvidence && lfsItem?.canMoveToTrash == false, "Unavailable Git LFS must stay protected and non-movable")
    expect(noBackupItem?.disposition == .insufficientEvidence, "Closed proofs with no backup must be held back")
    expect(sameBackupItem?.disposition == .insufficientEvidence, "Symlink pointing to same proof folder must NOT pass independent backup check")
    expect(realBackupItem?.disposition == .needsReview, "Closed proofs with verified independent copy become needsReview")
    expect(oldSnap?.disposition == .needsReview, "Oldest dated snapshot beyond keepSnapshots=2 should be needsReview")
    expect(newSnap?.disposition == .protected, "Newest dated snapshot must stay protected")
    expect(ambSnap?.disposition == .protected, "Ambiguously named snapshot must stay protected")
    expect(signpost?.disposition == .needsReview && signpost?.canMoveToTrash == false, "Signpost hygiene must be advisory only")

    // Also test Git LFS with probe enabled against local-only repo (no remote)
    cfg.allowSystemGitLFSProbe = true
    let reportLFS2 = ShoeboxEngine.scan(config: cfg)
    let lfsNoRemote = reportLFS2.candidates.first { $0.projectName == "LFSProject" && $0.category == .gitLFSCache }
    expect(lfsNoRemote?.disposition == .insufficientEvidence, "Git LFS repo with no remote must remain insufficientEvidence")
}

// MARK: - 5. Symlink-First Guard: relative links, chains, cycles, descendant links, obsolete archive links

do {
    let root = makeTempFixtureRoot("symlinks")
    defer { try? FileManager.default.removeItem(at: root) }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let liveWorkspace = root.appendingPathComponent("LiveWorkspace", isDirectory: true)
    let proj = projects.appendingPathComponent("LinkApp", isDirectory: true)
    let oldRel = proj.appendingPathComponent("dist/v1.0.0", isDirectory: true)
    let newRel = proj.appendingPathComponent("dist/v2.0.0", isDirectory: true)
    writeFile(oldRel.appendingPathComponent("nested/asset.dat"), content: "linked")
    writeFile(newRel.appendingPathComponent("nested/asset.dat"), content: "new")

    // Relative symlink chain into descendant of v1.0.0
    try! FileManager.default.createDirectory(at: liveWorkspace, withIntermediateDirectories: true)
    let hop1 = liveWorkspace.appendingPathComponent("hop1")
    let liveLink = liveWorkspace.appendingPathComponent("active-link")
    try! FileManager.default.createSymbolicLink(atPath: hop1.path, withDestinationPath: "../Projects/LinkApp/dist/v1.0.0/nested/asset.dat")
    try! FileManager.default.createSymbolicLink(atPath: liveLink.path, withDestinationPath: "hop1")

    // Symlink cycle
    let cycA = liveWorkspace.appendingPathComponent("cycA")
    let cycB = liveWorkspace.appendingPathComponent("cycB")
    try! FileManager.default.createSymbolicLink(atPath: cycA.path, withDestinationPath: "cycB")
    try! FileManager.default.createSymbolicLink(atPath: cycB.path, withDestinationPath: "cycA")

    let cycRecord = ShoeboxSymlinkGuard.resolveSymlinkSafely(cycA)
    expect(cycRecord.isCycle && cycRecord.isBroken, "Symlink cycle must terminate and report isCycle=true")

    var cfg = ShoeboxScanConfig(roots: [projects])
    cfg.symlinkScanRoots = [liveWorkspace]
    let report = ShoeboxEngine.scan(config: cfg)
    let v1 = report.candidates.first { $0.path.lastPathComponent == "v1.0.0" }
    expect(v1?.disposition == .protected && v1?.hasBlockingLiveSymlink == true, "Live symlink chain into descendant must block moving v1.0.0")
    expect(v1?.dependentSymlinks.contains(where: { $0.pointsToDescendant }) == true, "Descendant link must be explicitly detected")

    // Obsolete archive symlink bundled cleanly with closed book proofs -> 0 newly dangling links
    let bookProj = projects.appendingPathComponent("BookLink", isDirectory: true)
    writeFile(bookProj.appendingPathComponent("Production Workbench/main.typ"), content: "src")
    writeFile(bookProj.appendingPathComponent("Publications/OldProof/book.pdf"), content: "proof")
    let backupRoot = root.appendingPathComponent("Backups", isDirectory: true)
    writeFile(backupRoot.appendingPathComponent("BookLink/Publications/OldProof/book.pdf"), content: "backup-copy")
    let archiveLinksDir = root.appendingPathComponent("CloudDocs/Editorial Archive", isDirectory: true)
    try! FileManager.default.createDirectory(at: archiveLinksDir, withIntermediateDirectories: true)
    let obsLink = archiveLinksDir.appendingPathComponent("Earlier Version Proof")
    try! FileManager.default.createSymbolicLink(at: obsLink, withDestinationURL: bookProj.appendingPathComponent("Publications/OldProof"))

    var bookCfg = ShoeboxScanConfig(roots: [projects])
    bookCfg.includeOptionalCategories = [.closedProofHistory]
    bookCfg.independentBackupRoots = [backupRoot]
    bookCfg.symlinkScanRoots = [root.appendingPathComponent("CloudDocs", isDirectory: true)]
    bookCfg.testTrashRootOverride = makeTrashDir(in: root)
    bookCfg.journalDirectory = makeJournalDir(in: root)

    let bookReport = ShoeboxEngine.scan(config: bookCfg)
    let pubCand = bookReport.candidates.first { $0.projectName == "BookLink" && $0.category == .closedProofHistory }
    expect(pubCand?.disposition == .needsReview && pubCand?.eligibleObsoleteSymlinks.count == 1, "Obsolete archive link should be eligible to move alongside closed proofs")

    if let pubCand {
        let preview = ShoeboxEngine.buildPreview(from: [pubCand], selectedIDs: [pubCand.id], config: bookCfg)
        expect(preview.bundledObsoleteSymlinks.count == 1, "Preview must show bundled obsolete archive symlink")
        let moveRes = ShoeboxEngine.executeMove(preview: preview, confirmedIDs: [pubCand.id], config: bookCfg)
        expect(moveRes.movedCount == 1, "Closed proofs move should succeed")
        expect(moveRes.newDanglingSymlinksDetected == 0, "Bundled move must introduce zero dangling symlinks")
        expect(!FileManager.default.fileExists(atPath: obsLink.path), "Obsolete archive link must be moved to Trash with its target")
    }
}

// MARK: - 6. Hard links, nested candidates, iCloud placeholders, unavailable external volume, Unicode/Persian paths

do {
    let root = makeTempFixtureRoot("sizing-unicode")
    defer { try? FileManager.default.removeItem(at: root) }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let proj = projects.appendingPathComponent("پروژهٔ فارسی With Spaces", isDirectory: true)
    let oldRel = proj.appendingPathComponent("dist/v1.0.0", isDirectory: true)
    let newRel = proj.appendingPathComponent("dist/v2.0.0", isDirectory: true)
    let f1 = oldRel.appendingPathComponent("آرشیو نهایی.dat")
    let f2 = oldRel.appendingPathComponent("hardlink-copy.dat")
    writeFile(f1, content: String(repeating: "H", count: 4096))
    expect(link(f1.path, f2.path) == 0, "POSIX hard link fixture creation succeeded")
    writeFile(newRel.appendingPathComponent("current.dat"), content: "new")

    // iCloud placeholder inside an otherwise eligible candidate
    let icloudProj = projects.appendingPathComponent("CloudProj", isDirectory: true)
    writeFile(icloudProj.appendingPathComponent("dist/v1.0.0/.draft.pdf.icloud"), content: "placeholder")
    writeFile(icloudProj.appendingPathComponent("dist/v2.0.0/final.bin"), content: "new")

    let missingExternal = URL(fileURLWithPath: "/Volumes/NonExistent-Shoebox-Drive-\(UUID().uuidString)/Projects", isDirectory: true)

    var cfg = ShoeboxScanConfig(roots: [projects, missingExternal])
    cfg.testTrashRootOverride = makeTrashDir(in: root)
    cfg.journalDirectory = makeJournalDir(in: root)

    let report = ShoeboxEngine.scan(config: cfg)
    expect(report.unavailableRoots.count == 1, "Unavailable external volume must be reported cleanly")

    let persianOld = report.candidates.first { $0.projectName == "پروژهٔ فارسی With Spaces" && $0.path.lastPathComponent == "v1.0.0" }
    expect(persianOld?.disposition == .safeCandidate, "Unicode/Persian path with spaces should scan cleanly")
    expect(persianOld?.bytes == 4096 && persianOld?.fileCount == 1, "Hard link must be counted once (got \(persianOld?.bytes ?? -1) B, \(persianOld?.fileCount ?? -1) files)")

    let cloudOld = report.candidates.first { $0.projectName == "CloudProj" && $0.path.lastPathComponent == "v1.0.0" }
    expect(cloudOld?.disposition == .insufficientEvidence, "Candidate containing .icloud placeholder must be held back")

    // Nested candidates deduplication check
    if let p = persianOld {
        let nestedChild = ShoeboxCandidate(
            id: p.path.appendingPathComponent("آرشیو نهایی.dat").path + "::nested",
            projectName: p.projectName,
            displayName: "nested",
            path: p.path.appendingPathComponent("آرشیو نهایی.dat"),
            category: .keepLatestReleases,
            disposition: .safeCandidate,
            bytes: 4096,
            fileCount: 1,
            explanation: "nested",
            whatRemains: "n/a",
            whatCouldGoWrong: "n/a",
            undoGuidance: "n/a",
            dependentSymlinks: [],
            fingerprint: p.fingerprint,
            signpostGuidance: nil,
            lfsPreviewCommand: nil
        )
        let totals = ShoeboxEngine.deduplicatedSelectionTotals([p, nestedChild])
        expect(totals.kept.count == 1 && totals.skippedNested == 1 && totals.bytes == 4096, "Nested candidate must not be double-counted")

        // Move & recover Persian path
        let preview = ShoeboxEngine.buildPreview(from: [p], selectedIDs: [p.id], config: cfg)
        let res = ShoeboxEngine.executeMove(preview: preview, confirmedIDs: [p.id], config: cfg)
        expect(res.movedCount == 1, "Persian path move to Trash should succeed")
        if let rec = res.outcomes.first?.recoveryPath {
            let recResult = ShoeboxEngine.recoverItem(from: rec, to: p.path)
            if case .success = recResult {
                passed += 1
            } else {
                failed += 1
                fputs("FAIL: Recovery of Persian path failed\n", stderr)
            }
            expect(FileManager.default.fileExists(atPath: f1.path), "Recovered Persian file must exist back at original location")
        }
    }
}

// MARK: - 7. Failure Modes: Changed-after-preview, Interruption, Trash collision, Permission failure, Journal failure, Cross-volume, Empty scan

do {
    let root = makeTempFixtureRoot("failures")
    defer {
        // Restore permissions before cleanup
        let lockedDir = root.appendingPathComponent("LockedParent")
        chmod(lockedDir.path, 0o755)
        try? FileManager.default.removeItem(at: root)
    }

    let projects = root.appendingPathComponent("Projects", isDirectory: true)
    let proj = projects.appendingPathComponent("FailApp", isDirectory: true)
    let r1 = proj.appendingPathComponent("dist/v1.0.0", isDirectory: true)
    let r2 = proj.appendingPathComponent("dist/v1.1.0", isDirectory: true)
    let r3 = proj.appendingPathComponent("dist/v2.0.0", isDirectory: true)
    writeFile(r1.appendingPathComponent("a.bin"), content: "v1")
    writeFile(r2.appendingPathComponent("a.bin"), content: "v1.1")
    writeFile(r3.appendingPathComponent("a.bin"), content: "v2")

    let trashDir = makeTrashDir(in: root)
    let journalDir = makeJournalDir(in: root)

    var cfg = ShoeboxScanConfig(roots: [projects])
    cfg.testTrashRootOverride = trashDir
    cfg.journalDirectory = journalDir

    let report = ShoeboxEngine.scan(config: cfg)
    let c1 = report.candidates.first { $0.path.lastPathComponent == "v1.0.0" }!

    // 7a. Journal creation failure blocks move BEFORE touching any files
    let badJournalFile = root.appendingPathComponent("not-a-dir")
    writeFile(badJournalFile, content: "block")
    var badJournalCfg = cfg
    badJournalCfg.journalDirectory = badJournalFile
    let previewJ = ShoeboxEngine.buildPreview(from: [c1], selectedIDs: [c1.id], config: badJournalCfg)
    let resJ = ShoeboxEngine.executeMove(preview: previewJ, confirmedIDs: [c1.id], config: badJournalCfg)
    expect(resJ.movedCount == 0 && resJ.outcomes.first?.status == .failedJournal, "Journal write failure must block all moves")
    expect(FileManager.default.fileExists(atPath: r1.path), "Original item must remain untouched on journal failure")

    // 7b. Changed after preview -> skippedChanged
    let previewChanged = ShoeboxEngine.buildPreview(from: [c1], selectedIDs: [c1.id], config: cfg)
    writeFile(r1.appendingPathComponent("late-arrival.txt"), content: "mutated")
    let resChanged = ShoeboxEngine.executeMove(preview: previewChanged, confirmedIDs: [c1.id], config: cfg)
    expect(resChanged.movedCount == 0 && resChanged.outcomes.first?.status == .skippedChanged, "Item changed after preview must be skipped safely")
    expect(FileManager.default.fileExists(atPath: r1.path), "Changed item must remain untouched")

    // 7c. Interrupted operation -> 2nd item marked .interrupted
    let reportFresh = ShoeboxEngine.scan(config: cfg)
    let f1 = reportFresh.candidates.first { $0.path.lastPathComponent == "v1.0.0" }!
    let f2 = reportFresh.candidates.first { $0.path.lastPathComponent == "v1.1.0" }!
    let previewInt = ShoeboxEngine.buildPreview(from: [f1, f2], selectedIDs: [f1.id, f2.id], config: cfg)
    final class AtomicCallCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int {
            lock.lock(); defer { lock.unlock() }
            count += 1
            return count
        }
    }
    let counter = AtomicCallCounter()
    let resInt = ShoeboxEngine.executeMove(preview: previewInt, confirmedIDs: [f1.id, f2.id], config: cfg) {
        counter.next() > 1
    }
    expect(resInt.movedCount == 1 && resInt.outcomes.contains(where: { $0.status == .interrupted }), "Cancelled operation must stop cleanly and record interrupted item")
    expect(FileManager.default.fileExists(atPath: r2.path), "Interrupted second item must remain untouched")

    // 7d. Trash collision handling
    let colDir = root.appendingPathComponent("CollisionBucket", isDirectory: true)
    writeFile(colDir.appendingPathComponent("v1.0.0/existing.txt"), content: "already-in-trash")
    let unique1 = ShoeboxEngine.uniqueDestinationURL(in: colDir, preferredName: "v1.0.0")
    expect(unique1.lastPathComponent == "v1.0.0-2", "Trash name collision must generate unique suffix instead of overwriting")

    // 7e. Cross-volume block (override pointing to a nonexistent/different device path fails areOnSameVolume)
    var crossCfg = cfg
    crossCfg.testTrashRootOverride = URL(fileURLWithPath: "/dev", isDirectory: true) // devfs has distinct st_dev from APFS!
    let previewCross = ShoeboxEngine.buildPreview(from: [f2], selectedIDs: [f2.id], config: crossCfg)
    let resCross = ShoeboxEngine.executeMove(preview: previewCross, confirmedIDs: [f2.id], config: crossCfg)
    expect(resCross.movedCount == 0 && resCross.outcomes.first?.status == .blockedCrossVolume, "Cross-volume move must be blocked with zero fallback")
    expect(FileManager.default.fileExists(atPath: r2.path), "Cross-volume blocked item must remain untouched")

    // 7f. Permission failure (read-only parent directory)
    let lockedParent = root.appendingPathComponent("LockedParent/dist", isDirectory: true)
    let lockedOld = lockedParent.appendingPathComponent("v1.0.0", isDirectory: true)
    let lockedNew = lockedParent.appendingPathComponent("v2.0.0", isDirectory: true)
    writeFile(lockedOld.appendingPathComponent("x.bin"), content: "x")
    writeFile(lockedNew.appendingPathComponent("x.bin"), content: "y")
    var permCfg = ShoeboxScanConfig(roots: [root.appendingPathComponent("LockedParent", isDirectory: true)])
    permCfg.testTrashRootOverride = trashDir
    permCfg.journalDirectory = journalDir
    let permReport = ShoeboxEngine.scan(config: permCfg)
    let permCand = permReport.candidates.first { $0.path.lastPathComponent == "v1.0.0" }!
    let permPreview = ShoeboxEngine.buildPreview(from: [permCand], selectedIDs: [permCand.id], config: permCfg)
    chmod(lockedParent.path, 0o555)
    let permRes = ShoeboxEngine.executeMove(preview: permPreview, confirmedIDs: [permCand.id], config: permCfg)
    chmod(lockedParent.path, 0o755)
    expect(permRes.movedCount == 0 && permRes.outcomes.first?.status == .failedPermission, "Read-only parent must fail cleanly with failedPermission")
    expect(FileManager.default.fileExists(atPath: lockedOld.path), "Permission-failed item must stay intact")

    // 7g. Empty results & zero-candidate scan
    let emptyDir = root.appendingPathComponent("EmptyWorkspace", isDirectory: true)
    try! FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
    let emptyReport = ShoeboxEngine.scan(config: ShoeboxScanConfig(roots: [emptyDir]))
    expect(emptyReport.candidates.isEmpty && emptyReport.totalSafeBytes == 0 && emptyReport.unavailableRoots.isEmpty, "Zero-candidate scan must return clean empty report")
    let noRootReport = ShoeboxEngine.scan(config: ShoeboxScanConfig(roots: []))
    expect(noRootReport.candidates.isEmpty && noRootReport.rootsScanned.isEmpty, "Empty roots scan must return clean empty report")
}

print("Shoebox Checker adversarial tests: \(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
}
}
