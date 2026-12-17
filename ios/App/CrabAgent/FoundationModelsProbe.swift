import Foundation
import os
import UIKit

#if canImport(FoundationModels)
import FoundationModels
#endif

/// Diagnostic probe for Apple's `FoundationModels` framework (`SystemLanguageModel`
/// and iOS 27+ `PrivateCloudComputeLanguageModel`). Kept isolated so the app stays
/// compatible with iOS 18.0 while letting us verify real-device availability, latency,
/// Chinese quality, `@Generable` structured output, and tool calling on iOS 26+/27+.
enum FoundationModelsProbe {
    @MainActor
    static func run(onLog: @MainActor @escaping (String) -> Void) async {
        func log(_ line: String) {
            print("[FM_PROBE] \(line)")
            onLog(line)
        }

        log("设备: \(UIDevice.current.model) · \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)")
        log("区域/语言: \(Locale.current.identifier)")

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            await runAvailable(log: log)
        } else {
            log("当前系统版本低于 iOS 26，不支持 FoundationModels。")
        }
        #else
        log("当前构建 SDK 不包含 FoundationModels。")
        #endif
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    @MainActor
    private static func runAvailable(log: @MainActor (String) -> Void) async {
        // 1. SystemLanguageModel (on-device)
        log("")
        log("── 1. SystemLanguageModel.default (端侧) ──")
        let sysModel = SystemLanguageModel.default
        log("availability: \(String(describing: sysModel.availability))")
        log("isAvailable: \(sysModel.isAvailable)")
        log("contextSize: \(sysModel.contextSize) tokens")
        log("supportsLocale(zh_CN): \(sysModel.supportsLocale(Locale(identifier: "zh_CN")))")
        log("supportsLocale(current): \(sysModel.supportsLocale(Locale.current))")
        log("supportedLanguages: \(sysModel.supportedLanguages.count) 种")
        if #available(iOS 27.0, *) {
            log("variant: \(sysModel.variant.displayName)")
            log("capabilities: \(describeCapabilities(sysModel.capabilities))")
        }

        if sysModel.isAvailable {
            // 1A: Basic Chinese Q&A
            log("")
            log("▶ 测试 1A：中文基础问答...")
            do {
                let t0 = ContinuousClock.now
                let session = LanguageModelSession(model: sysModel, instructions: "你是一个简洁的中文助手。")
                let resp = try await session.respond(to: "用一句话介绍你自己，并告诉我 17 乘以 23 等于多少。")
                let elapsed = formatDuration(t0.duration(to: .now))
                if #available(iOS 27.0, *) {
                    log("耗时 \(elapsed) | tokens: in=\(resp.usage.input.totalTokenCount) out=\(resp.usage.output.totalTokenCount) reasoning=\(resp.usage.output.reasoningTokenCount)")
                } else {
                    log("耗时 \(elapsed)")
                }
                log("回复: \(resp.content)")
            } catch {
                log("1A 失败: \(error.localizedDescription)")
            }

            // 1B: Structured output (@Generable) — CrabAgent voice note extraction scenario
            log("")
            log("▶ 测试 1B：@Generable 结构化提取（语音速记场景）...")
            do {
                let t0 = ContinuousClock.now
                let session = LanguageModelSession(model: sysModel, instructions: "从口语转写中提取待办、人名和摘要，用简体中文。")
                let transcript = "刚和张总打完电话，他说明天下午三点前要把Q4预算表发给李经理审核，顺便我自己还要把周报补完。对了，王工那边说服务器迁移下周再定。"
                let resp = try await session.respond(to: transcript, generating: ProbeVoiceNote.self)
                let elapsed = formatDuration(t0.duration(to: .now))
                if #available(iOS 27.0, *) {
                    log("耗时 \(elapsed) | tokens: in=\(resp.usage.input.totalTokenCount) out=\(resp.usage.output.totalTokenCount)")
                } else {
                    log("耗时 \(elapsed)")
                }
                log("待办: \(resp.content.todos.joined(separator: " / "))")
                log("人物: \(resp.content.people.joined(separator: "、"))")
                log("摘要: \(resp.content.summary)")
            } catch {
                log("1B 失败: \(error.localizedDescription)")
            }

            // 1C: Tool calling
            log("")
            log("▶ 测试 1C：工具调用 (Tool)...")
            do {
                let calledCity = OSAllocatedUnfairLock<String?>(initialState: nil)
                let tool = ProbeWeatherTool { city in
                    calledCity.withLock { $0 = city }
                }
                let t0 = ContinuousClock.now
                let session = LanguageModelSession(model: sysModel, tools: [tool], instructions: "需要实时天气时必须调用 get_weather 工具，然后用简短中文回答。")
                let resp = try await session.respond(to: "帮我查一下上海今天的天气。")
                let elapsed = formatDuration(t0.duration(to: .now))
                let city = calledCity.withLock { $0 }
                log("耗时 \(elapsed) | 工具触发: \(city.map { "是 (city=\($0))" } ?? "否")")
                log("回复: \(resp.content)")
            } catch {
                log("1C 失败: \(error.localizedDescription)")
            }
        } else {
            log("端侧模型当前不可用，跳过 1A/1B/1C。")
        }

        // 2. PrivateCloudComputeLanguageModel (iOS 27+)
        log("")
        log("── 2. PrivateCloudComputeLanguageModel (PCC) ──")
        if #available(iOS 27.0, *) {
            let pccModel = PrivateCloudComputeLanguageModel()
            log("availability: \(String(describing: pccModel.availability))")
            log("isAvailable: \(pccModel.isAvailable)")
            log("quotaLimitReached: \(pccModel.quotaUsage.isLimitReached)")
            log("capabilities: \(describeCapabilities(pccModel.capabilities))")

            if pccModel.isAvailable {
                do {
                    let ctx = try await pccModel.contextSize
                    let zh = try await pccModel.supportsLocale(Locale(identifier: "zh_CN"))
                    log("PCC contextSize: \(ctx) | supportsLocale(zh_CN): \(zh)")
                } catch {
                    log("PCC 元数据查询失败: \(error.localizedDescription)")
                }

                log("▶ 测试 2A：PCC 中文问答...")
                do {
                    let t0 = ContinuousClock.now
                    let session = LanguageModelSession(model: pccModel, instructions: "你是一个简洁的中文助手。")
                    let resp = try await session.respond(to: "用一句话介绍你自己，并告诉我 17 乘以 23 等于多少。")
                    let elapsed = formatDuration(t0.duration(to: .now))
                    log("耗时 \(elapsed) | tokens: in=\(resp.usage.input.totalTokenCount) out=\(resp.usage.output.totalTokenCount) reasoning=\(resp.usage.output.reasoningTokenCount)")
                    log("回复: \(resp.content)")
                } catch {
                    log("2A 失败: \(error.localizedDescription)")
                }
            } else {
                log("PCC 模型当前不可用，跳过 2A。")
            }
        } else {
            log("需要 iOS 27.0+ 才支持 PrivateCloudComputeLanguageModel。")
        }

        log("")
        log("── 测试完成 ──")
    }

    @available(iOS 27.0, *)
    private static func describeCapabilities(_ caps: LanguageModelCapabilities) -> String {
        var list: [String] = []
        if caps.contains(.vision) { list.append("vision") }
        if caps.contains(.guidedGeneration) { list.append("guidedGeneration") }
        if caps.contains(.reasoning) { list.append("reasoning") }
        if caps.contains(.toolCalling) { list.append("toolCalling") }
        return list.isEmpty ? "(none)" : list.joined(separator: ", ")
    }

    private static func formatDuration(_ d: Duration) -> String {
        let ms = Double(d.components.seconds) * 1000.0 + Double(d.components.attoseconds) / 1e15
        if ms >= 1000 {
            return String(format: "%.2fs", ms / 1000.0)
        }
        return String(format: "%.0fms", ms)
    }
    #endif
}

#if canImport(FoundationModels)
@available(iOS 26.0, *)
@Generable
private struct ProbeVoiceNote: Sendable {
    @Guide(description: "用户自己需要跟进的待办事项标题列表，动词开头")
    var todos: [String]

    @Guide(description: "提到的人名或称呼")
    var people: [String]

    @Guide(description: "一句话概括核心内容")
    var summary: String
}

@available(iOS 26.0, *)
private struct ProbeWeatherTool: Tool {
    let name = "get_weather"
    let description = "查询指定城市的实时天气"

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "城市名称，例如 上海、北京")
        var city: String
    }

    let onCalled: @Sendable (String) -> Void

    func call(arguments: Arguments) async throws -> String {
        onCalled(arguments.city)
        return "\(arguments.city)：晴，14°C，微风"
    }
}
#endif
