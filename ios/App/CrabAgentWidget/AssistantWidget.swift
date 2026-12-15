import SwiftUI
import UIKit
import WidgetKit

/// One-tap entry to the assistant from Lock Screen / Home Screen.
/// Name and subtitle come from the app's shared defaults so the widget
/// says what the user calls their assistant.
struct AssistantEntry: TimelineEntry { let date: Date; let name: String }

struct AssistantProvider: TimelineProvider {
    private func name() -> String {
        let defaults = UserDefaults(suiteName: "group.com.crabagent.ios")
        let n = defaults?.string(forKey: "assistantName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return n.isEmpty ? "助理" : n
    }
    func placeholder(in context: Context) -> AssistantEntry { .init(date: .now, name: name()) }
    func getSnapshot(in context: Context, completion: @escaping (AssistantEntry) -> Void) { completion(.init(date: .now, name: name())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AssistantEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: .now, name: name())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct AssistantWidgetView: View {
    let entry: AssistantEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(for: .widget) {
                if family == .accessoryCircular || family == .accessoryRectangular {
                    Color.clear
                } else {
                    Color(uiColor: .secondarySystemGroupedBackground)
                }
            }
            .widgetURL(URL(string: "crabagent://assistant")!)
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "sparkles").font(.title3.weight(.semibold))
            }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.headline)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name).font(.headline).lineLimit(1)
                    Text("轻点开始对话").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
        case .systemMedium:
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.teal.opacity(0.16))
                        .frame(width: 48, height: 48)
                    Image(systemName: "sparkles")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.teal)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text("点这里直接提问、整理待办或交办任务…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        default:
            VStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.teal)
                Text(entry.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
        }
    }
}

struct AssistantWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.crabagent.ios.assistant", provider: AssistantProvider()) { entry in
            AssistantWidgetView(entry: entry)
        }
        .configurationDisplayName("找助理")
        .description("一键打开助理，直接说你要做的事。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct CrabAgentWidgetBundle: WidgetBundle {
    var body: some Widget {
        AssistantWidget()
        TodoWidget()
        DesktopStatusWidget()
        DesktopTaskLiveActivity()
        VoiceRecordingLiveActivity()
        if #available(iOS 18.0, *) {
            AssistantControlWidget()
            VoiceNoteControlWidget()
            ScanDocumentControlWidget()
        }
    }
}
