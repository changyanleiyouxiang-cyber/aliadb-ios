import SwiftUI
import UIKit

enum AppCategory: String, CaseIterable, Identifiable {
    case user = "用户应用"
    case system = "系统应用"
    case frozen = "已冻结"
    var id: String { rawValue }
}

struct AppManagerView: View {
    @EnvironmentObject var store: AdbStore
    @State private var apps: [AppItem] = []
    @State private var category: AppCategory = .user
    @State private var keyword = ""
    @State private var loading = false
    @State private var selected: AppItem?
    @State private var errorText = ""
    @State private var exporting = false
    @State private var shareURL: URL?

    private var filtered: [AppItem] {
        apps.filter { item in
            let matchCategory: Bool
            switch category {
            case .user: matchCategory = !item.isSystem && !item.isFrozen
            case .system: matchCategory = item.isSystem && !item.isFrozen
            case .frozen: matchCategory = item.isFrozen
            }
            guard matchCategory else { return false }
            if keyword.isEmpty { return true }
            return item.package.localizedCaseInsensitiveContains(keyword)
                || item.displayName.localizedCaseInsensitiveContains(keyword)
        }
    }

    var body: some View {
        ZStack {
            Color(hex: store.theme.page).ignoresSafeArea()
            VStack(spacing: 10) {
                searchBar
                categoryBar
                if loading && apps.isEmpty {
                    Spacer(); ProgressView(); Spacer()
                } else if filtered.isEmpty {
                    Spacer()
                    Text(errorText.isEmpty ? "没有匹配的应用" : errorText)
                        .font(.system(size: 13))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(filtered) { item in
                                appRow(item)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 30)
                    }
                }
            }
        }
        .navigationTitle("应用管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { await load() }
        .confirmationDialog(selected?.displayName ?? "", isPresented: Binding(
            get: { selected != nil },
            set: { if !$0 { selected = nil } }
        ), presenting: selected) { item in
            Button("启动") { Task { await startApp(item) } }
            Button("强制停止", role: .destructive) { Task { await forceStop(item) } }
            Button(item.isFrozen ? "解冻应用" : "冻结应用") { Task { await toggleFreeze(item) } }
            Button("导出 APK") { Task { await export(item) } }
            Button("卸载", role: .destructive) { Task { await uninstall(item) } }
            Button("取消", role: .cancel) { selected = nil }
        } message: { item in
            Text(item.package)
        }
        .sheet(item: $shareURL) { url in
            ShareSheet(items: [url])
        }
        .overlay {
            if exporting {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("正在导出 APK…").font(.system(size: 12))
                    }
                    .padding(22)
                    .background(Color(hex: store.theme.card))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(Color(hex: store.theme.ink2))
            TextField("搜索应用名或包名", text: $keyword)
                .font(.system(size: 14))
                .autocapitalization(.none)
                .disableAutocorrection(true)
            if !keyword.isEmpty {
                Button { keyword = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(Color(hex: store.theme.ink2).opacity(0.5))
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(hex: store.theme.card))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .padding(.horizontal, 16)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AppCategory.allCases) { item in
                    Button {
                        category = item
                    } label: {
                        Text("\(item.rawValue) \(count(for: item))")
                            .font(.system(size: 12, weight: category == item ? .semibold : .regular))
                            .foregroundColor(category == item ? .white : Color(hex: store.theme.ink2))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(category == item ? Color(hex: store.theme.accent) : Color(hex: store.theme.card))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func count(for category: AppCategory) -> Int {
        switch category {
        case .user: return apps.filter { !$0.isSystem && !$0.isFrozen }.count
        case .system: return apps.filter { $0.isSystem && !$0.isFrozen }.count
        case .frozen: return apps.filter { $0.isFrozen }.count
        }
    }

    private func appRow(_ item: AppItem) -> some View {
        Button {
            selected = item
        } label: {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(hex: store.theme.accentSoft))
                    Text(String(item.displayName.prefix(1)))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Color(hex: store.theme.accent))
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(Color(hex: store.theme.ink))
                        .lineLimit(1)
                    Text(item.package)
                        .font(.system(size: 10.5))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .lineLimit(1)
                }
                Spacer()
                if item.isSystem {
                    Text("系统")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Color(hex: store.theme.ink2))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(hex: store.theme.page))
                        .clipShape(Capsule())
                }
                Image(systemName: "ellipsis")
                    .font(.system(size: 13))
                    .foregroundColor(Color(hex: store.theme.ink2))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(hex: store.theme.card))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color(hex: store.theme.line), lineWidth: 1)
            )
        }
    }

    private func load() async {
        guard store.state == .connected else {
            errorText = "请先在首页连接车机"
            return
        }
        loading = true
        do {
            apps = try await store.run { try store.client.listApps() }
            errorText = ""
        } catch {
            errorText = "读取应用列表失败：\(error.localizedDescription)"
        }
        loading = false
    }

    private func startApp(_ item: AppItem) async {
        selected = nil
        do {
            _ = try await store.run { try store.client.startApp(item.package) }
            store.showToast("已请求启动 \(item.displayName)")
        } catch {
            store.showToast("启动失败：\(error.localizedDescription)")
        }
    }

    private func forceStop(_ item: AppItem) async {
        selected = nil
        do {
            _ = try await store.run { try store.client.forceStop(item.package) }
            store.showToast("已强制停止")
        } catch {
            store.showToast("操作失败：\(error.localizedDescription)")
        }
    }

    private func toggleFreeze(_ item: AppItem) async {
        selected = nil
        do {
            let out = try await store.run { try store.client.freezeApp(item.package, freeze: !item.isFrozen) }
            store.showToast(out.contains("Success") || out.isEmpty ? (item.isFrozen ? "已解冻" : "已冻结") : out)
            await load()
        } catch {
            store.showToast("操作失败：\(error.localizedDescription)")
        }
    }

    private func uninstall(_ item: AppItem) async {
        selected = nil
        do {
            let out = try await store.run { try store.client.uninstallApp(item.package) }
            store.showToast(out.contains("Success") ? "已卸载" : out)
            await load()
        } catch {
            store.showToast("卸载失败：\(error.localizedDescription)")
        }
    }

    private func export(_ item: AppItem) async {
        selected = nil
        exporting = true
        do {
            let data = try await store.run { try store.client.exportApk(item.package) }
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url = dir.appendingPathComponent("\(item.package).apk")
            try data.write(to: url)
            shareURL = url
            store.showToast("已导出到本机文件")
        } catch {
            store.showToast("导出失败：\(error.localizedDescription)")
        }
        exporting = false
    }
}

// MARK: - 分享
struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

extension URL: Identifiable {
    public var id: String { absoluteString }
}
