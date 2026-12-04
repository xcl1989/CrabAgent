import AgentCore
import SwiftUI
import UniformTypeIdentifiers
import WorkStore

struct AssistantAutoSend: Identifiable {
    let id = UUID()
    let conversationID: String
    let text: String
}

struct ChatView: View {
    @Environment(AppModel.self) private var model
    @Binding var tab: RootView.Tab
    let ready: Bool
    @Binding var autoSend: AssistantAutoSend?
    let onConversations: () -> Void
    @State private var turn: _Concurrency.Task<Void, Never>?
    @State private var viewModel: ChatViewModel?
    @State private var showingImporter = false
    @State private var importError: String?
    @State private var fetchingPage = false
    @FocusState private var composerFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if model.transcript.isEmpty {
                                if model.documents.isEmpty { header } else { documentHeader }
                            } else if let first = model.documents.first, model.documents.count == 1 {
                                // A shared document with a digest stays visible above the
                                // chat so the conclusion is one scroll away.
                                if let summary = first.autoSummary, !summary.isEmpty {
                                    DigestCard(documentName: first.displayName, summary: summary, isGenerating: false, modelConfigured: model.canChat) { text in
                                        model.draft = text
                                        composerFocused = true
                                    }
                                }
                            }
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
                    .accessibilityLabel("对话列表").disabled(model.isRunning || model.isImportingShare || turn != nil || !ready)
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
            .task(id: autoSend?.id) {
                guard let request = autoSend else { return }
                do { try await _Concurrency.Task.sleep(for: .milliseconds(250)) } catch { return }
                guard autoSend?.id == request.id else { return }
                autoSend = nil
                // A later share or manual switch must not auto-send its draft.
                guard model.activeConversationID == request.conversationID, model.draft == request.text,
                      !model.isRunning, turn == nil else { return }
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
        }.buttonStyle(.bordered).disabled(!ready || model.isRunning || model.isImportingShare || !model.draft.isEmpty)
    }

    private var documentHeader: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("文件已就绪").font(.title2.bold())
                Text("只有你发消息时，文件才会发给模型。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let first = model.documents.first, model.documents.count == 1 {
                DigestCard(
                    documentName: first.displayName,
                    summary: first.autoSummary,
                    isGenerating: model.digestingDocuments.contains(first.id),
                    modelConfigured: model.canChat
                ) { text in
                    model.draft = text
                    composerFocused = true
                }
            } else {
                ForEach(model.documents) { doc in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(doc.displayName).font(.subheadline.weight(.semibold))
                        if let s = doc.autoSummary { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    }.themeCard(inset: 12)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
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
                            .disabled(model.isRunning || model.isImportingShare)
                    }
                    .font(.caption).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.quaternary, in: Capsule())
                }
            }.padding(.horizontal)
        }.padding(.vertical, 6)
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let url = HTMLTextExtractor.firstURL(in: model.draft) {
                HStack {
                    Label("识别到链接", systemImage: "link").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        _Concurrency.Task { await readPage(url) }
                    } label: {
                        Label(fetchingPage ? "正在读取…" : "读取网页", systemImage: "arrow.down.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .disabled(fetchingPage || model.isRunning || model.isImportingShare)
                    .accessibilityIdentifier("read-web-page")
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.teal.opacity(0.08), in: Capsule())
                .padding(.horizontal, 8)
                .transition(.opacity)
            }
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
                }.disabled(model.isRunning || model.isImportingShare || !ready).accessibilityLabel("添加文件")
                TextField("说点什么", text: Binding(get: { model.draft }, set: { model.draft = $0 }), axis: .vertical)
                    .textFieldStyle(.plain).lineLimit(1...5).focused($composerFocused)
                    .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityIdentifier("chat-composer")
                Button(action: send) {
                    Image(systemName: turn != nil ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .font(.title2).frame(width: 44, height: 44)
                }
                .disabled(turn == nil && (!ready || model.isImportingShare || !model.canChat || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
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

    /// Paste a link → fetch → import as a text document → digest. The URL
    /// is removed from the draft so a follow-up "总结一下" does not resend
    /// the link as the question.
    private func readPage(_ url: URL) async {
        guard !fetchingPage, model.canChat || true else { return }
        fetchingPage = true
        defer { fetchingPage = false }
        do {
            let page = try await WebPageFetcher().fetch(url)
            let doc = try await model.importWebPage(page)
            model.draft = ""
            importError = nil
            _Concurrency.Task { await model.digestDocument(doc) }
        } catch WebPageFetcher.Failure.http(let code) {
            importError = "网页返回了 \(code)，可能需要登录或是站内限制。"
        } catch WebPageFetcher.Failure.unreadable {
            importError = "这个网页没有可读的正文（可能是图片、视频或需要登录）。"
        } catch WebPageFetcher.Failure.tooLarge {
            importError = "网页内容超过 5 MB。"
        } catch {
            importError = "读取网页失败：\(error.localizedDescription)"
        }
    }

    private func send() {
        if let turn { turn.cancel(); return }
        let text = model.draft
        guard ready, !model.isImportingShare, model.canChat, let viewModel, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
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
        case .handoff(let summary, let choices, let decided):
            HandoffCard(summary: summary, choices: choices, decided: decided)
        }
    }
}


/// Inline "hand this to your Mac" card. Lists the paired computers as plain
/// buttons; tapping one sends. No modal, no second sheet.
struct HandoffCard: View {
    let summary: String
    let choices: [AppModel.TranscriptItem.HandoffChoice]
    let decided: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("交给电脑处理", systemImage: "desktopcomputer")
                .font(.subheadline.weight(.semibold))
            Text(summary).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
            if decided {
                Label("已处理", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
            } else if choices.isEmpty {
                Label("没有已连接的电脑", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                VStack(spacing: 6) {
                    ForEach(choices) { choice in
                        Button {
                            NotificationCenter.default.post(name: .crabHandoffPicked, object: choice.id)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(choice.name).foregroundStyle(.primary)
                                    Text(choice.address).font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.circle.fill").foregroundStyle(.teal)
                            }
                            .padding(10)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("handoff-pick-\(choice.name)")
                    }
                }
                Button("取消") {
                    NotificationCenter.default.post(name: .crabHandoffPicked, object: nil)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
