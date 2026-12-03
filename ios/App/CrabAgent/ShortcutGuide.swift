import SwiftUI

/// Steps for the Shortcuts app so "Hey Siri, <name>" works without saying
/// the app's name. Apple does not let an app create personal shortcuts, so
/// this is a copy-the-user-can-follow guide; the name is interpolated.
struct ShortcutGuide: View {
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("对 Siri 说“\(name)”就能直接交代事情，不用念 App 名。需要在系统「快捷指令」App 里建一次：")
                .font(.subheadline).foregroundStyle(.secondary)
            step(1, "新建快捷指令，添加动作「听写文本」（Dictate Text），语言选中文，关掉“完成后停止”）")
            step(2, "添加动作「URL」，填：", code: "crabagent://assistant?text=[听写的文本]")
            step(3, "添加动作「打开 URL」")
            step(4, "在快捷指令详情里打开「在 Siri 中显示」，把短语改成你想要的，比如“\(name)”")
            Divider()
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(.teal)
                Text("URL 里空格会自动编码，不用处理。建好后 Siri 听完你说的下一句就会打开 \(name) 开始处理。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func step(_ n: Int, _ text: String, code: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.caption.weight(.bold)).frame(width: 20, height: 20)
                .background(.teal.opacity(0.15), in: Circle()).foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 4) {
                Text(text).font(.subheadline)
                if let code {
                    Text(code).font(.caption.monospaced()).padding(6)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }
            }
        }
    }
}
