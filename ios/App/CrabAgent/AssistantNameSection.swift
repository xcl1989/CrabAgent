import SwiftUI

/// "What should I call my assistant?" + the Shortcuts guide using that name.
struct AssistantNameSection: View {
    @Environment(AssistantIdentity.self) private var identity
    @State private var draft = ""
    @State private var saved = false

    private var shownName: String {
        let d = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return d.isEmpty ? identity.name : d
    }

    var body: some View {
        Section {
            HStack {
                Text("助理名字")
                Spacer()
                TextField("助理", text: $draft)
                    .multilineTextAlignment(.trailing).disableAutocorrection(true)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 140)
                    .accessibilityIdentifier("assistant-name-field")
                Button("保存") {
                    if identity.update(to: draft) { saved = true }
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.trimmingCharacters(in: .whitespacesAndNewlines).count > AssistantIdentity.maxLength)
            }
            if saved {
                Label("已更新，小组件会显示新名字", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.green)
            }
        } header: { Text("怎么称呼") } footer: {
            Text("名字只用于小组件和你自己建的快捷指令，Siri 本身不需要知道。")
        }
        .onAppear { draft = identity.name }
        .onChange(of: draft) { _, _ in saved = false }
        Section {
            ShortcutGuide(name: shownName)
        } header: { Text("对 Siri 说“\(shownName)”") } footer: {
            Text("这是系统「快捷指令」App 里的个人快捷方式，App 不能替你创建，照上面四步建一次即可。之后说“嘿 Siri，\(shownName)”，再说你要做的事。")
        }
    }
}
