import SwiftUI
import PhotosUI

struct WallpaperView: View {
    @EnvironmentObject var store: AdbStore

    @State private var image: UIImage?
    @State private var showPhotoPicker = false
    @State private var busy = false
    @State private var logs: [String] = []

    /// 目标尺寸（车机常见的横屏分辨率）
    private let sizes: [(String, CGSize)] = [
        ("1280 x 720", CGSize(width: 1280, height: 720)),
        ("1920 x 720", CGSize(width: 1920, height: 720)),
        ("1920 x 1080", CGSize(width: 1920, height: 1080)),
        ("1024 x 600", CGSize(width: 1024, height: 600))
    ]
    @State private var sizeIndex = 0

    var body: some View {
        AliPage(title: "壁纸设置") {
            AliCard {
                VStack(spacing: 10) {
                    AliSectionTitle(text: "选择图片")
                    if let image = image {
                        Image(uiImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 190)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(hex: store.theme.page))
                            .frame(height: 150)
                            .overlay(
                                Text("尚未选择图片")
                                    .font(.system(size: 12))
                                    .foregroundColor(Color(hex: store.theme.ink2))
                            )
                    }
                    AliGhostButton(title: image == nil ? "从相册选择" : "重新选择") {
                        showPhotoPicker = true
                    }
                }
            }

            AliCard {
                VStack(alignment: .leading, spacing: 10) {
                    AliSectionTitle(text: "目标尺寸")
                    Picker("目标尺寸", selection: $sizeIndex) {
                        ForEach(sizes.indices, id: \.self) { index in
                            Text(sizes[index].0).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            AliCard {
                VStack(spacing: 10) {
                    AliPrimaryButton(title: "设置壁纸", icon: "photo", enabled: !busy && image != nil) {
                        Task { await apply() }
                    }
                    HStack(spacing: 8) {
                        AliGhostButton(title: "备份原壁纸") {
                            Task { await backup() }
                        }
                        AliGhostButton(title: "还原原壁纸") {
                            Task { await restore() }
                        }
                    }
                }
            }

            LogPanel(title: "执行日志", logs: logs)
        }
        .sheet(isPresented: $showPhotoPicker) {
            PhotoPicker(selectionLimit: 1) { picked in
                showPhotoPicker = false
                image = picked.first
            }
        }
    }

    // MARK: - 动作

    private func apply() async {
        guard store.state == .connected else {
            logs.append("未连接车机")
            return
        }
        guard let image = image else { return }
        busy = true
        logs.append("裁剪到 \(sizes[sizeIndex].0)…")
        let target = sizes[sizeIndex].1
        guard let resized = resize(image, to: target),
              let jpeg = resized.jpegData(compressionQuality: 0.92) else {
            logs.append("图片处理失败")
            busy = false
            return
        }
        logs.append("图片已处理：\(jpeg.count / 1024) KB，开始下发…")
        do {
            let out = try await store.run { try store.client.setWallpaper(jpegData: jpeg) }
            logs.append(out.isEmpty ? "壁纸已设置" : out)
        } catch {
            logs.append("设置失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func backup() async {
        busy = true
        do {
            let out = try await store.run { try store.client.backupWallpaper() }
            logs.append(out.isEmpty ? "已备份原壁纸到 /data/local/tmp" : out)
        } catch {
            logs.append("备份失败：\(error.localizedDescription)")
        }
        busy = false
    }

    private func restore() async {
        busy = true
        do {
            let out = try await store.run { try store.client.restoreWallpaper() }
            logs.append(out.isEmpty ? "已还原原壁纸" : out)
        } catch {
            logs.append("还原失败：\(error.localizedDescription)")
        }
        busy = false
    }

    /// 按目标尺寸居中裁切（aspect fill），避免拉伸变形
    private func resize(_ image: UIImage, to target: CGSize) -> UIImage? {
        let scale = max(target.width / image.size.width, target.height / image.size.height)
        let drawSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let origin = CGPoint(x: (target.width - drawSize.width) / 2,
                             y: (target.height - drawSize.height) / 2)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }
}
