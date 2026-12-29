import Foundation
import Darwin

// Offline: harmless synthetic child programs, no scanner, no user media or browser data.
@main struct Checks {
    @MainActor static func main() async throws {
        var fails = 0
        func check(_ name: String, _ ok: Bool) { print("\(ok ? "PASS" : "FAIL") \(name)"); if !ok { fails += 1 } }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("md-runtime-fixture-\(UUID())")
        let foreign = root.appendingPathComponent("untouched")
        try FileManager.default.createDirectory(at: foreign, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let userFolder = root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at:userFolder, withIntermediateDirectories:true)
        let sentinel = userFolder.appendingPathComponent("existing.txt"); try Data("unchanged".utf8).write(to:sentinel)
        _ = try DownloadDirectory.prepare(at:userFolder)
        check("selected ordinary folder preserves unrelated content", try Data(contentsOf:sentinel) == Data("unchanged".utf8))
        check("non-folder destination fails without deleting it", (try? DownloadDirectory.prepare(at:sentinel)) == nil && FileManager.default.fileExists(atPath:sentinel.path))
        let runner = CommandRunner()
        func cmd(_ line:String) -> CommandSpec { CommandSpec(name:"QA fixture", executable:"/bin/sh", arguments:["-c",line], explanation:"Synthetic fixture",displayOverride:"Fixture") }
        func wait(_ seconds:Double) async -> Bool { let end=Date().addingTimeInterval(seconds); while runner.isRunning && Date()<end { try? await Task.sleep(nanoseconds:20_000_000) }; return !runner.isRunning }
        runner.run([cmd("printf '\\331'; /bin/sleep .15; printf '\\205\\n'")]); _ = await wait(2)
        check("split UTF-8 scalar intact",runner.lastRunLines.contains("م"))
        runner.clear()
        runner.run([cmd("printf 'Authorization: Bearer QA-sensitive-marker\\nhttps://example.invalid/?access_token=QA-sensitive-marker\\n'")]); _ = await wait(2)
        check("generic private values absent from copyable history and diagnostics", !runner.plainTextLog.contains("QA-sensitive-marker") && !runner.lastRunLines.joined().contains("QA-sensitive-marker"))
        runner.clear()
        runner.run([cmd("/usr/bin/awk 'BEGIN { for(i=0;i<20000;i++) printf \"a\"; print \"\" }'")]); _ = await wait(2)
        check("oversized line bounded", (runner.entries.map{$0.text.utf8.count}.max() ?? 0)<10000)
        runner.clear()
        runner.run([cmd("(/bin/sleep 3) & printf 'done\\n'")])
        check("finished command never waits for a descendant holding stdout", await wait(1.5))
        _ = await wait(4); runner.clear()
        runner.run([cmd("trap '' INT TERM; echo READY; exec /bin/sleep 6"),cmd("echo MUST_NOT_RUN")])
        for _ in 0..<100 where !runner.lastRunLines.contains("READY") { try? await Task.sleep(nanoseconds:20_000_000) }
        runner.stop()
        check("stop finishes an interrupt-ignoring child within bounded deadline", await wait(4.5))
        _ = await wait(4)
        check("cancel never launches next queued command", runner.lastWasCancelled && !runner.lastRunLines.contains("MUST_NOT_RUN"))
        runner.clear()
        runner.run([cmd("exit 7"),cmd("echo MUST_NOT_RUN")]); _ = await wait(2)
        check("failed batch keeps status and does not continue", runner.lastExitCode==7 && !runner.lastRunLines.contains("MUST_NOT_RUN"))
        runner.clear()
        runner.run([CommandSpec(name:"not installed",executable:root.appendingPathComponent("missing").path,arguments:[],explanation:"QA")]); _ = await wait(1)
        check("launch failure leaves reusable idle runner", !runner.isRunning && runner.lastExitCode == -1)
        if fails != 0 { exit(1) }
    }
}
