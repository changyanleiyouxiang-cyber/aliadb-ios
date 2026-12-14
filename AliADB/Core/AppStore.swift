import Foundation
import SwiftUI

enum ConnState: Equatable {
    case idle
    case connecting
    case connected(String)
    case failed(String)

    var label: String {
        switch self {
        case .idle: return "未连接"
        case .connecting: return "连接中"
        case .connected(let model): return model.isEmpty ? "已连接" : "已连接 · \(model)"
        case .failed(let msg): return "失败 · \(msg)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

final class AppStore: ObservableObject {

    static let shared = AppStore()

    @Published var address: String {
        didSet { UserDefaults.standard.set(address, forKey: "ali.address") }
    }
    @Published var port: String {
        didSet { UserDefaults.standard.set(port, forKey: "ali.port") }
    }
    @Published var themeId: String {
        didSet { UserDefaults.standard.set(themeId, forKey: "ali.theme") }
    }
    @Published var autoReconnect: Bool {
        didSet { UserDefaults.standard.set(autoReconnect, forKey: "ali.autoReconnect") }
    }
    @Published var state: ConnState = .idle
    @Published var deviceInfo: AdbService.DeviceInfo?
    @Published var output: String = ""
    @Published var log: [String] = []
    @Published var busy: Bool = false
    @Published var toast: String = ""

    let service = AdbService()

    var theme: AliTheme { AliTheme.byId(themeId) }

    private init() {
        let defaults = UserDefaults.standard
        address = defaults.string(forKey: "ali.address") ?? "192.168.1.100"
        port = defaults.string(forKey: "ali.port") ?? "5555"
        themeId = defaults.string(forKey: "ali.theme") ?? "aurora"
        if defaults.object(forKey: "ali.autoReconnect") == nil {
            autoReconnect = true
        } else {
            autoReconnect = defaults.bool(forKey: "ali.autoReconnect")
        }
    }

    // MARK: - Connection

    func connect() {
        guard !busy else { return }
        let host = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            toast = "请填写车机 IP"
            return
        }
        guard let p = UInt16(port.trimmingCharacters(in: .whitespacesAndNewlines)), p > 0 else {
            toast = "端口无效"
            return
        }
        busy = true
        state = .connecting
        append("连接 \(host):\(p)")
        service.connect(host: host, port: p) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.busy = false
                switch result {
                case .success(let model):
                    let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.state = .connected(name)
                    self.append("连接成功 \(name)")
                    self.refreshInfo()
                case .failure(let error):
                    self.state = .failed(error.localizedDescription)
                    self.append("连接失败: \(error.localizedDescription)")
                }
            }
        }
    }

    func disconnect() {
        service.disconnect()
        state = .idle
        deviceInfo = nil
        append("已断开")
    }

    func refreshInfo() {
        service.deviceInfo { [weak self] info in
            DispatchQueue.main.async {
                self?.deviceInfo = info
            }
        }
    }

    // MARK: - Helpers

    func append(_ line: String) {
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        log.insert("[\(stamp)] \(line)", at: 0)
        if log.count > 200 { log.removeLast(log.count - 200) }
    }

    func run(_ command: String, title: String? = nil) {
        append("$ \(command)")
        if let t = title { toast = t }
        service.shell(command) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                switch result {
                case .success(let text):
                    self.output = text
                case .failure(let error):
                    self.output = "错误: \(error.localizedDescription)"
                }
            }
        }
    }

    func setTheme(_ theme: AliTheme) {
        themeId = theme.id
    }
}
