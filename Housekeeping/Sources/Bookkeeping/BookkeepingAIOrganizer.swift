import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

struct BookkeepingAISuggestion: Codable {
    let title: String
    let parentFolder: String
    let subFolder: String
    let reason: String?
}

/// Optional AI layer that renames messy titles and improves 2-level shelf placement.
/// Only sends `domain`, `title`, and `originalFolders` — never cookies, tokens, or page contents.
enum BookkeepingAIOrganizer {

    static var isAppleFoundationAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    static func organizeBatch(
        _ items: [BookmarkItem],
        brain: BookkeepingBrainKind,
        modelName: String,
        endpointURL: String,
        apiKey: String
    ) async -> [UUID: BookkeepingAISuggestion] {
        guard brain.usesAI, !items.isEmpty else { return [:] }
        var results: [UUID: BookkeepingAISuggestion] = [:]

        for item in items {
            if Task.isCancelled { break }
            let prompt = buildPrompt(for: item)
            let rawResponse: String?
            switch brain {
            case .rulesOnly:
                rawResponse = nil
            case .appleFoundation:
                rawResponse = await callAppleFoundation(prompt: prompt)
            case .localOllama:
                rawResponse = await callOpenAICompatible(
                    endpoint: "http://127.0.0.1:11434/v1/chat/completions",
                    model: modelName.isEmpty ? "llama3.2" : modelName,
                    apiKey: "",
                    prompt: prompt
                )
            case .localOMLX:
                rawResponse = await callOpenAICompatible(
                    endpoint: "http://127.0.0.1:8000/v1/chat/completions",
                    model: modelName,
                    apiKey: "",
                    prompt: prompt
                )
            case .customAPI:
                let cleaned = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
                rawResponse = cleaned.isEmpty ? nil : await callOpenAICompatible(
                    endpoint: cleaned,
                    model: modelName,
                    apiKey: apiKey,
                    prompt: prompt
                )
            }
            if let rawResponse, let suggestion = parseSuggestion(rawResponse) {
                results[item.id] = suggestion
            }
        }
        return results
    }

    private static func buildPrompt(for item: BookmarkItem) -> String {
        let allowedParents = BookkeepingEngine.parentOrder.joined(separator: ", ")
        return """
        You are a calm, plain-English librarian organizing bookmarks into clean 2-level bookkeeping shelves.
        Never use emojis. Preserve Persian titles in clean Persian.
        Choose parentFolder ONLY from: [\(allowedParents)].
        Choose a short, clear subFolder (2-4 words, or "" for Bookmarklets/Needs Review).
        Return ONLY valid JSON with keys: title, parentFolder, subFolder, reason.

        Current title: \(item.title)
        Domain: \(item.domain)
        Original folders: \(item.originalFolders.joined(separator: " | "))
        Current shelf: \(item.shelfPath)
        """
    }

    private static func callAppleFoundation(prompt: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return nil }
            let session = LanguageModelSession()
            guard let response = try? await session.respond(to: prompt) else { return nil }
            return response.content
        }
        #endif
        return nil
    }

    private static func callOpenAICompatible(
        endpoint: String,
        model: String,
        apiKey: String,
        prompt: String
    ) async -> String? {
        guard let url = URL(string: endpoint) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": "Reply with valid JSON only. Never use emojis."],
                ["role": "user", "content": prompt]
            ]
        ]
        guard let encoded = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        request.httpBody = encoded

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String
        else { return nil }
        return content
    }

    static func parseSuggestion(_ text: String) -> BookkeepingAISuggestion? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end
        else { return nil }
        let jsonSlice = String(text[start...end])
        guard let data = jsonSlice.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(BookkeepingAISuggestion.self, from: data)
        else { return nil }
        let cleanTitle = BookkeepingEngine.stripEmoji(decoded.title).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanParent = BookkeepingEngine.stripEmoji(decoded.parentFolder).trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSub = BookkeepingEngine.stripEmoji(decoded.subFolder).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty, BookkeepingEngine.parentOrder.contains(cleanParent) else { return nil }
        return BookkeepingAISuggestion(
            title: cleanTitle,
            parentFolder: cleanParent,
            subFolder: cleanSub,
            reason: decoded.reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}
