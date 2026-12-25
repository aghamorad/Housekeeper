import Foundation
@main struct WiringConsentFixture {
    static func main() throws {
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let url = scratch.appendingPathComponent("config.toml")
        let backup = scratch.appendingPathComponent("backups")
        let block = "[mcp_servers.open-skydive]\nargs = [\"test-value-hidden\"]\n"
        let neighbor = "[other]\nkey = 1\n"
        let original = block + neighbor
        let changed = block + neighbor.replacingOccurrences(of: "1", with: "2")
        try changed.write(to: url, atomically: true, encoding: .utf8)
        let plan = AIWorkstationAuditor.makeProposal(filePath: url.path, displayPath: "test config", kind: .removeOpenSkydive, content: original)!
        var failed = false
        func check(_ cond: Bool, _ why: String) {
            print("\(cond ? "PASS" : "FAIL"): \(why)")
            if !cond { failed = true }
        }
        check(!plan.beforeSnippet.contains("test-value-hidden"), "preview excludes private option values")
        let stale = AIWorkstationAuditor.applyFix(plan, backupDirectory: backup)
        let actual = try String(contentsOf: url, encoding: .utf8)
        check(!stale.succeeded && stale.backupPath == nil && actual == changed, "changed file untouched on stale consent")
        try original.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let fresh = AIWorkstationAuditor.applyFix(plan, backupDirectory: backup)
        check(fresh.succeeded && (try? String(contentsOf: url, encoding: .utf8)) == neighbor, "fresh approval removes only intended block")
        if let backupPath = fresh.backupPath {
            let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
            check(mode?.intValue == 0o600 && (try? String(contentsOfFile: backupPath, encoding: .utf8)) == original, "private mode and exact backup preserved")
        }
        let link = scratch.appendingPathComponent("linked.toml")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        try original.write(to: url, atomically: true, encoding: .utf8)
        let symlinkPlan = AIWorkstationAuditor.makeProposal(filePath: link.path, displayPath: "test link", kind: .removeOpenSkydive, content: original)!
        check(!AIWorkstationAuditor.applyFix(symlinkPlan, backupDirectory: backup).succeeded &&
              (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) != nil &&
              (try? String(contentsOf: url, encoding: .utf8)) == original, "symlink and linked original preserved")
        let invalid = block + "[keep]\nnot valid syntax\n"
        try invalid.write(to: url, atomically: true, encoding: .utf8)
        let badPlan = AIWorkstationAuditor.makeProposal(filePath: url.path, displayPath: "invalid fixture", kind: .removeOpenSkydive, content: invalid)!
        let rejected = AIWorkstationAuditor.applyFix(badPlan, backupDirectory: backup)
        check(!rejected.succeeded && rejected.backupPath == nil &&
              (try? String(contentsOf: url, encoding: .utf8)) == invalid, "invalid staged TOML rejected before original write")
        if failed { exit(1) }
    }
}
