import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - 主题环境
struct AliCard<Content: View>: View {
    @EnvironmentObject var store: AdbStore
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: store.theme.card))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color(hex: store.theme.line), lineWidth: 1)
            )
    }
}

struct AliSectionTitle: View {
    @EnvironmentObject var store: AdbStore
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(Color(hex: store.theme.ink2))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

struct AliPrimaryButton: View {
    @EnvironmentObject var store: AdbStore
    var title: String
    var icon: String?
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 15, weight: .semibold)) }
                Text(title).font(.system(size: 15, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(enabled ? Color(hex: store.theme.accent) : Color(hex: store.theme.line))
            .foregroundColor(enabled ? .white : Color(hex: store.theme.ink2))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .disabled(!enabled)
    }
}

struct AliGhostButton: View {
    @EnvironmentObject var store: AdbStore
    var title: String
    var icon: String?
    var tint: Color?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon { Image(systemName: icon).font(.system(size: 13, weight: .semibold)) }
                Text(title).font(.system(size: 14, weight: .medium))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(Color(hex: store.theme.accentSoft))
            .foregroundColor(tint ?? Color(hex: store.theme.accent))
            .clipShape(Capsule())
        }
    }
}

struct StatePill: View {
    @EnvironmentObject var store: AdbStore

    private var color: Color {
        switch store.state {
        case .connected: return Color(hex: 0x2E7D53)
        case .connecting, .reconnecting: return Color(hex: 0xC08A2E)
        case .disconnected: return Color(hex: 0x9A9488)
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(store.state.text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}

struct UsageBar: View {
    @EnvironmentObject var store: AdbStore
    var percent: Double
    var tint: Color?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: store.theme.line))
                Capsule().fill(tint ?? Color(hex: store.theme.accent))
                    .frame(width: max(3, geo.size.width * percent))
            }
        }
        .frame(height: 6)
    }
}

struct ToastView: View {
    @EnvironmentObject var store: AdbStore

    var body: some View {
        if let toast = store.toast {
            VStack {
                Spacer()
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Color.black.opacity(0.82))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 28)
                    .padding(.bottom, 24)
            }
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }
}

/// 日志输出面板
struct LogPanel: View {
    @EnvironmentObject var store: AdbStore
    var title: String
    var text: String

    init(title: String, text: String) {
        self.title = title
        self.text = text
    }

    init(title: String, logs: [String]) {
        self.title = title
        self.text = logs.joined(separator: "\n\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: store.theme.ink2))
                Spacer()
                if !text.isEmpty {
                    Button {
                        UIPasteboard.general.string = text
                        store.showToast("已复制")
                    } label: {
                        Image(systemName: "doc.on.doc").font(.system(size: 12))
                    }
                    .foregroundColor(Color(hex: store.theme.accent))
                }
            }
            ScrollView {
                Text(text.isEmpty ? "暂无输出" : text)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(Color(hex: store.theme.ink2))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 190)
        }
        .padding(14)
        .background(Color(hex: store.theme.card))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color(hex: store.theme.line), lineWidth: 1)
        )
    }
}

// MARK: - 文件选择（导入）
struct DocumentPicker: UIViewControllerRepresentable {
    var types: [UTType] = [.item]
    var allowsMultiple: Bool = false
    var onPick: ([URL]) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        picker.allowsMultipleSelection = allowsMultiple
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: ([URL]) -> Void
        init(onPick: @escaping ([URL]) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }
    }
}

// MARK: - 通用页面容器
struct AliPage<Content: View>: View {
    @EnvironmentObject var store: AdbStore
    var title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Color(hex: store.theme.page).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    content()
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
