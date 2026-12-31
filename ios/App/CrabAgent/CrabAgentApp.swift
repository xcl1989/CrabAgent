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
    @State private var contacts: SystemContacts
    @State private var location: SystemLocation
    @State private var suggestions: SuggestionCenter
    @State private var briefings: BriefingStore
    @State private var identity: AssistantIdentity
    @State private var scriptTrust: SkillScriptTrustStore
    private let notificationRouter = NotificationRouter()
    private let shareInbox: ShareInbox?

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
        #if DEBUG
        if let testRoot {
            let inbox = ShareInbox(root: testRoot.appendingPathComponent("ShareInbox", isDirectory: true))
            shareInbox = inbox
            if env["UITEST_SEED_SHARE"] == "1" {
                try? inbox.enqueue(data: Data("Share sample 8452".utf8), kind: .text, name: "分享验收.txt")
            }
        } else {
            shareInbox = try? ShareInbox.shared()
        }
        #else
        shareInbox = try? ShareInbox.shared()
        #endif
        let catalogURL = Bundle.main.url(forResource: "catalog", withExtension: "json")
            ?? URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("contracts/provider/catalog.json")
        let catalog = (try? ProviderCatalog.load(from: catalogURL)) ?? .empty
        // UI tests use the same isolated defaults suite as everything else so
        // the pairing survives a relaunch inside one test (the Keychain has no
        // entitlement on unsigned simulator builds).
        let appModel = AppModel(
            catalog: catalog, container: container,
            desktop: testRoot.map { root in
                DesktopLink(store: DefaultsDesktopLinkStore(defaults: UserDefaults(suiteName: root.lastPathComponent) ?? .standard))
            },
            desktops: testRoot.map { root in
                DesktopManager(store: DefaultsDesktopManagerStore(
                    defaults: UserDefaults(suiteName: root.lastPathComponent) ?? .standard
                ))
            }
        )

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
        appModel.calendarWriter = schedule
        appModel.calendarReader = schedule
        appModel.freeSlotProvider = schedule
        appModel.reminderReader = schedule
        let systemContacts = SystemContacts()
        let systemLocation = SystemLocation()
        appModel.contactSearcher = systemContacts
        appModel.locationProvider = systemLocation
        _schedule = State(initialValue: schedule)
        _contacts = State(initialValue: systemContacts)
        _location = State(initialValue: systemLocation)
        // On-device skill scripts. The interpreter is only present in builds
        // where ios/scripts/prepare_python.sh has run; without it the
        // `run_skill_script` tool is simply not offered.
        appModel.scriptRunner = Self.makeScriptRunner()
        // On-device Apple FoundationModels for offline / zero-cost side passes.
        appModel.onDeviceTextTransportProvider = { OnDeviceFoundationTransport.makeIfAvailable() }
        #if DEBUG
        let suggestionCenter = SuggestionCenter(defaults: testRoot.flatMap { UserDefaults(suiteName: $0.lastPathComponent) } ?? .standard)
        #else
        let suggestionCenter = SuggestionCenter()
        #endif
        _suggestions = State(initialValue: suggestionCenter)
        let briefingStore = BriefingStore()
        briefingStore.isModelConfigured = { appModel.canChat }
        briefingStore.serviceFactory = { BriefingService(transport: appModel.makeTextTransport()) }
        briefingStore.memoryProvider = { await appModel.memories.all() }
        _briefings = State(initialValue: briefingStore)
        #if DEBUG
        let identityStore = AssistantIdentity(defaults: testRoot.flatMap { UserDefaults(suiteName: $0.lastPathComponent) })
        let trustStore = SkillScriptTrustStore(defaults: testRoot.flatMap { UserDefaults(suiteName: $0.lastPathComponent) } ?? .standard)
        #else
        let identityStore = AssistantIdentity()
        let trustStore = SkillScriptTrustStore()
        #endif
        _identity = State(initialValue: identityStore)
        _scriptTrust = State(initialValue: trustStore)
        notificationRouter.attach(suggestionCenter)
        #if DEBUG
        if let title = env["UITEST_SEED_EVENT"], !title.isEmpty {
            schedule.seedDebugEvent(title: title, clearingFirst: env["UITEST_CLEAN_EVENTS"] == "1")
        }
        #endif
        _model = State(initialValue: appModel)
    }

    /// Locates the bundled interpreter. Returns nil in builds without it so the
    /// rest of the app keeps working and the tool is just not registered.
    private static func makeScriptRunner() -> (any ScriptRunner)? {
        guard let home = Bundle.main.url(forResource: "python", withExtension: nil),
              let packages = Bundle.main.url(forResource: "app_packages", withExtension: nil) else {
            return nil
        }
        return PythonScriptRunner(pythonHome: home, appPath: packages)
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
            RootView(shareInbox: shareInbox)
                .environment(model)
                .environment(schedule)
                .environment(contacts)
                .environment(location)
                .environment(suggestions)
                .environment(briefings)
                .environment(identity)
                .environment(scriptTrust)
        }
    }
}
