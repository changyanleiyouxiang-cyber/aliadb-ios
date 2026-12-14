import SwiftUI
import UniformTypeIdentifiers

struct FtpView: View {
    @EnvironmentObject var store: AdbStore

    @State private var host = ""
    @State private var port = "21"
    @State private var user = "anonymous"
    @State private var password = "anonymous"

    @State private var client: FtpClient?
    @State private var connected = false
    @State private var path = "/"
    @State private var entries: [FtpEntry] = []
    @State private var busy = false
    @State private var status = "未连接"
    @State private var showPicker = false
    @State private var renameTarget: FtpEntry?
    @State private var renameText = ""
    @State private var showRename = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""

    var body: some View {
        AliPage(title: "FTP 客户端") {
            AliCard {
                VStack(spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("服务器地址", text: $host)
                            .keyboardType(.URL)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .padding(10)
                            .background(Color(hex: store.theme.page))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        TextField("端口", text: $port)
                            .keyboardType(.numberPad)
                            .frame(width: 66)
                            .padding(10)
                            .background(Color(hex: store.theme.page))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    HStack(spacing: 8) {
                        TextField("用户名", text: $user)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .padding(10)
                            .background(Color(hex: store.theme.page))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        SecureField("密码", text: $password)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .padding(10)
                            .background(Color(hex: store.theme.page))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    HStack(spacing: 8) {
                        AliPrimaryButton(title: connected ? "断开" : "连接", icon: "network", enabled: !busy) {
                            if connected {
                                disconnect()
                            } else {
                                Task { await connect() }
                            }
                        }
                        AliGhostButton(title: "使用车机 IP", enabled: !busy) {
                            let parsed = store.parseAddress(store.address)
                            if !parsed.host.isEmpty { host = parsed.host }
                        }
                    }
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if connected {
                AliCard {
                    VStack(spacing: 10) {
                        HStack(spacing: 6) {
                            TextField("/sdcard", text: $path)
                                .font(.system(size: 12, design: .monospaced))
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                                .padding(9)
                                .background(Color(hex: store.theme.page))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Button {
                                Task { await load(path) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .foregroundColor(Color(hex: store.theme.accent))
                        }
                        HStack(spacing: 8) {
                            AliGhostButton(title: "上传文件", enabled: !busy) { showPicker = true }
                            AliGhostButton(title: "新建文件夹", enabled: !busy) {
                                newFolderName = ""
                                showNewFolder = true
                            }
                            AliGhostButton(title: "上级目录", enabled: !busy) {
                                let parent = (path as NSString).deletingLastPathComponent
                                let target = parent.isEmpty ? "/" : parent
                                Task { await load(target) }
                            }
                        }
                    }
                }

                if entries.isEmpty {
                    AliCard {
                        Text(busy ? "读取中…" : "目录为空")
                            .font(.system(size: 12))
                            .foregroundColor(Color(hex: store.theme.ink2))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    AliCard {
                        VStack(spacing: 0) {
                            ForEach(entries) { entry in
                                HStack(spacing: 8) {
                                    Image(systemName: entry.isDirectory ? "folder" : "doc")
                                        .font(.system(size: 13))
                                        .foregroundColor(Color(hex: entry.isDirectory ? store.theme.accent : store.theme.ink2))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.name)
                                            .font(.system(size: 12))
                                            .foregroundColor(Color(hex: store.theme.ink))
                                            .lineLimit(1)
                                        Text(entry.isDirectory ? "目录" : byteText(entry.size))
                                            .font(.system(size: 10))
                                            .foregroundColor(Color(hex: store.theme.ink2))
                                    }
                                    Spacer()
                                    if !entry.isDirectory {
                                        Button {
                                            Task { await download(entry) }
                                        } label: {
                                            Image(systemName: "arrow.down.circle")
                                        }
                                        .foregroundColor(Color(hex: store.theme.accent))
                                    }
                                    Menu {
                                        if !entry.isDirectory {
                                            Button("下载") { Task { await download(entry) } }
                                        }
                                        Button("重命名") {
                                            renameTarget = entry
                                            renameText = entry.name
                                            showRename = true
                                        }
                                        Button("删除", role: .destructive) {
                                            Task { await remove(entry) }
                                        }
                                    } label: {
                                        Image(systemName: "ellipsis")
                                            .foregroundColor(Color(hex: store.theme.ink2))
                                    }
                                }
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if entry.isDirectory { Task { await load(entry.path) } }
                                }
                                Divider().opacity(0.4)
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(types: [.item], allowsMultiple: false) { urls in
                showPicker = false
                guard let url = urls.first else { return }
                Task { await upload(url) }
            }
        }
        .alert("重命名", isPresented: $showRename) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) {}
            Button("确定") {
                if let target = renameTarget { Task { await rename(target) } }
            }
        }
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") { Task { await makeFolder() } }
        }
    }

    // MARK: - 动作

    private func connect() async {
        let h = host.trimmingCharacters(in: .whitespaces)
        guard !h.isEmpty else {
            status = "请填写服务器地址"
            return
        }
        busy = true
        status = "连接中…"
        let p = UInt16(port) ?? 21
        let u = user.isEmpty ? "anonymous" : user
        let pw = password
        let result: Result<FtpClient, Error> = await Task.detached {
            let c = FtpClient()
            do {
                try c.connect(host: h, port: p, user: u, password: pw)
                return .success(c)
            } catch {
                return .failure(error)
            }
        }.value
        switch result {
        case .success(let c):
            client = c
            connected = true
            status = "已连接 \(h):\(p)"
            await load("/")
        case .failure(let error):
            connected = false
            status = "连接失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func disconnect() {
        client?.disconnect()
        client = nil
        connected = false
        entries = []
        status = "已断开"
    }

    private func load(_ target: String) async {
        guard let c = client else { return }
        busy = true
        let result: Result<[FtpEntry], Error> = await Task.detached {
            do { return .success(try c.list(target)) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let list):
            entries = list
            path = target
            status = "\(target) 共 \(list.count) 项"
        case .failure(let error):
            status = "读取失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func upload(_ url: URL) async {
        guard let c = client else { return }
        busy = true
        let target = path.hasSuffix("/") ? path + url.lastPathComponent : path + "/" + url.lastPathComponent
        status = "上传中…"
        let result: Result<String, Error> = await Task.detached {
            do {
                let data = try Data(contentsOf: url)
                try c.upload(data, to: target)
                return .success("已上传 \(url.lastPathComponent)（\(data.count) 字节）")
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let text):
            status = text
            await load(path)
        case .failure(let error):
            status = "上传失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func download(_ entry: FtpEntry) async {
        guard let c = client else { return }
        busy = true
        status = "下载中…"
        let result: Result<Data, Error> = await Task.detached {
            do { return .success(try c.download(entry.path)) } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let data):
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let target = dir.appendingPathComponent(entry.name)
            do {
                try data.write(to: target, options: .atomic)
                status = "已保存到 文件App/AliADB/\(entry.name)"
                store.showToast("下载完成：\(entry.name)")
            } catch {
                status = "写入失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            status = "下载失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func remove(_ entry: FtpEntry) async {
        guard let c = client else { return }
        busy = true
        let result: Result<String, Error> = await Task.detached {
            do {
                if entry.isDirectory {
                    try c.removeDirectory(entry.path)
                } else {
                    try c.delete(entry.path)
                }
                return .success("已删除 \(entry.name)")
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let text):
            status = text
            await load(path)
        case .failure(let error):
            status = "删除失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func rename(_ entry: FtpEntry) async {
        guard let c = client else { return }
        let dir = (entry.path as NSString).deletingLastPathComponent
        let to = dir.isEmpty ? "/\(renameText)" : "\(dir)/\(renameText)"
        busy = true
        let result: Result<String, Error> = await Task.detached {
            do {
                try c.rename(entry.path, to: to)
                return .success("已重命名")
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let text):
            status = text
            await load(path)
        case .failure(let error):
            status = "重命名失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func makeFolder() async {
        guard let c = client else { return }
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let target = path.hasSuffix("/") ? path + name : path + "/" + name
        busy = true
        let result: Result<String, Error> = await Task.detached {
            do {
                try c.makeDirectory(target)
                return .success("已创建 \(name)")
            } catch { return .failure(error) }
        }.value
        switch result {
        case .success(let text):
            status = text
            await load(path)
        case .failure(let error):
            status = "创建失败：\(error.localizedDescription)"
        }
        busy = false
    }

    private func byteText(_ value: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: value)
    }
}
