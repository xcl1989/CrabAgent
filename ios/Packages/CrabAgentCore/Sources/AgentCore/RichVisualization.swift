import Foundation

// MARK: - Shared Primitive Value

/// JSON primitive allowed inside `crab-chart` and `crab-table` data rows.
public enum VisualizationValue: Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    public var stringValue: String? {
        switch self {
        case .string(let s): return s
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 {
                return String(Int64(n))
            }
            return String(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s):
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "%", with: "")
            guard let v = Double(cleaned), v.isFinite else { return nil }
            return v
        default: return nil
        }
    }

    static func decode(from raw: Any) -> VisualizationValue? {
        if raw is NSNull { return .null }
        // Check NSNumber boolean before numeric (CFBoolean bridges to NSNumber).
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return .bool(num.boolValue)
            }
            let d = num.doubleValue
            guard d.isFinite else { return nil }
            return .number(d)
        }
        if let s = raw as? String {
            return .string(s)
        }
        return nil
    }
}

// MARK: - crab-chart

public struct CrabChartSpec: Equatable, Sendable {
    public enum ChartType: String, Equatable, Sendable, CaseIterable {
        case bar, line, area, pie, scatter, composed, radar, funnel, treemap
    }

    public enum Layout: String, Equatable, Sendable {
        case vertical, horizontal
    }

    public struct AxisX: Equatable, Sendable {
        public let field: String
        public let label: String?
        public let type: String? // "category" | "number"
    }

    public struct AxisY: Equatable, Sendable {
        public let label: String?
        public let rightLabel: String?
        public let unit: String?
        public let rightUnit: String?
        public let decimals: Int?
    }

    public struct Series: Equatable, Sendable, Identifiable {
        public let field: String
        public let name: String
        public let color: String?
        public let unit: String?
        public let decimals: Int?
        public let type: String? // "bar" | "line" | "area"
        public let yAxis: String? // "left" | "right"
        public let stackId: String?

        public var id: String { field }
    }

    public struct ReferenceLine: Equatable, Sendable, Identifiable {
        public let value: Double
        public let label: String?
        public let color: String?
        public let yAxis: String?

        public var id: String { "\(value)-\(label ?? "")" }
    }

    public let type: ChartType
    public let title: String?
    public let description: String?
    public let layout: Layout
    public let stacked: Bool
    public let donut: Bool
    public let x: AxisX?
    public let y: AxisY?
    public let series: [Series]
    public let referenceLines: [ReferenceLine]
    public let data: [[String: VisualizationValue]]
    public let emptyMessage: String?

    public static func parse(_ source: String) -> Result<CrabChartSpec, VisualizationParseError> {
        guard let data = source.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalidJSON)
        }
        guard (raw["version"] as? Int) == 1 else {
            return .failure(.unsupportedVersion)
        }
        guard let typeStr = raw["type"] as? String,
              let chartType = ChartType(rawValue: typeStr.lowercased()) else {
            return .failure(.invalidField("不支持的图表类型"))
        }
        guard let rawSeries = raw["series"] as? [Any], !rawSeries.isEmpty, rawSeries.count <= 20 else {
            return .failure(.invalidField("series 必须包含 1-20 个系列"))
        }
        guard let rawData = raw["data"] as? [Any], rawData.count <= 200 else {
            return .failure(.invalidField("data 必须包含 0-200 行数据"))
        }
        let emptyMessage = cleanText(raw["emptyMessage"], maxLen: 160)
        if rawData.isEmpty && emptyMessage == nil {
            return .failure(.invalidField("data 不能为空"))
        }

        // Parse series (supports both object format and legacy string-array format).
        var parsedSeries: [Series] = []
        for (idx, entry) in rawSeries.enumerated() {
            if let field = entry as? String {
                let trimmed = field.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return .failure(.invalidField("series[\(idx)] 无效")) }
                parsedSeries.append(Series(
                    field: trimmed, name: trimmed, color: nil, unit: nil,
                    decimals: nil, type: nil, yAxis: nil, stackId: nil
                ))
            } else if let dict = entry as? [String: Any] {
                guard let field = cleanText(dict["field"], maxLen: 160) else {
                    return .failure(.invalidField("series[\(idx)].field 缺失"))
                }
                let name = cleanText(dict["name"], maxLen: 160) ?? field
                let seriesType = cleanText(dict["type"], maxLen: 16)?.lowercased()
                if let st = seriesType, !["bar", "line", "area"].contains(st) {
                    return .failure(.invalidField("series[\(idx)].type 无效"))
                }
                let yAxis = cleanText(dict["yAxis"], maxLen: 16)?.lowercased()
                if let ya = yAxis, ya != "left", ya != "right" {
                    return .failure(.invalidField("series[\(idx)].yAxis 无效"))
                }
                parsedSeries.append(Series(
                    field: field,
                    name: name,
                    color: cleanColor(dict["color"]),
                    unit: cleanText(dict["unit"], maxLen: 32),
                    decimals: cleanDecimals(dict["decimals"]),
                    type: seriesType,
                    yAxis: yAxis,
                    stackId: cleanText(dict["stackId"], maxLen: 40)
                ))
            } else {
                return .failure(.invalidField("series[\(idx)] 无效"))
            }
        }

        // Parse rows.
        var rows: [[String: VisualizationValue]] = []
        for (idx, item) in rawData.enumerated() {
            guard let dict = item as? [String: Any] else {
                return .failure(.invalidField("data[\(idx)] 必须是对象"))
            }
            var cleanRow: [String: VisualizationValue] = [:]
            for (k, v) in dict {
                guard k.count <= 80, let decoded = VisualizationValue.decode(from: v) else {
                    return .failure(.invalidField("data[\(idx)].\(k) 包含无效值"))
                }
                cleanRow[k] = decoded
            }
            rows.append(cleanRow)
        }

        // Resolve x axis (explicit or inferred from non-series column).
        let xDict = raw["x"] as? [String: Any]
        let explicitX = cleanText(xDict?["field"], maxLen: 160) ?? cleanText(raw["xField"], maxLen: 160)
        let seriesFields = Set(parsedSeries.map(\.field))
        var resolvedXField = explicitX
        if resolvedXField == nil {
            for row in rows {
                for (k, v) in row where !seriesFields.contains(k) {
                    if chartType == .scatter {
                        if case .number = v { resolvedXField = k; break }
                    } else {
                        if case .string = v { resolvedXField = k; break }
                    }
                }
                if resolvedXField != nil { break }
            }
        }
        let optionalXTypes: Set<ChartType> = [.pie, .funnel, .treemap]
        if !optionalXTypes.contains(chartType), resolvedXField == nil {
            return .failure(.invalidField("缺少 x.field 分类字段"))
        }

        let xAxis = resolvedXField.map {
            AxisX(
                field: $0,
                label: cleanText(xDict?["label"], maxLen: 160),
                type: cleanText(xDict?["type"], maxLen: 16)?.lowercased()
            )
        }

        let yDict = raw["y"] as? [String: Any]
        let yAxis = yDict.map {
            AxisY(
                label: cleanText($0["label"], maxLen: 160),
                rightLabel: cleanText($0["rightLabel"], maxLen: 160),
                unit: cleanText($0["unit"], maxLen: 32),
                rightUnit: cleanText($0["rightUnit"], maxLen: 32),
                decimals: cleanDecimals($0["decimals"])
            )
        }

        var refLines: [ReferenceLine] = []
        if let rawRefs = raw["referenceLines"] as? [Any] {
            for entry in rawRefs.prefix(8) {
                guard let dict = entry as? [String: Any],
                      let rawVal = dict["value"],
                      let decoded = VisualizationValue.decode(from: rawVal),
                      let num = decoded.doubleValue else { continue }
                refLines.append(ReferenceLine(
                    value: num,
                    label: cleanText(dict["label"], maxLen: 160),
                    color: cleanColor(dict["color"]),
                    yAxis: cleanText(dict["yAxis"], maxLen: 16)?.lowercased()
                ))
            }
        }

        let layoutStr = cleanText(raw["layout"], maxLen: 16)?.lowercased()
        let layout: Layout = (layoutStr == "horizontal") ? .horizontal : .vertical

        return .success(CrabChartSpec(
            type: chartType,
            title: cleanText(raw["title"], maxLen: 160),
            description: cleanText(raw["description"], maxLen: 300),
            layout: layout,
            stacked: (raw["stacked"] as? Bool) ?? false,
            donut: (raw["donut"] as? Bool) ?? false,
            x: xAxis,
            y: yAxis,
            series: parsedSeries,
            referenceLines: refLines,
            data: rows,
            emptyMessage: emptyMessage
        ))
    }

    /// Format a numeric value using optional decimals and unit.
    public static func formatNumber(_ value: Double, decimals: Int? = nil, unit: String? = nil) -> String {
        let formatted: String
        if let d = decimals {
            formatted = String(format: "%.\(max(0, min(6, d)))f", value)
        } else if value.rounded() == value, abs(value) < 1e12 {
            formatted = NumberFormatter.localizedString(from: NSNumber(value: value), number: .decimal)
        } else {
            formatted = String(format: "%.2f", value)
                .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        }
        if let unit, !unit.isEmpty {
            return unit == "%" ? "\(formatted)%" : "\(formatted) \(unit)"
        }
        return formatted
    }
}

// MARK: - crab-kpi

public struct CrabKpiSpec: Equatable, Sendable {
    public enum Trend: String, Equatable, Sendable { case up, down, neutral }
    public enum Sentiment: String, Equatable, Sendable { case positive, negative, neutral }

    public struct Item: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let value: String
        public let unit: String?
        public let change: String?
        public let trend: Trend?
        public let sentiment: Sentiment?
        public let period: String?
        public let baseline: String?
        public let description: String?
        public let sparkline: [Double]

        /// Effective tone: explicit `sentiment` overrides `trend`.
        public var effectiveSentiment: Sentiment {
            if let sentiment { return sentiment }
            switch trend {
            case .up: return .positive
            case .down: return .negative
            case .neutral, .none: return .neutral
            }
        }
    }

    public let title: String
    public let description: String?
    public let items: [Item]

    public static func parse(_ source: String) -> Result<CrabKpiSpec, VisualizationParseError> {
        guard let data = source.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalidJSON)
        }
        guard (raw["version"] as? Int) == 1 else {
            return .failure(.unsupportedVersion)
        }
        if let rawItems = raw["items"] as? [Any] {
            guard !rawItems.isEmpty, rawItems.count <= 12 else {
                return .failure(.invalidField("items 必须包含 1-12 个指标"))
            }
            var parsed: [Item] = []
            for (idx, entry) in rawItems.enumerated() {
                guard let dict = entry as? [String: Any],
                      let item = parseItem(dict, index: idx) else {
                    return .failure(.invalidField("items[\(idx)] 无效"))
                }
                parsed.append(item)
            }
            let title = cleanText(raw["title"], maxLen: 160) ?? "核心指标"
            return .success(CrabKpiSpec(
                title: title,
                description: cleanText(raw["description"], maxLen: 300),
                items: parsed
            ))
        }

        guard let single = parseItem(raw, index: 0) else {
            return .failure(.invalidField("缺少有效的 title 或 value"))
        }
        return .success(CrabKpiSpec(
            title: single.title,
            description: single.description,
            items: [single]
        ))
    }

    private static func parseItem(_ dict: [String: Any], index: Int) -> Item? {
        guard let title = cleanText(dict["title"], maxLen: 160) else { return nil }
        guard let rawValue = dict["value"],
              let decoded = VisualizationValue.decode(from: rawValue),
              let valueStr = decoded.stringValue, !valueStr.isEmpty else {
            return nil
        }
        let trend = cleanText(dict["trend"], maxLen: 16).flatMap { Trend(rawValue: $0.lowercased()) }
        let sentiment = cleanText(dict["sentiment"], maxLen: 16).flatMap { Sentiment(rawValue: $0.lowercased()) }
        var sparkline: [Double] = []
        if let rawSpark = dict["sparkline"] as? [Any] {
            let nums = rawSpark.compactMap { VisualizationValue.decode(from: $0)?.doubleValue }
            if nums.count >= 2 && nums.count <= 60 {
                sparkline = nums
            }
        }
        return Item(
            id: "\(index)-\(title)",
            title: title,
            value: valueStr,
            unit: cleanText(dict["unit"], maxLen: 32),
            change: cleanText(dict["change"], maxLen: 80),
            trend: trend,
            sentiment: sentiment,
            period: cleanText(dict["period"], maxLen: 60),
            baseline: cleanText(dict["baseline"], maxLen: 60),
            description: cleanText(dict["description"], maxLen: 240),
            sparkline: sparkline
        )
    }
}

// MARK: - crab-table

public struct CrabTableSpec: Equatable, Sendable {
    public enum ColumnType: String, Equatable, Sendable {
        case text, number, percent, currency, badge, progress, date
    }

    public struct Column: Equatable, Sendable, Identifiable {
        public let field: String
        public let label: String
        public let type: ColumnType
        public let unit: String?
        public let decimals: Int?

        public var id: String { field }
    }

    public struct Scope: Equatable, Sendable {
        public let kind: String // "full" | "subset" | "sample"
        public let returnedRows: Int?
        public let totalRows: Int?
        public let note: String?

        public var summaryText: String {
            if let note, !note.isEmpty { return note }
            switch kind {
            case "subset", "sample":
                if let r = returnedRows, let t = totalRows {
                    return "已展示 \(r) / \(t) 条"
                }
                return kind == "sample" ? "抽样数据" : "部分数据"
            default:
                if let t = totalRows { return "共 \(t) 条" }
                return ""
            }
        }
    }

    public let title: String?
    public let description: String?
    public let columns: [Column]
    public let data: [[String: VisualizationValue]]
    public let scope: Scope?

    public static func parse(_ source: String) -> Result<CrabTableSpec, VisualizationParseError> {
        guard let data = source.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalidJSON)
        }
        guard (raw["version"] as? Int) == 1 else {
            return .failure(.unsupportedVersion)
        }
        guard let rawCols = raw["columns"] as? [Any], !rawCols.isEmpty, rawCols.count <= 30 else {
            return .failure(.invalidField("columns 必须包含 1-30 列"))
        }
        guard let rawRows = raw["data"] as? [Any], rawRows.count <= 200 else {
            return .failure(.invalidField("data 必须包含 0-200 行"))
        }

        var cols: [Column] = []
        for (idx, item) in rawCols.enumerated() {
            if let s = item as? String {
                let f = s.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !f.isEmpty else { return .failure(.invalidField("columns[\(idx)] 无效")) }
                cols.append(Column(field: f, label: f, type: .text, unit: nil, decimals: nil))
            } else if let dict = item as? [String: Any] {
                guard let field = cleanText(dict["field"], maxLen: 80) else {
                    return .failure(.invalidField("columns[\(idx)].field 缺失"))
                }
                let label = cleanText(dict["label"], maxLen: 120) ?? field
                let typeStr = cleanText(dict["type"], maxLen: 20)?.lowercased() ?? "text"
                let colType = ColumnType(rawValue: typeStr) ?? .text
                cols.append(Column(
                    field: field,
                    label: label,
                    type: colType,
                    unit: cleanText(dict["unit"], maxLen: 32),
                    decimals: cleanDecimals(dict["decimals"])
                ))
            } else {
                return .failure(.invalidField("columns[\(idx)] 无效"))
            }
        }

        var rows: [[String: VisualizationValue]] = []
        for (idx, item) in rawRows.enumerated() {
            guard let dict = item as? [String: Any] else {
                return .failure(.invalidField("data[\(idx)] 必须是对象"))
            }
            var row: [String: VisualizationValue] = [:]
            for (k, v) in dict {
                if let decoded = VisualizationValue.decode(from: v) {
                    row[k] = decoded
                }
            }
            rows.append(row)
        }

        var scope: Scope?
        if let s = raw["scope"] as? [String: Any] {
            scope = Scope(
                kind: cleanText(s["kind"], maxLen: 20)?.lowercased() ?? "full",
                returnedRows: s["returnedRows"] as? Int,
                totalRows: s["totalRows"] as? Int,
                note: cleanText(s["note"], maxLen: 160)
            )
        }

        return .success(CrabTableSpec(
            title: cleanText(raw["title"], maxLen: 160),
            description: cleanText(raw["description"], maxLen: 300),
            columns: cols,
            data: rows,
            scope: scope
        ))
    }

    public func formatCell(_ value: VisualizationValue?, column: Column) -> String {
        guard let value, value != .null else { return "—" }
        switch column.type {
        case .number:
            if let num = value.doubleValue {
                return CrabChartSpec.formatNumber(num, decimals: column.decimals, unit: column.unit)
            }
        case .currency:
            if let num = value.doubleValue {
                let unit = column.unit ?? "¥"
                let formatted = CrabChartSpec.formatNumber(num, decimals: column.decimals ?? 2)
                return unit == "¥" || unit == "$" || unit == "€" ? "\(unit)\(formatted)" : "\(formatted) \(unit)"
            }
        case .percent:
            if let num = value.doubleValue {
                let pct = abs(num) <= 1.0 && column.unit == nil && num != 0 && num != 1 ? num * 100 : num
                return CrabChartSpec.formatNumber(pct, decimals: column.decimals ?? 1, unit: "%")
            }
        case .progress:
            if let num = value.doubleValue {
                let pct = num <= 1.0 && num >= 0 && num != 0 ? (num <= 1 ? num * 100 : num) : num
                return "\(Int(max(0, min(100, pct)).rounded()))%"
            }
        case .text, .badge, .date:
            break
        }
        let text = value.stringValue ?? "—"
        if let unit = column.unit, !unit.isEmpty, !text.hasSuffix(unit) {
            return "\(text) \(unit)"
        }
        return text
    }

    public func csvString() -> String {
        func escape(_ raw: String) -> String {
            if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
                return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
            }
            return raw
        }
        var lines: [String] = [columns.map { escape($0.label) }.joined(separator: ",")]
        for row in data {
            let cells = columns.map { col in
                escape(row[col.field]?.stringValue ?? "")
            }
            lines.append(cells.joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - crab-timeline

public struct CrabTimelineSpec: Equatable, Sendable {
    public enum Status: String, Equatable, Sendable {
        case done, active, pending, warning, error
    }

    public struct Item: Equatable, Sendable, Identifiable {
        public let id: String
        public let time: String?
        public let title: String
        public let status: Status
        public let tag: String?
        public let description: String?
    }

    public let title: String?
    public let description: String?
    public let items: [Item]

    public static func parse(_ source: String) -> Result<CrabTimelineSpec, VisualizationParseError> {
        guard let data = source.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failure(.invalidJSON)
        }
        guard (raw["version"] as? Int) == 1 else {
            return .failure(.unsupportedVersion)
        }
        guard let rawItems = raw["items"] as? [Any], !rawItems.isEmpty, rawItems.count <= 100 else {
            return .failure(.invalidField("items 必须包含 1-100 条记录"))
        }

        var parsed: [Item] = []
        for (idx, entry) in rawItems.enumerated() {
            guard let dict = entry as? [String: Any],
                  let title = cleanText(dict["title"], maxLen: 160) else {
                return .failure(.invalidField("items[\(idx)].title 缺失"))
            }
            let statusStr = cleanText(dict["status"], maxLen: 20)?.lowercased() ?? "pending"
            guard let status = Status(rawValue: statusStr) else {
                return .failure(.invalidField("items[\(idx)].status 无效"))
            }
            parsed.append(Item(
                id: "\(idx)-\(title)",
                time: cleanText(dict["time"], maxLen: 60),
                title: title,
                status: status,
                tag: cleanText(dict["tag"], maxLen: 40),
                description: cleanText(dict["description"], maxLen: 400)
            ))
        }

        return .success(CrabTimelineSpec(
            title: cleanText(raw["title"], maxLen: 160),
            description: cleanText(raw["description"], maxLen: 300),
            items: parsed
        ))
    }
}

// MARK: - Error & Sanitizers

public enum VisualizationParseError: Error, Equatable, Sendable {
    case invalidJSON
    case unsupportedVersion
    case invalidField(String)

    public var message: String {
        switch self {
        case .invalidJSON: return "JSON 格式无效"
        case .unsupportedVersion: return "仅支持 version: 1 的可视化配置"
        case .invalidField(let detail): return detail
        }
    }
}

private func cleanText(_ raw: Any?, maxLen: Int) -> String? {
    guard let s = raw as? String else { return nil }
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return trimmed.count <= maxLen ? trimmed : String(trimmed.prefix(maxLen))
}

private func cleanDecimals(_ raw: Any?) -> Int? {
    guard let n = raw as? Int, (0...6).contains(n) else { return nil }
    return n
}

private func cleanColor(_ raw: Any?) -> String? {
    guard let s = cleanText(raw, maxLen: 48) else { return nil }
    let lower = s.lowercased()
    if lower.hasPrefix("#"), (4...9).contains(lower.count) {
        let hex = lower.dropFirst()
        if hex.allSatisfy({ $0.isHexDigit }) { return s }
    }
    return nil
}
