import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

/// iOS 15 兼容的相册多选（不含 iCloud 传输等待）
struct PhotoPicker: UIViewControllerRepresentable {
    var selectionLimit: Int = 0
    var onPick: ([UIImage]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = selectionLimit
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([UIImage]) -> Void
        init(onPick: @escaping ([UIImage]) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard !results.isEmpty else { return }
            let group = DispatchGroup()
            var images: [UIImage] = []
            let lock = NSLock()
            for result in results {
                guard result.itemProvider.canLoadObject(ofClass: UIImage.self) else { continue }
                group.enter()
                result.itemProvider.loadObject(ofClass: UIImage.self) { object, _ in
                    if let image = object as? UIImage {
                        lock.lock(); images.append(image); lock.unlock()
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) { self.onPick(images) }
        }
    }
}

struct BootAnimationView: View {
    @EnvironmentObject var store: AdbStore

    @State private var animationType = "--"
    @State private var zips: [String] = []
    @State private var busy = false
    @State private var logs: [String] = []

    // 制作动画包
    @State private var images: [UIImage] = []
    @State private var width = "1080"
    @State private var height = "1920"
    @State private var fps = "15"
    @State private var showPhotoPicker = false
    @State private var showZipPicker = false
    @State private var builtURL: URL?

    var body: some View {
        AliPage(title: "开机动画") {
            AliCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text("当前动画")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink2))
                    Text(animationType)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(Color(hex: store.theme.ink))
                    Text("读取自 /system/media/bootanimation.zip 与 desc.txt")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: store.theme.ink2).opacity(0.8))
                }
            }

            // 制作动画包
            AliCard {
                VStack(alignment: .leading, spacing: 10) {
                    AliSectionTitle(text: "制作动画包")
                    HStack(spacing: 8) {
                        AliGhostButton(title: images.isEmpty ? "选择图片" : "已选 \(images.count) 张") {
                            showPhotoPicker = true
                        }
                        AliGhostButton(title: "生成动画包") {
                            Task { await build() }
                        }
                    }
                    HStack(spacing: 8) {
                        numberField("宽", text: $width)
                        numberField("高", text: $height)
                        numberField("帧率", text: $fps)
                    }
                    if let url = builtURL {
                        HStack(spacing: 8) {
                            Text("已生成：\(url.lastPathComponent)")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: store.theme.ink2))
                                .lineLimit(1)
                            Spacer()
                            Button("替换到车机") {
                                Task { await replaceWithBuilt() }
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color(hex: store.theme.accent))
                            .disabled(busy)
                        }
                    }
                }
            }

            // 替换 / 恢复
            AliCard {
                VStack(spacing: 10) {
                    AliSectionTitle(text: "替换动画")
                    HStack(spacing: 8) {
                        AliGhostButton(title: "选择本地 zip") { showZipPicker = true }
                        AliGhostButton(title: "恢复原动画") {
                            Task { await restore() }
                        }
                    }
                    if !zips.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("车机上的动画包")
                                .font(.system(size: 11))
                                .foregroundColor(Color(hex: store.theme.ink2))
                            ForEach(zips, id: \.self) { zip in
                                HStack(spacing: 6) {
                                    Text((zip as NSString).lastPathComponent)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(Color(hex: store.theme.ink))
                                        .lineLimit(1)
                                    Spacer()
                                    Button("使用") {
                                        Task { await replaceFromDevice(zip) }
                                    }
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color(hex: store.theme.accent))
                                    .disabled(busy)
                                }
                            }
                        }
                    }
                }
            }

            LogPanel(title: "执行日志", logs: logs)
        }
        .task { await refresh() }
        .sheet(isPresented: $showPhotoPicker) {
            PhotoPicker(selectionLimit: 0) { picked in
                showPhotoPicker = false
                images = picked
            }
        }
        .sheet(isPresented: $showZipPicker) {
            DocumentPicker(types: [.zip, .item], allowsMultiple: false) { urls in
                showZipPicker = false
                guard let url = urls.first else { return }
                Task { await replaceWithLocal(url) }
            }
        }
    }

    private func numberField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(Color(hex: store.theme.ink2))
            TextField("0", text: text)
                .keyboardType(.numberPad)
                .font(.system(size: 12, design: .monospaced))
                .padding(8)
                .background(Color(hex: store.theme.page))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: - 动作

    private func refresh() async {
        guard store.state == .connected else { return }
        animationType = await (try? store.run { store.client.bootAnimationType() }) ?? "--"
        let list = await (try? store.run { try store.client.findAnimationZips() }) ?? []
        zips = list
    }

    private func build() async {
        busy = true
        logs.append("开始生成动画包，共 \(images.count) 张图片…")
        let w = Int(width) ?? 1080
        let h = Int(height) ?? 1920
        let f = max(1, Int(fps) ?? 15)
        let picked = images

        let result: Result<URL, Error> = await Task.detached {
            do {
                var entries: [ZipWriter.Entry] = []
                let desc = "\(w) \(h) \(f)\np 1 0 part0\n"
                entries.append(ZipWriter.Entry(name: "desc.txt", data: Data(desc.utf8)))
                for (index, image) in picked.enumerated() {
                    guard let data = image.pngData() else { continue }
                    let name = String(format: "part0/%05d.png", index + 1)
                    entries.append(ZipWriter.Entry(name: name, data: data))
                }
                let zip = ZipWriter.make(entries: entries)
                let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let url = dir.appendingPathComponent("bootanimation.zip")
                try? FileManager.default.removeItem(at: url)
                try zip.write(to: url, options: .atomic)
                return .success(url)
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let url):
            builtURL = url
            logs.append("已生成 \(url.lastPathComponent)（\(entriesSize(url)) 字节）")
        case .failure(let error):
            logs.append("生成失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func entriesSize(_ url: URL) -> Int {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func replaceWithBuilt() async {
        guard let url = builtURL else { return }
        await replaceWithLocal(url)
    }

    private func replaceWithLocal(_ url: URL) async {
        guard store.state == .connected else {
            logs.append("未连接车机")
            return
        }
        busy = true
        logs.append("校验 \(url.lastPathComponent)…")
        do {
            let ok = await (try? store.run { store.client.validateAnimationZip(url.path) }) ?? false
            logs.append(ok ? "校验通过，开始替换…" : "本地校验未通过，仍尝试下发…")
            let data = try Data(contentsOf: url)
            let out = try await store.run { try store.client.replaceBootAnimation(localData: data) }
            logs.append(out.isEmpty ? "替换完成，重启车机后生效" : out)
            await refresh()
        } catch {
            logs.append("替换失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func replaceFromDevice(_ path: String) async {
        guard store.state == .connected else { return }
        busy = true
        do {
            let out = try await store.run { try store.client.replaceBootAnimationFromDevice(path) }
            logs.append(out.isEmpty ? "已使用 \(path)" : out)
        } catch {
            logs.append("替换失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func restore() async {
        guard store.state == .connected else { return }
        busy = true
        do {
            let out = try await store.run { try store.client.restoreBootAnimation() }
            logs.append(out.isEmpty ? "已恢复原动画" : out)
            await refresh()
        } catch {
            logs.append("恢复失败：\(error.localizedDescription)")
        }
        busy = false
    }
}
