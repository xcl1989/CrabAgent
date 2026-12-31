import AgentCore
import ContextLayer
import PhotosUI
import SwiftUI
import UIKit
import Vision
import WorkStore

/// "拍一拍整理" sheet (upgrade design Phase 3.2):
/// choose a scenario template (名片 / 会议白板 / 发票票据), capture or pick a photo,
/// run on-device Vision OCR + structured extraction (supports cloud or Apple on-device
/// FoundationModels), review & edit every field, and persist with one tap.
struct SnapOrganizeSheet: View {
    enum Phase { case pick, processing, review }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var template: PhotoCaptureStructure.Template = .businessCard
    @State private var phase: Phase = .pick
    @State private var showingCamera = false
    @State private var showingPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var capturedImage: UIImage?
    @State private var ocrText = ""
    @State private var cardDraft = PhotoCaptureStructure.BusinessCard()
    @State private var boardDraft = PhotoCaptureStructure.Whiteboard()
    @State private var receiptDraft = PhotoCaptureStructure.Receipt()
    @State private var saveCardToMemory = true
    @State private var saveReceiptAsArtifact = true
    @State private var saving = false
    @State private var error: String?
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .pick: pickView
                case .processing: processingView
                case .review: reviewView
                }
            }
            .navigationTitle("拍一拍整理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(saving)
                }
                if phase == .review {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(saving ? "保存中…" : "保存") {
                            _Concurrency.Task { await save() }
                        }
                        .disabled(saving)
                    }
                }
            }
            .sheet(isPresented: $showingCamera) {
                CameraPhotoPicker { data in
                    showingCamera = false
                    _Concurrency.Task { await processImageData(data) }
                }
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showingPhotos, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                photoItem = nil
                _Concurrency.Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await processImageData(data)
                    } else {
                        error = "无法读取所选照片。"
                    }
                }
            }
            .alert("拍一拍整理", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    // MARK: - Pick Phase

    private var pickView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("选择整理场景")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 10) {
                    ForEach(PhotoCaptureStructure.Template.allCases) { tpl in
                        let selected = tpl == template
                        Button {
                            template = tpl
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: tpl.systemImage)
                                    .font(.title3)
                                    .foregroundStyle(selected ? .teal : .secondary)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(tpl.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(tpl.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? .teal : .secondary)
                            }
                            .padding(14)
                            .background(
                                selected ? Color.teal.opacity(0.10) : Theme.cardBackground,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(selected ? Color.teal.opacity(0.5) : Color.primary.opacity(0.06), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(spacing: 10) {
                    Button {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            showingCamera = true
                        } else {
                            showingPhotos = true
                        }
                    } label: {
                        Label("拍照识别", systemImage: "camera.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.teal)

                    Button {
                        showingPhotos = true
                    } label: {
                        Label("从相册选择照片", systemImage: "photo.on.rectangle")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.bordered)
                }

                Text("先在本机用 Vision OCR 识别文字，再交由已配置的模型（或本机 Apple 端侧模型）提炼成结构化卡片，确认后才落盘。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
    }

    private var processingView: some View {
        VStack(spacing: 16) {
            if let img = capturedImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            ProgressView("正在识别并按「\(template.title)」结构化整理…")
                .font(.subheadline)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Review Phase

    private var reviewView: some View {
        Form {
            if let img = capturedImage {
                Section {
                    HStack {
                        Spacer()
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Spacer()
                    }
                }
            }

            if let notice {
                Section {
                    Label(notice, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            switch template {
            case .businessCard:
                Section("名片信息") {
                    TextField("姓名", text: $cardDraft.name)
                    TextField("公司 / 机构", text: $cardDraft.company)
                    TextField("职位", text: $cardDraft.title)
                    TextField("电话", text: $cardDraft.phone).keyboardType(.phonePad)
                    TextField("邮箱", text: $cardDraft.email).keyboardType(.emailAddress)
                    TextField("微信", text: $cardDraft.wechat)
                    TextField("备注", text: $cardDraft.notes, axis: .vertical).lineLimit(2...5)
                }
                Section {
                    Toggle("同时记住这位联系人（写入个人记忆）", isOn: $saveCardToMemory)
                } footer: {
                    Text("敏感字段（如完整手机号）会自动标记为仅本机可见，不发送给云端模型。")
                }

            case .whiteboard:
                Section("白板主题与摘要") {
                    TextField("主题", text: $boardDraft.topic)
                    TextField("核心摘要", text: $boardDraft.summary, axis: .vertical).lineLimit(2...6)
                }
                if !boardDraft.keyPoints.isEmpty {
                    Section("要点 · \(boardDraft.keyPoints.count)") {
                        ForEach(boardDraft.keyPoints.indices, id: \.self) { idx in
                            TextField("要点", text: $boardDraft.keyPoints[idx])
                        }
                        .onDelete { boardDraft.keyPoints.remove(atOffsets: $0) }
                    }
                }
                if !boardDraft.todos.isEmpty {
                    Section("行动项 · \(boardDraft.todos.count)") {
                        ForEach($boardDraft.todos) { $item in
                            HStack(spacing: 10) {
                                Button { item.keep.toggle() } label: {
                                    Image(systemName: item.keep ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.keep ? .teal : .secondary)
                                }
                                .buttonStyle(.plain)
                                VStack(alignment: .leading, spacing: 2) {
                                    TextField("待办事项", text: $item.title)
                                    if !item.owner.isEmpty {
                                        Text("负责人：\(item.owner)").font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .onDelete { boardDraft.todos.remove(atOffsets: $0) }
                    }
                }

            case .receipt:
                Section("票据信息") {
                    TextField("商户 / 开票方", text: $receiptDraft.merchant)
                    TextField("日期 (YYYY-MM-DD)", text: $receiptDraft.date)
                    TextField("总金额", text: $receiptDraft.totalAmount).keyboardType(.decimalPad)
                    TextField("币种", text: $receiptDraft.currency)
                    TextField("消费类目（如差旅/餐饮）", text: $receiptDraft.category)
                    TextField("发票号 / 税号", text: $receiptDraft.invoiceNumber)
                    TextField("备注", text: $receiptDraft.notes, axis: .vertical).lineLimit(2...4)
                }
                Section {
                    Toggle("同时导出为结构化 JSON 成果", isOn: $saveReceiptAsArtifact)
                } footer: {
                    Text("保存后可在「我的 → 成果」查看并一键分享给报销/表格工具。")
                }
            }

            if !ocrText.isEmpty {
                Section("原始 OCR 文本") {
                    Text(ocrText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            Section {
                Button("重新拍摄 / 选图") {
                    phase = .pick
                    notice = nil
                }
                .foregroundStyle(.secondary)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Processing & Persistence

    private func processImageData(_ data: Data) async {
        guard let image = UIImage(data: data) else {
            error = "无法解码照片。"
            return
        }
        capturedImage = image
        notice = nil
        phase = .processing

        let extracted = await Self.recognizeText(in: image)
        ocrText = extracted
        guard !extracted.isEmpty else {
            error = "未能从照片中识别出文字，请确保光线充足、文字清晰后重试。"
            phase = .pick
            return
        }

        let transport = model.makeTextTransport()
        if let output = await PhotoCaptureStructure.structure(ocrText: extracted, template: template, transport: transport) {
            switch output {
            case .businessCard(let c): cardDraft = c
            case .whiteboard(let b): boardDraft = b
            case .receipt(let r): receiptDraft = r
            }
        } else {
            notice = transport == nil
                ? "未配置模型且端侧模型不可用，已保留 OCR 原文供手动编辑。"
                : "自动结构化未命中，已保留 OCR 原文供手动编辑。"
            switch template {
            case .businessCard:
                cardDraft = PhotoCaptureStructure.BusinessCard(notes: extracted)
            case .whiteboard:
                boardDraft = PhotoCaptureStructure.Whiteboard(topic: "白板记录", summary: extracted)
            case .receipt:
                receiptDraft = PhotoCaptureStructure.Receipt(notes: extracted)
            }
        }
        phase = .review
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let dateStamp = Date.now.formatted(Date.FormatStyle(date: .numeric, time: .shortened).locale(Locale(identifier: "zh_CN")))

        switch template {
        case .businessCard:
            let title = cardDraft.name.isEmpty ? "名片 \(dateStamp)" : "名片：\(cardDraft.name)"
            let body = cardDraft.markdownSummary().isEmpty ? ocrText : cardDraft.markdownSummary()
            let note = Note(
                title: title,
                body: body,
                tags: ["名片"],
                people: cardDraft.name.isEmpty ? [] : [cardDraft.name],
                source: .photo
            )
            if let saved = await model.addNote(note) {
                SpotlightIndexer.index(note: saved)
            }
            if saveCardToMemory && !cardDraft.name.isEmpty {
                var desc = cardDraft.name
                if !cardDraft.company.isEmpty { desc += "，\(cardDraft.company)" }
                if !cardDraft.title.isEmpty { desc += " \(cardDraft.title)" }
                if !cardDraft.notes.isEmpty { desc += "（\(cardDraft.notes)）" }
                _ = await model.addProfileEntry(ProfileEditor.Draft(layer: .profile, content: "联系人：\(desc)"))
            }

        case .whiteboard:
            let title = boardDraft.topic.isEmpty ? "会议白板 \(dateStamp)" : "白板：\(boardDraft.topic)"
            let body = boardDraft.markdownBody().isEmpty ? ocrText : boardDraft.markdownBody()
            let note = Note(
                title: title,
                body: body,
                tags: ["白板"],
                source: .photo
            )
            if let saved = await model.addNote(note) {
                SpotlightIndexer.index(note: saved)
            }
            for item in boardDraft.todos where item.keep && !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                _ = await model.addTodo(Todo(
                    title: item.title.trimmingCharacters(in: .whitespacesAndNewlines),
                    notes: item.owner.isEmpty ? "来自白板：\(title)" : "负责人：\(item.owner) · 来自白板：\(title)",
                    dueAt: nil,
                    conversationID: nil,
                    source: .manual
                ))
            }

        case .receipt:
            let title = receiptDraft.merchant.isEmpty ? "票据 \(dateStamp)" : "票据：\(receiptDraft.merchant)"
            var lines: [String] = []
            if !receiptDraft.merchant.isEmpty { lines.append("- **商户**：\(receiptDraft.merchant)") }
            if !receiptDraft.date.isEmpty { lines.append("- **日期**：\(receiptDraft.date)") }
            if !receiptDraft.totalAmount.isEmpty { lines.append("- **金额**：\(receiptDraft.totalAmount) \(receiptDraft.currency)") }
            if !receiptDraft.category.isEmpty { lines.append("- **类目**：\(receiptDraft.category)") }
            if !receiptDraft.invoiceNumber.isEmpty { lines.append("- **票号**：\(receiptDraft.invoiceNumber)") }
            if !receiptDraft.notes.isEmpty { lines.append("\n\(receiptDraft.notes)") }
            let note = Note(
                title: title,
                body: lines.isEmpty ? ocrText : lines.joined(separator: "\n"),
                tags: ["票据"],
                source: .photo
            )
            if let saved = await model.addNote(note) {
                SpotlightIndexer.index(note: saved)
            }
            if saveReceiptAsArtifact {
                let slug = "receipt-\(Int(Date.now.timeIntervalSince1970))"
                _ = await model.saveArtifactJSON(filename: slug, jsonContent: receiptDraft.jsonString())
            }
        }

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    private nonisolated static func recognizeText(in image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }
        return await _Concurrency.Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                return lines.joined(separator: "\n")
            } catch {
                return ""
            }
        }.value
    }
}
