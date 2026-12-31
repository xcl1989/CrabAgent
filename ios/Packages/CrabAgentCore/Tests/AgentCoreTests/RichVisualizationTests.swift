import Foundation
import Testing
@testable import AgentCore

@Suite("Rich Visualization & Markdown Image Parsing")
struct RichVisualizationTests {
    @Test("Parses crab-chart bar spec with object series and reference lines")
    func parsesBarChart() throws {
        let json = """
        {
          "version": 1,
          "type": "bar",
          "title": "月度营收",
          "layout": "horizontal",
          "stacked": true,
          "x": {"field": "month", "label": "月份"},
          "y": {"label": "金额", "unit": "万元", "decimals": 1},
          "series": [{"field": "rev", "name": "营收", "color": "#0f766e"}],
          "referenceLines": [{"value": 100, "label": "目标线"}],
          "data": [
            {"month": "1月", "rev": 120.5},
            {"month": "2月", "rev": 95}
          ]
        }
        """
        let spec = try CrabChartSpec.parse(json).get()
        #expect(spec.type == .bar)
        #expect(spec.title == "月度营收")
        #expect(spec.layout == .horizontal)
        #expect(spec.stacked == true)
        #expect(spec.x?.field == "month")
        #expect(spec.y?.unit == "万元")
        #expect(spec.series.count == 1)
        #expect(spec.series[0].color == "#0f766e")
        #expect(spec.referenceLines.count == 1)
        #expect(spec.data.count == 2)
    }

    @Test("Supports legacy string-array series and infers x field")
    func parsesLegacySeriesAndInfersX() throws {
        let json = """
        {
          "version": 1,
          "type": "line",
          "series": ["sales"],
          "data": [
            {"quarter": "Q1", "sales": 40},
            {"quarter": "Q2", "sales": 55}
          ]
        }
        """
        let spec = try CrabChartSpec.parse(json).get()
        #expect(spec.x?.field == "quarter")
        #expect(spec.series[0].field == "sales")
        #expect(spec.series[0].name == "sales")
    }

    @Test("Rejects unsupported version and invalid chart type")
    func rejectsInvalidChart() {
        let badVer = #"{"version":2,"type":"bar","series":["a"],"data":[{"x":"1","a":1}]}"#
        #expect(CrabChartSpec.parse(badVer) == .failure(.unsupportedVersion))

        let badType = #"{"version":1,"type":"3d-cube","series":["a"],"data":[{"x":"1","a":1}]}"#
        if case .failure(.invalidField) = CrabChartSpec.parse(badType) {
            // expected
        } else {
            Issue.record("Expected invalidField error for unknown chart type")
        }
    }

    @Test("Parses single and multi-item crab-kpi specs with decoupled sentiment")
    func parsesKpi() throws {
        let multi = """
        {
          "version": 1,
          "title": "服务监控",
          "items": [
            {
              "title": "P95 延迟",
              "value": 128,
              "unit": "ms",
              "change": "-18%",
              "trend": "down",
              "sentiment": "positive",
              "sparkline": [160, 152, 140, 128]
            }
          ]
        }
        """
        let spec = try CrabKpiSpec.parse(multi).get()
        #expect(spec.items.count == 1)
        #expect(spec.items[0].trend == .down)
        #expect(spec.items[0].effectiveSentiment == .positive)
        #expect(spec.items[0].sparkline.count == 4)
    }

    @Test("Parses crab-table, formats cells, and exports RFC-4180 CSV")
    func parsesTableAndCSV() throws {
        let json = """
        {
          "version": 1,
          "title": "项目进度",
          "columns": [
            {"field": "name", "label": "项目", "type": "text"},
            {"field": "budget", "label": "预算", "type": "currency", "unit": "¥", "decimals": 0},
            {"field": "rate", "label": "完成率", "type": "progress"}
          ],
          "data": [
            {"name": "A, 核心", "budget": 50000, "rate": 0.75}
          ],
          "scope": {"kind": "subset", "returnedRows": 1, "totalRows": 10}
        }
        """
        let spec = try CrabTableSpec.parse(json).get()
        #expect(spec.scope?.summaryText == "已展示 1 / 10 条")
        #expect(spec.formatCell(spec.data[0]["budget"], column: spec.columns[1]) == "¥50000")
        #expect(spec.formatCell(spec.data[0]["rate"], column: spec.columns[2]) == "75%")
        let csv = spec.csvString()
        #expect(csv.contains("\"A, 核心\""))
    }

    @Test("Parses crab-timeline with status validation")
    func parsesTimeline() throws {
        let json = """
        {
          "version": 1,
          "title": "发布里程碑",
          "items": [
            {"time": "10:00", "title": "构建镜像", "status": "done", "tag": "CI"},
            {"time": "10:15", "title": "灰度验证", "status": "active"}
          ]
        }
        """
        let spec = try CrabTimelineSpec.parse(json).get()
        #expect(spec.items.count == 2)
        #expect(spec.items[0].status == .done)
        #expect(spec.items[1].status == .active)
    }

    @Test("MarkdownBlockParser extracts standalone safe images and rejects javascript scheme")
    func parsesMarkdownImages() {
        let md = """
        上面是说明：
        ![销售趋势](/api/files/preview?path=charts/sales.png)
        ![恶意](javascript:alert(1))
        ![外部图](<https://example.com/a.png> "caption")
        """
        let blocks = MarkdownBlockParser.parse(md)
        #expect(blocks.contains(.image(alt: "销售趋势", url: "/api/files/preview?path=charts/sales.png")))
        #expect(blocks.contains(.image(alt: "外部图", url: "https://example.com/a.png")))
        #expect(!blocks.contains { if case .image(_, let u) = $0 { return u.contains("javascript:") }; return false })
    }
}
