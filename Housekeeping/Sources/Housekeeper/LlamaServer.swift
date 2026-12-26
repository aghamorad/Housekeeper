// Housekeeping — The housekeeper's runtime
//
// `ProcessRunner` is the wrong tool here, deliberately. It runs a program to
// completion and enforces a deadline, which is exactly the property a long-lived
// server must not have. This is the small supervisor that owns the other shape: one
// child process, started once, kept alive, spoken to over loopback.
//
// Running the model as a subprocess rather than linking the library is what lets
// this app stay a swiftc-only build with no third-party dependency, and it means a
// model that runs out of memory takes down a child process instead of the window.

import Foundation
import Combine
import Darwin

/// Chat messages, model-management commands and local API keys are not web
/// browsing traffic. No redirects, persisted credentials, cookies or HTTP cache.
final class PrivateModelTransport: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.urlCredentialStorage = nil
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.connectionProxyDictionary = ["HTTPEnable": false, "HTTPSEnable": false, "SOCKSEnable": false,
                                       "ProxyAutoConfigEnable": false, "ProxyAutoDiscoveryEnable": false]
        return URLSession(configuration: c, delegate: PrivateModelTransport(), delegateQueue: nil)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    /// The oMLX configuration specifies what its server *listens on*. A
    /// wildcard is not a request destination; a foreign address is not local.
    static func localServerURL(bindHost: String, port: Int, interfaceAddresses: () -> Set<String> = ownAddresses) -> URL? {
        guard (1...65535).contains(port) else { return nil }
        let host: String
        switch bindHost.lowercased() {
        case "127.0.0.1", "localhost", "0.0.0.0": host = "127.0.0.1"
        case "::", "::1", "[::]", "[::1]": host = "[::1]"
        default:
            guard interfaceAddresses().contains(bindHost) else { return nil }
            host = bindHost.contains(":") ? "[" + bindHost.replacingOccurrences(of: "%", with: "%25") + "]" : bindHost
        }
        return URL(string: "http://\(host):\(port)")
    }

    private static func ownAddresses() -> Set<String> {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var result = Set<String>()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let address = current.pointee.ifa_addr,
                  Int32(address.pointee.sa_family) == AF_INET || Int32(address.pointee.sa_family) == AF_INET6 else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                result.insert(String(cString: buf))
            }
        }
        return result
    }
}

@MainActor
final class LlamaServer: ObservableObject {

    enum State: Equatable {
        case idle
        case starting
        case ready(port: Int)
        case failed(String)

        var port: Int? {
            if case .ready(let port) = self { return port } else { return nil }
        }
    }

    enum Failure: LocalizedError {
        case notRunning
        case unreadableAnswer
        case rejected(String)

        var errorDescription: String? {
            switch self {
            case .notRunning: return "The housekeeper is not running yet."
            case .unreadableAnswer: return "The local model returned an empty or unreadable response."
            case .rejected(let reason): return reason
            }
        }
    }

    @Published private(set) var state: State = .idle

    private let runtimeOverride: URL?
    private let logOverride: URL?
    init(runtimeOverride: URL? = nil, logOverride: URL? = nil) {
        self.runtimeOverride = runtimeOverride
        self.logOverride = logOverride
    }
    private var process: Process?
    private var logHandle: FileHandle?
    private var launching: Task<Void, Never>?
    private var isStopping = false
    private var modelPath: String?

    /// The exact weights file currently served after /health has reported ready.
    /// A starting or stopped server is never advertised as occupying model RAM.
    var loadedModelPath: String? {
        guard case .ready = state, let modelPath else { return nil }
        return URL(fileURLWithPath: modelPath).standardizedFileURL.path
    }

    /// The runtime ships inside the bundle. It links nothing but system frameworks,
    /// so there is no pile of dylibs to sign beside it.
    static var executable: URL? {
        Bundle.main.url(forResource: "llama-server", withExtension: nil)
    }

    static var isAvailable: Bool { executable != nil }

    /// Deliberately kept: when a model refuses to load, this file is the difference
    /// between a fixable bug and a mystery. It is small and it is overwritten on
    /// every start, so it never accumulates.
    var logURL: URL {
        if let logOverride { return logOverride }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Housekeeping/llama-server.log")
    }

    /// Starts the server if it is not already up. Safe to call on every appearance
    /// of the housekeeper; every call after the first does nothing.
    func start(model: URL) {
        // A completed model upgrade must not keep serving the previous model.
        if modelPath == model.path {
            if case .ready = state { return }
            if case .starting = state { return }
        }
        launching?.cancel()
        if process != nil { stopAndWait() }
        process = nil
        isStopping = false
        modelPath = model.path

        guard let executable = runtimeOverride ?? Self.executable else {
            state = .failed("This copy of Housekeeping has no model runtime inside it, so the housekeeper cannot wake up. A fresh download of the app will have one.")
            return
        }
        guard FileManager.default.fileExists(atPath: model.path) else {
            state = .failed("The housekeeper's weights are not on disk yet.")
            return
        }

        state = .starting
        launching = Task { [weak self] in
            await self?.launch(executable: executable, model: model)
        }
    }

    func stop() {
        launching?.cancel()
        launching = nil
        guard let process else {
            state = .idle
            return
        }
        isStopping = true
        process.terminate()
    }

    /// Stops the server and waits for it to actually go. `terminate()` posts SIGTERM
    /// and returns, and a model that has just been asked to stop is still holding most
    /// of a gigabyte while it packs up. An app on its way out has nothing else to do
    /// with the next two seconds, so it waits rather than leaving the process — and
    /// the memory — behind with nothing left running that could reclaim it.
    func stopAndWait(timeout: TimeInterval = 3) {
        guard let process else {
            launching?.cancel()
            launching = nil
            state = .idle
            return
        }
        stop()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            usleep(50_000)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
    }

    /// One turn. `history` is already in OpenAI chat form, oldest first, and `system`
    /// carries the housekeeper's standing instructions.
    func complete(messages: [[String: String]], maxTokens: Int = 768) async throws -> String {
        guard let port = state.port,
              let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else {
            throw Failure.notRunning
        }

        let payload: [String: Any] = [
            "messages": messages,
            "max_tokens": maxTokens,
            // Explanations should track the supplied evidence closely.
            "temperature": 0.4,
            "top_p": 0.9,
            "repeat_penalty": 1.05,
            "stream": false,
            "chat_template_kwargs": ["enable_thinking": false],
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.timeoutInterval = 120

        let (data, response) = try await PrivateModelTransport.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.unreadableAnswer }
        let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard http.statusCode == 200 else {
            let error = (root?["error"] as? [String: Any])?["message"] as? String
            throw Failure.rejected("Local model request failed (HTTP \(http.statusCode)): \(String((error ?? "No error details returned.").prefix(500)))")
        }
        guard let choices = root?["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else { throw Failure.unreadableAnswer }

        let answer = Self.tidy(content)
        guard !answer.isEmpty else { throw Failure.unreadableAnswer }
        return answer
    }

    /// The same turn as `complete`, but published while it is being written:
    /// each element is the cumulative answer so far, read from the server's
    /// server-sent events. Cancelling the consumer cancels the request.
    func stream(messages: [[String: String]], maxTokens: Int = 768) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let port = state.port,
                          let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions") else {
                        throw Failure.notRunning
                    }
                    let payload: [String: Any] = [
                        "messages": messages,
                        "max_tokens": maxTokens,
                        "temperature": 0.65,
                        "top_p": 0.95,
                        "repeat_penalty": 1.05,
                        "stream": true,
                        "chat_template_kwargs": ["enable_thinking": false],
                    ]
                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONSerialization.data(withJSONObject: payload)
                    request.timeoutInterval = 120

                    let (bytes, response) = try await PrivateModelTransport.session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                    guard status == 200 else {
                        throw Failure.rejected("Local model stream failed (HTTP \(status)).")
                    }
                    var accumulated = ""
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        let chunk = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                        if chunk == "[DONE]" { break }
                        guard let data = chunk.data(using: .utf8),
                              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                              let choices = object["choices"] as? [[String: Any]],
                              let delta = choices.first?["delta"] as? [String: Any],
                              let piece = delta["content"] as? String else { continue }
                        accumulated += piece
                        continuation.yield(accumulated)
                    }
                    let answer = Self.tidy(accumulated)
                    guard !answer.isEmpty else { throw Failure.unreadableAnswer }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Launching

    private func launch(executable: URL, model: URL) async {
        guard !Task.isCancelled else { return }
        let port = Self.freePort()
        guard port > 0 else {
            state = .failed("Housekeeping could not find a free port for the housekeeper to listen on.")
            return
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = [
            "-m", model.path,
            "--host", "127.0.0.1",
            "--port", "\(port)",
            "--ctx-size", "8192",
            // Apple silicon hands layers to the GPU. An Intel Mac has no Metal
            // backend in llama.cpp, so asking for 999 layers there just makes the
            // runtime try and fall back; zero is the honest number, and every
            // core is better than half of them when the processor is doing the work.
            "--threads", "\(HardwareProfile.isAppleSilicon ? max(2, ProcessInfo.processInfo.activeProcessorCount / 2) : max(2, ProcessInfo.processInfo.activeProcessorCount - 1))",
            "--n-gpu-layers", HardwareProfile.isAppleSilicon ? "999" : "0",
            "--no-webui",
        ]

        // The log goes to a file rather than a pipe. A pipe nobody drains fills up
        // and then blocks the child mid-sentence, which looks exactly like a hang and
        // is not one.
        prepareLog()
        if let log = try? FileHandle(forWritingTo: logURL) {
            process.standardOutput = log
            process.standardError = log
            logHandle = log
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        process.terminationHandler = { [weak self] child in
            let pid = child.processIdentifier
            Task { @MainActor in
                guard self?.process?.processIdentifier == pid else { return }
                self?.childExited()
            }
        }

        guard !Task.isCancelled else {
            closeLog()
            return
        }
        do {
            try process.run()
        } catch {
            closeLog()
            state = .failed("The housekeeper's runtime would not start: \(error.localizedDescription)")
            return
        }

        self.process = process
        if Task.isCancelled {
            // A stop requested during process.run must not leave a hidden server.
            isStopping = true
            process.terminate()
            return
        }

        let becameReady = await waitUntilAnswering(port: port)
        guard self.process === process, !Task.isCancelled else { return }
        if becameReady && process.isRunning {
            state = .ready(port: port)
        } else if case .starting = state {
            if process.isRunning { process.terminate() }
            state = .failed("The housekeeper's runtime started but never became ready. Its log is at \(logURL.path).")
        }
    }

    /// llama-server answers 200 on `/health` once the model is loaded, and 503 while
    /// it is still reading the file. Model loading can take several seconds; the deadline
    /// is generous because a cold disk on an Intel Mac is not.
    private func waitUntilAnswering(port: Int) async -> Bool {
        guard let health = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        var request = URLRequest(url: health)
        request.timeoutInterval = 2
        // An Intel Mac loading a 4B model from a cold disk is slow, and 90
        // seconds is not a generous deadline there — it is a failure notice.
        let deadline = Date().addingTimeInterval(HardwareProfile.isAppleSilicon ? 90 : 240)

        while Date() < deadline {
            if Task.isCancelled { return false }
            if let (_, response) = try? await PrivateModelTransport.session.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode == 200 {
                return true
            }
            if process?.isRunning != true { return false }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    private func childExited() {
        process = nil
        closeLog()
        if isStopping {
            isStopping = false
            state = .idle
        } else if case .starting = state {
            state = .failed("The local runtime quit before the model finished loading. Check its runtime log and try again.")
        } else if case .ready = state {
            state = .failed("The housekeeper's runtime stopped. Closing and reopening the housekeeper will start it again.")
        }
    }

    private func closeLog() {
        try? logHandle?.close()
        logHandle = nil
    }

    private func prepareLog() {
        let manager = FileManager.default
        try? manager.createDirectory(
            at: logURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        manager.createFile(atPath: logURL.path, contents: nil)
    }

    /// Binding to port 0 and reading the port back is the only way to ask macOS for
    /// a port that is free right now. There is a gap between closing that socket and
    /// llama-server claiming it, which is why a failure to become ready is reported
    /// rather than assumed impossible.
    private static func freePort() -> Int {
        let descriptor = socket(AF_INET, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return 0 }
        defer { close(descriptor) }

        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)

        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return 0 }

        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(descriptor, $0, &length)
            }
        }
        guard named == 0 else { return 0 }

        return Int(UInt16(bigEndian: address.sin_port))
    }

    /// Qwen3 is a reasoning model, so a ` thinking` block can arrive ahead of the
    /// answer. Someone asking what a folder is does not want to read the deliberation
    /// first, so anything before the closing tag is dropped rather than shown.
    private static func tidy(_ text: String) -> String {
        var answer = text
        if let close = answer.range(of: "<｜end▁of▁thinking｜>") {
            answer = String(answer[close.upperBound...])
        }
        return answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
