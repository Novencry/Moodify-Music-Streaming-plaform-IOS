// Moodify iOS — AI text provider (mirrors Android ai/AiTextService)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Providers: ChatGPT (OpenAI), OpenRouter, Gemini (OpenAI-compat endpoint),
// CUSTOM (any OpenAI-compatible chat/completions, e.g. Groq
// https://api.groq.com/openai/v1 model openai/gpt-oss-120b).
// Uses: Prompt playlists, DJ intros, lyric translation, AI content filter.

import Foundation

@MainActor
public final class AIProviderService {
    public let settings: AppSettings

    public init(settings: AppSettings) { self.settings = settings }

    public var isConfigured: Bool {
        settings.aiProvider != .none && !effectiveEndpoint.isEmpty && !settings.aiApiKey.isEmpty
    }
    public var effectiveEndpoint: String {
        if !settings.aiEndpoint.isEmpty { return settings.aiEndpoint }
        return settings.aiProvider.defaultBaseURL
    }
    public var effectiveModel: String {
        if !settings.aiModel.isEmpty { return settings.aiModel }
        switch settings.aiProvider {
        case .gemini: return "gemini-2.0-flash"
        case .openAICompatible, .chatGPT: return "gpt-4o-mini"
        case .openRouter: return "openai/gpt-4o-mini"
        case .none: return ""
        }
    }

    public func complete(system: String? = nil, user: String, temperature: Double = 0.7,
                         maxTokens: Int = 800, timeoutSec: Double = 30) async throws -> String {
        guard isConfigured else { throw InnerTubeError.decoding("No AI provider configured") }
        var messages: [[String: String]] = []
        if let system { messages.append(["role": "system", "content": system]) }
        messages.append(["role": "user", "content": user])
        let urlStr = effectiveEndpoint.hasSuffix("/") ? effectiveEndpoint + "chat/completions" : effectiveEndpoint + "/chat/completions"
        guard let url = URL(string: urlStr) else { throw InnerTubeError.decoding("bad AI endpoint") }
        var req = URLRequest(url: url, timeoutInterval: timeoutSec)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(settings.aiApiKey)", forHTTPHeaderField: "Authorization")
        let body: [String: Any] = [
            "model": effectiveModel,
            "messages": messages,
            "temperature": temperature,
            "max_tokens": maxTokens,
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else {
            throw InnerTubeError.http(code, String(data: data.prefix(300), encoding: .utf8))
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first,
              let msg = first["message"] as? [String: Any],
              let content = msg["content"] as? String else {
            throw InnerTubeError.decoding("AI response shape unexpected")
        }
        return content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func validate() async -> Bool {
        do {
            let r = try await complete(user: "Reply with OK", temperature: 0, maxTokens: 5, timeoutSec: 15)
            return !r.isEmpty
        } catch { return false }
    }

    public func availableModels() async throws -> [String] {
        guard isConfigured else { return [] }
        let urlStr = effectiveEndpoint.hasSuffix("/") ? effectiveEndpoint + "models" : effectiveEndpoint + "/models"
        guard let url = URL(string: urlStr) else { return [] }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(settings.aiApiKey)", forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]] else { return [] }
        return arr.compactMap { $0["id"] as? String }
    }

    /// Line-for-line lyric translation (AiLyricsTranslator, temp 0.15).
    public func translateLyrics(lines: [String], targetLanguage: String) async throws -> [String] {
        let numbered = lines.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
        let prompt = """
        Translate each numbered lyric line to \(targetLanguage). Output ONLY a JSON array of strings, one per line, in order. Keep numbering out.
        Lines:
        \(numbered)
        """
        let out = try await complete(system: "You are a precise lyric translator. Output only JSON.", user: prompt, temperature: 0.15, maxTokens: 2000, timeoutSec: 45)
        let cleaned = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = cleaned.data(using: .utf8), let arr = try? JSONDecoder().decode([String].self, from: data), arr.count == lines.count {
            return arr
        }
        // Tolerant fallback: line-split
        let split = cleaned.components(separatedBy: .newlines).filter { !$0.isEmpty }
        return split.count == lines.count ? split : lines
    }
}
