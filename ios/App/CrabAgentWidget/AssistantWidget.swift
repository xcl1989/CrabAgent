import SwiftUI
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
        Link(destination: URL(string: "crabagent://assistant")!) {
            VStack(spacing: 4) {
                Image(systemName: "sparkles").font(.title2.weight(.semibold))
                if family != .accessoryCircular {
                    Text(entry.name).font(family == .systemSmall ? .subheadline.weight(.semibold) : .headline)
                    if family == .systemMedium {
                        Text("说点什么…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .containerBackground(.background.tertiary, for: .widget)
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
        if #available(iOS 18.0, *) {
            AssistantControlWidget()
            VoiceNoteControlWidget()
        }
    }
}
