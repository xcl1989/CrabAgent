import Foundation

/// Provider catalog loaded from `contracts/provider/catalog.json`.
///
/// The file is the shared contract with desktop (`core/provider_store.py`
/// remains the source of truth until iOS is validated; keep entries aligned
/// by re-exporting). No secrets live here.
public struct ProviderCatalog: Sendable, Codable, Equatable {
    public struct Entry: Sendable, Codable, Equatable, Identifiable {
        public struct Variant: Sendable, Codable, Equatable, Identifiable {
            public let id: String
            public let displayName: String
            public let baseUrl: String
            enum CodingKeys: String, CodingKey { case id, displayName = "display_name", baseUrl = "base_url" }
        }
        public enum AuthType: String, Sendable, Codable { case apiKey = "api_key", oauth }
        public enum Billing: String, Sendable, Codable { case usage, subscription }
        public enum iOSStatus: String, Sendable, Codable {
            case supported, gatewayRequired = "gateway_required", notVerified = "not_verified", retired
        }

        public let type: String
        public let displayName: String
        public let baseUrl: String
        public let variants: [Variant]
        public let authType: AuthType
        public let billing: Billing
        public let iosStatus: iOSStatus
        public let apiProtocol: String
        public let presetModels: [String]
        public let supportsVision: Bool
        public let supportsReasoningEffort: Bool
        public var id: String { type }

        enum CodingKeys: String, CodingKey {
            case type, variants, billing
            case displayName = "display_name"
            case baseUrl = "base_url"
            case authType = "auth_type"
            case iosStatus = "ios_status"
            case apiProtocol = "protocol"
            case presetModels = "preset_models"
            case supportsVision = "supports_vision"
            case supportsReasoningEffort = "supports_reasoning_effort"
        }

        public init(
            type: String, displayName: String, baseUrl: String, variants: [Variant] = [],
            authType: AuthType = .apiKey, billing: Billing = .usage, iosStatus: iOSStatus = .supported,
            apiProtocol: String = "openai_chat", presetModels: [String] = [],
            supportsVision: Bool = true, supportsReasoningEffort: Bool = false
        ) {
            self.type = type
            self.displayName = displayName
            self.baseUrl = baseUrl
            self.variants = variants
            self.authType = authType
            self.billing = billing
            self.iosStatus = iosStatus
            self.apiProtocol = apiProtocol
            self.presetModels = presetModels
            self.supportsVision = supportsVision
            self.supportsReasoningEffort = supportsReasoningEffort
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = try c.decode(String.self, forKey: .type)
            displayName = try c.decode(String.self, forKey: .displayName)
            baseUrl = try c.decode(String.self, forKey: .baseUrl)
            variants = try c.decodeIfPresent([Variant].self, forKey: .variants) ?? []
            authType = try c.decode(AuthType.self, forKey: .authType)
            billing = try c.decode(Billing.self, forKey: .billing)
            iosStatus = try c.decode(iOSStatus.self, forKey: .iosStatus)
            apiProtocol = try c.decodeIfPresent(String.self, forKey: .apiProtocol) ?? (type == "anthropic" ? "anthropic_messages" : "openai_chat")
            presetModels = try c.decodeIfPresent([String].self, forKey: .presetModels) ?? []
            supportsVision = try c.decodeIfPresent(Bool.self, forKey: .supportsVision) ?? true
            supportsReasoningEffort = try c.decodeIfPresent(Bool.self, forKey: .supportsReasoningEffort) ?? false
        }

        public var isAnthropic: Bool { apiProtocol == "anthropic_messages" }

        public func baseUrl(for variantID: String?) -> String {
            guard let variantID, let v = variants.first(where: { $0.id == variantID }) else { return baseUrl }
            return v.baseUrl
        }
    }

    public static let customOpenAIEntry = Entry(
        type: "custom", displayName: "自定义 OpenAI 兼容", baseUrl: "",
        variants: [], authType: .apiKey, billing: .usage, iosStatus: .gatewayRequired,
        apiProtocol: "openai_chat", presetModels: [], supportsVision: true, supportsReasoningEffort: false
    )

    public let version: Int
    public let providers: [Entry]

    public static let empty = ProviderCatalog(version: 1, providers: [])

    public static func load(from url: URL) throws -> ProviderCatalog {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ProviderCatalog.self, from: data)
    }

    public func entry(_ type: String) -> Entry? {
        if type == Self.customOpenAIEntry.type { return Self.customOpenAIEntry }
        return providers.first { $0.type == type }
    }

    /// Entries a fresh install may configure. `retired` and `notVerified`
    /// are hidden until their gate passes (design §3.2).
    public var configurable: [Entry] {
        providers.filter { $0.iosStatus == .supported || $0.iosStatus == .gatewayRequired } + [Self.customOpenAIEntry]
    }
}

/// A user-configured provider. Secrets are referenced, never stored.
public struct ProviderInstance: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public var displayName: String
    public let catalogType: String
    public var variantID: String?
    /// Only set when the user overrides the catalog base URL (gateway).
    public var customBaseURL: String?
    public var defaultModel: String
    public var enabled: Bool
    public var revision: Int
    public var credentialRef: KeychainCredentials.CredentialRef?
    /// Models discovered via `GET /models` or added by the user.
    public var availableModels: [String]
    /// Optional explicit reasoning effort override (`low` / `medium` / `high`).
    public var reasoningEffort: String?
    /// Optional context window limit override for local compression budget.
    public var contextLimit: Int?

    public init(
        id: String = UUID().uuidString, displayName: String, catalogType: String, variantID: String? = nil,
        customBaseURL: String? = nil, defaultModel: String, enabled: Bool = true,
        revision: Int = 1, credentialRef: KeychainCredentials.CredentialRef? = nil,
        availableModels: [String] = [], reasoningEffort: String? = nil, contextLimit: Int? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.catalogType = catalogType
        self.variantID = variantID
        self.customBaseURL = customBaseURL
        self.defaultModel = defaultModel
        self.enabled = enabled
        self.revision = revision
        self.credentialRef = credentialRef
        self.availableModels = availableModels
        self.reasoningEffort = reasoningEffort
        self.contextLimit = contextLimit
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, catalogType, variantID, customBaseURL, defaultModel, enabled, revision, credentialRef
        case availableModels, reasoningEffort, contextLimit
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        catalogType = try c.decode(String.self, forKey: .catalogType)
        variantID = try c.decodeIfPresent(String.self, forKey: .variantID)
        customBaseURL = try c.decodeIfPresent(String.self, forKey: .customBaseURL)
        defaultModel = try c.decode(String.self, forKey: .defaultModel)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        revision = try c.decode(Int.self, forKey: .revision)
        credentialRef = try c.decodeIfPresent(KeychainCredentials.CredentialRef.self, forKey: .credentialRef)
        availableModels = try c.decodeIfPresent([String].self, forKey: .availableModels) ?? []
        reasoningEffort = try c.decodeIfPresent(String.self, forKey: .reasoningEffort)
        contextLimit = try c.decodeIfPresent(Int.self, forKey: .contextLimit)
    }

    public func resolvedBaseURL(catalog: ProviderCatalog) -> String {
        if let custom = customBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            return custom
        }
        return catalog.entry(catalogType)?.baseUrl(for: variantID) ?? ""
    }

    /// Snapshot recorded on a run so later edits never rewrite it.
    public func snapshot(catalog: ProviderCatalog, modelID: String? = nil) -> WorkStore.ProviderSnapshot? {
        guard let entry = catalog.entry(catalogType) else { return nil }
        return WorkStore.ProviderSnapshot(
            instanceID: id, revision: revision, modelID: modelID ?? defaultModel,
            authChannel: entry.authType.rawValue, billingChannel: entry.billing.rawValue
        )
    }
}

import WorkStore
