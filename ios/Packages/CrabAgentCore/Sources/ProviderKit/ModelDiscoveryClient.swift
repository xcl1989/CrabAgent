import Foundation

/// Discovers available models via `GET {baseURL}/models` and performs a minimal
/// 1-token connectivity probe (upgrade design Phase 1.5).
public struct ModelDiscoveryClient: @unchecked Sendable {
    public enum ProbeResult: Equatable, Sendable {
        case ok(latencyMs: Int)
        case failed(ProviderError)
    }

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.httpCookieStorage = nil
            cfg.urlCache = nil
            cfg.timeoutIntervalForRequest = 15
            self.session = URLSession(configuration: cfg)
        }
    }

    /// Fetch model identifiers advertised by the provider.
    public func fetchModels(
        baseURL: URL, apiKey: String, isAnthropic: Bool = false, extraHeaders: [String: String] = [:]
    ) async throws -> [String] {
        var url = baseURL
        if !url.path.hasSuffix("/models") { url.append(path: "models") }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        if isAnthropic {
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue(AnthropicAdapter.apiVersion, forHTTPHeaderField: "anthropic-version")
        } else {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200...299).contains(http.statusCode) else {
            let headers = Dictionary(uniqueKeysWithValues: http.allHeaderFields.map { ("\($0.key as? String ?? "")", "\($0.value)") })
            throw ChatCompletionsAdapter.mapHTTPError(status: http.statusCode, body: data, headers: headers)
        }
        return Self.parseModelIDs(from: data)
    }

    /// Minimal non-streaming probe to validate baseURL, API key, and model id.
    public func probe(
        baseURL: URL, apiKey: String, model: String, isAnthropic: Bool = false, extraHeaders: [String: String] = [:]
    ) async -> ProbeResult {
        let start = Date()
        do {
            let req = TextCompletionRequest(systemPrompt: "Reply with ok.", userPrompt: "ping", maxTokens: 4)
            let cfg = HTTPTextTransport.Config(baseURL: baseURL, apiKey: apiKey, model: model, extraHeaders: extraHeaders, timeout: 15)
            if isAnthropic {
                _ = try await AnthropicTextTransport(config: cfg, session: session).complete(req)
            } else {
                _ = try await HTTPTextTransport(config: cfg, session: session).complete(req)
            }
            let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
            return .ok(latencyMs: ms)
        } catch let error as ProviderError {
            return .failed(error)
        } catch {
            return .failed(ProviderError(category: .network, hint: error.localizedDescription))
        }
    }

    public static func parseModelIDs(from data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        let items = (json["data"] as? [[String: Any]]) ?? (json["models"] as? [[String: Any]]) ?? []
        var ids = Set<String>()
        for item in items {
            if let id = item["id"] as? String, !id.isEmpty {
                ids.insert(id)
            }
        }
        return ids.sorted()
    }
}
