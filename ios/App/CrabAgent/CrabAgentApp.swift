import AgentCore
import ProviderKit
import SwiftUI
import UserNotifications
#if DEBUG
import WorkStore
#endif

@main
struct CrabAgentApp: App {
    @State private var model: AppModel
    @State private var schedule: SystemSchedule
    @State private var suggestions: SuggestionCenter
    @State private var briefings: BriefingStore
    @State private var identity: AssistantIdentity
    private let notificationRouter = NotificationRouter()

    init() {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        let testRoot = env["UITEST_LOCAL_STORE"].flatMap(UUID.init(uuidString:)).map {
            FileManager.default.temporaryDirectory.appendingPathComponent("crab-ui-\($0.uuidString)", isDirectory: true)
        }
        let container = AppContainer(root: testRoot)
        #else
        let container = AppContainer()
        #endif
        let catalogURL = Bundle.main.url(forResource: "catalog", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("contracts/provider/catalog.json")
        let catalog = (try? ProviderCatalog.load(from: catalogURL)) ?? .empty
        let appModel = AppModel(catalog: catalog, container: container)

        #if DEBUG
        if testRoot != nil, env["UITEST_SEED_FOLLOWUP"] == "1" {
            _Concurrency.Task { await Self.seedFollowUp(appModel) }
        }
        #endif
        #if DEBUG
        let schedule = SystemSchedule(defaults: testRoot.flatMap { UserDefaults(suiteName: $0.lastPathComponent) } ?? .standard)
        #else
        let schedule = SystemSchedule()
        #endif
        appModel.reminderWriter = schedule
        _schedule = State(initialValue: schedule)
        #if DEBUG
        let suggestionCenter = SuggestionCenter(defaults: testRoot.flatMap { UserDefaults(suiteName: $0.lastPathComponent) } ?? .standard)
        #else
        let suggestionCenter = SuggestionCenter()
        #endif
        _suggestions = State(initialValue: suggestionCenter)
        let briefingStore = BriefingStore()
        briefingStore.modelConfigured = appModel.canChat
        briefingStore.service = BriefingService(transport: appModel.makeTextTransport())
        briefingStore.memoryProvider = { await appModel.memories.all() }
        _briefings = State(initialValue: briefingStore)
        #if DEBUG
        let identityStore = AssistantIdentity(defaults: testRoot.flatMap { UserDefaults(suiteName: $0.lastPathComponent) })
        #else
        let identityStore = AssistantIdentity()
        #endif
        _identity = State(initialValue: identityStore)
        notificationRouter.attach(suggestionCenter)
        #if DEBUG
        if let title = env["UITEST_SEED_EVENT"], !title.isEmpty {
            schedule.seedDebugEvent(title: title, clearingFirst: env["UITEST_CLEAN_EVENTS"] == "1")
        }
        #endif
        _model = State(initialValue: appModel)
    }

    #if DEBUG
    private static func seedFollowUp(_ model: AppModel) async {
        let id = "ui-test-follow-up"
        let now = Date.now
        guard (try? await model.work.commit(ConversationMutations.create(id: id, title: "核对下周交付", now: now))) != nil else { return }
        _ = await model.persist([ConversationMessage(conversationID: id, seq: 0, role: .user, content: "核对下周交付")])
        await model.setFollowUp(id, marked: true)
    }
    #endif

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(schedule)
                .environment(suggestions)
                .environment(briefings)
                .environment(identity)
        }
    }
}
