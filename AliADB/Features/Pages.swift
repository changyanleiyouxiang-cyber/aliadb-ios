import SwiftUI
import UniformTypeIdentifiers

// MARK: - Device info

struct InfoPage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        AliPage(title: "设备信息") {
            AliCard {
                AliSectionTitle(text: "基础信息")
                AliRow(title: "型号", detail: store.deviceInfo?.model ?? "-")
                AliRow(title: "品牌", detail: store.deviceInfo?.brand ?? "-")
                AliRow(title: "系统版本", detail: store.deviceInfo?.androidVersion ?? "-")
                AliRow(title: "SDK", detail: store.deviceInfo?.sdk ?? "-")
                AliRow(title: "序列号", detail: store.deviceInfo?.serial ?? "-")
                AliRow(title: "分辨率", detail: store.deviceInfo?.resolution ?? "-")
                AliRow(title: "架构", detail: store.deviceInfo?.abi ?? "-")
                AliRow(title: "运行时间", detail: store.deviceInfo?.uptime ?? "-")
                AliActionButton(title: "刷新") {
                    store.refreshInfo()
                }
            }
            AliCard {
                AliSectionTitle(text: "电池")
                AliOutput(text: store.deviceInfo?.battery ?? "-")
            }
            AliCard {
                AliSectionTitle(text: "连接")
                AliRow(title: "地址", detail: "\(store.address):\(store.port)")
                AliRow(title: "状态", detail: store.state.label)
                AliRow(title: "密钥指纹", detail: AdbKeys.shared.fingerprint())
            }
        }
        .onAppear {
            if store.state.isConnected && store.deviceInfo == nil {
                store.refreshInfo()
            }
        }
    }
}

// MARK: - Tasks

struct TasksPage: View {
    @EnvironmentObject var store: AppStore
    @State private var rows: [AdbService.ProcessRow] = []
    @State private var query = ""
    @State private var loading = false

    var body: some View {
        AliPage(title: "任务管理") {
            AliCard {
                HStack(spacing: 8) {
                    TextField("搜索进程", text: $query)
                        .textFieldStyle(.roundedBorder)
                    AliActionButton(title: loading ? "刷新中" : "刷新") {
                        reload()
                    }
                }
                AliOutput(text: "共 \(filtered.count) 个进程")
            }
            ForEach(filtered.prefix(80)) { row in
                AliCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                            Text("PID \(row.pid) · CPU \(row.cpu) · MEM \(row.mem) · \(row.user)")
                                .font(.system(size: 11))
                                .foregroundColor(store.theme.isDark ? Color.white.opacity(0.5) : Color(hex: "#6B7280"))
                        }
                        Spacer()
                        Button {
                            store.service.killProcess(row.pid) { result in
                                DispatchQueue.main.async {
                                    switch result {
                                    case .success(let out): store.output = out
                                    case .failure(let err): store.output = err.localizedDescription
                                    }
                                    reload()
                                }
                            }
                        } label: {
                            Text("结束")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(hex: "#EF4444"))
                        }
                    }
                }
            }
        }
        .onAppear { reload() }
    }

    private var filtered: [AdbService.ProcessRow] {
        if query.isEmpty { return rows }
        return rows.filter { $0.name.lowercased().contains(query.lowercased()) }
    }

    private func reload() {
        loading = true
        store.service.processes { list in
            DispatchQueue.main.async {
                rows = list
                loading = false
            }
        }
    }
}

// MARK: - Unlock restrictions

struct UnlockPage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        AliPage(title: "解除安装限制") {
            AliCard {
                AliSectionTitle(text: "一键处理")
                AliActionButton(title: "关闭安装校验") {
                    store.busy = true
                    store.service.unlockInstallRestriction { result in
                        DispatchQueue.main.async {
                            store.busy = false
                            switch result {
                            case .success(let out): store.output = out.isEmpty ? "done" : out
                            case .failure(let err): store.output = err.localizedDescription
                            }
                        }
                    }
                }
                AliActionButton(title: "查询当前状态") {
                    store.run("settings get global verifier_verify_adb_installs; settings get secure install_non_market_apps; settings get global package_verifier_enable")
                }
                AliActionButton(title: "恢复默认校验", destructive: true) {
                    store.run("settings put global verifier_verify_adb_installs 1; settings put global package_verifier_enable 1")
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
            AliCard {
                AliSectionTitle(text: "说明")
                Text("关闭校验后可直接安装第三方 APK，无需在车机上反复确认来源。部分系统需要 root 才能修改 secure 表项。")
                    .font(.system(size: 12))
                    .foregroundColor(store.theme.isDark ? Color.white.opacity(0.6) : Color(hex: "#4B5563"))
            }
        }
    }
}

// MARK: - Packages

struct SystemAppsPage: View {
    var body: some View {
        PackageListPage(system: true)
    }
}

struct AppsPage: View {
    var body: some View {
        PackageListPage(system: false)
    }
}

struct PackageListPage: View {
    @EnvironmentObject var store: AppStore
    let system: Bool

    @State private var rows: [AdbService.AppRow] = []
    @State private var query = ""
    @State private var selected: AdbService.AppRow?
    @State private var loading = false

    var body: some View {
        AliPage(title: system ? "系统应用" : "应用管理") {
            AliCard {
                HStack(spacing: 8) {
                    TextField("搜索包名", text: $query)
                        .textFieldStyle(.roundedBorder)
                    AliActionButton(title: loading ? "加载中" : "刷新") {
                        reload()
                    }
                }
                AliOutput(text: "共 \(filtered.count) 个应用")
            }
            ForEach(filtered.prefix(60)) { row in
                AliCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.packageName)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                                .lineLimit(1)
                        }
                        Spacer()
                        Button {
                            selected = row
                        } label: {
                            Text("操作")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(store.theme.accentColor)
                        }
                    }
                }
            }
            if let app = selected {
                AliCard {
                    AliSectionTitle(text: app.packageName)
                    ForEach(AdbService.AppAction.allCases) { action in
                        AliActionButton(title: action.title, destructive: action == .uninstall) {
                            store.busy = true
                            store.service.appAction(action, pkg: app.packageName) { result in
                                DispatchQueue.main.async {
                                    store.busy = false
                                    switch result {
                                    case .success(let out): store.output = out.isEmpty ? "\(action.title) 已执行" : out
                                    case .failure(let err): store.output = err.localizedDescription
                                    }
                                }
                            }
                        }
                    }
                    AliOutput(text: store.output)
                }
            }
        }
        .onAppear { reload() }
    }

    private var filtered: [AdbService.AppRow] {
        if query.isEmpty { return rows }
        return rows.filter { $0.packageName.lowercased().contains(query.lowercased()) }
    }

    private func reload() {
        loading = true
        store.service.apps(system: system) { list in
            DispatchQueue.main.async {
                rows = list
                loading = false
            }
        }
    }
}

// MARK: - Install APK

struct InstallPage: View {
    @EnvironmentObject var store: AppStore
    @State private var importing = false
    @State private var fileName = ""

    var body: some View {
        AliPage(title: "安装 APK") {
            AliCard {
                AliSectionTitle(text: "从本机选择")
                AliActionButton(title: "选择 APK 文件") {
                    importing = true
                }
                AliRow(title: "已选择", detail: fileName.isEmpty ? "未选择" : fileName)
                AliActionButton(title: "安装到车机") {
                    install()
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "apk") ?? .data], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    pending = url
                    fileName = url.lastPathComponent
                }
            case .failure(let err):
                store.output = err.localizedDescription
            }
        }
    }

    @State private var pending: URL?

    private func install() {
        guard let url = pending else {
            store.output = "请先选择 APK"
            return
        }
        store.busy = true
        store.output = "正在上传并安装..."
        store.service.installAPK(localURL: url) { result in
            DispatchQueue.main.async {
                store.busy = false
                switch result {
                case .success(let out): store.output = out
                case .failure(let err): store.output = err.localizedDescription
                }
            }
        }
    }
}

// MARK: - Files

struct FilesPage: View {
    @EnvironmentObject var store: AppStore
    @State private var path = "/sdcard"
    @State private var items: [RemoteFile] = []
    @State private var loading = false
    @State private var importing = false
    @State private var pendingUpload: URL?

    var body: some View {
        AliPage(title: "文件管理") {
            AliCard {
                AliSectionTitle(text: "当前目录")
                Text(path)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                HStack(spacing: 8) {
                    AliActionButton(title: "上一级") { goUp() }
                    AliActionButton(title: "刷新") { reload() }
                }
                AliActionButton(title: "上传文件到此目录") {
                    importing = true
                }
            }
            AliCard {
                AliSectionTitle(text: loading ? "加载中" : "\(items.count) 项")
                ForEach(Array(items.prefix(80).enumerated()), id: \.offset) { pair in
                    HStack(spacing: 8) {
                        Image(systemName: pair.element.isDirectory ? "folder" : "doc")
                            .foregroundColor(store.theme.accentColor)
                            .frame(width: 18)
                        Text(pair.element.name)
                            .font(.system(size: 12))
                            .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                            .lineLimit(1)
                        Spacer()
                        if pair.element.isDirectory {
                            Button("进入") { open(pair.element.name) }
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(store.theme.accentColor)
                        } else {
                            Button("下载") { download(pair.element.name) }
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(store.theme.accentColor)
                        }
                        Button("删除") { remove(pair.element.name) }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color(hex: "#EF4444"))
                    }
                    .padding(.vertical, 4)
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
        }
        .onAppear { reload() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                upload(url)
            }
        }
    }

    private func reload() {
        loading = true
        store.service.list(path) { result in
            DispatchQueue.main.async {
                loading = false
                switch result {
                case .success(let list): items = list
                case .failure(let err): store.output = err.localizedDescription
                }
            }
        }
    }

    private func open(_ name: String) {
        let next = path.hasSuffix("/") ? path + name : path + "/" + name
        path = next
        reload()
    }

    private func goUp() {
        guard path != "/" else { return }
        var parts = path.split(separator: "/").map(String.init)
        if !parts.isEmpty { parts.removeLast() }
        path = "/" + parts.joined(separator: "/")
        if path.isEmpty { path = "/" }
        reload()
    }

    private func readPath(_ name: String) -> String {
        path.hasSuffix("/") ? path + name : path + "/" + name
    }

    private func download(_ name: String) {
        let remote = readPath(name)
        store.output = "下载 \(remote) ..."
        store.service.download(remotePath: remote) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let url): store.output = "已保存到 \(url.path)"
                case .failure(let err): store.output = err.localizedDescription
                }
            }
        }
    }

    private func remove(_ name: String) {
        let remote = readPath(name)
        store.service.deleteRemote(remote) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let out): store.output = out.isEmpty ? "已删除 \(remote)" : out
                case .failure(let err): store.output = err.localizedDescription
                }
                reload()
            }
        }
    }

    private func upload(_ url: URL) {
        let remote = path.hasSuffix("/") ? path + url.lastPathComponent : path + "/" + url.lastPathComponent
        store.output = "上传到 \(remote) ..."
        store.service.upload(localURL: url, remotePath: remote) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let msg): store.output = msg
                case .failure(let err): store.output = err.localizedDescription
                }
                reload()
            }
        }
    }
}

// MARK: - Wireless debugging

struct WirelessPage: View {
    @EnvironmentObject var store: AppStore
    @State private var port = "5555"

    var body: some View {
        AliPage(title: "无线调试") {
            AliCard {
                AliSectionTitle(text: "开启端口")
                HStack(spacing: 8) {
                    TextField("端口", text: $port)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)
                    AliActionButton(title: "应用") {
                        guard let p = UInt16(port) else { return }
                        store.service.enableWirelessDebug(port: p) { result in
                            DispatchQueue.main.async {
                                switch result {
                                case .success(let out): store.output = out.isEmpty ? "已设置 \(p)" : out
                                case .failure(let err): store.output = err.localizedDescription
                                }
                            }
                        }
                    }
                }
                AliActionButton(title: "查看 adb 端口") {
                    store.run("getprop service.adb.tcp.port; netstat -ltn 2>/dev/null | grep 5555")
                }
            }
            AliCard {
                AliSectionTitle(text: "用当前 IP 直连")
                Text("\(store.address):\(store.port)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                AliActionButton(title: "用此地址连接") {
                    store.port = port
                    store.connect()
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
        }
    }
}

// MARK: - Boot animation

struct BootAnimationPage: View {
    @EnvironmentObject var store: AppStore
    @State private var importing = false
    @State private var frames: [URL] = []
    @State private var fps = "12"

    var body: some View {
        AliPage(title: "开机动画") {
            AliCard {
                AliSectionTitle(text: "帧序列")
                AliActionButton(title: "选择图片（可多选）") {
                    importing = true
                }
                AliRow(title: "已选择", detail: "\(frames.count) 张")
                HStack(spacing: 8) {
                    TextField("帧率", text: $fps)
                        .keyboardType(.numberPad)
                        .frame(width: 70)
                        .textFieldStyle(.roundedBorder)
                    AliActionButton(title: "生成并推送") {
                        build()
                    }
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
            AliCard {
                AliSectionTitle(text: "说明")
                Text("开机动画大小为 1080x1920、帧率按填写值。推送目标为 /system/media/bootanimation.zip，需要车机 root 权限。")
                    .font(.system(size: 12))
                    .foregroundColor(store.theme.isDark ? Color.white.opacity(0.6) : Color(hex: "#4B5563"))
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                frames = urls
                store.output = "已选择 \(urls.count) 张图片"
            case .failure(let err):
                store.output = err.localizedDescription
            }
        }
    }

    private func build() {
        guard !frames.isEmpty else {
            store.output = "请先选择图片"
            return
        }
        let rate = Int(fps) ?? 12
        guard let data = ZipWriter.bootAnimation(images: frames.sorted { $0.lastPathComponent < $1.lastPathComponent },
                                                  width: 1080,
                                                  height: 1920,
                                                  fps: rate) else {
            store.output = "生成失败：至少需要 1 张有效图片"
            return
        }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = dir.appendingPathComponent("bootanimation.zip")
        do {
            try data.write(to: url)
        } catch {
            store.output = error.localizedDescription
            return
        }
        store.service.pushBootAnimation(localURL: url) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let out): store.output = out
                case .failure(let err): store.output = err.localizedDescription
                }
            }
        }
    }
}

// MARK: - Wallpaper

struct WallpaperPage: View {
    @EnvironmentObject var store: AppStore
    @State private var importing = false
    @State private var picked: URL?

    var body: some View {
        AliPage(title: "壁纸设置") {
            AliCard {
                AliSectionTitle(text: "选择图片")
                AliActionButton(title: "从相册选择") {
                    importing = true
                }
                AliRow(title: "已选择", detail: picked?.lastPathComponent ?? "未选择")
                AliActionButton(title: "推送到车机并设置") {
                    push()
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                picked = url
            }
        }
    }

    private func push() {
        guard let url = picked else {
            store.output = "请先选择图片"
            return
        }
        store.service.setWallpaper(localURL: url) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let out): store.output = out
                case .failure(let err): store.output = err.localizedDescription
                }
            }
        }
    }
}

// MARK: - Power

struct PowerPage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        AliPage(title: "关机重启") {
            AliCard {
                AliSectionTitle(text: "电源操作")
                ForEach(AdbService.PowerAction.allCases) { action in
                    AliActionButton(title: action.title, destructive: action != .sleep) {
                        store.service.powerAction(action) { result in
                            DispatchQueue.main.async {
                                switch result {
                                case .success(let out): store.output = out.isEmpty ? "已发送 \(action.title)" : out
                                case .failure(let err): store.output = err.localizedDescription
                                }
                            }
                        }
                    }
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
        }
    }
}

// MARK: - Command line

struct CommandPage: View {
    @EnvironmentObject var store: AppStore
    @State private var command = "getprop ro.product.model"
    @State private var history: [String] = []

    var body: some View {
        AliPage(title: "命令行") {
            AliCard {
                AliSectionTitle(text: "命令")
                TextField("输入 shell 命令", text: $command)
                    .textFieldStyle(.roundedBorder)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                AliActionButton(title: "执行") {
                    run()
                }
                ForEach(Array(history.prefix(10).enumerated()), id: \.offset) { pair in
                    Button {
                        command = pair.element
                    } label: {
                        Text(pair.element)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(store.theme.accentColor)
                            .lineLimit(1)
                    }
                }
            }
            AliCard {
                AliSectionTitle(text: "输出")
                AliOutput(text: store.output)
            }
        }
    }

    private func run() {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        history.insert(cmd, at: 0)
        store.run(cmd)
    }
}

// MARK: - Settings

struct SettingsPage: View {
    @EnvironmentObject var store: AppStore
    @State private var confirmReset = false

    var body: some View {
        AliPage(title: "设置") {
            AliCard {
                AliSectionTitle(text: "外观主题")
                ForEach(AliTheme.all, id: \.id) { theme in
                    Button {
                        store.setTheme(theme)
                    } label: {
                        HStack {
                            Circle()
                                .fill(theme.accentColor)
                                .frame(width: 16, height: 16)
                            Text(theme.name)
                                .font(.system(size: 13))
                                .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                            Spacer()
                            if store.themeId == theme.id {
                                Image(systemName: "checkmark")
                                    .foregroundColor(store.theme.accentColor)
                            }
                        }
                    }
                }
            }
            AliCard {
                AliSectionTitle(text: "连接")
                Toggle("自动重连", isOn: $store.autoReconnect)
                    .font(.system(size: 13))
                AliRow(title: "默认地址", detail: "\(store.address):\(store.port)")
                AliRow(title: "ADB 密钥", detail: AdbKeys.shared.fingerprint())
                AliActionButton(title: "重置 ADB 密钥", destructive: true) {
                    confirmReset = true
                }
            }
            AliCard {
                AliSectionTitle(text: "日志")
                ForEach(Array(store.log.prefix(20).enumerated()), id: \.offset) { pair in
                    Text(pair.element)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(store.theme.isDark ? Color.white.opacity(0.7) : Color(hex: "#4B5563"))
                }
            }
            AliCard {
                AliSectionTitle(text: "关于")
                AliRow(title: "名称", detail: "阿离ADB")
                AliRow(title: "版本", detail: "1.0.0")
                Text("用于车机无线调试的 iOS 客户端，覆盖设备信息、任务、应用、文件、开机动画、壁纸与命令行等常用能力。")
                    .font(.system(size: 12))
                    .foregroundColor(store.theme.isDark ? Color.white.opacity(0.6) : Color(hex: "#4B5563"))
            }
        }
        .alert("重置后需在车机上重新确认调试授权", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                AdbKeys.shared.reset()
                store.output = "ADB 密钥已重置"
            }
        }
    }
}
