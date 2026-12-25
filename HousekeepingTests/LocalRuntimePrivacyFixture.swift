import Foundation

// Only architecture information is needed by LlamaServer. The probe never inspects
// installed tools or contacts a real server. Both test files live in a scratch directory.
enum HardwareProfile { static let isAppleSilicon = true }

@main struct LocalRuntimePrivacyFixture {
    @MainActor static func main() async throws {
        let session = PrivateModelTransport.session
        let config = session.configuration
        precondition(config.urlCache == nil && config.urlCredentialStorage == nil && config.httpCookieStorage == nil)
        precondition(!config.httpShouldSetCookies && config.requestCachePolicy == .reloadIgnoringLocalCacheData)
        let url = URL(string: "http://127.0.0.1:8000/health")!
        let redirect = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil, headerFields: nil)!
        let task = session.dataTask(with: url)  // Deliberately never resumed.
        var callbackInvoked = false
        let guardDelegate = session.delegate as! PrivateModelTransport
        guardDelegate.urlSession(session, task: task, willPerformHTTPRedirection: redirect,
                                  newRequest: URLRequest(url: URL(string: "https://example.invalid/fixture")!)) { next in
            precondition(next == nil)
            callbackInvoked = true
        }
        precondition(callbackInvoked)
        task.cancel()
        let locals = { Set(["192.0.2.1", "2001:db8::1"]) }
        for (host, expected) in [("localhost", "127.0.0.1"), ("0.0.0.0", "127.0.0.1"), ("::", "[::1]"),
                                 ("[::1]", "[::1]"), ("192.0.2.1", "192.0.2.1"), ("2001:db8::1", "[2001:db8::1]")] {
            precondition(PrivateModelTransport.localServerURL(bindHost: host, port: 8000, interfaceAddresses: locals)?.absoluteString == "http://\(expected):8000")
        }
        for (host, port) in [("example.invalid", 8000), ("192.0.2.42", 80), ("localhost", 65536), ("::1", 0)] {
            precondition(PrivateModelTransport.localServerURL(bindHost: host, port: port, interfaceAddresses: locals) == nil)
        }
        print("PASS: credential, cache, cookie, redirect and bind-address policy")
        let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let model = scratch.appendingPathComponent("empty-model")
        try Data().write(to: model)
        let log = scratch.appendingPathComponent("runtime.log")
        let child = scratch.appendingPathComponent("immediate-exit")
        let script = "#!/bin/sh\nprintf '%s\\n' \"$2\" >> \"$0.runs\"\nexit 1\n"
        try script.write(to: child, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: child.path)
        let previous = scratch.appendingPathComponent("superseded")
        try Data().write(to: previous)
        let manager = LlamaServer(runtimeOverride: child, logOverride: log)
        manager.start(model: previous)
        manager.start(model: model)
        for _ in 0..<40 {
            if case .failed = manager.state { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let starts = try String(contentsOfFile: child.path + ".runs", encoding: .utf8).split(separator: "\n").map(String.init)
        guard starts == [model.path] else {
            print("FAIL: expected only latest model to start; observed \(starts.count) launches")
            exit(1)
        }
        guard case .failed = manager.state else {
            print("FAIL: child exited during model load, but the supervisor did not report failure")
            exit(1)
        }
        print("PASS: superseded load did not launch; early runtime exit gets a terminal failure")
    }
}
