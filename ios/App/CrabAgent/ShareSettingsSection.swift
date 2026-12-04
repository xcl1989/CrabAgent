import SwiftUI

/// "After a share is saved, open the main app" (default off). Stored in
/// the App Group so the share extension reads the same switch.
struct ShareSettingsSection: View {
    @State private var openAfterShare = ShareOpenPreference.enabled

    var body: some View {
        Section {
            Toggle("分享后打开 CrabAgent", isOn: Binding(
                get: { openAfterShare },
                set: { on in
                    openAfterShare = on
                    ShareOpenPreference.set(on)
                }
            ))
            .accessibilityIdentifier("open-app-after-share")
        } header: { Text("分享") } footer: {
            Text("在微信、「文件」里用「用其他应用打开」或分享面板把内容交给 CrabAgent 后，自动切到 CrabAgent 查看结论。关闭则留在原来的 App，内容会在下次打开时出现。")
        }
        .onAppear { openAfterShare = ShareOpenPreference.enabled }
    }
}
