import Foundation

// MARK: - Personal App V2 Models (`/api/workbench/v2/apps`)

public struct DesktopPersonalAppSummary: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
}

public struct PersonalAppField: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let type: String // "text" | "number" | "date" | "note"
    public let required: Bool

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = (try? c.decode(String.self, forKey: .label)) ?? id
        type = (try? c.decode(String.self, forKey: .type)) ?? "text"
        required = (try? c.decode(Bool.self, forKey: .required)) ?? false
    }

    enum CodingKeys: String, CodingKey { case id, label, type, required }
}

public struct PersonalAppTable: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let fields: [PersonalAppField]
}

public struct PersonalAppBlock: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let kind: String // "live" | "records" | "goal" | "jump" | "filter" | "note"
    public let ref: String
    public let index: Int?
    public let target: Double?
    public let text: String

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "note"
        ref = (try? c.decode(String.self, forKey: .ref)) ?? ""
        index = try? c.decode(Int.self, forKey: .index)
        target = try? c.decode(Double.self, forKey: .target)
        text = (try? c.decode(String.self, forKey: .text)) ?? ""
    }

    enum CodingKeys: String, CodingKey { case id, label, kind, ref, index, target, text }
}

public struct PersonalAppAction: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let kind: String // "task" | "calendar" | "report" | "push"
    public let table: String
    public let titleField: String
    public let fields: [String]
    public let dateField: String

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = (try? c.decode(String.self, forKey: .label)) ?? id
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "task"
        table = (try? c.decode(String.self, forKey: .table)) ?? ""
        titleField = (try? c.decode(String.self, forKey: .titleField)) ?? ""
        fields = (try? c.decode([String].self, forKey: .fields)) ?? []
        dateField = (try? c.decode(String.self, forKey: .dateField)) ?? ""
    }

    enum CodingKeys: String, CodingKey { case id, label, kind, table, titleField, fields, dateField }

    public var kindDisplayName: String {
        switch kind {
        case "task": return "跟进任务"
        case "calendar": return "日程提醒"
        case "report": return "报告草稿"
        case "push": return "手机推送"
        default: return kind
        }
    }

    public var systemImage: String {
        switch kind {
        case "task": return "checklist"
        case "calendar": return "calendar.badge.plus"
        case "report": return "doc.text"
        case "push": return "bell.badge"
        default: return "bolt.circle"
        }
    }
}

public struct PersonalAppPage: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let blocks: [PersonalAppBlock]
}

public struct PersonalAppSpec: Codable, Equatable, Hashable, Sendable {
    public let schemaVersion: Int
    public let title: String
    public let tables: [PersonalAppTable]
    public let pages: [PersonalAppPage]
    public let actions: [PersonalAppAction]

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 2
        title = (try? c.decode(String.self, forKey: .title)) ?? "个人应用"
        tables = (try? c.decode([PersonalAppTable].self, forKey: .tables)) ?? []
        pages = (try? c.decode([PersonalAppPage].self, forKey: .pages)) ?? []
        actions = (try? c.decode([PersonalAppAction].self, forKey: .actions)) ?? []
    }

    enum CodingKeys: String, CodingKey { case schemaVersion, title, tables, pages, actions }
}

public struct PersonalAppRow: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let values: [String: String]
    public let archived: Bool

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        values = (try? c.decode([String: String].self, forKey: .values)) ?? [:]
        archived = (try? c.decode(Bool.self, forKey: .archived)) ?? false
    }

    enum CodingKeys: String, CodingKey { case id, values, archived }
}

public struct PersonalAppSource: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let revision: Int
}

public struct DesktopPersonalAppDocument: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let revision: Int
    public let dataRevision: Int
    public let source: PersonalAppSource?
    public let spec: PersonalAppSpec
    public let rows: [String: [PersonalAppRow]]

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        revision = (try? c.decode(Int.self, forKey: .revision)) ?? 1
        dataRevision = (try? c.decode(Int.self, forKey: .dataRevision)) ?? 0
        source = try? c.decode(PersonalAppSource.self, forKey: .source)
        spec = try c.decode(PersonalAppSpec.self, forKey: .spec)
        rows = (try? c.decode([String: [PersonalAppRow]].self, forKey: .rows)) ?? [:]
    }

    enum CodingKeys: String, CodingKey { case id, revision, dataRevision, source, spec, rows }

    public func table(id tableID: String) -> PersonalAppTable? {
        spec.tables.first(where: { $0.id == tableID })
    }

    public func actions(forTable tableID: String) -> [PersonalAppAction] {
        spec.actions.filter { $0.table == tableID }
    }

    public func activeRows(forTable tableID: String) -> [PersonalAppRow] {
        (rows[tableID] ?? []).filter { !$0.archived }
    }
}

public struct PersonalActionPreview: Codable, Equatable, Sendable, Identifiable {
    public let kind: String
    public let title: String
    public let body: String
    public let date: String
    public let scope: String
    public let token: String

    public var id: String { token }
}

public struct PersonalActionReceipt: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let actionId: String
    public let rowId: String
    public let at: String
    public let resultId: String
    public let status: String

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        actionId = (try? c.decode(String.self, forKey: .actionId)) ?? ""
        rowId = (try? c.decode(String.self, forKey: .rowId)) ?? ""
        at = (try? c.decode(String.self, forKey: .at)) ?? ""
        resultId = (try? c.decode(String.self, forKey: .resultId)) ?? ""
        status = (try? c.decode(String.self, forKey: .status)) ?? ""
    }

    enum CodingKeys: String, CodingKey { case id, kind, actionId, rowId, at, resultId, status }
}

// MARK: - DesktopLink Personal Apps API

extension DesktopLink {
    /// List user's personal applications (`GET /api/workbench/v2/apps`).
    public func fetchPersonalApps() async throws -> [DesktopPersonalAppSummary] {
        let (data, status) = try await sendGETWithFailover(path: "/api/workbench/v2/apps", timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([DesktopPersonalAppSummary].self, from: data)
    }

    /// Read full spec and rows of one personal app (`GET /api/workbench/v2/apps/{id}`).
    public func fetchPersonalApp(id: String) async throws -> DesktopPersonalAppDocument {
        let (data, status) = try await sendGETWithFailover(
            path: "/api/workbench/v2/apps/\(percentEncode(id))", timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopPersonalAppDocument.self, from: data)
    }

    /// Insert or update a single record row (`POST /api/workbench/v2/apps/row`).
    public func savePersonalAppRow(
        appID: String,
        revision: Int,
        dataRevision: Int,
        table: String,
        rowID: String = "",
        values: [String: String],
        archived: Bool = false
    ) async throws -> DesktopPersonalAppDocument {
        struct Body: Encodable {
            let id: String
            let revision: Int
            let dataRevision: Int
            let table: String
            let rowId: String
            let values: [String: String]
            let archived: Bool
        }
        let body = try JSONEncoder().encode(Body(
            id: appID,
            revision: revision,
            dataRevision: dataRevision,
            table: table,
            rowId: rowID,
            values: values,
            archived: archived
        ))
        let (data, status) = try await sendWithFailover(
            path: "/api/workbench/v2/apps/row", method: "POST", body: body, timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(DesktopPersonalAppDocument.self, from: data)
    }

    /// Preview a controlled action on a selected record (`POST /api/workbench/v2/apps/actions/preview`).
    public func previewPersonalAppAction(
        appID: String,
        revision: Int,
        dataRevision: Int,
        actionID: String,
        rowID: String,
        date: String = ""
    ) async throws -> PersonalActionPreview {
        struct Body: Encodable {
            let id: String
            let revision: Int
            let dataRevision: Int
            let actionId: String
            let rowId: String
            let date: String
        }
        let body = try JSONEncoder().encode(Body(
            id: appID,
            revision: revision,
            dataRevision: dataRevision,
            actionId: actionID,
            rowId: rowID,
            date: date
        ))
        let (data, status) = try await sendWithFailover(
            path: "/api/workbench/v2/apps/actions/preview", method: "POST", body: body, timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(PersonalActionPreview.self, from: data)
    }

    /// Approve or reject a previously previewed controlled action (`POST /api/workbench/v2/apps/actions/decide`).
    public func decidePersonalAppAction(token: String, approve: Bool) async throws -> PersonalActionReceipt {
        struct Body: Encodable {
            let token: String
            let approve: Bool
        }
        let body = try JSONEncoder().encode(Body(token: token, approve: approve))
        let (data, status) = try await sendWithFailover(
            path: "/api/workbench/v2/apps/actions/decide", method: "POST", body: body, timeout: 20
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(PersonalActionReceipt.self, from: data)
    }

    /// Fetch recent controlled-action execution history (`GET /api/workbench/v2/apps/{id}/actions`).
    public func fetchPersonalAppActionHistory(appID: String) async throws -> [PersonalActionReceipt] {
        let (data, status) = try await sendGETWithFailover(
            path: "/api/workbench/v2/apps/\(percentEncode(appID))/actions", timeout: 15
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode([PersonalActionReceipt].self, from: data)
    }

    /// Fetch the live workbench source app definition (`GET /api/workbench`) matching `appID`.
    public func fetchWorkbenchLiveApp(id appID: String) async throws -> WorkbenchLiveApp {
        let (data, status) = try await sendGETWithFailover(path: "/api/workbench", timeout: 15)
        guard status == 200 else { throw mapFailure(status, data) }
        let all = try decode([WorkbenchLiveApp].self, from: data)
        guard let found = all.first(where: { $0.id == appID && $0.kind == "live" }) else {
            throw DesktopLinkError.http(404, "绑定的实时数据源应用不存在或无权访问")
        }
        return found
    }

    /// Fetch cached or fresh snapshot for a live workbench source (`POST /api/workbench/{id}/refresh`).
    public func refreshWorkbenchSnapshot(
        appID: String,
        revision: Int,
        force: Bool = false
    ) async throws -> WorkbenchLiveSnapshot {
        let path = "/api/workbench/\(percentEncode(appID))/refresh?force=\(force ? "true" : "false")&revision=\(revision)"
        let (data, status) = try await sendWithFailover(
            path: path, method: "POST", body: Data("{}".utf8), timeout: 45
        )
        guard status == 200 else { throw mapFailure(status, data) }
        return try decode(WorkbenchLiveSnapshot.self, from: data)
    }
}

// MARK: - Live Workbench Source & Snapshot Models (`/api/workbench`, `/api/workbench/{id}/refresh`)

public struct WorkbenchLiveBinding: Codable, Equatable, Sendable {
    public let source: String
    public let kind: String // "bar" | "count" | "table" | "metric" | "trend" | "rank" | "projects"
    public let op: String?
    public let other: String?
    public let group: String?
    public let caption: String?
    public let field: String?

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = (try? c.decode(String.self, forKey: .source)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "table"
        op = try? c.decode(String.self, forKey: .op)
        other = try? c.decode(String.self, forKey: .other)
        group = try? c.decode(String.self, forKey: .group)
        caption = try? c.decode(String.self, forKey: .caption)
        field = try? c.decode(String.self, forKey: .field)
    }

    enum CodingKeys: String, CodingKey { case source, kind, op, other, group, caption, field }

    public var isPercentMetric: Bool {
        if op == "ratio" { return true }
        let cap = caption ?? ""
        return cap.contains("同比") || cap.contains("环比") || cap.contains("%") || cap.contains("％") || cap.contains("率")
    }
}

public struct WorkbenchLiveApp: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let kind: String
    public let title: String
    public let revision: Int
    public let refreshSeconds: Int
    public let bindings: [WorkbenchLiveBinding]

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        revision = (try? c.decode(Int.self, forKey: .revision)) ?? 1
        refreshSeconds = (try? c.decode(Int.self, forKey: .refreshSeconds)) ?? 300
        bindings = (try? c.decode([WorkbenchLiveBinding].self, forKey: .bindings)) ?? []
    }

    enum CodingKeys: String, CodingKey { case id, kind, title, revision, refreshSeconds, bindings }
}

public struct WorkbenchMeasurePoint: Equatable, Sendable, Identifiable {
    public let label: String
    public let rawValue: String?
    public let numericValue: Double?
    public var id: String { label }
}

public struct WorkbenchMeasureResult: Decodable, Equatable, Sendable {
    public let value: String?
    public let numericValue: Double?
    public let points: [WorkbenchMeasurePoint]
    public let matched: Int
    public let skipped: Int

    enum CodingKeys: String, CodingKey { case value, points, matched, skipped }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .value) {
            value = s
            numericValue = Double(s.replacingOccurrences(of: ",", with: ""))
        } else if let n = try? c.decode(Double.self, forKey: .value) {
            numericValue = n.isFinite ? n : nil
            value = n.isFinite ? String(n) : nil
        } else {
            value = nil
            numericValue = nil
        }
        matched = (try? c.decode(Int.self, forKey: .matched)) ?? 0
        skipped = (try? c.decode(Int.self, forKey: .skipped)) ?? 0

        var parsedPoints: [WorkbenchMeasurePoint] = []
        if var arr = try? c.nestedUnkeyedContainer(forKey: .points) {
            while !arr.isAtEnd {
                if var pair = try? arr.nestedUnkeyedContainer() {
                    let lbl = (try? pair.decode(String.self)) ?? ""
                    var rawVal: String?
                    var numVal: Double?
                    if let s = try? pair.decode(String.self) {
                        rawVal = s
                        numVal = Double(s.replacingOccurrences(of: ",", with: ""))
                    } else if let d = try? pair.decode(Double.self) {
                        numVal = d.isFinite ? d : nil
                        rawVal = d.isFinite ? String(d) : nil
                    } else {
                        _ = try? pair.decodeNil()
                    }
                    if !lbl.isEmpty {
                        parsedPoints.append(WorkbenchMeasurePoint(label: lbl, rawValue: rawVal, numericValue: numVal))
                    }
                } else {
                    break
                }
            }
        }
        points = parsedPoints
    }
}

public struct WorkbenchGroupPair: Equatable, Sendable, Identifiable {
    public let label: String
    public let count: Double
    public var id: String { label }
}

public struct WorkbenchLiveDataset: Decodable, Equatable, Sendable {
    public let label: String
    public let columns: [String]
    public let total: Int
    public let sampleSize: Int
    public let measures: [String: WorkbenchMeasureResult]
    public let groups: [String: [WorkbenchGroupPair]]
    public let rows: [[String: String]]

    enum CodingKeys: String, CodingKey {
        case label, columns, total, sampleSize, measures, groups, rows
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = (try? c.decode(String.self, forKey: .label)) ?? ""
        columns = (try? c.decode([String].self, forKey: .columns)) ?? []
        total = (try? c.decode(Int.self, forKey: .total)) ?? 0
        sampleSize = (try? c.decode(Int.self, forKey: .sampleSize)) ?? 0
        measures = (try? c.decode([String: WorkbenchMeasureResult].self, forKey: .measures)) ?? [:]

        // Decode `groups: { field: [[label, count], ...] }`
        var decodedGroups: [String: [WorkbenchGroupPair]] = [:]
        if let groupContainer = try? c.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: .groups) {
            for key in groupContainer.allKeys {
                var pairs: [WorkbenchGroupPair] = []
                if var arr = try? groupContainer.nestedUnkeyedContainer(forKey: key) {
                    while !arr.isAtEnd {
                        if var pair = try? arr.nestedUnkeyedContainer() {
                            let lbl = (try? pair.decode(String.self)) ?? ""
                            let cnt = (try? pair.decode(Double.self)) ?? 0
                            if !lbl.isEmpty {
                                pairs.append(WorkbenchGroupPair(label: lbl, count: cnt))
                            }
                        } else {
                            break
                        }
                    }
                }
                decodedGroups[key.stringValue] = pairs
            }
        }
        groups = decodedGroups

        // Decode `rows: [{ col: primitive }]` as stringified display values
        var decodedRows: [[String: String]] = []
        if var rowsArr = try? c.nestedUnkeyedContainer(forKey: .rows) {
            while !rowsArr.isAtEnd {
                if let rowObj = try? rowsArr.nestedContainer(keyedBy: DynamicCodingKey.self) {
                    var rowMap: [String: String] = [:]
                    for k in rowObj.allKeys {
                        if let s = try? rowObj.decode(String.self, forKey: k) {
                            rowMap[k.stringValue] = s
                        } else if let b = try? rowObj.decode(Bool.self, forKey: k) {
                            rowMap[k.stringValue] = b ? "是" : "否"
                        } else if let n = try? rowObj.decode(Double.self, forKey: k) {
                            rowMap[k.stringValue] = n.rounded() == n && abs(n) < 1e15
                                ? String(Int64(n)) : String(n)
                        }
                    }
                    decodedRows.append(rowMap)
                } else {
                    break
                }
            }
        }
        rows = decodedRows
    }
}

public struct WorkbenchLiveSnapshot: Decodable, Equatable, Sendable {
    public let dataRevision: Int
    public let updatedAt: String
    public let content: [String: WorkbenchLiveDataset]
    public let stale: Bool
    public let cached: Bool

    enum CodingKeys: String, CodingKey {
        case dataRevision, updatedAt, content, stale, cached
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dataRevision = (try? c.decode(Int.self, forKey: .dataRevision)) ?? 0
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        content = (try? c.decode([String: WorkbenchLiveDataset].self, forKey: .content)) ?? [:]
        stale = (try? c.decode(Bool.self, forKey: .stale)) ?? false
        cached = (try? c.decode(Bool.self, forKey: .cached)) ?? false
    }
}

private struct DynamicCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { self.stringValue = String(intValue); self.intValue = intValue }
}
