import Foundation
import Testing

@testable import ProviderKit

/// Cross-platform contract. Reads the same file as
/// `tests/test_tool_call_stream.py` on desktop; both must agree.
private let fixtureURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()  // ProviderKitTests
    .deletingLastPathComponent()  // Tests
    .deletingLastPathComponent()  // CrabAgentCore
    .deletingLastPathComponent()  // Packages
    .deletingLastPathComponent()  // ios
    .deletingLastPathComponent()  // repo root
    .appendingPathComponent("contracts/stream/tool_calls.json")

struct Fixture: Decodable {
    struct Case: Decodable {
        let name: String
        let fragments: [Fragment]
        let expected: Expected
    }
    struct Fragment: Decodable {
        let index: Int?
        let id: String?
        let name: String?
        let arguments: String?
    }
    struct Expected: Decodable {
        let calls: [ExpectedCall]
        let ambiguous: Bool
    }
    struct ExpectedCall: Decodable {
        let id: String
        let name: String
        let arguments: String
    }
    let cases: [Case]
}

private func loadFixture() throws -> [Fixture.Case] {
    let data = try Data(contentsOf: fixtureURL)
    return try JSONDecoder().decode(Fixture.self, from: data).cases
}

@Test("Swift assembler agrees with the shared contract fixture", arguments: try loadFixture())
func contractCases(_ fixtureCase: Fixture.Case) throws {
    var assembler = ToolCallAssembler()
    for fragment in fixtureCase.fragments {
        assembler.add(ToolCallFragment(index: fragment.index, id: fragment.id, name: fragment.name, argumentsDelta: fragment.arguments ?? ""))
    }
    let result = assembler.finish()
    #expect(result.ambiguous == fixtureCase.expected.ambiguous, "\(fixtureCase.name): ambiguous")
    if result.ambiguous {
        #expect(result.calls.allSatisfy { $0.argumentsJSON.isEmpty }, "\(fixtureCase.name): ambiguous output must not carry arguments")
    } else {
        #expect(result.calls.map(\.id) == fixtureCase.expected.calls.map(\.id), Comment(rawValue: fixtureCase.name))
        #expect(result.calls.map(\.name) == fixtureCase.expected.calls.map(\.name), Comment(rawValue: fixtureCase.name))
        #expect(result.calls.map(\.argumentsJSON) == fixtureCase.expected.calls.map(\.arguments), Comment(rawValue: fixtureCase.name))
    }
}

@Test("snapshot wins over deltas when names agree; mismatch is ambiguous")
func snapshotReconcile() {
    var assembler = ToolCallAssembler()
    assembler.add(ToolCallFragment(index: 0, id: "call_a", name: "read_document", argumentsDelta: "{\"document_id\":"))
    let deltas = assembler.finish()
    let snapshot = [ToolCallAssembler.AssembledCall(id: "call_a", name: "read_document", argumentsJSON: "{\"document_id\":\"doc1\"}")]
    let ok = assembler.reconcile(snapshot: snapshot, deltaResult: deltas, finishReason: "tool_calls")
    #expect(!ok.ambiguous)
    #expect(ok.calls.first?.argumentsJSON == "{\"document_id\":\"doc1\"}")

    let wrong = [ToolCallAssembler.AssembledCall(id: "call_a", name: "search_document", argumentsJSON: "{}")]
    let bad = assembler.reconcile(snapshot: wrong, deltaResult: deltas, finishReason: "tool_calls")
    #expect(bad.ambiguous)
}
