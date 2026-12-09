import AgentCore
import SwiftUI
import UIKit

/// Native block-level Markdown renderer backed by `MarkdownBlockParser`
/// (upgrade design Phase 1.2). Zero external dependencies; renders headings,
/// paragraphs with inline Markdown, lists, blockquotes, copyable code blocks,
/// and horizontally scrollable GFM tables.
struct MarkdownMessageView: View {
    let text: String

    private var blocks: [MarkdownBlockParser.Block] {
        MarkdownBlockParser.parse(text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                render(block)
                    .padding(.top, topSpacing(for: block, at: index))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func topSpacing(for block: MarkdownBlockParser.Block, at index: Int) -> CGFloat {
        guard index > 0 else { return 0 }
        let prev = blocks[index - 1]
        switch block {
        case .heading(let level, _):
            return level <= 2 ? 16 : 12
        case .table, .codeBlock:
            return 12
        case .thematicBreak:
            return 14
        case .bulletList, .orderedList:
            if case .paragraph = prev { return 8 }
            return 10
        case .blockquote:
            return 12
        case .paragraph:
            switch prev {
            case .heading: return 6
            case .table, .codeBlock, .blockquote: return 12
            default: return 12
            }
        }
    }

    @ViewBuilder
    private func render(_ block: MarkdownBlockParser.Block) -> some View {
        switch block {
        case .heading(let level, let title):
            Self.inlineText(title)
                .font(headingFont(level))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .paragraph(let body):
            Self.inlineText(body)
                .font(.body)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Self.inlineText(item)
                            .font(.body)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.leading, 4)

        case .orderedList(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, pair in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("\(pair.0).")
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Self.inlineText(pair.1)
                            .font(.body)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(.leading, 4)

        case .blockquote(let quote):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.teal.opacity(0.6))
                    .frame(width: 3)
                Self.inlineText(quote)
                    .font(.subheadline)
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 2)

        case .codeBlock(let language, let code, _):
            CodeBlockCard(language: language, code: code)

        case .table(let headers, let rows):
            TableCard(headers: headers, rows: rows)

        case .thematicBreak:
            Divider().padding(.vertical, 2)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return .title3.bold()
        case 2: return .headline
        default: return .subheadline.weight(.semibold)
        }
    }

    static func inlineText(_ raw: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        if let attr = try? AttributedString(markdown: raw, options: options) {
            return Text(attr)
        }
        return Text(raw)
    }
}

private struct CodeBlockCard: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language?.isEmpty == false ? language! : "代码")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    UIPasteboard.general.string = code
                    copied = true
                    _Concurrency.Task {
                        try? await _Concurrency.Task.sleep(for: .seconds(1.5))
                        copied = false
                    }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? .teal : .secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(uiColor: .tertiarySystemFill))

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(12)
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

private struct TableCard: View {
    let headers: [String]
    let rows: [[String]]

    private var columnAlignments: [Alignment] {
        headers.indices.map { col in
            guard col > 0 else { return .leading }
            let values = rows.compactMap { row -> String? in
                guard col < row.count else { return nil }
                let stripped = Self.stripInlineMarkdown(row[col]).trimmingCharacters(in: .whitespacesAndNewlines)
                return stripped.isEmpty ? nil : stripped
            }
            guard !values.isEmpty else { return .leading }
            return values.allSatisfy(Self.looksNumericValue) ? .trailing : .leading
        }
    }

    var body: some View {
        Group {
            if headers.count <= 4 {
                ViewThatFits(in: .horizontal) {
                    tableGrid(scrollable: false)
                    ScrollView(.horizontal, showsIndicators: true) {
                        tableGrid(scrollable: true)
                    }
                }
            } else {
                ScrollView(.horizontal, showsIndicators: true) {
                    tableGrid(scrollable: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func tableGrid(scrollable: Bool) -> some View {
        let alignments = columnAlignments
        return Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(headers.enumerated()), id: \.offset) { col, h in
                    let align = col < alignments.count ? alignments[col] : .leading
                    MarkdownMessageView.inlineText(h)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(scrollable ? 2 : 1)
                        .fixedSize(horizontal: !scrollable, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align)
                        .background(Color.primary.opacity(0.045))
                }
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { col, cell in
                        let align = col < alignments.count ? alignments[col] : .leading
                        let isNumeric = align == .trailing
                        MarkdownMessageView.inlineText(cell)
                            .font(isNumeric ? .footnote.monospacedDigit() : .footnote)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(isNumeric ? .trailing : .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: scrollable ? 240 : nil, alignment: align)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: align)
                            .textSelection(.enabled)
                    }
                }
                if rIdx < rows.count - 1 {
                    Divider()
                        .opacity(0.6)
                        .gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .frame(maxWidth: scrollable ? nil : .infinity, alignment: .leading)
    }

    private static func stripInlineMarkdown(_ raw: String) -> String {
        raw.replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "~~", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "*", with: "")
    }

    private static func looksNumericValue(_ text: String) -> Bool {
        guard text.count <= 28, text.contains(where: \.isNumber) else { return false }
        let allowed = CharacterSet.decimalDigits.union(
            CharacterSet(charactersIn: ".,+-±%‰¥$€£￥ /()（）元万亿千百个次条人天小时分秒月年件单笔倍")
        )
        return text.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}
