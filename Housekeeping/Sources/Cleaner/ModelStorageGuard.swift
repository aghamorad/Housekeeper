// Housekeeping — Clean Up: the one class of thing it must never offer

import Foundation

/// Downloaded AI models are not junk, and Clean Up must never offer them.
///
/// A weight file looks like any other large file to a reader that only knows
/// names and sizes, so Clean Up grew a habit of sweeping model libraries — the
/// Hugging Face cache, the MLX registry, a Draw Things container — as "orphaned
/// leftovers" or "big & old files". Nothing on those shelves is discardable in
/// the sense the shelf promises: fetching it again costs hours, and on a
/// throttled connection may not happen at all.
///
/// The guard belongs here rather than in a list of protected paths because the
/// next runtime will put its weights somewhere nobody has thought of yet. It
/// answers one question — "is this a model library?" — and answers yes if the
/// place is a known model root, or if what is inside it is weights.
///
/// Models still have a home: the Local Models screen reads these same
/// directories and says what each model is for and whether it is necessary.
enum ModelStorageGuard {
    /// Places whose whole purpose is holding model weights, relative to home.
    /// Prefix-matched, so `~/.cache/huggingface/hub` is covered by the first
    /// entry and a sibling cache cannot slip past it.
    static let roots: [String] = [
        ".cache/huggingface",
        ".cache/mlx-vlm",
        ".cache/comfyui",
        ".cache/torch",
        ".mlx-lm",
        ".lmstudio",
        ".ollama",
        ".omlx",
        "Models",
        "Library/Application Support/ComfyUI",
        "Library/Containers/com.liuliu.draw-things"
    ]

    /// Exact rebuildable AI scratch paths — KV-caches, transfer chunks, stale
    /// download locks, daemon logs, and AI desktop Electron GPU/HTTP caches.
    /// Actual model weight directories (`.omlx/models`, `.cache/huggingface/hub`,
    /// `.ollama/models`, `.lmstudio/models`) are NEVER in this list.
    static let disposableAIJunkPrefixes: [String] = [
        ".omlx/cache",
        ".omlx/logs",
        ".omlx/downloads",
        ".cache/huggingface/hub/.locks",
        ".cache/huggingface/xet",
        ".cache/huggingface/datasets",
        ".ollama/logs",
        ".lmstudio/logs",
        ".lmstudio/cache",
        ".cache/triton",
        ".cache/torch/inductor",
        ".cache/torch/kernels",
        ".cache/mlx",
        ".hermes/cache/pnpm",
        ".hermes/cache/uv"
    ]

    /// Known AI desktop apps whose Electron/Chromium cache folders inside
    /// `Library/Application Support/<App>/` are strictly rebuildable scratch data.
    private static let aiDesktopCacheRoots: [String] = [
        "Claude", "ChatGPT", "Antigravity", "Cursor", "Jan", "LM Studio", "OpenCode"
    ]
    private static let disposableSubfolderNames: Set<String> = [
        "Cache", "Code Cache", "GPUCache", "DawnGraphiteCache",
        "DawnWebGPUCache", "CachedData", "Crashpad", "logs"
    ]

    /// True ONLY for proven rebuildable AI runtime caches, logs, stale locks,
    /// or aborted download fragments (never completed model weight files).
    static func isDisposableAIJunk(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> Bool {
        guard let relative = relativePath(url, home: home) else { return false }

        // Never treat a completed weight file as disposable junk.
        let ext = url.pathExtension.lowercased()
        if weightExtensions.contains(ext) { return false }

        // 1. Explicit rebuildable AI runtime cache/log/lock paths.
        if disposableAIJunkPrefixes.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
            return true
        }

        // 2. Explicit Chromium/Electron cache subfolders of AI desktop apps.
        for app in aiDesktopCacheRoots {
            let prefix = "Library/Application Support/\(app)/"
            if relative.hasPrefix(prefix) {
                let tail = String(relative.dropFirst(prefix.count))
                let firstSegment = tail.split(separator: "/").first.map(String.init) ?? ""
                if disposableSubfolderNames.contains(firstSegment) {
                    return true
                }
            }
        }

        // 3. Individual aborted/incomplete download fragment files inside AI roots
        //    (e.g. `*.incomplete`, `*-partial*`, `*.part`, `*.download`, `*.tmp`).
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if !exists || !isDir.boolValue {
            let name = url.lastPathComponent.lowercased()
            let inAIRoot = roots.contains(where: { relative.hasPrefix($0 + "/") }) || relative.hasPrefix(".omlx/")
            if inAIRoot && (
                name.hasSuffix(".incomplete")
                || name.hasSuffix(".part")
                || name.hasSuffix(".download")
                || name.hasSuffix(".tmp")
                || name.hasSuffix(".lock")
                || name.contains("-partial")
            ) {
                return true
            }
        }

        return false
    }

    /// Draw Things writes `*.ckpt-tensordata`; Hugging Face writes safetensors,
    /// gguf and npz; Core ML writes mlpackage. `bin` is only counted when the
    /// file is large, which `minimumWeightFileSize` enforces.
    static let weightExtensions: Set<String> = [
        "safetensors", "ckpt", "ckpt-tensordata", "ckpt-index", "gguf", "npz",
        "onnx", "mlmodel", "mlpackage", "pt", "pth", "bin", "msgpack", "h5", "tflite"
    ]

    /// A weight file is never a few kilobytes. This keeps a stray `.bin` inside
    /// an ordinary cache from being promoted to a model library.
    static let minimumWeightFileSize: Int64 = 8_000_000

    /// True when `url` is model storage.
    ///
    /// `deep` exists for speed: the path check is free, walking a tree is not,
    /// and everything worth walking is large. Callers pass `deep: size >= …`.
    static func isModelLibrary(
        _ url: URL,
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        deep: Bool = true
    ) -> Bool {
        if isDisposableAIJunk(url, home: home) {
            return false
        }
        if let relative = relativePath(url, home: home),
           roots.contains(where: { relative == $0 || relative.hasPrefix($0 + "/") }) {
            return true
        }
        guard deep else { return false }
        return containsWeights(url)
    }

    /// The path as it would be written from home, or nil when it is somewhere else.
    static func relativePath(_ url: URL, home: URL) -> String? {
        let homePath = home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(homePath + "/") else { return nil }
        return String(path.dropFirst(homePath.count + 1))
    }

    /// Whether any file under `url` is large enough and named enough like a model
    /// weight to be one. Bounded in both depth and entries: this runs during a
    /// scan and must not turn a sweep into a walk of the whole disk.
    static func containsWeights(_ url: URL, depthLimit: Int = 6, budget: Int = 4_000) -> Bool {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey, .isDirectoryKey
        ]
        guard let walk = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else { return false }

        let rootDepth = url.standardizedFileURL.pathComponents.count
        var remaining = budget

        while let entry = walk.nextObject() as? URL {
            remaining -= 1
            if remaining <= 0 { return false }
            if entry.standardizedFileURL.pathComponents.count - rootDepth > depthLimit {
                walk.skipDescendants()
                continue
            }
            guard weightExtensions.contains(entry.pathExtension.lowercased()) else { continue }
            guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let bytes = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
            if bytes >= minimumWeightFileSize { return true }
        }
        return false
    }
}
