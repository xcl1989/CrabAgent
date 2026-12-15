import ActivityKit
import SwiftUI
import WidgetKit

/// Lock Screen & Dynamic Island presentation for an active background voice
/// memo or meeting recording session.
struct VoiceRecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceRecordingActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(context.state.isRecording ? Color.red : Color.orange)
                        .frame(width: 9, height: 9)
                    Text(context.attributes.modeTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if context.state.isRecording {
                        Text(context.state.startedAt, style: .timer)
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.red)
                    } else {
                        Text("收尾中…")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                Text(context.state.preview.isEmpty ? "正在本机离线转写，点此返回查看…" : context.state.preview)
                    .font(.subheadline)
                    .lineLimit(2)
                    .foregroundStyle(context.state.preview.isEmpty ? .secondary : .primary)
                if context.state.charCount > 0 {
                    Text("已转写约 \(context.state.charCount) 字")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(14)
            .widgetURL(URL(string: "crabagent://voice")!)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.modeTitle, systemImage: "waveform")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.isRecording {
                        Text(context.state.startedAt, style: .timer)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.red)
                    } else {
                        Text("收尾中")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(context.state.preview.isEmpty ? "正在录音并实时转写…" : context.state.preview)
                            .font(.caption)
                            .lineLimit(2)
                        if context.state.charCount > 0 {
                            Text("已识别 \(context.state.charCount) 字 · 点此返回结束并整理")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
            } compactTrailing: {
                if context.state.isRecording {
                    Text(context.state.startedAt, style: .timer)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(maxWidth: 48)
                } else {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(.orange)
                }
            } minimal: {
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
            }
            .widgetURL(URL(string: "crabagent://voice")!)
        }
    }
}
