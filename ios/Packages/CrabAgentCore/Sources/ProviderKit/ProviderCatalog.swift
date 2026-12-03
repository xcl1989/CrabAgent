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
        public var id: String { type }

        enum CodingKeys: String, CodingKey {
            case type, variants, billing
            case displayName = "display_name"
            case baseUrl = "base_url"
            case authType = "auth_type"
            case iosStatus = "ios_status"
        }

        public func baseUrl(for variantID: String?) -> String {
            guard let variantID, let v = variants.first(where: { $0.id == variantID }) else { return baseUrl }
            return v.baseUrl
        }
    }

    public let version: Int
    public let providers: [Entry]

    public static let empty = ProviderCatalog(version: 1, providers: [])

    public static func load(from url: URL) throws -> ProviderCatalog {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ProviderCatalog.self, from: data)
    }

    public func entry(_ type: String) -> Entry? { providers.first { $0.type == type } }

    /// Entries a fresh install may configure. `retired` and `notVerified`
    /// are hidden until their gate passes (design §3.2).
    public var configurable: [Entry] {
        providers.filter { $0.iosStatus == .supported || $0.iosStatus == .gatewayRequired }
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

    public init(
        id: String = UUID().uuidString, displayName: String, catalogType: String, variantID: String? = nil,
        customBaseURL: String? = nil, defaultModel: String, enabled: Bool = true,
        revision: Int = 1, credentialRef: KeychainCredentials.CredentialRef? = nil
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
    }

    public func resolvedBaseURL(catalog: ProviderCatalog) -> String {
        customBaseURL ?? catalog.entry(catalogType)?.baseUrl(for: variantID) ?? ""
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
