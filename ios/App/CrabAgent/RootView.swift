import AgentCore
import EventKit
import SwiftUI
import UIKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(SystemSchedule.self) private var schedule
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: Tab = .today
    @State private var bootstrapped = false
    @State private var showingConversations = false
    @State private var personalPath: [PersonalPage] = []
    private enum PersonalPage: Hashable { case memories, artifacts }
    @State private var ready = false

    enum Tab: Hashable { case today, chat, personal, settings }

    var body: some View {
        TabView(selection: $tab) {
            TodayView(
                onChat: startChat,
                onContinue: continueChat,
                onMemories: { tab = .personal; personalPath = [.memories] },
                onSettings: { tab = .settings }
            )
            .tabItem { Label("今天", systemImage: "sun.max") }.tag(Tab.today)
            ChatView(tab: $tab, ready: ready) { showingConversations = true }
                .sheet(isPresented: $showingConversations) { ConversationListView() }
                .tabItem { Label("助手", systemImage: "bubble.left.and.bubble.right") }.tag(Tab.chat)
            personalView
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(Tab.personal)
            settingsView
                .tabItem { Label("设置", systemImage: "gearshape") }.tag(Tab.settings)
        }
        .tint(.teal)
        .approvalSheet()
        .task {
            schedule.refresh()
            guard !bootstrapped else { return }
            bootstrapped = true
            await model.bootstrapConversations()
            ready = true
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { schedule.refresh() }
            if phase == .background { _Concurrency.Task { await model.runMemoryExtraction() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)) { _ in
            if scenePhase == .active { schedule.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if scenePhase == .active { schedule.refresh() }
        }
    }

    private func startChat() {
        if ready && !model.isRunning {
            _Concurrency.Task { await model.newConversation(); tab = .chat }
        } else { tab = .chat }
    }

    private func continueChat(_ id: String) {
        _Concurrency.Task { await model.activate(id); tab = .chat }
    }

    private var personalView: some View {
        NavigationStack(path: $personalPath) {
            List {
                NavigationLink(value: PersonalPage.memories) {
                    Label("助手记住的事", systemImage: "person.text.rectangle")
                }
                NavigationLink(value: PersonalPage.artifacts) {
                    Label("当前对话的成果", systemImage: "doc.richtext")
                }
            }
            .navigationTitle("我的")
            .navigationDestination(for: PersonalPage.self) { page in
                switch page {
                case .memories: MemoryPanelView()
                case .artifacts: ArtifactPanelView()
                }
            }
        }
    }

    private var settingsView: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("日历显示", selection: Binding(get: { schedule.mode }, set: { choice in
                        schedule.setMode(choice)
                        if choice != .off && schedule.state == .unconnected {
                            _Concurrency.Task { await schedule.connectCalendar() }
                        }
                    })) {
                        ForEach(SystemSchedule.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    if schedule.state == .blocked { Button("打开系统设置") { openAppSettings() } }
                } header: { Text("日程与隐私") } footer: {
                    Text("iOS 需要完整日历权限才能读取。基础模式仅使用忙碌时段；详情不写入记忆，也不会发送给 AI。")
                }
                Section {
                    NavigationLink(destination: ProviderSettingsView()) {
                        Label("模型设置", systemImage: "sparkles")
                    }
                }
            }.navigationTitle("设置")
        }
    }
}
