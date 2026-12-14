import SwiftUI

struct TaskManagerView: View {
    @EnvironmentObject var store: AdbStore
    @State private var processes: [ProcessItem] = []
    @State private var loading = false
    @State private var autoRefresh = true
    @State private var selected: ProcessItem?
    @State private var errorText = ""

    private var totalCPU: Double {
        processes.reduce(0) { $0 + $1.cpu }
    }

    var body: some View {
        AliPage(title: "任务管理器") {
            HStack(spacing: 10) {
                statBox(title: "进程数", value: "\(processes.count)")
                statBox(title: "总 CPU", value: String(format: "%.1f%%", totalCPU))
                statBox(title: "自动刷新", value: autoRefresh ? "开" : "关")
            }

            HStack(spacing: 10) {
                AliPrimaryButton(title: loading ? "读取中…" : "刷新", icon: "arrow.clockwise", enabled: !loading) {
                    Task { await load() }
                }
                Button {
                    autoRefresh.toggle()
                } label: {
                    Image(systemName: autoRefresh ? "pause.circle" : "play.circle")
                        .font(.system(size: 20))
                        .foregroundColor(Color(hex: store.theme.accent))
                }
            }

            if !errorText.isEmpty {
                Text(errorText)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            AliCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Text("进程").font(.system(size: 11, weight: .semibold))
                        Spacer()
                        Text("CPU").frame(width: 56, alignment: .trailing)
                        Text("内存").frame(width: 66, alignment: .trailing)
                    }
                    .foregroundColor(Color(hex: store.theme.ink2))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)

                    Divider().background(Color(hex: store.theme.line))

                    ForEach(processes.prefix(60)) { item in
                        Button {
                            selected = item
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayName)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(Color(hex: store.theme.ink))
                                        .lineLimit(1)
                                    Text("PID \(item.pid) · \(item.name)")
                                        .font(.system(size: 10))
                                        .foregroundColor(Color(hex: store.theme.ink2))
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text(String(format: "%.1f%%", item.cpu))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(item.cpu > 10 ? Color(hex: 0xC05A2E) : Color(hex: store.theme.ink))
                                    .frame(width: 56, alignment: .trailing)
                                Text(String(format: "%.0fM", item.memoryMB))
                                    .font(.system(size: 12))
                                    .foregroundColor(Color(hex: store.theme.ink2))
                                    .frame(width: 66, alignment: .trailing)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                        }
                        Divider().background(Color(hex: store.theme.line).opacity(0.6))
                    }
                }
            }
        }
        .task {
            await load()
            await autoLoop()
        }
        .confirmationDialog("结束该进程？", isPresented: Binding(
            get: { selected != nil },
            set: { if !$0 { selected = nil } }
        ), presenting: selected) { item in
            Button("结束 \(item.displayName)", role: .destructive) {
                Task { await kill(item) }
            }
            Button("取消", role: .cancel) { selected = nil }
        } message: { item in
            Text("PID \(item.pid) · \(item.name)")
        }
    }

    private func statBox(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Color(hex: store.theme.ink))
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(Color(hex: store.theme.ink2))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color(hex: store.theme.card))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func load() async {
        guard store.state == .connected else {
            errorText = "请先在首页连接车机"
            return
        }
        loading = true
        do {
            processes = try await store.run { try store.client.listProcesses() }
            errorText = ""
        } catch {
            errorText = "读取进程失败：\(error.localizedDescription)"
        }
        loading = false
    }

    private func autoLoop() async {
        while autoRefresh {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !autoRefresh { break }
            if store.state == .connected {
                await load()
            }
        }
    }

    private func kill(_ item: ProcessItem) async {
        selected = nil
        do {
            let out = try await store.run { try store.client.killProcess(item) }
            store.showToast(out.isEmpty ? "已结束 \(item.displayName)" : out.trimmingCharacters(in: .whitespacesAndNewlines))
            await load()
        } catch {
            store.showToast("结束失败：\(error.localizedDescription)")
        }
    }
}
