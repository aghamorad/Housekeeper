// Housekeeping — Bookbind's engine
//
// Bookbind is not a second app carried inside this bundle any more: it is one
// screen here, and this file is the half of it that is not the screen. The
// engine underneath is still the Python that has always done the work — probing
// the files, merging them, writing the chapters, looking the book up, checking
// the result — and this starts that server, keeps it alive while the app runs,
// and answers the four things its page asks for that a page cannot do itself.
//
// The web view is owned here rather than by the screen for one reason: closing
// the sheet must not throw away the file list the reader has built up, or a
// merge in progress. The sheet comes and goes; the page underneath it does not.

import AppKit
import Foundation
import CryptoKit
import UniformTypeIdentifiers
import WebKit

@MainActor
final class BookbindEngine: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case starting
        case ready
        case failed(String)
    }

    /// The engine this app made, so termination can reach it even with no window
    /// left to carry a notification to the screen.
    static private(set) weak var current: BookbindEngine?

    @Published private(set) var phase: Phase = .idle
    private var endpoint: BookbindEndpoint?
    private var generation = UUID()

    override init() {
        super.init()
        BookbindEngine.current = self
    }

    private var process: Process?
    private var log: FileHandle?
    private var booting = false
    private var watchdog: Timer?
    private var missedBeats = 0
    private var storedTheme: AppState.Theme = .liquidGlass

    /// Built once, on first use, and never rebuilt: this is what keeps the
    /// reader's place across a close and reopen of the sheet.
    private var storedWeb: WKWebView?
    var web: WKWebView {
        if let storedWeb { return storedWeb }
        let created = makeWebView()
        storedWeb = created
        return created
    }

    private func revokePage() {
        guard let old = storedWeb else { return }
        old.configuration.userContentController.removeScriptMessageHandler(forName: "bookbind")
        old.configuration.userContentController.removeAllUserScripts()
        old.navigationDelegate = nil
        old.uiDelegate = nil
        old.stopLoading()
        old.loadHTMLString("<title>Session closed</title>", baseURL: nil)
        storedWeb = nil
    }
    private func engineUnavailable() {
        stopWatchdog()
        endpoint = nil
        revokePage()
        phase = .failed("""
        Bookbind's engine stopped answering.

        A job may have stopped before it finished. Check the output and originals \
        before running it again. Try Again starts a new session.
        """)
    }

    var logPath: String { BookbindWhere.logFile }

    // MARK: - Starting

    func startIfNeeded() {
        guard !booting, phase == .idle else { return }
        booting = true
        phase = .starting
        stopWatchdog()

        let attempt = UUID()
        generation = attempt
        Task { [self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                await BookbindLaunch.boot()
            }.value
            guard generation == attempt else {
                if case .owned(let child, _, let file) = outcome {
                    if child.isRunning { child.terminate() }
                    try? file?.close()
                }
                return
            }
            booting = false
            switch outcome {
            case .owned(let process, let endpoint, let handle):
                self.process = process
                self.endpoint = endpoint
                self.log = handle
                phase = .ready
                process.terminationHandler = { [weak self] child in
                    Task { @MainActor in
                        guard let self, self.process === child, self.endpoint == endpoint else { return }
                        self.engineUnavailable()
                    }
                }
                guard process.isRunning else { engineUnavailable(); return }
                load(endpoint.launchURL)
                startWatchdog()
            case .failed(let text):
                phase = .failed(text)
            }
        }
    }

    /// Revoke the bridge before releasing the process. A network response is
    /// never a source of process handles or authority to terminate anything.
    func stop() {
        generation = UUID()
        booting = false
        stopWatchdog()
        endpoint = nil
        revokePage()
        process?.terminationHandler = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        try? log?.close()
        log = nil
        phase = .idle
    }

    func retry() {
        stop()
        startIfNeeded()
    }

    // MARK: - Keeping the engine honest

    /// A ready page is only useful while the server behind it is alive. The
    /// engine is a child process, and a child can die without the page noticing:
    /// the page then queues a job into a server that is no longer there and the
    /// dialog sits on "Waiting for the engine" forever. Two missed beats is long
    /// enough to tell a crash from a slow encode, because the readiness probe never
    /// touches the encoder.
    private func startWatchdog() {
        stopWatchdog()
        missedBeats = 0
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let endpoint = self.endpoint, let child = self.process,
                      self.phase == .ready else { return }
                let alive: Bool
                if child.isRunning {
                    alive = await BookbindLaunch.ready(endpoint, pid: child.processIdentifier)
                } else { alive = false }
                guard self.phase == .ready, self.endpoint == endpoint, self.process === child else { return }
                if alive {
                    self.missedBeats = 0
                } else {
                    self.missedBeats += 1
                    if self.missedBeats >= 2 {
                        self.engineUnavailable()
                    }
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdog = timer
    }

    private func stopWatchdog() {
        watchdog?.invalidate()
        watchdog = nil
        missedBeats = 0
    }

    func openLog() {
        NSWorkspace.shared.open(URL(fileURLWithPath: logPath))
    }

    // MARK: - The house's appearance

    /// The page is Bookbind's own and keeps its own CSS. What Housekeeping adds
    /// is an override of the custom properties it already reads, so the merge
    /// form, the cards and the buttons land in the same maroon the rest of the
    /// app is made of without a second copy of the page.
    func applyTheme(_ theme: AppState.Theme) {
        storedTheme = theme
        applySkin(theme == .liquidGlass ? Self.glassSkin : "")
    }

    private func applySkin(_ css: String) {
        // Encoded as JSON so the CSS reaches the page as one string literal and
        // cannot be read as anything else.
        guard let data = try? JSONEncoder().encode(css),
              let literal = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("""
        (function () {
          var skin = document.getElementById('housekeeping-skin');
          if (!skin) {
            skin = document.createElement('style');
            skin.id = 'housekeeping-skin';
            document.head.appendChild(skin);
          }
          skin.textContent = \(literal);
        })();
        """, completionHandler: nil)
    }

    private static let glassSkin = """
    :root{
      color-scheme: dark;
      --bg:#280705; --card:#3A0C09; --ink:#F2E4E1; --dim:#C9A49D; --line:#7A221A;
      --accent:#CD4A3C; --ok:#6FC798; --bad:#FF6C56; --warn:#E8A84F;
      --radius:14px;
      --shadow:0 1px 2px rgba(0,0,0,.35),0 12px 30px rgba(0,0,0,.32);
    }
    body{
      background:
        radial-gradient(120% 80% at 18% 0%, rgba(144,32,24,.20), rgba(144,32,24,0) 62%),
        #280705;
      font-family:-apple-system,BlinkMacSystemFont,"SF Pro Text",sans-serif;
    }
    ::selection{background:rgba(205,74,60,.35)}
    """

    private func load(_ url: URL) {
        guard web.url == nil || web.url?.absoluteString != url.absoluteString else { return }
        web.load(URLRequest(url: url))
    }

    // MARK: - The web view

    private func makeWebView() -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "bookbind")
        // Tells the page it is in the app, so it offers Finder panels instead of
        // the fallback path box.
        config.userContentController.addUserScript(WKUserScript(
            source: "window.__bookbindNative = true;",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true))

        let web = BookbindDropWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 760),
                                      configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        // The same two answers the standalone window gives: the veil while files
        // are held over the page, and the real paths when they land.
        web.onDrag = { [weak self] on in self?.dragHighlight(on) }
        web.onFiles = { [weak self] urls in self?.dropped(urls) }

        // Over the page and out of the way of every click: see BookbindDropCatcher.
        let catcher = BookbindDropCatcher(frame: web.bounds)
        catcher.autoresizingMask = [.width, .height]
        catcher.onDrag = { [weak self] on in self?.dragHighlight(on) }
        catcher.onFiles = { [weak self] urls in self?.dropped(urls) }
        web.addSubview(catcher)

        return web
    }

    // MARK: - What the page asks for

    private func reply(_ id: Int, _ payload: [String: Any]) {
        guard ownedPage, let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.__bookbindReply(\(id), \(json))", completionHandler: nil)
    }

    // MARK: - What a drop means

    /// Says to the page "files are over you" (or have gone again), which is what
    /// draws and clears the veil.
    private func dragHighlight(_ on: Bool) {
        guard ownedPage else { return }
        web.evaluateJavaScript("window.bookbindDrag(\(on))", completionHandler: nil)
    }

    /// Hands the dropped paths to the page, which decides what each one is: a
    /// folder is a book folder, an audio file is a chapter, anything else is left
    /// alone.
    private func dropped(_ urls: [URL]) {
        guard ownedPage else { return }
        let paths = urls.map { $0.path }
        guard let data = try? JSONSerialization.data(withJSONObject: paths),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.bookbindDrop(\(json))", completionHandler: nil)
    }

    private func panel() -> NSOpenPanel {
        let p = NSOpenPanel()
        p.treatsFilePackagesAsDirectories = false
        p.canCreateDirectories = false
        p.resolvesAliases = true
        return p
    }

    private func pickFolder(_ id: Int) {
        let p = panel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.allowsMultipleSelection = false
        p.prompt = "Choose"
        p.message = "Pick the folder that holds the audio files."
        let session = self.endpoint
        attach(p) { answer in
            guard session == self.endpoint, self.ownedPage else { return }
            if answer == .OK, let u = p.url { self.reply(id, ["path": u.path]) }
            else { self.reply(id, ["cancelled": true]) }
        }
    }

    private func pickFiles(_ id: Int) {
        let p = panel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.allowsOtherFileTypes = true          // flac and opus are not in every type list
        p.allowedContentTypes = [.audio, .audiovisualContent]
        p.prompt = "Add"
        p.message = "Pick audio files. Hold ⌘ to add more, or ⇧ for a run of them."
        let session = self.endpoint
        attach(p) { answer in
            guard session == self.endpoint, self.ownedPage else { return }
            if answer == .OK { self.reply(id, ["paths": p.urls.map { $0.path }]) }
            else { self.reply(id, ["cancelled": true]) }
        }
    }

    /// A sheet belongs to a window. The web view is inside the sheet when the
    /// question is asked, so its window is the right one — with the key window as
    /// the fallback for the moment before the sheet has been laid out.
    private func attach(_ p: NSOpenPanel, _ then: @escaping (NSApplication.ModalResponse) -> Void) {
        if let window = web.window ?? NSApp.keyWindow {
            p.beginSheetModal(for: window, completionHandler: then)
        } else {
            then(p.runModal())
        }
    }

    private func reveal(_ id: Int, _ path: String?) {
        guard let path, FileManager.default.fileExists(atPath: path) else {
            reply(id, ["error": "that is not there any more"]); return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        reply(id, ["ok": true])
    }

    private var ownedPage: Bool {
        guard phase == .ready, process?.isRunning == true, let endpoint else { return false }
        return endpoint.allowsDocument(web.url)
    }
}

// MARK: - The bridge

extension BookbindEngine: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.webView === web, ownedPage, message.frameInfo.isMainFrame,
              let endpoint, endpoint.allowsDocument(message.frameInfo.request.url),
              endpoint.matchesOrigin(scheme: message.frameInfo.securityOrigin.protocol,
                                     host: message.frameInfo.securityOrigin.host,
                                     port: message.frameInfo.securityOrigin.port),
              let body = message.body as? [String: Any],
              let cmd = body["cmd"] as? String else { return }
        let id = body["id"] as? Int ?? 0
        let path = body["path"] as? String
        switch cmd {
        case "pickFolder": pickFolder(id)
        case "pickFiles": pickFiles(id)
        case "reveal": reveal(id, path)
        default: reply(id, ["error": "unknown command"])
        }
    }
}

// MARK: - Keeping the page here

extension BookbindEngine: WKNavigationDelegate, WKUIDelegate {
    /// Every load is a fresh page, and a fresh page has no skin on it.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if ownedPage { applySkin(storedTheme == .liquidGlass ? Self.glassSkin : "") }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if phase == .ready, process?.isRunning == true, let endpoint,
           action.targetFrame?.isMainFrame == true, endpoint.allowsDocument(action.request.url) {
            decisionHandler(.allow)
            return
        }
        // New-window requests are handled once here, not again in WKUIDelegate.
        if ownedPage, action.sourceFrame.isMainFrame, endpoint?.allowsDocument(action.sourceFrame.request.url) == true,
           action.navigationType == .linkActivated, let link = action.request.url,
           BookbindEndpoint.isExternalHTTPS(link) {
            NSWorkspace.shared.open(link)
        }
        decisionHandler(.cancel)
    }
}

// MARK: - Where the pieces are

private enum BookbindWhere {
    static let fm = FileManager.default

    /// The engine as it travels inside Housekeeping: `Contents/Resources/Bookbind`.
    static var bundled: String? {
        guard let resources = Bundle.main.resourceURL?.path else { return nil }
        let root = resources + "/Bookbind"
        return fm.fileExists(atPath: root + "/app.py") ? root : nil
    }

    static var logFile: String {
        let dir = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/Housekeeping/Bookbind")
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        return dir + "/Bookbind.log"
    }
}

// MARK: - The launch, off the main thread

struct BookbindEndpoint: Equatable, Sendable {
    let port: Int
    let secret: String
    init(port: Int, secret: String = UUID().uuidString + UUID().uuidString) {
        self.port = port; self.secret = secret
    }
    var origin: URL { URL(string: "http://127.0.0.1:\(port)/")! }
    var launchURL: URL { URL(string: origin.absoluteString + "#session=" + secret)! }
    var proof: String {
        SHA256.hash(data: Data(("Bookbind readiness:" + secret).utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
    func matchesOrigin(scheme: String?, host: String?, port: Int?) -> Bool {
        scheme == "http" && host == "127.0.0.1" && port == self.port
    }
    func allowsDocument(_ url: URL?) -> Bool {
        guard let url, matchesOrigin(scheme: url.scheme, host: url.host, port: url.port),
              url.user == nil, url.password == nil, url.query == nil, url.path == "/" else { return false }
        return url.fragment == nil || url == launchURL
    }
    static func isExternalHTTPS(_ url: URL) -> Bool {
        url.scheme == "https" && !(url.host ?? "").isEmpty && url.user == nil && url.password == nil
    }
    func accepts(_ body: Data, pid: Int32) -> Bool {
        struct Ready: Decodable { let pid: Int32; let proof: String }
        guard pid > 1, body.count <= 512,
              let response = try? JSONDecoder().decode(Ready.self, from: body) else { return false }
        return response.pid == pid && response.proof == proof
    }
}

private final class BookbindNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum BookbindLaunch {
    enum Outcome {
        case owned(Process, BookbindEndpoint, FileHandle?)
        case failed(String)
    }

    static func boot() async -> Outcome {
        guard let root = BookbindWhere.bundled else {
            return .failed("This copy of Housekeeping is missing its Bookbind engine. Reinstall a complete build; the separate Bookbind app will not be used.")
        }
        let bin = URL(fileURLWithPath: root).appendingPathComponent("bin")
        let exe = bin.appendingPathComponent("BookbindServer")
        guard FileManager.default.isExecutableFile(atPath: exe.path) else {
            return .failed("This copy is missing its bundled Bookbind server. No other installation was started.")
        }
        guard let endpoint = availableEndpoint() else {
            return .failed("The local Bookbind ports are in use. No other app was closed. Try Again when one is free.")
        }
        return await startChild(exe, arguments: [], endpoint: endpoint, log: openLog(),
                                path: bin.path + ":/usr/bin:/bin:/usr/sbin:/sbin")
    }

    // Only the specific child we launch can finish startup. Merely returning
    // JSON, our version number, or somebody else's PID is not ownership.
    static func startChild(_ executable: URL, arguments: [String], endpoint: BookbindEndpoint,
                           log: FileHandle?, path: String, timeout: TimeInterval = 30) async -> Outcome {
        let process = Process()
        let input = ProcessInfo.processInfo.environment
        var env: [String: String] = [:]
        for key in ["HOME", "TMPDIR", "LANG", "LC_CTYPE", "LC_ALL"] { env[key] = input[key] }
        env["PATH"] = path
        env["BOOKBIND_PORT"] = String(endpoint.port)
        env["BOOKBIND_SESSION"] = endpoint.secret
        env["BOOKBIND_PARENT"] = String(ProcessInfo.processInfo.processIdentifier)
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = log ?? FileHandle.nullDevice
        process.standardError = log ?? FileHandle.nullDevice
        do { try process.run() } catch {
            try? log?.close()
            return .failed("The Bookbind server could not start. Check the engine log.")
        }
        let until = ProcessInfo.processInfo.systemUptime + timeout
        while process.isRunning && ProcessInfo.processInfo.systemUptime < until {
            if await ready(endpoint, pid: process.processIdentifier), process.isRunning {
                return .owned(process, endpoint, log)
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        if process.isRunning { process.terminate() }
        try? log?.close()
        return .failed("Could not verify the Bookbind engine started by this copy. No files were queued. Check the log and reinstall a complete build if this repeats.")
    }

    private static func openLog() -> FileHandle? {
        let fd = open(BookbindWhere.logFile, O_WRONLY | O_NONBLOCK | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_nlink == 1, st.st_uid == getuid() else { close(fd); return nil }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    static func ready(_ endpoint: BookbindEndpoint, pid: Int32) async -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 0.6
        config.timeoutIntervalForResource = 1
        let session = URLSession(configuration: config, delegate: BookbindNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let url = endpoint.origin.appendingPathComponent("ready")
        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url == url, http.expectedContentLength <= 512 else { return false }
            var body = Data()
            for try await byte in bytes {
                guard body.count < 512 else { return false }
                body.append(byte)
            }
            return endpoint.accepts(body, pid: pid)
        } catch { return false }
    }

    // Probe for an available bind slot without sending any request to a service.
    // The later launch proof is still necessary because the slot is not reserved.
    static func availableEndpoint() -> BookbindEndpoint? {
        for port in (8765...8774).shuffled() {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { return nil }
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(port).bigEndian)
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")
            let result = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            close(fd)
            if result == 0 { return BookbindEndpoint(port: port) }
        }
        return nil
    }
}

// MARK: - Dropping files on the page

/// Takes files dropped on Bookbind's page.
///
/// A web page is deliberately never told where a dropped file lives, and the
/// engine cannot work without that: a dropped folder has to become the folder the
/// book is written into. So the drop is caught here and handed to the page as a
/// list of real paths. Only file URLs are registered, so dragging text into the
/// title field still reaches WebKit as it always did.
///
/// Two catchers, on purpose: this view sits above the page, and the web view's own
/// subclass answers too. WebKit keeps its drag destination on a private subview,
/// so which of the two AppKit asks first is not something this app decides -- and
/// a second call is harmless, because the page checks each path against its list
/// before adding it.
final class BookbindDropCatcher: NSView {
    var onFiles: (([URL]) -> Void)?
    var onDrag: ((Bool) -> Void)?
    private var inside = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    /// Clicks, scrolls and everything else belong to the page underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The dropped paths, minus any that have already gone.
    static func files(_ info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func entering(_ info: NSDraggingInfo) -> NSDragOperation {
        guard !Self.files(info).isEmpty else { return [] }
        if !inside { inside = true; onDrag?(true) }
        return .copy
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { entering(info) }
    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { entering(info) }

    override func draggingExited(_ info: NSDraggingInfo?) { left() }
    override func draggingEnded(_ info: NSDraggingInfo) { left() }

    override func prepareForDragOperation(_ info: NSDraggingInfo) -> Bool {
        !Self.files(info).isEmpty
    }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let urls = Self.files(info)
        left()
        guard !urls.isEmpty else { return false }
        onFiles?(urls)
        return true
    }

    private func left() {
        guard inside else { return }
        inside = false
        onDrag?(false)
    }
}

/// The same catcher, worn by the web view itself.
final class BookbindDropWebView: WKWebView {
    var onFiles: (([URL]) -> Void)?
    var onDrag: ((Bool) -> Void)?
    private var inside = false

    private func entering(_ info: NSDraggingInfo) -> NSDragOperation {
        guard !BookbindDropCatcher.files(info).isEmpty else { return super.draggingEntered(info) }
        if !inside { inside = true; onDrag?(true) }
        return .copy
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation { entering(info) }
    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation { entering(info) }

    override func draggingExited(_ info: NSDraggingInfo?) {
        if inside { inside = false; onDrag?(false) }
        super.draggingExited(info)
    }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let urls = BookbindDropCatcher.files(info)
        if inside { inside = false; onDrag?(false) }
        guard !urls.isEmpty else { return super.performDragOperation(info) }
        onFiles?(urls)
        return true
    }
}
