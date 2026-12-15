import Foundation
import ProviderKit
import WorkStore

// MARK: - On-Demand Contacts (local search, bounded output)

public struct ContactMatch: Equatable, Sendable, Identifiable {
    public let id: String
    public let fullName: String
    public let organization: String?
    public let phones: [String]
    public let emails: [String]
    public let birthday: String?

    public init(
        id: String,
        fullName: String,
        organization: String? = nil,
        phones: [String] = [],
        emails: [String] = [],
        birthday: String? = nil
    ) {
        self.id = id
        self.fullName = fullName
        self.organization = organization
        self.phones = phones
        self.emails = emails
        self.birthday = birthday
    }
}

/// Strictly on-demand, query-scoped lookup. Implementations must never trigger
/// a system TCC prompt from the model path and never dump the full address book.
@MainActor
public protocol ContactSearching: Sendable {
    var isAuthorizedForContacts: Bool { get }
    func searchContacts(query: String, limit: Int) async throws -> [ContactMatch]
}

// MARK: - One-Shot Location (WhenInUse)

public struct LocationSnapshot: Equatable, Sendable {
    public let city: String?
    public let subLocality: String?
    public let administrativeArea: String?
    public let country: String?
    public let latitude: Double
    public let longitude: Double
    public let timestamp: Date

    public init(
        city: String? = nil,
        subLocality: String? = nil,
        administrativeArea: String? = nil,
        country: String? = nil,
        latitude: Double,
        longitude: Double,
        timestamp: Date = Date()
    ) {
        self.city = city
        self.subLocality = subLocality
        self.administrativeArea = administrativeArea
        self.country = country
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
    }

    /// Compact human-readable label (e.g. "上海市 浦东新区" or "北京市 朝阳区").
    public var displayLabel: String {
        var parts: [String] = []
        if let area = administrativeArea, !area.isEmpty {
            parts.append(area)
        }
        if let city, !city.isEmpty, city != administrativeArea {
            parts.append(city)
        }
        if let sub = subLocality, !sub.isEmpty, !parts.contains(sub) {
            parts.append(sub)
        }
        if parts.isEmpty, let country, !country.isEmpty {
            parts.append(country)
        }
        if parts.isEmpty {
            return String(format: "%.3f, %.3f", latitude, longitude)
        }
        return parts.joined(separator: " ")
    }
}

/// One-shot foreground location provider. Implementations must never trigger a
/// system permission alert from the model path.
@MainActor
public protocol LocationProviding: Sendable {
    var isAuthorizedForLocation: Bool { get }
    var cachedDisplayLabel: String? { get }
    func currentLocation() async throws -> LocationSnapshot
}

// MARK: - ToolRegistry Extensions

extension ToolRegistry {
    public static func searchContactsTool(provider: any ContactSearching) -> Definition {
        Definition(
            name: "search_contacts",
            description: "按姓名、公司或关键词在用户 iPhone 通讯录中局部搜索联系人（最多返回 5 条，用于查电话、邮箱、公司或生日）。不会导出全部通讯录。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string"), "description": .string("联系人姓名、昵称或公司关键词")]),
                    "limit": .object(["type": .string("integer"), "description": .string("最多返回条数 1–5，默认 5")]),
                ]),
                "required": .array([.string("query")]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: false,
            validateArguments: { arguments in
                guard let q = arguments["query"]?.anyValue as? String,
                      !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return "请提供联系人姓名或关键词。"
                }
                return nil
            }
        ) { arguments in
            guard let raw = arguments["query"]?.anyValue as? String else {
                return ToolReceipt(ok: false, output: "", error: "请提供联系人姓名或关键词。")
            }
            let query = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else {
                return ToolReceipt(ok: false, output: "", error: "请提供联系人姓名或关键词。")
            }
            let limit = min(5, max(1, (arguments["limit"]?.anyValue as? Int) ?? 5))
            do {
                let matches = try await provider.searchContacts(query: query, limit: limit)
                if matches.isEmpty {
                    return ToolReceipt(ok: true, output: "通讯录中未找到与「\(query)」匹配的联系人。")
                }
                let lines = matches.map { m -> String in
                    var parts = [m.fullName]
                    if let org = m.organization, !org.isEmpty { parts.append("公司：\(org)") }
                    if !m.phones.isEmpty { parts.append("电话：\(m.phones.prefix(2).joined(separator: " / "))") }
                    if !m.emails.isEmpty { parts.append("邮箱：\(m.emails.prefix(2).joined(separator: " / "))") }
                    if let bday = m.birthday, !bday.isEmpty { parts.append("生日：\(bday)") }
                    return "- " + parts.joined(separator: " | ")
                }
                return ToolReceipt(ok: true, output: lines.joined(separator: "\n"))
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }

    public static func currentLocationTool(provider: any LocationProviding) -> Definition {
        Definition(
            name: "get_current_location",
            description: "单次获取用户当前所在城市与粗略位置（用于天气查询、周边建议或通勤估算）。仅在用户已在设置中开启定位授权时可用。",
            parameters: .object([
                "type": .string("object"),
                "properties": .object([:]),
                "additionalProperties": .bool(false),
            ]),
            requiresApproval: false
        ) { _ in
            do {
                let loc = try await provider.currentLocation()
                let coords = String(format: "%.3f, %.3f", loc.latitude, loc.longitude)
                return ToolReceipt(ok: true, output: "当前位置：\(loc.displayLabel)（约 \(coords)）")
            } catch {
                return ToolReceipt(ok: false, output: "", error: error.localizedDescription)
            }
        }
    }
}
