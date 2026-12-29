// Build only with script/test_bookbind_ownership.sh; no real source files.
import AppKit
import Foundation
import WebKit

enum AppState { enum Theme { case liquidGlass } }

@main
struct OwnershipTests {
    static func check(_ ok: Bool, _ label: String) {
        guard ok else { print("FAIL: \(label)"); exit(1) }
        print("PASS: \(label)")
    }
    @MainActor static func main() async {
        let endpoint = BookbindEndpoint(port: 41001)
        let another = BookbindEndpoint(port: 41001)
        check(endpoint.secret != another.secret, "per-launch separation")
        check(endpoint.allowsDocument(endpoint.launchURL), "initial fragment route")
        check(endpoint.allowsDocument(endpoint.origin), "scrubbed page route")
        check(!endpoint.allowsDocument(another.launchURL), "stale fragment rejected")
        check(!endpoint.matchesOrigin(scheme: "http", host: "127.0.0.1", port: 41002), "different local port rejected")
        check(!endpoint.allowsDocument(URL(string: "about:blank")), "nonlocal document rejected")
        check(!endpoint.allowsDocument(endpoint.origin.appendingPathComponent("api/version")), "only an app document is eligible")
        check(!BookbindEndpoint.isExternalHTTPS(URL(fileURLWithPath: "/synthetic")), "local file is not an external link")
        check(BookbindEndpoint.isExternalHTTPS(URL(string: "https://example.invalid/")!), "explicit HTTPS link accepted")
        func response(_ proof: String, _ pid: Int) -> Data {
            try! JSONSerialization.data(withJSONObject: ["proof":proof,"pid":pid])
        }
        check(endpoint.accepts(response(endpoint.proof, 777), pid: 777), "exact child readiness")
        check(!endpoint.accepts(response(another.proof, 777), pid: 777), "other session readiness rejected")
        check(!endpoint.accepts(response(endpoint.proof, 778), pid: 777), "different process readiness rejected")
        check(!endpoint.accepts(Data(repeating: 0, count: 513), pid: 777), "oversized response rejected")
        let fixture = URL(fileURLWithPath: CommandLine.arguments[1])
        guard let local = BookbindLaunch.availableEndpoint() else { fatalError("no local test port") }
        let outcome = await BookbindLaunch.startChild(fixture, arguments: [], endpoint: local, log: nil, path: "/usr/bin:/bin", timeout: 5)
        guard case .owned(let child, let opened, _) = outcome else { fatalError("owned fixture did not launch") }
        check(opened == local && child.isRunning, "started and authenticated our exact child")
        check(await BookbindLaunch.ready(local, pid: child.processIdentifier), "watchdog re-verifies owned child")
        child.terminate()
        await Task.detached { child.waitUntilExit() }.value
        check(!(await BookbindLaunch.ready(local, pid: child.processIdentifier)), "exited child no longer ready")
        if let server = ProcessInfo.processInfo.environment["BOOKBIND_QA_SERVER"] {
            guard let real = BookbindLaunch.availableEndpoint() else { fatalError("no local test port") }
            let exe = URL(fileURLWithPath: server)
            let run = await BookbindLaunch.startChild(exe, arguments: [], endpoint: real, log: nil,
                                                       path: exe.deletingLastPathComponent().path + ":/usr/bin:/bin")
            guard case .owned(let proc, _, _) = run else { fatalError("packaged server did not authenticate") }
            defer { if proc.isRunning { proc.terminate(); proc.waitUntilExit() } }
            var req = URLRequest(url: real.origin.appendingPathComponent("api/health"))
            req.setValue(real.secret, forHTTPHeaderField: "X-Bookbind-Session")
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            let (body, response) = try! await session.data(for: req)
            let state = try! JSONSerialization.jsonObject(with: body) as? [String:Any]
            check((response as? HTTPURLResponse)?.statusCode == 200 && state?["pid"] as? Int32 == proc.processIdentifier,
                  "native handshake and authenticated health match actual packaged server PID")
        }
        // Exercise the real persistent WebKit view without showing any windows
        // or asking for Finder access. The only test command has no native action.
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let engine = BookbindEngine()
        engine.startIfNeeded()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if engine.phase == .ready, engine.web.title == "unknown command" { break }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        check(engine.phase == .ready && engine.web.title == "unknown command", "real WK main-frame bridge replies after fragment is scrubbed")
        check(engine.web.url?.fragment == nil, "session absent from displayed document URL")
        let previous = engine.web
        let end = Date().addingTimeInterval(6)
        var failed = false
        while Date() < end {
            if case .failed = engine.phase { failed = true; break }
            try? await Task.sleep(nanoseconds: 80_000_000)
        }
        check(failed, "child exit invalidates session before automatic reconnection")
        check(previous !== engine.web, "terminated session does not retain previous WebKit bridge")
        engine.stop()
        check(engine.phase == .idle, "stop invalidates owned session")
    }
}
