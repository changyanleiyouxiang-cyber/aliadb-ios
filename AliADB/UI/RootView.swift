import SwiftUI

enum Feature: String, CaseIterable, Identifiable {
    case info, tasks, unlock, sysapps, install, files, apps, wireless, boot, wallpaper, power, command, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .info: return "设备信息"
        case .tasks: return "任务管理"
        case .unlock: return "解除限制"
        case .sysapps: return "系统应用"
        case .install: return "安装 APK"
        case .files: return "文件管理"
        case .apps: return "应用管理"
        case .wireless: return "无线调试"
        case .boot: return "开机动画"
        case .wallpaper: return "壁纸设置"
        case .power: return "关机重启"
        case .command: return "命令行"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .info: return "info.circle"
        case .tasks: return "list.bullet.rectangle"
        case .unlock: return "lock.open"
        case .sysapps: return "square.stack.3d.up"
        case .install: return "square.and.arrow.down"
        case .files: return "folder"
        case .apps: return "square.grid.2x2"
        case .wireless: return "wifi"
        case .boot: return "play.rectangle"
        case .wallpaper: return "photo"
        case .power: return "power"
        case .command: return "terminal"
        case .settings: return "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        NavigationStack {
            AliPage(title: "阿离ADB") {
                connectionCard
                grid
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    NavigationLink(destination: SettingsPage()) {
                        Image(systemName: "gearshape")
                            .foregroundColor(store.theme.accentColor)
                    }
                }
            }
        }
    }

    private var connectionCard: some View {
        AliCard {
            AliSectionTitle(text: "车机连接")
            HStack(spacing: 10) {
                TextField("车机 IP", text: $store.address)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                TextField("端口", text: $store.port)
                    .keyboardType(.numberPad)
                    .frame(width: 76)
                    .textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 10) {
                AliActionButton(title: store.busy ? "连接中..." : "连接") {
                    store.connect()
                }
                AliActionButton(title: "断开", destructive: true) {
                    store.disconnect()
                }
            }
            HStack {
                Circle()
                    .fill(store.state.isConnected ? Color(hex: "#10B981") : Color(hex: "#EF4444"))
                    .frame(width: 8, height: 8)
                Text(store.state.label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(store.theme.isDark ? Color.white.opacity(0.7) : Color(hex: "#4B5563"))
                Spacer()
                if store.state.isConnected {
                    Button {
                        store.refreshInfo()
                    } label: {
                        Text("刷新")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(store.theme.accentColor)
                    }
                }
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            ForEach(Feature.allCases) { feature in
                if feature != .settings {
                    NavigationLink(destination: PageFactory.view(for: feature)) {
                        VStack(spacing: 8) {
                            Image(systemName: feature.icon)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(store.theme.accentColor)
                            Text(feature.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(store.theme.isDark ? Color(hex: "#161B29") : .white)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

enum PageFactory {
    @ViewBuilder
    static func view(for feature: Feature) -> some View {
        switch feature {
        case .info: InfoPage()
        case .tasks: TasksPage()
        case .unlock: UnlockPage()
        case .sysapps: SystemAppsPage()
        case .install: InstallPage()
        case .files: FilesPage()
        case .apps: AppsPage()
        case .wireless: WirelessPage()
        case .boot: BootAnimationPage()
        case .wallpaper: WallpaperPage()
        case .power: PowerPage()
        case .command: CommandPage()
        case .settings: SettingsPage()
        }
    }
}
