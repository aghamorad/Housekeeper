import Darwin
import Foundation

/// Isolated Python virtual environment managed by MediaDock for tools that have no Homebrew formula (SpotDL).
enum MediaDockManagedVenv {
    static var spotdlRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MediaDock9/venv/spotdl", isDirectory: true)
    }

    static var spotdlBinPath: String {
        spotdlRootURL.appendingPathComponent("bin", isDirectory: true).path
    }

    static var spotdlPipPath: String {
        spotdlRootURL.appendingPathComponent("bin/pip").path
    }
}

enum RuntimeEnvironment {
    static var searchPaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var standard = HardwareProfile.orderedHomebrewBinPaths + [
            MediaDockManagedVenv.spotdlBinPath,
            "\(home)/.local/bin",
            "\(home)/.deno/bin",
            "\(home)/Library/Python/3.15/bin",
            "\(home)/Library/Python/3.14/bin",
            "\(home)/Library/Python/3.13/bin",
            "\(home)/Library/Python/3.12/bin",
            "\(home)/Library/Python/3.11/bin",
            "\(home)/Library/Python/3.10/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        // Fall back to Housekeeper's bundled universal (Intel + Apple Silicon)
        // ffmpeg/ffprobe so Intel Macs work immediately without Homebrew ffmpeg.
        if let bundled = HardwareProfile.bundledUniversalBinPath {
            standard.append(bundled)
        }
        let inherited = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        return Array(NSOrderedSet(array: standard + inherited)) as? [String] ?? standard + inherited
    }

    static var processEnvironment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPaths.joined(separator: ":")
        environment["PYTHONUNBUFFERED"] = "1"
        environment["NO_COLOR"] = "1"
        return environment
    }

    static func locate(_ executable: String) -> String? {
        for directory in searchPaths {
            let path = (directory as NSString).appendingPathComponent(executable)
            if FileManager.default.isExecutableFile(atPath: path),
               HardwareProfile.isExecutableCompatibleWithCurrentArch(path) {
                return path
            }
        }
        return nil
    }
}

struct ShortCommandResult {
    let status: Int32
    let output: String
}

// One background reader per launched child. Drain as it runs; never wait for
// EOF from an unrelated descendant that kept a copy of the write descriptor.
private func readOwnedProcess(_ process: Process, pipe: Pipe, deadline: TimeInterval? = nil,
                              consume: (Data) -> Void) -> Bool {
    let fd = pipe.fileHandleForReading.fileDescriptor
    let flags = fcntl(fd, F_GETFL)
    guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
        if process.isRunning { signalOwned(process, SIGKILL) }
        return false
    }
    defer { try? pipe.fileHandleForReading.close() }
    var buf = [UInt8](repeating: 0, count: 16_384)
    var postExitChunks = 0
    var timedOut = false
    while true {
        let alive = process.isRunning
        if alive, !timedOut, let deadline, ProcessInfo.processInfo.systemUptime >= deadline {
            timedOut = true
            signalOwned(process, SIGKILL)
        }
        if timedOut, let deadline, ProcessInfo.processInfo.systemUptime > deadline + 1 { return false }
        let count = read(fd, &buf, buf.count)
        if count > 0 {
            consume(Data(buf.prefix(count)))
            if !alive { postExitChunks += 1; if postExitChunks >= 64 { break } }
        } else if count < 0 && errno == EINTR { continue }
        else if !alive { break }
        else if count == 0 { Thread.sleep(forTimeInterval: 0.08) }
        else {
            var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            _ = poll(&entry, 1, 100)
        }
    }
    return !timedOut
}

private func signalOwned(_ process: Process, _ sig: Int32) {
    guard process.isRunning else { return }
    let pid = process.processIdentifier
    guard pid > 1 else { return }
    // A group signal is safe only when the owned child is the group leader.
    _ = kill(getpgid(pid) == pid ? -pid : pid, sig)
}

func runShortCommand(_ executable: String, _ arguments: [String], timeout: TimeInterval = 8) -> ShortCommandResult {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    process.environment = RuntimeEnvironment.processEnvironment
    process.standardOutput = pipe.fileHandleForWriting
    process.standardError = pipe.fileHandleForWriting
    process.standardInput = FileHandle.nullDevice
    do {
        try process.run()
        try? pipe.fileHandleForWriting.close()
        var data = Data(), truncated = false
        let finished = readOwnedProcess(process, pipe: pipe, deadline: ProcessInfo.processInfo.systemUptime + timeout) { chunk in
            let count = min(chunk.count, 262_144 - data.count)
            data.append(chunk.prefix(count))
            if count < chunk.count { truncated = true }
        }
        guard finished else { return ShortCommandResult(status: -2, output: "Version check timed out or could not read output.") }
        guard !truncated else { return ShortCommandResult(status: -3, output: "Version check output exceeded the limit.") }
        return ShortCommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    } catch { return ShortCommandResult(status: -1, output: error.localizedDescription) }
}

enum DependencyScanner {
    static func scan() async -> [DependencyStatus] {
        await Task.detached(priority: .utility) {
            let brewPath = RuntimeEnvironment.locate("brew")
            let uvPath = RuntimeEnvironment.locate("uv")
            let pipxPath = RuntimeEnvironment.locate("pipx")

            async let brewFormulaSet: Set<String> = {
                guard let brewPath else { return [] }
                let result = runShortCommand(brewPath, ["list", "--formula", "-1"])
                guard result.status == 0 else { return [] }
                return Set(
                    result.output
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                        .filter { !$0.isEmpty }
                )
            }()

            async let uvTools: Set<String> = {
                guard let uvPath else { return [] }
                let result = runShortCommand(uvPath, ["tool", "list"])
                guard result.status == 0 else { return [] }
                return BrowserCookieProbe.parseUVManagedTools(result.output)
            }()

            async let pipxPackages: Set<String> = {
                guard let pipxPath else { return [] }
                let result = runShortCommand(pipxPath, ["list", "--short"])
                return BrowserCookieProbe.parsePipxManagedPackages(result.output)
            }()

            let installedBrewFormulas = await brewFormulaSet
            let installedUVTools = await uvTools
            let installedPipxPackages = await pipxPackages
            let managedVenvBin = MediaDockManagedVenv.spotdlBinPath

            return await withTaskGroup(of: (Int, DependencyStatus).self) { group in
                for (index, dependency) in DependencyID.allCases.enumerated() {
                    group.addTask {
                        let path = RuntimeEnvironment.locate(dependency.commandName)
                        let version: String?
                        if let path {
                            do {
                                var versionArguments = dependency.versionArguments
                                if dependency == .gamdl {
                                    versionArguments = try GamdlTempDirectory.arguments(preparingDirectory: true) + versionArguments
                                }
                                let result = runShortCommand(path, versionArguments)
                                version = result.status == 0 ? result.output
                                    .split(whereSeparator: \.isNewline)
                                    .first
                                    .map(String.init)?
                                    .trimmingCharacters(in: .whitespacesAndNewlines) : nil
                            } catch {
                                version = nil
                            }
                        } else {
                            version = nil
                        }

                        let manager: InstallManager
                        if let path, let bundledDir = HardwareProfile.bundledUniversalBinPath, path.hasPrefix(bundledDir) {
                            manager = .bundled
                        } else if let path, path.hasPrefix(managedVenvBin) {
                            manager = .appVenv
                        } else if dependency == .homebrew, path != nil {
                            manager = .homebrew
                        } else if let formula = dependency.brewFormula, path != nil,
                                  installedBrewFormulas.contains(formula.lowercased()) {
                            manager = .homebrew
                        } else if let package = dependency.pythonPackage, path != nil,
                                  installedUVTools.contains(package.lowercased()) {
                            manager = .uv
                        } else if let package = dependency.pythonPackage, path != nil,
                                  installedPipxPackages.contains(package.lowercased()) {
                            manager = .pipx
                        } else if path != nil {
                            manager = .external
                        } else {
                            manager = .unknown
                        }

                        return (index, DependencyStatus(id: dependency, path: path, version: version, manager: manager))
                    }
                }

                var indexed: [(Int, DependencyStatus)] = []
                for await pair in group {
                    indexed.append(pair)
                }
                return indexed.sorted(by: { $0.0 < $1.0 }).map(\.1)
            }
        }.value
    }
}

@MainActor
final class CommandRunner: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var progress: Double?
    @Published private(set) var currentItem = "Idle"
    @Published private(set) var activeCommand = "No command is running."
    @Published private(set) var entries: [LogEntry] = []
    @Published private(set) var lastRunLines: [String] = []
    @Published private(set) var lastExitCode: Int32?
    @Published private(set) var lastWasCancelled = false

    var onBatchFinished: ((Bool) -> Void)?

    private var queue: [CommandSpec] = []
    private var process: Process?
    private var outputBuffer = Data()
    private var discardedLine = false
    private var cancelled = false

    func run(_ commands: [CommandSpec]) {
        guard !isRunning, !commands.isEmpty else { return }
        queue = commands
        cancelled = false
        lastWasCancelled = false
        lastExitCode = nil
        lastRunLines.removeAll()
        progress = nil
        isRunning = true
        append("Starting \(commands.count == 1 ? "command" : "a \(commands.count)-command batch").", kind: .info)
        runNext()
    }

    func stop() {
        guard isRunning, !cancelled, let process else { return }
        cancelled = true
        lastWasCancelled = true
        append("Stop requested. Sending an interrupt so the tool can clean up its partial work.", kind: .error)
        signalOwned(process, SIGINT)
        for (delay, sig) in [(0.8, SIGTERM), (1.8, SIGKILL)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak process] in
                guard let self, let process, self.process === process, self.cancelled else { return }
                signalOwned(process, sig)
            }
        }
    }

    func clear() {
        guard !isRunning else { return }
        entries.removeAll()
        lastRunLines.removeAll()
        progress = nil
        currentItem = "Idle"
        activeCommand = "No command is running."
        lastExitCode = nil
        lastWasCancelled = false
    }

    var plainTextLog: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return entries.map { "[\(formatter.string(from: $0.date))] \($0.text)" }.joined(separator: "\n")
    }

    private func runNext() {
        guard !queue.isEmpty else {
            completeBatch(success: !cancelled)
            return
        }

        let command = queue.removeFirst()
        activeCommand = command.displayCommand
        currentItem = command.name
        progress = nil
        append("$ \(command.displayCommand)", kind: .command)
        append(command.explanation, kind: .info)

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.environment = RuntimeEnvironment.processEnvironment
        process.standardOutput = pipe.fileHandleForWriting
        process.standardError = pipe.fileHandleForWriting
        process.standardInput = FileHandle.nullDevice
        self.process = process
        outputBuffer.removeAll(keepingCapacity: true)
        discardedLine = false
        do {
            try process.run()
            try? pipe.fileHandleForWriting.close()
            DispatchQueue.global(qos: .utility).async { [weak self] in
                let finished = readOwnedProcess(process, pipe: pipe) { data in
                    // Backpressure: verbose children cannot flood the main queue.
                    DispatchQueue.main.sync {
                        guard let self, self.process === process else { return }
                        self.consume(data)
                    }
                }
                DispatchQueue.main.async {
                    guard let self, self.process === process else { return }
                    self.endLine()
                    self.commandFinished(status: finished ? process.terminationStatus : -1)
                }
            }
        } catch {
            append("Could not launch command: \(error.localizedDescription)", kind: .error)
            commandFinished(status: -1)
        }
    }

    private func consume(_ data: Data) {
        for byte in data {
            if byte == 10 || byte == 13 { endLine(); continue }
            if discardedLine { continue }
            if outputBuffer.count == 8192 {
                discardedLine = true
                outputBuffer.removeAll(keepingCapacity: true)
            } else { outputBuffer.append(byte) }
        }
    }

    private func endLine() {
        defer { outputBuffer.removeAll(keepingCapacity: true); discardedLine = false }
        if discardedLine { append("[Long console line omitted]", kind: .info); return }
        guard !outputBuffer.isEmpty else { return }
        let line = Self.privateDisplay(stripANSI(String(decoding: outputBuffer, as: UTF8.self)).trimmingCharacters(in: .whitespacesAndNewlines))
        guard !line.isEmpty else { return }
        append(line, kind: lineLooksLikeError(line) ? .error : .output)
        updateProgress(from: line)
    }

    private static func privateDisplay(_ value: String) -> String {
        if value.range(of: #"(?i)(?:\b(?:authorization|proxy-authorization|set-cookie|cookie|password|passwd|(?:access[_-]?)?token|api[_-]?key|secret)\s*[:=]|\bbearer\s+|--(?:password|token|api-key|secret|cookies-path)\s+)"#, options: .regularExpression) != nil {
            return "[Private console line omitted]"
        }
        return value.replacingOccurrences(of: #"(?i)https?://[^\s'\"<>]+"#, with: "[link]", options: .regularExpression)
            .replacingOccurrences(of: NSHomeDirectory() + "/", with: "~/")
    }

    private func updateProgress(from line: String) {
        let percentPattern = #"(?<!\d)(\d{1,3}(?:\.\d+)?)%"#
        if let range = line.range(of: percentPattern, options: .regularExpression) {
            let token = String(line[range]).dropLast()
            if let value = Double(token), value >= 0, value <= 100 {
                progress = value / 100
            }
        }

        let meaningfulPrefixes = ["[download] Downloading", "Downloaded", "Found", "Processing", "Searching", "Track", "Song", "Album"]
        if meaningfulPrefixes.contains(where: { line.localizedCaseInsensitiveContains($0) }) {
            currentItem = String(line.prefix(180))
        }
    }

    private func commandFinished(status: Int32) {
        process = nil
        lastExitCode = status
        if status == 0 && !cancelled {
            append("Command finished successfully.", kind: .success)
            runNext()
        } else {
            let message = cancelled ? "Command stopped by the user." : "Command exited with status \(status). The remaining batch was not run."
            append(message, kind: .error)
            completeBatch(success: false)
        }
    }

    private func completeBatch(success: Bool) {
        queue.removeAll()
        isRunning = false
        progress = success ? 1 : progress
        currentItem = success ? "Finished" : (cancelled ? "Stopped" : "Needs attention")
        append(success ? "All requested work is complete." : "Work ended before completion.", kind: success ? .success : .error)
        onBatchFinished?(success)
    }

    private func append(_ text: String, kind: LogKind) {
        let text = Self.privateDisplay(text)
        entries.append(LogEntry(date: Date(), text: text, kind: kind))
        lastRunLines.append(text)
        if entries.count > 5_000 { entries.removeFirst(entries.count - 5_000) }
        if lastRunLines.count > 2_000 { lastRunLines.removeFirst(lastRunLines.count - 2_000) }
    }

    private func stripANSI(_ value: String) -> String {
        value.replacingOccurrences(of: #"\u{001B}\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
    }

    private func lineLooksLikeError(_ line: String) -> Bool {
        let lower = line.lowercased()
        return lower.contains("error") || lower.contains("failed") || lower.contains("traceback") || lower.contains("timed out")
    }
}
