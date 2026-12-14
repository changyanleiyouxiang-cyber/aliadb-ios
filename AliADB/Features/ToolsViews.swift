import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 解除安装限制
struct UnlockView: View {
    @EnvironmentObject var store: AdbStore
    @State private var status = "未检测"
    @State private var busy = false
    @State private var logs: [String] = []
    @State private var analysis: [String] = []
    @State private var patchURL: URL?
    @State private var patchPath = ""
    @State private var showPicker = false

    var body: some View {
        AliPage(title: "解除安装限制") {
            AliCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("作用").font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink))
                    Text("解除车机对第三方 APK 的安装白名单限制，通过补丁 services.odex 的方式放行安装。操作前会自动备份原文件。")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            AliCard(padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前状态").font(.system(size: 11)).foregroundColor(Color(hex: store.theme.ink2))
                        Text(status).font(.system(size: 15, weight: .bold)).foregroundColor(Color(hex: store.theme.ink))
                    }
                    Spacer()
                    if busy { ProgressView() }
                }
            }

            HStack(spacing: 10) {
                AliPrimaryButton(title: "智能分析", icon: "sparkle.magnifyingglass", enabled: !busy) {
                    Task { await analyze() }
                }
                AliGhostButton(title: "检测状态", enabled: !busy) {
                    Task { await check() }
                }
            }

            AliCard {
                VStack(spacing: 10) {
                    AliPrimaryButton(title: patchURL == nil ? "选择补丁文件" : "应用补丁解除限制", icon: "lock.open", enabled: !busy) {
                        if patchURL == nil {
                            showPicker = true
                        } else {
                            Task { await apply() }
                        }
                    }
                    if let url = patchURL {
                        Text(url.lastPathComponent)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color(hex: store.theme.ink2))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("或使用车机上已有的补丁路径")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: store.theme.ink2))
                        HStack(spacing: 8) {
                            TextField("/data/local/tmp/services.odex.new", text: $patchPath)
                                .font(.system(size: 11, design: .monospaced))
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                                .padding(9)
                                .background(Color(hex: store.theme.page))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Button("应用") {
                                Task { await applyWithPatch() }
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(hex: store.theme.accent))
                            .disabled(busy)
                        }
                    }
                    Button {
                        Task { await rollback() }
                    } label: {
                        Text("回滚到原版")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(Color(hex: 0xB5453A))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color(hex: 0xB5453A).opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(busy)
                }
            }

            if !analysis.isEmpty {
                AliCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("分析结果").font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(hex: store.theme.ink))
                        ForEach(Array(analysis.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(Color(hex: store.theme.ink2))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }

            LogPanel(title: "执行日志", logs: logs)
        }
        .task { await check() }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(types: [.data, .item], allowsMultiple: false) { urls in
                showPicker = false
                patchURL = urls.first
            }
        }
    }

    private func check() async {
        guard store.state == .connected else { status = "未连接车机"; return }
        busy = true
        do {
            let state = try await store.run { try store.client.unlockStatus() }
            status = state
        } catch {
            status = "检测失败"
            logs.append(error.localizedDescription)
        }
        busy = false
    }

    private func analyze() async {
        guard store.state == .connected else { return }
        busy = true
        analysis = []
        do {
            let result = try await store.run { try store.client.analyzeUnlock() }
            analysis = result
        } catch {
            analysis = ["分析失败：\(error.localizedDescription)"]
        }
        busy = false
    }

    private func apply() async {
        guard store.state == .connected else { return }
        guard let url = patchURL else {
            appendLog("请先选择补丁文件")
            return
        }
        busy = true
        appendLog("开始应用补丁 \(url.lastPathComponent)…")
        do {
            let data = try Data(contentsOf: url)
            let out = try await store.run {
                try store.client.applyUnlockPatch(patchData: data, expectedCRC: nil)
            }
            appendLog(out)
            await check()
        } catch {
            appendLog("失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func applyWithPatch() async {
        guard store.state == .connected else { return }
        let path = patchPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else {
            appendLog("请填写车机上的补丁路径")
            return
        }
        busy = true
        appendLog("使用车机补丁 \(path)…")
        do {
            let out = try await store.run { try store.client.applyUnlockPatchFile(path) }
            appendLog(out)
            await check()
        } catch {
            appendLog("失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func rollback() async {
        guard store.state == .connected else { return }
        busy = true
        appendLog("开始回滚…")
        do {
            let out = try await store.run { try store.client.rollbackUnlock() }
            appendLog(out)
            await check()
        } catch {
            appendLog("回滚失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func appendLog(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        logs.append(trimmed)
    }
}

// MARK: - 系统应用注入
struct SystemAppView: View {
    @EnvironmentObject var store: AdbStore
    @State private var selectedApk: URL?
    @State private var rawPath = ""
    @State private var packageName = ""
    @State private var minSdk = "21"
    @State private var hasNative = false
    @State private var overwrite = false
    @State private var backup = true
    @State private var busy = false
    @State private var logs: [String] = []
    @State private var injected: [InjectedEntry] = []
    @State private var showPicker = false

    struct InjectedEntry: Identifiable {
        let packageName: String
        let dir: String
        var id: String { dir }
        var label: String { AppNameTable.translate(packageName) }
    }

    var body: some View {
        AliPage(title: "装成系统应用") {
            AliCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("把普通 APK 注入为系统应用，开机自启、获得更高权限，可绕过部分限制。")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            AliCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("选择 APK").font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink))
                    Button {
                        showPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "doc.badge.plus")
                                .foregroundColor(Color(hex: store.theme.accent))
                            Text(selectedApk?.lastPathComponent ?? "从本机文件中选择 APK")
                                .font(.system(size: 13))
                                .foregroundColor(selectedApk == nil ? Color(hex: store.theme.ink2) : Color(hex: store.theme.ink))
                                .lineLimit(1)
                            Spacer()
                        }
                        .padding(12)
                        .background(Color(hex: store.theme.page))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    Text("或输入车机上的 APK 路径").font(.system(size: 11)).foregroundColor(Color(hex: store.theme.ink2))
                    TextField("/sdcard/app.apk", text: $rawPath)
                        .font(.system(size: 12, design: .monospaced))
                        .autocapitalization(.none)
                        .disableAutocorrection(true)
                        .padding(10)
                        .background(Color(hex: store.theme.page))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }

            AliCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("注入参数").font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink))
                    labeledField("包名（留空自动识别）", text: $packageName, placeholder: "com.example.app")
                    labeledField("minSdk", text: $minSdk, placeholder: "21")
                    Toggle("含 native 库 (lib)", isOn: $hasNative)
                        .font(.system(size: 12))
                        .tint(Color(hex: store.theme.accent))
                    Toggle("覆盖更新已有应用", isOn: $overwrite)
                        .font(.system(size: 12))
                        .tint(Color(hex: store.theme.accent))
                    Toggle("注入前备份", isOn: $backup)
                        .font(.system(size: 12))
                        .tint(Color(hex: store.theme.accent))
                }
            }

            AliPrimaryButton(title: busy ? "注入中…" : "开始注入", icon: "shippingbox", enabled: !busy) {
                Task { await inject() }
            }

            if !injected.isEmpty {
                AliCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("已注入应用").font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(hex: store.theme.ink))
                        ForEach(injected) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.label).font(.system(size: 12, weight: .medium))
                                        .foregroundColor(Color(hex: store.theme.ink))
                                    Text(item.packageName).font(.system(size: 10))
                                        .foregroundColor(Color(hex: store.theme.ink2))
                                    Text(item.dir).font(.system(size: 9, design: .monospaced))
                                        .foregroundColor(Color(hex: store.theme.ink2).opacity(0.7))
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button("卸载回滚") {
                                    Task { await removeInjected(item) }
                                }
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: 0xB5453A))
                            }
                        }
                    }
                }
            }

            LogPanel(title: "注入日志", logs: logs)
        }
        .task { await loadInjected() }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(types: [UTType(filenameExtension: "apk") ?? .data, .data], allowsMultiple: false) { urls in
                showPicker = false
                selectedApk = urls.first
            }
        }
    }

    private func labeledField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundColor(Color(hex: store.theme.ink2))
            TextField(placeholder, text: text)
                .font(.system(size: 12, design: .monospaced))
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .padding(9)
                .background(Color(hex: store.theme.page))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func inject() async {
        guard store.state == .connected else { return }
        var localPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        logs.removeAll()
        do {
            if let apk = selectedApk {
                let data = try Data(contentsOf: apk)
                let remote = "/data/local/tmp/\(apk.lastPathComponent)"
                logs.append("上传 APK 到 \(remote)…")
                try await store.run { try store.client.push(data: data, remotePath: remote) }
                localPath = remote
            }
            guard !localPath.isEmpty else {
                logs.append("请先选择 APK 或填写车机路径")
                busy = false
                return
            }
            logs.append("开始注入 \(localPath)…")
            let out = try await store.run {
                try store.client.injectSystemAppFromDevice(apkPath: localPath,
                                                           packageName: packageName,
                                                           hasNativeLib: hasNative,
                                                           overwrite: overwrite,
                                                           backupFirst: backup)
            }
            logs.append(out)
            await loadInjected()
        } catch {
            logs.append("注入失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func loadInjected() async {
        guard store.state == .connected else { return }
        let entries = await (try? store.run { store.client.injectedSystemAppEntries() }) ?? []
        injected = entries.map { InjectedEntry(packageName: $0.packageName, dir: $0.dir) }
    }

    private func removeInjected(_ item: InjectedEntry) async {
        do {
            let out = try await store.run { try store.client.removeInjectedApp(dir: item.dir) }
            logs.append(out)
            await loadInjected()
        } catch {
            logs.append("卸载失败：\(error.localizedDescription)")
        }
    }
}

// MARK: - 安装 APK
struct InstallApkView: View {
    @EnvironmentObject var store: AdbStore
    @State private var apkURL: URL?
    @State private var busy = false
    @State private var logs: [String] = []
    @State private var showPicker = false
    @State private var rebootInstall = false

    var body: some View {
        AliPage(title: "安装 APK") {
            AliCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("从本机选择 APK 上传到车机并安装。若车机有安装白名单限制，请先使用「解除限制」。")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button {
                showPicker = true
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.down.on.square")
                        .font(.system(size: 22))
                        .foregroundColor(Color(hex: store.theme.accent))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(apkURL?.lastPathComponent ?? "选择 APK 文件")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(Color(hex: store.theme.ink))
                            .lineLimit(1)
                        if let url = apkURL, let size = fileSize(url) {
                            Text(size).font(.system(size: 11))
                                .foregroundColor(Color(hex: store.theme.ink2))
                        } else {
                            Text("支持 .apk").font(.system(size: 11))
                                .foregroundColor(Color(hex: store.theme.ink2))
                        }
                    }
                    Spacer()
                }
                .padding(16)
                .background(Color(hex: store.theme.card))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color(hex: store.theme.line), lineWidth: 1)
                )
            }

            AliCard(padding: 14) {
                Toggle(isOn: $rebootInstall) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("重启安装").font(.system(size: 13, weight: .medium))
                            .foregroundColor(Color(hex: store.theme.ink))
                        Text("安装完成后自动重启车机，适用于安装后需重启生效的场景")
                            .font(.system(size: 11))
                            .foregroundColor(Color(hex: store.theme.ink2))
                    }
                }
                .tint(Color(hex: store.theme.accent))
            }

            AliPrimaryButton(title: busy ? "处理中…" : "开始安装", icon: "play.fill", enabled: !busy && apkURL != nil) {
                Task { await install() }
            }

            LogPanel(title: "安装日志", logs: logs)
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(types: [UTType(filenameExtension: "apk") ?? .data, .data], allowsMultiple: false) { urls in
                showPicker = false
                apkURL = urls.first
                logs.removeAll()
            }
        }
    }

    private func fileSize(_ url: URL) -> String? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return nil }
        return ByteCountFormatter.string(fromByteCount: size.int64Value, countStyle: .file)
    }

    private func install() async {
        guard let url = apkURL, store.state == .connected else { return }
        busy = true
        logs.removeAll()
        do {
            let data = try Data(contentsOf: url)
            let remote = "/data/local/tmp/\(url.lastPathComponent)"
            logs.append("上传到 \(remote)（\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))）…")
            try await store.run { try store.client.push(data: data, remotePath: remote) }
            logs.append("开始安装…")
            let out: String
            if rebootInstall {
                out = try await store.run { try store.client.rebootInstallApkFromDevice(remote) }
            } else {
                out = try await store.run { try store.client.installApkRemote(remote) }
            }
            logs.append(out.isEmpty ? "命令已提交" : out)
        } catch {
            logs.append("安装失败：\(error.localizedDescription)")
        }
        busy = false
    }
}

// MARK: - 无线调试
struct WirelessView: View {
    @EnvironmentObject var store: AdbStore
    @State private var port = ""
    @State private var busy = false
    @State private var logs: [String] = []
    @State private var currentPort = "未开启"
    @AppStorage("aliadb.lastPort") private var savedPort = "5555"

    var body: some View {
        AliPage(title: "无线调试") {
            AliCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("开启车机的网络 ADB 调试端口，重启后若需保持建议写入 persist 属性。")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            AliCard(padding: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前端口").font(.system(size: 11)).foregroundColor(Color(hex: store.theme.ink2))
                        Text(currentPort).font(.system(size: 15, weight: .bold))
                            .foregroundColor(Color(hex: store.theme.ink))
                    }
                    Spacer()
                    Button {
                        Task { await refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise").foregroundColor(Color(hex: store.theme.accent))
                    }
                }
            }

            AliCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("端口设置").font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink))
                    TextField("5555", text: $port)
                        .keyboardType(.numberPad)
                        .font(.system(size: 14, design: .monospaced))
                        .padding(11)
                        .background(Color(hex: store.theme.page))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    HStack(spacing: 8) {
                        ForEach(["5555", "5556", "5037"], id: \.self) { p in
                            Button(p) { port = p }
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: store.theme.ink2))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(hex: store.theme.page))
                                .clipShape(Capsule())
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                AliPrimaryButton(title: "临时开启（重启失效）", icon: "bolt", enabled: !busy) {
                    Task { await setPort(persist: false) }
                }
                AliPrimaryButton(title: "永久开启（写入 persist）", icon: "lock.shield", enabled: !busy) {
                    Task { await setPort(persist: true) }
                }
                AliGhostButton(title: "关闭无线调试", enabled: !busy) {
                    Task { await disable() }
                }
            }

            LogPanel(title: "操作日志", logs: logs)
        }
        .onAppear { port = savedPort }
        .task { await refresh() }
    }

    private func refresh() async {
        guard store.state == .connected else { currentPort = "未连接"; return }
        if let value = try? await store.run({ try store.client.wirelessAdbPort() }) {
            currentPort = (value.isEmpty || value == "0") ? "未开启" : value
        }
    }

    private func setPort(persist: Bool) async {
        guard store.state == .connected else { return }
        let p = port.isEmpty ? "5555" : port
        savedPort = p
        busy = true
        do {
            let out = try await store.run { try store.client.setWirelessPort(port: p, persist: persist) }
            logs.append(out.isEmpty ? "设置完成" : out)
            logs.append("请使用 车机IP:\(p) 连接")
            await refresh()
        } catch {
            logs.append("设置失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func disable() async {
        guard store.state == .connected else { return }
        busy = true
        do {
            let out = try await store.run { try store.client.setWirelessPort(port: "0", persist: true) }
            logs.append(out.isEmpty ? "已关闭" : out)
            await refresh()
        } catch {
            logs.append("关闭失败：\(error.localizedDescription)")
        }
        busy = false
    }
}

// MARK: - 电源
struct PowerView: View {
    @EnvironmentObject var store: AdbStore
    @State private var busy = false
    @State private var pending: PowerAction?

    enum PowerAction: String, Identifiable {
        case reboot = "重启车机"
        case recovery = "重启到 Recovery"
        case shutdown = "关机"
        var id: String { rawValue }
    }

    var body: some View {
        AliPage(title: "关机 / 重启") {
            AliCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("通过 ADB 下发电源指令。部分车机需要 root 权限才可执行关机。")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(spacing: 10) {
                actionRow(.reboot, icon: "arrow.triangle.2.circlepath", tint: store.theme.accent)
                actionRow(.recovery, icon: "wrench.and.screwdriver", tint: 0xC08A2E)
                actionRow(.shutdown, icon: "power", tint: 0xB5453A)
            }

            if busy {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("指令已下发，等待车机响应…").font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                }
            }
        }
        .confirmationDialog(pending?.rawValue ?? "", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { action in
            Button(action.rawValue, role: .destructive) { Task { await run(action) } }
            Button("取消", role: .cancel) { pending = nil }
        } message: { _ in
            Text("确认后车机将立即执行，请确保已保存工作内容。")
        }
    }

    private func actionRow(_ action: PowerAction, icon: String, tint: UInt32) -> some View {
        Button {
            pending = action
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 17))
                    .foregroundColor(Color(hex: tint))
                    .frame(width: 26)
                Text(action.rawValue)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Color(hex: store.theme.ink))
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: store.theme.ink2).opacity(0.5))
            }
            .padding(16)
            .background(Color(hex: store.theme.card))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color(hex: store.theme.line), lineWidth: 1)
            )
        }
    }

    private func run(_ action: PowerAction) async {
        pending = nil
        guard store.state == .connected else {
            store.showToast("请先连接车机")
            return
        }
        busy = true
        do {
            switch action {
            case .reboot:
                _ = try await store.run { try store.client.rebootNow() }
            case .recovery:
                _ = try await store.run { try store.client.rebootRecovery() }
            case .shutdown:
                _ = try await store.run { try store.client.shutdownNow() }
            }
            store.showToast("指令已下发")
        } catch {
            store.showToast("执行失败：\(error.localizedDescription)")
        }
        busy = false
    }
}

// MARK: - 命令行
struct CommandView: View {
    @EnvironmentObject var store: AdbStore
    @State private var command = ""
    @State private var history: [CommandEntry] = []
    @State private var busy = false

    struct CommandEntry: Identifiable {
        let id = UUID()
        let command: String
        let output: String
        let success: Bool
    }

    private let presets: [(String, String)] = [
        ("查看属性", "getprop | head -40"),
        ("设备信息", "getprop ro.product.model; getprop ro.build.version.release"),
        ("已装应用", "pm list packages -3"),
        ("系统应用", "pm list packages -s | head -30"),
        ("存储用量", "df -h /data"),
        ("内存信息", "cat /proc/meminfo | head -6"),
        ("当前 Activity", "dumpsys activity activities | grep mResumedActivity"),
        ("屏幕分辨率", "wm size"),
        ("检查 root", "which su || echo no-root")
    ]

    var body: some View {
        ZStack {
            Color(hex: store.theme.page).ignoresSafeArea()
            VStack(spacing: 8) {
                ScrollView {
                    VStack(spacing: 10) {
                        presetsView
                        ForEach(history) { entry in
                            AliCard(padding: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Image(systemName: entry.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                                            .font(.system(size: 11))
                                            .foregroundColor(entry.success ? Color(hex: 0x2E7D53) : Color(hex: 0xB5453A))
                                        Text("$ \(entry.command)")
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundColor(Color(hex: store.theme.accent))
                                            .lineLimit(2)
                                        Spacer()
                                        Button {
                                            UIPasteboard.general.string = entry.output
                                            store.showToast("已复制输出")
                                        } label: {
                                            Image(systemName: "doc.on.doc")
                                                .font(.system(size: 11))
                                                .foregroundColor(Color(hex: store.theme.ink2))
                                        }
                                    }
                                    Text(entry.output.isEmpty ? "（无输出）" : entry.output)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(Color(hex: store.theme.ink2))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                inputBar
            }
        }
        .navigationTitle("命令行")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var presetsView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("常用命令").font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: store.theme.ink2))
                .frame(maxWidth: .infinity, alignment: .leading)
            FlowLayout(spacing: 6) {
                ForEach(presets, id: \.0) { item in
                    Button(item.0) {
                        command = item.1
                    }
                    .font(.system(size: 11))
                    .foregroundColor(Color(hex: store.theme.ink2))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(hex: store.theme.card))
                    .clipShape(Capsule())
                }
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 8) {
            Text("$")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: store.theme.accent))
            TextField("输入 shell 命令", text: $command)
                .font(.system(size: 13, design: .monospaced))
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onSubmit { Task { await execute() } }
            Button {
                Task { await execute() }
            } label: {
                Image(systemName: busy ? "hourglass" : "paperplane.fill")
                    .font(.system(size: 14))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color(hex: store.theme.accent))
                    .clipShape(Circle())
            }
            .disabled(busy || command.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: store.theme.card))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func execute() async {
        let cmd = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        guard store.state == .connected else {
            store.showToast("请先连接车机")
            return
        }
        busy = true
        do {
            let output = try await store.run { try store.client.shell(cmd) }
            history.insert(CommandEntry(command: cmd, output: output.trimmingCharacters(in: .whitespacesAndNewlines), success: true), at: 0)
            command = ""
        } catch {
            history.insert(CommandEntry(command: cmd, output: error.localizedDescription, success: false), at: 0)
        }
        busy = false
    }
}

// MARK: - 简易流式布局
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rows: [CGFloat] = [0]
        var heights: [CGFloat] = [0]
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rows[rows.count - 1] + size.width > maxWidth, rows[rows.count - 1] > 0 {
                rows.append(size.width + spacing)
                heights.append(size.height)
            } else {
                rows[rows.count - 1] += size.width + spacing
                heights[heights.count - 1] = max(heights[heights.count - 1], size.height)
            }
        }
        return CGSize(width: maxWidth == .infinity ? rows.max() ?? 0 : maxWidth, height: heights.reduce(0, +) + spacing * CGFloat(max(heights.count - 1, 0)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
