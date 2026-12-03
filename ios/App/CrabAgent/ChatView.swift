import AgentCore
import SwiftUI
import UniformTypeIdentifiers
import WorkStore

struct ChatView: View {
    @Environment(AppModel.self) private var model
    @Binding var tab: RootView.Tab
    let ready: Bool
    /// Bumped by the owner when a Siri request should be sent as-is.
    /// The draft is already populated; this only triggers the send.
    var autoSendToken: Int = 0
    let onConversations: () -> Void
    @State private var turn: _Concurrency.Task<Void, Never>?
    @State private var viewModel: ChatViewModel?
    @State private var showingImporter = false
    @State private var importError: String?
    @FocusState private var composerFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if model.transcript.isEmpty { header }
                            ForEach(model.transcript) { item in
                                TranscriptRow(item: item)
                                    .id(item.id)
                            }
                            if let error = model.lastError {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        .padding()
                        .contentShape(Rectangle())
                    }
                    .onTapGesture { composerFocused = false }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: model.transcriptRevision) { _, _ in
                        if let last = model.transcript.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                Divider()
                if !model.documents.isEmpty {
                    documentStrip
                }
                composer
            }
            .navigationTitle(model.activeConversation?.title ?? "新对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        onConversations()
                    } label: {
                        Label("对话列表", systemImage: "sidebar.left").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("对话列表").disabled(model.isRunning || turn != nil || !ready)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let conversation = model.activeConversation, conversation.lastMessageSeq > 0 || !conversation.documentIDs.isEmpty {
                    HStack {
                        Spacer()
                        Button {
                            _Concurrency.Task {
                                if !(await model.setFollowUp(conversation.id, marked: conversation.followUp != true)) {
                                    model.lastError = "没有更改跟进状态，请再试一次。"
                                }
                            }
                        } label: {
                            Label(conversation.followUp == true ? "跟进中" : "标记跟进",
                                  systemImage: conversation.followUp == true ? "flag.fill" : "flag")
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }.accessibilityIdentifier("chat-follow-up")
                    }.padding(.horizontal, 16).background(.background)
                }
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.pdf, .plainText, .text, .json, .commaSeparatedText], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    _Concurrency.Task {
                        do { _ = try await model.importDocument(from: url); importError = nil }
                        catch { importError = "导入失败：\(error)" }
                    }
                case .failure(let error):
                    importError = "导入失败：\(error.localizedDescription)"
                }
            }
            .alert("导入", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(importError ?? "") }
            .task {
                if viewModel == nil { viewModel = ChatViewModel(model: model) }
            }
            .task(id: autoSendToken) {
                // Siri handed us a sentence: send it once the model is usable.
                guard autoSendToken > 0, ready, model.canChat, !model.isRunning else { return }
                let text = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                try? await _Concurrency.Task.sleep(for: .milliseconds(250))
                send()
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("今天有什么要交给我？").font(.title2.bold())
            Text("可以先写下来，再决定要不要交给助手。")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                suggestion("整理工作", icon: "list.bullet.clipboard", draft: "帮我把下面这些事整理成待办：")
                suggestion("请助手记住", icon: "checkmark.bubble", draft: "请记住：")
                suggestion("安排提醒", icon: "bell", draft: "请提醒我：")
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
    }

    private func suggestion(_ title: LocalizedStringKey, icon: String, draft: String) -> some View {
        Button {
            model.draft = draft
            composerFocused = true
        } label: {
            Label(title, systemImage: icon).frame(minHeight: 44, alignment: .leading)
        }.buttonStyle(.bordered).disabled(!ready || model.isRunning || !model.draft.isEmpty)
    }

    private var documentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.documents) { doc in
                    HStack(spacing: 4) {
                        Label(doc.displayName, systemImage: "doc.fill")
                        Button {
                            _Concurrency.Task { await removeDocument(doc) }
                        } label: { Image(systemName: "xmark.circle.fill").font(.caption2) }
                            .accessibilityLabel("移除文档 \(doc.displayName)")
                            .disabled(model.isRunning)
                    }
                    .font(.caption).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                }
            }.padding(.horizontal)
        }.padding(.vertical, 6)
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if !model.canChat {
                HStack {
                    Text("聊天需要连接模型；日程和快捷提醒不用。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("去设置") { tab = .settings }.font(.footnote.weight(.semibold))
                }.padding(.horizontal)
            }
            HStack(spacing: 8) {
                Button { showingImporter = true } label: {
                    Image(systemName: "plus.circle.fill").font(.title2).frame(width: 44, height: 44)
                }.disabled(model.isRunning || !ready).accessibilityLabel("添加文件")
                TextField("说点什么", text: Binding(get: { model.draft }, set: { model.draft = $0 }), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...5).focused($composerFocused)
                    .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("chat-composer")
                Button(action: send) {
                    Image(systemName: turn != nil ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.title2).frame(width: 44, height: 44)
                }
                .disabled(turn == nil && (!ready || !model.canChat || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                .accessibilityLabel(turn != nil ? "停止回复" : "发送")
            }.padding(.horizontal, 8)
        }.padding(.vertical, 6)
    }

    /// Unbind a document from the active conversation. The file is deleted
    /// only when no other conversation references it; the store tells us
    /// by returning a path.
    private func removeDocument(_ doc: ImportedDocument) async {
        guard let conversationID = model.activeConversationID else { return }
        let detached = try? await model.work.commit(ConversationMutations.detachDocument(
            conversationID: conversationID, documentID: doc.id
        ))
        if let path = detached ?? nil { model.container.removeImported(relativePaths: [path]) }
        await model.reloadActive()
    }

    private func send() {
        if let turn { turn.cancel(); return }
        let text = model.draft
        guard ready, model.canChat, let viewModel, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.draft = ""
        composerFocused = false
        turn = _Concurrency.Task {
            await viewModel.send(text)
            turn = nil
        }
    }
}

private struct TranscriptRow: View {
    let item: AppModel.TranscriptItem

    var body: some View {
        switch item.kind {
        case .user(let text):
            HStack { Spacer(); Text(text).padding(10).background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12)) }
        case .assistant(let text, _):
            Group {
                if text.isEmpty {
                    Label("正在处理", systemImage: "ellipsis").foregroundStyle(.secondary)
                } else {
                    Text(text).textSelection(.enabled)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            EmptyView()
        case .system(let text):
            Text(text).font(.footnote).foregroundStyle(.secondary)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
