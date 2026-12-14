import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: AdbStore
    @State private var showResetKey = false

    var body: some View {
        AliPage(title: "设置") {
            // 外观主题
            AliCard {
                VStack(alignment: .leading, spacing: 10) {
                    AliSectionTitle(text: "外观主题")
                    HStack(spacing: 10) {
                        ForEach(AppTheme.all) { theme in
                            Button {
                                store.selectTheme(theme)
                            } label: {
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(Color(hex: theme.accent))
                                        .frame(height: 34)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .stroke(Color(hex: theme.ink).opacity(store.themeId == theme.id ? 0.9 : 0),
                                                        lineWidth: 2)
                                        )
                                    Text(theme.name)
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(hex: store.theme.ink2))
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            // 连接行为
            AliCard {
                VStack(spacing: 10) {
                    Toggle(isOn: Binding(
                        get: { store.autoReconnect },
                        set: { store.autoReconnect = $0 }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("断线自动重连")
                                .font(.system(size: 13))
                                .foregroundColor(Color(hex: store.theme.ink))
                            Text("车机熄火或掉线后自动尝试重连")
                                .font(.system(size: 10))
                                .foregroundColor(Color(hex: store.theme.ink2))
                        }
                    }
                    .tint(Color(hex: store.theme.accent))

                    Divider().opacity(0.4)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("地址历史")
                                .font(.system(size: 13))
                                .foregroundColor(Color(hex: store.theme.ink))
                            Text("共 \(store.history.count) 条记录")
                                .font(.system(size: 10))
                                .foregroundColor(Color(hex: store.theme.ink2))
                        }
                        Spacer()
                        Button("清空") {
                            store.clearHistory()
                            store.showToast("历史地址已清空")
                        }
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.accent))
                    }
                }
            }

            // ADB 密钥
            AliCard {
                VStack(alignment: .leading, spacing: 8) {
                    AliSectionTitle(text: "ADB 公钥")
                    Text(AdbCrypto.shared.keyFingerprint)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .lineLimit(4)
                    Button("重新生成密钥") {
                        showResetKey = true
                    }
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: store.theme.accent))
                }
            }

            // 关于
            AliCard {
                VStack(alignment: .leading, spacing: 6) {
                    AliSectionTitle(text: "关于")
                    infoRow("名称", "阿离ADB")
                    infoRow("版本", Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
                    infoRow("用途", "车机无线 ADB 调试助手")
                    Text("部分功能（系统应用、开机动画、壁纸替换、解除限制）需要车机具备 root 权限。请在了解风险的前提下使用，操作前建议先备份。")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .padding(.top, 2)
                }
            }
        }
        .alert("重新生成 ADB 密钥？", isPresented: $showResetKey) {
            Button("取消", role: .cancel) {}
            Button("确定", role: .destructive) {
                AdbCrypto.shared.regenerate()
                store.showToast("已生成新密钥，下次连接需重新授权")
            }
        } message: {
            Text("生成后车机上的旧授权会失效，需要重新在车机上点「允许」。")
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(Color(hex: store.theme.ink2))
            Spacer()
            Text(value)
                .font(.system(size: 12))
                .foregroundColor(Color(hex: store.theme.ink))
        }
    }
}
