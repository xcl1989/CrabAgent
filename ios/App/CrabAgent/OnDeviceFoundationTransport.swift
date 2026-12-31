import AgentCore
import Foundation
import ProviderKit
import SwiftUI

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Production `TextCompletionTransport` backed by Apple's on-device
/// `FoundationModels` (`SystemLanguageModel.default`) on iOS 26+.
///
/// Used for zero-cost, offline, zero-outbound-privacy lightweight passes
/// (voice note structuring, share-to-conclusion digests, conversation
/// auto-archive, and memory extraction). Automatically returns `nil` on
/// older OS versions or devices where Apple Intelligence is unavailable so
/// `AppModel.makeTextTransport()` cleanly falls back to cloud providers.
enum OnDeviceFoundationTransport {
    enum Failure: Error, LocalizedError {
        case unavailable
        case inputTooLarge

        var errorDescription: String? {
            switch self {
            case .unavailable: return "Apple 端侧模型当前不可用"
            case .inputTooLarge: return "文本超出端侧模型上下文上限"
            }
        }
    }

    static var isSupportedAndAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.isAvailable
        }
        #endif
        return false
    }

    static var statusDescription: String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let m = SystemLanguageModel.default
            if m.isAvailable {
                return "本机可用（\(m.contextSize) tokens）"
            }
            switch m.availability {
            case .unavailable(.appleIntelligenceNotEnabled):
                return "系统未开启 Apple Intelligence"
            case .unavailable(.deviceNotEligible):
                return "当前设备不支持端侧模型"
            case .unavailable(.modelNotReady):
                return "端侧模型正在下载准备中"
            default:
                return "当前不可用"
            }
        }
        return "需要 iOS 26 及以上系统"
        #else
        return "当前构建不包含 FoundationModels"
        #endif
    }

    static func makeIfAvailable() -> (any TextCompletionTransport)? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            guard SystemLanguageModel.default.isAvailable else { return nil }
            return LiveTransport()
        }
        #endif
        return nil
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private struct LiveTransport: TextCompletionTransport, Sendable {
        func complete(_ request: TextCompletionRequest) async throws -> String {
            let model = SystemLanguageModel.default
            guard model.isAvailable else { throw Failure.unavailable }
            // Keep prompts comfortably inside the on-device context budget; if
            // a long document exceeds capacity, fail fast so FallbackTextTransport
            // can route to the configured cloud model instead of truncating blindly.
            let maxChars = max(2500, Int(Double(model.contextSize) * 1.4))
            guard request.systemPrompt.count + request.userPrompt.count <= maxChars else {
                throw Failure.inputTooLarge
            }
            let session = LanguageModelSession(
                model: model,
                instructions: request.systemPrompt
            )
            let response = try await session.respond(to: request.userPrompt)
            return response.content
        }
    }
    #endif
}

/// Settings subpage for Apple on-device FoundationModels routing & diagnostics.
struct OnDeviceModelSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var probeLogs: [String] = []
    @State private var probing = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Label("本机端侧状态", systemImage: OnDeviceFoundationTransport.isSupportedAndAvailable ? "checkmark.seal.fill" : "cpu")
                        .foregroundStyle(OnDeviceFoundationTransport.isSupportedAndAvailable ? .teal : .secondary)
                    Spacer()
                    Text(OnDeviceFoundationTransport.statusDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            } footer: {
                Text("端侧模型运行在 iPhone 本地，零 Token 费用且不联网出站，适合语音速记结构化、分享即结论、对话自动归档与记忆提炼等轻量整理任务。")
            }

            Section {
                ForEach(AppModel.OnDeviceModelPolicy.allCases) { policy in
                    Button {
                        model.onDeviceModelPolicy = policy
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(policy.displayName)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text(policy.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.onDeviceModelPolicy == policy {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.teal)
                                    .fontWeight(.semibold)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            } header: {
                Text("调度策略")
            }

            Section {
                Button {
                    _Concurrency.Task {
                        probing = true
                        probeLogs = []
                        await FoundationModelsProbe.run { line in
                            probeLogs.append(line)
                        }
                        probing = false
                    }
                } label: {
                    HStack {
                        if probing { ProgressView().controlSize(.small) }
                        else { Image(systemName: "stethoscope") }
                        Text(probing ? "正在实测端侧模型…" : "运行端侧能力实测")
                    }
                }
                .disabled(probing)

                if !probeLogs.isEmpty {
                    Text(probeLogs.joined(separator: "\n"))
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("真机诊断")
            }
        }
        .navigationTitle("端侧整理引擎")
        .navigationBarTitleDisplayMode(.inline)
    }
}
