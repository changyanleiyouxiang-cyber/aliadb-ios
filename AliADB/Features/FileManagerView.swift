import SwiftUI
import UniformTypeIdentifiers

struct FileManagerView: View {
    @EnvironmentObject var store: AdbStore
    @State private var currentPath: String = "/sdcard"
    @State private var pathInput: String = "/sdcard"
    @State private var files: [RemoteFile] = []
    @State private var loading = false
    @State private var errorText = ""
    @State private var showPicker = false
    @State private var actionFile: RemoteFile?
    @State private var renaming: RemoteFile?
    @State private var renameText = ""
    @State private var creatingFolder = false
    @State private var newFolderName = ""
    @State private var busyText: String?
    @State private var shareURL: URL?

    var body: some View {
        ZStack {
            Color(hex: store.theme.page).ignoresSafeArea()
            VStack(spacing: 10) {
                pathBar
                quickPaths
                content
            }
            if let busyText {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text(busyText).font(.system(size: 12))
                    }
                    .padding(24)
                    .background(Color(hex: store.theme.card))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
        .navigationTitle("文件管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    creatingFolder = true
                } label: { Image(systemName: "folder.badge.plus") }
                Button {
                    showPicker = true
                } label: { Image(systemName: "arrow.up.doc") }
                Button {
                    Task { await load(currentPath) }
                } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .task { await load(currentPath) }
        .sheet(isPresented: $showPicker) {
            DocumentPicker(types: [.item], allowsMultiple: false) { urls in
                showPicker = false
                guard let url = urls.first else { return }
                Task { await upload(url) }
            }
        }
        .sheet(item: $shareURL) { url in
            ShareSheet(items: [url])
        }
        .confirmationDialog(actionFile?.name ?? "", isPresented: Binding(
            get: { actionFile != nil },
            set: { if !$0 { actionFile = nil } }
        ), presenting: actionFile) { file in
            if !file.isDirectory {
                Button("下载到本机") { Task { await download(file) } }
                if file.name.lowercased().hasSuffix(".apk") {
                    Button("在车机上安装") { Task { await install(file) } }
                }
            }
            Button("重命名") {
                renaming = file
                renameText = file.name
            }
            Button("删除", role: .destructive) { Task { await remove(file) } }
            Button("取消", role: .cancel) { actionFile = nil }
        }
        .alert("重命名", isPresented: Binding(
            get: { renaming != nil },
            set: { if !$0 { renaming = nil } }
        )) {
            TextField("新名称", text: $renameText)
            Button("取消", role: .cancel) { renaming = nil }
            Button("确定") {
                if let file = renaming { Task { await doRename(file) } }
            }
        }
        .alert("新建文件夹", isPresented: $creatingFolder) {
            TextField("文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) { newFolderName = "" }
            Button("创建") { Task { await createFolder() } }
        }
    }

    private var pathBar: some View {
        HStack(spacing: 8) {
            Button {
                goUp()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Color(hex: store.theme.accent))
            }
            Image(systemName: "folder.fill")
                .font(.system(size: 12))
                .foregroundColor(Color(hex: store.theme.accent))
            TextField("路径", text: $pathInput)
                .font(.system(size: 12, design: .monospaced))
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .onSubmit { Task { await load(pathInput) } }
            Button {
                Task { await load(pathInput) }
            } label: {
                Image(systemName: "arrow.right.circle")
                    .foregroundColor(Color(hex: store.theme.accent))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(hex: store.theme.card))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
    }

    private var quickPaths: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["/sdcard", "/system/media", "/system/app", "/data/local/tmp", "/data/app"], id: \.self) { path in
                    Button {
                        Task { await load(path) }
                    } label: {
                        Text(path)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color(hex: store.theme.ink2))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(hex: store.theme.card))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var content: some View {
        Group {
            if loading && files.isEmpty {
                Spacer(); ProgressView(); Spacer()
            } else if files.isEmpty {
                Spacer()
                Text(errorText.isEmpty ? "该目录为空" : errorText)
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: store.theme.ink2))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(files) { file in
                            row(file)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
            }
        }
    }

    private func row(_ file: RemoteFile) -> some View {
        Button {
            if file.isDirectory {
                Task { await load(file.path) }
            } else {
                actionFile = file
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: file.isDirectory ? "folder.fill" : iconName(file.name))
                    .font(.system(size: 15))
                    .foregroundColor(Color(hex: store.theme.accent))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Color(hex: store.theme.ink))
                        .lineLimit(1)
                    Text("\(file.sizeText) · \(file.modified)")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .lineLimit(1)
                }
                Spacer()
                if !file.isDirectory {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: store.theme.ink2))
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: store.theme.ink2).opacity(0.6))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(hex: store.theme.card))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }

    private func iconName(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix(".apk") { return "shippingbox" }
        if lower.hasSuffix(".zip") { return "doc.zipper" }
        if lower.hasSuffix(".jpg") || lower.hasSuffix(".png") || lower.hasSuffix(".jpeg") { return "photo" }
        if lower.hasSuffix(".mp4") { return "film" }
        return "doc"
    }

    private func goUp() {
        guard currentPath != "/" else { return }
        let parent = (currentPath as NSString).deletingLastPathComponent
        Task { await load(parent.isEmpty ? "/" : parent) }
    }

    private func load(_ path: String) async {
        guard store.state == .connected else {
            errorText = "请先在首页连接车机"
            return
        }
        loading = true
        do {
            let list = try await store.run { try store.client.listDirectory(path) }
            files = list
            currentPath = path
            pathInput = path
            errorText = ""
        } catch {
            files = []
            errorText = "读取失败：\(error.localizedDescription)"
        }
        loading = false
    }

    private func upload(_ url: URL) async {
        busyText = "正在上传 \(url.lastPathComponent)…"
        do {
            let data = try Data(contentsOf: url)
            let target = currentPath.hasSuffix("/") ? currentPath + url.lastPathComponent : currentPath + "/" + url.lastPathComponent
            try await store.run { try store.client.push(data: data, remotePath: target) }
            store.showToast("已上传到 \(target)")
            await load(currentPath)
        } catch {
            store.showToast("上传失败：\(error.localizedDescription)")
        }
        busyText = nil
    }

    private func download(_ file: RemoteFile) async {
        actionFile = nil
        busyText = "正在下载 \(file.name)…"
        do {
            let data = try await store.run { try store.client.pull(remotePath: file.path) }
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = dir.appendingPathComponent(file.name)
            try data.write(to: url)
            shareURL = url
            store.showToast("已下载到本机文件")
        } catch {
            store.showToast("下载失败：\(error.localizedDescription)")
        }
        busyText = nil
    }

    private func install(_ file: RemoteFile) async {
        actionFile = nil
        busyText = "正在安装 \(file.name)…"
        do {
            let out = try await store.run { try store.client.installApkFromDevice(file.path) }
            store.showToast(out.contains("Success") ? "安装成功" : out)
        } catch {
            store.showToast("安装失败：\(error.localizedDescription)")
        }
        busyText = nil
    }

    private func remove(_ file: RemoteFile) async {
        actionFile = nil
        do {
            _ = try await store.run { try store.client.removeFile(file.path, isDir: file.isDirectory) }
            store.showToast("已删除")
            await load(currentPath)
        } catch {
            store.showToast("删除失败：\(error.localizedDescription)")
        }
    }

    private func doRename(_ file: RemoteFile) async {
        let newName = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        renaming = nil
        guard !newName.isEmpty, newName != file.name else { return }
        let parent = (file.path as NSString).deletingLastPathComponent
        let target = parent + "/" + newName
        do {
            _ = try await store.run { try store.client.rename(file.path, to: target) }
            store.showToast("已重命名")
            await load(currentPath)
        } catch {
            store.showToast("重命名失败：\(error.localizedDescription)")
        }
    }

    private func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        newFolderName = ""
        guard !name.isEmpty else { return }
        let target = currentPath.hasSuffix("/") ? currentPath + name : currentPath + "/" + name
        do {
            _ = try await store.run { try store.client.makeDirectory(target) }
            store.showToast("已创建")
            await load(currentPath)
        } catch {
            store.showToast("创建失败：\(error.localizedDescription)")
        }
    }
}
