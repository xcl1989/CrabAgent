import SwiftUI
import UniformTypeIdentifiers
import UIKit

@MainActor
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let hosting = UIHostingController(rootView: ShareSheet(context: extensionContext))
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hosting.didMove(toParent: self)
    }
}

private struct ShareSheet: View {
    let context: NSExtensionContext?
    @State private var saving = false
    @State private var saved = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: saved ? "checkmark.circle" : "tray.and.arrow.down")
                    .font(.system(size: 40)).foregroundStyle(.teal)
                Text(saved ? "已保存到 CrabAgent" : "保存到 CrabAgent").font(.title2.bold())
                Text(saved ? "下次打开 CrabAgent 时，会为这份内容创建新对话。"
                     : "支持一份文本、PDF、Office 文档（docx/xlsx）或图片（最大 20 MB）。保存到本机，不会自动发给模型。")
                    .foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.red) }
                if saving { ProgressView("正在保存…") }
                Button(saved ? "完成" : "保存") {
                    if saved { Self.finish(context) }
                    else { saving = true; Task { await save() } }
                }.buttonStyle(.borderedProminent).disabled(saving)
            }
            .multilineTextAlignment(.center).padding(24)
            .toolbar {
                if !saved {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { context?.cancelRequest(withError: CocoaError(.userCancelled)) }.disabled(saving)
                    }
                }
            }
        }.tint(.teal)
    }

    /// Close the sheet. When the user opted in ("分享后打开 CrabAgent"),
    /// hand off to the main app via `extensionContext.open` — the only
    /// route an extension is allowed to use. If the host refuses, we just
    /// close the sheet; the content is already in the inbox and the app
    /// picks it up next launch.
    private static func finish(_ context: NSExtensionContext?) {
        if ShareOpenPreference.enabled, let url = URL(string: ShareOpenPreference.scheme) {
            context?.open(url) { _ in context?.completeRequest(returningItems: nil) }
            return
        }
        context?.completeRequest(returningItems: nil)
    }

    private func save() async {
        defer { saving = false }
        do {
            let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
            let attachments = items.flatMap { $0.attachments ?? [] }
            let inbox = try ShareInbox.shared()
            if attachments.isEmpty, let text = items.first?.attributedContentText?.string, !text.isEmpty {
                try inbox.enqueue(data: Data(text.utf8), kind: .text, name: "分享的文本.txt")
            } else {
                guard attachments.count == 1, let provider = attachments.first else { throw ShareInbox.Failure.invalid }
                try await Self.save(provider, to: inbox)
            }
            error = nil
            saved = true
        } catch ShareInbox.Failure.tooLarge {
            error = "内容超过 20 MB，无法保存。"
        } catch ShareInbox.Failure.invalid {
            error = "没有可保存的内容。一次只能分享一份文本、PDF、Office 文档或图片。"
        } catch {
            self.error = "无法保存这份内容，请重试或从「文件」App 分享。"
        }
    }

    private static func save(_ provider: NSItemProvider, to inbox: ShareInbox) async throws {
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        for kind: ShareInbox.Kind in [.pdf, .docx, .xlsx, .image, .text] {
            guard let type = types.first(where: { ShareInbox.Kind(type: $0) == kind }) else { continue }
            let name = provider.suggestedName
            if kind == .text && provider.canLoadObject(ofClass: NSString.self) {
                let text: String = try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadObject(ofClass: NSString.self) { object, error in
                        if let object = object as? String { continuation.resume(returning: object) }
                        else { continuation.resume(throwing: error ?? ShareInbox.Failure.invalid) }
                    }
                }
                try inbox.enqueue(data: Data(text.utf8), kind: .text, name: name ?? "分享的文本.txt")
            } else {
                let identifier = type.identifier
                let fallback = "shared.\(type.preferredFilenameExtension ?? kind.fileExtension)"
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                        do {
                            guard let url else { throw error ?? ShareInbox.Failure.invalid }
                            // The host's temporary URL is valid only inside this callback.
                            let displayName = name ?? (url.pathExtension.isEmpty ? fallback : url.lastPathComponent)
                            try inbox.enqueue(file: url, kind: kind, name: displayName)
                            continuation.resume()
                        } catch { continuation.resume(throwing: error) }
                    }
                }
            }
            return
        }
        throw ShareInbox.Failure.invalid
    }
}
