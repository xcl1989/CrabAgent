import AgentCore
import SwiftUI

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
    @State private var draft = ""
    @State private var loading = true
    @State private var sending = false
    @State private var error: String?

    private var link: DesktopLink {
        desktopID.flatMap { model.desktops.link(for: $0) } ?? model.desktops.activeLink ?? model.desktop
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            if loading {
                                ProgressView("正在加载桌面会话…").frame(maxWidth: .infinity).padding(.top, 40)
                            }
                            ForEach(messages) { msg in
                                messageRow(msg).id(msg.id)
                            }
                            if !streamingThinking.isEmpty || !streamingText.isEmpty || !activeTools.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    if !activeTools.isEmpty {
                                        Label("正在执行：\(activeTools.last ?? "")", systemImage: "wrench.and.screwdriver")
                                            .font(.caption).foregroundStyle(.teal)
                                    }
                                    if !streamingThinking.isEmpty {
                                        Text(streamingThinking).font(.caption).foregroundStyle(.secondary).lineLimit(4)
                                    }
                                    if !streamingText.isEmpty {
                                        MarkdownMessageView(text: streamingText)
                                    }
                                }
                                .id("streaming")
                            }
                            if let error {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                        }
                        .padding()
                    }
                    .onChange(of: messages.count) { _, _ in
                        if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                    .onChange(of: streamingText) { _, _ in
                        withAnimation { proxy.scrollTo("streaming", anchor: .bottom) }
                    }
                }
                Divider()
                HStack(spacing: 8) {
                    TextField("在桌面会话继续追问…", text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(10)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                    Button {
                        _Concurrency.Task { await sendFollowUp() }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .navigationTitle(session.title.isEmpty ? "桌面会话" : session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .task { await loadMessages() }
            .task { await subscribeSSE() }
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: DesktopMessage) -> some View {
        if msg.role == "user" {
            HStack {
                Spacer()
                Text(msg.content)
                    .padding(10)
                    .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            }
        } else if msg.isAssistant && !msg.content.isEmpty {
            MarkdownMessageView(text: msg.content)
        }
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
