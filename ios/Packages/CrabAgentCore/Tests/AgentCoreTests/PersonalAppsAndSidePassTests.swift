import Foundation
import ProviderKit
import Testing
@testable import AgentCore

private final class StubPersonalAppsTransport: DesktopTransport, @unchecked Sendable {
    private let lock = NSLock()
    var handler: (@Sendable (URLRequest) throws -> (Data, Int))?

    private func currentHandler() -> (@Sendable (URLRequest) throws -> (Data, Int))? {
        lock.lock()
        defer { lock.unlock() }
        return handler
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        guard let fn = currentHandler() else { return (Data(), 500) }
        return try fn(request)
    }
}

private struct ClosureTextTransport: TextCompletionTransport {
    let run: @Sendable (TextCompletionRequest) async throws -> String
    func complete(_ request: TextCompletionRequest) async throws -> String {
        try await run(request)
    }
}

@MainActor
@Suite("Personal Apps V2, On-Device Fallback Transport & Photo Capture")
struct PersonalAppsAndSidePassTests {
    private func makeLink(transport: StubPersonalAppsTransport) -> DesktopLink {
        let store = InMemoryDesktopLinkStore()
        _ = store.save(DesktopLinkConfig(
            serverURL: URL(string: "http://100.64.0.1:5210")!,
            token: "jwt-token",
            deviceID: 2,
            deviceName: "iPhone",
            defaultWorkspace: "/tmp/ws"
        ))
        return DesktopLink(transport: transport, store: store)
    }

    @Test("Personal apps V2 list, read, row save, and controlled action preview/decide work end-to-end")
    func personalAppsEndToEnd() async throws {
        let transport = StubPersonalAppsTransport()
        transport.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/api/workbench/v2/apps" {
                return (Data(#"[{"id":"app1","title":"家庭车辆管理"}]"#.utf8), 200)
            }
            if path == "/api/workbench/v2/apps/app1" {
                let doc = """
                {
                  "id": "app1",
                  "revision": 1,
                  "dataRevision": 2,
                  "spec": {
                    "schemaVersion": 2,
                    "title": "家庭车辆管理",
                    "tables": [
                      {"id": "cars", "label": "车辆", "fields": [
                        {"id": "plate", "label": "车牌", "type": "text", "required": true},
                        {"id": "renew", "label": "续保日期", "type": "date", "required": false}
                      ]}
                    ],
                    "pages": [
                      {"id": "main", "label": "总览", "blocks": [
                        {"id": "b1", "label": "车辆列表", "kind": "records", "ref": "cars"}
                      ]}
                    ],
                    "actions": [
                      {"id": "remind", "label": "加续保日程", "kind": "calendar", "table": "cars", "titleField": "plate", "fields": ["renew"], "dateField": "renew"}
                    ]
                  },
                  "rows": {
                    "cars": [{"id": "r1", "values": {"plate": "沪A88888", "renew": "2027-02-01"}, "archived": false}]
                  }
                }
                """
                return (Data(doc.utf8), 200)
            }
            if path == "/api/workbench/v2/apps/row" {
                let updated = """
                {
                  "id": "app1",
                  "revision": 1,
                  "dataRevision": 3,
                  "spec": {"schemaVersion": 2, "title": "家庭车辆管理", "tables": [], "pages": [], "actions": []},
                  "rows": {"cars": [{"id": "r2", "values": {"plate": "沪B66666"}, "archived": false}]}
                }
                """
                return (Data(updated.utf8), 200)
            }
            if path == "/api/workbench/v2/apps/actions/preview" {
                let preview = """
                {"kind":"calendar","title":"加续保日程 · 沪A88888","body":"续保日期：2027-02-01","date":"2027-02-01","scope":"家庭车辆管理 / 车辆 · 仅当前记录","token":"tok123"}
                """
                return (Data(preview.utf8), 200)
            }
            if path == "/api/workbench/v2/apps/actions/decide" {
                let receipt = """
                {"id":"n1","kind":"calendar","actionId":"remind","rowId":"r1","at":"2026-12-31T10:00:00Z","resultId":"ev1","status":"done"}
                """
                return (Data(receipt.utf8), 200)
            }
            return (Data(), 404)
        }

        let link = makeLink(transport: transport)
        let list = try await link.fetchPersonalApps()
        #expect(list.count == 1)
        #expect(list[0].title == "家庭车辆管理")

        let doc = try await link.fetchPersonalApp(id: "app1")
        #expect(doc.activeRows(forTable: "cars").count == 1)
        #expect(doc.actions(forTable: "cars").count == 1)

        let saved = try await link.savePersonalAppRow(
            appID: "app1", revision: 1, dataRevision: 2,
            table: "cars", values: ["plate": "沪B66666"]
        )
        #expect(saved.dataRevision == 3)

        let preview = try await link.previewPersonalAppAction(
            appID: "app1", revision: 1, dataRevision: 2, actionID: "remind", rowID: "r1"
        )
        #expect(preview.token == "tok123")

        let receipt = try await link.decidePersonalAppAction(token: preview.token, approve: true)
        #expect(receipt.status == "done")
    }

    @Test("Workbench live app & snapshot decode metric, trend, rank, groups, and rows")
    func workbenchLiveSnapshotDecoding() async throws {
        let transport = StubPersonalAppsTransport()
        transport.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/api/workbench" {
                let json = """
                [
                  {
                    "id": "live1",
                    "kind": "live",
                    "title": "经营数据",
                    "revision": 3,
                    "refreshSeconds": 300,
                    "bindings": [
                      {"source": "sales", "kind": "metric", "op": "sum", "field": "amount", "caption": "累计金额"},
                      {"source": "sales", "kind": "trend", "op": "sum", "field": "amount", "caption": "分月趋势"}
                    ]
                  }
                ]
                """
                return (Data(json.utf8), 200)
            }
            if path == "/api/workbench/live1/refresh" {
                let snap = """
                {
                  "dataRevision": 9,
                  "updatedAt": "2026-12-31T16:10:00",
                  "stale": false,
                  "cached": true,
                  "content": {
                    "sales": {
                      "label": "增值服务",
                      "columns": ["city", "amount"],
                      "total": 42,
                      "sampleSize": 42,
                      "measures": {
                        "0": {"value": "1285000.5", "points": [], "matched": 42, "skipped": 0},
                        "1": {"value": null, "points": [["2026-10", "320000"], ["2026-11", "450000"]], "matched": 42, "skipped": 0}
                      },
                      "groups": {"city": [["上海", 20], ["北京", 12]]},
                      "rows": [{"city": "上海", "amount": 50000}]
                    }
                  }
                }
                """
                return (Data(snap.utf8), 200)
            }
            return (Data(), 404)
        }

        let link = makeLink(transport: transport)
        let liveApp = try await link.fetchWorkbenchLiveApp(id: "live1")
        #expect(liveApp.bindings.count == 2)
        let snap = try await link.refreshWorkbenchSnapshot(appID: "live1", revision: 3, force: false)
        let ds = snap.content["sales"]
        #expect(ds?.total == 42)
        #expect(ds?.measures["0"]?.numericValue == 1285000.5)
        #expect(ds?.measures["1"]?.points.count == 2)
        #expect(ds?.groups["city"]?.first?.label == "上海")
        #expect(ds?.rows.first?["city"] == "上海")
    }

    @Test("FallbackTextTransport uses primary on success and falls back cleanly on failure or empty output")
    func fallbackTextTransportBehavior() async throws {
        struct Boom: Error {}
        let ok = ClosureTextTransport { _ in "primary-ok" }
        let fail = ClosureTextTransport { _ in throw Boom() }
        let blank = ClosureTextTransport { _ in "   " }
        let backup = ClosureTextTransport { _ in "fallback-ok" }

        let r1 = try await FallbackTextTransport(primary: ok, fallback: backup)
            .complete(TextCompletionRequest(systemPrompt: "s", userPrompt: "u"))
        #expect(r1 == "primary-ok")

        let r2 = try await FallbackTextTransport(primary: fail, fallback: backup)
            .complete(TextCompletionRequest(systemPrompt: "s", userPrompt: "u"))
        #expect(r2 == "fallback-ok")

        let r3 = try await FallbackTextTransport(primary: blank, fallback: backup)
            .complete(TextCompletionRequest(systemPrompt: "s", userPrompt: "u"))
        #expect(r3 == "fallback-ok")
    }

    @Test("PhotoCaptureStructure parses business card, whiteboard, and receipt JSON cleanly")
    func photoCaptureTemplatesParse() throws {
        let cardJSON = """
        ```json
        {"name":"张明","company":"星云科技","title":"技术总监","phone":"13800138000","email":"zm@example.com","wechat":"zm_tech","notes":"负责 AI 平台"}
        ```
        """
        let cardOut = PhotoCaptureStructure.parse(cardJSON, template: .businessCard)
        guard case .businessCard(let card) = cardOut else {
            Issue.record("Expected businessCard output")
            return
        }
        #expect(card.name == "张明")
        #expect(card.markdownSummary().contains("星云科技"))

        let boardJSON = """
        {"topic":"Q1 架构评审","summary":"统一网关与鉴权","key_points":["移除旧 token"],"todos":[{"title":"补充压力测试","owner":"李工"}]}
        """
        let boardOut = PhotoCaptureStructure.parse(boardJSON, template: .whiteboard)
        guard case .whiteboard(let board) = boardOut else {
            Issue.record("Expected whiteboard output")
            return
        }
        #expect(board.todos.count == 1)
        #expect(board.todos[0].owner == "李工")

        let receiptJSON = """
        {"merchant":"云端咖啡","date":"2026-12-31","total_amount":68.5,"currency":"CNY","category":"餐饮","invoice_number":"INV-001","items":["美式咖啡 x2"],"notes":""}
        """
        let receiptOut = PhotoCaptureStructure.parse(receiptJSON, template: .receipt)
        guard case .receipt(let receipt) = receiptOut else {
            Issue.record("Expected receipt output")
            return
        }
        #expect(receipt.merchant == "云端咖啡")
        #expect(receipt.totalAmount == "68.5")
        #expect(receipt.jsonString().contains("\"merchant\" : \"云端咖啡\""))
    }
}
