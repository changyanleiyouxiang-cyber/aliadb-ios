import SwiftUI

enum Feature: String, Hashable, CaseIterable, Identifiable {
    case task, unlock, sysapp, install, ftp, apps, files, wireless, boot, wallpaper, power, command

    var id: String { rawValue }

    var title: String {
        switch self {
        case .task: return "任务管理器"
        case .unlock: return "解除限制"
        case .sysapp: return "系统应用"
        case .install: return "安装 APK"
        case .ftp: return "FTP 客户端"
        case .apps: return "应用管理"
        case .files: return "文件管理"
        case .wireless: return "无线调试"
        case .boot: return "开机动画"
        case .wallpaper: return "壁纸设置"
        case .power: return "关机重启"
        case .command: return "命令行"
        }
    }

    var icon: String {
        switch self {
        case .task: return "cpu"
        case .unlock: return "lock.open"
        case .sysapp: return "shippingbox"
        case .install: return "square.and.arrow.down"
        case .ftp: return "network"
        case .apps: return "square.grid.2x2"
        case .files: return "folder"
        case .wireless: return "antenna.radiowaves.left.and.right"
        case .boot: return "play.rectangle"
        case .wallpaper: return "photo"
        case .power: return "power"
        case .command: return "terminal"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AdbStore
    @State private var tab: Int = 0

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                NavigationStack { HomeView() }
                    .tabItem { Label("首页", systemImage: "house") }
                    .tag(0)

                NavigationStack { AppManagerView() }
                    .tabItem { Label("应用", systemImage: "square.grid.2x2") }
                    .tag(1)

                NavigationStack { FileManagerView() }
                    .tabItem { Label("文件", systemImage: "folder") }
                    .tag(2)

                NavigationStack { SettingsView() }
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .tag(3)
            }
            .tint(Color(hex: store.theme.accent))

            ToastView()
        }
        .onAppear { store.startAutoReconnect() }
    }
}

// MARK: - 首页
struct HomeView: View {
    @EnvironmentObject var store: AdbStore
    @State private var inputAddress: String = ""
    @State private var showHistory = false
    @State private var showScanner = false
    @State private var connecting = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        ZStack {
            Color(hex: store.theme.page).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    header
                    addressCard
                    deviceCard
                    usageCard
                    quickActions
                    featureGrid
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 40)
            }
            .refreshable { await store.refreshInfo() }
        }
        .navigationBarHidden(true)
        .navigationDestination(for: Feature.self) { feature in
            FeatureRouter.view(for: feature)
        }
        .sheet(isPresented: $showScanner) {
            LanScannerView { ip in
                inputAddress = ip
                showScanner = false
                Task { await doConnect() }
            }
        }
        .onAppear {
            if inputAddress.isEmpty {
                inputAddress = store.address.isEmpty ? (store.history.first ?? "") : store.address
            }
        }
    }

    // MARK: 顶部
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("阿离ADB")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(Color(hex: store.theme.ink))
                Text("车机调试助手 · iOS 版")
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: store.theme.ink2))
            }
            Spacer()
            StatePill()
            Button {
                Task { await store.refreshInfo() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(hex: store.theme.accent))
                    .padding(8)
                    .background(Color(hex: store.theme.card))
                    .clipShape(Circle())
            }
        }
        .padding(.top, 6)
    }

    // MARK: 地址卡
    private var addressCard: some View {
        AliCard {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.router")
                        .foregroundColor(Color(hex: store.theme.accent))
                    TextField("车机 IP:端口，如 192.168.1.20:5555", text: $inputAddress)
                        .keyboardType(.numbersAndPunctuation)
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .font(.system(size: 14))
                        .foregroundColor(Color(hex: store.theme.ink))
                    if !inputAddress.isEmpty {
                        Button {
                            inputAddress = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(Color(hex: store.theme.ink2).opacity(0.5))
                        }
                    }
                }

                HStack(spacing: 10) {
                    if store.state == .connected {
                        AliPrimaryButton(title: "断开连接", icon: "bolt.slash") {
                            store.disconnect()
                        }
                    } else {
                        AliPrimaryButton(title: connecting ? "连接中…" : "连接车机",
                                         icon: "bolt.horizontal",
                                         enabled: !connecting) {
                            Task { await doConnect() }
                        }
                    }
                    Button {
                        showScanner = true
                    } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Color(hex: store.theme.accent))
                            .frame(width: 46, height: 44)
                            .background(Color(hex: store.theme.accentSoft))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                if !store.history.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(store.history, id: \.self) { item in
                                Button {
                                    inputAddress = item
                                } label: {
                                    Text(item)
                                        .font(.system(size: 12))
                                        .foregroundColor(Color(hex: store.theme.ink2))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(Color(hex: store.theme.page))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func doConnect() async {
        connecting = true
        await store.connect(address: inputAddress)
        connecting = false
    }

    // MARK: 设备信息四格
    private var deviceCard: some View {
        AliCard(padding: 14) {
            VStack(spacing: 12) {
                HStack {
                    Text("设备信息")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink2))
                    Spacer()
                    if store.isRoot {
                        Text("ROOT")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color(hex: 0x2E7D53))
                            .clipShape(Capsule())
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    infoCell("安卓版本", store.info.androidVersion.isEmpty ? "--" : store.info.androidVersion)
                    infoCell("品牌", store.info.brand.isEmpty ? "--" : store.info.brand)
                    infoCell("型号", store.info.model.isEmpty ? "--" : store.info.model)
                    infoCell("序列号", store.info.serial.isEmpty ? "--" : store.info.serial)
                }
            }
        }
    }

    private func infoCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11))
                .foregroundColor(Color(hex: store.theme.ink2))
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(hex: store.theme.ink))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(hex: store.theme.page))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: 用量卡
    private var usageCard: some View {
        AliCard(padding: 14) {
            VStack(spacing: 14) {
                usageRow(title: "存储空间",
                         detail: String(format: "剩余 %.1f GB / 共 %.1f GB", store.info.storageFreeGB, store.info.storageTotalGB),
                         percent: store.info.storagePercent)
                usageRow(title: "运行内存",
                         detail: String(format: "可用 %.0f MB / 共 %.0f MB", store.info.ramFreeMB, store.info.ramTotalMB),
                         percent: store.info.ramPercent)
            }
        }
    }

    private func usageRow(title: String, detail: String, percent: Double) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(hex: store.theme.ink))
                Spacer()
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: store.theme.ink2))
            }
            UsageBar(percent: percent)
        }
    }

    // MARK: 快捷三格
    private var quickActions: some View {
        HStack(spacing: 10) {
            quickCell(.install)
            quickCell(.command)
            quickCell(.power)
        }
    }

    private func quickCell(_ feature: Feature) -> some View {
        NavigationLink(value: feature) {
            VStack(spacing: 8) {
                Image(systemName: feature.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(Color(hex: store.theme.accent))
                Text(feature.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(hex: store.theme.ink))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(hex: store.theme.card))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(hex: store.theme.line), lineWidth: 1)
            )
        }
    }

    // MARK: 功能网格
    private var featureGrid: some View {
        VStack(spacing: 10) {
            AliSectionTitle(text: "全部功能")
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Feature.allCases) { feature in
                    NavigationLink(value: feature) {
                        VStack(spacing: 6) {
                            Image(systemName: feature.icon)
                                .font(.system(size: 18, weight: .regular))
                                .foregroundColor(Color(hex: store.theme.ink))
                            Text(feature.title)
                                .font(.system(size: 10.5))
                                .foregroundColor(Color(hex: store.theme.ink2))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color(hex: store.theme.card))
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .stroke(Color(hex: store.theme.line), lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Text("连接前请在车机端开启「开发者选项 → USB 调试 / 网络调试」")
                .font(.system(size: 11))
                .foregroundColor(Color(hex: store.theme.ink2))
                .multilineTextAlignment(.center)
            Text("首次连接需在车机屏幕上确认授权弹窗")
                .font(.system(size: 11))
                .foregroundColor(Color(hex: store.theme.ink2))
        }
        .padding(.top, 8)
    }
}

// MARK: - 路由
enum FeatureRouter {
    @ViewBuilder
    static func view(for feature: Feature) -> some View {
        switch feature {
        case .task: TaskManagerView()
        case .unlock: UnlockView()
        case .sysapp: SystemAppView()
        case .install: InstallApkView()
        case .ftp: FtpView()
        case .apps: AppManagerView()
        case .files: FileManagerView()
        case .wireless: WirelessView()
        case .boot: BootAnimationView()
        case .wallpaper: WallpaperView()
        case .power: PowerView()
        case .command: CommandView()
        }
    }
}

// MARK: - 局域网扫描
struct LanScannerView: View {
    @EnvironmentObject var store: AdbStore
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = true
    @State private var results: [String] = []
    var onSelect: (String) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                Color(hex: store.theme.page).ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 12) {
                        if scanning {
                            ProgressView().padding(.top, 40)
                            Text("正在扫描同一局域网内开放 5555 端口的设备…")
                                .font(.system(size: 13))
                                .foregroundColor(Color(hex: store.theme.ink2))
                                .padding(.top, 6)
                        } else if results.isEmpty {
                            Image(systemName: "wifi.slash")
                                .font(.system(size: 34))
                                .foregroundColor(Color(hex: store.theme.ink2))
                                .padding(.top, 50)
                            Text("未发现设备，请确认车机与本机在同一个 Wi-Fi")
                                .font(.system(size: 13))
                                .foregroundColor(Color(hex: store.theme.ink2))
                        } else {
                            ForEach(results, id: \.self) { ip in
                                Button {
                                    onSelect("\(ip):5555")
                                } label: {
                                    HStack {
                                        Image(systemName: "car")
                                            .foregroundColor(Color(hex: store.theme.accent))
                                        Text(ip)
                                            .font(.system(size: 14, weight: .medium))
                                            .foregroundColor(Color(hex: store.theme.ink))
                                        Spacer()
                                        Text(":5555")
                                            .font(.system(size: 12))
                                            .foregroundColor(Color(hex: store.theme.ink2))
                                    }
                                    .padding(14)
                                    .background(Color(hex: store.theme.card))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("局域网扫描")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .task {
            results = await store.scanLan()
            scanning = false
        }
    }
}
