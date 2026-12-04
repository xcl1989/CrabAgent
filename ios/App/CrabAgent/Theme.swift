import SwiftUI

/// Shared visual language for the assistant surfaces (tools roadmap,
/// "界面优化"). Every card on Today / Chat / Search / Profile uses these
/// so the app reads as one product instead of five screens.
enum Theme {
    /// Corner radius for top-level cards.
    static let cardRadius: CGFloat = 18
    /// Spacing between sections on a scrolling page.
    static let sectionSpacing: CGFloat = 18
    static let accent = Color.teal
    static let cardBackground = Color(uiColor: .secondarySystemGroupedBackground)

    /// Card with the standard padding + corner radius.
    struct Card<Content: View>: View {
        var inset: CGFloat = 16
        @ViewBuilder var content: Content
        var body: some View {
            content
                .padding(inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        }
    }
}

extension View {
    func themeCard(inset: CGFloat = 16) -> some View {
        padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
    }

    /// Section heading used on scrolling pages; keeps hierarchy consistent.
    func themeSectionTitle() -> some View {
        font(.title3.bold()).accessibilityAddTraits(.isHeader)
    }
}

/// A small tag chip: #预算, #Q1. Neutral, never a button (tags are
/// informational in lists; tapping to search is the parent's job).
struct TagChip: View {
    let text: String
    var compact = false
    var body: some View {
        Text("#\(text)")
            .font(compact ? .caption2 : .caption)
            .foregroundStyle(.teal)
            .padding(.horizontal, compact ? 6 : 8)
            .padding(.vertical, compact ? 2 : 3)
            .background(Color.teal.opacity(0.10), in: Capsule())
            .lineLimit(1)
    }
}

/// Horizontal row of tag chips with a hard cap.
struct TagRow: View {
    let tags: [String]
    var max = 3
    var compact = false
    var body: some View {
        if !tags.isEmpty {
            HStack(spacing: 6) {
                ForEach(tags.prefix(max), id: \.self) { TagChip(text: $0, compact: compact) }
                if tags.count > max {
                    Text("+\(tags.count - max)").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Metadata line under a title: time + optional source glyph.
struct MetaLine: View {
    let date: Date
    var prefix: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let prefix { Text(prefix) }
            Text(date, style: .relative)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Shimmering placeholder shown while a side pass (digest / archive) runs.
struct SkeletonLine: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    @State private var phase = 0.0
    var body: some View {
        RoundedRectangle(cornerRadius: height / 2)
            .fill(Color.primary.opacity(0.08))
            .frame(width: width, height: height)
            .overlay(
                LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .offset(x: phase)
                    .mask(RoundedRectangle(cornerRadius: height / 2))
            )
            .onAppear {
                withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: false)) { phase = 160 }
            }
    }
}

/// The "share → conclusion" card: a short answer shown the moment a
/// shared document lands, before the user types anything.
struct DigestCard: View {
    let documentName: String
    let summary: String?
    let isGenerating: Bool
    let modelConfigured: Bool
    let onAsk: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.teal)
                Text(documentName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
            if let summary, !summary.isEmpty {
                let lines = summary.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
                Text(lines.first ?? summary)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if lines.count > 1 {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(lines.dropFirst(), id: \.self) { line in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(Color.teal).frame(width: 5, height: 5).padding(.top, 7)
                                Text(line).font(.footnote).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            } else if isGenerating {
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonLine(width: 220, height: 13)
                    SkeletonLine(width: 160, height: 11)
                }
                Text("正在读这份文件…").font(.caption).foregroundStyle(.secondary)
            } else if !modelConfigured {
                Text("配置模型后会自动生成结论；现在也可以直接提问。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let summary, !summary.isEmpty {
                HStack(spacing: 8) {
                    Button("展开讲讲") { onAsk("请详细说明\(documentName)的重点") }
                    Button("我该做什么") { onAsk("基于\(documentName)，我现在该做什么？") }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .font(.caption.weight(.semibold))
            }
        }
        .themeCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("digest-card")
    }
}
