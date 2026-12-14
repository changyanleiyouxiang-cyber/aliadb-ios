import Foundation
import SwiftUI

enum ConnectionState: Equatable {
    case disconnected
    case connecting
    case connected
    case reconnecting

    var text: String {
        switch self {
        case .disconnected: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "已连接"
        case .reconnecting: return "重连中"
        }
    }
}

@MainActor
final class AdbStore: ObservableObject {
    static let shared = AdbStore()

    @Published var state: ConnectionState = .disconnected
    @Published var info = DeviceInfo()
    @Published var isRoot = false
    @Published var address: String = ""
    @Published var history: [String] = []
    @Published var themeId: String = AppTheme.classic.id
    @Published var toast: String?
    @Published var isLoadingInfo = false
    @Published var autoReconnect = true

    let client = AdbClient()
    private let serialQueue = DispatchQueue(label: "com.ali.adb.serial")
    private var reconnectTask: Task<Void, Never>?

    private enum Keys {
        static let history = "aliadb.history"
        static let address = "aliadb.lastAddress"
        static let theme = "aliadb.theme"
        static let autoReconnect = "aliadb.autoReconnect"
    }

    var theme: AppTheme { AppTheme.byId(themeId) }

    private init() {
        history = UserDefaults.standard.stringArray(forKey: Keys.history) ?? []
        address = UserDefaults.standard.string(forKey: Keys.address) ?? ""
        themeId = UserDefaults.standard.string(forKey: Keys.theme) ?? AppTheme.classic.id
        autoReconnect = UserDefaults.standard.object(forKey: Keys.autoReconnect) as? Bool ?? true
    }

    // MARK: 主题

    func selectTheme(_ theme: AppTheme) {
        themeId = theme.id
        UserDefaults.standard.set(theme.id, forKey: Keys.theme)
    }

    // MARK: 串行执行

    func run<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            serialQueue.async {
                do {
                    let value = try work()
                    continuation.resume(returning: value)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    // MARK: 连接

    func connect(address raw: String) async {
        let target = parseAddress(raw)
        guard !target.host.isEmpty else {
            showToast("请输入车机 IP 与端口，如 192.168.1.20:5555")
            return
        }
        state = .connecting
        address = raw
        do {
            try await run {
                self.client.disconnect()
                try self.client.connect(host: target.host, port: target.port)
            }
            state = .connected
            remember(raw)
            UserDefaults.standard.set(raw, forKey: Keys.address)
            await refreshInfo()
        } catch {
            state = .disconnected
            showToast((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    func disconnect() {
        reconnectTask?.cancel()
        client.disconnect()
        state = .disconnected
        info = DeviceInfo()
        isRoot = false
    }

    func refreshInfo() async {
        guard state == .connected else { return }
        isLoadingInfo = true
        defer { isLoadingInfo = false }
        do {
            let fetched = try await run { try self.client.fetchDeviceInfo() }
            info = fetched
            let root = await (try? run { self.client.isRootAvailable() }) ?? false
            isRoot = root
        } catch {
            showToast("读取设备信息失败：\(error.localizedDescription)")
        }
    }

    /// 后台断线自动重连：每 5 秒探测一次
    func startAutoReconnect() {
        reconnectTask?.cancel()
        guard autoReconnect else { return }
        reconnectTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                if self.state == .connected {
                    let alive = await (try? self.run { try self.client.shell("echo ping") }) ?? nil
                    if alive == nil {
                        self.state = .reconnecting
                        await self.connect(address: self.address)
                    }
                }
            }
        }
    }

    // MARK: 地址处理

    func parseAddress(_ raw: String) -> (host: String, port: UInt16) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "adb://", with: "")
        if text.isEmpty { return ("", 5555) }
        let comps = text.split(separator: ":")
        if comps.count == 2, let port = UInt16(comps[1]) {
            return (String(comps[0]), port)
        }
        return (text, 5555)
    }

    func remember(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        var list = history.filter { $0 != value }
        list.insert(value, at: 0)
        history = Array(list.prefix(10))
        UserDefaults.standard.set(history, forKey: Keys.history)
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.set([], forKey: Keys.history)
    }

    // MARK: 提示

    func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if toast == text { toast = nil }
        }
    }

    // MARK: 局域网扫描

    func scanLan() async -> [String] {
        let prefix = lanPrefix()
        guard !prefix.isEmpty else { return [] }
        showToast("正在扫描 \(prefix)0/24 的 5555 端口…")
        var found: [String] = []
        let batchSize = 32
        var index = 1
        while index < 255 {
            let upper = min(index + batchSize, 255)
            let group = Array(index..<upper)
            let results = await withTaskGroup(of: (String, Int?).self) { group -> [(String, Int?)] in
                for i in group {
                    group.addTask {
                        let ip = "\(prefix)\(i)"
                        return (ip, AdbSocket.probe(host: ip, port: 5555, timeoutMs: 400))
                    }
                }
                var out: [(String, Int?)] = []
                for await item in group { out.append(item) }
                return out
            }
            found.append(contentsOf: results.filter { $0.1 != nil }.map { $0.0 })
            index = upper
        }
        return found
    }

    private func lanPrefix() -> String {
        var address = "192.168.1."
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return address }
        defer { freeifaddrs(ifaddr) }
        var ptr = first
        while true {
            let flags = Int32(ptr.pointee.ifa_flags)
            if flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 {
                if let addr = ptr.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count),
                                   nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: host)
                        if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("172.") {
                            let comps = ip.split(separator: ".")
                            if comps.count == 4 { address = "\(comps[0]).\(comps[1]).\(comps[2])." }
                        }
                    }
                }
            }
            guard let next = ptr.pointee.ifa_next else { break }
            ptr = next
        }
        return address
    }
}

// MARK: - 颜色扩展
extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}
