import AgentCore
import Charts
import SwiftUI
import UIKit
import WebKit

// MARK: - Palette & Color Parsing

private enum VizPalette {
    static let colors: [Color] = [
        Color(red: 0.06, green: 0.56, blue: 0.53), // teal
        Color(red: 0.22, green: 0.45, blue: 0.85), // blue
        Color(red: 0.90, green: 0.49, blue: 0.13), // orange
        Color(red: 0.55, green: 0.36, blue: 0.84), // purple
        Color(red: 0.84, green: 0.28, blue: 0.39), // rose
        Color(red: 0.18, green: 0.65, blue: 0.40), // emerald
        Color(red: 0.78, green: 0.58, blue: 0.10), // amber
        Color(red: 0.35, green: 0.52, blue: 0.64), // slate
    ]

    static func color(at index: Int, hex: String? = nil) -> Color {
        if let hex, let parsed = parseHex(hex) {
            return parsed
        }
        return colors[abs(index) % colors.count]
    }

    static func parseHex(_ raw: String) -> Color? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("#") else { return nil }
        let hex = String(s.dropFirst())
        var value: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&value) else { return nil }
        switch hex.count {
        case 3:
            let r = Double((value >> 8) & 0xF) / 15.0
            let g = Double((value >> 4) & 0xF) / 15.0
            let b = Double(value & 0xF) / 15.0
            return Color(red: r, green: g, blue: b)
        case 6:
            let r = Double((value >> 16) & 0xFF) / 255.0
            let g = Double((value >> 8) & 0xFF) / 255.0
            let b = Double(value & 0xFF) / 255.0
            return Color(red: r, green: g, blue: b)
        case 8:
            let r = Double((value >> 24) & 0xFF) / 255.0
            let g = Double((value >> 16) & 0xFF) / 255.0
            let b = Double((value >> 8) & 0xFF) / 255.0
            let a = Double(value & 0xFF) / 255.0
            return Color(red: r, green: g, blue: b, opacity: a)
        default:
            return nil
        }
    }
}

// MARK: - Shared Visualization Chrome

private struct VisualizationCard<Content: View, ExtraToolbar: View>: View {
    let title: String
    let subtitle: String?
    let icon: String
    let source: String
    let allowExpand: Bool
    @ViewBuilder let extraToolbar: () -> ExtraToolbar
    @ViewBuilder let content: () -> Content

    @State private var showSource = false
    @State private var copied = false
    @State private var expanded = false

    init(
        title: String,
        subtitle: String? = nil,
        icon: String,
        source: String,
        allowExpand: Bool = false,
        @ViewBuilder extraToolbar: @escaping () -> ExtraToolbar = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.source = source
        self.allowExpand = allowExpand
        self.extraToolbar = extraToolbar
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                extraToolbar()
                if allowExpand {
                    Button {
                        expanded = true
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("全屏查看")
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showSource.toggle()
                    }
                } label: {
                    Image(systemName: showSource ? "chart.bar" : "chevron.left.forwardslash.chevron.right")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(showSource ? .teal : .secondary)
                .accessibilityLabel(showSource ? "切换视图" : "查看源码")

                Button {
                    UIPasteboard.general.string = source
                    copied = true
                    _Concurrency.Task {
                        try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? .teal : .secondary)
                .accessibilityLabel("复制源码")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(uiColor: .tertiarySystemFill))

            if showSource {
                ScrollView(.horizontal, showsIndicators: true) {
                    Text(source)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(12)
                }
            } else {
                content()
                    .padding(12)
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .sheet(isPresented: $expanded) {
            NavigationStack {
                ScrollView([.vertical, .horizontal]) {
                    content()
                        .frame(minWidth: 340, minHeight: 340)
                        .padding(16)
                }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { expanded = false }
                    }
                }
            }
        }
    }
}

private struct VisualizationStreamingCard: View {
    let title: String
    let icon: String
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.teal)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

// MARK: - 1. crab-chart (Native Swift Charts)

struct CrabChartBlockView: View {
    let source: String
    let closed: Bool

    var body: some View {
        switch CrabChartSpec.parse(source) {
        case .success(let spec):
            CrabChartCard(spec: spec, source: source)
        case .failure(let err):
            if !closed {
                VisualizationStreamingCard(title: "数据图表", icon: "chart.xyaxis.line", message: "正在生成图表…")
            } else {
                VisualizationCard(title: "数据图表", subtitle: err.message, icon: "exclamationmark.triangle", source: source) {
                    Text("图表配置解析失败：\(err.message)。点击右上角代码图标可查看原始数据。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ChartPoint: Identifiable {
    let id: String
    let category: String
    let categoryIndex: Int
    let xNum: Double?
    let seriesName: String
    let seriesIndex: Int
    let seriesType: String?
    let value: Double
    let color: Color
}

private struct CrabChartCard: View {
    let spec: CrabChartSpec
    let source: String

    private var points: [ChartPoint] {
        let xField = spec.x?.field
        var out: [ChartPoint] = []
        for (rowIdx, row) in spec.data.enumerated() {
            let label: String
            let xNum: Double?
            if let xf = xField, let rawX = row[xf] {
                label = rawX.stringValue ?? "#\(rowIdx + 1)"
                xNum = rawX.doubleValue
            } else if let firstStr = row.first(where: { k, v in
                !spec.series.contains(where: { $0.field == k }) && v.stringValue != nil
            })?.value.stringValue {
                label = firstStr
                xNum = Double(rowIdx)
            } else {
                label = "#\(rowIdx + 1)"
                xNum = Double(rowIdx)
            }

            for (sIdx, s) in spec.series.enumerated() {
                guard let val = row[s.field]?.doubleValue else { continue }
                out.append(ChartPoint(
                    id: "\(rowIdx)-\(sIdx)-\(label)",
                    category: label,
                    categoryIndex: rowIdx,
                    xNum: xNum,
                    seriesName: s.name,
                    seriesIndex: sIdx,
                    seriesType: s.type,
                    value: val,
                    color: VizPalette.color(at: sIdx, hex: s.color)
                ))
            }
        }
        return out
    }

    private var seriesColorMap: [(String, Color)] {
        spec.series.enumerated().map { idx, s in
            (s.name, VizPalette.color(at: idx, hex: s.color))
        }
    }

    private var chartIcon: String {
        switch spec.type {
        case .bar, .composed: return "chart.bar.fill"
        case .line, .area: return "chart.xyaxis.line"
        case .pie: return "chart.pie.fill"
        case .scatter: return "chart.dots.scatter"
        case .funnel: return "line.3.horizontal.decrease.circle"
        case .treemap: return "square.grid.2x2.fill"
        case .radar: return "hexagon.fill"
        }
    }

    var body: some View {
        let subtitle = spec.description ?? (spec.y?.unit.map { "单位：\($0)" })
        VisualizationCard(
            title: spec.title ?? "数据图表",
            subtitle: subtitle,
            icon: chartIcon,
            source: source,
            allowExpand: true
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if spec.data.isEmpty || points.isEmpty {
                    Text(spec.emptyMessage ?? "暂无可展示的数据")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                } else {
                    chartBody
                    if spec.series.count > 1 && spec.type != .pie && spec.type != .funnel && spec.type != .treemap {
                        legendStrip
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var chartBody: some View {
        switch spec.type {
        case .pie:
            pieChartView
        case .funnel:
            funnelView
        case .treemap:
            treemapView
        case .radar:
            radarSummaryView
        case .scatter:
            scatterChartView
        default:
            cartesianChartView
        }
    }

    private var cartesianChartView: some View {
        let allPoints = points
        let isHorizontal = spec.type == .bar && spec.layout == .horizontal
        let chartHeight: CGFloat = isHorizontal ? max(180, CGFloat(spec.data.count) * 34) : 220

        return Chart {
            ForEach(allPoints) { pt in
                let markKind = effectiveMarkKind(for: pt)
                if isHorizontal {
                    if spec.stacked {
                        BarMark(
                            x: .value("数值", pt.value),
                            y: .value(spec.x?.label ?? "分类", pt.category)
                        )
                        .foregroundStyle(by: .value("系列", pt.seriesName))
                        .cornerRadius(3)
                    } else {
                        BarMark(
                            x: .value("数值", pt.value),
                            y: .value(spec.x?.label ?? "分类", pt.category)
                        )
                        .foregroundStyle(by: .value("系列", pt.seriesName))
                        .position(by: .value("系列", pt.seriesName))
                        .cornerRadius(3)
                    }
                } else {
                    switch markKind {
                    case "bar":
                        if spec.stacked {
                            BarMark(
                                x: .value(spec.x?.label ?? "分类", pt.category),
                                y: .value(spec.y?.label ?? "数值", pt.value)
                            )
                            .foregroundStyle(by: .value("系列", pt.seriesName))
                            .cornerRadius(3)
                        } else {
                            BarMark(
                                x: .value(spec.x?.label ?? "分类", pt.category),
                                y: .value(spec.y?.label ?? "数值", pt.value)
                            )
                            .foregroundStyle(by: .value("系列", pt.seriesName))
                            .position(by: .value("系列", pt.seriesName))
                            .cornerRadius(3)
                        }
                    case "area":
                        AreaMark(
                            x: .value(spec.x?.label ?? "分类", pt.category),
                            y: .value(spec.y?.label ?? "数值", pt.value)
                        )
                        .foregroundStyle(by: .value("系列", pt.seriesName))
                        .opacity(0.24)
                        .interpolationMethod(.catmullRom)
                        LineMark(
                            x: .value(spec.x?.label ?? "分类", pt.category),
                            y: .value(spec.y?.label ?? "数值", pt.value)
                        )
                        .foregroundStyle(by: .value("系列", pt.seriesName))
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                    default: // line
                        LineMark(
                            x: .value(spec.x?.label ?? "分类", pt.category),
                            y: .value(spec.y?.label ?? "数值", pt.value)
                        )
                        .foregroundStyle(by: .value("系列", pt.seriesName))
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        PointMark(
                            x: .value(spec.x?.label ?? "分类", pt.category),
                            y: .value(spec.y?.label ?? "数值", pt.value)
                        )
                        .foregroundStyle(by: .value("系列", pt.seriesName))
                        .symbolSize(24)
                    }
                }
            }

            ForEach(spec.referenceLines) { ref in
                if isHorizontal {
                    RuleMark(x: .value(ref.label ?? "参考线", ref.value))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(ref.color.flatMap(VizPalette.parseHex) ?? .orange)
                } else {
                    RuleMark(y: .value(ref.label ?? "参考线", ref.value))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .foregroundStyle(ref.color.flatMap(VizPalette.parseHex) ?? .orange)
                        .annotation(position: .top, alignment: .trailing) {
                            if let lbl = ref.label {
                                Text(lbl)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                }
            }
        }
        .chartForegroundStyleScale(
            domain: seriesColorMap.map(\.0),
            range: seriesColorMap.map(\.1)
        )
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel().font(.caption2)
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisValueLabel().font(.caption2)
            }
        }
        .frame(height: chartHeight)
    }

    private func effectiveMarkKind(for pt: ChartPoint) -> String {
        if spec.type == .composed {
            return pt.seriesType ?? "bar"
        }
        switch spec.type {
        case .bar: return "bar"
        case .area: return "area"
        default: return "line"
        }
    }

    private var scatterChartView: some View {
        let allPoints = points
        return Chart(allPoints) { pt in
            PointMark(
                x: .value(spec.x?.label ?? "X", pt.xNum ?? Double(pt.categoryIndex)),
                y: .value(spec.y?.label ?? "Y", pt.value)
            )
            .foregroundStyle(by: .value("系列", pt.seriesName))
            .symbolSize(42)
        }
        .chartForegroundStyleScale(
            domain: seriesColorMap.map(\.0),
            range: seriesColorMap.map(\.1)
        )
        .chartLegend(.hidden)
        .frame(height: 220)
    }

    private var pieChartView: some View {
        let firstSeries = spec.series.first
        let slicePoints = points.filter { $0.seriesIndex == 0 && $0.value > 0 }
        let total = max(slicePoints.reduce(0) { $0 + $1.value }, 1e-9)
        let unit = firstSeries?.unit ?? spec.y?.unit
        let decimals = firstSeries?.decimals ?? spec.y?.decimals

        return VStack(spacing: 12) {
            Chart(Array(slicePoints.enumerated()), id: \.element.id) { idx, pt in
                SectorMark(
                    angle: .value("数值", pt.value),
                    innerRadius: .ratio(spec.donut ? 0.56 : 0.0),
                    angularInset: 1.5
                )
                .cornerRadius(4)
                .foregroundStyle(VizPalette.color(at: idx))
            }
            .frame(height: 190)

            VStack(spacing: 6) {
                ForEach(Array(slicePoints.enumerated()), id: \.element.id) { idx, pt in
                    let pct = Int((pt.value / total * 100).rounded())
                    HStack(spacing: 8) {
                        Circle()
                            .fill(VizPalette.color(at: idx))
                            .frame(width: 8, height: 8)
                        Text(pt.category)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(CrabChartSpec.formatNumber(pt.value, decimals: decimals, unit: unit))
                            .font(.caption.monospacedDigit().weight(.medium))
                        Text("\(pct)%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var funnelView: some View {
        let firstSeries = spec.series.first
        let items = points.filter { $0.seriesIndex == 0 }
        let maxVal = max(items.map(\.value).max() ?? 1, 1e-9)
        let unit = firstSeries?.unit ?? spec.y?.unit
        let decimals = firstSeries?.decimals ?? spec.y?.decimals

        return VStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, pt in
                let ratio = max(0.08, min(1.0, pt.value / maxVal))
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(pt.category).font(.caption.weight(.medium)).lineLimit(1)
                        Spacer()
                        Text(CrabChartSpec.formatNumber(pt.value, decimals: decimals, unit: unit))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        let w = geo.size.width * ratio
                        HStack {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(VizPalette.color(at: idx).opacity(0.82))
                                .frame(width: w, height: 18)
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(height: 18)
                }
            }
        }
    }

    private var treemapView: some View {
        let firstSeries = spec.series.first
        let items = points.filter { $0.seriesIndex == 0 && $0.value > 0 }.sorted { $0.value > $1.value }
        let total = max(items.reduce(0) { $0 + $1.value }, 1e-9)
        let unit = firstSeries?.unit ?? spec.y?.unit
        let decimals = firstSeries?.decimals ?? spec.y?.decimals
        let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, pt in
                let pct = Int((pt.value / total * 100).rounded())
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(pt.category)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text("\(pct)%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(CrabChartSpec.formatNumber(pt.value, decimals: decimals, unit: unit))
                        .font(.subheadline.monospacedDigit().bold())
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(VizPalette.color(at: idx))
                                .frame(width: max(6, geo.size.width * CGFloat(pt.value / total)))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(10)
                .background(VizPalette.color(at: idx).opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    private var radarSummaryView: some View {
        // Group multi-dimension metrics cleanly by category as compact comparison bars.
        let categories = Array(NSOrderedSet(array: points.map(\.category))).compactMap { $0 as? String }
        let maxVal = max(points.map(\.value).max() ?? 1, 1e-9)

        return VStack(alignment: .leading, spacing: 10) {
            ForEach(categories, id: \.self) { cat in
                let catPoints = points.filter { $0.category == cat }
                VStack(alignment: .leading, spacing: 4) {
                    Text(cat).font(.caption.weight(.semibold))
                    ForEach(catPoints) { pt in
                        HStack(spacing: 8) {
                            Text(pt.seriesName)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .frame(width: 64, alignment: .leading)
                                .lineLimit(1)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(pt.color)
                                        .frame(width: max(4, geo.size.width * CGFloat(max(0, pt.value) / maxVal)))
                                }
                            }
                            .frame(height: 8)
                            Text(CrabChartSpec.formatNumber(pt.value))
                                .font(.caption2.monospacedDigit())
                                .frame(width: 44, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var legendStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(seriesColorMap, id: \.0) { name, color in
                    HStack(spacing: 5) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text(name).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

// MARK: - 2. crab-kpi

struct CrabKpiBlockView: View {
    let source: String
    let closed: Bool

    var body: some View {
        switch CrabKpiSpec.parse(source) {
        case .success(let spec):
            VisualizationCard(
                title: spec.title,
                subtitle: spec.description,
                icon: "gauge.with.dots.needle.67percent",
                source: source
            ) {
                let cols = spec.items.count == 1
                    ? [GridItem(.flexible())]
                    : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(spec.items) { item in
                        KpiMetricTile(item: item)
                    }
                }
            }
        case .failure(let err):
            if !closed {
                VisualizationStreamingCard(title: "核心指标", icon: "gauge.medium", message: "正在生成指标卡…")
            } else {
                VisualizationCard(title: "指标卡", subtitle: err.message, icon: "exclamationmark.triangle", source: source) {
                    Text("指标卡解析失败：\(err.message)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct KpiMetricTile: View {
    let item: CrabKpiSpec.Item

    private var sentimentColor: Color {
        switch item.effectiveSentiment {
        case .positive: return .green
        case .negative: return .red
        case .neutral: return .secondary
        }
    }

    private var trendIcon: String? {
        switch item.trend {
        case .up: return "arrow.up.right"
        case .down: return "arrow.down.right"
        case .neutral: return "minus"
        case .none: return nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let period = item.period {
                    Text(period)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(item.value)
                    .font(.title3.monospacedDigit().bold())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let unit = item.unit {
                    Text(unit)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let change = item.change {
                HStack(spacing: 4) {
                    if let icon = trendIcon {
                        Image(systemName: icon)
                            .font(.caption2.weight(.bold))
                    }
                    Text(change)
                        .font(.caption2.weight(.semibold))
                    if let baseline = item.baseline {
                        Text(baseline)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(sentimentColor)
                .lineLimit(1)
            }

            if item.sparkline.count >= 2 {
                Chart(Array(item.sparkline.enumerated()), id: \.offset) { idx, v in
                    LineMark(
                        x: .value("i", idx),
                        y: .value("v", v)
                    )
                    .foregroundStyle(sentimentColor == .secondary ? .teal : sentimentColor)
                    .interpolationMethod(.catmullRom)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 28)
            }

            if let desc = item.description {
                Text(desc)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .systemBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - 3. crab-table

struct CrabTableBlockView: View {
    let source: String
    let closed: Bool

    var body: some View {
        switch CrabTableSpec.parse(source) {
        case .success(let spec):
            CrabTableCard(spec: spec, source: source)
        case .failure(let err):
            if !closed {
                VisualizationStreamingCard(title: "数据表", icon: "tablecells", message: "正在生成结构化表格…")
            } else {
                VisualizationCard(title: "数据表", subtitle: err.message, icon: "exclamationmark.triangle", source: source) {
                    Text("表格配置解析失败：\(err.message)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct CrabTableCard: View {
    let spec: CrabTableSpec
    let source: String

    @State private var query = ""
    @State private var sortField: String?
    @State private var sortAscending = true
    @State private var copiedCSV = false

    private var filteredRows: [[String: VisualizationValue]] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var rows = spec.data
        if !q.isEmpty {
            rows = rows.filter { row in
                spec.columns.contains { col in
                    (row[col.field]?.stringValue ?? "").lowercased().contains(q)
                }
            }
        }
        if let sf = sortField {
            rows.sort { a, b in
                let va = a[sf]
                let vb = b[sf]
                if let na = va?.doubleValue, let nb = vb?.doubleValue {
                    return sortAscending ? na < nb : na > nb
                }
                let sa = va?.stringValue ?? ""
                let sb = vb?.stringValue ?? ""
                return sortAscending ? sa.localizedStandardCompare(sb) == .orderedAscending
                    : sa.localizedStandardCompare(sb) == .orderedDescending
            }
        }
        return rows
    }

    var body: some View {
        let subtitle = spec.scope?.summaryText.isEmpty == false
            ? spec.scope?.summaryText
            : "\(spec.data.count) 行 · \(spec.columns.count) 列"
        VisualizationCard(
            title: spec.title ?? "结构化数据表",
            subtitle: subtitle,
            icon: "tablecells",
            source: source,
            allowExpand: true,
            extraToolbar: {
                Button {
                    UIPasteboard.general.string = spec.csvString()
                    copiedCSV = true
                    _Concurrency.Task {
                        try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                        copiedCSV = false
                    }
                } label: {
                    Text(copiedCSV ? "已复制CSV" : "CSV")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(copiedCSV ? .teal : .secondary)
            }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if spec.data.count >= 6 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        TextField("筛选表格行…", text: $query)
                            .font(.caption)
                            .textFieldStyle(.plain)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .systemBackground).opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                }

                ScrollView(.horizontal, showsIndicators: true) {
                    Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                        GridRow {
                            ForEach(spec.columns) { col in
                                Button {
                                    if sortField == col.field {
                                        sortAscending.toggle()
                                    } else {
                                        sortField = col.field
                                        sortAscending = true
                                    }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(col.label)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        if sortField == col.field {
                                            Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(.teal)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: isNumericColumn(col) ? .trailing : .leading)
                                    .background(Color.primary.opacity(0.045))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)

                        let rows = filteredRows
                        if rows.isEmpty {
                            GridRow {
                                Text("没有匹配的数据行")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(12)
                                    .gridCellColumns(spec.columns.count)
                            }
                        } else {
                            ForEach(Array(rows.prefix(80).enumerated()), id: \.offset) { idx, row in
                                GridRow {
                                    ForEach(spec.columns) { col in
                                        cellView(row[col.field], column: col)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 8)
                                            .frame(maxWidth: .infinity, alignment: isNumericColumn(col) ? .trailing : .leading)
                                    }
                                }
                                if idx < min(rows.count, 80) - 1 {
                                    Divider().opacity(0.55).gridCellUnsizedAxes(.horizontal)
                                }
                            }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 1)
                )

                if filteredRows.count > 80 {
                    Text("已展示前 80 行（共 \(filteredRows.count) 行），点右上角 CSV 可导出全部。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func isNumericColumn(_ col: CrabTableSpec.Column) -> Bool {
        [.number, .percent, .currency].contains(col.type)
    }

    @ViewBuilder
    private func cellView(_ val: VisualizationValue?, column: CrabTableSpec.Column) -> some View {
        let formatted = spec.formatCell(val, column: column)
        switch column.type {
        case .badge:
            Text(formatted)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(badgeColor(formatted).opacity(0.16), in: Capsule())
                .foregroundStyle(badgeColor(formatted))
        case .progress:
            let pct = progressRatio(val)
            HStack(spacing: 6) {
                ProgressView(value: pct)
                    .tint(.teal)
                    .frame(width: 48)
                Text(formatted)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        default:
            Text(formatted)
                .font(isNumericColumn(column) ? .footnote.monospacedDigit() : .footnote)
                .lineLimit(2)
                .frame(maxWidth: 220, alignment: isNumericColumn(column) ? .trailing : .leading)
                .textSelection(.enabled)
        }
    }

    private func progressRatio(_ val: VisualizationValue?) -> Double {
        guard let num = val?.doubleValue else { return 0 }
        let normalized = num <= 1.0 && num >= 0 && num != 0 ? num : num / 100.0
        return max(0, min(1, normalized))
    }

    private func badgeColor(_ text: String) -> Color {
        let l = text.lowercased()
        if l.contains("完成") || l.contains("正常") || l.contains("通过") || l.contains("done") || l.contains("ok") || l.contains("success") {
            return .green
        }
        if l.contains("风险") || l.contains("阻塞") || l.contains("失败") || l.contains("逾期") || l.contains("error") || l.contains("fail") {
            return .red
        }
        if l.contains("进行") || l.contains("警告") || l.contains("待") || l.contains("warn") || l.contains("pending") {
            return .orange
        }
        return .teal
    }
}

// MARK: - 4. crab-timeline

struct CrabTimelineBlockView: View {
    let source: String
    let closed: Bool

    var body: some View {
        switch CrabTimelineSpec.parse(source) {
        case .success(let spec):
            VisualizationCard(
                title: spec.title ?? "时间线",
                subtitle: "\(spec.items.count) 个节点",
                icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                source: source
            ) {
                VStack(alignment: .leading, spacing: 0) {
                    if let desc = spec.description {
                        Text(desc)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 10)
                    }
                    ForEach(Array(spec.items.enumerated()), id: \.element.id) { idx, item in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(spacing: 0) {
                                Image(systemName: statusIcon(item.status))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(statusColor(item.status))
                                    .frame(width: 18, height: 18)
                                if idx < spec.items.count - 1 {
                                    Rectangle()
                                        .fill(Color.primary.opacity(0.12))
                                        .frame(width: 2)
                                        .frame(maxHeight: .infinity)
                                        .padding(.vertical, 2)
                                }
                            }

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    if let time = item.time {
                                        Text(time)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    if let tag = item.tag {
                                        Text(tag)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(statusColor(item.status).opacity(0.15), in: Capsule())
                                            .foregroundStyle(statusColor(item.status))
                                    }
                                }
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let desc = item.description {
                                    Text(desc)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .padding(.bottom, idx < spec.items.count - 1 ? 12 : 0)
                        }
                    }
                }
            }
        case .failure(let err):
            if !closed {
                VisualizationStreamingCard(title: "时间线", icon: "clock", message: "正在生成时间线…")
            } else {
                VisualizationCard(title: "时间线", subtitle: err.message, icon: "exclamationmark.triangle", source: source) {
                    Text("时间线解析失败：\(err.message)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func statusIcon(_ s: CrabTimelineSpec.Status) -> String {
        switch s {
        case .done: return "checkmark.circle.fill"
        case .active: return "record.circle.fill"
        case .pending: return "circle"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.circle.fill"
        }
    }

    private func statusColor(_ s: CrabTimelineSpec.Status) -> Color {
        switch s {
        case .done: return .green
        case .active: return .teal
        case .pending: return .secondary
        case .warning: return .orange
        case .error: return .red
        }
    }
}

// MARK: - 5. Mermaid Diagram (WKWebView with graceful fallback)

struct MermaidBlockView: View {
    let code: String
    let closed: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var renderedHeight: CGFloat = 200
    @State private var failedMessage: String?

    var body: some View {
        if !closed {
            VisualizationStreamingCard(title: "流程图", icon: "point.3.connected.trianglepath.dotted", message: "等待 Mermaid 图表生成完成…")
        } else {
            VisualizationCard(
                title: "Mermaid 流程图",
                subtitle: failedMessage == nil ? nil : "已降级展示源码",
                icon: "point.3.connected.trianglepath.dotted",
                source: code,
                allowExpand: failedMessage == nil
            ) {
                if let failedMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(failedMessage, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: true) {
                            Text(code)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                        }
                    }
                } else {
                    MermaidWebView(
                        code: code,
                        isDark: colorScheme == .dark,
                        renderedHeight: $renderedHeight,
                        failedMessage: $failedMessage
                    )
                    .frame(height: max(140, min(520, renderedHeight)))
                }
            }
        }
    }
}

private struct MermaidWebView: UIViewRepresentable {
    let code: String
    let isDark: Bool
    @Binding var renderedHeight: CGFloat
    @Binding var failedMessage: String?

    func makeCoordinator() -> Coordinator {
        Coordinator(renderedHeight: $renderedHeight, failedMessage: $failedMessage)
    }

    func makeUIView(context: Context) -> WKWebView {
        let controller = WKUserContentController()
        controller.add(context.coordinator, name: "mermaidBridge")
        let config = WKWebViewConfiguration()
        config.userContentController = controller
        config.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = true
        webView.scrollView.bounces = false
        webView.navigationDelegate = context.coordinator
        context.coordinator.load(code: code, isDark: isDark, into: webView)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.loadIfChanged(code: code, isDark: isDark, into: uiView)
    }

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "mermaidBridge")
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        @Binding var renderedHeight: CGFloat
        @Binding var failedMessage: String?
        private var lastKey: String = ""

        init(renderedHeight: Binding<CGFloat>, failedMessage: Binding<String?>) {
            _renderedHeight = renderedHeight
            _failedMessage = failedMessage
        }

        func loadIfChanged(code: String, isDark: Bool, into webView: WKWebView) {
            let key = "\(isDark ? "d" : "l"):\(code)"
            guard key != lastKey else { return }
            load(code: code, isDark: isDark, into: webView)
        }

        func load(code: String, isDark: Bool, into webView: WKWebView) {
            lastKey = "\(isDark ? "d" : "l"):\(code)"
            let html = Self.buildHTML(code: code, isDark: isDark)
            webView.loadHTMLString(html, baseURL: Bundle.main.resourceURL)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if let err = body["error"] as? String, !err.isEmpty {
                failedMessage = err
            } else if let height = body["height"] as? Double, height > 20 {
                renderedHeight = CGFloat(height)
            }
        }

        private static func buildHTML(code: String, isDark: Bool) -> String {
            let encoded = (try? String(decoding: JSONEncoder().encode(code), as: UTF8.self)) ?? "\"\""
            let theme = isDark ? "dark" : "base"
            let textColor = isDark ? "#e2e8f0" : "#1e293b"
            let localScript: String
            if let localURL = Bundle.main.url(forResource: "mermaid.min", withExtension: "js") {
                localScript = "<script src=\"\(localURL.lastPathComponent)\"></script>"
            } else {
                localScript = """
                <script src="https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js" onerror="window.__mermaidLoadFailed=true"></script>
                """
            }

            return """
            <!doctype html>
            <html>
            <head>
            <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=3.0">
            <style>
              html, body {
                margin: 0; padding: 4px; background: transparent;
                color: \(textColor); font-family: -apple-system, BlinkMacSystemFont, sans-serif;
              }
              #canvas { display: flex; justify-content: center; align-items: flex-start; width: 100%; }
              #canvas svg { max-width: 100%; height: auto; }
            </style>
            \(localScript)
            </head>
            <body>
            <div id="canvas"></div>
            <script>
            (async function() {
              const post = (obj) => {
                try { window.webkit.messageHandlers.mermaidBridge.postMessage(obj); } catch (_) {}
              };
              if (window.__mermaidLoadFailed || typeof mermaid === "undefined") {
                post({ error: "离线状态下暂无法加载 Mermaid 渲染引擎，已展示源码。" });
                return;
              }
              try {
                mermaid.initialize({
                  startOnLoad: false,
                  securityLevel: "strict",
                  theme: "\(theme)",
                  themeVariables: {
                    primaryColor: "\(isDark ? "#134e4a" : "#ccfbf1")",
                    primaryTextColor: "\(isDark ? "#f0fdfa" : "#134e4a")",
                    primaryBorderColor: "#0f766e",
                    lineColor: "\(isDark ? "#94a3b8" : "#64748b")"
                  }
                });
                const src = \(encoded);
                const { svg } = await mermaid.render("crab_mmd_" + Date.now(), src);
                if (/Syntax error in text/i.test(svg)) {
                  post({ error: "Mermaid 语法有误，已展示源码。" });
                  return;
                }
                const el = document.getElementById("canvas");
                el.innerHTML = svg;
                requestAnimationFrame(() => {
                  const rect = el.getBoundingClientRect();
                  post({ height: Math.ceil(rect.height) + 16 });
                });
              } catch (e) {
                post({ error: "无法渲染该 Mermaid 图表，已展示源码。" });
              }
            })();
            </script>
            </body>
            </html>
            """
        }
    }
}

// MARK: - 6. Markdown Inline Image Block (Supports Data URL, HTTPS, and Authorized Desktop `/api/...`)

@MainActor
private final class MarkdownImageCache {
    static let shared = MarkdownImageCache()
    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 64
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ img: UIImage, for key: String) {
        let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
        cache.setObject(img, forKey: key as NSString, cost: max(1, cost))
    }
}

struct MarkdownImageBlockView: View {
    let alt: String
    let urlString: String
    let desktopLink: DesktopLink?

    @State private var image: UIImage?
    @State private var failed = false
    @State private var showingFullScreen = false

    private var cacheKey: String {
        let host = desktopLink?.config?.serverURL.host ?? "local"
        return "\(host)|\(urlString)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let image {
                Button {
                    showingFullScreen = true
                } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 280)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            } else if failed {
                HStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .foregroundStyle(.secondary)
                    Text(alt.isEmpty ? "无法加载图片" : "无法加载图片：\(alt)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(alt.isEmpty ? "加载图片…" : "加载图片：\(alt)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }

            if !alt.isEmpty && image != nil {
                Text(alt)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: cacheKey) {
            await loadImage()
        }
        .sheet(isPresented: $showingFullScreen) {
            if let image {
                NavigationStack {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .padding(12)
                    }
                    .background(Color.black.ignoresSafeArea())
                    .navigationTitle(alt.isEmpty ? "图片预览" : alt)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showingFullScreen = false }
                        }
                    }
                }
            }
        }
    }

    private func loadImage() async {
        if let hit = MarkdownImageCache.shared.image(for: cacheKey) {
            image = hit
            return
        }
        failed = false

        // 1. data:image/...;base64,...
        if urlString.lowercased().hasPrefix("data:image/"),
           let comma = urlString.firstIndex(of: ",") {
            let b64 = String(urlString[urlString.index(after: comma)...])
            if let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
               let ui = UIImage(data: data) {
                MarkdownImageCache.shared.store(ui, for: cacheKey)
                image = ui
                return
            }
            failed = true
            return
        }

        // 2. Desktop relative `/api/...` path (requires Bearer token)
        if urlString.hasPrefix("/api/") || urlString.hasPrefix("api/") {
            guard let desktopLink else {
                failed = true
                return
            }
            let normalized = urlString.hasPrefix("/") ? urlString : "/" + urlString
            do {
                let data = try await desktopLink.fetchRawData(path: normalized)
                if let ui = UIImage(data: data) {
                    MarkdownImageCache.shared.store(ui, for: cacheKey)
                    image = ui
                } else {
                    failed = true
                }
            } catch {
                failed = true
            }
            return
        }

        // 3. Direct http(s) URL
        guard let url = URL(string: urlString) else {
            failed = true
            return
        }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let ui = UIImage(data: data) else {
                failed = true
                return
            }
            MarkdownImageCache.shared.store(ui, for: cacheKey)
            image = ui
        } catch {
            failed = true
        }
    }
}
