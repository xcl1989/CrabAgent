import AgentCore
import SwiftUI
import UIKit

/// Live viewer & follow-up composer for an existing desktop conversation
/// (upgrade design Phase 2.3). Reads history via REST and subscribes to
/// `/api/events?session_id=...` while visible.
struct DesktopSessionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: DesktopSessionSummary
    let desktopID: UUID?

    @State private var messages: [DesktopMessage] = []
    @State private var streamingText = ""
    @State private var streamingThinking = ""
    @State private var activeTools: [String] = []
    @State private var thinkingExpanded = false
    @State private var draft = ""
    @State private var loading = true
    @State private var sending = false
    @State private var error: String?
    @State private var isNearBottom = true
    @FocusState private var composerFocused: Bool

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }

    private var isStreaming: Bool {
        !streamingThinking.isEmpty || !streamingText.isEmpty || !activeTools.isEmpty
    }

    private var canSend: Bool {
        !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 16) {
                            if loading {
                                ProgressView("正在加载桌面会话…")
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 40)
                            }
                            ForEach(messages) { msg in
                                DesktopMessageRow(message: msg).id(msg.id)
                            }
                            if isStreaming {
                                streamingRow
                                    .id("streaming")
                            }
                            if let error {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .font(.footnote)
                                    .foregroundStyle(.orange)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                    }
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
                        isNearBottom = near
                    }
                    .onChange(of: messages.count) { _, _ in
                        guard isNearBottom, let last = messages.last else { return }
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
                    }
                    .onChange(of: streamingText) { _, _ in
                        guard isNearBottom else { return }
                        proxy.scrollTo("streaming", anchor: .bottom)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !isNearBottom && (!messages.isEmpty || isStreaming) {
                            Button {
                                isNearBottom = true
                                withAnimation(.easeOut(duration: 0.25)) {
                                    if isStreaming {
                                        proxy.scrollTo("streaming", anchor: .bottom)
                                    } else if let last = messages.last {
                                        proxy.scrollTo(last.id, anchor: .bottom)
                                    }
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
                            .padding(.trailing, 16)
                            .padding(.bottom, 10)
                            .transition(.opacity.combined(with: .scale(scale: 0.85)))
                        }
                    }
                    .animation(.easeInOut(duration: 0.18), value: isNearBottom)
                }

                composerBar
            }
            .navigationTitle(session.title.isEmpty ? "桌面会话" : session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        _Concurrency.Task { await loadMessages() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新消息")
                    .disabled(loading)
                }
            }
            .task { await loadMessages() }
            .task { await subscribeSSE() }
        }
    }

    private var streamingRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !activeTools.isEmpty || !streamingThinking.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { thinkingExpanded.toggle() }
                    } label: {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(.teal)
                            Text(streamingHeaderTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            if !streamingThinking.isEmpty {
                                Image(systemName: thinkingExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if thinkingExpanded && !streamingThinking.isEmpty {
                        Divider().padding(.horizontal, 12)
                        Text(streamingThinking)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                }
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
            }
            if !streamingText.isEmpty {
                MarkdownMessageView(text: streamingText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var streamingHeaderTitle: String {
        if let tool = activeTools.last {
            return "正在执行：\(tool)"
        }
        if !streamingThinking.isEmpty {
            return "正在思考（\(streamingThinking.count) 字）"
        }
        return "正在处理…"
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 4) {
            TextField("在桌面会话继续追问…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($composerFocused)
                .padding(.leading, 14)
                .padding(.vertical, 9)

            Button {
                _Concurrency.Task { await sendFollowUp() }
            } label: {
                Group {
                    if sending {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(.white)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : Color.secondary.opacity(0.6))
                    }
                }
                .frame(width: 32, height: 32)
                .background(
                    (canSend || sending) ? Color.teal : Color.primary.opacity(0.08),
                    in: Circle()
                )
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .accessibilityLabel("发送")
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
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private func loadMessages() async {
        do {
            messages = try await link.messages(sessionID: session.sessionID)
            error = nil
        } catch let e as DesktopLinkError {
            error = e.message
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func subscribeSSE() async {
        guard let stream = link.eventStream(sessionID: session.sessionID) else { return }
        do {
            for try await event in stream {
                switch event {
                case .thinkingDelta(let s): streamingThinking += s
                case .textDelta(let s): streamingText += s
                case .toolCall(_, let name, _): activeTools.append(name)
                case .toolResult: if !activeTools.isEmpty { activeTools.removeLast() }
                case .turnDone, .messageCreated:
                    streamingText = ""
                    streamingThinking = ""
                    activeTools = []
                    await loadMessages()
                case .error(let msg): error = msg
                default: break
                }
            }
        } catch {
            // Stream closed on view dismiss or disconnect; non-fatal.
        }
    }

    private func sendFollowUp() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        composerFocused = false
        isNearBottom = true
        sending = true
        defer { sending = false }
        do {
            try await link.sendPrompt(sessionID: session.sessionID, message: text)
            await loadMessages()
        } catch let e as DesktopLinkError {
            error = e.message
            draft = text
        } catch {
            self.error = error.localizedDescription
            draft = text
        }
    }
}

private struct DesktopMessageRow: View {
    let message: DesktopMessage
    @State private var copied = false

    var body: some View {
        if message.role == "user" {
            HStack {
                Spacer(minLength: 48)
                Text(message.content)
                    .lineSpacing(2)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.teal.opacity(0.16), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.teal.opacity(0.22), lineWidth: 0.5)
                    )
                    .contextMenu {
                        Button { UIPasteboard.general.string = message.content } label: {
                            Label("复制", systemImage: "doc.on.doc")
                        }
                    }
            }
        } else if message.isAssistant && !message.content.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                MarkdownMessageView(text: message.content)
                    .contextMenu {
                        Button { copyText(message.content) } label: {
                            Label("复制全文", systemImage: "doc.on.doc")
                        }
                    }
                HStack(spacing: 4) {
                    Button { copyText(message.content) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 13))
                            if copied {
                                Text("已复制").font(.caption2.weight(.medium))
                            }
                        }
                        .foregroundStyle(copied ? .teal : .secondary)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 28)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("复制全文")
                    Spacer()
                }
                .padding(.top, -2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copyText(_ text: String) {
        UIPasteboard.general.string = text
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        copied = true
        _Concurrency.Task {
            try? await _Concurrency.Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }
}
