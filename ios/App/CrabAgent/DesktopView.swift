import AgentCore
import SwiftUI
import UniformTypeIdentifiers

/// "桌面" tab: the Mac executes, the phone follows and decides.
/// Everything here degrades to a clear message when the Mac is off the tailnet.
struct DesktopView: View {
    @Environment(AppModel.self) private var model
    @State private var showPairing = false
    @State private var detailTask: DesktopTask?
    @State private var confirm: DesktopRequest?

    private var link: DesktopLink { model.desktop }

    var body: some View {
        NavigationStack {
            Group {
                if !link.isPaired {
                    unpaired
                } else {
                    paired
                }
            }
            .navigationTitle("桌面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if link.isPaired {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showPairing = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("添加电脑")
                    }
                }
            }
            .sheet(isPresented: $showPairing) {
                PairingView()
                    .onDisappear { Task { await link.refresh() } }
            }
            .sheet(item: $detailTask) { task in DesktopTaskView(task: task) }
            .sheet(item: $confirm) { request in
                RequestDecisionSheet(request: request) { decision, answer in
                    Task { await decide(request, decision: decision, answer: answer) }
                }
            }
            .task(id: link.isPaired) { await link.probe(); await link.refresh() }
            .refreshable { await link.probe(); await link.refresh() }
        }
    }

    // MARK: Unpaired

    private var unpaired: some View {
        ContentUnavailableView(
            "还没有连接 Mac",
            systemImage: "desktopcomputer",
            description: Text("扫码配对后，可以把事情交给 Mac 处理，在手机上跟进进度、审批、取回成果。手机和 Mac 需在同一 Wi-Fi，或通过 Tailscale 连接。")
        )
        .overlay(alignment: .bottom) {
            Button {
                showPairing = true
            } label: {
                Label("扫码连接", systemImage: "qrcode.viewfinder").frame(maxWidth: 280)
            }
            .buttonStyle(.borderedProminent).padding(.bottom, 24)
        }
    }

    // MARK: Paired

    private var paired: some View {
        List {
            desktopsSection
            statusSection
            if let error = link.lastError {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote) }
            }
            requestsSection
            tasksSection
            Section {
                Button(role: .destructive) {
                    model.desktops.remove(model.desktops.activeID ?? UUID())
                } label: { Text("移除这台电脑") }
                    .disabled(model.desktops.activeID == nil)
            } footer: {
                Text("工作区：\(link.config?.defaultWorkspace ?? "未设置")")
            }
        }
    }

    /// Every paired desktop. Tap to make it the active one (what the "桌面"
    /// tab and notifications default to); swipe to remove.
    private var desktopsSection: some View {
        Section {
            ForEach(model.desktops.desktops) { desktop in
                Button {
                    model.desktops.setActive(desktop.id)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(desktop.name).foregroundStyle(.primary)
                            Text(desktop.link.serverURL.absoluteString).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if desktop.id == model.desktops.activeID {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                        }
                    }
                }
            }
            .onDelete { indexSet in
                for index in indexSet { model.desktops.remove(model.desktops.desktops[index].id) }
            }
        } header: { Text("已连接的电脑") } footer: {
            Text("在对话里让助手做事，它判断需要电脑时会问你要交给哪台。这里只管理连接。")
        }
    }

    private var statusSection: some View {
        Section {
            HStack {
                reachabilityDot
                Text(statusText)
                Spacer()
                if link.isRefreshing { ProgressView() }
            }
            .font(.subheadline)
        }
    }

    private var reachabilityDot: some View {
        Circle().fill(color).frame(width: 10, height: 10)
    }

    private var color: Color {
        switch link.reachability {
        case .reachable: return .green
        case .checking: return .gray
        case .unreachable: return .orange
        }
    }

    private var statusText: String {
        switch link.reachability {
        case .reachable: return "Mac 在线"
        case .checking: return "正在连接…"
        case .unreachable(let why): return "连不上 Mac（\(why)）— 请确认在同一 Wi-Fi 或已连 Tailscale"
        }
    }

    // MARK: Requests

    private var requestsSection: some View {
        Section {
            if link.requests.isEmpty {
                Text("没有等你处理的事").foregroundStyle(.secondary).font(.footnote)
            }
            ForEach(link.requests) { request in
                Button { confirm = request } label: { RequestRow(request: request) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("desktop-request-\(request.requestKey)")
            }
        } header: { Text("等你处理") }
    }

    // MARK: Tasks

    private var tasksSection: some View {
        Section {
            if link.tasks.isEmpty {
                Text("还没有任务").foregroundStyle(.secondary).font(.footnote)
            }
            ForEach(openTasks) { task in TaskRow(task: task) { detailTask = task } }
            if !doneTasks.isEmpty {
                DisclosureGroup("已完成（\(doneTasks.count)）") {
                    ForEach(doneTasks) { task in TaskRow(task: task) { detailTask = task } }
                }
            }
        } header: { Text("任务") }
    }

    private var openTasks: [DesktopTask] { link.tasks.filter(\.isOpen) }
    private var doneTasks: [DesktopTask] { link.tasks.filter { !$0.isOpen } }

    private func decide(_ request: DesktopRequest, decision: DesktopLink.Decision, answer: String) async {
        do {
            try await link.decide(request, decision: decision, answer: answer)
            await link.refresh()
        } catch let e as DesktopLinkError {
            model.lastError = e.message
        } catch {
            model.lastError = error.localizedDescription
        }
    }
}

// MARK: - Rows

private struct RequestRow: View {
    let request: DesktopRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(request.kindLabel).font(.caption.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((request.isHighRisk ? Color.red : Color.accentColor).opacity(0.15), in: Capsule())
                if request.isHighRisk {
                    Text("高风险").font(.caption.weight(.semibold)).foregroundStyle(.red)
                }
            }
            Text(request.title).font(.body).lineLimit(2)
            if let taskID = request.taskID {
                Text("任务 #\(taskID)").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

private struct TaskRow: View {
    let task: DesktopTask
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title).font(.body).lineLimit(2).foregroundStyle(.primary)
                HStack(spacing: 8) {
                    Text(task.label).font(.caption).foregroundStyle(task.isOpen ? Color.accentColor : Color.secondary)
                    if task.source == "mobile" {
                        Text("来自手机").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .accessibilityIdentifier("desktop-task-\(task.id)")
    }
}

// MARK: - Decision sheet

/// High-risk requests require a second explicit tap. Nothing is approved by
/// opening the sheet.
struct RequestDecisionSheet: View {
    let request: DesktopRequest
    let onDecide: (DesktopLink.Decision, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var answer = ""
    @State private var confirmHighRisk = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 6) {
                        Text(request.kindLabel).font(.caption.weight(.semibold))
                        if request.isHighRisk {
                            Text("高风险").font(.caption.weight(.semibold)).foregroundStyle(.red)
                        }
                    }
                    Text(request.title).font(.headline)
                    if let description = request.description, !description.isEmpty {
                        Text(description).font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    if let question = request.question, !question.isEmpty {
                        Text(question).font(.body)
                    }
                }
                if let options = request.options, !options.isEmpty {
                    Section("选项") {
                        ForEach(options) { option in
                            Button {
                                submit(.approve, option.id)
                            } label: { Text(option.label).frame(maxWidth: .infinity, alignment: .leading) }
                                .disabled(working)
                        }
                    }
                } else if request.requestType == "input" {
                    Section("你的回答") {
                        TextField("输入回答", text: $answer, axis: .vertical).lineLimit(2...6)
                        Button("提交回答") { submit(.answer, answer) }
                            .disabled(working || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                if request.requestType == "approval" {
                    Section {
                        if request.isHighRisk {
                            if !confirmHighRisk {
                                Button("这是高风险操作，我要再看一次") { confirmHighRisk = true }
                                    .foregroundStyle(.red)
                            } else {
                                Button(role: .destructive) { submit(.approve, "") } label: { Text("确认批准高风险操作") }
                            }
                        } else {
                            Button("批准") { submit(.approve, "") }
                        }
                        Button("拒绝", role: .cancel) { submit(.reject, "") }
                    } footer: {
                        Text("批准后桌面会立即继续执行；拒绝会把决定交还给 Agent。")
                    }
                }
            }
            .navigationTitle("处理请求")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(working) } }
        }
    }

    private func submit(_ decision: DesktopLink.Decision, _ value: String) {
        working = true
        onDecide(decision, value)
        dismiss()
    }
}

// MARK: - Handoff composer

struct DocumentPicker: UIViewControllerRepresentable {
    let types: [UTType]
    let onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(_ onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onPick(urls) }
    }
}
