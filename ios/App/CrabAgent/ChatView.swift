import AgentCore
import PhotosUI
import ProviderKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import WorkStore

struct AssistantAutoSend: Identifiable {
    let id = UUID()
    let conversationID: String
    let text: String
}

struct ChatView: View {
    @Environment(AppModel.self) private var model
    @Environment(AssistantIdentity.self) private var identity
    @Binding var tab: RootView.Tab
    let ready: Bool
    @Binding var autoSend: AssistantAutoSend?
    var openScanRequest: Int = 0
    let onConversations: () -> Void
    var onOpenProviders: (() -> Void)? = nil

    @State private var turn: _Concurrency.Task<Void, Never>?
    @State private var viewModel: ChatViewModel?
    @State private var showingImporter = false
    @State private var showingPhotos = false
    @State private var showingCamera = false
    @State private var showingScanner = false
    @State private var showingModelPicker = false
    @State private var handoffDraftText: String?
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var previewDocument: ImportedDocument?
    @State private var previewImageURL: URL?
    @State private var importError: String?
    @State private var fetchingPage = false
    @State private var recorder = VoiceRecorder()
    @State private var dictationBaseDraft = ""
    @State private var capturingChat = false
    @State private var captureNotice: String?
    @State private var captureDismissTask: _Concurrency.Task<Void, Never>?
    @State private var isNearBottom = true
    @State private var needsInitialScroll = true
    @State private var isPerformingInitialScroll = false
    @State private var prependingOlder = false
    @State private var initialScrollTask: _Concurrency.Task<Void, Never>?
    @State private var activeLiveConversationID: String?
    @FocusState private var composerFocused: Bool

    private var streamingAssistantID: UUID? {
        guard model.isRunning else { return nil }
        return model.liveItems.last {
            if case .assistant = $0.kind { return true }
            return false
        }?.id
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if model.transcript.isEmpty {
                                if model.documents.isEmpty { header } else { documentHeader }
                            } else if let first = model.documents.first, model.documents.count == 1 {
                                if let summary = first.autoSummary, !summary.isEmpty {
                                    DigestCard(documentName: first.displayName, summary: summary, isGenerating: false, modelConfigured: model.canChat) { text in
                                        model.draft = text
                                        composerFocused = true
                                    }
                                }
                            }
                            if model.hasOlderTranscript {
                                Group {
                                    if model.isLoadingOlderTranscript {
                                        HStack(spacing: 8) {
                                            ProgressView().controlSize(.small)
                                            Text("正在加载更早消息…")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Button {
                                            _Concurrency.Task { await loadOlderTranscript(proxy: proxy) }
                                        } label: {
                                            Label("加载更早消息", systemImage: "arrow.up.circle")
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .onAppear {
                                    guard !needsInitialScroll && !isPerformingInitialScroll && !model.isLoadingOlderTranscript && !isNearBottom else { return }
                                    _Concurrency.Task { await loadOlderTranscript(proxy: proxy) }
                                }
                            }
                            ForEach(model.transcript) { item in
                                TranscriptRow(
                                    item: item,
                                    isStreaming: item.id == streamingAssistantID,
                                    imageURLFor: { model.container.imageAttachments.url(for: $0) },
                                    onTapImage: { previewImageURL = $0 },
                                    onHandoffText: { text in
                                        if model.desktops.hasDesktop || model.desktop.isPaired {
                                            handoffDraftText = text
                                        } else {
                                            tab = .desktop
                                        }
                                    },
                                    onEditResend: { text in
                                        model.draft = text
                                        composerFocused = true
                                    },
                                    onRegenerate: canRegenerate(item) ? { regenerateLast() } : nil
                                )
                                .id(item.id)
                            }
                            if let error = model.lastError {
                                HStack(spacing: 8) {
                                    Label(error, systemImage: "exclamationmark.triangle")
                                        .font(.footnote).foregroundStyle(.orange)
                                    Spacer(minLength: 4)
                                    Button("关闭") { model.lastError = nil }
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Color.clear
                                .frame(height: 1)
                                .id("chat-bottom")
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                    }
                    .defaultScrollAnchor(.bottom, for: .initialOffset)
                    .simultaneousGesture(
                        TapGesture().onEnded {
                            if composerFocused { composerFocused = false }
                        }
                    )
                    .scrollDismissesKeyboard(.interactively)
                    .onScrollGeometryChange(for: Bool.self) { geo in
                        let maxOffset = max(0, geo.contentSize.height - geo.containerSize.height)
                        return (maxOffset - geo.contentOffset.y) <= 120
                    } action: { _, near in
                        guard !needsInitialScroll && !isPerformingInitialScroll else { return }
                        isNearBottom = near
                    }
                    .onAppear {
                        if needsInitialScroll && !model.transcript.isEmpty {
                            performInitialScrollToBottom(proxy)
                        }
                    }
                    .onChange(of: model.activeConversationID) { _, _ in
                        needsInitialScroll = true
                        isNearBottom = true
                        if !model.transcript.isEmpty {
                            performInitialScrollToBottom(proxy)
                        }
                    }
                    .onChange(of: model.transcriptRevision) { _, _ in
                        if model.isRunning {
                            syncAssistantLiveActivity()
                        }
                        guard !prependingOlder else { return }
                        if needsInitialScroll {
                            guard !model.transcript.isEmpty else { return }
                            performInitialScrollToBottom(proxy)
                            return
                        }
                        guard isNearBottom, !model.transcript.isEmpty else { return }
                        if model.isRunning {
                            proxy.scrollTo("chat-bottom", anchor: .bottom)
                        } else {
                            withAnimation(.easeOut(duration: 0.2)) {
                                proxy.scrollTo("chat-bottom", anchor: .bottom)
                            }
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !needsInitialScroll && !isPerformingInitialScroll && !isNearBottom && !model.transcript.isEmpty {
                            Button {
                                isNearBottom = true
                                withAnimation(.easeOut(duration: 0.25)) {
                                    proxy.scrollTo("chat-bottom", anchor: .bottom)
                                }
                            } label: {
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 36, height: 36)
                                    .background(.ultraThinMaterial, in: Circle())
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("回到底部")
                            .accessibilityIdentifier("chat-scroll-bottom")
                            .padding(.trailing, 16)
                            .padding(.bottom, 10)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    }
                    .animation(.easeInOut(duration: 0.18), value: isNearBottom)
                }
                if shouldShowCaptureBanner { chatCaptureBanner }
                if let captureNotice {
                    Text(captureNotice).font(.caption).foregroundStyle(.teal).padding(.vertical, 4)
                }
                if !model.documents.isEmpty { documentStrip }
                if !model.pendingAttachments.isEmpty { stagedAttachmentStrip }
                composer
            }
            .navigationTitle(model.activeConversation?.title ?? "新对话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { onConversations() } label: {
                        Label("对话列表", systemImage: "sidebar.left").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("对话列表")
                    .disabled(model.isRunning || model.isImportingShare || turn != nil || !ready)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        composerFocused = false
                        _Concurrency.Task { await model.newConversation() }
                    } label: {
                        Label("新建对话", systemImage: "square.and.pencil").labelStyle(.iconOnly)
                    }
                    .accessibilityLabel("新建对话")
                    .accessibilityIdentifier("chat-new-conversation")
                    .disabled(
                        model.isRunning || model.isImportingShare || turn != nil || !ready
                            || (model.transcript.isEmpty && model.documents.isEmpty)
                    )
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { topControlStrip }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [
                    .pdf, .plainText, .text, .json, .commaSeparatedText, .image,
                    UTType(filenameExtension: "docx") ?? .data,
                    UTType(filenameExtension: "xlsx") ?? .data,
                    UTType(filenameExtension: "pptx") ?? .data,
                    UTType(filenameExtension: "eml") ?? .data,
                ],
                allowsMultipleSelection: false
            ) { handleFileImport($0) }
            .onChange(of: openScanRequest) { _, v in
                if v > 0, DocumentScannerView.isSupported {
                    showingScanner = true
                }
            }
            .photosPicker(isPresented: $showingPhotos, selection: $selectedPhotos, maxSelectionCount: 3, matching: .images)
            .onChange(of: selectedPhotos) { _, items in
                guard !items.isEmpty else { return }
                _Concurrency.Task { await loadPickedPhotos(items) }
            }
            .fullScreenCover(isPresented: $showingCamera) {
                CameraPhotoPicker { data in stageImageData(data) }
            }
            .fullScreenCover(isPresented: $showingScanner) {
                DocumentScannerView(
                    onScanPDF: { url in
                        _Concurrency.Task {
                            do {
                                let doc = try await model.importDocument(from: url)
                                _Concurrency.Task { await model.digestDocument(doc) }
                            } catch {
                                importError = "导入扫描件失败：\(error.localizedDescription)"
                            }
                        }
                    },
                    onError: { importError = $0 }
                )
            }
            .sheet(isPresented: $showingModelPicker) {
                QuickModelPickerSheet {
                    if let onOpenProviders { onOpenProviders() } else { tab = .settings }
                }
            }
            .sheet(item: Binding(
                get: { handoffDraftText.map { HandoffSheetItem(text: $0) } },
                set: { if $0 == nil { handoffDraftText = nil } }
            )) { item in
                DesktopHandoffSheet(
                    desktopID: model.desktops.activeID,
                    initialMessage: item.text
                ) { _ in
                    showTransientCaptureNotice("已交办给 Mac 处理，可在「桌面」查看进度。")
                }
            }
            .sheet(item: $previewDocument) { doc in
                DocumentPreviewSheet(document: doc) { stageImageData($0) }
            }
            .sheet(item: Binding(get: { previewImageURL.map { URLSheetItem(url: $0) } }, set: { if $0 == nil { previewImageURL = nil } })) { item in
                QuickLookPreview(url: item.url)
            }
            .alert("导入", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(importError ?? "") }
            .task {
                if viewModel == nil { viewModel = ChatViewModel(model: model) }
            }
            .onChange(of: recorder.transcript) { _, newText in
                guard recorder.isRecording, !newText.isEmpty else { return }
                model.draft = dictationBaseDraft.isEmpty ? newText : dictationBaseDraft + " " + newText
            }
            .onChange(of: recorder.error) { _, err in
                if let err, !err.isEmpty { importError = err }
            }
            .onDisappear {
                initialScrollTask?.cancel()
                if recorder.isRecording { recorder.cancel() }
            }
            .onChange(of: model.activeConversationID) { _, _ in captureNotice = nil }
            .task(id: autoSend?.id) {
                guard let request = autoSend else { return }
                do { try await _Concurrency.Task.sleep(for: .milliseconds(250)) } catch { return }
                guard autoSend?.id == request.id else { return }
                autoSend = nil
                guard model.activeConversationID == request.conversationID, model.draft == request.text,
                      !model.isRunning, turn == nil else { return }
                send()
            }
        }
    }

    // MARK: - Top strip (model badge + follow-up)

    private var topControlStrip: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    showingModelPicker = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(model.providerNeedsKey ? .orange : .teal)
                        Text(model.providerShortLabel)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.isRunning)
                .accessibilityIdentifier("chat-model-picker")

                Spacer()

                if let conversation = model.activeConversation, conversation.lastMessageSeq > 0 || !conversation.documentIDs.isEmpty {
                    let marked = model.isFollowUp(conversation.id)
                    Button {
                        _Concurrency.Task {
                            if !(await model.setFollowUp(conversation.id, marked: !marked)) {
                                model.lastError = "没有更改跟进状态，请再试一次。"
                            }
                        }
                    } label: {
                        Label(marked ? "跟进中" : "标记跟进", systemImage: marked ? "flag.fill" : "flag")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(marked ? .orange : .secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                marked ? Color.orange.opacity(0.16) : Color(uiColor: .tertiarySystemFill),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("chat-follow-up")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(height: 0.5)
        }
        .background(.background)
    }

    // MARK: - Empty / Document headers

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("今天有什么要交给我？").font(.title2.bold())
            Text("可以先写下来、拍张照，或直接说，再决定要不要交给\(identity.name)。")
                .font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) {
                suggestion("整理工作", icon: "list.bullet.clipboard", draft: "帮我把下面这些事整理成待办：")
                suggestion("请\(identity.name)记住", icon: "checkmark.bubble", draft: "请记住：")
                suggestion("安排提醒", icon: "bell", draft: "请提醒我：")
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
    }

    private func suggestion(_ title: String, icon: String, draft: String) -> some View {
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
                Text("只有你发消息时，文件才会发给模型。点文件名可预览原文。")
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
                    Button { previewDocument = doc } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(doc.displayName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            if let s = doc.autoSummary { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                        }.themeCard(inset: 12)
                    }.buttonStyle(.plain)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
    }

    // MARK: - Attachment & document strips

    private var documentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.documents) { doc in
                    let emptyOCR = doc.textDigest == Digest.sha256Hex("")
                    HStack(spacing: 4) {
                        Button { previewDocument = doc } label: {
                            Label(
                                emptyOCR ? "\(doc.displayName)（未识别到文字）" : doc.displayName,
                                systemImage: emptyOCR ? "exclamationmark.triangle.fill" : "doc.fill"
                            )
                            .foregroundStyle(emptyOCR ? .orange : .primary)
                        }
                        .buttonStyle(.plain)
                        Button {
                            _Concurrency.Task { await removeDocument(doc) }
                        } label: { Image(systemName: "xmark.circle.fill").font(.caption2) }
                            .accessibilityLabel("移除文档 \(doc.displayName)")
                            .disabled(model.isRunning || model.isImportingShare)
                    }
                    .font(.caption).padding(.horizontal, 8).padding(.vertical, 5)
                    .background((emptyOCR ? Color.orange.opacity(0.14) : Color.secondary.opacity(0.14)), in: Capsule())
                }
            }.padding(.horizontal)
        }.padding(.vertical, 6)
    }

    private var stagedAttachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(model.pendingAttachments) { att in
                    ZStack(alignment: .topTrailing) {
                        AttachmentThumbnail(url: model.container.imageAttachments.url(for: att), size: 58)
                            .onTapGesture {
                                if let url = model.container.imageAttachments.url(for: att) { previewImageURL = url }
                            }
                        Button {
                            model.removeStagedAttachment(att.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.white, .black.opacity(0.7))
                        }
                        .offset(x: 4, y: -4)
                        .accessibilityLabel("移除图片")
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Composer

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
            if recorder.isRecording {
                HStack(spacing: 8) {
                    Image(systemName: "waveform").foregroundStyle(.red)
                    Text(recorder.onServer ? "正在语音输入（经苹果服务器）…" : "正在本机语音输入…")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") {
                        recorder.cancel()
                        model.draft = dictationBaseDraft
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Button("完成") {
                        _Concurrency.Task { _ = await recorder.stop() }
                    }.font(.caption.weight(.semibold)).foregroundStyle(.red)
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(.red.opacity(0.08), in: Capsule())
                .padding(.horizontal, 8)
            }
            if !model.canChat {
                HStack {
                    Text("聊天需要连接模型；日程和快捷提醒不用。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("去配置模型") {
                        if let onOpenProviders { onOpenProviders() } else { tab = .settings }
                    }.font(.footnote.weight(.semibold))
                }.padding(.horizontal)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    if CameraPhotoPicker.isAvailable {
                        Button { showingCamera = true } label: { Label("拍照提问", systemImage: "camera") }
                    }
                    Button { showingPhotos = true } label: { Label("从相册选图", systemImage: "photo.on.rectangle") }
                    if DocumentScannerView.isSupported {
                        Button { showingScanner = true } label: { Label("扫描文稿", systemImage: "doc.viewfinder") }
                    }
                    Button { showingImporter = true } label: { Label("导入文件", systemImage: "doc.badge.plus") }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 38, height: 38)
                        .background(Color(uiColor: .secondarySystemFill), in: Circle())
                        .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(model.isRunning || model.isImportingShare || !ready)
                .accessibilityLabel("添加图片或文件")

                HStack(alignment: .bottom, spacing: 4) {
                    TextField("说点什么", text: Binding(get: { model.draft }, set: { model.draft = $0 }), axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...5)
                        .focused($composerFocused)
                        .padding(.leading, 14)
                        .padding(.vertical, 9)
                        .accessibilityIdentifier("chat-composer")

                    HStack(spacing: 4) {
                        if turn == nil {
                            Button {
                                _Concurrency.Task { await toggleDictation() }
                            } label: {
                                Image(systemName: recorder.isRecording ? "stop.circle.fill" : "mic")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(recorder.isRecording ? .red : .secondary)
                                    .frame(width: 32, height: 32)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(model.isRunning || model.isImportingShare || !ready)
                            .accessibilityLabel(recorder.isRecording ? "结束语音输入" : "语音输入")
                        }

                        Button(action: send) {
                            let isRunningTurn = turn != nil
                            let isActive = isRunningTurn || !sendDisabled
                            Image(systemName: isRunningTurn ? "stop.fill" : "arrow.up")
                                .font(.system(size: isRunningTurn ? 11 : 14, weight: .bold))
                                .foregroundStyle(isActive ? Color.white : Color.secondary.opacity(0.6))
                                .frame(width: 32, height: 32)
                                .background(
                                    isActive ? Color.teal : Color.primary.opacity(0.08),
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(sendDisabled)
                        .accessibilityLabel(turn != nil ? "停止回复" : "发送")
                    }
                    .padding(.trailing, 4)
                    .padding(.bottom, 4)
                }
                .background(
                    Color(uiColor: .secondarySystemFill),
                    in: RoundedRectangle(cornerRadius: 21, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 21, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
            }
            .padding(.horizontal, 12)
        }
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var shouldShowCaptureBanner: Bool {
        guard !model.isRunning, turn == nil, model.canChat,
              let conv = model.activeConversation,
              !conv.captureOffered,
              conv.lastMessageSeq >= 4 else { return false }
        return true
    }

    private var chatCaptureBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "note.text.badge.plus").foregroundStyle(.teal)
            Text("顺手从这段对话记待办或笔记？").font(.caption).foregroundStyle(.secondary)
            Spacer()
            if capturingChat {
                ProgressView().controlSize(.small)
            } else {
                Button("记一笔") { _Concurrency.Task { await runChatCapture() } }
                    .font(.caption.weight(.semibold)).foregroundStyle(.teal)
                Button("不用了") {
                    if let id = model.activeConversationID {
                        _Concurrency.Task { await model.markCaptureOffered(id) }
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(.teal.opacity(0.08))
    }

    private func runChatCapture() async {
        guard let convID = model.activeConversationID else { return }
        capturingChat = true
        defer { capturingChat = false }
        let lines = model.transcript.compactMap { item -> String? in
            switch item.kind {
            case .user(let t): return "用户：\(t)"
            case .assistant(let t, _): return "助手：\(String(t.prefix(600)))"
            default: return nil
            }
        }.suffix(10)
        let joined = lines.joined(separator: "\n")
        if case .structured(let out) = await model.structureVoiceNote(joined) {
            await model.markCaptureOffered(convID)
            var todoCount = 0
            for t in out.todos.prefix(3) where !t.title.isEmpty {
                if await model.addTodo(Todo(title: t.title, dueAt: t.due, conversationID: convID, source: .chat)) != nil {
                    todoCount += 1
                }
            }
            var noteSaved = false
            if !out.notes.isEmpty {
                let title = model.activeConversation?.title ?? "对话笔记"
                if let saved = await model.addNote(Note(
                    title: title, body: out.notes, people: out.people,
                    openQuestions: out.questions, source: .chat, conversationID: convID
                )) {
                    SpotlightIndexer.index(note: saved)
                    noteSaved = true
                }
            }
            if todoCount > 0 && noteSaved {
                showTransientCaptureNotice("已保存 \(todoCount) 条待办和 1 条笔记。")
            } else if todoCount > 0 {
                showTransientCaptureNotice("已保存 \(todoCount) 条待办。")
            } else if noteSaved {
                showTransientCaptureNotice("已保存 1 条笔记。")
            } else {
                showTransientCaptureNotice("这次没有提炼出待办或笔记。")
            }
        } else {
            showTransientCaptureNotice("暂时无法提炼，稍后可以重试。")
        }
    }

    private func showTransientCaptureNotice(_ text: String) {
        captureDismissTask?.cancel()
        captureNotice = text
        captureDismissTask = _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(5))
            guard !_Concurrency.Task.isCancelled else { return }
            if captureNotice == text { captureNotice = nil }
        }
    }

    private var sendDisabled: Bool {
        if turn != nil { return false }
        let emptyDraft = model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return !ready || model.isImportingShare || !model.canChat || (emptyDraft && model.pendingAttachments.isEmpty)
    }

    // MARK: - Actions

    private func performInitialScrollToBottom(_ proxy: ScrollViewProxy) {
        needsInitialScroll = false
        isPerformingInitialScroll = true
        isNearBottom = true
        initialScrollTask?.cancel()
        proxy.scrollTo("chat-bottom", anchor: .bottom)
        initialScrollTask = _Concurrency.Task { @MainActor in
            defer { isPerformingInitialScroll = false }
            try? await _Concurrency.Task.sleep(for: .milliseconds(80))
            guard !_Concurrency.Task.isCancelled else { return }
            proxy.scrollTo("chat-bottom", anchor: .bottom)
            try? await _Concurrency.Task.sleep(for: .milliseconds(80))
            guard !_Concurrency.Task.isCancelled else { return }
            proxy.scrollTo("chat-bottom", anchor: .bottom)
            isNearBottom = true
        }
    }

    private func loadOlderTranscript(proxy: ScrollViewProxy) async {
        guard model.hasOlderTranscript, !model.isLoadingOlderTranscript else { return }
        let anchorID = model.transcript.first?.id
        prependingOlder = true
        defer { prependingOlder = false }
        let loaded = await model.loadOlderTranscript()
        if loaded, let anchorID {
            proxy.scrollTo(anchorID, anchor: .top)
            try? await _Concurrency.Task.sleep(for: .milliseconds(40))
            proxy.scrollTo(anchorID, anchor: .top)
        }
    }

    private func handleFileImport(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            _Concurrency.Task {
                do {
                    let doc = try await model.importDocument(from: url)
                    importError = nil
                    _Concurrency.Task { await model.digestDocument(doc) }
                } catch {
                    importError = "导入失败：\(error)"
                }
            }
        case .failure(let error):
            importError = "导入失败：\(error.localizedDescription)"
        }
    }

    private func loadPickedPhotos(_ items: [PhotosPickerItem]) async {
        defer { selectedPhotos = [] }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                stageImageData(data)
            }
        }
    }

    private func stageImageData(_ data: Data) {
        do {
            _ = try model.stageImage(data: data)
            importError = nil
        } catch {
            importError = "图片处理失败：\(error.localizedDescription)"
        }
    }

    private func toggleDictation() async {
        if recorder.isRecording {
            let finalText = await recorder.stop()
            if !finalText.isEmpty {
                model.draft = dictationBaseDraft.isEmpty ? finalText : dictationBaseDraft + " " + finalText
            }
        } else {
            dictationBaseDraft = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
            await recorder.start(modeTitle: "语音输入", enableLiveActivity: false)
            if let err = recorder.error { importError = err }
        }
    }

    private func removeDocument(_ doc: ImportedDocument) async {
        guard let conversationID = model.activeConversationID else { return }
        let detached = try? await model.work.commit(ConversationMutations.detachDocument(
            conversationID: conversationID, documentID: doc.id
        ))
        if let path = detached ?? nil { model.container.removeImported(relativePaths: [path]) }
        await model.reloadActive()
    }

    private func readPage(_ url: URL) async {
        guard !fetchingPage else { return }
        fetchingPage = true
        defer { fetchingPage = false }
        do {
            let page = try await WebPageFetcher().fetch(url)
            let doc = try await model.importWebPage(page)
            // Only remove the fetched URL from draft so the user's question stays intact.
            let stripped = model.draft
                .replacingOccurrences(of: url.absoluteString, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            model.draft = stripped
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

    private func canRegenerate(_ item: AppModel.TranscriptItem) -> Bool {
        guard !model.isRunning, turn == nil, item.id == model.transcript.last?.id else { return false }
        if case .assistant = item.kind { return true }
        return false
    }

    private func regenerateLast() {
        guard !model.isRunning, turn == nil, ready, !model.isImportingShare, model.canChat, let viewModel else { return }
        guard let lastUser = model.transcript.reversed().first(where: {
            if case .user = $0.kind { return true }; return false
        }), case .user(let text) = lastUser.kind else { return }
        let attachments = lastUser.attachments
        composerFocused = false
        isNearBottom = true
        turn = _Concurrency.Task {
            await runTrackedTurn(
                name: "crabagent-regenerate",
                title: String(text.prefix(40)),
                expireMessage: "应用在后台时间较长，本次生成已暂停。可随时点重新生成继续。"
            ) {
                _ = await model.removeLastAssistantMessage()
                await viewModel.send(text, attachments: attachments, skipUserPersist: true)
            }
            turn = nil
        }
    }

    private func send() {
        if let turn {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            turn.cancel()
            return
        }
        if recorder.isRecording {
            guard ready, !model.isImportingShare, model.canChat, let viewModel else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            composerFocused = false
            isNearBottom = true
            turn = _Concurrency.Task {
                let finalSpoken = await recorder.stop()
                if !finalSpoken.isEmpty {
                    model.draft = dictationBaseDraft.isEmpty ? finalSpoken : dictationBaseDraft + " " + finalSpoken
                }
                dictationBaseDraft = ""
                let text = model.draft
                let attachments = model.pendingAttachments
                let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
                guard hasContent else { turn = nil; return }
                model.draft = ""
                model.clearStagedAttachments(deleteFiles: false)
                await runTrackedTurn(
                    name: "crabagent-turn",
                    title: String(text.prefix(40)),
                    expireMessage: "应用在后台时间较长，本次生成已暂停。返回后可继续。"
                ) {
                    await viewModel.send(text, attachments: attachments)
                }
                turn = nil
            }
            return
        }
        let text = model.draft
        let attachments = model.pendingAttachments
        let hasContent = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
        guard ready, !model.isImportingShare, model.canChat, let viewModel, hasContent else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        model.draft = ""
        model.clearStagedAttachments(deleteFiles: false)
        composerFocused = false
        isNearBottom = true
        turn = _Concurrency.Task {
            await runTrackedTurn(
                name: "crabagent-turn",
                title: String(text.prefix(40)),
                expireMessage: "应用在后台时间较长，本次生成已暂停。返回后可继续。"
            ) {
                await viewModel.send(text, attachments: attachments)
            }
            turn = nil
        }
    }

    private func runTrackedTurn(
        name: String,
        title: String,
        expireMessage: String,
        operation: () async -> Void
    ) async {
        let convID = model.activeConversationID ?? "active"
        let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (model.activeConversation?.title ?? "手机助手对话")
            : title
        activeLiveConversationID = convID
        LiveActivityCoordinator.shared.beginAssistantRun(
            conversationID: convID,
            assistantName: identity.name,
            title: displayTitle
        )
        await BackgroundRunManager.shared.runProtected(
            name: name,
            title: displayTitle,
            onExpire: {
                model.appendSystemMessage(expireMessage)
            }
        ) {
            await operation()
        }
        activeLiveConversationID = nil
        if _Concurrency.Task.isCancelled {
            LiveActivityCoordinator.shared.endAssistantRun(
                conversationID: convID,
                finalStatus: "cancelled",
                summary: "已停止生成",
                immediate: true
            )
        } else if let err = model.lastError, !err.isEmpty {
            LiveActivityCoordinator.shared.endAssistantRun(
                conversationID: convID,
                finalStatus: "failed",
                summary: err
            )
        } else {
            let replyPreview = latestAssistantPreview()
            LiveActivityCoordinator.shared.endAssistantRun(
                conversationID: convID,
                finalStatus: "done",
                summary: replyPreview.isEmpty ? "已回复，点此查看" : replyPreview
            )
        }
    }

    private func syncAssistantLiveActivity() {
        let convID = activeLiveConversationID ?? model.activeConversationID ?? "active"
        // 1. Inline approval / desktop handoff picker takes top priority (orange badge).
        for item in model.liveItems.reversed() {
            switch item.kind {
            case .approval(_, let toolName, _, let summary, .pending):
                let detail = summary.isEmpty ? Self.friendlyToolLabel(toolName) : summary
                LiveActivityCoordinator.shared.updateAssistantRun(
                    conversationID: convID,
                    status: "waiting_user",
                    stepSummary: "等待确认：\(detail)",
                    pendingApprovals: 1
                )
                return
            case .handoff(let summary, _, false):
                let detail = summary.isEmpty ? "请选择执行电脑" : summary
                LiveActivityCoordinator.shared.updateAssistantRun(
                    conversationID: convID,
                    status: "waiting_user",
                    stepSummary: "等待选择电脑：\(detail)",
                    pendingApprovals: 1
                )
                return
            default:
                break
            }
        }
        // 2. Active tool call / reasoning / streaming reply.
        if let lastAssistant = model.liveItems.reversed().first(where: {
            if case .assistant = $0.kind { return true }
            return false
        }) {
            if let lastTrace = lastAssistant.toolTraces.last, lastTrace.running {
                LiveActivityCoordinator.shared.updateAssistantRun(
                    conversationID: convID,
                    status: "tool",
                    stepSummary: "正在调用 \(Self.friendlyToolLabel(lastTrace.name))…"
                )
                return
            }
            if case .assistant(let text, let reasoning) = lastAssistant.kind {
                let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanText.isEmpty {
                    let tail = cleanText.split(separator: "\n").last.map(String.init) ?? cleanText
                    LiveActivityCoordinator.shared.updateAssistantRun(
                        conversationID: convID,
                        status: "in_progress",
                        stepSummary: tail
                    )
                    return
                }
                let cleanReasoning = reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleanReasoning.isEmpty {
                    let snippet = cleanReasoning.split(separator: "\n").last.map(String.init) ?? cleanReasoning
                    LiveActivityCoordinator.shared.updateAssistantRun(
                        conversationID: convID,
                        status: "thinking",
                        stepSummary: "思考中：\(snippet)"
                    )
                    return
                }
            }
        }
        if let lastTool = model.liveItems.reversed().first(where: {
            if case .tool = $0.kind { return true }
            return false
        }), case .tool(let name, _) = lastTool.kind {
            LiveActivityCoordinator.shared.updateAssistantRun(
                conversationID: convID,
                status: "tool",
                stepSummary: "已完成 \(Self.friendlyToolLabel(name))，继续整理…"
            )
            return
        }
        LiveActivityCoordinator.shared.updateAssistantRun(
            conversationID: convID,
            status: "thinking",
            stepSummary: "正在思考…"
        )
    }

    private func latestAssistantPreview() -> String {
        for item in model.transcript.reversed() {
            if case .assistant(let text, _) = item.kind {
                let firstLine = text
                    .split(separator: "\n", omittingEmptySubsequences: true)
                    .first
                    .map(String.init) ?? ""
                let stripped = firstLine
                    .replacingOccurrences(of: "#", with: "")
                    .replacingOccurrences(of: "*", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !stripped.isEmpty { return stripped }
            }
        }
        return ""
    }

    private static func friendlyToolLabel(_ name: String) -> String {
        switch name {
        case "web_search": return "联网搜索"
        case "web_fetch": return "读取网页"
        case "read_document", "search_documents": return "读取文档"
        case "run_skill_script": return "技能脚本"
        case "desktop_handoff": return "转交桌面"
        case "create_reminder", "list_reminders": return "提醒事项"
        case "read_calendar", "create_event": return "日历"
        case "search_contacts": return "通讯录"
        case "get_location": return "位置"
        case "create_artifact": return "生成成果"
        case "save_note", "search_notes": return "笔记"
        case "remember", "recall": return "记忆"
        default: return name
        }
    }
}

private struct HandoffSheetItem: Identifiable {
    let id = UUID()
    let text: String
}

private struct URLSheetItem: Identifiable {
    var id: String { url.absoluteString }
    let url: URL
}

// MARK: - Transcript row

private struct TranscriptRow: View {
    let item: AppModel.TranscriptItem
    let isStreaming: Bool
    let imageURLFor: (MessageAttachment) -> URL?
    let onTapImage: (URL) -> Void
    let onHandoffText: (String) -> Void
    let onEditResend: (String) -> Void
    let onRegenerate: (() -> Void)?

    var body: some View {
        switch item.kind {
        case .user(let text):
            VStack(alignment: .trailing, spacing: 6) {
                if !item.attachments.isEmpty {
                    HStack(spacing: 6) {
                        Spacer()
                        ForEach(item.attachments) { att in
                            AttachmentThumbnail(url: imageURLFor(att), size: 72)
                                .onTapGesture {
                                    if let url = imageURLFor(att) { onTapImage(url) }
                                }
                        }
                    }
                }
                HStack {
                    Spacer(minLength: 48)
                    Text(text)
                        .lineSpacing(2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.teal.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(.teal.opacity(0.22), lineWidth: 0.5)
                        )
                        .contextMenu {
                            Button { UIPasteboard.general.string = text } label: { Label("复制", systemImage: "doc.on.doc") }
                            Button { onEditResend(text) } label: { Label("编辑并重发", systemImage: "pencil") }
                            Button { onHandoffText(text) } label: { Label("交给 Mac 处理", systemImage: "desktopcomputer") }
                        }
                }
            }
        case .assistant(let text, let reasoning):
            let resolvedSteps = Self.resolvedSteps(for: item, reasoning: reasoning)
            VStack(alignment: .leading, spacing: 12) {
                if !resolvedSteps.isEmpty {
                    ProcessTimelineView(steps: resolvedSteps, isStreaming: isStreaming)
                }
                if text.isEmpty {
                    if resolvedSteps.isEmpty {
                        Label("正在处理", systemImage: "ellipsis").foregroundStyle(.secondary)
                    }
                } else {
                    MarkdownMessageView(text: text)
                        .equatable()
                        .contextMenu {
                            Button { UIPasteboard.general.string = text } label: { Label("复制全文", systemImage: "doc.on.doc") }
                            if let onRegenerate {
                                Button(action: onRegenerate) { Label("重新生成", systemImage: "arrow.clockwise") }
                            }
                            Button { onHandoffText(text) } label: { Label("转发给 Mac", systemImage: "desktopcomputer") }
                        }
                    if !isStreaming {
                        AssistantActionBar(
                            text: text,
                            onRegenerate: onRegenerate,
                            onHandoff: { onHandoffText(text) }
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .tool(let name, let ok):
            HStack(spacing: 6) {
                Image(systemName: ok ? "wrench.and.screwdriver" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(ok ? .teal : .orange)
                Text("调用：\(Self.toolDisplayName(name))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.quaternary, in: Capsule())
        case .system(let text):
            MarkdownMessageView(text: text)
                .font(.footnote)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        case .handoff(let summary, let choices, let decided):
            HandoffCard(summary: summary, choices: choices, decided: decided)
        case .approval(let requestID, let toolName, let skillName, let summary, let outcome):
            InlineApprovalCard(
                requestID: requestID,
                toolName: toolName,
                skillName: skillName,
                summary: summary,
                outcome: outcome
            )
        }
    }

    static func toolDisplayName(_ name: String) -> String {
        switch name {
        case "list_documents": return "列出文档"
        case "read_document": return "读取文档"
        case "search_document": return "检索文档"
        case "web_search": return "联网搜索"
        case "web_fetch": return "读取网页"
        case "search_local_knowledge": return "检索本地记录"
        case "read_note": return "读取笔记"
        case "list_todos": return "查看待办"
        case "create_todo": return "新建待办"
        case "complete_todo": return "完成待办"
        case "create_artifact": return "保存成果"
        case "skill": return "加载技能"
        case "create_skill": return "保存技能"
        case "run_skill_script": return "运行技能脚本"
        case "create_reminder": return "添加提醒"
        case "create_calendar_event": return "新建日程"
        case "list_calendar_events": return "查看日程"
        case "find_free_slots": return "查询空闲时段"
        case "list_system_reminders": return "查看系统提醒"
        case "complete_system_reminder": return "完成系统提醒"
        case "search_contacts": return "查询通讯录"
        case "get_current_location": return "获取当前位置"
        case "handoff_to_desktop": return "转交给电脑"
        default: return name
        }
    }

    private static func resolvedSteps(for item: AppModel.TranscriptItem, reasoning: String) -> [AssistantStep] {
        if !item.steps.isEmpty { return item.steps }
        var out: [AssistantStep] = []
        if !reasoning.isEmpty {
            out.append(.reasoning(id: "fallback-reason-\(item.id.uuidString)", text: reasoning))
        }
        out.append(contentsOf: item.toolTraces.map { .tool($0) })
        return out
    }
}

private struct AssistantActionBar: View {
    let text: String
    let onRegenerate: (() -> Void)?
    let onHandoff: () -> Void
    @State private var copied = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                UIPasteboard.general.string = text
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                copied = true
                _Concurrency.Task {
                    try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 13))
                    if copied {
                        Text("已复制")
                            .font(.caption2.weight(.medium))
                    }
                }
                .foregroundStyle(copied ? .teal : .secondary)
                .padding(.horizontal, 6)
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制全文")

            if let onRegenerate {
                Button(action: onRegenerate) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重新生成")
            }

            Button(action: onHandoff) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("转发给 Mac")

            Spacer()
        }
        .padding(.top, -2)
        .animation(.easeInOut(duration: 0.15), value: copied)
    }
}

/// Chronological, full-width tappable disclosure for all reasoning blocks,
/// intermediate remarks, and tool calls within one assistant turn.
private struct ProcessTimelineView: View {
    let steps: [AssistantStep]
    let isStreaming: Bool
    @State private var userExpanded: Bool?

    private var isExpanded: Bool {
        userExpanded ?? isStreaming
    }

    private var reasoningSteps: [(index: Int, id: String, text: String)] {
        var result: [(Int, String, String)] = []
        var ordinal = 0
        for step in steps {
            if case .reasoning(let id, let text) = step {
                ordinal += 1
                result.append((ordinal, id, text))
            }
        }
        return result
    }

    private var toolCount: Int {
        steps.reduce(0) { acc, step in
            if case .tool = step { return acc + 1 }
            return acc
        }
    }

    private var totalReasoningChars: Int {
        reasoningSteps.reduce(0) { $0 + $1.text.count }
    }

    private var isSinglePlainReasoning: Bool {
        steps.count == 1 && reasoningSteps.count == 1
    }

    private var headerTitle: String {
        let rCount = reasoningSteps.count
        let tCount = toolCount
        if isStreaming {
            if case .tool(let trace)? = steps.last, trace.running {
                return "正在执行：\(TranscriptRow.toolDisplayName(trace.name))"
            }
            if case .reasoning(_, let text)? = steps.last {
                if rCount > 1 {
                    return "正在思考（第 \(rCount) 次 · \(text.count) 字）"
                }
                return "正在思考（\(text.count) 字）"
            }
            return "正在处理…"
        }
        if tCount == 0 {
            if rCount <= 1 {
                return "思考过程（\(totalReasoningChars) 字）"
            }
            return "思考过程（\(rCount) 次 · \(totalReasoningChars) 字）"
        }
        if rCount == 0 {
            return "工具调用（\(tCount) 次）"
        }
        return "执行过程（\(rCount) 次思考 · \(tCount) 次工具）"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    userExpanded = !isExpanded
                }
            } label: {
                HStack(spacing: 8) {
                    if isStreaming {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.teal)
                    } else {
                        Image(systemName: toolCount > 0 ? "list.bullet.indent" : "brain.head.profile")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.teal)
                    }
                    Text(headerTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .padding(.horizontal, 12)

                if isSinglePlainReasoning, let only = reasoningSteps.first {
                    Text(only.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                            stepRow(step, isLast: idx == steps.count - 1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func stepRow(_ step: AssistantStep, isLast: Bool) -> some View {
        switch step {
        case .reasoning(let id, let text):
            let ordinal = reasoningSteps.first(where: { $0.id == id })?.index ?? 1
            ReasoningStepCard(
                ordinal: ordinal,
                totalReasoningCount: reasoningSteps.count,
                text: text,
                isActive: isStreaming && isLast
            )
        case .note(_, let text):
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .tool(let trace):
            ToolStepCard(trace: trace)
        }
    }
}

private struct ReasoningStepCard: View {
    let ordinal: Int
    let totalReasoningCount: Int
    let text: String
    let isActive: Bool
    @State private var expanded = true

    private var title: String {
        let label = totalReasoningCount > 1 ? "第 \(ordinal) 次思考" : "思考"
        return isActive ? "\(label)中（\(text.count) 字）" : "\(label)（\(text.count) 字）"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "brain.head.profile")
                        .font(.caption2)
                        .foregroundStyle(.teal)
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct ToolStepCard: View {
    let trace: ToolTrace
    @State private var expanded = false

    private var compactSubtitle: String? {
        let firstLine = trace.summary
            .split(whereSeparator: \.isNewline)
            .first
            .map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        guard !firstLine.isEmpty, firstLine != trace.name else { return nil }
        return firstLine
    }

    private var hasDetails: Bool {
        !trace.outputPreview.isEmpty || compactSubtitle != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard hasDetails else { return }
                withAnimation(.easeInOut(duration: 0.18)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    if trace.running {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.teal)
                    } else {
                        Image(systemName: trace.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(trace.ok ? .teal : .orange)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(TranscriptRow.toolDisplayName(trace.name))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                            if let ms = trace.durationMs {
                                Text("\(ms)ms")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        if let subtitle = compactSubtitle, !expanded {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if hasDetails {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if !trace.summary.isEmpty && trace.summary != trace.name {
                        Text(trace.summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if !trace.outputPreview.isEmpty {
                        Text(trace.outputPreview)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
        }
        .background(Color(uiColor: .tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

@MainActor
private enum AttachmentThumbnailCache {
    static let shared: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 64
        return c
    }()
}

private struct AttachmentThumbnail: View {
    let url: URL?
    let size: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 1)
        )
        .task(id: url) {
            guard let url else { image = nil; return }
            let key = url.path as NSString
            if let cached = AttachmentThumbnailCache.shared.object(forKey: key) {
                image = cached
                return
            }
            let path = url.path
            let decoded: UIImage? = await _Concurrency.Task.detached(priority: .utility) {
                UIImage(contentsOfFile: path)
            }.value
            if let decoded {
                AttachmentThumbnailCache.shared.setObject(decoded, forKey: key)
            }
            image = decoded
        }
    }
}

// MARK: - Document preview sheet & quick model picker

private struct DocumentPreviewSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let document: ImportedDocument
    let onUseAsImage: (Data) -> Void
    @State private var text: String?
    @State private var retrying = false
    @State private var showQuickLook = false

    private var fileURL: URL? { model.documentURL(for: document) }

    var body: some View {
        NavigationStack {
            List {
                Section("文件信息") {
                    LabeledContent("名称", value: document.displayName)
                    LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: Int64(document.byteCount), countStyle: .file))
                    if let url = fileURL {
                        Button { showQuickLook = true } label: {
                            Label("用原生预览打开原件", systemImage: "eye")
                        }
                        ShareLink(item: url) { Label("导出或分享", systemImage: "square.and.arrow.up") }
                    }
                }
                if let summary = document.autoSummary, !summary.isEmpty {
                    Section("AI 结论") {
                        Text(summary).font(.body).textSelection(.enabled)
                    }
                }
                Section("提取的文字") {
                    if retrying {
                        ProgressView("正在重新识别…")
                    } else if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(String(text.prefix(6000)))
                            .font(.footnote)
                            .textSelection(.enabled)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("没有从这份文件中提取到可读文字（可能是纯图扫描件）。", systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                            Button("重试本机 OCR") {
                                _Concurrency.Task {
                                    retrying = true
                                    text = await model.retryOCR(for: document)
                                    retrying = false
                                }
                            }
                            if let url = fileURL, ["jpg", "jpeg", "png", "heic", "image"].contains(url.pathExtension.lowercased()),
                               let data = try? Data(contentsOf: url) {
                                Button("改用图片直接问视觉模型") {
                                    onUseAsImage(data)
                                    dismiss()
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("文档预览")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            .task { text = try? await model.container.text(of: document) }
            .sheet(isPresented: $showQuickLook) {
                if let url = fileURL { QuickLookPreview(url: url) }
            }
        }
    }
}

private struct QuickModelPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let onManage: () -> Void

    var body: some View {
        NavigationStack {
            List {
                let instances = model.allProviders
                if instances.isEmpty {
                    ContentUnavailableView("未配置模型", systemImage: "sparkles", description: Text("前往设置连接 DeepSeek、智谱、OpenCode Go 或自定义网关。"))
                }
                ForEach(instances) { instance in
                    Section(instance.displayName) {
                        let models = candidateModels(for: instance)
                        ForEach(models, id: \.self) { m in
                            let selected = model.defaultProvider?.id == instance.id && instance.defaultModel == m
                            Button {
                                _ = try? model.providers.setDefault(id: instance.id, model: m)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(m).foregroundStyle(.primary)
                                    Spacer()
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                                    }
                                }
                            }
                        }
                    }
                }
                Section {
                    Button {
                        dismiss()
                        onManage()
                    } label: {
                        Label("管理模型与供应商", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .navigationTitle("切换模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }
    }

    private func candidateModels(for instance: ProviderInstance) -> [String] {
        var list: [String] = []
        if !instance.defaultModel.isEmpty { list.append(instance.defaultModel) }
        for m in instance.availableModels where !list.contains(m) { list.append(m) }
        if let entry = model.catalog.entry(instance.catalogType) {
            for m in entry.presetModels where !list.contains(m) { list.append(m) }
        }
        return list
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

/// Unified inline confirmation card for all L2 actions (skill scripts, todos,
/// reminders, artifacts, skills) — no blocking system alerts.
struct InlineApprovalCard: View {
    let requestID: String
    let toolName: String
    let skillName: String?
    let summary: String
    let outcome: AppModel.TranscriptItem.ApprovalOutcome

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(title, systemImage: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let skillName, !skillName.isEmpty {
                    Text(skillName)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.14), in: Capsule())
                        .foregroundStyle(.purple)
                }
                Spacer(minLength: 4)
            }

            Text(summary)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            switch outcome {
            case .pending:
                actionButtons
            case .approved:
                Label("已允许", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            case .approvedAlways:
                Label(
                    skillName.map { "已允许，后续自动运行「\($0)」脚本" } ?? "已允许并记住信任",
                    systemImage: "checkmark.shield.fill"
                )
                .font(.caption.weight(.medium))
                .foregroundStyle(.teal)
            case .declined:
                Label("已取消", systemImage: "xmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.teal.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.teal.opacity(outcome == .pending ? 0.28 : 0.12), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("inline-approval-\(toolName)")
    }

    @ViewBuilder
    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    postDecision(approved: true, trustSkillAlways: nil)
                } label: {
                    Text(confirmLabel)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(.teal)
                .accessibilityIdentifier("approval-confirm")

                Button {
                    postDecision(approved: false, trustSkillAlways: nil)
                } label: {
                    Text(cancelLabel)
                        .font(.subheadline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("approval-cancel")
            }

            if toolName == "run_skill_script", let skillName, !skillName.isEmpty {
                Button {
                    postDecision(approved: true, trustSkillAlways: skillName)
                } label: {
                    Label("始终允许「\(skillName)」", systemImage: "checkmark.shield")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
                .tint(.teal)
                .accessibilityIdentifier("approval-trust-skill")
            }
        }
    }

    private func postDecision(approved: Bool, trustSkillAlways: String?) {
        UIImpactFeedbackGenerator(style: approved ? .medium : .light).impactOccurred()
        NotificationCenter.default.post(
            name: .crabApprovalDecided,
            object: InlineApprovalDecision(
                requestID: requestID,
                approved: approved,
                trustSkillAlways: trustSkillAlways
            )
        )
    }

    private var icon: String {
        switch toolName {
        case "run_skill_script": return "terminal"
        case "create_reminder": return "bell.badge"
        case "create_calendar_event": return "calendar.badge.plus"
        case "complete_system_reminder": return "checkmark.circle.badge.questionmark"
        case "create_todo": return "checklist"
        case "complete_todo": return "checkmark.circle"
        case "create_skill": return "wand.and.stars"
        default: return "doc.badge.plus"
        }
    }

    private var title: String {
        switch toolName {
        case "run_skill_script": return "运行技能脚本"
        case "create_reminder": return "添加到提醒事项"
        case "create_calendar_event": return "添加到系统日历"
        case "complete_system_reminder": return "完成系统提醒"
        case "create_todo": return "添加待办"
        case "complete_todo": return "标记待办已完成"
        case "create_skill": return "保存技能"
        default: return "保存成果"
        }
    }

    private var confirmLabel: String {
        switch toolName {
        case "run_skill_script": return "运行一次"
        case "create_reminder": return "添加提醒"
        case "create_calendar_event": return "添加日程"
        case "complete_system_reminder": return "标记完成"
        case "create_todo": return "添加待办"
        case "complete_todo": return "标记完成"
        case "create_skill": return "保存技能"
        default: return "保存成果"
        }
    }

    private var cancelLabel: String {
        switch toolName {
        case "create_reminder", "create_calendar_event", "create_todo": return "不添加"
        case "create_skill": return "不保存"
        case "complete_todo", "complete_system_reminder", "run_skill_script": return "取消"
        default: return "不保存"
        }
    }
}
