import Foundation

private enum TestFailure: Error, CustomStringConvertible {
    case assertion(String)

    var description: String {
        switch self {
        case .assertion(let message): return message
        }
    }
}

@main
struct SafetyTests {
    static func main() async throws {
        let fileManager = FileManager.default
        let testRoot = fileManager.temporaryDirectory
            .appendingPathComponent("HousekeepingSafetyTests-\(UUID().uuidString)", isDirectory: true)
        let home = testRoot.appendingPathComponent("Home", isDirectory: true)
        // Taken from the engine rather than spelled out here, so the test fails
        // if quarantine ever drifts back into a folder the user cannot see.
        let quarantine = CleanupEngine.quarantineURL(homeDirectory: home)

        try fileManager.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: testRoot) }

        // Deterministic, read-only assistant responses must use observed data.
        typealias Review = HousekeeperConversation.Review
        try expect(Review.match("Can you check my computer and see if our workflows and permissions are correct?") == .whole, "Workflow review")
        try expect(Review.match("How do permissions work?") == nil, "General explanation should stay in chat")
        try expect(Review.storage.report(context: nil).contains("unavailable"), "Missing capacity must stay unknown")
        try expect(HousekeeperModel.suggested(memory: 16 << 30, arm: false) == .qwen15b, "Compact Intel recommendation")
        try expect(HousekeeperModel.suggested(memory: 16 << 30, arm: true) == .qwen4b, "Apple silicon recommendation")
        try expect(HousekeeperModel.suggested(memory: 4 << 30, arm: true) == .gemma1b, "Low memory recommendation")
        let mlxFixture = home.appendingPathComponent(".mlx-lm/models", isDirectory: true)
        try fileManager.createDirectory(at: mlxFixture, withIntermediateDirectories: true)
        let modelLocations = HousekeeperConversation.readOnlyAnswer(
            for: "Where are my models?", home: home, fileManager: fileManager
        ) ?? ""
        try expect(modelLocations.contains(mlxFixture.path), "Model-location help must report an existing MLX directory.")
        try expect(!modelLocations.contains("• Ollama:"), "Model-location help must not invent missing runtimes.")
        try expect(modelLocations.contains("not evidence that weights are loaded"), "Stored weights must not be confused with RAM residency.")
        try expect(HousekeeperConversation.readOnlyAnswer(for: "What can you do?")?.contains("Disk Browser") == true,
                   "Built-in app navigation works without model weights.")
        try expect(HousekeeperConversation.readOnlyAnswer(for: "What is 2 + 2?") == nil,
                   "Unrelated questions must not be handled by fake canned answers.")
        try expect(HousekeeperConversation.readOnlyAnswer(for: "What can you do about a full disk?") == nil,
                   "Open-ended questions must reach the model instead of the generic tool list.")

        // A word that happens to equal a folder name may not turn a general
        // question into a folder question. "What is 17 times 23?" used to be
        // answered with a list of folders named 23.
        let folderRequest = HousekeeperFolderEvidence.Request(
            focusedPath: nil,
            locations: [.init(path: home.appendingPathComponent("sessions/2026/10/23").path)],
            home: home.path
        )
        try expect(HousekeeperFolderEvidence.inspect(question: "What is 17 times 23?", request: folderRequest) == nil,
                   "Bare words matching a folder name must not hijack general questions.")
        try expect(HousekeeperFolderEvidence.inspect(question: "Explain the folder at \(home.path)/sessions/2026/10/23", request: folderRequest) != nil,
                   "An explicit path must still produce folder evidence.")

        // Privacy-clean troubleshooting playbooks & live diagnostic parsers.
        let playbooksURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Housekeeping/Resources/TroubleshootingPlaybooks.json")
        let playbooksRaw = try String(contentsOf: playbooksURL, encoding: .utf8).lowercased()
        let additionalPrivateMarkers = (ProcessInfo.processInfo.environment["HOUSEKEEPER_PRIVATE_MARKERS"] ?? "")
            .split(separator: "\n").map { $0.lowercased() }
        let forbiddenMarkers = ["192.168.", "@icloud.com", "@gmail.com", "/users/", "/volumes/"] + additionalPrivateMarkers
        for forbidden in forbiddenMarkers {
            try expect(!playbooksRaw.contains(forbidden), "Playbooks must not contain local private identifiers.")
        }
        let playbooks = HousekeeperPlaybooks.load(from: playbooksURL)
        try expect(playbooks.count >= 9, "All bundled macOS troubleshooting playbooks must decode cleanly.")
        try expect(HousekeeperPlaybooks.match(question: "My pointer won't drag across Thunderbolt with Universal Control", in: playbooks).first?.id == "universal-control-stuck",
                   "Universal Control questions must retrieve the Universal Control playbook.")
        try expect(HousekeeperPlaybooks.match(question: "Why is CoreAudio crackling in my headphones?", in: playbooks).first?.id == "audio-crackle-coreaudio",
                   "Audio crackle questions must retrieve the CoreAudio playbook.")
        try expect(HousekeeperPlaybooks.match(question: "What is the capital of France?", in: playbooks).isEmpty,
                   "Unrelated general questions must not inject troubleshooting playbooks.")
        let ucMessages = HousekeeperConversation.messages(context: nil, history: [], question: "Universal Control pointer won't move even with Thunderbolt")
        try expect(ucMessages.first?["content"]?.contains("NoUSB") == true,
                   "Matched playbook guidance must reach the model system context.")
        let generalMessages = HousekeeperConversation.messages(context: nil, history: [], question: "Explain photosynthesis simply")
        try expect(generalMessages.first?["content"]?.contains("VERIFIED APP HELP") != true,
                   "General questions must stay free of app/Mac playbook context.")

        try expect(HousekeeperDiagnostics.ProbeKind.match("Check Universal Control why my pointer won't drag") == .universalControl,
                   "Universal Control probe matcher should trigger on pointer/Universal Control issues.")
        try expect(HousekeeperDiagnostics.ProbeKind.match("Why won't my Mac sleep and fans are loud?") == .sleepAndThermal,
                   "Sleep & thermal probe matcher should trigger on sleep/fan questions.")
        try expect(HousekeeperDiagnostics.ProbeKind.match("Explain what a router is") == nil,
                   "Conceptual questions must not trigger live Mac probes.")
        let ucDisabled = HousekeeperDiagnostics.parseUniversalControlDefaults("{\n    Disable = 1;\n}")
        try expect(ucDisabled.isDisabled && !ucDisabled.magicEdgesDisabled, "Defaults parser must catch Disable = 1.")
        try expect(HousekeeperDiagnostics.parseUniversalControlLogSummary("RPErrorDomain (-71143) ECONNRESET")?.contains("ECONNRESET") == true,
                   "Log parser must flag ECONNRESET peer resets.")
        try expect(HousekeeperDiagnostics.parseAudioHALPlugins(systemPlugins: ["AppleTimeSyncAudioClock.driver", "BlackHole2ch.driver"], userPlugins: []).contains("BlackHole2ch.driver"),
                   "Audio HAL parser must list third-party plugins while ignoring Apple built-ins.")
        try expect(HousekeeperDiagnostics.parseSleepAssertions("   pid 412(caffeinate): [0x001] 00:05:00 PreventUserIdleSystemSleep named: \"Keeping Mac awake\"")?.processName == "caffeinate",
                   "Sleep assertion parser must surface user sleep blockers.")
        try expect(HousekeeperDiagnostics.parseTopCPUProcesses(" 82.4 /Applications/Demo.app/Contents/MacOS/Demo\n  1.2 /usr/sbin/syslogd\n").first == "Demo (82%)",
                   "CPU parser must include busy processes and filter idle daemons.")

        try expect(HousekeeperPlaybooks.match(question: "Why does System Settings Accessibility keep popping up from macos-mcp?", in: playbooks).first?.id == "ai-agent-mcp-wiring-popups",
                   "MCP wiring and Accessibility popup questions must retrieve the ai-agent-mcp-wiring-popups playbook.")
        try expect(HousekeeperPlaybooks.match(question: "Why is my LaunchAgent exiting with exit 255?", in: playbooks).first?.id == "launchagent-exit-codes-and-mcp-ram",
                   "LaunchAgent exit code questions must retrieve the launchagent-exit-codes-and-mcp-ram playbook.")
        try expect(HousekeeperPlaybooks.match(question: "Why is Screen Recording missing in macOS 27 permission split?", in: playbooks).first?.id == "macos-permission-split-automation",
                   "Permission split questions must retrieve the macos-permission-split-automation playbook.")
        try expect(HousekeeperPlaybooks.match(question: "How do I fix dangling symlink drift after unplugging my external drive?", in: playbooks).first?.id == "universal-skills-sync-and-dangling-links",
                   "Skills sync and dangling symlink questions must retrieve the universal-skills-sync-and-dangling-links playbook.")
        try expect(HousekeeperDiagnostics.ProbeKind.match("System Settings keeps popping up from macos-mcp") == .agentWiring,
                   "Agent wiring probe matcher must trigger on macos-mcp / popup loop questions.")
        let dirtyWiring = HousekeeperDiagnostics.parseAgentWiringIssues(
            fileName: "~/.hermes/profiles/example/config.yaml",
            content: """
            # commented macos-mcp should be ignored
            mcp_servers:
              macos-mcp:
                command: uvx
              open-skydive:
                command: /nonexistent/openskydive
              open-computer-use:
                command: /opt/homebrew/bin/open-computer-use
              cua-driver:
                command: /Applications/CuaDriver.app/Contents/MacOS/cua-driver
                args: ["mcp"]
            base_url: http://127.0.0.1:18434/v1
            """
        )
        try expect(dirtyWiring.count == 5, "Agent wiring parser must catch macos-mcp, open-skydive, wrapper path, missing --legacy-mcp, and retired 18434 endpoint (got \(dirtyWiring.count)).")
        let cleanWiring = HousekeeperDiagnostics.parseAgentWiringIssues(
            fileName: "~/.claude.json",
            content: """
            {"mcpServers":{"open-computer-use":{"command":"/opt/homebrew/lib/node_modules/open-computer-use/dist/Open Computer Use.app/Contents/MacOS/OpenComputerUse","args":["mcp"]},"cua-driver":{"command":"/Applications/CuaDriver.app/Contents/MacOS/cua-driver","args":["mcp","--legacy-mcp"]}}}
            """
        )
        try expect(cleanWiring.isEmpty, "Clean MCP wiring must produce zero findings.")
        let retryNote = HousekeeperDiagnostics.parseMCPRetryWarnings(
            logName: "mcp-stderr.log",
            logContent: "===== starting MCP server 'macos-mcp' =====\nMissing permissions: Accessibility. Opening System Preferences."
        )
        try expect(retryNote?.contains("1 macos-mcp") == true && retryNote?.contains("1 Accessibility") == true,
                   "MCP log parser must count macos-mcp starts and Accessibility popup warnings.")

        // AI Workstation Auditor & Safe Preview-Apply regression tests (public, privacy-clean)
        let yamlSample = """
        mcp_servers:
          macos-mcp:
            command: /opt/homebrew/bin/uvx
            args:
              - macos-mcp
          open-computer-use:
            command: /opt/homebrew/bin/open-computer-use
            args:
              - mcp
        """
        let yamlFindings = AIWorkstationAuditor.analyzeConfigContent(
            filePath: "/tmp/config.yaml",
            displayPath: "~/.hermes/profiles/sample/config.yaml",
            content: yamlSample,
            nativeOCUAvailable: true
        )
        try expect(yamlFindings.contains(where: { $0.fixProposal?.kind == .removeMacOSMCP }),
                   "AIWorkstationAuditor must propose safe removal of macos-mcp.")
        try expect(yamlFindings.contains(where: { $0.fixProposal?.kind == .useDirectOpenComputerUse }),
                   "AIWorkstationAuditor must propose direct OpenComputerUse binary.")
        let patchedYAML = AIWorkstationAuditor.applyTransform(kind: .removeMacOSMCP, content: yamlSample)?.content ?? ""
        try expect(!patchedYAML.contains("macos-mcp") && patchedYAML.contains("open-computer-use"),
                   "Removing macos-mcp must leave sibling MCP servers intact.")

        let tomlSample = """
        [mcp_servers.cua-driver]
        command = "/Applications/CuaDriver.app/Contents/MacOS/cua-driver"
        args = ["mcp"]

        [mcp_servers.open-skydive]
        command = "/tmp/openskydive"
        args = ["mcp"]
        """
        let fixedFlag = AIWorkstationAuditor.applyTransform(kind: .addLegacyMCPFlag, content: tomlSample)?.content ?? ""
        try expect(fixedFlag.contains("[\"--legacy-mcp\"]") == false && fixedFlag.contains("[\"mcp\", \"--legacy-mcp\"]"),
                   "addLegacyMCPFlag must append --legacy-mcp to cua-driver args.")
        let removedSkydive = AIWorkstationAuditor.applyTransform(kind: .removeOpenSkydive, content: tomlSample)?.content ?? ""
        try expect(!removedSkydive.contains("open-skydive") && removedSkydive.contains("cua-driver"),
                   "removeOpenSkydive must drop only the retired section.")

        let dshSample = """
        - insert:
            - id: mcp-open-skydive
              name: '@example/mcp'
              config:
                command: "/tmp/openskydive"
            - id: mcp-obscura
              name: '@example/mcp'
        """
        let removedDSH = AIWorkstationAuditor.applyTransform(kind: .removeOpenSkydive, content: dshSample)?.content ?? ""
        try expect(!removedDSH.contains("open-skydive") && removedDSH.contains("mcp-obscura"),
                   "removeOpenSkydive must cleanly drop the YAML list entry only.")

        let psGroups = AIWorkstationAuditor.parseRunningMCPServices(psOutput: """
          200 100 102400 /Applications/Hermes.app/Contents/MacOS/Hermes
          201 200  20480 /opt/homebrew/bin/OpenComputerUse mcp
          202 200  10240 /opt/homebrew/bin/obscura mcp --allow-private-network
        """)
        try expect(psGroups.count == 1 && psGroups[0].ownerName == "Hermes Agent" && psGroups[0].processCount == 2,
                   "Service parser must group MCP children under their owning host app.")

        // MCP waste flags: target app closed (DaVinci Resolve) & duplicate spawns under one parent
        let wasteGroups = AIWorkstationAuditor.parseRunningMCPServices(
            psOutput: """
              300 1 102400 /Applications/Hermes.app/Contents/MacOS/Hermes
              301 300 163840 /opt/homebrew/bin/python3 /opt/tools/davinci-resolve-mcp/src/server.py
              302 300  24576 /opt/homebrew/bin/obscura mcp --allow-private-network
              303 300  24576 /opt/homebrew/bin/obscura mcp --allow-private-network
            """,
            configRegistrations: [
                "DaVinci Resolve": ["~/.hermes/config.yaml"],
                "Obscura": ["~/.hermes/config.yaml", "~/.hermes/profiles/extra/config.yaml"]
            ]
        )
        try expect(wasteGroups.count == 1, "Waste test should group under Hermes Agent.")
        let closedFlag = wasteGroups[0].wasteFlags.first { $0.kind == .targetAppClosed }
        let dupFlag = wasteGroups[0].wasteFlags.first { $0.kind == .duplicateSpawn }
        try expect(closedFlag != nil && closedFlag?.serverLabel == "DaVinci Resolve" && closedFlag?.registeredInConfigs.contains("~/.hermes/config.yaml") == true,
                   "MCP auditor must flag davinci-resolve-mcp when DaVinci Resolve is closed and show registering config.")
        try expect(dupFlag != nil && dupFlag?.serverLabel == "Obscura" && dupFlag?.whyThisHappens.contains("stdio") == true,
                   "MCP auditor must flag duplicate MCP spawns under one parent with plain-English explanation.")

        let stuck = AIWorkstationAuditor.parseStuckLaunchAgents(launchctlOutput: """
        PID\tStatus\tLabel
        -\t255\tcom.example.remote-tunnel
        -\t1\tcom.apple.ignore-me
        27915\t-15\tcom.example.restarted-ok
        -\t127\tcom.example.missing-bin
        """)
        try expect(stuck.count == 2 && stuck.first(where: { $0.label == "com.example.remote-tunnel" })?.explanation.contains("255") == true,
                   "LaunchAgent parser must ignore com.apple.* and restarted-SIGTERM agents, and explain non-zero exit codes.")

        // Fast-looping (<60s) & stderr-enriched LaunchAgent diagnostics
        let diagAgents = AIWorkstationAuditor.parseLaunchAgentDiagnostics(
            launchctlOutput: """
            PID\tStatus\tLabel
            -\t255\tcom.example.ssh-bridge
            -\t1\tcom.example.volume-sync
            """,
            plists: [
                "com.example.ssh-bridge": AILaunchAgentPlistInfo(
                    label: "com.example.ssh-bridge",
                    displayPath: "~/Library/LaunchAgents/com.example.ssh-bridge.plist",
                    throttleInterval: 20,
                    keepAlive: true,
                    startInterval: nil,
                    standardErrorPath: "/tmp/ssh-bridge.err",
                    lastStderrLine: "ssh: connect to host peer.local port 22: Operation timed out"
                ),
                "com.example.volume-sync": AILaunchAgentPlistInfo(
                    label: "com.example.volume-sync",
                    displayPath: "~/Library/LaunchAgents/com.example.volume-sync.plist",
                    throttleInterval: nil,
                    keepAlive: false,
                    startInterval: 600,
                    standardErrorPath: "/tmp/volume-sync.err",
                    lastStderrLine: "PermissionError: [Errno 1] Operation not permitted"
                )
            ]
        )
        let fastLoop = diagAgents.first { $0.label == "com.example.ssh-bridge" }
        let permErr = diagAgents.first { $0.label == "com.example.volume-sync" }
        try expect(fastLoop?.issueKind == .failingFastLoop && fastLoop?.isHarmless == false && fastLoop?.explanation.contains("300s+") == true && fastLoop?.lastStderrLine?.contains("timed out") == true,
                   "LaunchAgent diagnostics must flag fast-looping (<60s) offline SSH agents, surface last stderr, and recommend 300s+.")
        try expect(permErr?.isHarmless == true && permErr?.explanation.contains("PermissionError") == true,
                   "LaunchAgent diagnostics must translate periodic PermissionError failures plainly and mark low-frequency runs harmless.")

        // Readable Python / VoiceStudio / AI worker classification (Fix 1)
        let mossWorker = ProcessKnowledge.classifyWorker(
            name: "python3.11",
            execPath: "/opt/venv/bin/python",
            args: ["python", "/Library/Application Support/VoiceStudio/engines/fish-clone/moss_clone_sidecar.py"],
            memoryBytes: 4_500_000_000,
            cpuShare: 0.0
        )
        try expect(mossWorker?.displayName == "VoiceStudio · MOSS-MLX" && mossWorker?.workerKind == .voiceStudioSidecar,
                   "moss_clone_sidecar.py must classify as VoiceStudio · MOSS-MLX, never python3.11.")

        let omniWorker = ProcessKnowledge.classifyWorker(
            name: "python3.11",
            execPath: "/opt/venv/bin/python",
            args: ["python", "/Library/Application Support/VoiceStudio/engines/omnivoice/sidecar.py"],
            memoryBytes: 2_000_000_000
        )
        try expect(omniWorker?.displayName == "VoiceStudio · OmniVoice",
                   "OmniVoice sidecar must classify as VoiceStudio · OmniVoice.")

        let whisperWorker = ProcessKnowledge.classifyWorker(
            name: "python3.11",
            execPath: "/opt/venv/bin/python",
            args: ["python", "/Library/Application Support/VoiceStudio/engines/mlx-whisper/worker.py"],
            memoryBytes: 1_200_000_000
        )
        try expect(whisperWorker?.displayName == "VoiceStudio · Whisper",
                   "VoiceStudio mlx-whisper worker must classify as VoiceStudio · Whisper.")

        let vsBackend = ProcessKnowledge.classifyWorker(
            name: "uvicorn",
            execPath: "/Library/Application Support/VoiceStudio/runtime/project/.venv/bin/python",
            args: ["python", "-m", "uvicorn", "main:app", "--app-dir", "backend", "--host", "127.0.0.1", "--port", "3900"],
            memoryBytes: 1_800_000_000
        )
        try expect(vsBackend?.displayName == "VoiceStudio Backend" && vsBackend?.workerKind == .voiceStudioBackend,
                   "VoiceStudio uvicorn main:app on port 3900 must classify as VoiceStudio Backend.")

        let genericPy = ProcessKnowledge.classifyWorker(
            name: "python3.11",
            execPath: "/usr/bin/python3",
            args: ["python3", "-u", "/tmp/scripts/render_audiobook.py", "--chapters", "1"],
            memoryBytes: 96 * 1_048_576
        )
        try expect(genericPy?.displayName == "Python · render_audiobook.py",
                   "Generic heavy Python workers (>=64 MB) must show their script filename, never bare python3.11.")

        // WebKit true owner resolution via lsappinfo parser (Fix 2)
        let geminiWK = ProcessKnowledge.parseLSAppInfoWebKitOwner(
            lsappinfoOutput: "\"Gemini Web Content\" ASN:0x0-0x1586585:\n    bundleID=\"com.apple.WebKit.WebContent\"",
            processName: "com.apple.WebKit.WebContent"
        )
        try expect(geminiWK?.ownerApp == "Gemini" && geminiWK?.displayName == "Gemini · Web View",
                   "Gemini Web Content must resolve to Gemini · Web View, never Safari Web Pages.")

        let driveGPU = ProcessKnowledge.parseLSAppInfoWebKitOwner(
            lsappinfoOutput: "\"Google Drive Graphics and Media\" ASN:0x0-0x3b03b:\n    bundleID=\"com.apple.WebKit.GPU\"",
            processName: "com.apple.WebKit.GPU"
        )
        try expect(driveGPU?.ownerApp == "Google Drive" && driveGPU?.displayName == "Google Drive · Web Graphics",
                   "Google Drive WebKit GPU must resolve to Google Drive · Web Graphics.")

        let safariWK = ProcessKnowledge.parseLSAppInfoWebKitOwner(
            lsappinfoOutput: "\"Safari Web Content\" ASN:0x0-0x100:\n    bundleID=\"com.apple.WebKit.WebContent\"",
            processName: "com.apple.WebKit.WebContent"
        )
        try expect(safariWK?.ownerApp == "Safari" && safariWK?.displayName == "Safari · Web Pages",
                   "Safari Web Content must resolve cleanly to Safari · Web Pages.")

        // Failure 027: ProcessKnowledge must cache resolve() results and never block the main thread on WebKit lookups.
        ProcessKnowledge.clearWebKitCache()
        ProcessKnowledge.clearIdentityCache()
        let currentPID = getpid()
        let firstResolved = ProcessKnowledge.resolve(pid: currentPID, name: "HousekeepingSafetyTests")
        let secondResolved = ProcessKnowledge.resolve(pid: currentPID, name: "HousekeepingSafetyTests")
        try expect(firstResolved == secondResolved && firstResolved.pid == currentPID,
                   "ProcessKnowledge.resolve must return stable cached identities for repeated lookups.")
        let mainThreadElapsed: TimeInterval = await MainActor.run {
            let start = Date()
            _ = ProcessKnowledge.webKitOwner(for: currentPID, processName: "com.apple.WebKit.WebContent")
            return Date().timeIntervalSince(start)
        }
        try expect(mainThreadElapsed < 0.05,
                   "ProcessKnowledge.webKitOwner must return immediately on main thread without blocking on lsappinfo (took \(mainThreadElapsed)s).")

        // Native POSIX TCP endpoint probe must reject a closed loopback port immediately without spawning nc.
        let probeStart = Date()
        let closedReachable = AIWorkstationAuditor.probeTCPReachable(host: "127.0.0.1", port: 1, timeoutMs: 200)
        let probeElapsed = Date().timeIntervalSince(probeStart)
        try expect(!closedReachable && probeElapsed < 0.3,
                   "Native TCP probe on closed loopback port must fail fast (reachable=\(closedReachable), elapsed=\(probeElapsed)s).")

        // Live AI worker states (Fix 3)
        try expect(AIWorkerStateClassifier.classify(kind: .voiceStudioSidecar, memoryBytes: 4_500_000_000, cpuShare: 0.82) == .active,
                   "High-CPU speech worker must report Active.")
        try expect(AIWorkerStateClassifier.classify(kind: .voiceStudioSidecar, memoryBytes: 4_500_000_000, cpuShare: 0.0) == .idleModelInRAM,
                   "Zero-CPU speech worker holding 4.5 GB must report Idle · model in RAM.")
        try expect(AIWorkerStateClassifier.classify(kind: .omlx, memoryBytes: 180_000_000, cpuShare: 0.0, hasLoadedModel: false) == .waitingUnloaded,
                   "oMLX with no loaded model and minimal RAM must report Waiting · unloaded.")

        // Real Clean Up RAM planner & no placebo purge (Fix 4)
        let activeItem = RAMCleanupItem(
            id: "active-render",
            title: "VoiceStudio · MOSS-MLX",
            owner: "VoiceStudio",
            bytesHeld: 4_500_000_000,
            state: .active,
            plainEffect: "Active render protected.",
            action: .stopIdleSidecar(pid: 99999)
        )
        let idleModelItem = RAMCleanupItem(
            id: "idle-omlx",
            title: "Qwen4-35B",
            owner: "oMLX",
            bytesHeld: 22_000_000_000,
            state: .idleModelInRAM,
            plainEffect: "Frees ~22 GB now.",
            action: .unloadLocalModel(modelID: "omlx:qwen4", runtimeTitle: "oMLX")
        )
        try expect(activeItem.isProtectedActive && !activeItem.isSelected,
                   "Active jobs in Clean Up RAM must default unchecked and protected.")
        try expect(!idleModelItem.isProtectedActive && idleModelItem.isSelected,
                   "Idle models in RAM must be selectable by default.")
        try expect(RAMCleanupPlanner.selectedBytes(in: [activeItem, idleModelItem]) == 22_000_000_000,
                   "Running total must include only selected non-protected idle items.")
        let beforeAfterText = RAMCleanupPlanner.formatBeforeAfter(beforeUsed: 32 * 1_073_741_824, afterUsed: 24 * 1_073_741_824, releasedCount: 1)
        try expect(beforeAfterText.contains("Before:") && beforeAfterText.contains("After:") && beforeAfterText.contains("8.0 GB"),
                   "Before -> After formatter must honestly report reclaimed GB.")

        // GPU / MLX memory bloat detector (Fix 6)
        var bloatTracker = AIMemoryBloatTracker()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        _ = bloatTracker.recordSwap(bytes: 512 * 1_048_576, at: t0)
        let swapUp = bloatTracker.recordSwap(bytes: 1_536 * 1_048_576, at: t0.addingTimeInterval(60))
        try expect(swapUp, "Swap growth > 256 MB must flag swapRising.")
        let noAlertInitial = bloatTracker.evaluate(
            pid: 5001,
            processName: "VoiceStudio · MOSS-MLX",
            scriptHint: "moss_clone_sidecar.py",
            workerKind: .voiceStudioSidecar,
            physFootprintBytes: 4 * 1_073_741_824,
            expectedWeightsBytes: 4_500_000_000,
            swapUsedBytes: 512 * 1_048_576,
            swapRising: false,
            at: t0
        )
        try expect(noAlertInitial == nil, "Healthy 4 GB speech worker must not trigger GPU bloat alert.")
        let steepAlert = bloatTracker.evaluate(
            pid: 5001,
            processName: "VoiceStudio · MOSS-MLX",
            scriptHint: "moss_clone_sidecar.py",
            workerKind: .voiceStudioSidecar,
            physFootprintBytes: 7 * 1_073_741_824,
            expectedWeightsBytes: 4_500_000_000,
            swapUsedBytes: 1_536 * 1_048_576,
            swapRising: true,
            at: t0.addingTimeInterval(90)
        )
        try expect(steepAlert != nil && steepAlert?.title.contains("mx.clear_cache()") == true && steepAlert?.detail.contains("test_mlx_cache_guard.py") == true && steepAlert?.swapRising == true,
                   "Steep +3 GB growth in 90s must trigger GPU bloat alert with mx.clear_cache() and test_mlx_cache_guard.py hint.")
        let steadyLLM = bloatTracker.evaluate(
            pid: 5002,
            processName: "oMLX Server",
            scriptHint: "omlx-server",
            workerKind: .omlx,
            physFootprintBytes: 22 * 1_073_741_824,
            expectedWeightsBytes: nil,
            swapUsedBytes: 0,
            swapRising: false,
            at: t0
        )
        try expect(steadyLLM == nil, "Steady 22 GB oMLX LLM must not false-alarm as GPU bloat.")

        // Active GPU bloat notification cooldown & dedup gate
        if let alert = steepAlert {
            var gate = GPUBloatNotificationGate()
            try expect(!gate.shouldNotify(alert: alert, panelIsOpen: true, at: t0),
                       "Active bloat notification must stay quiet when the Housekeeper panel is already open.")
            try expect(gate.shouldNotify(alert: alert, panelIsOpen: false, at: t0),
                       "First background GPU bloat detection must fire one calm notification.")
            try expect(!gate.shouldNotify(alert: alert, panelIsOpen: false, at: t0.addingTimeInterval(300)),
                       "Repeated bloat readings for the same PID within 30 min must not spam notifications.")
            try expect(gate.shouldNotify(alert: alert, panelIsOpen: false, at: t0.addingTimeInterval(1801)),
                       "After the 30-min cooldown expires, persistent bloat may re-notify once.")
            let copy = GPUBloatNotificationGate.notificationCopy(for: alert)
            try expect(copy.title == "High AI memory detected" && copy.body.contains("VoiceStudio · MOSS-MLX") && copy.body.contains("7.0 GB"),
                       "Active bloat notification copy must clearly name the offending worker and memory held.")
        }

        try expect(AIWorkstationAuditor.parseHostPort("http://127.0.0.1:8080/v1")?.port == 8080,
                   "Host:port parser must normalize URLs.")
        try expect(AIWorkstationAuditor.parseHostPort("bad-input") == nil,
                   "Host:port parser must reject invalid input.")
        try expect(AIWorkstationAuditor.evaluateRAMFit(modelBytes: 10_000_000_000, freeBytes: 20_000_000_000, pressureLabel: "Normal").fitsComfortably,
                   "RAM fit helper must report comfortable fit when free RAM exceeds overhead.")
        try expect(!AIWorkstationAuditor.evaluateRAMFit(modelBytes: 20_000_000_000, freeBytes: 10_000_000_000, pressureLabel: "Normal").fitsComfortably,
                   "RAM fit helper must warn when free RAM is below weight + overhead.")
        try expect(!AIWorkstationAuditor.evaluateRAMFit(modelBytes: 1_000_000_000, freeBytes: 20_000_000_000, pressureLabel: "Critical").fitsComfortably,
                   "RAM fit helper must warn under Critical memory pressure.")

        // Privacy cleanliness check on new public AI Workstation source files
        let repoRoot = playbooksURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for rel in ["Housekeeping/Sources/AIWorkstation/AIWorkstationAuditor.swift", "Housekeeping/Sources/UI/AIWorkstationView.swift"] {
            let src = try String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8).lowercased()
            for marker in forbiddenMarkers {
                try expect(!src.contains(marker), "Public AI Workstation source \(rel) must not contain private marker '\(marker)'.")
            }
        }


        let policy = CleanupSafetyPolicy(homeDirectory: home, quarantineRoot: quarantine)

        let cache = home.appendingPathComponent("Library/Caches/com.example.housekeeping-test", isDirectory: true)
        try writeFixture("original", in: cache, fileManager: fileManager)
        let eligible = item(path: cache, category: .cache, safety: .safeToReplace, association: .confirmed)
        try expect(policy.assess(eligible).isEligible, "A confirmed cache root should be eligible for quarantine.")
        try expect(policy.isRecommendedForGuidedCleanup(eligible), "A confirmed low-risk cache root should enter the guided cleanup queue.")

        let documents = home.appendingPathComponent("Documents/Important", isDirectory: true)
        try writeFixture("document", in: documents, fileManager: fileManager)
        let mislabeledDocument = item(path: documents, category: .cache, safety: .safeToReplace, association: .confirmed)
        try expect(!policy.assess(mislabeledDocument).isEligible, "Documents must remain blocked even if an upstream classifier mislabels them.")
        try expect(policy.assess(mislabeledDocument).requiresProtectedConfirmation, "A child of Documents must require the protected-data confirmation.")
        do {
            _ = try policy.preflight([mislabeledDocument])
            throw TestFailure.assertion("Standard preflight must reject protected user data.")
        } catch is CleanupSafetyError {
            // Expected.
        }
        let explicitlyApprovedDocuments = try policy.preflight([mislabeledDocument], allowReviewOnly: true)
        try expect(explicitlyApprovedDocuments.count == 1, "Protected data may pass only the explicit-review preflight.")

        let linkTarget = home.appendingPathComponent("Library/Caches/real-target", isDirectory: true)
        try writeFixture("target", in: linkTarget, fileManager: fileManager)
        let link = home.appendingPathComponent("Library/Caches/symlink-target", isDirectory: true)
        try fileManager.createSymbolicLink(at: link, withDestinationURL: linkTarget)
        let symlinkItem = FoundItem(
            path: link, size: 1, isSymlink: true, resolvedPath: linkTarget,
            category: .cache, safetyLevel: .safeToReplace, association: .confirmed
        )
        try expect(!policy.assess(symlinkItem).isEligible, "Symbolic links must never be cleanup targets.")

        let uncertain = item(path: cache, category: .cache, safety: .safeToReplace, association: .possible)
        try expect(!policy.assess(uncertain).isEligible, "Possible ownership is insufficient cleanup authority.")

        let child = cache.appendingPathComponent("child", isDirectory: true)
        try writeFixture("child", in: child, fileManager: fileManager)
        let childItem = item(path: child, category: .cache, safety: .safeToReplace, association: .confirmed)
        do {
            _ = try policy.preflight([eligible, childItem])
            throw TestFailure.assertion("Overlapping cleanup targets must be rejected.")
        } catch is CleanupSafetyError {
            // Expected.
        }

        // The reader's own list. It is the one input that can only ever add
        // refusals, so the assertions below are about a path going from ordinary
        // to untouchable and back — never the other way round.
        let keptFolder = home.appendingPathComponent("Library/Caches/com.example.kept", isDirectory: true)
        try writeFixture("kept", in: keptFolder, fileManager: fileManager)
        let insideKeptFolder = keptFolder.appendingPathComponent("inside", isDirectory: true)
        try writeFixture("inside", in: insideKeptFolder, fileManager: fileManager)
        let keptFolderItem = item(path: keptFolder, category: .cache, safety: .safeToReplace, association: .confirmed)
        let insideKeptFolderItem = item(path: insideKeptFolder, category: .cache, safety: .safeToReplace, association: .confirmed)
        let otherSibling = home.appendingPathComponent("Library/Caches/com.example.other", isDirectory: true)
        try writeFixture("other", in: otherSibling, fileManager: fileManager)
        let otherSiblingItem = item(path: otherSibling, category: .cache, safety: .safeToReplace, association: .confirmed)

        // The baseline first, or every later assertion would pass for the wrong
        // reason.
        try expect(policy.assess(keptFolderItem).isEligible, "Without a left-alone list this cache root must be eligible, or the rest of this block proves nothing.")

        let protectingPolicy = CleanupSafetyPolicy(
            homeDirectory: home,
            quarantineRoot: quarantine,
            protectedPaths: [keptFolder.path]
        )
        let keptAssessment = protectingPolicy.assess(keptFolderItem)
        try expect(!keptAssessment.isEligible, "A path on the left-alone list must never be eligible for cleanup.")
        try expect(!keptAssessment.canBeSelected, "A path on the left-alone list must not be tickable at all.")
        try expect(keptAssessment.reason.contains("You asked"), "A refusal the reader caused must be attributed to them rather than to one of Housekeeping's own rules.")
        try expect(!protectingPolicy.isRecommendedForGuidedCleanup(keptFolderItem), "A protected path must not enter the guided cleanup queue.")
        do {
            _ = try protectingPolicy.preflight([keptFolderItem])
            throw TestFailure.assertion("Preflight must refuse a protected path.")
        } catch is CleanupSafetyError {
            // Expected.
        }

        // Protecting a folder protects what is inside it, and the reason names the
        // folder rather than the leaf, because the folder is what has to be undone.
        let insideKeptAssessment = protectingPolicy.assess(insideKeptFolderItem)
        try expect(!insideKeptAssessment.canBeSelected, "Protecting a folder must protect everything inside it.")
        try expect(insideKeptAssessment.reason.contains(keptFolder.lastPathComponent), "A refusal inherited from a folder must name that folder.")

        // The list has to be precise: protecting one folder cannot quiet its
        // neighbours, or the whole cache root would go silent.
        try expect(protectingPolicy.assess(otherSiblingItem).isEligible, "Protecting one folder must not make unrelated paths ineligible.")

        // The list on disk, which is what the app actually launches with.
        let listFile = testRoot.appendingPathComponent("Protection.json", isDirectory: false)
        let list = ProtectionList(fileURL: listFile, fileManager: fileManager)
        try expect(list.isEmpty, "A list file that does not exist yet must load as empty rather than as a failure.")
        try expect(list.protect(path: keptFolder.path, kind: "cache", on: Date(timeIntervalSince1970: 1_000)), "Protecting a new path must be recorded.")
        try expect(!list.protect(path: keptFolder.path, kind: "cache"), "Protecting the same path twice must change nothing.")
        try expect(!list.protect(path: insideKeptFolder.path, kind: "cache"), "Protecting a path a protected folder already covers must change nothing.")
        try expect(list.count == 1, "A repeated protection must not add a second entry.")
        try expect(list.isProtected(insideKeptFolder.path), "The list must report a path under a protected folder as protected.")
        try expect(!list.isProtected(otherSibling.path), "The list must not report unrelated paths as protected.")
        try expect(list.entries.first?.path == keptFolder.standardizedFileURL.resolvingSymlinksInPath().path, "A stored path must be standardised, so two spellings of one place cannot sit in the list as two entries.")

        let listContents = try String(contentsOf: listFile, encoding: .utf8)
        try expect(listContents.contains("\"path\""), "The left-alone list must be plain JSON the reader can open in any text editor.")

        let reopenedList = ProtectionList(fileURL: listFile, fileManager: fileManager)
        try expect(reopenedList.count == 1, "The list must survive being read by a fresh instance, since that is how every launch reads it.")
        try expect(reopenedList.isProtected(keptFolder.path), "The reopened list must still cover the path it was given.")

        // Releasing, and what it means: the path is not cleaned, it just stops
        // being special. A list rebuilt from the released file has to agree.
        try expect(reopenedList.release(path: keptFolder.path), "Releasing an entry must be recorded.")
        try expect(!reopenedList.release(path: keptFolder.path), "Releasing an entry that is not on the list must change nothing.")
        try expect(!reopenedList.isProtected(insideKeptFolder.path), "Releasing a folder must release the paths it covered.")
        let releasedList = ProtectionList(fileURL: listFile, fileManager: fileManager)
        try expect(releasedList.isEmpty, "A released entry must stay released across a relaunch.")
        let releasedPolicy = CleanupSafetyPolicy(
            homeDirectory: home,
            quarantineRoot: quarantine,
            protectedPaths: releasedList.entries.map(\.path)
        )
        try expect(releasedPolicy.assess(insideKeptFolderItem).isEligible, "Releasing an entry must make the path ordinary again rather than merely less protected.")

        let engine = CleanupEngine(
            homeDirectory: home,
            quarantineRoot: quarantine,
            fileManager: fileManager
        )
        let cleanup = try await engine.cleanup(items: [eligible])
        try expect(cleanup.successCount == 1, "Eligible cache quarantine should report one successful move.")
        try expect(!fileManager.fileExists(atPath: cache.path), "The original cache path should be absent after quarantine.")
        guard let quarantinePath = cleanup.movedItems.first?.quarantinePath else {
            throw TestFailure.assertion("A successful quarantine move must expose its recorded destination.")
        }
        try expect(fileManager.fileExists(atPath: quarantinePath.path), "The quarantined item must exist at its recorded destination.")
        try expect(engine.hasQuarantineItems, "The engine should report restorable quarantine content.")

        try writeFixture("new-data", in: cache, fileManager: fileManager)
        let collisionRestore = try await engine.undoLastCleanup()
        try expect(collisionRestore.totalRestored == 0, "Restore must refuse to overwrite a newly created original path.")
        let marker = cache.appendingPathComponent("fixture.txt")
        let markerText = try String(contentsOf: marker, encoding: .utf8)
        try expect(markerText == "new-data", "Restore collision handling must leave the new destination content unchanged.")
        try expect(fileManager.fileExists(atPath: quarantinePath.path), "A refused restore must leave quarantine content intact.")

        try fileManager.removeItem(at: cache)
        let restored = try await engine.undoLastCleanup()
        try expect(restored.totalRestored == 1, "Restore should succeed after the collision is removed.")
        let restoredText = try String(contentsOf: marker, encoding: .utf8)
        try expect(restoredText == "original", "Restore must recover the original quarantined content.")
        try expect(!engine.hasQuarantineItems, "A completed restore should leave no restorable quarantine items.")

        do {
            _ = try await engine.cleanup(items: [eligible], useTrash: true)
            throw TestFailure.assertion("Direct Trash cleanup must be disabled in this safety release.")
        } catch let error as CleanupError {
            guard case .trashError = error else { throw error }
        }

        let secondCache = home.appendingPathComponent("Library/Caches/com.example.second", isDirectory: true)
        try writeFixture("second", in: secondCache, fileManager: fileManager)
        let secondItem = item(path: secondCache, category: .cache, safety: .safeToReplace, association: .veryLikely)
        _ = try await engine.cleanup(items: [secondItem])
        let quarantineEntries = engine.quarantineEntries()
        guard let secondEntry = quarantineEntries.first(where: { $0.originalPath == secondCache.path }) else {
            throw TestFailure.assertion("Quarantine management must expose the exact original and quarantine paths.")
        }
        try expect(
            secondEntry.quarantinePath.hasPrefix(quarantine.path),
            "Quarantine entries must expose their durable destination inside the visible quarantine folder."
        )
        try engine.restore(secondEntry)
        try expect(fileManager.fileExists(atPath: secondCache.path), "An individual quarantine entry must be restorable.")

        let permanentCache = home.appendingPathComponent("Library/Caches/com.example.permanent", isDirectory: true)
        try writeFixture("permanent", in: permanentCache, fileManager: fileManager)
        let permanentItem = item(path: permanentCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        _ = try await engine.cleanup(items: [permanentItem])
        guard let permanentEntry = engine.quarantineEntries().first(where: { $0.originalPath == permanentCache.path }) else {
            throw TestFailure.assertion("A quarantined item must be available for permanent deletion review.")
        }
        let permanentResult = try engine.permanentlyDelete([permanentEntry])
        try expect(permanentResult.deleted.count == 1, "Permanent deletion must remove only the explicitly confirmed quarantine entry.")
        try expect(!fileManager.fileExists(atPath: permanentEntry.quarantinePath), "Permanently deleted quarantine content must be absent.")

        // Only transaction folders count here. The quarantine root also holds a
        // plain-language READ ME file, which is not a cleanup record and must not
        // be mistaken for one.
        let transactionCount = try fileManager.contentsOfDirectory(
            at: quarantine,
            includingPropertiesForKeys: [.isDirectoryKey]
        ).filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }.count
        try expect(transactionCount == 3, "Cleanup history must be append-only; later cleanup actions cannot overwrite earlier manifests.")

        let claudeWorkspace = home.appendingPathComponent("Claude", isDirectory: true)
        let virastar = claudeWorkspace.appendingPathComponent("Virastar", isDirectory: true)
        let bedehMa = claudeWorkspace.appendingPathComponent("Bedeh Ma", isDirectory: true)
        try writeFixture("large-project-fixture", in: virastar, fileManager: fileManager)
        try writeFixture("second-project-fixture", in: bedehMa, fileManager: fileManager)
        let localBin = home.appendingPathComponent(".local/bin", isDirectory: true)
        try fileManager.createDirectory(at: localBin, withIntermediateDirectories: true)
        let claudeExecutable = localBin.appendingPathComponent("claude")
        try Data("#!/bin/sh\n".utf8).write(to: claudeExecutable)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claudeExecutable.path)

        let claudeRule = ApplicationRule(
            name: "Claude",
            executableName: "claude",
            knownPaths: [KnownPath(
                relativePath: "Claude",
                category: .projectData,
                description: "Protected Claude workspaces.",
                inventoryDepth: 1
            )],
            description: "Scanner fixture"
        )
        let scanner = Scanner(
            applications: [claudeRule],
            fileManager: fileManager,
            homeDirectory: home
        )
        let phantomSupport = home.appendingPathComponent("Library/Application Support/Qrookie", isDirectory: true)
        try writeFixture("orphaned app residue", in: phantomSupport, fileManager: fileManager)
        let inventory = try await scanner.scan { _ in }
        let inventoryPaths = Set(inventory.foundItems.map(\.path))
        let workspaceItems = inventory.foundItems.filter { $0.path == virastar || $0.path == bedehMa }
        try expect(workspaceItems.count == 2, "An inventory-depth workspace must report each immediate child separately.")
        try expect(inventoryPaths.isSuperset(of: Set([virastar, bedehMa])), "Workspace inventory must preserve the exact child paths.")
        try expect(inventory.summary.totalSize > 0, "Workspace inventory must measure child content instead of reporting zero bytes.")
        try expect(workspaceItems.allSatisfy { $0.category == .projectData && $0.safetyLevel == .userDataType }, "Workspace children must remain classified as protected user data.")
        try expect(workspaceItems.allSatisfy { !policy.assess($0).isEligible }, "Protected workspace children must never become cleanup targets.")
        try expect(workspaceItems.allSatisfy { $0.primaryApplication?.isInstalled == true }, "An executable in ~/.local/bin must count as an installed command-line application.")
        try expect(inventoryPaths.contains(phantomSupport), "The scanner must identify residue for an application namespace with no installed app.")
        if let phantom = inventory.foundItems.first(where: { $0.path == phantomSupport }) {
            try expect(phantom.primaryApplication?.isInstalled == false, "Phantom application residue must be marked as uninstalled.")
            try expect(phantom.tags.contains(.old) && phantom.tags.contains(.unused), "Phantom application residue must be visibly labeled for review.")
        }
        let mislabeledClaudeProject = item(path: virastar, category: .cache, safety: .safeToReplace, association: .confirmed)
        try expect(!policy.assess(mislabeledClaudeProject).isEligible, "A top-level Claude workspace must stay protected even if mislabeled as cache data.")

        let npmCache = home.appendingPathComponent(".npm/_cacache", isDirectory: true)
        try writeFixture("npm-cache", in: npmCache, fileManager: fileManager)
        let desktopLock = home.appendingPathComponent("Desktop/~$ Book.docx")
        try fileManager.createDirectory(at: desktopLock.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("word lock".utf8).write(to: desktopLock)
        let housekeepingInventory = try await scanner.scan { _ in }
        let housekeepingItems = housekeepingInventory.foundItems
        try expect(housekeepingItems.contains { $0.path == npmCache && $0.category == .cache }, "The scan must identify known disposable npm cache paths.")
        guard let wordLock = housekeepingItems.first(where: { $0.path == desktopLock }) else {
            throw TestFailure.assertion("The scan must identify Desktop Word lock files for review.")
        }
        try expect(!policy.assess(wordLock).isEligible, "A Word lock file on Desktop must remain protected from automatic cleanup.")

        let explicitProject = home.appendingPathComponent("Documents/Explicit Project", isDirectory: true)
        try writeFixture("protected-project", in: explicitProject, fileManager: fileManager)
        let explicitProjectItem = item(path: explicitProject, category: .projectData, safety: .userDataType, association: .confirmed)
        let explicitCleanup = try await engine.cleanup(items: [explicitProjectItem], allowReviewOnly: true)
        try expect(explicitCleanup.successCount == 1, "Typed-confirmation mode must move an explicitly selected project into quarantine.")
        try expect(!fileManager.fileExists(atPath: explicitProject.path), "An explicitly quarantined project must leave its original path.")
        let explicitRestore = try await engine.undoLastCleanup()
        try expect(explicitRestore.totalRestored == 1, "Undo must restore the most recent explicitly quarantined project.")
        try expect(fileManager.fileExists(atPath: explicitProject.path), "Undo must return the protected project to its exact original path.")

        try expect(explicitProjectItem.readerGuide.risk == .high, "Project data must receive a high-risk reader explanation.")
        try expect(!policy.isRecommendedForGuidedCleanup(explicitProjectItem), "Protected project data must never enter the unnecessary-stuff queue.")
        let nodeModulesItem = item(
            path: home.appendingPathComponent("Claude/Test/node_modules", isDirectory: true),
            category: .projectData,
            safety: .userDataType,
            association: .confirmed
        )
        let nodeModulesGuide = nodeModulesItem.readerGuide
        try expect(nodeModulesGuide.whatItIs.contains("JavaScript libraries"), "A node_modules path must receive the specific dependency explanation instead of only a generic project warning.")
        try expect(!nodeModulesGuide.whatItIs.contains("Your actual work"), "A node_modules path must not fall through to the generic project explanation.")

        // Classification regressions: storage category and finding origin are separate.
        let classifier = Classifier()
        let modelNamedSupport = FoundItem(
            path: home.appendingPathComponent("Library/Application Support/Modeler Pro", isDirectory: true),
            size: 1_024,
            category: .unknown, safetyLevel: .unknown, association: .unknown
        )
        let classifiedModelNamedSupport = classifier.classify(items: [modelNamedSupport])[0]
        try expect(classifiedModelNamedSupport.category == .applicationData, "An Application Support folder must be application data even when its product name contains 'Model'.")
        try expect(!classifiedModelNamedSupport.tags.contains(.model), "A product/folder name containing 'Model' must not be treated as model weights without strong model evidence.")

        let mixedCaseCache = FoundItem(
            path: home.appendingPathComponent("Library/Caches/com.example.MixedCase", isDirectory: true),
            size: 1_024,
            category: .unknown, safetyLevel: .unknown, association: .unknown
        )
        let classifiedCache = classifier.classify(items: [mixedCaseCache])[0]
        try expect(classifiedCache.category == .cache, "Library/Caches must classify as cache after lowercasing the path.")
        try expect(classifiedCache.safetyLevel == .safeToReplace, "A classified cache must receive safe-to-replace safety when no stronger risk is present.")

        let documentCandidate = FoundItem(
            path: home.appendingPathComponent("Documents/Classifier Safety", isDirectory: true),
            size: 1_024,
            category: .unknown, safetyLevel: .unknown, association: .unknown
        )
        let classifiedDocument = classifier.classify(items: [documentCandidate])[0]
        try expect(classifiedDocument.safetyLevel == .userDataType, "Documents must remain user data after path normalization.")

        let ggufCandidate = FoundItem(
            path: home.appendingPathComponent("Downloads/llama-3.gguf"),
            size: 1_024,
            category: .unknown, safetyLevel: .unknown, association: .unknown
        )
        let classifiedGGUF = classifier.classify(items: [ggufCandidate])[0]
        try expect(classifiedGGUF.category == .downloadedModels, "A GGUF file must remain a downloaded model.")

        let aiRule = ApplicationRule(name: "Claude", executableName: "claude", category: .ai, description: "AI fixture")
        let removedAI = FoundItem(
            path: home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true),
            size: 1_024,
            category: .applicationData, safetyLevel: .reviewFirst, association: .veryLikely,
            primaryApplication: ApplicationRef(name: "Claude", isInstalled: false)
        )
        try expect(Classifier.findingKind(for: removedAI, rules: [aiRule]) == .aiLeftover, "Known AI data with no installed owning app must be labeled AI Leftover.")

        let installedAI = FoundItem(
            path: home.appendingPathComponent("Library/Application Support/Claude", isDirectory: true),
            size: 1_024,
            category: .applicationData, safetyLevel: .reviewFirst, association: .confirmed,
            primaryApplication: ApplicationRef(name: "Claude", isInstalled: true)
        )
        try expect(Classifier.findingKind(for: installedAI, rules: [aiRule]) == .aiAppData, "Known AI data for an installed app must be labeled AI App Data rather than leftover.")

        let ordinaryPhantom = FoundItem(
            path: phantomSupport,
            size: 1_024,
            category: .applicationData, safetyLevel: .reviewFirst, association: .veryLikely,
            primaryApplication: ApplicationRef(name: "Qrookie", isInstalled: false),
            reason: "Immediate child of an expanded inventory root in the Phantom Application Audit rule"
        )
        try expect(Classifier.findingKind(for: ordinaryPhantom, rules: [aiRule]) == .applicationLeftover, "An orphaned ordinary Application Support namespace must be labeled App Leftover, not AI Leftover.")

        let housekeepingKind = FoundItem(
            path: npmCache,
            size: 1_024,
            category: .cache, safetyLevel: .safeToReplace, association: .confirmed,
            primaryApplication: ApplicationRef(name: "macOS Housekeeping", isInstalled: true)
        )
        try expect(Classifier.findingKind(for: housekeepingKind, rules: [aiRule]) == .housekeeping, "Known housekeeping paths must remain separate from AI and app leftovers.")

        // "Last used" and "how big" are the two things a reader judges an item
        // by, so neither may overstate what is known: a missing date is not "no
        // days ago", and a size that was never read is not zero bytes.
        let phantomFromYearsAgo = FoundItem(
            path: home.appendingPathComponent("Library/Application Support/Qrookie", isDirectory: true),
            size: 0,
            modified: Date().addingTimeInterval(-400 * 24 * 60 * 60),
            category: .applicationData, safetyLevel: .reviewFirst, association: .veryLikely
        )
        try expect(phantomFromYearsAgo.lastUsedDays == 400, "Days since last use must be counted from the change date when macOS recorded no access date.")
        try expect(!phantomFromYearsAgo.lastUsedIsRecorded, "An item with no recorded access date must admit it rather than passing the change date off as one.")
        try expect(phantomFromYearsAgo.lastUsedDescription == "over a year ago", "Four hundred days must be described as over a year ago.")
        try expect(phantomFromYearsAgo.lastUsedIsStale, "An item untouched for over half a year must count as stale.")
        try expect(phantomFromYearsAgo.size.sizeDescription == "Not measured", "A size of zero must be reported as unmeasured rather than as an empty item.")

        let touchedRecently = FoundItem(
            path: home.appendingPathComponent("Library/Caches/com.example.recent", isDirectory: true),
            size: 2_048,
            lastAccessed: Date().addingTimeInterval(-3 * 24 * 60 * 60),
            category: .cache, safetyLevel: .safeToReplace, association: .confirmed
        )
        try expect(touchedRecently.lastUsedIsRecorded, "A recorded access date must be preferred over the change date.")
        try expect(touchedRecently.lastUsedDescription == "3 days ago", "An access date three days old must read as three days ago.")
        try expect(!touchedRecently.lastUsedIsStale, "Three days is not a stale item.")
        try expect(touchedRecently.size.sizeDescription == "2.0 KB", "A measured size must still print as a size.")

        // Builds before this one quarantined into a hidden folder under
        // Application Support. Anything still sitting there has to be walked out
        // into the visible folder on the next launch, and has to still restore
        // to its exact original path afterwards — a manifest left naming the old
        // location would strand it.
        let legacyRoot = CleanupEngine.legacyQuarantineURL(homeDirectory: home)
        let legacyEngine = CleanupEngine(
            homeDirectory: home,
            quarantineRoot: legacyRoot,
            fileManager: fileManager
        )
        let legacyCache = home.appendingPathComponent("Library/Caches/com.example.legacy", isDirectory: true)
        try writeFixture("legacy", in: legacyCache, fileManager: fileManager)
        let legacyItem = item(path: legacyCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        _ = try await legacyEngine.cleanup(items: [legacyItem])
        try expect(fileManager.fileExists(atPath: legacyRoot.path), "The legacy fixture must be quarantined in the hidden folder first.")

        let visibleEngine = CleanupEngine(homeDirectory: home, fileManager: fileManager)
        try expect(
            visibleEngine.quarantineURL == home.appendingPathComponent("Housekeeper Quarantine", isDirectory: true),
            "Quarantine must default to Housekeeper Quarantine at the top of the home directory."
        )
        let adopted = visibleEngine.adoptLegacyQuarantineIfNeeded()
        try expect(adopted == 1, "A transaction left in the hidden quarantine folder must be moved into the visible one.")
        guard let adoptedEntry = visibleEngine.quarantineEntries().first(where: { $0.originalPath == legacyCache.path }) else {
            throw TestFailure.assertion("A walked-out transaction must be readable from the visible quarantine folder.")
        }
        try expect(
            adoptedEntry.quarantinePath.hasPrefix(visibleEngine.quarantineURL.path),
            "The rewritten manifest must name the new visible location, not the old hidden one."
        )
        try visibleEngine.restore(adoptedEntry)
        try expect(fileManager.fileExists(atPath: legacyCache.path), "A walked-out item must still restore to its original path.")
        let legacyLeftovers = (try? fileManager.contentsOfDirectory(atPath: legacyRoot.path)) ?? []
        try expect(
            !fileManager.fileExists(atPath: legacyRoot.path) || legacyLeftovers.isEmpty,
            "Walking quarantine out must leave the old hidden folder empty rather than deleting it or its contents."
        )

        // Any item quarantined under the older "Housekeeping Quarantine" folder
        // name must automatically migrate into "Housekeeper Quarantine" and restore cleanly.
        let housekeepingLegacyRoot = CleanupEngine.legacyHousekeepingQuarantineURL(homeDirectory: home)
        let housekeepingLegacyEngine = CleanupEngine(
            homeDirectory: home,
            quarantineRoot: housekeepingLegacyRoot,
            fileManager: fileManager
        )
        let housekeepingLegacyCache = home.appendingPathComponent("Library/Caches/com.example.housekeeping-name", isDirectory: true)
        try writeFixture("housekeeping-legacy", in: housekeepingLegacyCache, fileManager: fileManager)
        let housekeepingLegacyItem = item(path: housekeepingLegacyCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        _ = try await housekeepingLegacyEngine.cleanup(items: [housekeepingLegacyItem])
        let afterFolderRenameEngine = CleanupEngine(homeDirectory: home, fileManager: fileManager)
        let adoptedHousekeepingFolder = afterFolderRenameEngine.adoptLegacyQuarantineIfNeeded()
        try expect(
            adoptedHousekeepingFolder == 1,
            "A transaction left in Housekeeping Quarantine must migrate into Housekeeper Quarantine."
        )
        guard let migratedEntry = afterFolderRenameEngine.quarantineEntries().first(where: { $0.originalPath == housekeepingLegacyCache.path }) else {
            throw TestFailure.assertion("A migrated item from Housekeeping Quarantine must be readable from Housekeeper Quarantine.")
        }
        try expect(
            migratedEntry.quarantinePath.hasPrefix(afterFolderRenameEngine.quarantineURL.path),
            "The migrated manifest must point inside Housekeeper Quarantine."
        )
        try afterFolderRenameEngine.restore(migratedEntry)
        try expect(
            fileManager.fileExists(atPath: housekeepingLegacyCache.path),
            "An item migrated from Housekeeping Quarantine must restore cleanly."
        )

        // Verify hardware AI Advisor calculations across tiers.
        let m5Pro48 = HardwareProfile.recommendAIStack(chipName: "Apple M5 Pro", isAppleSilicon: true, ramGB: 48, freeRAMGB: 24)
        try expect(m5Pro48.tierTitle.contains("Heavy Local Tier"), "48 GB Apple Silicon must classify into Heavy Local Tier.")
        try expect(m5Pro48.imageHeadline.contains("mflux"), "Heavy Local Tier must recommend mflux for local image generation.")

        let air16 = HardwareProfile.recommendAIStack(chipName: "Apple M4", isAppleSilicon: true, ramGB: 16, freeRAMGB: 8)
        try expect(air16.tierTitle.contains("16 GB Compact Tier"), "16 GB Apple Silicon must classify into 16 GB Compact Tier.")

        let intel32 = HardwareProfile.recommendAIStack(chipName: "Intel Core i9", isAppleSilicon: false, ramGB: 32, freeRAMGB: 16)
        try expect(intel32.tierTitle.contains("Intel CPU Mode"), "Intel Macs must stay in Intel CPU Mode with cloud image fallback.")

        // The app used to be called something else, and the visible quarantine
        // folder carried that name. Anything an older build put there has to be
        // picked up as well: a rename is not a reason to stop offering someone
        // their files back.
        let formerNameRoot = CleanupEngine.legacyVisibleQuarantineURL(homeDirectory: home)
        let formerNameEngine = CleanupEngine(
            homeDirectory: home,
            quarantineRoot: formerNameRoot,
            fileManager: fileManager
        )
        let formerNameCache = home.appendingPathComponent("Library/Caches/com.example.former-name", isDirectory: true)
        try writeFixture("former", in: formerNameCache, fileManager: fileManager)
        let formerNameItem = item(path: formerNameCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        _ = try await formerNameEngine.cleanup(items: [formerNameItem])
        try expect(
            fileManager.fileExists(atPath: formerNameRoot.path),
            "The renamed-app fixture must be quarantined under the old folder name first."
        )

        let afterRenameEngine = CleanupEngine(homeDirectory: home, fileManager: fileManager)
        let adoptedFromFormerName = afterRenameEngine.adoptLegacyQuarantineIfNeeded()
        try expect(
            adoptedFromFormerName == 1,
            "A transaction left in the quarantine folder named after the app's former name must be moved into the current one."
        )
        guard let formerNameEntry = afterRenameEngine.quarantineEntries().first(where: { $0.originalPath == formerNameCache.path }) else {
            throw TestFailure.assertion("A transaction walked out of the former-name folder must be readable from the current quarantine folder.")
        }
        try expect(
            formerNameEntry.quarantinePath.hasPrefix(afterRenameEngine.quarantineURL.path),
            "The rewritten manifest must name the current quarantine folder, not the former-name one."
        )
        try afterRenameEngine.restore(formerNameEntry)
        try expect(
            fileManager.fileExists(atPath: formerNameCache.path),
            "An item walked out of the former-name folder must still restore to its original path."
        )

        try expect(
            CleanupEngine.ownerName("claude", describes: "Claude"),
            "A running application must be recognised by its own name, whatever the case."
        )
        try expect(
            CleanupEngine.ownerName("Google Chrome", describes: "Google Chrome Helper (Renderer)"),
            "A helper process must be attributed to the application it belongs to."
        )
        try expect(
            !CleanupEngine.ownerName("log", describes: "loginwindow"),
            "A folder named 'log' must not be reported as the running 'loginwindow'."
        )
        try expect(
            !CleanupEngine.ownerName("NGL", describes: "Single Sign-On"),
            "A name must not be matched part-way into a longer, unrelated name."
        )
        try expect(
            !CleanupEngine.ownerName("Claude", describes: "Claudette"),
            "A prefix must end at a word boundary, or a coincidence of spelling reads as a running application."
        )
        try expect(
            !CleanupEngine.ownerName("Claude", describes: nil),
            "A process with no name must not be treated as the owner."
        )

        // And through the call the cleanup path itself makes, so the fix cannot
        // be undone by the caller. The owner is a phantom — the shape Housekeeping
        // gives an undeclared folder — and is named after one.
        let phantomOwner = FoundItem(
            path: cache,
            size: 8,
            category: .cache,
            safetyLevel: .safeToReplace,
            association: .veryLikely,
            primaryApplication: ApplicationRef(name: "log", isInstalled: false)
        )
        let phantomRefusals = try await CleanupEngine(homeDirectory: home, fileManager: fileManager)
            .checkRunningApps([phantomOwner])
        try expect(
            phantomRefusals.isEmpty,
            "An item owned by an undeclared folder named 'log' must not be refused as if the folder were a running application."
        )

        // History is rebuilt from the records on disk rather than from anything
        // the app holds in memory, so it has to answer for runs it did not watch
        // and has to follow the folder when the folder changes behind it.
        let historyCache = home.appendingPathComponent("Library/Caches/com.example.housekeeping-history", isDirectory: true)
        try writeFixture("history", in: historyCache, fileManager: fileManager)
        let historyItem = item(path: historyCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        let historyCleanup = try await engine.cleanup(items: [historyItem])
        try expect(historyCleanup.successCount == 1, "The history fixture must be quarantined.")

        func recordedBatch(for path: URL) -> CleanupTransaction? {
            engine.transactionHistory().first { transaction in
                transaction.items.contains { $0.originalPath == path.path }
            }
        }

        guard let waitingBatch = recordedBatch(for: historyCache) else {
            throw TestFailure.assertion("A completed cleanup must appear in the history.")
        }
        try expect(waitingBatch.waitingCount == 1, "An item still sitting in Quarantine must be recorded as waiting.")
        try expect(waitingBatch.canBePutBack, "A batch with something still waiting must offer to put it back.")
        try expect(waitingBatch.waitingSize == historyItem.size, "The waiting total must count only what is still in the folder.")

        // The same record read again after the item is gone from the folder by
        // hand: history follows the folder, not its own memory of the folder.
        guard let historyQuarantinePath = historyCleanup.movedItems.first?.quarantinePath else {
            throw TestFailure.assertion("The history fixture must record where it moved the item.")
        }
        try fileManager.removeItem(at: historyQuarantinePath)
        guard let emptiedBatch = recordedBatch(for: historyCache) else {
            throw TestFailure.assertion("A cleanup whose items were removed by hand must still appear in the history.")
        }
        try expect(emptiedBatch.waitingCount == 0, "An item the folder no longer holds must not be counted as waiting.")
        try expect(emptiedBatch.goneCount == 1, "An item deleted from the folder by hand must be reported as gone.")
        try expect(!emptiedBatch.canBePutBack, "Putting a batch back must not be offered when the folder no longer holds it.")
        try expect(emptiedBatch.items.count == 1, "Removing an item by hand must not erase it from the record of what happened.")

        // Putting something back is recorded as what happened, not removed from
        // the history: the batch it belonged to has to keep saying so.
        guard let putBackBatch = recordedBatch(for: explicitProject) else {
            throw TestFailure.assertion("A restored cleanup must remain in the history.")
        }
        try expect(putBackBatch.waitingCount == 0 && putBackBatch.putBackCount == 1, "A restored item must be reported as put back rather than waiting.")
        try expect(fileManager.fileExists(atPath: explicitProject.path), "The restored project must be back at its original path for this to mean anything.")

        let history = engine.transactionHistory()
        let recordedFolders = (try fileManager.contentsOfDirectory(
            at: quarantine,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )).filter { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }.count
        try expect(history.count == recordedFolders, "The history must account for every recorded cleanup, no more and no fewer.")
        try expect(history.count >= 4, "Every cleanup run on disk must appear in the history.")
        try expect(
            history.map(\.date) == history.map(\.date).sorted(by: >),
            "The history must list the most recent cleanup first."
        )

        // Display paths are shortened to `~` so the part that tells two rows apart
        // survives truncation. The boundary matters: `~/…` must not swallow a
        // neighbouring user whose name merely starts with the same letters.
        let displayHome = FileManager.default.homeDirectoryForCurrentUser.path
        try expect(
            URL(fileURLWithPath: displayHome).homeAbbreviatedPath == "~",
            "The home directory itself must read as `~`."
        )
        try expect(
            URL(fileURLWithPath: displayHome + "/Library/Logs").homeAbbreviatedPath == "~/Library/Logs",
            "A path under the home directory must lose the home prefix and read from `~`."
        )
        try expect(
            URL(fileURLWithPath: "/Applications/Safari.app").homeAbbreviatedPath == "/Applications/Safari.app",
            "A path outside the home directory must be left exactly as it was."
        )
        try expect(
            URL(fileURLWithPath: displayHome + "2/Library/Logs").homeAbbreviatedPath != "~2/Library/Logs",
            "A sibling directory whose name extends the home directory's name must not be abbreviated."
        )

        // A folder can be a working copy whatever its name says. Every case below
        // is a cache root that would otherwise be eligible, so a refusal here is
        // the guard talking and nothing else.
        let workingCopyPolicy = CleanupSafetyPolicy(homeDirectory: home, quarantineRoot: quarantine)

        let plainCache = home.appendingPathComponent("Library/Caches/com.example.plain", isDirectory: true)
        try writeFixture("plain", in: plainCache, fileManager: fileManager)
        let plainItem = item(path: plainCache, category: .cache, safety: .safeToReplace, association: .confirmed)

        // The baseline first. Without it, every later refusal could be passing
        // because the folders are ineligible for some unrelated reason.
        try expect(workingCopyPolicy.assess(plainItem).isEligible, "An ordinary cache root with no repository or key inside it must stay eligible.")

        let repositoryCache = home.appendingPathComponent("Library/Caches/com.example.repository", isDirectory: true)
        try writeFixture("repository", in: repositoryCache, fileManager: fileManager)
        try fileManager.createDirectory(at: repositoryCache.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let repositoryAssessment = workingCopyPolicy.assess(
            item(path: repositoryCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        )
        try expect(repositoryAssessment.decision == .blocked, "A cache root holding a Git repository must not be offerable.")
        try expect(repositoryAssessment.reason.contains("Git repository"), "The refusal must say that a repository is what stopped it.")

        // Deeper than the folder itself, and named after the service rather than
        // after itself — the two reasons the search has to look inside and to know
        // extensions rather than only names.
        let keyCache = home.appendingPathComponent("Library/Caches/com.example.keys", isDirectory: true)
        try writeFixture("keys", in: keyCache, fileManager: fileManager)
        try Data("key".utf8).write(to: keyCache.appendingPathComponent("server.pem"), options: .atomic)
        let keyAssessment = workingCopyPolicy.assess(
            item(path: keyCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        )
        try expect(keyAssessment.decision == .blocked, "A cache root holding a deployment key must not be offerable.")
        try expect(keyAssessment.reason.contains("server.pem"), "The refusal must name the file that stopped it, not just the rule.")

        // Depth: a repository three levels down is still inside the folder that
        // would have been moved, and the reason must say where it was.
        let nestedCache = home.appendingPathComponent("Library/Caches/com.example.nested", isDirectory: true)
        try writeFixture("nested", in: nestedCache, fileManager: fileManager)
        let deepRepository = nestedCache.appendingPathComponent("project/sub/.git", isDirectory: true)
        try fileManager.createDirectory(at: deepRepository, withIntermediateDirectories: true)
        let nestedAssessment = workingCopyPolicy.assess(
            item(path: nestedCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        )
        try expect(nestedAssessment.decision == .blocked, "A repository nested inside a cache root must block the whole folder.")
        try expect(nestedAssessment.reason.contains("project/sub/.git"), "A nested refusal must say where inside the folder the repository is.")

        // The finding itself can be the sensitive file, not only the folder that
        // holds it.
        let looseKey = home.appendingPathComponent("Library/Caches/com.example.loose/id_rsa", isDirectory: false)
        try fileManager.createDirectory(at: looseKey.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("key".utf8).write(to: looseKey, options: .atomic)
        let looseAssessment = workingCopyPolicy.assess(
            item(path: looseKey, category: .cache, safety: .safeToReplace, association: .confirmed)
        )
        try expect(looseAssessment.decision == .blocked, "A key file offered as the finding itself must be refused by name.")

        // A git worktree records its repository in a `.git` *file*, so the check
        // cannot be "is this a directory named .git".
        let worktreeCache = home.appendingPathComponent("Library/Caches/com.example.worktree", isDirectory: true)
        try writeFixture("worktree", in: worktreeCache, fileManager: fileManager)
        try Data("gitdir: /elsewhere/.git/worktrees/x".utf8)
            .write(to: worktreeCache.appendingPathComponent(".git"), options: .atomic)
        try expect(
            workingCopyPolicy.assess(item(path: worktreeCache, category: .cache, safety: .safeToReplace, association: .confirmed)).decision == .blocked,
            "A worktree's .git file marks a working copy just as a .git directory does."
        )

        // Precision, which matters as much as the refusal: an extension in the key
        // list is not a filename in it, and ordinary cache contents are untouched.
        let extensionOnlyCache = home.appendingPathComponent("Library/Caches/com.example.extensionless", isDirectory: true)
        try writeFixture("extensionless", in: extensionOnlyCache, fileManager: fileManager)
        try Data("nothing".utf8).write(to: extensionOnlyCache.appendingPathComponent("key"), options: .atomic)
        try Data("nothing".utf8).write(to: extensionOnlyCache.appendingPathComponent("notes.md"), options: .atomic)
        try expect(
            workingCopyPolicy.assess(item(path: extensionOnlyCache, category: .cache, safety: .safeToReplace, association: .confirmed)).isEligible,
            "A file merely named after a keyword, with no key extension, must not refuse the folder."
        )

        // The memo, stated as a contract because it is a real consequence: the
        // answer is cached per path until a scan begins, so work created inside a
        // folder mid-session is seen on the next scan and not before.
        let laterRepository = home.appendingPathComponent("Library/Caches/com.example.later", isDirectory: true)
        try writeFixture("later", in: laterRepository, fileManager: fileManager)
        let laterItem = item(path: laterRepository, category: .cache, safety: .safeToReplace, association: .confirmed)
        try expect(workingCopyPolicy.assess(laterItem).isEligible, "A folder with nothing in it must be eligible before anything is created in it.")
        try fileManager.createDirectory(at: laterRepository.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try expect(workingCopyPolicy.assess(laterItem).isEligible, "Within one scan the policy must answer from its memo rather than re-reading the disk on every redraw.")
        workingCopyPolicy.invalidateWorkingCopyMemo()
        try expect(workingCopyPolicy.assess(laterItem).decision == .blocked, "Starting a scan must let the policy notice a repository created since the last one.")

        // And the guard only ever adds refusals: a path Housekeeping would already
        // have blocked is still blocked for its original reason.
        let credentialsCache = home.appendingPathComponent("Library/Caches/com.example.credentials", isDirectory: true)
        try writeFixture("credentials", in: credentialsCache, fileManager: fileManager)
        try Data("token".utf8).write(to: credentialsCache.appendingPathComponent(".npmrc"), options: .atomic)
        let credentialsAssessment = workingCopyPolicy.assess(
            item(path: credentialsCache, category: .cache, safety: .safeToReplace, association: .confirmed)
        )
        try expect(credentialsAssessment.decision == .blocked, "A folder holding a credential file must not be offerable.")

        // The Office add-in audit. Office's residue cannot be found by size or by
        // ownership: the orphaned pieces are a few hundred bytes each, and they
        // sit inside folders belonging to an application that is still very much
        // installed. It has to be looked for directly. A fixture is the only way
        // to exercise it, because the real folders are outside what this process
        // is allowed to read.
        let officeHome = testRoot.appendingPathComponent("OfficeHome", isDirectory: true)
        let officeStartup = officeHome
            .appendingPathComponent(OfficeAddInAudit.sharedFolderRelativePath, isDirectory: true)
            .appendingPathComponent("User Content.localized", isDirectory: true)
            .appendingPathComponent("Startup.localized", isDirectory: true)

        // Word's startup folder as it actually looks on this Mac: an add-in the
        // reader installed on purpose, beside companion files left behind by
        // sessions that ended badly.
        let wordFolder = officeStartup.appendingPathComponent("Word", isDirectory: true)
        try fileManager.createDirectory(at: wordFolder, withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 37_208).write(to: wordFolder.appendingPathComponent("Zotero.dotm"))
        try Data(repeating: 0x42, count: 162).write(to: wordFolder.appendingPathComponent("~$nkCreation.dotm"))
        for name in ["Excel", "PowerPoint"] {
            try fileManager.createDirectory(
                at: officeStartup.appendingPathComponent(name, isDirectory: true),
                withIntermediateDirectories: true
            )
        }

        let existingAddIn = officeHome.appendingPathComponent("Add-Ins/Real.dotm")
        try fileManager.createDirectory(at: existingAddIn.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x43, count: 128).write(to: existingAddIn)

        // The half of the problem that survives removing the file: the
        // application's own list of add-ins, still naming one that is gone.
        let excelSettings = officeHome.appendingPathComponent(
            "Library/Containers/com.microsoft.Excel/Data/Library/Preferences/com.microsoft.Excel.plist"
        )
        try fileManager.createDirectory(at: excelSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let excelSettingsBody: [String: Any] = [
            "AddIns": [
                "AcrobatExcelAddin": [
                    "Path": "/Library/Application Support/Adobe/MACPDFM/AcrobatExcelAddin.xlam",
                    "installed": true
                ],
                "SaveAsAdobePDF": [
                    "Path": "/Library/Application Support/Adobe/MACPDFM/SaveAsAdobePDF.xlam",
                    "installed": false
                ],
                "Zotero": [
                    "Path": existingAddIn.path
                ],
                // A relative add-in path, and an absolute path to something that
                // is not an add-in at all. Neither may become a finding.
                "Relative": ["Path": "Add-Ins/SaveAsAdobePDF.ppam"],
                "RecentDocument": ["Path": "/Users/someone/Documents/missing.docx"]
            ]
        ]
        try PropertyListSerialization
            .data(fromPropertyList: excelSettingsBody, format: .xml, options: 0)
            .write(to: excelSettings)

        // A second settings file in the same folder, under a name nobody would
        // guess. It must be read too: which file an application keeps its add-in
        // list in is not documented, and reading only the expected filename
        // reports nothing while looking like a clean Mac.
        let secondaryExcelSettings = excelSettings.deletingLastPathComponent()
            .appendingPathComponent("com.microsoft.Excel.officeaddins.plist")
        let secondaryBody: [String: Any] = [
            "RegisteredAddIns": [
                "Path": "/Library/Application Support/Adobe/MACPDFM/AcrobatPPTAddin.ppam",
                "registered": true
            ]
        ]
        try PropertyListSerialization
            .data(fromPropertyList: secondaryBody, format: .xml, options: 0)
            .write(to: secondaryExcelSettings)

        // A shortcut inside the same folder, pointing at a settings file that
        // belongs to nobody here and names an add-in that is gone. Reading
        // through it would attribute somebody else's contents to Excel.
        let decoyTarget = officeHome.appendingPathComponent("Elsewhere/decoy.plist")
        try fileManager.createDirectory(at: decoyTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization
            .data(fromPropertyList: ["AddIns": ["Path": "/Library/Application Support/Adobe/MACPDFM/Decoy.dotm"]] as [String: Any],
                  format: .xml,
                  options: 0)
            .write(to: decoyTarget)
        try fileManager.createSymbolicLink(
            at: excelSettings.deletingLastPathComponent().appendingPathComponent("com.microsoft.Excel.linked.plist"),
            withDestinationURL: decoyTarget
        )

        // A settings file that exists and cannot be read is the one case where an
        // empty answer means "not looked at" rather than "nothing wrong".
        let powerpointSettings = officeHome.appendingPathComponent(
            "Library/Containers/com.microsoft.Powerpoint/Data/Library/Preferences/com.microsoft.Powerpoint.plist"
        )
        try fileManager.createDirectory(at: powerpointSettings.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("unreadable".utf8).write(to: powerpointSettings)
        try fileManager.setAttributes([.posixPermissions: 0o000], ofItemAtPath: powerpointSettings.path)

        let officeOutcome = OfficeAddInAudit(homeDirectory: officeHome, fileManager: fileManager).run()

        try expect(officeOutcome.sharedFolderPresent, "A home with Office's shared folder in it must be audited rather than skipped.")
        try expect(officeOutcome.startupFoldersRead == 3, "Every Office startup folder present must be located and read.")
        try expect(!officeOutcome.startupFoldersUnreadable, "Readable startup folders must not be reported as unreadable.")

        // A companion file is judged only when its application is closed, so this
        // holds either way, and that is the point: beside a running application a
        // ~$ file is a live lock and not residue, and must not be called leftover.
        let wordRunning = officeOutcome.applicationsRunning.contains("Microsoft Word")
        let wordCompanions = officeOutcome.findings.filter {
            $0.kind == .staleCompanionFile && $0.applicationName == "Microsoft Word"
        }
        try expect(
            wordCompanions.count + (wordRunning ? 1 : 0) == 1,
            "A ~$ file in a closed application's startup folder must be reported exactly once, and left unjudged while that application runs."
        )
        try expect(
            officeOutcome.findings.filter { $0.kind == .staleCompanionFile }.count == wordCompanions.count,
            "Only ~$ companion files are residue: an add-in the reader installed on purpose is not, however small it is."
        )
        try expect(
            wordCompanions.allSatisfy { $0.url.lastPathComponent.hasPrefix("~$") },
            "The file reported must be the ~$ companion, counted rather than assumed from how many files the folder holds."
        )
        try expect(
            !officeOutcome.findings.contains { $0.kind == .staleCompanionFile && $0.applicationName == "Microsoft Excel" },
            "An empty startup folder must produce nothing at all."
        )

        let registrationFindings = officeOutcome.findings.filter { $0.kind == .danglingRegistration }
        try expect(
            registrationFindings.count == 2,
            "Each settings file holding a missing add-in must be reported, and a file holding none must not."
        )
        let excelRegistration = registrationFindings.first { $0.url.lastPathComponent == "com.microsoft.Excel.plist" }
        try expect(
            excelRegistration?.applicationName == "Microsoft Excel",
            "The entry must be attributed to the application whose settings file holds it."
        )
        try expect(
            excelRegistration != nil,
            "The finding must point at the settings file the entry was read out of, not at the add-in that is missing."
        )

        // The same folder, a name nobody would have guessed, and the add-in list
        // inside it: found because the folder is read rather than a filename
        // assumed.
        let secondaryRegistration = registrationFindings.first {
            $0.url.lastPathComponent == "com.microsoft.Excel.officeaddins.plist"
        }
        try expect(
            secondaryRegistration?.registrations.contains {
                $0.namedPath.hasSuffix("AcrobatPPTAddin.ppam") && $0.switchName == "registered" && $0.isSwitchedOn == true
            } == true,
            "A settings file under an unexpected name must be read, and PowerPoint's switch name must be recognised as well as Excel's."
        )
        try expect(
            !registrationFindings.contains {
                $0.url.lastPathComponent.contains("linked") || $0.url.lastPathComponent == "decoy.plist"
            },
            "A shortcut in a settings folder must not be followed into a settings file that belongs to nobody here."
        )

        let registrations = excelRegistration?.registrations ?? []
        try expect(registrations.count == 2, "Both missing add-ins must be reported, and one whose file is still on the disk must not be.")
        try expect(
            registrations.contains {
                $0.namedPath.hasSuffix("AcrobatExcelAddin.xlam") && $0.isSwitchedOn == true && $0.switchName == "installed"
            },
            "A switched-on entry must be reported as switched on, naming the setting that switches it."
        )
        try expect(
            registrations.contains { $0.namedPath.hasSuffix("SaveAsAdobePDF.xlam") && $0.isSwitchedOn == false },
            "A switched-off entry is dormant and must be reported as switched off rather than warned about."
        )
        try expect(
            registrations.allSatisfy { $0.namedPath.hasPrefix("/") },
            "A relative add-in path must never be resolved against a folder of Housekeeping's choosing."
        )
        try expect(
            !registrations.contains { $0.namedPath.hasSuffix(".docx") },
            "A settings file also names recent documents; a missing document is not a missing add-in."
        )

        let registrationExplanation = excelRegistration?.explanation ?? ""
        try expect(
            registrationExplanation.contains("not something Housekeeping can do for you"),
            "The explanation must say plainly that clearing a switched-on entry is a step inside the application itself."
        )
        try expect(
            registrationExplanation.contains("switched off"),
            "The explanation must keep the dormant entry separate from the one that will complain on every launch."
        )

        try expect(
            officeOutcome.unreadableSettings == ["Microsoft PowerPoint"],
            "A settings file that exists and cannot be read must be reported as unread, never passed over as clean."
        )

        let bareHome = testRoot.appendingPathComponent("BareHome", isDirectory: true)
        try fileManager.createDirectory(at: bareHome, withIntermediateDirectories: true)
        let bareOutcome = OfficeAddInAudit(homeDirectory: bareHome, fileManager: fileManager).run()
        try expect(!bareOutcome.sharedFolderPresent, "Office absent must be distinguishable from Office present and clean.")
        try expect(bareOutcome.findings.isEmpty, "A Mac without Office has no add-in residue to report.")
        try expect(
            bareOutcome.unreadableSettings.isEmpty && bareOutcome.applicationsRunning.isEmpty,
            "A Mac without Office must produce no caveats at all."
        )

        // MARK: - Comparing two folders and closing the distance

        // Everything below runs against folders under `testRoot` and a quarantine
        // under the same, so a bug in the reconcile cannot move a real file. The
        // engine takes both by injection for exactly this reason.
        let pairRoot = testRoot.appendingPathComponent("Pair", isDirectory: true)
        let sideA = pairRoot.appendingPathComponent("Library", isDirectory: true)
        let sideB = pairRoot.appendingPathComponent("Backup", isDirectory: true)
        let reconcileHome = testRoot.appendingPathComponent("ReconcileHome", isDirectory: true)
        let reconcileQuarantine = CleanupEngine.quarantineURL(homeDirectory: reconcileHome)
        let reconcileEngine = ReconcileEngine(
            cleanupEngine: CleanupEngine(
                homeDirectory: reconcileHome,
                quarantineRoot: reconcileQuarantine,
                fileManager: fileManager
            ),
            supportDirectory: testRoot.appendingPathComponent("Support", isDirectory: true),
            fileManager: fileManager
        )
        let quiet: (ReconcileProgress) -> Void = { _ in }
        let neverCancelled: () -> Bool = { false }

        // A fixed date, so "the same file" and "the same name, different file"
        // are decided by the fixtures rather than by how long the test took.
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        try writeFile("same", at: "both/same.txt", in: sideA, modified: base, fileManager: fileManager)
        try writeFile("same", at: "both/same.txt", in: sideB, modified: base, fileManager: fileManager)
        try writeFile("only-a", at: "gap/fromA.txt", in: sideA, modified: base, fileManager: fileManager)
        try writeFile("only-b", at: "gap/fromB.txt", in: sideB, modified: base, fileManager: fileManager)
        // Same length, different bytes, and a different date so the cheap key
        // cannot answer — which is the band that has to fall through to hashing.
        try writeFile("AAAA", at: "clash/collide.txt", in: sideA, modified: base, fileManager: fileManager)
        try writeFile("BBBB", at: "clash/collide.txt", in: sideB, modified: base.addingTimeInterval(-3600), fileManager: fileManager)

        let pair = makePair(label: "Synthetic", a: sideA, b: sideB)
        let report = reconcileEngine.compare(pair: pair, progress: quiet, isCancelled: neverCancelled)

        try expect(report.unreachableSide == nil, "Both sides exist, so the comparison should have run.")
        try expect(report.isComplete, "Nothing about this pair is unreadable, so the comparison should call itself complete.")
        try expect(
            report.identicalCount == 1,
            "The one file present on both sides with the same length and the same timestamp is identical and must be read no further."
        )
        try expect(
            report.missingFromB.map(\.relativePath) == ["gap/fromA.txt"],
            "A file on the library side and not on the backup side is a gap the backup side is missing."
        )
        try expect(
            report.missingFromA.map(\.relativePath) == ["gap/fromB.txt"],
            "A file only on the backup side is reported as the other direction, not folded into the same list."
        )
        try expect(
            report.collisions.map(\.relativePath) == ["clash/collide.txt"],
            "Same name, same length, different contents on the two sides must be reported as a collision rather than as identical."
        )
        try expect(
            report.collisions.first?.otherSize == 4,
            "A collision has to carry both sizes, because the two numbers are the whole reason a person is being asked."
        )
        try expect(report.moves.isEmpty, "No file was moved between the two sides here, so nothing should be reported as moved.")

        // A drive that is not there must stop the comparison, never shape it.
        // Read the other way round this is the most destructive result the app
        // could produce: a whole library "missing" because it was unplugged.
        let absentPair = makePair(
            label: "One Side Gone",
            a: sideA,
            b: pairRoot.appendingPathComponent("NotMounted", isDirectory: true)
        )
        let absent = reconcileEngine.compare(pair: absentPair, progress: quiet, isCancelled: neverCancelled)
        try expect(absent.unreachableSide == .b, "A side that is not mounted must be named as the unreachable one.")
        try expect(absent.findings.isEmpty, "An unreachable side must produce no findings at all, not a library's worth of gaps.")
        try expect(absent.gapCount == 0, "Nothing may be counted as missing when one of the two sides was never read.")
        try expect(
            reconcileEngine.plan(for: absent, pair: absentPair).isEmpty,
            "An unreachable side must produce no proposals, so there is nothing for anyone to tick by accident."
        )

        // An exclusion suppresses absence and nothing else: a file present on
        // both sides under an excluded prefix is still compared.
        try writeFile("marjan", at: "Other Photos/Marjan's Photos/m.txt", in: sideA, modified: base, fileManager: fileManager)
        try writeFile("MARJAN", at: "Other Photos/Marjan's Photos/m.txt", in: sideB, modified: base.addingTimeInterval(-60), fileManager: fileManager)
        let photosPair = makePair(
            label: "Photos", a: sideA, b: sideB,
            exclusions: ReconcileConventions.photosOneSidedPaths
        )
        let photosReport = reconcileEngine.compare(pair: photosPair, progress: quiet, isCancelled: neverCancelled)
        try expect(
            !photosReport.missingFromB.contains { $0.relativePath.contains("Marjan") },
            "A path that is deliberately one-sided must never be reported as a gap, however loudly the two trees disagree about it."
        )
        try expect(
            photosReport.collisions.contains { $0.relativePath.contains("Marjan") },
            "An exclusion must suppress absence only — the same path on both sides is still compared."
        )

        let videoPair = makePair(label: "Video", a: sideA, b: sideB, includedExtensions: ["mp4"])
        try writeFile("movie", at: "reel/movie.mp4", in: sideA, modified: base, fileManager: fileManager)
        try writeFile("clip", at: "reel/clip.mov", in: sideA, modified: base, fileManager: fileManager)
        let videoReport = reconcileEngine.compare(pair: videoPair, progress: quiet, isCancelled: neverCancelled)
        try expect(
            videoReport.missingFromB.map(\.relativePath) == ["reel/movie.mp4"],
            "When a pair names the extensions it covers, everything else must be left out of the comparison entirely."
        )

        // What to do about it.
        let plan = reconcileEngine.plan(for: report, pair: pair)
        let copies = plan.filter { $0.action == .copy }
        try expect(copies.count == 1, "Exactly the one gap in the copy direction should be proposed as a copy.")
        try expect(copies.first?.relativePath == "gap/fromA.txt", "The copy should be the file the backup side is missing.")
        try expect(
            copies.first?.isSelected == true,
            "A copy comes out ticked, because a copy is what the pair was declared for and nothing runs until the button is pressed."
        )
        try expect(
            copies.first?.sourcePath == sideA.appendingPathComponent("gap/fromA.txt").path
                && copies.first?.destinationPath == sideB.appendingPathComponent("gap/fromA.txt").path,
            "A copy has to read from the library side and write to the backup side, in that direction and no other."
        )
        try expect(
            plan.filter { $0.action == .quarantine }.isEmpty,
            "Nothing here is a stray copy, so nothing should be proposed to be taken out."
        )
        try expect(
            plan.filter { $0.action == .decide }.count == 2,
            "The collision and the file that exists only on the backup side both need a person, and neither comes out ticked."
        )
        try expect(
            plan.filter { $0.action == .decide }.allSatisfy { !$0.isSelected },
            "Housekeeping must never choose between two files that differ, so nothing it cannot decide may come out ticked."
        )

        // A closed archive is still worth comparing, but it must say why nothing
        // is proposed rather than presenting an empty plan as good news.
        let frozenPair = makePair(label: "Frozen", a: sideA, b: sideB, frozenSide: .b)
        let frozenPlan = reconcileEngine.plan(for: report, pair: frozenPair)
        try expect(
            frozenPlan.filter { $0.action == .copy }.isEmpty,
            "A frozen side must never be copied into."
        )
        let frozenRow = frozenPlan.first { $0.reason.contains("which is closed") }
        try expect(frozenRow != nil, "A frozen side with gaps must say so, because a silent empty plan reads as nothing being missing.")
        try expect(
            frozenRow?.action == .decide && frozenRow?.isSelected == false,
            "The frozen-side row is an explanation, not an action, so it must not be ticked and must not be carried out."
        )
        try expect(
            frozenRow?.reason.contains("1 file ") == true,
            "The frozen-side row must count the files that would have been copied across."
        )

        // Nothing ticked means nothing happens and no record is opened.
        var unticked = copies
        unticked[0].isSelected = false
        let idle = try await reconcileEngine.apply(unticked, pair: pair, progress: quiet)
        try expect(
            !idle.didAnything && idle.journalURL == nil,
            "With nothing ticked, apply must do nothing at all — no copy, no move, and not even a run record."
        )

        // Doing the copy.
        let applied = try await reconcileEngine.apply(copies, pair: pair, progress: quiet)
        try expect(applied.copied == 1, "The ticked copy should have been made.")
        let copiedURL = sideB.appendingPathComponent("gap/fromA.txt")
        try expect(fileManager.fileExists(atPath: copiedURL.path), "The file should now be on the backup side.")
        let copiedText = try String(contentsOf: copiedURL, encoding: .utf8)
        try expect(copiedText == "only-a", "The copy must carry the original's contents.")
        try expect(applied.failures.isEmpty, "A copy into an empty destination should not fail.")

        // A real copy, never a link. Writing to the new name with a plain
        // truncating write would reach back into the original through a shared
        // inode, which is the corruption this app must never cause.
        try Data("changed".utf8).write(to: copiedURL)
        let originalText = try String(contentsOf: sideA.appendingPathComponent("gap/fromA.txt"), encoding: .utf8)
        try expect(
            originalText == "only-a",
            "Writing to the copy must not touch the original — a hardlink here would have corrupted the library side."
        )

        guard let journalURL = applied.journalURL else {
            throw TestFailure.assertion("A run that changed something must leave a record behind.")
        }
        try expect(fileManager.fileExists(atPath: journalURL.path), "The record must exist on disk, not only in the returned value.")
        let journalText = try String(contentsOf: journalURL, encoding: .utf8)
        // Read back rather than string-matched: the record is JSON, and a JSON
        // encoder is free to spell a path differently from the way it was typed.
        let journalDecoder = JSONDecoder()
        journalDecoder.dateDecodingStrategy = .iso8601
        let entries = journalText
            .split(separator: "\n")
            .compactMap { try? journalDecoder.decode(ReconcileJournalEntry.self, from: Data($0.utf8)) }
        try expect(
            entries.contains { $0.action == "copy" && $0.destination == copiedURL.path && $0.outcome == "copied" },
            "The record must name where the file went, which is the whole of what an undo needs."
        )
        try expect(
            journalText.contains("planned"),
            "The record must hold the plan, not only the outcome, so a run interrupted half-way can be read back."
        )
        try expect(
            journalURL.path.hasPrefix(testRoot.path + "/"),
            "The record belongs in the support folder the engine was built with, so a test never writes into the reader's own run history."
        )

        // A proposal pointing outside the pair must be refused rather than
        // trusted, because the plan is data and data can be wrong.
        let escapedPath = testRoot.appendingPathComponent("escaped.txt").path
        let rogue = ReconcileProposal(
            id: "rogue", action: .copy, relativePath: "escaped.txt",
            sourcePath: sideA.appendingPathComponent("gap/fromA.txt").path,
            destinationPath: escapedPath,
            size: 6, reason: "test", isSelected: true
        )
        let refused = try await reconcileEngine.apply([rogue], pair: pair, progress: quiet)
        try expect(refused.copied == 0, "A destination outside the pair must never be written to.")
        try expect(refused.failures.count == 1, "A refused copy has to be reported, not silently dropped.")
        try expect(
            !fileManager.fileExists(atPath: escapedPath),
            "Nothing may have been written outside the two folders the pair covers."
        )

        // The same file at two paths: the extra copy is the stray, and taking it
        // out must go through Quarantine rather than through a deletion.
        let moveRoot = testRoot.appendingPathComponent("MovePair", isDirectory: true)
        let moveA = moveRoot.appendingPathComponent("Library", isDirectory: true)
        let moveB = moveRoot.appendingPathComponent("Backup", isDirectory: true)
        try writeFile("relocated", at: "archive/old-name.txt", in: moveA, modified: base, fileManager: fileManager)
        try writeFile("relocated", at: "current/new-name.txt", in: moveB, modified: base, fileManager: fileManager)
        let movePair = makePair(label: "Moved", a: moveA, b: moveB)
        let moveReport = reconcileEngine.compare(pair: movePair, progress: quiet, isCancelled: neverCancelled)
        try expect(
            moveReport.moves.count == 1,
            "A file at a different path on each side but with the same contents is a move, not one gap in each direction."
        )
        try expect(
            moveReport.moves.first?.relativePath == "archive/old-name.txt"
                && moveReport.moves.first?.otherRelativePath == "current/new-name.txt",
            "A move has to name both paths, because the pair of them is what says which copy is the spare."
        )
        try expect(
            moveReport.gapCount == 0,
            "A recognised move is not a gap — counting it as one would report a tidy-up as data loss."
        )

        let movePlan = reconcileEngine.plan(for: moveReport, pair: movePair)
        let strays = movePlan.filter { $0.action == .quarantine }
        try expect(strays.count == 1, "The stray copy is the one thing worth proposing, and it must be proposed once.")
        try expect(
            strays.first?.sourcePath == moveB.appendingPathComponent("current/new-name.txt").path,
            "The stray is the copy on the side that gets written to — the library's placement is what is taken as the truth."
        )
        try expect(
            strays.first?.isSelected == false,
            "A removal never comes out ticked, however sure the comparison is."
        )

        var tickedStrays = strays
        tickedStrays[0].isSelected = true
        let movedResult = try await reconcileEngine.apply(tickedStrays, pair: movePair, progress: quiet)
        try expect(movedResult.movedAside == 1, "The ticked stray should have been moved aside.")
        try expect(
            !fileManager.fileExists(atPath: moveB.appendingPathComponent("current/new-name.txt").path),
            "The stray should no longer be sitting in the backup tree."
        )
        try expect(
            fileManager.fileExists(atPath: moveA.appendingPathComponent("archive/old-name.txt").path),
            "The library's own copy is the one being kept, so it must still be exactly where it was."
        )

        // The invariant the whole app rests on: nothing is deleted. The stray is
        // gone from the tree and is findable under Quarantine, which is the
        // difference between taken out of the way and destroyed.
        let quarantined = allFiles(under: reconcileQuarantine, fileManager: fileManager)
        try expect(
            quarantined.contains { (try? String(contentsOf: $0, encoding: .utf8)) == "relocated" },
            "Everything that left a tree must be sitting in Quarantine, where it can be put back."
        )
        try expect(
            !quarantined.isEmpty,
            "A reconcile that moved a file aside must have left a Quarantine record behind it."
        )

        // MARK: - Clean Up: what it refuses to touch

        // Bulk cleaning is always scoped to the current visible result set.
        // Changing search or category must never select paths the user cannot
        // see, and clearing the current scope must not alter another category.
        try await MainActor.run {
            let first = CleanCandidate(
                url: home.appendingPathComponent("Library/Caches/Cache A"),
                size: 20, modified: nil, category: .everydayJunk,
                name: "Cache A", detail: "fixture"
            )
            let hidden = CleanCandidate(
                url: home.appendingPathComponent("Library/Caches/Cache B"),
                size: 30, modified: nil, category: .everydayJunk,
                name: "Cache B", detail: "fixture"
            )
            let other = CleanCandidate(
                url: home.appendingPathComponent("Library/Developer/Build"),
                size: 40, modified: nil, category: .developerLeftovers,
                name: "Build", detail: "fixture"
            )
            let related = CleanCandidate(
                url: home.appendingPathComponent("Library/Application Support/Mock/Work.db"),
                size: 500, modified: nil, category: .uninstall,
                name: "Work.db", detail: "Potential personal data"
            )
            let app = InstalledApp(
                url: home.appendingPathComponent("Applications/Mock.app"),
                name: "Mock", bundleIdentifier: "com.example.mock", version: nil,
                size: 100, leftovers: [related]
            )
            let snapshot = CleanerSnapshot(candidates: [first, hidden, other], apps: [app], trash: TrashSummary(), notes: [])
            let picker = CleanerModel(snapshot: snapshot)
            try expect(picker.includedRelatedPaths.isEmpty, "App support data must not be included by default.")
            picker.toggleRelated(related)
            try expect(picker.includedRelatedPaths.contains(related.id), "Explicitly selected related data must be included.")
            picker.toggleRelated(related)
            try expect(picker.includedRelatedPaths.isEmpty, "Related-data opt-in must be reversible.")
            picker.query = "Cache A"
            picker.setVisible(selected: true)
            try expect(picker.selectedCandidates.map(\.id) == [first.id], "Bulk select must not pick hidden or other-category results.")
            picker.query = ""
            try expect(picker.selectedCandidates.count == 1, "Clearing search must not silently select additional paths.")
            picker.category = .developerLeftovers
            try expect(picker.selectedOutsideVisibleCount == 1, "Selection summary must count items outside the current view.")
            picker.clearVisibleSelection()
            try expect(picker.selectedCandidates.map(\.id) == [first.id], "Deselecting shown must preserve another category's selection.")
            picker.setVisible(selected: true)
            try expect(Set(picker.selectedCandidates.map(\.id)) == Set([first.id, other.id]), "Selecting another category must only add that category.")
            picker.clearSelection()
            try expect(picker.selectedCandidates.isEmpty, "Explicit Clear All Selections must clear all categories.")
        }


        // Everything the Clean Up screen moves goes through `quarantineRepairs`,
        // which skips the normal cleanup policy on purpose. What keeps that safe
        // is its own three refusals: the root, the home folder, the Quarantine
        // folder, anything that contains either of them, and paths that no longer
        // exist. Those are the lines worth a test, because this is the one entry
        // point that does not pass through `CleanupSafetyPolicy` first.
        let cleanerEngine = CleanupEngine(
            homeDirectory: home,
            quarantineRoot: quarantine,
            fileManager: fileManager
        )
        let junk = home.appendingPathComponent("Downloads/junk.txt", isDirectory: false)
        try writeFile("junk", at: "Downloads/junk.txt", in: home, modified: Date(), fileManager: fileManager)

        let refusals = try await cleanerEngine.quarantineRepairs(
            paths: [
                "/",
                home.path,
                quarantine.path,
                testRoot.path,
                home.appendingPathComponent("Downloads/not-there.txt").path,
            ],
            category: "Clean Up",
            reason: "Scope test"
        )
        try expect(refusals.movedPaths.isEmpty, "The cleaner must not move the root, the home folder, Quarantine, a folder containing them, or a path that does not exist.")

        let moved = try await cleanerEngine.quarantineRepairs(
            paths: [junk.path],
            category: "Clean Up",
            reason: "Scope test"
        )
        try expect(moved.movedPaths == [junk.path], "An ordinary file inside the home folder is exactly what the cleaner is for.")
        try expect(
            !fileManager.fileExists(atPath: junk.path),
            "A moved file must leave its original path."
        )

        // MARK: - What a moved folder is recorded as weighing

        // A folder's own `.size` is the size of its directory entry — a few
        // hundred bytes — not of what is inside it. The Quarantine screen shows
        // the recorded number, so measuring the entry made a 3 GB model library
        // read as 96 bytes and a 36 GB sweep as 25 KB.
        let sizedFolder = home.appendingPathComponent("Downloads/sized-folder", isDirectory: true)
        try fileManager.createDirectory(at: sizedFolder, withIntermediateDirectories: true)
        var expectedBytes: Int64 = 0
        for index in 0..<5 {
            let part = sizedFolder.appendingPathComponent("part-\(index).bin")
            try Data(repeating: 7, count: 200_000).write(to: part)
            let values = try part.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            expectedBytes += Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
        }
        _ = try await cleanerEngine.quarantineRepairs(
            paths: [sizedFolder.path],
            category: "Clean Up",
            reason: "Size test"
        )
        let manifests = (try? fileManager.contentsOfDirectory(atPath: quarantine.path)) ?? []
        var recordedSize: Int64?
        for name in manifests where !name.hasPrefix(".") {
            let manifestURL = quarantine.appendingPathComponent(name).appendingPathComponent("manifest.json")
            // Read as plain JSON: the manifest's own type is private to the
            // engine, and the test is about the number it wrote.
            guard let data = try? Data(contentsOf: manifestURL),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = root["items"] as? [[String: Any]] else { continue }
            for item in items where item["originalPath"] as? String == sizedFolder.path {
                recordedSize = item["size"] as? Int64 ?? (item["size"] as? Int).map(Int64.init)
            }
        }
        try expect(recordedSize != nil, "A moved folder must appear in a manifest.")
        try expect(
            (recordedSize ?? 0) >= expectedBytes,
            "A moved folder must be recorded at the size of its contents, not the size of its directory entry. Recorded \(recordedSize ?? 0) of \(expectedBytes) bytes."
        )

        // MARK: - Models are never offered for cleaning

        try expect(
            ModelStorageGuard.isModelLibrary(home.appendingPathComponent(".cache/huggingface/hub", isDirectory: true), home: home),
            "The Hugging Face cache is model storage even though the files inside it have no telling extension."
        )
        try expect(
            ModelStorageGuard.isModelLibrary(home.appendingPathComponent(".omlx", isDirectory: true), home: home)
            && ModelStorageGuard.isModelLibrary(home.appendingPathComponent(".omlx/models", isDirectory: true), home: home),
            "oMLX root and ~/.omlx/models must be protected as model storage."
        )
        try expect(
            !ModelStorageGuard.isModelLibrary(home.appendingPathComponent(".omlx/cache", isDirectory: true), home: home)
            && !ModelStorageGuard.isModelLibrary(home.appendingPathComponent(".omlx/logs", isDirectory: true), home: home),
            "oMLX prompt cache and logs must remain disposable AI caches rather than protected model weights."
        )

        // Plain-English reader guides for ~/.omlx, ~/.cache, ~/.cache/huggingface & omlx.json rule
        let omlxRuleURL = repoRoot.appendingPathComponent("Housekeeping/Resources/Rules/omlx.json")
        let omlxRuleData = try Data(contentsOf: omlxRuleURL)
        let omlxRule = try JSONDecoder().decode(ApplicationRule.self, from: omlxRuleData)
        try expect(omlxRule.name == "oMLX" && omlxRule.bundleIdentifier == "app.omlx",
                   "omlx.json must identify oMLX with bundleIdentifier app.omlx.")
        try expect(omlxRule.knownPaths.contains(where: { $0.relativePath == ".omlx/models" && $0.category == .downloadedModels })
                   && omlxRule.knownPaths.contains(where: { $0.relativePath == ".omlx/cache" && $0.category == .cache }),
                   "omlx.json must declare .omlx/models as downloadedModels and .omlx/cache as cache.")

        let omlxModelsItem = item(path: home.appendingPathComponent(".omlx/models", isDirectory: true), category: .downloadedModels, safety: .reviewFirst, association: .confirmed)
        let omlxCacheItem = item(path: home.appendingPathComponent(".omlx/cache", isDirectory: true), category: .cache, safety: .safeToReplace, association: .confirmed)
        let dotCacheItem = item(path: home.appendingPathComponent(".cache", isDirectory: true), category: .applicationData, safety: .reviewFirst, association: .possible)
        let hfCacheItem = item(path: home.appendingPathComponent(".cache/huggingface", isDirectory: true), category: .shared, safety: .sharedResource, association: .confirmed)

        try expect(omlxModelsItem.readerGuide.whatItIs.contains("oMLX") && omlxModelsItem.readerGuide.whatItIs.contains("NOT junk"),
                   "~/.omlx/models readerGuide must clearly explain it holds local oMLX AI models and is NOT junk.")
        try expect(omlxCacheItem.readerGuide.risk == .low && omlxCacheItem.readerGuide.necessity.contains(".omlx/models"),
                   "~/.omlx/cache readerGuide must explain it is rebuildable KV cache leaving ~/.omlx/models untouched.")
        try expect(dotCacheItem.readerGuide.whatItIs.contains("~/.cache") && dotCacheItem.readerGuide.necessity.contains("NOT safe to delete blindly"),
                   "~/.cache root readerGuide must explain what ~/.cache is and warn against wiping it blindly.")
        try expect(hfCacheItem.readerGuide.whatItIs.contains("Hugging Face") && hfCacheItem.readerGuide.whatItIs.contains("NOT junk"),
                   "~/.cache/huggingface readerGuide must explain it stores downloaded AI/voice models and is NOT junk.")

        let disk491 = Int64(491_330_000_000).diskReadable
        try expect(disk491.contains("491") && disk491.contains("GB"),
                   "Int64.diskReadable must format disk capacities in decimal GB matching macOS Finder (got '\(disk491)').")

        // LearnedPathMemory persistence, O(1) lookup, secret-safe clues, and new AI/dev rules
        for ruleFile in ["hermes.json", "cursor.json", "rust.json", "opencode.json", "dsh.json", "voicestudio.json"] {
            let rURL = repoRoot.appendingPathComponent("Housekeeping/Resources/Rules/\(ruleFile)")
            let rData = try Data(contentsOf: rURL)
            let decoded = try JSONDecoder().decode(ApplicationRule.self, from: rData)
            try expect(!decoded.name.isEmpty && !decoded.knownPaths.isEmpty,
                       "Rule \(ruleFile) must decode cleanly with name and knownPaths.")
        }

        let learnedFile = quarantine.deletingLastPathComponent().appendingPathComponent("LearnedPaths.json")
        let learnedMem = LearnedPathMemory(fileURL: learnedFile, homeDirectory: home)
        let customFolder = home.appendingPathComponent(".custom-agent", isDirectory: true)
        try fileManager.createDirectory(at: customFolder, withIntermediateDirectories: true)
        try writeFile("secret=123", at: ".custom-agent/.env", in: home, modified: Date(), fileManager: fileManager)
        try writeFile("{\"name\":\"custom-agent\",\"description\":\"A local helper tool\"}", at: ".custom-agent/package.json", in: home, modified: Date(), fileManager: fileManager)
        try writeFile("ok", at: ".custom-agent/models/weights.safetensors", in: home, modified: Date(), fileManager: fileManager)

        let safeClues = PathIdentifier.collectSafeClues(at: customFolder, fileManager: fileManager)
        try expect(!safeClues.topEntries.contains(".env") && safeClues.packageName == "custom-agent" && safeClues.hasModelWeights,
                   "PathIdentifier.collectSafeClues must redact .env secrets while reading safe package.json and model clues.")
        try expect(PathIdentifier.isSensitiveFilename("oauth_token.json") && PathIdentifier.isSensitiveFilename("id_rsa") && !PathIdentifier.isSensitiveFilename("README.md"),
                   "PathIdentifier.isSensitiveFilename must filter secrets/keys while allowing ordinary docs.")

        let searchURL = PathIdentifier.safeWebSearchURL(folderName: ".hermes", parentName: "Users")
        try expect(searchURL?.absoluteString.contains("duckduckgo.com") == true
                   && searchURL?.absoluteString.contains("Users") == false
                   && searchURL?.absoluteString.contains(".hermes") == true,
                   "safeWebSearchURL must sanitize folder names and never leak user paths.")

        let parsedAI = PathIdentifier.parseAIJSON(
            "Here is the JSON: {\"displayName\":\"Hermes\",\"whatItIs\":\"Local AI agent home.\",\"whyItExists\":\"Stores profiles and skills.\",\"safetyNote\":\"Keep it if you use Hermes.\"}",
            defaultName: ".hermes",
            source: .localOMLX
        )
        try expect(parsedAI?.displayName == "Hermes" && parsedAI?.source == .localOMLX,
                   "PathIdentifier.parseAIJSON must extract valid JSON from local AI replies.")

        learnedMem.remember(
            url: customFolder,
            displayName: "Custom Agent",
            whatItIs: "Stores Custom Agent state.",
            whyItExists: "Created by Custom Agent.",
            safetyNote: "Keep while using Custom Agent.",
            source: .localInspection
        )
        let reloadedMem = LearnedPathMemory(fileURL: learnedFile, homeDirectory: home)
        try expect(reloadedMem.lookup(url: customFolder)?.displayName == "Custom Agent",
                   "LearnedPathMemory must persist and reload entries with O(1) lookup.")
        try expect(reloadedMem.forget(url: customFolder) && reloadedMem.lookup(url: customFolder) == nil,
                   "LearnedPathMemory.forget must remove the entry cleanly.")

        let batchEval = policy.assessAll([eligible, mislabeledDocument, omlxModelsItem])
        try expect(batchEval.assessments.count == 3
                   && batchEval.assessments[eligible.id]?.isEligible == true
                   && batchEval.assessments[mislabeledDocument.id]?.isEligible == false
                   && batchEval.recommended.map(\.id) == [eligible.id],
                   "CleanupSafetyPolicy.assessAll must precompute exact per-item assessments and recommended items off the main thread.")
        let drawThings = home.appendingPathComponent("Library/Containers/com.liuliu.draw-things", isDirectory: true)
        try fileManager.createDirectory(at: drawThings.appendingPathComponent("Data/Documents/Models", isDirectory: true), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 9_000_000)
            .write(to: drawThings.appendingPathComponent("Data/Documents/Models/flux.ckpt-tensordata"))
        try expect(
            ModelStorageGuard.isModelLibrary(drawThings, home: home),
            "A container holding a multi-megabyte weight file is model storage, whether or not the app is still installed."
        )
        let ordinaryFolder = home.appendingPathComponent("Documents/ordinary", isDirectory: true)
        try writeFile("a note", at: "Documents/ordinary/note.txt", in: home, modified: Date(), fileManager: fileManager)
        try expect(
            !ModelStorageGuard.isModelLibrary(ordinaryFolder, home: home),
            "An ordinary folder of documents is not model storage."
        )

        // MARK: - Apple's group containers are never orphans

        // macOS wraps its own group containers: `group.com.apple.VoiceMemos.shared`,
        // `UBF8T346G9.Office`, `3L68KQB4HG.group.com.readdle.smartemail`. Testing
        // the raw name for a leading `com.apple.` missed every one of them, which
        // is how Voice Memos recordings and the Notes database were offered as
        // orphans of an app that was never uninstalled.
        try expect(
            OrphanScanner.matchName("group.com.apple.VoiceMemos.shared") == "com.apple.voicememos.shared",
            "A `group.` wrapper must not hide an Apple identifier."
        )
        try expect(
            OrphanScanner.matchName("3L68KQB4HG.group.com.readdle.smartemail") == "com.readdle.smartemail",
            "A team-id wrapper must not hide an app identifier."
        )
        try expect(
            OrphanScanner.matchName("com.apple.notes") == "com.apple.notes",
            "An unwrapped identifier must come back unchanged."
        )

        // MARK: - The line between junk and something you cannot get back

        // A sweep is answered with one button, so nothing it carries may be
        // something a person would have to make again. These are the folders
        // that cost Morad his Voice Memos and his Notes database on 2026-11-06.
        let groupContainers = home.appendingPathComponent("Library/Group Containers/group.com.apple.notes", isDirectory: true)
        try fileManager.createDirectory(at: groupContainers, withIntermediateDirectories: true)
        try writeFile("not a real database", at: "Library/Group Containers/group.com.apple.notes/NoteStore.sqlite", in: home, modified: Date(), fileManager: fileManager)

        func refusal(_ path: URL, _ intent: CleanupIntent = .sweep) -> String? {
            if case .refused(let why) = ProtectedDataPolicy.verdict(for: path, home: home, intent: intent) { return why }
            return nil
        }

        try expect(refusal(groupContainers) != nil, "An app group container is never swept.")

        // A download cache is not free to remove; the reader is told which ones
        // cost bandwidth before anything moves.
        func cost(_ relative: String) -> RebuildCost {
            CleanerScanner.rebuildCost(for: home.appendingPathComponent(relative), home: home)
        }
        try expect(cost(".npm/_cacache").isDownload, "npm's cache has to come back over the network.")
        try expect(cost(".gradle/caches").isDownload, "Gradle's cache has to come back over the network.")
        try expect(cost(".cache/uv").isDownload, "uv's cache has to come back over the network.")
        try expect(cost(".cache/codex-runtimes").isDownload, "Codex's runtime is downloaded again.")
        try expect(cost(".nuget/packages").isDownload, "NuGet's package cache is downloaded again.")
        try expect(cost(".local/share/NuGet/http-cache").isDownload, "NuGet's HTTP cache is downloaded again.")
        try expect(cost(".hermes/cache/pnpm").isDownload, "Hermes's pnpm cache is downloaded again.")
        try expect(cost(".hermes/cache/uv").isDownload, "Hermes's uv cache is downloaded again.")
        try expect(ModelStorageGuard.isDisposableAIJunk(home.appendingPathComponent(".hermes/cache/pnpm"), home: home),
                   "Hermes pnpm cache is disposable AI junk.")
        try expect(ModelStorageGuard.isDisposableAIJunk(home.appendingPathComponent(".hermes/cache/uv"), home: home),
                   "Hermes uv cache is disposable AI junk.")
        try expect(!ModelStorageGuard.isDisposableAIJunk(home.appendingPathComponent(".hermes/profiles/default/config.yaml"), home: home),
                   "Hermes user profiles are never disposable AI junk.")
        try expect(!cost("Library/Caches/com.example.app").isDownload, "An ordinary app cache is rebuilt on this Mac.")
        try expect(!cost("Library/Developer/Xcode/DerivedData").isDownload, "DerivedData is built again locally.")
        try expect(refusal(home.appendingPathComponent("Library/Containers/com.example.app")) != nil, "A sandboxed container is never swept.")
        try expect(refusal(home.appendingPathComponent("Library/Application Support/SomeApp")) != nil, "Application Support is never swept.")
        try expect(refusal(home.appendingPathComponent("Documents/Chapter One")) != nil, "Documents are never swept.")
        try expect(
            refusal(URL(fileURLWithPath: "/Applications/Some App.app")) != nil,
            "An application is removed through Uninstall Apps, never swept."
        )
        try expect(
            refusal(URL(fileURLWithPath: "/Library/Preferences/something")) != nil,
            "The system's own folders are never swept."
        )
        try expect(
            refusal(home.appendingPathComponent("Library/Caches/com.example.app")) == nil,
            "A cache is exactly what a sweep is for."
        )
        try expect(
            refusal(home.appendingPathComponent("Library/Application Support/Caches/com.example.app")) == nil,
            "The Caches folder inside Application Support is a cache in all but name."
        )
        try expect(
            refusal(URL(fileURLWithPath: "/private/tmp")) != nil,
            "The /private/tmp root itself is never swept."
        )
        try expect(
            refusal(URL(fileURLWithPath: "/private/var/folders/7z/test/X/com.google.Chrome.code_sign_clone")) != nil,
            "APFS clone bucket X/ under /private/var/folders is never swept."
        )
        try expect(
            refusal(URL(fileURLWithPath: "/private/var/folders/7z/test/T")) != nil,
            "The per-user temp root T/ itself is never swept."
        )
        try expect(
            refusal(URL(fileURLWithPath: "/private/tmp/stale-build-dir")) == nil,
            "An individual stale item inside /private/tmp is eligible for sweep."
        )
        try expect(
            refusal(URL(fileURLWithPath: "/private/var/folders/7z/test/C/clang")) == nil,
            "A rebuildable compiler cache inside per-user C/ is eligible for sweep."
        )

        // Stale user-owned temp leftovers scanner: catches old items, skips active ones,
        // skips system UI caches in C/, and never touches X/ APFS clones.
        let fakeTmp = testRoot.appendingPathComponent("fake-tmp", isDirectory: true)
        let fakeDarwinRoot = testRoot.appendingPathComponent("fake-darwin", isDirectory: true)
        let fakeT = fakeDarwinRoot.appendingPathComponent("T", isDirectory: true)
        let fakeC = fakeDarwinRoot.appendingPathComponent("C", isDirectory: true)
        let fakeX = fakeDarwinRoot.appendingPathComponent("X", isDirectory: true)
        for dir in [fakeTmp, fakeT, fakeC, fakeX] {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let oldDate = Date().addingTimeInterval(-12 * 60 * 60)
        let staleTmpDir = fakeTmp.appendingPathComponent("stale-agent-build", isDirectory: true)
        let freshTmpDir = fakeTmp.appendingPathComponent("active-agent-build", isDirectory: true)
        let clangCacheDir = fakeC.appendingPathComponent("clang", isDirectory: true)
        let dockCacheDir = fakeC.appendingPathComponent("com.apple.dock.iconcache", isDirectory: true)
        let chromeCloneDir = fakeX.appendingPathComponent("com.google.Chrome.code_sign_clone", isDirectory: true)
        for dir in [staleTmpDir, freshTmpDir, clangCacheDir, dockCacheDir, chromeCloneDir] {
            try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let twoMB = Data(repeating: 0x41, count: 2 * 1024 * 1024)
        let elevenMB = Data(repeating: 0x42, count: 11 * 1024 * 1024)
        try twoMB.write(to: staleTmpDir.appendingPathComponent("artifact.bin"))
        try twoMB.write(to: freshTmpDir.appendingPathComponent("artifact.bin"))
        try elevenMB.write(to: clangCacheDir.appendingPathComponent("module.pcm"))
        try elevenMB.write(to: dockCacheDir.appendingPathComponent("icons.bin"))
        try elevenMB.write(to: chromeCloneDir.appendingPathComponent("clone.bin"))
        for dir in [staleTmpDir, clangCacheDir, dockCacheDir, chromeCloneDir] {
            try fileManager.setAttributes([.modificationDate: oldDate], ofItemAtPath: dir.path)
        }
        let tempScanner = CleanerScanner(
            home: home,
            tempRoot: fakeTmp,
            userTempRoot: fakeT,
            minTempAge: 6 * 60 * 60
        )
        let tempFound = Set(tempScanner.userTempLeftovers().map(\.name))
        try expect(tempFound.contains("stale-agent-build"), "Stale user-owned /private/tmp folder >= 1 MB must be caught.")
        try expect(!tempFound.contains("active-agent-build"), "Active /private/tmp folder newer than grace window must be skipped.")
        try expect(tempFound.contains("clang"), "Stale per-user C/clang cache >= 10 MB must be caught.")
        try expect(!tempFound.contains("com.apple.dock.iconcache"), "System UI icon cache in C/ must be skipped.")
        try expect(!tempFound.contains("com.google.Chrome.code_sign_clone"), "APFS clone bucket X/ must never be scanned.")

        // A folder of recordings outside a cache is not junk, whatever it is called.
        let recordings = home.appendingPathComponent("Downloads/recordings", isDirectory: true)
        try fileManager.createDirectory(at: recordings, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 1024).write(to: recordings.appendingPathComponent("memo.m4a"))
        try expect(refusal(recordings) != nil, "A folder holding recordings is refused even outside a protected location.")
        try expect(
            refusal(home.appendingPathComponent("Library/Application Support/Caches/com.example.app/downloads")) == nil,
            "The same extension inside a cache location is still a cache."
        )

        // And the engine is the last word: a caller written tomorrow cannot move
        // a container on a sweep, whatever shelf offers it.
        let sweepRefusal = try await cleanerEngine.quarantineRepairs(
            paths: [groupContainers.path],
            category: "Clean Up",
            reason: "Policy test",
            intent: .sweep
        )
        try expect(sweepRefusal.movedPaths.isEmpty, "A sweep may not move an app group container even when asked directly.")
        try expect(
            fileManager.fileExists(atPath: groupContainers.path),
            "A refused sweep must leave the container exactly where it was."
        )

        let explicit = try await cleanerEngine.quarantineRepairs(
            paths: [groupContainers.path],
            category: "Uninstall Apps",
            reason: "Policy test",
            intent: .explicitRemoval
        )
        try expect(
            explicit.movedPaths == [groupContainers.path],
            "Naming an application for uninstall is the one path where its container may move."
        )

        // The Trash is the only irreversible action, so it is built so it can
        // only ever reach `home/.Trash`. A fixture home proves both halves: it
        // reads what is there, and emptying it removes the contents rather than
        // the folder itself.
        let trashHome = testRoot.appendingPathComponent("TrashHome", isDirectory: true)
        let trashDir = trashHome.appendingPathComponent(".Trash", isDirectory: true)
        try fileManager.createDirectory(at: trashDir, withIntermediateDirectories: true)
        try writeFile("discard me", at: ".Trash/old.txt", in: trashHome, modified: Date(), fileManager: fileManager)
        let trashService = TrashService(home: trashHome)
        let trashSummary = trashService.read()
        try expect(
            trashSummary.count == 1 && trashSummary.size > 0,
            "The Trash reading must see the fixture's one item and its size."
        )
        let late = trashDir.appendingPathComponent("late")
        try Data("added after review".utf8).write(to: late)
        let stale = trashService.empty(reviewed: trashSummary)
        try expect(stale.removedCount == 0 && !stale.failures.isEmpty && trashService.read().count == 2,
                   "A changed Trash must retain both reviewed and newly arrived items pending fresh consent.")
        try fileManager.removeItem(at: late)
        let original = trashDir.appendingPathComponent("old.txt")
        let archived = trashHome.appendingPathComponent("saved-original")
        try fileManager.moveItem(at: original, to: archived)
        try Data("discard me".utf8).write(to: original)
        let replaced = trashService.empty(reviewed: trashSummary)
        try expect(replaced.removedCount == 0 && !replaced.failures.isEmpty && fileManager.fileExists(atPath: original.path),
                   "A same-name, same-size replacement must not inherit consent.")
        let nested = trashDir.appendingPathComponent("folder")
        try fileManager.createDirectory(at: nested, withIntermediateDirectories: false)
        let reviewedFolder = trashService.read()
        let newChild = nested.appendingPathComponent("arrival")
        try Data("keep".utf8).write(to: newChild)
        let changedFolder = trashService.empty(reviewed: reviewedFolder)
        try expect(changedFolder.removedCount == 0 && !changedFolder.failures.isEmpty && fileManager.fileExists(atPath: newChild.path),
                   "A nested addition invalidates the displayed confirmation.")
        let beforeProgress = trashService.read()
        let another = nested.appendingPathComponent("arrival-during-removal")
        let during = trashService.empty(reviewed: beforeProgress) { completed, _ in
            if completed == 0 { try? Data("keep also".utf8).write(to: another) }
        }
        try expect(!during.failures.isEmpty && fileManager.fileExists(atPath: another.path),
                   "Never recursively erase an unreviewed item that arrives during emptying.")
        try fileManager.createSymbolicLink(at: nested.appendingPathComponent("link"), withDestinationURL: archived)
        let emptied = trashService.empty(reviewed: trashService.read())
        try expect(emptied.removedCount == 2 && emptied.failures.isEmpty && fileManager.fileExists(atPath: archived.path),
                   "A fresh confirmation removes reviewed directories and links, never link targets.")
        try expect(
            fileManager.fileExists(atPath: trashDir.path),
            "Emptying the Trash empties it — the folder itself stays, as it does in Finder."
        )

        try fileManager.linkItem(at: archived, to: trashDir.appendingPathComponent("hard-A"))
        try fileManager.linkItem(at: archived, to: trashDir.appendingPathComponent("hard-B"))
        let hardResult = trashService.empty(reviewed: trashService.read())
        try expect(hardResult.removedCount == 2 && hardResult.failures.isEmpty && fileManager.fileExists(atPath: archived.path),
                   "Two reviewed hard links can both be removed without touching the outside name.")
        let denied = trashDir.appendingPathComponent("denied")
        try fileManager.createDirectory(at: denied, withIntermediateDirectories: false)
        try fileManager.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        let deniedReview = trashService.read()
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: denied.path)
        if getuid() != 0 {
            try expect(deniedReview.unreadable && deniedReview.review == nil, "An unreadable nested directory invalidates the entire review.")
        }
        try fileManager.removeItem(at: denied)
        let linkHome = testRoot.appendingPathComponent("LinkTrashHome")
        try fileManager.createDirectory(at: linkHome, withIntermediateDirectories: false)
        try fileManager.createSymbolicLink(at: linkHome.appendingPathComponent(".Trash"), withDestinationURL: trashDir)
        let linkService = TrashService(home: linkHome)
        try expect(linkService.read().unreadable && !linkService.empty(reviewed: trashService.read()).failures.isEmpty,
                   "A symbolic home Trash must not be used by a preview or confirmation.")
        let emptyAgain = trashService.empty(reviewed: trashService.read())
        try expect(emptyAgain.removedCount == 0 && emptyAgain.failures.isEmpty,
                   "An accessible but empty Trash must be distinct from a failed read.")
        let absentTrash = TrashService(home: testRoot.appendingPathComponent("NoTrashHome"))
        try expect(absentTrash.read().unreadable, "A missing Trash must be reported as unreadable.")
        let absentResult = absentTrash.empty(reviewed: absentTrash.read())
        try expect(absentResult.removedCount == 0 && !absentResult.failures.isEmpty,
                   "A failed Trash read must never be reported as successful emptying.")
        let plainHome = testRoot.appendingPathComponent("PlainTrashHome")
        try fileManager.createDirectory(at: plainHome, withIntermediateDirectories: true)
        let plainFile = plainHome.appendingPathComponent(".Trash")
        try Data("keep".utf8).write(to: plainFile)
        let plain = TrashService(home: plainHome)
        let plainResult = plain.empty(reviewed: plain.read())
        try expect(!plainResult.failures.isEmpty && fileManager.fileExists(atPath: plainFile.path),
                   "A non-directory Trash is refused without changes.")

        // A missing app is not a successful uninstall. In particular, do not
        // move any related data after a failed or stale main target.
        let missingApp = trashHome.appendingPathComponent("Missing.app").path
        let fakeProtection = ProtectionList(homeDirectory: trashHome)
        var offered: [String] = []
        let directMissing = CleanerModel.movePathsDirectlyToTrash(paths: [missingApp, archived.path], intent: .explicitRemoval,
            protection: fakeProtection, trashOne: { offered.append($0.path) }, onProgress: { _ in })
        try expect(directMissing.moved.isEmpty && directMissing.failed.count == 2 && offered.isEmpty,
                   "Missing direct-uninstall targets must not count as moved or permit moving related files.")
        let directRefusal = CleanerModel.movePathsDirectlyToTrash(paths: [archived.path, missingApp], intent: .explicitRemoval,
            protection: fakeProtection, trashOne: { offered.append($0.path); throw CocoaError(.fileWriteNoPermission) }, onProgress: { _ in })
        try expect(directRefusal.moved.isEmpty && directRefusal.failed.count == 2 && offered == [archived.path],
                   "A refused direct app move leaves all dependent paths untouched.")
        let unavailable = PurgeableSpaceSummary(purgeableBytes: 100_000_000)
        var requests: [Int64] = []
        let noReading = PurgeableSpaceService.reclaim(targetBytes: 200_000_000, measure: { unavailable }, thin: {
            requests.append($0)
            return true
        })
        try expect(requests.isEmpty && noReading.note.contains("Nothing was changed"),
                   "An unverified snapshot reading must not issue a command.")
        var apfsOnly = unavailable
        apfsOnly.snapshotReadingAvailable = true
        apfsOnly.localSnapshots = ["com.apple.apfs.test"]
        _ = PurgeableSpaceService.reclaim(targetBytes: 200_000_000, measure: { apfsOnly }, thin: {
            requests.append($0)
            return true
        })
        try expect(requests.isEmpty, "APFS snapshots alone must not trigger Time Machine thinning.")
        var before = apfsOnly
        before.totalCapacity = 200_000_000
        before.strictAvailable = 20_000_000
        before.localSnapshots.append("com.apple.TimeMachine.test")
        var after = before
        after.localSnapshots = apfsOnly.localSnapshots
        after.purgeableBytes = 1
        var readings = [before, after]
        let thinned = PurgeableSpaceService.reclaim(targetBytes: 200_000_000, measure: { readings.removeFirst() }, thin: {
            requests.append($0)
            return true
        })
        try expect(requests == [100_000_000], "Thinning must be attempted once and capped at the fresh reading.")
        try expect(thinned.reclaimedBytes == 0 && thinned.note.contains("No increase in free space"),
                   "A lower purgeable estimate alone does not constitute free disk space.")
        let rejected = PurgeableSpaceService.reclaim(targetBytes: 1, measure: { before }, thin: { _ in false })
        try expect(rejected.note.contains("did not confirm"), "A failed command must be visible in the outcome.")

        try expect(HousekeeperModel.savedChoice(nil) == .none && HousekeeperModel.savedChoice("obsolete") == .none, "Fresh and unknown preferences must leave chat off.")
        try expect(HousekeeperModel.none.download == nil && HousekeeperModel.apple.download == nil, "Off and Apple Intelligence must never map to an app model download.")
        try expect(HousekeeperModel.gemma1b.download!.bytes < 1_000_000_000 && HousekeeperModel.qwen15b.download!.bytes < 1_000_000_000, "The chooser must offer sub-gigabyte Gemma and Qwen options.")
        try expect(HousekeeperModel.gemma2b.download!.title.contains("2B"), "The chooser must include an actual 2B option.")
        let downloads = HousekeeperModel.allCases.compactMap(\.download)
        try expect(Set(downloads.map(\.fileName)).count == downloads.count, "Each choice must use its own model and resumable-download filenames.")
        try expect(downloads.allSatisfy { $0.sha256.count == 64 && $0.sha256.allSatisfy { $0.isHexDigit } && $0.source.scheme == "https" }, "Every model must pin an HTTPS source, exact size and full SHA-256 checksum.")
        try await MainActor.run {
            let suite = "HousekeepingModelTests-" + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let directory = testRoot.appendingPathComponent("ManagedModels")
            let weights = HousekeeperWeights(directory: directory, defaults: defaults)
            try expect(weights.selection == .none && !weights.state.isReady, "Existing files must not opt the user into chat.")
            weights.download()
            try expect(!fileManager.fileExists(atPath: directory.path), "Download while Off must not create a directory or transfer.")
            weights.select(.qwen15b)
            try expect(weights.selection == .qwen15b && !weights.state.isReady && !fileManager.fileExists(atPath: directory.path), "Selecting a downloadable model must not download or create files.")
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let qwenPart = directory.appendingPathComponent(HousekeeperModel.qwen15b.download!.fileName + ".partial")
            try Data("partial".utf8).write(to: qwenPart)
            weights.refresh()
            try expect(weights.partialBytes == 7, "The selected model must report its own resumable partial.")
            weights.select(.gemma2b)
            try expect(weights.partialBytes == 0 && fileManager.fileExists(atPath: qwenPart.path), "Switching models must preserve other downloads without reusing their bytes.")
            let outside = testRoot.appendingPathComponent("personal-document.txt")
            try Data("keep".utf8).write(to: outside)
            do { try weights.removeDownloads([outside]); throw TestFailure.assertion("Managed-model removal must reject a personal file.") }
            catch is TestFailure { throw TestFailure.assertion("Managed-model removal accepted a personal file.") }
            catch { }
            try expect(fileManager.fileExists(atPath: outside.path), "Removing model downloads must not remove personal files.")
            try weights.removeDownloads([qwenPart])
            try expect(!fileManager.fileExists(atPath: qwenPart.path), "Explicit model-download removal must remove only its managed target.")
            weights.select(.apple)
            weights.download()
            try expect(!weights.state.isLoading && weights.storedBytes == 0, "Apple's option must not start a GGUF transfer or occupy managed-model storage.")
        }

        let evidenceHome = testRoot.appendingPathComponent("EvidenceHome")
        let uvCache = evidenceHome.appendingPathComponent(".cache/uv")
        let uvData = evidenceHome.appendingPathComponent(".local/share/uv")
        try fileManager.createDirectory(at: uvCache.appendingPathComponent("wheels-v7"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: uvData.appendingPathComponent("python"), withIntermediateDirectories: true)
        try Data("SECRET_FILE_CONTENT_NEVER_READ".utf8).write(to: uvCache.appendingPathComponent("fixture.txt"))
        let knownFolders: [HousekeeperFolderEvidence.Location] = [
            .init(path: uvCache.path, purpose: "Shared Python package cache", owner: "uv", bytes: 123_000, measuredAt: Date(timeIntervalSince1970: 100), isPartial: false),
            .init(path: uvData.path, purpose: "Persistent Python installations and tool environments", owner: "uv")
        ]
        let request = HousekeeperFolderEvidence.Request(focusedPath: uvCache.path, locations: knownFolders, home: evidenceHome.path)
        let explained = HousekeeperFolderEvidence.inspect(question: "What does this folder do?", request: request)!
        try expect(explained.focusedPath == uvCache.path && explained.context.contains("Astral's Python") && explained.context.contains("wheels-v7"), "Folder questions must retrieve exact path, purpose and immediate observed children.")
        try expect(!explained.context.contains("SECRET_FILE_CONTENT_NEVER_READ"), "Folder explanations must not read file contents.")
        try expect(explained.context.contains("partial: false") && explained.context.contains("not a fresh size"), "Evidence must preserve the per-folder partial flag and dated measurement provenance.")
        let byName = HousekeeperFolderEvidence.inspect(question: "What is the uv folder?", request: request)!
        try expect(byName.focusedPath == uvCache.path, "A name matching the selected folder must resolve without requiring its path again.")
        let dataReport = HousekeeperFolderEvidence.inspect(question: "What is \(uvData.path)?", request: request)!
        try expect(dataReport.context.contains("distinct from its cache") && dataReport.focusedPath == uvData.path, "uv persistent data must never be labelled as disposable cache.")
        let privateUV = evidenceHome.appendingPathComponent("Documents/uv")
        try fileManager.createDirectory(at: privateUV, withIntermediateDirectories: true)
        let unknown = HousekeeperFolderEvidence.inspect(question: "What is \(privateUV.path)?", request: request)!
        try expect(unknown.context.contains("Purpose is not established") && !unknown.context.contains("PURPOSE: uv"), "An arbitrary personal folder named uv must not inherit cache identity.")
        let missing = HousekeeperFolderEvidence.inspect(question: "What is /definitely-missing-housekeeping-uv-fixture?", request: request)!
        try expect(missing.context.contains("could not be inspected") && missing.focusedPath == nil, "A nonexistent path must remain missing, without an invented purpose.")
        let duplicate = HousekeeperFolderEvidence.inspect(question: "What is the uv folder?", request: .init(focusedPath: nil, locations: knownFolders, home: evidenceHome.path))!
        try expect(duplicate.focusedPath == nil && duplicate.context.contains(uvCache.path) && duplicate.context.contains(uvData.path), "Ambiguous folder names must expose alternatives rather than silently pick one.")
        try expect(HousekeeperFolderEvidence.explicitPaths(in: "Explain `~/My Folder/uv`", home: evidenceHome.path) == [evidenceHome.appendingPathComponent("My Folder/uv").path], "Quoted paths with spaces must resolve correctly.")
        try expect(HousekeeperFolderEvidence.explicitPaths(in: "Read https://example.com/uv", home: evidenceHome.path).isEmpty, "A web URL must not become a local filesystem path.")
        try expect(HousekeeperFolderEvidence.inspect(question: "hi", request: request) == nil, "Greetings must not trigger filesystem inspection or folder reports.")
        let many = (0..<20).map { HousekeeperFolderEvidence.Location(path: evidenceHome.appendingPathComponent("irrelevant\($0)").path) } + knownFolders
        let notInSample = HousekeeperFolderEvidence.inspect(question: "What is the uv folder?", request: .init(focusedPath: nil, locations: many, home: evidenceHome.path))!
        try expect(notInSample.context.contains(uvCache.path), "Named-folder lookup must search beyond the six visible sample rows.")
        try expect(duplicate.clarification?.contains(uvCache.path) == true && duplicate.clarification?.contains(uvData.path) == true, "Ambiguity must show both known purposes in a concrete clarification rather than let the model guess.")
        let hyphenated = uvCache.appendingPathComponent("wheels-v7")
        let hyphenReport = HousekeeperFolderEvidence.inspect(question: "What is wheels-v7?", request: .init(focusedPath: nil, locations: knownFolders + [.init(path: hyphenated.path)], home: evidenceHome.path))!
        try expect(hyphenReport.focusedPath == hyphenated.path && hyphenReport.context.contains("pure Python"), "Punctuated folder names and wheel explanations must resolve correctly.")
        let shortPath = HousekeeperFolderEvidence.inspect(question: "What is /uv?", request: request)!
        try expect(shortPath.focusedPath == uvCache.path && shortPath.context.contains("literal short path /uv could not be found"), "A short root-style label must explain the matched selected folder while keeping the literal-path mismatch explicit.")
        let evidenceLink = evidenceHome.appendingPathComponent("uv-link")
        try fileManager.createSymbolicLink(at: evidenceLink, withDestinationURL: uvCache)
        let linkReport = HousekeeperFolderEvidence.inspect(question: "What is \(evidenceLink.path)?", request: request)!
        try expect(linkReport.context.contains("Symbolic link") && !linkReport.context.contains("Observed immediate child"), "Evidence inspection must not silently follow a directory symlink.")
        let other = evidenceHome.appendingPathComponent("KnownModels")
        try fileManager.createDirectory(at: other, withIntermediateDirectories: true)
        let otherReport = HousekeeperFolderEvidence.inspect(question: "What is \(other.path)?", request: .init(focusedPath: nil, locations: [.init(path: other.path, purpose: "Downloaded speech-recognition weights", owner: "ExampleSpeech")], home: evidenceHome.path))!
        try expect(otherReport.context.contains("Downloaded speech-recognition weights"), "Known-path description retrieval must work for tools other than uv.")
        try expect(HousekeeperConversation.wantsBackgroundReview("What apps are unnecessary on my Mac?"), "A whole-Mac necessity question requests measured background evidence.")
        try expect(HousekeeperConversation.wantsBackgroundReview("What can I do without?"), "The built-in review question works without a model.")
        try expect(HousekeeperConversation.wantsBackgroundReview("Review background activity"), "Background review is routed to the actual scanner.")
        try expect(!HousekeeperConversation.wantsBackgroundReview("Remove unnecessary words from this paragraph"), "Editing advice must not trigger a Mac scan.")
        try expect(!HousekeeperConversation.wantsBackgroundReview("How do I change the background color in CSS?"), "Unrelated background vocabulary stays ordinary conversation.")
        try expect(HousekeeperConversation.reference(for: "Review unused widgets")?.contains("Recommendations") == true, "Verified help names the actual recommendations and actions.")
        try expect(!HousekeeperConversation.wantsBackgroundReview("What are background tasks?"), "A conceptual question does not trigger a Mac scan.")
        try expect(!HousekeeperConversation.wantsBackgroundReview("Check apps for updates"), "App update requests must not be redirected to background review.")
        try expect(!HousekeeperConversation.wantsBackgroundReview("What can I do without eggs for dinner?"), "An unrelated use of do without remains ordinary conversation.")
        let narrow = HousekeeperConversation.messages(context: explained.context + String(repeating: "status", count: 2000), history: [], question: "What does this folder do?", contextBudget: 2_000)
        try expect(narrow[0]["content"]?.contains("Astral's Python") == true, "The selected folder's identity must survive a narrow provider's context budget.")

        let messages = HousekeeperConversation.messages(context: "SCAN_STATUS: idle", history: [], question: "hi")
        try expect(messages.count == 2, "App context must not masquerade as an extra user message.")
        try expect(messages.first?["role"] == "system" && messages.first?["content"]?.contains("SCAN_STATUS: idle") == true, "App context must be carried as labeled evidence.")
        try expect(messages.last == ["role": "user", "content": "hi"], "The latest user message must be the final message, unmodified.")
        let exchange = [["role": "user", "content": "Earlier question"], ["role": "assistant", "content": "Earlier answer"]]
        let continued = HousekeeperConversation.messages(context: "SCAN_STATUS: complete", history: exchange, question: "What next?")
        try expect(continued[1] == exchange[0] && continued[2] == exchange[1], "Conversation must retain the roles of earlier turns.")
        try expect(continued[0]["content"]?.contains("SCAN_STATUS: complete") == true && continued[0]["content"]?.contains("SCAN_STATUS: idle") == false, "Fresh status must replace the older status.")
        let huge = String(repeating: "x", count: 20_000)
        let gemma = HousekeeperConversation.transportMessages(continued, for: .gemma2b)
        try expect(gemma.first?["role"] == "user" && !gemma.contains { $0["role"] == "system" }, "Gemma's transport must use its documented user/model role format.")
        try expect(gemma.first?["content"]?.contains("SCAN_STATUS: complete") == true && gemma.last?["content"] == "What next?", "Gemma must retain current context, complete history and the latest exact request.")
        try expect(HousekeeperConversation.transportMessages(continued, for: .qwen15b) == continued, "Qwen's system-role conversation must remain unchanged by the Gemma adapter.")
        let bounded = HousekeeperConversation.messages(context: huge, history: [["role": "user", "content": huge], ["role": "assistant", "content": huge]] + exchange, question: "Current question")
        try expect(bounded.count == 4 && bounded[1]["role"] == "user", "History trimming must retain only whole exchanges that fit the budget.")
        try expect((bounded[0]["content"]?.count ?? 0) < 12_000, "Oversized context must be bounded before reaching the model.")
        let repeated = "Housekeeping is currently scanning known application folders and has not moved or selected any files on this Mac."
        try expect(HousekeeperConversation.repeats(repeated, history: [["role": "assistant", "content": repeated]]), "Long repeated replies must be detected instead of being displayed again.")
        try expect(!HousekeeperConversation.repeats(repeated, history: [["role": "assistant", "content": repeated]], question: "Please repeat that"), "An explicit request to repeat the answer must be respected.")
        let recorded = HousekeeperConversation.assessmentReply(question: "Can I remove this leftover?", name: "ExampleEditor", verdict: "Leave alone", reason: "App is still installed.", risk: "May contain documents.")
        try expect(recorded?.contains("Leave alone") == true && recorded?.contains("May contain documents.") == true, "Selected-file removal advice must preserve the app's recorded verdict and risk without model inference.")
        try expect(HousekeeperConversation.assessmentReply(question: "What is a cache?", name: "ExampleEditor", verdict: "Leave alone", reason: "Installed", risk: "Documents") == nil, "General conversation must still reach the model.")
        try expect(HousekeeperConversation.assessmentReply(question: "Can I delete report.txt?", name: "ExampleEditor", verdict: "Leave alone", reason: "Installed", risk: "Documents") == nil, "A differently named file must not inherit the selected file's assessment.")
        try expect(HousekeeperConversation.assessmentReply(question: "Is this report.txt safe to delete?", name: "ExampleEditor", verdict: "Leave alone", reason: "Installed", risk: "Documents") == nil, "An explicit other filename must take precedence over the word this.")
        try expect(HousekeeperConversation.assessmentReply(question: "Does Quarantine copy it?", name: "ExampleEditor", verdict: "Leave alone", reason: "Installed", risk: "Documents") == nil, "Questions about tool behavior must still reach the model with verified tool help.")
        let diskQuestion = HousekeeperConversation.messages(context: nil, history: exchange, question: "What is the biggest file?")
        try expect(diskQuestion[0]["content"]?.contains("FOLDERS ONLY") == true, "Current file-size questions must retrieve the verified folder-only browser limitation.")
        try expect(HousekeeperConversation.reference(for: "Is this safe to delete?")?.contains("full path") == true, "File safety questions must retrieve the evidence requirement.")
        try expect(HousekeeperConversation.reference(for: "restore from Quarantine")?.contains("Put It Back") == true, "Restore questions must retrieve the actual control.")
        try expect(!HousekeeperConversation.repeats("Hi!", history: [["role": "assistant", "content": "Hi!"]]), "A short greeting must not trigger long-answer repetition rejection.")
        try expect(!HousekeeperConversation.repeats("Caches hold reusable data so applications can avoid downloading the same resources on each launch.", history: exchange), "A substantive new answer must pass the repetition check.")

        try cleanerInteractionTests(home: home)
        try await uninstallAndBulkQuarantineTests(home: home.resolvingSymlinksInPath())
        try spaceAnalyzerTests(testRoot: testRoot)

        // Regression guard: TunnelState.parse("Disconnecting") must never collide with "connecting" substring.
        try expect(TunnelState.parse("Disconnecting") == .disconnecting, "TunnelState.parse must return .disconnecting for Disconnecting.")
        try expect(TunnelState.parse("Disconnected") == .disconnected, "TunnelState.parse must return .disconnected for Disconnected.")
        try expect(TunnelState.parse("Connecting...") == .connecting, "TunnelState.parse must return .connecting for Connecting.")
        try expect(TunnelState.parse("Connected to germany-frankfurt-1") == .connected, "TunnelState.parse must return .connected for ExpressVPN 14.3.1+ status.")

        // Regression guard: entering Advanced mode must show individual
        // datacenters and keep exactly one representative per picked city.
        // City→datacenter used to be the only option, or selection was lost.
        let routeLocations = [
            VPNLocation(id: "us-nyc1", city: "New York", node: "a.example", country: "United States", countryCode: "US", continent: "Americas", isPremium: false),
            VPNLocation(id: "us-nyc2", city: "New York", node: "b.example", country: "United States", countryCode: "US", continent: "Americas", isPremium: false),
            VPNLocation(id: "tr-ist", city: "Istanbul", node: "", country: "Turkey", countryCode: "TR", continent: "Europe", isPremium: false),
        ]
        try expect(RouteSelectionPolicy.cityKey(routeLocations[0]) == "US|New York",
                   "City rows key on countryCode|city")
        let representatives = RouteSelectionPolicy.representativeDatacenterIDs(
            forCityKeys: ["US|New York", "TR|Istanbul"], locations: routeLocations)
        try expect(representatives == ["us-nyc1", "tr-ist"],
                   "Switching to Advanced must keep one representative datacenter per picked city")
        let allDatacenters = RouteSelectionPolicy.allDatacenterIDs(
            forCityKeys: ["US|New York"], locations: routeLocations)
        try expect(allDatacenters == ["us-nyc1", "us-nyc2"],
                   "Manual city→datacenter toggle expands to every datacenter in the city")
        try expect(RouteSelectionPolicy.cityKeys(forDatacenterIDs: allDatacenters, locations: routeLocations) == ["US|New York"],
                   "Datacenter→city toggle maps back to the containing city")

        // 10-Minute Lazy Mode must stay within 600s and strictly exclude Israel (IL).
        let lazySample: [VPNLocation] = [
            VPNLocation(id: "il-tlv", city: "Tel Aviv", node: "il-tlv.prod.surfshark.com", country: "Israel", countryCode: "IL", continent: "Middle East", isPremium: false),
            VPNLocation(id: "tr-ist", city: "Istanbul", node: "tr-ist.prod.surfshark.com", country: "Turkey", countryCode: "TR", continent: "Europe", isPremium: false),
            VPNLocation(id: "de-fra", city: "Frankfurt", node: "de-fra.prod.surfshark.com", country: "Germany", countryCode: "DE", continent: "Europe", isPremium: false),
            VPNLocation(id: "nl-ams", city: "Amsterdam", node: "nl-ams.prod.surfshark.com", country: "Netherlands", countryCode: "NL", continent: "Europe", isPremium: false)
        ]
        let lazyProtos = [
            ProtocolOption(id: "dausos", title: "Dausos", note: "", ports: []),
            ProtocolOption(id: "wireguard", title: "WireGuard", note: "", ports: []),
            ProtocolOption(id: "openvpntcp", title: "OpenVPN TCP", note: "", ports: [])
        ]
        let lazyPlan = LazySweepPlanner.plan(locations: lazySample, protocols: lazyProtos, managesSystemTunnel: false)
        try expect(LazySweepPlanner.isExcluded(lazySample[0]), "LazySweepPlanner must strictly exclude Israel (IL).")
        try expect(!lazyPlan.countryNames.contains("Israel") && !lazyPlan.datacenterIDs.contains("il-tlv"),
                   "Lazy Mode plan must never include Israel or Tel Aviv.")
        try expect(lazyPlan.countryNames == ["Turkey", "Germany", "Netherlands"] && lazyPlan.estimatedSeconds <= 600,
                   "Lazy Mode plan must pick non-Israel hubs within the 10-minute budget.")

        // Regression guard: a menu-bar-only Housekeeper must disappear from
        // the Dock's Recent Applications list, matched by bundle id or path.
        let recentTiles: [[String: Any]] = [
            ["tile-data": ["bundle-identifier": "com.housekeeping.app"]],
            ["tile-data": ["bundle-identifier": "com.other.app",
                           "file-data": ["_CFURLString": "file:///Applications/Other.app/"]]],
            ["tile-data": ["file-data": ["_CFURLString": "file:///Applications/Housekeeper.app/"]]],
        ]
        let keptTiles = DockRecentsPolicy.filteredRecentApps(
            recentTiles, bundleIdentifier: "com.housekeeping.app",
            appPath: "/Applications/Housekeeper.app")
        try expect(keptTiles.count == 1,
                   "Dock Recents cleanup must remove the app's tile by bundle id and by path")
        let keptID = (keptTiles.first?["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
        try expect(keptID == "com.other.app",
                   "Dock Recents cleanup must keep every other app's tile")

        // Regression guard: ⌘+ / ⌘- used to change a value that no font read.
        // The zoom steps now have a real scale, clamped at both ends.
        try expect(TextZoom.scale(for: 0) == 1, "Text zoom at step 0 must be 1.0")
        try expect(TextZoom.scale(for: 4) > TextZoom.scale(for: 0),
                   "Bigger text step must produce a larger scale")
        try expect(TextZoom.scale(for: -2) < TextZoom.scale(for: 0),
                   "Smaller text step must produce a smaller scale")
        let zoomSuite = "com.housekeeping.tests.zoom.\(UUID().uuidString)"
        let zoomDefaults = UserDefaults(suiteName: zoomSuite)!
        defer { zoomDefaults.removePersistentDomain(forName: zoomSuite) }
        try expect(TextZoom.step(by: 9, defaults: zoomDefaults) == TextZoom.maximumStep,
                   "Text zoom must clamp at its maximum step")
        try expect(TextZoom.step(by: -99, defaults: zoomDefaults) == TextZoom.minimumStep,
                   "Text zoom must clamp at its minimum step")
        TextZoom.reset(defaults: zoomDefaults)
        try expect(zoomDefaults.integer(forKey: TextZoom.defaultsKey) == 0,
                   "Text zoom reset must return to step 0")

        // Regression guards: login/background startup detection & non-trapping SelfUpdate release fallback (failure 006).
        try expect(
            LaunchBehaviorPolicy.parseParentASN(fromLsappinfoOutput: "    parentASN=\"loginwindow\" ASN:0x0-0x2002: ") == "loginwindow",
            "lsappinfo ParentASN parser must extract loginwindow."
        )
        try expect(
            LaunchBehaviorPolicy.parseParentASN(fromLsappinfoOutput: "    parentASN=\"Dock\" ASN:0x0-0xf00f: ") == "Dock",
            "lsappinfo ParentASN parser must extract Dock."
        )
        try expect(
            LaunchBehaviorPolicy.shouldStartInMenuBarOnly(
                arguments: ["/Applications/Housekeeper.app/Contents/MacOS/Housekeeper"],
                startInMenuBarAtLogin: true,
                appleEventProp: nil,
                launchIsDefault: true,
                parentASN: "loginwindow"
            ),
            "Housekeeper launched by loginwindow at boot must start in background menu-bar-only mode even when launchIsDefault is true."
        )
        try expect(
            !LaunchBehaviorPolicy.shouldStartInMenuBarOnly(
                arguments: ["/Applications/Housekeeper.app/Contents/MacOS/Housekeeper"],
                startInMenuBarAtLogin: true,
                appleEventProp: nil,
                launchIsDefault: true,
                parentASN: "Finder"
            ),
            "Housekeeper double-clicked in Finder must open its main window normally."
        )
        try expect(
            LaunchBehaviorPolicy.shouldStartInMenuBarOnly(
                arguments: ["Housekeeper", "--background"],
                startInMenuBarAtLogin: false,
                appleEventProp: nil,
                launchIsDefault: true,
                parentASN: "Terminal"
            ),
            "Explicit --background flag must start in menu-bar-only mode regardless of preference."
        )
        try expect(
            !LaunchBehaviorPolicy.shouldStartInMenuBarOnly(
                arguments: ["Housekeeper"],
                startInMenuBarAtLogin: false,
                appleEventProp: LaunchBehaviorPolicy.loginItemEventProp,
                launchIsDefault: false,
                parentASN: "loginwindow"
            ),
            "Disabling 'Open in menu bar only at login' must allow main window at login."
        )
        let sameTagState = SelfUpdateChecker.resolveTagWithoutAssetState(
            tagVersion: "v0.38.13",
            localVersion: "0.38.13",
            commit: "f3d148f"
        )
        if case .upToDate(let report) = sameTagState {
            try expect(report.isCurrent, "A matching release tag without zip asset must resolve to upToDate rather than a dead-end commit prompt.")
        } else {
            try expect(false, "Expected .upToDate when release tag matches local version without zip asset.")
        }
        let newerTagWithoutAsset = SelfUpdateChecker.resolveTagWithoutAssetState(
            tagVersion: "v0.38.14",
            localVersion: "0.38.13",
            commit: "f3d148f"
        )
        if case .unknown(let reason, _) = newerTagWithoutAsset {
            try expect(reason.contains("0.38.14"), "A newer release tag missing its zip asset must explain plainly rather than trapping the user.")
        } else {
            try expect(false, "Expected .unknown when a newer release tag has no zip asset.")
        }
        try expect(
            SelfUpdateChecker.parseRedirectTagVersion(from: URL(string: "https://github.com/aghamorad/Housekeeper/releases/tag/v0.38.33")!) == "0.38.33",
            "Rate-limit redirect fallback must extract version from /releases/tag/vX.Y.Z."
        )
        try expect(
            SelfUpdateChecker.parseRedirectTagVersion(from: URL(string: "https://github.com/aghamorad/Housekeeper/releases")!) == nil,
            "Rate-limit redirect fallback must reject non-tag URLs."
        )

        try expect(
            !LaunchBehaviorPolicy.shouldStartInMenuBarOnly(
                arguments: ["/Applications/Housekeeper.app/Contents/MacOS/Housekeeper"],
                startInMenuBarAtLogin: true,
                appleEventProp: nil,
                launchIsDefault: true,
                parentASN: "launchd"
            ),
            "System Settings Quit & Reopen (launchd without --background) must reopen normally rather than staying hidden."
        )
        let fm = FileManager.default
        let fdaDir = testRoot.appendingPathComponent("FDAProbeFixture", isDirectory: true)
        try fm.createDirectory(at: fdaDir, withIntermediateDirectories: true)
        let readableProbe = fdaDir.appendingPathComponent("readable.db")
        try Data([1, 2, 3]).write(to: readableProbe)
        let lockedProbe = fdaDir.appendingPathComponent("locked.db")
        try Data([1, 2, 3]).write(to: lockedProbe)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: lockedProbe.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: lockedProbe.path) }
        if geteuid() != 0 {
            try expect(
                !PermissionProbe.hasFullDiskAccess(probePaths: [lockedProbe.path], trashDirectory: fdaDir),
                "PermissionProbe must report false when TCC/file probe returns EPERM/EACCES."
            )
        }
        try expect(
            PermissionProbe.hasFullDiskAccess(probePaths: [fdaDir.appendingPathComponent("missing.db").path, readableProbe.path], trashDirectory: fdaDir),
            "PermissionProbe must skip non-existent probe paths and succeed on an accessible probe."
        )
        try expect(
            !PermissionsSetupDecision.shouldShowSetup(
                hasCompletedSetup: false,
                hasChosenCleanupMode: true,
                hasFullDiskAccess: true,
                helperInstalled: true,
                loginNeedsApproval: false
            ),
            "Setup sheet must auto-skip when all permissions and cleanup mode are already configured."
        )
        try expect(
            PermissionsSetupDecision.shouldShowSetup(
                hasCompletedSetup: false,
                hasChosenCleanupMode: true,
                hasFullDiskAccess: false,
                helperInstalled: true,
                loginNeedsApproval: false
            ),
            "Setup sheet must show once at setup when Full Disk Access is missing."
        )
        try expect(
            !PermissionsSetupDecision.shouldShowSetup(
                hasCompletedSetup: true,
                hasChosenCleanupMode: true,
                hasFullDiskAccess: false,
                helperInstalled: false,
                loginNeedsApproval: true
            ),
            "Setup sheet must never repeat automatically once the user has finished or skipped setup."
        )

        try driveHealthAndBlockedAppTests()
        try mediaDockTests(testRoot: testRoot)
        try bookkeepingTests(testRoot: testRoot)
        try updateCategoryAndActionTests()

        print("Housekeeping safety, scanner, classification, explanation, last-used age, running-application, quarantine, quarantine-migration, cleanup-history, left-alone-list, working-copy-guard, path-display, office-add-in-audit, two-folder-reconcile, cleaner-scope, space-lens, trash-scope, route-tunnel-state, launch-behavior, permissions-setup, drive-health, blocked-app-watcher, mediadock, bookkeeping, update-categories, and self-update tests passed: \(assertionCount) assertions")
    }

    private static func updateCategoryAndActionTests() throws {
        try expect(
            UpdateCategory.classify(channel: .homebrewCask, provenance: .homebrewCask(token: "vlc")) == .homebrew,
            "Homebrew cask must classify under Homebrew."
        )
        try expect(
            UpdateCategory.classify(channel: .homebrewFormula, provenance: .homebrewFormula(name: "ffmpeg")) == .homebrew,
            "Homebrew formula must classify under Homebrew."
        )
        try expect(
            UpdateCategory.classify(channel: .macAppStore, provenance: .macAppStore) == .appStore,
            "Mac App Store app must classify under App Store Apps."
        )
        try expect(
            UpdateCategory.classify(channel: .githubRelease, provenance: .githubRelease(repo: "iina/iina")) == .apps,
            "GitHub release app must classify under Apps."
        )
        try expect(
            UpdateCategory.classify(channel: .sparkleFeed, provenance: .sparkleFeed(url: nil)) == .apps,
            "Sparkle feed app must classify under Apps."
        )
        try expect(
            UpdateCategory.classify(channel: .unidentified, provenance: .signedByDeveloper(team: "ABCD1234")) == .apps,
            "Developer-signed app without feed must classify under Apps, not Unknown Origins."
        )
        try expect(
            UpdateCategory.classify(channel: .unidentified, provenance: .unsignedOrSelfSigned) == .unknownOrigins,
            "Unsigned or self-signed app must classify under Unknown Origins."
        )
        try expect(
            UpdateCategory.classify(channel: .unidentified, provenance: .alteredCopy(reasons: ["TNT"])) == .likelyPirated,
            "Altered/repackaged copy must classify under Likely Pirated."
        )
        try expect(
            UpdateCategory.classify(channel: .systemSoftware, provenance: .appleSystem) == .nativeMacApps,
            "Apple system app (e.g. Activity Monitor) must classify under Native Mac Apps."
        )

        let masActionRow = UpdateRow(
            id: "com.example.store",
            name: "Store App",
            summary: nil,
            detail: "Mac App Store",
            channel: .macAppStore,
            provenance: .macAppStore,
            installedVersion: "1.0",
            check: .available(version: "2.0", download: nil),
            action: .appStoreUpgrade(adamID: "123456"),
            isExcepted: false,
            isSelected: false,
            evidence: [],
            path: "/Applications/Store App.app",
            websiteURL: nil
        )
        try expect(
            masActionRow.canSelfUpdate,
            "Mac App Store row with mas upgrade action must allow self-update."
        )

        let openPageRow = UpdateRow(
            id: "com.example.manual",
            name: "Manual App",
            summary: nil,
            detail: "GitHub release",
            channel: .githubRelease,
            provenance: .githubRelease(repo: "example/manual"),
            installedVersion: "1.0",
            check: .available(version: "2.0", download: nil),
            action: .openWebsite(url: URL(string: "https://example.com/releases")!),
            isExcepted: false,
            isSelected: false,
            evidence: [],
            path: "/Applications/Manual App.app",
            websiteURL: URL(string: "https://example.com/releases")
        )
        try expect(
            openPageRow.canUpdate && !openPageRow.canSelfUpdate,
            "Website-only fallback row must be clickable without entering batch self-update."
        )

        // Smart origin detection tests (OriginDetector)
        let ghYAML = """
        owner: vr4all-standalone
        repo: vr4all-standalone
        provider: github
        """
        try expect(
            OriginDetector.parseElectronUpdateYAML(ghYAML) == .github(repo: "vr4all-standalone/vr4all-standalone"),
            "Electron github app-update.yml must resolve to owner/repo."
        )
        let genericGH = """
        provider: generic
        url: https://github.com/debpalash/VoiceStudio/releases/latest/download
        """
        try expect(
            OriginDetector.parseElectronUpdateYAML(genericGH) == .github(repo: "debpalash/VoiceStudio"),
            "Electron generic GitHub releases URL must resolve to owner/repo."
        )
        let vendorYAML = """
        provider: generic
        url: https://gapgpt.ir/releases/app/desktop
        """
        try expect(
            OriginDetector.parseElectronUpdateYAML(vendorYAML) == .generic(url: URL(string: "https://gapgpt.ir/releases/app/desktop")!),
            "Electron generic vendor URL must preserve vendor URL."
        )
        try expect(
            OriginDetector.extractDomainFromCopyright("Copyright © 2023 hiddify.com. All rights reserved.") == URL(string: "https://hiddify.com"),
            "Copyright domain extractor must read explicit vendor domains."
        )
        try expect(
            OriginDetector.extractDomainFromCopyright("Copyright © 2026 example.com") == nil,
            "Copyright domain extractor must ignore placeholder example.com."
        )
        try expect(
            OriginDetector.extractDomainFromCopyright("© 2026 Dev <dev@proton.me>") == nil,
            "Copyright domain extractor must ignore email-only domains."
        )
        try expect(
            OriginDetector.isFirstPartyLocalBundle("com.morad.TentaPDF")
                && OriginDetector.isFirstPartyLocalBundle("ir.morad.qalam")
                && !OriginDetector.isFirstPartyLocalBundle("com.example.other"),
            "First-party local bundle detection must match Morad bundle prefixes only."
        )
        try expect(
            UpdateCategory.classify(channel: .unidentified, provenance: .vendorWebsite(url: URL(string: "https://gapgpt.ir")!, label: "gapgpt.ir")) == .apps,
            "Apps with detected vendor website must classify under Apps, not Unknown Origins."
        )
    }

    private static func bookkeepingTests(testRoot: URL) throws {
        // 1. URL normalization strips tracking params, www, trailing slash, and scheme differences
        let normA = BookkeepingEngine.normalizeURL("http://www.Example.com/path/?utm_source=x&id=42&fbclid=abc/")
        let normB = BookkeepingEngine.normalizeURL("https://example.com/path?id=42")
        try expect(normA == normB, "URL normalization should merge http/https, www, trailing slash, and tracking params while preserving id=42.")
        try expect(
            BookkeepingEngine.preferredURL(["http://example.com/a?utm_source=test", "https://example.com/a"]) == "https://example.com/a",
            "Preferred URL should choose clean HTTPS without tracking parameters."
        )
        try expect(
            BookkeepingEngine.normalizeURL("javascript:alert(1)") == "javascript:alert(1)",
            "Bookmarklets must be preserved intact."
        )

        // 2. Deduplication, emoji stripping, Persian preservation, and 1-item subfolder folding
        let rawSample: [RawBookmarkRecord] = [
            RawBookmarkRecord(sourceName: "Safari", folderPath: ["Favorites", "Favorites", "🇮🇷 Iran & Persian", "Bookstores"], title: "کتابخانه ملی ایران", url: "http://www.nlai.ir/?utm_medium=email", addDate: nil),
            RawBookmarkRecord(sourceName: "Chrome", folderPath: ["Bookmarks Bar", "🇮🇷 Iran & Persian", "Iranian Bookstores"], title: "https://nlai.ir", url: "https://nlai.ir/", addDate: nil),
            RawBookmarkRecord(sourceName: "Safari", folderPath: ["Bookmarks Bar", "Tools & Infrastructure", "Bookmarklets"], title: "Clean Page", url: "javascript:void(0)", addDate: nil),
            RawBookmarkRecord(sourceName: "Chrome", folderPath: ["Bookmarks Bar", "Finance & Work", "Career"], title: "Academic Jobs", url: "https://jobs.ac.uk", addDate: nil)
        ]
        let merged = BookkeepingEngine.mergeAndOrganize(rawSample)
        try expect(merged.items.count == 3, "Expected 3 unique bookmarks after deduplicating nlai.ir.")
        try expect(merged.stats.duplicatesRemoved == 1, "Expected 1 duplicate removed.")
        let nlai = merged.items.first(where: { $0.domain.contains("nlai.ir") })
        try expect(nlai?.title == "کتابخانه ملی ایران", "Should prefer Persian human title over raw URL.")
        try expect(nlai?.parentFolder == "Iran and Persian", "Should strip emojis and sort into Iran and Persian.")
        let jobItem = merged.items.first(where: { $0.domain.contains("jobs.ac.uk") })
        try expect(jobItem?.subFolder != "Career", "Single-item subfolder should fold into sibling.")
        try expect(merged.items.contains(where: { $0.parentFolder == "Bookmarklets" }), "Bookmarklet should land in Bookmarklets.")

        // 3. Hardening against corrupt / empty / invalid inputs
        let corruptPlistURL = testRoot.appendingPathComponent("corrupt.plist")
        try Data("not a plist".utf8).write(to: corruptPlistURL)
        var plistFailedSafely = false
        do { _ = try BookkeepingParser.parseSafariPlist(at: corruptPlistURL, sourceName: "CorruptPlist") } catch { plistFailedSafely = true }
        try expect(plistFailedSafely, "Corrupt Safari plist must fail safely with an error.")

        let corruptJSONURL = testRoot.appendingPathComponent("corrupt.json")
        try Data("{broken json".utf8).write(to: corruptJSONURL)
        var jsonFailedSafely = false
        do { _ = try BookkeepingParser.parseChromeJSON(at: corruptJSONURL, sourceName: "CorruptJSON") } catch { jsonFailedSafely = true }
        try expect(jsonFailedSafely, "Corrupt Chrome JSON must fail safely with an error.")

        var csvFailedSafely = false
        do { _ = try BookkeepingParser.parseCSVChecked("Name,Category\nFoo,Bar\n", sourceName: "BadCSV") } catch { csvFailedSafely = true }
        try expect(csvFailedSafely, "CSV without a URL column must fail safely with an error.")

        let badZipURL = testRoot.appendingPathComponent("bad.zip")
        try Data("not a zip".utf8).write(to: badZipURL)
        var zipFailedSafely = false
        do { _ = try BookkeepingParser.parseSafariZIP(at: badZipURL, sourceName: "BadZip") } catch { zipFailedSafely = true }
        try expect(zipFailedSafely, "Invalid zip must fail safely with an error.")

        let truncatedHTML = BookkeepingParser.parseNetscapeHTML("<DL><DT><H3>Open<DT><A HREF=\"https://example.com\">Example", sourceName: "Truncated")
        try expect(truncatedHTML.isEmpty || truncatedHTML.count == 1, "Truncated HTML must never crash.")

        // 4. Round-trip export -> re-parse parity (HTML + UTF-8-BOM CSV)
        let exportDir = testRoot.appendingPathComponent("bookkeeping-export")
        let exported = try BookkeepingEngine.exportAll(items: merged.items, stats: merged.stats, to: exportDir)
        let htmlText = try String(contentsOf: exported.htmlURL, encoding: .utf8)
        let reparsedHTML = BookkeepingParser.parseNetscapeHTML(htmlText, sourceName: "Reimport")
        try expect(reparsedHTML.count == merged.items.count, "HTML export round-trip count must match.")
        let csvData = try Data(contentsOf: exported.csvURL)
        try expect(csvData.starts(with: [0xEF, 0xBB, 0xBF]), "CSV export must start with UTF-8 BOM bytes for Persian support in Excel/Numbers.")
        let csvText = String(decoding: csvData, as: UTF8.self)
        let reparsedCSV = BookkeepingParser.parseCSV(csvText, sourceName: "ReimportCSV")
        try expect(reparsedCSV.count == merged.items.count, "CSV export round-trip count must match.")

        // 5. AI suggestion parser ignores emojis and rejects invalid parent folders
        let badAI = BookkeepingAIOrganizer.parseSuggestion("{\"title\":\"Test\",\"parentFolder\":\"Invented\",\"subFolder\":\"X\"}")
        try expect(badAI == nil, "AI suggestion with unknown parent folder must be rejected.")
        let goodAI = BookkeepingAIOrganizer.parseSuggestion("Here is JSON: {\"title\":\"📚 Clean Title\",\"parentFolder\":\"Reading List\",\"subFolder\":\"Essays\",\"reason\":\"Long read\"}")
        try expect(goodAI?.title == "Clean Title" && goodAI?.parentFolder == "Reading List", "AI suggestion parser should strip emojis and extract valid JSON.")

        // 6. Stress test: 5,000 bookmarks (2,500 unique x 2 copies)
        var stressRecords: [RawBookmarkRecord] = []
        stressRecords.reserveCapacity(5_000)
        for i in 0..<2_500 {
            stressRecords.append(RawBookmarkRecord(sourceName: "Safari", folderPath: ["Downloads & Media", "Mac Software"], title: "App \(i)", url: "https://example\(i).org/download?utm_source=safari", addDate: nil))
            stressRecords.append(RawBookmarkRecord(sourceName: "Chrome", folderPath: ["Downloads & Media", "Mac Software"], title: "App \(i)", url: "http://www.example\(i).org/download/", addDate: nil))
        }
        let stressResult = BookkeepingEngine.mergeAndOrganize(stressRecords)
        try expect(stressResult.items.count == 2_500, "Stress test should deduplicate 5,000 bookmarks down to 2,500 unique items.")
        try expect(stressResult.stats.duplicatesRemoved == 2_500, "Stress test should report 2,500 duplicates removed.")
    }

    private static func mediaDockTests(testRoot: URL) throws {
        // 1. pipx list --short parsing (must detect spotdl & gamdl without leading 'package ' prefix, and skip warning lines)
        let realPipxShort = """
        gamdl 5.0
           package mlx-speech has no internal pipx metadata.
        spotdl 4.6.0

        One or more packages have no internal pipx metadata.
           pipx versions before 0.15.0.0 did not record it.
           Uninstall and install these packages to fix them.
        """
        let pipxManaged = BrowserCookieProbe.parsePipxManagedPackages(realPipxShort)
        try expect(pipxManaged.contains("gamdl") && pipxManaged.contains("spotdl"), "pipx --short parser must detect gamdl and spotdl so Update All manages them.")
        try expect(!pipxManaged.contains("mlx-speech"), "pipx --short parser must ignore broken-metadata warning lines.")

        // 1b. Zero-pipx dependency model: gamdl uses Homebrew directly, spotdl uses uv or private App Venv
        try expect(DependencyID.gamdl.brewFormula == "gamdl", "Gamdl must install directly from Homebrew without requiring pipx.")
        try expect(DependencyID.spotdl.installsViaPythonEnv && DependencyID.spotdl.brewFormula == nil, "SpotDL must install via uv or private App Venv without requiring pipx.")
        try expect(!DependencyID.allCases.map(\.commandName).contains("pipx"), "pipx must not be a required dependency row in MediaDock Setup.")
        let realUVList = """
        mflux v0.24.0
        - mflux-generate
        spotdl v4.6.0
        - spotdl
        """
        let uvManaged = BrowserCookieProbe.parseUVManagedTools(realUVList)
        try expect(uvManaged == ["mflux", "spotdl"], "uv tool list parser must capture top-level tool names and skip executable sub-bullets.")

        // 2. Chromium Local State profile parsing (Default first, friendly names only, no silent profile switching)
        let localStateJSON = """
        {
          "profile": {
            "info_cache": {
              "Default": { "name": "Personal", "gaia_name": "Should Not Be Read" },
              "Profile 4": { "name": "Work" },
              "Profile 2": { "name": "" }
            }
          }
        }
        """
        let profiles = BrowserCookieProbe.parseChromiumProfiles(
            localStateData: Data(localStateJSON.utf8),
            availableCookieDirectories: ["Profile 4", "Default", "Profile 2"]
        )
        try expect(profiles.map(\.directoryName) == ["Default", "Profile 2", "Profile 4"], "Default profile must sort first, followed by remaining profiles in natural order.")
        try expect(profiles[0].pickerLabel == "Personal (Default)", "Chromium profile label must combine friendly Local State name and folder.")
        try expect(profiles[1].pickerLabel == "Profile 2", "Empty display name must fall back cleanly to directory name.")
        try expect(profiles[2].pickerLabel == "Work (Profile 4)", "Named Chrome profile must display cleanly.")

        // 3. yt-dlp cookie argument formatting
        try expect(BrowserChoice.chrome.ytDlpCookieArgument(profileDirectory: "Profile 4") == "chrome:Profile 4", "Chrome with profile must emit chrome:<profile>.")
        try expect(BrowserChoice.chrome.ytDlpCookieArgument(profileDirectory: "Default") == "chrome:Default", "Chrome Default profile must emit chrome:Default.")
        try expect(BrowserChoice.safari.ytDlpCookieArgument(profileDirectory: "Profile 4") == "safari", "Safari does not take a Chromium profile suffix.")

        // 4. Live filesystem probe on isolated temp home (ready vs notInstalled)
        let fm = FileManager.default
        let fakeHome = testRoot.appendingPathComponent("MediaDockFakeHome", isDirectory: true)
        let chromeDefault = fakeHome.appendingPathComponent("Library/Application Support/Google/Chrome/Default", isDirectory: true)
        try fm.createDirectory(at: chromeDefault, withIntermediateDirectories: true)
        try Data("placeholder".utf8).write(to: chromeDefault.appendingPathComponent("Cookies"))
        try Data(localStateJSON.utf8).write(to: fakeHome.appendingPathComponent("Library/Application Support/Google/Chrome/Local State"))

        let chromeProbe = BrowserCookieProbe.probe(browser: .chrome, homeDirectory: fakeHome, fileManager: fm)
        if case .ready(let b, _, let foundProfiles) = chromeProbe {
            try expect(b == .chrome && foundProfiles.count == 1 && foundProfiles[0].directoryName == "Default", "Chrome probe must find readable Default Cookies DB in fake home.")
        } else {
            try expect(false, "Chrome probe should be .ready for readable fake profile, got \(chromeProbe)")
        }

        let braveProbe = BrowserCookieProbe.probe(browser: .brave, homeDirectory: fakeHome, fileManager: fm)
        if case .notInstalled(let b, _) = braveProbe {
            try expect(b == .brave, "Absent browser folder must report .notInstalled.")
        } else {
            try expect(false, "Absent Brave folder should report .notInstalled, got \(braveProbe)")
        }

        // 5. Pre-flight diagnosis: permissionDenied vs missing selected profile (never silently switch!)
        let permPreFlight = MediaDockErrorClassifier.diagnosePreFlightBrowserIssue(
            browser: .chrome,
            selectedProfile: "Default",
            access: .permissionDenied(browser: .chrome, path: "/Users/example/Library/Application Support/Google/Chrome")
        )
        try expect(permPreFlight?.category == .browserPermissionDenied && permPreFlight?.actions.contains(.openFullDiskAccess) == true, "Permission-denied Chrome folder must produce .browserPermissionDenied with Open Full Disk Access action.")

        let missingSelectedProfile = MediaDockErrorClassifier.diagnosePreFlightBrowserIssue(
            browser: .chrome,
            selectedProfile: "Profile 99",
            access: chromeProbe
        )
        try expect(missingSelectedProfile?.category == .browserProfileMissing, "A missing user-chosen Chrome profile must stop cleanly rather than silently switching profiles.")

        // 6. Error classification across every required failure category
        let missingToolDiag = MediaDockErrorClassifier.diagnose(
            runLines: ["yt-dlp is not installed or is not on the app's search path."],
            exitCode: 1,
            source: .youtube,
            useCookies: false,
            browser: .chrome,
            selectedProfile: "Default",
            browserAccess: chromeProbe,
            missingDependencies: [.ytDlp]
        )
        try expect(missingToolDiag.category == .missingTool && missingToolDiag.actions.contains(.installMissingTools), "Missing tool must classify as .missingTool with Install action.")

        let chromeDeniedDiag = MediaDockErrorClassifier.diagnose(
            runLines: [
                "Extracting cookies from chrome",
                "ERROR: could not find chrome cookies database in \"/Users/example/Library/Application Support/Google/Chrome\""
            ],
            exitCode: 1,
            source: .youtube,
            useCookies: true,
            browser: .chrome,
            selectedProfile: "Default",
            browserAccess: .permissionDenied(browser: .chrome, path: "/Users/example/Library/Application Support/Google/Chrome"),
            missingDependencies: []
        )
        try expect(chromeDeniedDiag.category == .browserPermissionDenied && chromeDeniedDiag.actions.contains(.openFullDiskAccess), "yt-dlp 'could not find chrome cookies database' under macOS EPERM must classify as .browserPermissionDenied.")

        let botUnsignedDiag = MediaDockErrorClassifier.diagnose(
            runLines: ["ERROR: [youtube] Lbg4mm7__lA: Sign in to confirm you’re not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication."],
            exitCode: 1,
            source: .youtube,
            useCookies: false,
            browser: .chrome,
            selectedProfile: "Default",
            browserAccess: chromeProbe,
            missingDependencies: []
        )
        try expect(botUnsignedDiag.category == .youtubeSignInRequired && botUnsignedDiag.actions.contains(.enableBrowserCookies), "Unsigned YouTube anti-bot error must offer Use Browser Sign-In.")

        let botSignedDiag = MediaDockErrorClassifier.diagnose(
            runLines: ["ERROR: [youtube] Lbg4mm7__lA: Sign in to confirm you’re not a bot."],
            exitCode: 1,
            source: .youtube,
            useCookies: true,
            browser: .chrome,
            selectedProfile: "Profile 4",
            browserAccess: chromeProbe,
            missingDependencies: []
        )
        try expect(botSignedDiag.category == .youtubeSignInRequired && botSignedDiag.actions.contains(.openCookies), "Signed-in YouTube anti-bot error must point user to choose the signed-in profile.")

        let rotatedDiag = MediaDockErrorClassifier.diagnose(
            runLines: ["WARNING: [youtube] The provided YouTube account cookies are no longer valid. They have likely been rotated in the browser as a security measure."],
            exitCode: 1,
            source: .youtube,
            useCookies: true,
            browser: .safari,
            selectedProfile: nil,
            browserAccess: nil,
            missingDependencies: []
        )
        try expect(rotatedDiag.category == .browserCookiesExpired, "Rotated Safari YouTube cookies must classify as .browserCookiesExpired.")

        let netDiag = MediaDockErrorClassifier.diagnose(
            runLines: ["ERROR: Unable to download webpage: <urlopen error [Errno 8] nodename nor servname provided, or not known>"],
            exitCode: 1,
            source: .youtube,
            useCookies: false,
            browser: .chrome,
            selectedProfile: nil,
            browserAccess: nil,
            missingDependencies: []
        )
        try expect(netDiag.category == .networkFailure && netDiag.actions.contains(.retryDownload), "DNS/network error must classify as .networkFailure with Try Again action.")
    }

    private static func driveHealthAndBlockedAppTests() throws {
        // 1. Native diskutil SMART plist parsing (Kelvin -> Celsius + wear + shutdowns)
        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>BusProtocol</key><string>USB</string>
            <key>Internal</key><false/>
            <key>MediaName</key><string>Portable SSD</string>
            <key>SMARTStatus</key><string>Verified</string>
            <key>SolidState</key><true/>
            <key>TotalSize</key><integer>2000398934016</integer>
            <key>SMARTDeviceSpecificKeysMayVaryNotGuaranteed</key>
            <dict>
                <key>AVAILABLE_SPARE</key><integer>100</integer>
                <key>AVAILABLE_SPARE_THRESHOLD</key><integer>10</integer>
                <key>DATA_UNITS_READ_0</key><integer>11952301</integer>
                <key>DATA_UNITS_WRITTEN_0</key><integer>7332798</integer>
                <key>MEDIA_ERRORS_0</key><integer>0</integer>
                <key>PERCENTAGE_USED</key><integer>1</integer>
                <key>POWER_CYCLES_0</key><integer>2547</integer>
                <key>POWER_ON_HOURS_0</key><integer>163</integer>
                <key>TEMPERATURE</key><integer>322</integer>
                <key>UNSAFE_SHUTDOWNS_0</key><integer>17</integer>
            </dict>
        </dict>
        </plist>
        """
        let parsedPlist = DriveHealthEngine.parseDiskutilInfoPlist(Data(plistXML.utf8))
        try expect(parsedPlist?.smartStatus == "Verified" && parsedPlist?.isInternal == false, "External diskutil SMART status must parse.")
        try expect(parsedPlist?.smartMetrics?.temperatureCelsius == 49, "322 Kelvin must convert to 49 Celsius.")
        try expect(parsedPlist?.smartMetrics?.lifeRemainingPercent == 99, "1% used must report 99% SSD life remaining.")
        try expect(parsedPlist?.smartMetrics?.unsafeShutdowns == 17 && parsedPlist?.smartMetrics?.mediaErrors == 0, "Unsafe shutdowns and media errors must parse.")

        // 2. smartctl JSON parsing: full NVMe vs USB bridge GetLogPage failure
        let smartctlInternal = """
        {
          "model_name": "APPLE SSD AP1024Z",
          "firmware_version": "241.40.4",
          "smart_status": { "passed": true },
          "nvme_smart_health_information_log": {
            "temperature": 38,
            "available_spare": 100,
            "available_spare_threshold": 99,
            "percentage_used": 0,
            "data_units_read": 14642372,
            "data_units_written": 9333243,
            "power_cycles": 132,
            "power_on_hours": 62,
            "unsafe_shutdowns": 9,
            "media_errors": 0
          }
        }
        """
        let scInternal = DriveHealthEngine.parseSmartctlJSON(Data(smartctlInternal.utf8))
        try expect(scInternal?.smartPassed == true && scInternal?.metrics?.temperatureCelsius == 38, "smartctl NVMe JSON must parse temperature and pass flag.")
        try expect(scInternal?.metrics?.lifeRemainingPercent == 100, "0% used must report 100% life remaining.")

        let smartctlUSBBlocked = """
        {
          "smartctl": {
            "messages": [
              { "string": "Read NVMe SMART/Health Information (NSID 0xffffffff) failed: GetLogPage failed: system=0x38, sub=0x0, code=706", "severity": "error" }
            ]
          },
          "model_name": "WDC SN360E 2TB",
          "firmware_version": "237031WD"
        }
        """
        let scUSB = DriveHealthEngine.parseSmartctlJSON(Data(smartctlUSBBlocked.utf8))
        try expect(scUSB?.modelName == "WDC SN360E 2TB" && scUSB?.getLogPageUnsupported == true, "USB bridge GetLogPage failure must preserve model identity and flag bridge limitation.")

        let healthyStatus = DriveHealthEngine.evaluateHealth(
            smartStatus: "Verified",
            smartctlPassed: true,
            metrics: parsedPlist?.smartMetrics,
            usb: DriveUSBTelemetry(linkSpeed: "USB 3", linkErrorCount: 1, ioReadErrors: 0, ioWriteErrors: 0, ioReadRetries: 0, ioWriteRetries: 0)
        )
        try expect(healthyStatus == .verified, "Healthy drive with 1 link reset and 0 I/O errors must remain verified.")
        let warningUSB = DriveHealthEngine.evaluateHealth(
            smartStatus: "Verified",
            smartctlPassed: true,
            metrics: parsedPlist?.smartMetrics,
            usb: DriveUSBTelemetry(linkSpeed: "USB 3", linkErrorCount: 6, ioReadErrors: 0, ioWriteErrors: 0, ioReadRetries: 0, ioWriteRetries: 0)
        )
        try expect(warningUSB == .warning, "Repeated USB link resets (>=5) must elevate drive health to Watch.")

        // 3. BlockedAppWatcher quarantine flag parsing (0x0040 user-approved bit)
        let unapproved = BlockedAppWatcher.isUnapprovedQuarantineAttribute("0181;6b11670e;Chrome;FF105ADA-8360-42A3-A5AA-DF745516F9D8")
        try expect(unapproved.unapproved && unapproved.sourceApp == "Chrome", "0181 quarantine flag must be detected as unapproved.")
        let approved = BlockedAppWatcher.isUnapprovedQuarantineAttribute("01c1;6b1e97d4;;B58CA73F-B505-41C9-96BD-8687E7B55298")
        try expect(!approved.unapproved, "01c1 quarantine flag (0x0040 set) must be recognized as already approved.")
        let extracted = BlockedAppWatcher.extractAppPath(fromGatekeeperLog: "2026-12-16 syspolicyd: GK assessment failed for /Applications/Housekeeper.app")
        try expect(extracted == "/Applications/Housekeeper.app", "Gatekeeper log parser must extract existing .app paths cleanly.")
        let extractedFileURL = BlockedAppWatcher.extractAppPath(
            fromGatekeeperLog: "2026-12-20 syspolicyd: rejected url=file:///Applications/My%20Test%20App.app reason=unnotarized",
            fileExists: { $0 == "/Applications/My Test App.app" }
        )
        try expect(extractedFileURL == "/Applications/My Test App.app", "Gatekeeper log parser must decode file:// URLs with %20 spaces.")
        let extractedQuoted = BlockedAppWatcher.extractAppPath(
            fromGatekeeperLog: "CoreServicesUIAgent: presenting dialog for \"/Users/demo/Downloads/Adobe Activation Tool.app\"",
            fileExists: { $0 == "/Users/demo/Downloads/Adobe Activation Tool.app" }
        )
        try expect(extractedQuoted == "/Users/demo/Downloads/Adobe Activation Tool.app", "Gatekeeper log parser must extract quoted .app paths with spaces.")
    }

    @MainActor
    private static func spaceAnalyzerTests(testRoot: URL) throws {
        let fm = FileManager.default
        let spaceDir = testRoot.appendingPathComponent("SpaceLensFixture", isDirectory: true)
        let appBundle = spaceDir.appendingPathComponent("BigApp.app/Contents/MacOS", isDirectory: true)
        let nestedDir = spaceDir.appendingPathComponent("Projects/Sub", isDirectory: true)
        let symlinkURL = spaceDir.appendingPathComponent("LinkToProjects")
        try fm.createDirectory(at: appBundle, withIntermediateDirectories: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)

        let payload = Data(repeating: 0x41, count: 64 * 1024)
        try payload.write(to: appBundle.appendingPathComponent("BigAppBinary"))
        try payload.write(to: nestedDir.appendingPathComponent("data.bin"))
        try? fm.createSymbolicLink(at: symlinkURL, withDestinationURL: spaceDir.appendingPathComponent("Projects"))

        let appBytes = SpaceAnalyzer.measurePathBytes(spaceDir.appendingPathComponent("BigApp.app").path)
        try expect(appBytes >= 64 * 1024, "SpaceAnalyzer.measurePathBytes must measure inside .app bundles rather than returning 0.")

        let totalBytes = SpaceAnalyzer.measurePathBytes(spaceDir.path)
        try expect(
            totalBytes >= 128 * 1024 && totalBytes < 512 * 1024,
            "SpaceAnalyzer.measurePathBytes must skip symlinks so linked folders are not double-counted (got \(totalBytes))."
        )

        let analyzer = SpaceAnalyzer.shared
        let protectedApps = StorageItem(
            url: URL(fileURLWithPath: "/Applications"),
            name: "Applications",
            size: 1000,
            isDirectory: true,
            modifiedDate: nil,
            kind: "Folder"
        )
        try expect(!analyzer.canTrash(protectedApps), "SpaceAnalyzer must never allow trashing /Applications.")
        let safeFile = StorageItem(
            url: nestedDir.appendingPathComponent("data.bin"),
            name: "data.bin",
            size: Int64(payload.count),
            isDirectory: false,
            modifiedDate: nil,
            kind: "BIN"
        )
        try expect(analyzer.canTrash(safeFile), "SpaceAnalyzer should allow trashing ordinary user files.")

        let recursiveHits = SpaceAnalyzer.runRecursiveSearch(
            rootPath: spaceDir.path,
            query: "data.bin",
            includeHidden: false,
            homePath: FileManager.default.homeDirectoryForCurrentUser.path,
            cachedSizes: [:]
        )
        try expect(recursiveHits.contains(where: { $0.name == "data.bin" && $0.size == Int64(payload.count) }), "SpaceAnalyzer recursive search must locate nested files by name.")
        let prevPath = analyzer.currentFolderPath
        analyzer.navigateTo(path: nestedDir.path)
        try expect(analyzer.breadcrumbs.last?.path == nestedDir.path, "SpaceAnalyzer breadcrumbs must end at the current folder path.")
        analyzer.navigateTo(path: prevPath)
    }

    @MainActor
    private static func cleanerInteractionTests(home: URL) throws {
        let date = Date(timeIntervalSince1970: 100)
        let small = CleanCandidate(url: home.appendingPathComponent("small"), size: 10, modified: date,
                                   category: .everydayJunk, name: "Cache 2", detail: "regenerable")
        let big = CleanCandidate(url: home.appendingPathComponent("big"), size: 100, modified: nil,
                                 category: .everydayJunk, name: "Cache 10", detail: "regenerable")
        let other = CleanCandidate(url: home.appendingPathComponent("other"), size: 500, modified: date,
                                   category: .installers, name: "Installer", detail: "downloaded package")
        let related = CleanCandidate(url: home.appendingPathComponent("Library/Application Support/Example"), size: 30,
                                     modified: date, category: .uninstall, name: "Example", detail: "Name match; inspect contents")
        let app = InstalledApp(url: home.appendingPathComponent("Applications/Example.app"), name: "Example",
                               bundleIdentifier: "org.housekeeping.test-example", version: "1", size: 200, leftovers: [related])
        let nested = CleanCandidate(url: small.url.appendingPathComponent("child"), size: 5, modified: date,
                                    category: .developerLeftovers, name: "nested", detail: "nested")
        try expect(Set(CleanCandidate.nonOverlapping([small, big, small, nested]).map(\.id)) == Set([small.id, big.id]), "Nested and duplicate scan paths must be counted and offered once.")
        let model = CleanerModel(snapshot: CleanerSnapshot(candidates: [small, big, other], apps: [app], trash: TrashSummary(), notes: []))
        try expect(model.visibleCandidates(in: .everydayJunk).map(\.id) == [big.id, small.id], "Cleaner must default to largest first.")
        model.order = .smallest
        try expect(model.visibleCandidates(in: .everydayJunk).first?.id == small.id, "Smallest first must reverse size order.")
        model.order = .name
        try expect(model.visibleCandidates(in: .everydayJunk).first?.id == small.id, "Names with numbers must sort naturally.")
        for order in [FileOrder.oldest, .newest] {
            model.order = order
            try expect(model.visibleCandidates(in: .everydayJunk).last?.id == big.id, "An unknown date must sort last in either date direction.")
        }
        model.query = "  SMALL  "
        model.setVisible(selected: true)
        try expect(model.selectedCandidates.map(\.id) == [small.id], "Select shown must honor a trimmed case-insensitive path search.")
        model.query = "no match"
        try expect(model.visibleCandidates(in: .everydayJunk).isEmpty && model.selectedCandidates.count == 1, "Filtering must preserve selections without selecting hidden rows.")
        model.toggle(other)
        model.requestClean()
        try expect(Set(model.pendingPaths) == Set([small.id, other.id]), "The review must disclose all selected paths across categories, even while filtered out.")
        try expect(model.pendingSize == 510, "The review must sum only selected items.")
        model.cancelPending()
        try expect(model.selectedCandidates.count == 2 && model.pendingPaths.isEmpty, "Canceling review must preserve selection without retaining a pending plan.")
        model.clearSelection()
        try expect(model.selectedCandidates.isEmpty, "Clear selection must clear every category.")
        model.requestUninstall(app)
        try expect(model.pendingPaths == [app.id] && model.pendingSize == app.size, "Uninstall must preserve related data until the user explicitly includes it.")
        model.cancelPending()
        model.toggleRelated(related)
        model.requestUninstall(app)
        try expect(Set(model.pendingPaths) == Set([app.id, related.id]) && model.pendingSize == 230, "Explicitly including related data must show exact paths and combined size.")
        model.cancelPending()
        model.toggleRelated(related)
        model.toggleApp(app)
        model.requestUninstallSelected()
        try expect(model.pendingPaths == [app.id] && model.pendingSize == app.size, "Bulk uninstall must also preserve related data when no item is explicitly selected.")
        model.cancelPending()
        model.query = "ORG.HOUSEKEEPING"
        try expect(model.visibleApps.count == 1, "App search must include bundle identifiers.")

        let legitimate = home.appendingPathComponent("matched-cache")
        let unrelated = home.appendingPathComponent("unrelated-cache")
        try FileManager.default.createDirectory(at: legitimate, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
        try Data("cache".utf8).write(to: legitimate.appendingPathComponent("data"))
        try Data("cache".utf8).write(to: unrelated.appendingPathComponent("data"))
        let index = Uninstaller.LeftoverIndex(entries: [
            .init(url: legitimate, name: "com.vendor.example", base: "Caches"),
            .init(url: unrelated, name: "unrelated-com.vendor.example-copy", base: "Caches")
        ])
        try expect(index.leftovers(for: "Example", identifier: "com.vendor.example").map(\.id) == [legitimate.path], "An embedded bundle-ID substring is insufficient ownership evidence.")
    }

    private static func uninstallAndBulkQuarantineTests(home: URL) async throws {
        let fm = FileManager.default
        let fixtureHome = home.appendingPathComponent("UninstallFixture")
        try fm.createDirectory(at: fixtureHome, withIntermediateDirectories: true)
        func makeApp(_ name: String, identifier: String) throws -> InstalledApp {
            let url = fixtureHome.appendingPathComponent("Applications/" + name + ".app")
            try fm.createDirectory(at: url.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            let plist: [String: String] = ["CFBundleIdentifier": identifier, "CFBundleName": name, "CFBundlePackageType": "APPL"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: url.appendingPathComponent("Contents/Info.plist"))
            let relatedURL = fixtureHome.appendingPathComponent("Library/Preferences/" + identifier + ".plist")
            try fm.createDirectory(at: relatedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("personal settings".utf8).write(to: relatedURL)
            let related = CleanCandidate(url: relatedURL, size: 17, modified: nil, category: .uninstall,
                name: relatedURL.lastPathComponent, detail: "Bundle identifier match")
            return InstalledApp(url: url, name: name, bundleIdentifier: identifier, version: "1", size: 100, leftovers: [related])
        }
        let engine = CleanupEngine(homeDirectory: fixtureHome, authorizeFileOperation: { _, _ in
            throw TestFailure.assertion("Ordinary fixture operations must not request administrator privileges.")
        })
        let app = try makeApp("Fixture", identifier: "org.housekeeping.fixture")
        try expect(Uninstaller.isRemovableApp(app.url, home: fixtureHome), "An ordinary third-party bundle in Applications must pass uninstall preflight.")
        let removalProgress = UninstallProgressRecorder()
        let removal = try await engine.uninstall([app]) { event in
            // A callback may suspend for UI work. The engine must await it so
            // that the permission/current-item screen precedes the operation.
            await Task.yield()
            let durable: Bool? = event.succeeded == true ? engine.quarantineEntries().contains {
                $0.originalPath == event.path && FileManager.default.fileExists(atPath: $0.quarantinePath)
            } : nil
            removalProgress.append(event, durable: durable)
        }
        let events = removalProgress.events
        try expect(events.first?.phase == .checking && events.last?.phase == .finished,
                   "Uninstall progress must begin with preflight and finish after all outcomes.")
        try expect(events.filter { $0.phase == .moving }.map(\.path) == [app.id, app.leftovers[0].id],
                   "The activity screen must report the app before its included related data.")
        try expect(events.map(\.completed) == events.map(\.completed).sorted() && events.last?.completed == 2,
                   "Real progress must be monotonic and count every reviewed item exactly once.")
        try expect(events.filter { $0.succeeded != nil }.allSatisfy { $0.phase == .recording && $0.succeeded == true },
                   "A successful UI row must be emitted only after its outcome is saved.")
        try expect(removalProgress.durabilityChecks == [true, true],
                   "Every successful progress callback must already have a readable recovery entry and a real quarantined file.")
        var presentation = UninstallSession(apps: [app])
        for event in events { presentation.receive(event) }
        try expect(!presentation.isFinished && presentation.removedApps == 1 && presentation.removedRelated == 1,
                   "File completion must update real app/data counts without prematurely closing the session.")
        presentation.finish(result: removal)
        try expect(presentation.isFinished && !presentation.needsAttention && presentation.movedSize == 117,
                   "The final report must total only successfully moved reviewed items.")
        try expect(Set(removal.movedPaths) == Set([app.id, app.leftovers[0].id]), "The app and its related settings must move together through explicit removal, without sweep refusals.")
        let entries = engine.quarantineEntries()
        try expect(entries.count == 2 && Set(entries.map(\.manifestURL)).count == 1, "App and related files must share one restorable transaction.")
        try Data("new settings".utf8).write(to: app.leftovers[0].url)
        let partial = engine.restore(entries)
        try expect(partial.restored.count == 1 && partial.failed.count == 1, "Bulk restore must continue after a collision and report partial success.")
        let currentSettings = try String(contentsOf: app.leftovers[0].url)
        try expect(currentSettings == "new settings", "Bulk restore must never overwrite newly created settings.")
        try expect(engine.quarantineEntries().count == 1, "Only the failed restoration should remain waiting.")
        let purge = try engine.permanentlyDelete(engine.quarantineEntries())
        try expect(purge.deleted.count == 1 && purge.failed.isEmpty, "Bulk deletion must remove only the confirmed remaining item.")
        try expect(fm.fileExists(atPath: app.url.path) && fm.fileExists(atPath: app.leftovers[0].id), "Deleting quarantined settings must preserve the restored app and its new settings.")

        let absent = try makeApp("Missing", identifier: "org.housekeeping.missing")
        try fm.moveItem(at: absent.url, to: fixtureHome.appendingPathComponent("Manually removed.app"))
        let blockedProgress = UninstallProgressRecorder()
        let blocked = try await engine.uninstall([absent]) { blockedProgress.append($0) }
        try expect(blockedProgress.events.last?.completed == 2 && blockedProgress.events.filter { $0.succeeded == false }.count == 2,
                   "A missing app and its withheld data must both finish with visible failure outcomes.")
        try expect(blocked.succeededCount == 0 && fm.fileExists(atPath: absent.leftovers[0].id), "When an app was removed since scanning, its related files must stay untouched.")

        let protected = try makeApp("Kept", identifier: "org.housekeeping.kept")
        _ = ProtectionList(homeDirectory: fixtureHome).protect(path: protected.id, kind: "App")
        let kept = try await engine.uninstall([protected])
        try expect(kept.succeededCount == 0 && fm.fileExists(atPath: protected.leftovers[0].id), "The shared uninstaller must honor Leave Alone for an app and all its related files.")
        let apple = try makeApp("System", identifier: "com.apple.fixture")
        let refusedApple = try await engine.uninstall([apple])
        try expect(refusedApple.succeededCount == 0 && fm.fileExists(atPath: apple.id), "An Apple app must be refused at the engine, regardless of UI selection.")

        let denied = try makeApp("Denied", identifier: "org.housekeeping.denied")
        let failingFM = PermissionFailureFileManager()
        failingFM.deniedSources = [denied.id]
        var authorizedPaths: [String] = []
        let permissionProgress = UninstallProgressRecorder()
        let authorizedEngine = CleanupEngine(homeDirectory: fixtureHome, fileManager: failingFM, authorizeFileOperation: { source, destination in
            if source.path == denied.id {
                guard permissionProgress.events.last?.phase == .permission,
                      permissionProgress.events.last?.path == source.path else {
                    throw TestFailure.assertion("The permission screen must be updated before authorization starts.")
                }
            }
            authorizedPaths.append(source.path)
            if let destination { try fm.moveItem(at: source, to: destination) }
            else { try fm.removeItem(at: source) }
        })
        let recovered = try await authorizedEngine.uninstall([denied]) { permissionProgress.append($0) }
        try expect(permissionProgress.events.filter { $0.phase == .permission }.count == 1,
                   "Permission recovery must be visible once for the app requiring approval.")
        try expect(recovered.succeededCount == 2 && authorizedPaths == [denied.id], "A permission failure must retry only the named app through macOS authorization, then move its related files.")
        let recoveredEntries = authorizedEngine.quarantineEntries().filter { $0.originalPath == denied.id || $0.originalPath == denied.leftovers[0].id }
        let quarantinedApp = recoveredEntries.first { $0.originalPath == denied.id }!
        failingFM.deniedSources = [quarantinedApp.quarantinePath]
        let restored = authorizedEngine.restore(recoveredEntries)
        try expect(restored.restored.count == 2 && restored.failed.isEmpty, "A permission-protected app must also be restorable with authorization.")
        try expect(authorizedPaths.last == quarantinedApp.quarantinePath, "Restore authorization must operate on the exact recorded quarantined app.")

        let canceled = try makeApp("Canceled", identifier: "org.housekeeping.canceled")
        failingFM.deniedSources = [canceled.id]
        let canceledSecond = try makeApp("CanceledSecond", identifier: "org.housekeeping.canceledsecond")
        failingFM.deniedSources.insert(canceledSecond.id)
        var canceledRequests = 0
        let canceledEngine = CleanupEngine(homeDirectory: fixtureHome, fileManager: failingFM, authorizeFileOperation: { _, _ in
            canceledRequests += 1
            throw CleanupError.restoreError("Permission request canceled.")
        })
        let cancellation = try await canceledEngine.uninstall([canceled, canceledSecond])
        try expect(cancellation.succeededCount == 0 && fm.fileExists(atPath: canceled.id) && fm.fileExists(atPath: canceled.leftovers[0].id), "Canceled authorization must leave both the app and its personal data in place.")
        try expect(canceledRequests == 1 && fm.fileExists(atPath: canceledSecond.id) && fm.fileExists(atPath: canceledSecond.leftovers[0].id), "Canceling authorization once must not cause another prompt for every remaining app in the batch.")

        failingFM.deniedSources = [denied.id]
        _ = try await authorizedEngine.uninstall([denied]) { permissionProgress.append($0) }
        let purgeEntries = authorizedEngine.quarantineEntries().filter { $0.originalPath == denied.id || $0.originalPath == denied.leftovers[0].id }
        let purgeApp = purgeEntries.first { $0.originalPath == denied.id }!
        failingFM.deniedRemovals = [purgeApp.quarantinePath]
        let authorizedPurge = try authorizedEngine.permanentlyDelete(purgeEntries)
        try expect(authorizedPurge.deleted.count == 2 && authorizedPaths.last == purgeApp.quarantinePath, "Permanent deletion must recover from a root-owned app's permission failure using only its exact quarantine path.")

        let noBroadAuth = try makeApp("NoBroadAuth", identifier: "org.housekeeping.nobroadauth")
        failingFM.deniedSources = [noBroadAuth.leftovers[0].id]
        var broadRequests = 0
        let narrowEngine = CleanupEngine(homeDirectory: fixtureHome, fileManager: failingFM, authorizeFileOperation: { _, _ in broadRequests += 1 })
        let narrowResult = try await narrowEngine.uninstall([noBroadAuth])
        var partialPresentation = UninstallSession(apps: [noBroadAuth])
        partialPresentation.finish(result: narrowResult)
        try expect(partialPresentation.needsAttention && partialPresentation.removedApps == 1
                   && partialPresentation.removedRelated == 0 && partialPresentation.movedSize == 100,
                   "A partial failure must not show full success or count files left behind as moved.")
        partialPresentation.finish(error: "Recovery record could not be saved")
        try expect(partialPresentation.interruption != nil && partialPresentation.removedApps == 1,
                   "An interrupted session must retain already recorded successes for recovery.")
        try expect(narrowResult.succeededCount == 1 && broadRequests == 0 && fm.fileExists(atPath: noBroadAuth.leftovers[0].id), "Related-data permission failures must never turn into broad administrator operations.")

        let vendor = CleanCandidate(url: fixtureHome.appendingPathComponent("Library/Application Support/Vendor"), size: 20, modified: nil, category: .uninstall, name: "Vendor", detail: "Name match")
        let vendorChild = CleanCandidate(url: vendor.url.appendingPathComponent("OtherApp"), size: 10, modified: nil, category: .uninstall, name: "OtherApp", detail: "Name match")
        var parentOwner = app
        parentOwner.leftovers = [vendor]
        var childOwner = denied
        childOwner.leftovers = [vendorChild]
        let nestedOwners = Uninstaller.unambiguousLeftovers(in: [parentOwner, childOwner])
        try expect(nestedOwners[0].leftovers.isEmpty && nestedOwners[1].leftovers == [vendorChild], "A parent support folder containing another app's related data must be excluded, while the child can still belong to its specific app.")
        childOwner.leftovers = [vendor]
        let sharedOwners = Uninstaller.unambiguousLeftovers(in: [parentOwner, childOwner])
        try expect(sharedOwners.allSatisfy { $0.leftovers.isEmpty }, "Exact shared folder matches must be excluded for both installed apps.")

        try expect(AppFileAuthorization.isPermissionError(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)), "Cocoa permission errors must trigger recovery.")
        try expect(!AppFileAuthorization.isPermissionError(NSError(domain: NSCocoaErrorDomain, code: NSFileNoSuchFileError)), "A missing file must never trigger administrator authorization.")

        // Exercise the exact two-layer AppleScript/shell argument encoding as
        // the current user; no administrator prompt or real app is involved.
        let oddSource = fixtureHome.appendingPathComponent("Quotes ' \" $(touch INJECTION)\nsource")
        let oddDestination = fixtureHome.appendingPathComponent("Quotes ' \" $(touch INJECTION)\ndestination")
        try Data("literal path".utf8).write(to: oddSource)
        func runUnprivilegedScript(source: URL, destination: URL?) throws -> Int32 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.currentDirectoryURL = fixtureHome
            let script = try AppFileAuthorization.appleScript(source: source, destination: destination)
                .replacingOccurrences(of: " with administrator privileges", with: "")
            process.arguments = ["-e", script]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            let deadline = Date().addingTimeInterval(10)
            while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
            if process.isRunning { process.terminate(); throw TestFailure.assertion("The filesystem script timed out.") }
            return process.terminationStatus
        }
        let scriptMove = try runUnprivilegedScript(source: oddSource, destination: oddDestination)
        try expect(scriptMove == 0 && fm.fileExists(atPath: oddDestination.path) && !fm.fileExists(atPath: oddSource.path), "The real authorization command must preserve quotes, newlines, and shell metacharacters in paths.")
        try expect(!fm.fileExists(atPath: fixtureHome.appendingPathComponent("INJECTION").path), "A filename must never be executed as shell code.")
        try Data("keep me".utf8).write(to: oddSource)
        let collision = try runUnprivilegedScript(source: oddSource, destination: oddDestination)
        try expect(collision != 0 && fm.fileExists(atPath: oddSource.path), "The real authorization script must refuse an occupied destination.")
        let scriptDelete = try runUnprivilegedScript(source: oddDestination, destination: nil)
        try expect(scriptDelete == 0 && !fm.fileExists(atPath: oddDestination.path) && fm.fileExists(atPath: oddSource.path), "The real deletion script must remove only its exact confirmed path.")

        let one = try makeApp("BatchOne", identifier: "org.housekeeping.batchone")
        let two = try makeApp("BatchTwo", identifier: "org.housekeeping.batchtwo")
        _ = try await engine.uninstall([one, two])
        let batchEntries = engine.quarantineEntries().filter { $0.originalPath.contains("batchone") || $0.originalPath.contains("batchtwo") || $0.originalPath == one.id || $0.originalPath == two.id }
        let bulkPurge = try engine.permanentlyDelete(batchEntries)
        try expect(bulkPurge.deleted.count == 4 && bulkPurge.failed.isEmpty, "One confirmed batch deletion must delete multiple apps and related files together.")
        try expect(fm.fileExists(atPath: canceled.id), "Bulk Quarantine deletion must never touch a failed uninstall still in Applications.")
    }

    private static func item(
        path: URL,
        category: ItemCategory,
        safety: SafetyLevel,
        association: Association
    ) -> FoundItem {
        FoundItem(
            path: path,
            size: 8,
            category: category,
            safetyLevel: safety,
            association: association
        )
    }

    private static func writeFixture(_ text: String, in directory: URL, fileManager: FileManager) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: directory.appendingPathComponent("fixture.txt"), options: .atomic)
    }

    /// A file at a named relative path, with its date set rather than left to the
    /// clock. A comparison that reads dates at all has to be told what they are,
    /// or the fixtures decide the answer instead of the test.
    private static func writeFile(
        _ text: String,
        at relative: String,
        in root: URL,
        modified: Date,
        fileManager: FileManager
    ) throws {
        let url = root.appendingPathComponent(relative)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try fileManager.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    /// A pair built for a test, with the descriptive fields filled in so the
    /// assertions can be about the comparison rather than about boilerplate.
    private static func makePair(
        label: String,
        a: URL,
        b: URL,
        direction: ReconcileDirection = .aToB,
        exclusions: [String] = [],
        ignoredExtensions: [String] = [],
        includedExtensions: [String] = [],
        frozenSide: ReconcileSide? = nil
    ) -> FolderPair {
        FolderPair(
            id: "test|\(label)",
            label: label,
            summary: "A pair made by the tests.",
            sideAPath: a.path,
            sideBPath: b.path,
            sideAName: "Library",
            sideBName: "Backup",
            direction: direction,
            exclusions: exclusions,
            ignoredExtensions: ignoredExtensions,
            includedExtensions: includedExtensions,
            frozenSide: frozenSide,
            isBuiltIn: false
        )
    }

    private static func allFiles(under root: URL, fileManager: FileManager) -> [URL] {
        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else { return [] }
        return enumerator.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
    }

    /// Counted rather than written down. A typed-in total drifts: this suite went
    /// on claiming 151 after it had grown past that, and a number that is wrong
    /// is worse than no number at all.
    private static var assertionCount = 0

    private static func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        assertionCount += 1
        guard condition() else { throw TestFailure.assertion(message) }
    }
}

private final class PermissionFailureFileManager: FileManager, @unchecked Sendable {
    var deniedSources: Set<String> = []
    var deniedRemovals: Set<String> = []
    override func removeItem(at URL: URL) throws {
        if deniedRemovals.contains(URL.path) {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        }
        try super.removeItem(at: URL)
    }
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if deniedSources.contains(srcURL.path) {
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
        }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}

/// The async engine and UI may run on different executors.
private final class UninstallProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UninstallProgress] = []
    private var durableStorage: [Bool] = []
    var durabilityChecks: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return durableStorage
    }
    var events: [UninstallProgress] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
    func append(_ event: UninstallProgress, durable: Bool? = nil) {
        lock.lock()
        defer { lock.unlock() }
        storage.append(event)
        if let durable { durableStorage.append(durable) }
    }
}
