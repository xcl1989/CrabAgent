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
    @State private var previewTitle: String?
    @State private var previewKindLabel: String?
    @State private var previewTextSnippet: String?
    @State private var previewImage: UIImage?
    @State private var itemCount = 1

    private var openAfterShare: Bool { ShareOpenPreference.enabled }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if saved {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 44)).foregroundStyle(.teal)
                    Text("已保存到 CrabAgent").font(.title2.bold())
                    Text(openAfterShare
                         ? "点下方按钮立即打开 CrabAgent，自动为你整理这份内容。"
                         : "下次打开 CrabAgent 时，会为这份内容创建新对话并自动生成结论。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    if let previewImage {
                        ZStack(alignment: .bottomTrailing) {
                            Image(uiImage: previewImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxHeight: 140)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                                )
                            if itemCount > 1 {
                                Text("共 \(itemCount) 项")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(.ultraThinMaterial, in: Capsule())
                                    .padding(6)
                            }
                        }
                    } else {
                        Image(systemName: previewKindLabel == "网页链接" ? "link.circle.fill" : "tray.and.arrow.down")
                            .font(.system(size: 40)).foregroundStyle(.teal)
                    }
                    Text("保存到 CrabAgent").font(.title2.bold())
                    if previewTitle != nil || previewTextSnippet != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                if let previewKindLabel {
                                    Text(itemCount > 1 ? "\(previewKindLabel) ×\(itemCount)" : previewKindLabel)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(.teal.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.teal)
                                }
                                if let previewTitle {
                                    Text(previewTitle)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                            if let previewTextSnippet, !previewTextSnippet.isEmpty {
                                Text(previewTextSnippet)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Text("支持网页链接、PDF、Office（含 PPT）、邮件(.eml)及最多 \(ShareInbox.maxBatchCount) 张图片。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if saving { ProgressView("正在保存…") }
                Button(actionButtonTitle) {
                    if saved { Self.finish(context) }
                    else { saving = true; Task { await save() } }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(saving)
            }
            .multilineTextAlignment(.center).padding(24)
            .toolbar {
                if !saved {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { context?.cancelRequest(withError: CocoaError(.userCancelled)) }.disabled(saving)
                    }
                }
            }
            .task { await loadPreview() }
        }.tint(.teal)
    }

    private var actionButtonTitle: String {
        if saved { return openAfterShare ? "打开 CrabAgent" : "完成" }
        if error != nil { return "重试" }
        return openAfterShare ? "保存并打开" : "保存"
    }

    private nonisolated static let kindPriority: [ShareInbox.Kind] = [.pdf, .docx, .xlsx, .pptx, .eml, .image, .url, .text]

    private func loadPreview() async {
        let items = context?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let attachments = items.flatMap { $0.attachments ?? [] }
        if attachments.isEmpty, let text = items.first?.attributedContentText?.string, !text.isEmpty {
            itemCount = 1
            previewKindLabel = "文本"
            previewTitle = "分享的文本.txt"
            previewTextSnippet = String(text.prefix(160))
            return
        }
        itemCount = max(1, min(attachments.count, ShareInbox.maxBatchCount))
        guard let provider = attachments.first else { return }
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        for kind in Self.kindPriority {
            guard types.contains(where: { ShareInbox.Kind(type: $0) == kind }) else { continue }
            previewKindLabel = Self.label(for: kind)
            previewTitle = provider.suggestedName ?? "分享的\(Self.label(for: kind))"
            if kind == .url, provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                if let url = await Self.loadURL(from: ItemProviderBox(provider)) {
                    previewTitle = items.first?.attributedTitle?.string ?? url.host ?? "网页链接"
                    previewTextSnippet = url.absoluteString
                }
            } else if kind == .text, provider.canLoadObject(ofClass: NSString.self) {
                let snippet = await Self.loadPreviewString(from: ItemProviderBox(provider))
                if let snippet { previewTextSnippet = String(snippet.prefix(160)) }
            } else if kind == .image, provider.canLoadObject(ofClass: UIImage.self) {
                previewImage = await Self.loadPreviewImage(from: ItemProviderBox(provider))
            }
            return
        }
    }

    private static func label(for kind: ShareInbox.Kind) -> String {
        switch kind {
        case .pdf: return "PDF"
        case .docx: return "Word"
        case .xlsx: return "Excel"
        case .pptx: return "PPT"
        case .eml: return "邮件"
        case .image: return "图片"
        case .url: return "网页链接"
        case .text: return "文本"
        }
    }

    private static func finish(_ context: NSExtensionContext?) {
        if ShareOpenPreference.enabled, let url = URL(string: ShareOpenPreference.scheme) {
            Task { @MainActor in
                _ = await context?.open(url)
                context?.completeRequest(returningItems: nil)
            }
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
                guard !attachments.isEmpty else { throw ShareInbox.Failure.invalid }
                let capped = Array(attachments.prefix(ShareInbox.maxBatchCount))
                var payloads: [ShareInbox.BatchPayload] = []
                let fallbackTitle = items.first?.attributedTitle?.string
                for (index, provider) in capped.enumerated() {
                    if let payload = try await Self.extractPayload(ItemProviderBox(provider), index: index, fallbackTitle: fallbackTitle) {
                        payloads.append(payload)
                    }
                }
                guard !payloads.isEmpty else { throw ShareInbox.Failure.invalid }
                try inbox.enqueueBatch(payloads)
            }
            error = nil
            saved = true
            if openAfterShare {
                Self.finish(context)
            }
        } catch ShareInbox.Failure.tooLarge {
            error = "内容超过大小限制，无法保存。"
        } catch ShareInbox.Failure.invalid {
            error = "没有可保存的内容。支持网页链接、文本、PDF、Office 文档、邮件(.eml)或图片。"
        } catch {
            self.error = "无法保存这份内容，请重试或从「文件」App 分享。"
        }
    }

    private final class ItemProviderBox: @unchecked Sendable {
        let provider: NSItemProvider
        init(_ provider: NSItemProvider) { self.provider = provider }
    }

    private nonisolated static func loadPreviewString(from box: ItemProviderBox) async -> String? {
        await withCheckedContinuation { continuation in
            _ = box.provider.loadObject(ofClass: NSString.self) { object, _ in
                continuation.resume(returning: object as? String)
            }
        }
    }

    private nonisolated static func loadPreviewImage(from box: ItemProviderBox) async -> UIImage? {
        await withCheckedContinuation { continuation in
            _ = box.provider.loadObject(ofClass: UIImage.self) { object, _ in
                continuation.resume(returning: object as? UIImage)
            }
        }
    }

    private nonisolated static func loadURL(from box: ItemProviderBox) async -> URL? {
        await withCheckedContinuation { continuation in
            box.provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let str = item as? String, let url = URL(string: str) {
                    continuation.resume(returning: url)
                } else if let data = item as? Data, let str = String(data: data, encoding: .utf8), let url = URL(string: str.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private nonisolated static func extractPayload(
        _ box: ItemProviderBox,
        index: Int,
        fallbackTitle: String?
    ) async throws -> ShareInbox.BatchPayload? {
        let provider = box.provider
        let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
        for kind in Self.kindPriority {
            guard let type = types.first(where: { ShareInbox.Kind(type: $0) == kind }) else { continue }
            let name = provider.suggestedName
            if kind == .url {
                guard let url = await loadURL(from: box),
                      let scheme = url.scheme?.lowercased(),
                      scheme == "http" || scheme == "https" else { continue }
                let title = name ?? fallbackTitle ?? url.host ?? "网页"
                return ShareInbox.BatchPayload(data: Data(url.absoluteString.utf8), kind: .url, name: title)
            }
            if kind == .text && provider.canLoadObject(ofClass: NSString.self) {
                let text: String = try await withCheckedThrowingContinuation { continuation in
                    _ = provider.loadObject(ofClass: NSString.self) { object, error in
                        if let object = object as? String { continuation.resume(returning: object) }
                        else { continuation.resume(throwing: error ?? ShareInbox.Failure.invalid) }
                    }
                }
                return ShareInbox.BatchPayload(data: Data(text.utf8), kind: .text, name: name ?? "分享的文本.txt")
            }
            let identifier = type.identifier
            let fallback = "shared-\(index + 1).\(type.preferredFilenameExtension ?? kind.fileExtension)"
            return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<ShareInbox.BatchPayload?, any Error>) in
                _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, error in
                    do {
                        guard let url else { throw error ?? ShareInbox.Failure.invalid }
                        let values = try url.resourceValues(forKeys: [.fileSizeKey])
                        if (values.fileSize ?? 0) > ShareInbox.byteLimit {
                            throw ShareInbox.Failure.tooLarge
                        }
                        let data = try Data(contentsOf: url)
                        let displayName = name ?? (url.pathExtension.isEmpty ? fallback : url.lastPathComponent)
                        continuation.resume(returning: ShareInbox.BatchPayload(data: data, kind: kind, name: displayName))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
        return nil
    }
}
