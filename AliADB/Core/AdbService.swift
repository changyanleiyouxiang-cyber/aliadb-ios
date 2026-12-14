import Foundation

/// High level operations exposed to the UI.
final class AdbService {

    private let client = AdbClient()
    private let queue = DispatchQueue(label: "com.ali.adb.work")

    var banner: String { client.banner }
    var isConnected: Bool { client.connected }

    // MARK: - Lifecycle

    func connect(host: String, port: UInt16, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            do {
                try self.client.connect(host: host, port: port, timeout: 12)
                let info = (try? self.client.shell("getprop ro.product.model", timeout: 8)) ?? ""
                completion(.success(info.trimmingCharacters(in: .whitespacesAndNewlines)))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func disconnect() {
        queue.async {
            self.client.disconnect()
        }
    }

    // MARK: - Shell

    func shell(_ command: String, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            do {
                let out = try self.client.shell(command, timeout: 45)
                completion(.success(out))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func shellSync(_ command: String, timeout: TimeInterval = 30) -> String {
        (try? client.shell(command, timeout: timeout)) ?? ""
    }

    // MARK: - Device info

    struct DeviceInfo {
        var model = ""
        var brand = ""
        var androidVersion = ""
        var sdk = ""
        var serial = ""
        var resolution = ""
        var battery = ""
        var uptime = ""
        var abi = ""
    }

    func deviceInfo(completion: @escaping (DeviceInfo) -> Void) {
        queue.async {
            var info = DeviceInfo()
            info.model = self.prop("ro.product.model")
            info.brand = self.prop("ro.product.brand")
            info.androidVersion = self.prop("ro.build.version.release")
            info.sdk = self.prop("ro.build.version.sdk")
            info.serial = self.prop("ro.serialno")
            info.abi = self.prop("ro.product.cpu.abi")
            let size = self.shellSync("wm size").replacingOccurrences(of: "Physical size: ", with: "")
            info.resolution = size.trimmingCharacters(in: .whitespacesAndNewlines)
            let battery = self.shellSync("dumpsys battery | grep -E 'level|status'")
            info.battery = battery.trimmingCharacters(in: .whitespacesAndNewlines)
            let uptime = self.shellSync("uptime")
            info.uptime = uptime.trimmingCharacters(in: .whitespacesAndNewlines)
            completion(info)
        }
    }

    private func prop(_ name: String) -> String {
        shellSync("getprop \(name)").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Processes

    struct ProcessRow: Identifiable {
        let id = UUID()
        let user: String
        let pid: String
        let name: String
        let cpu: String
        let mem: String
    }

    func processes(completion: @escaping ([ProcessRow]) -> Void) {
        queue.async {
            let raw = self.shellSync("top -n 1 -b -o PID,USER,%CPU,%MEM,ARGS 2>/dev/null || ps -A")
            var rows: [ProcessRow] = []
            for line in raw.split(separator: "\n").dropFirst() {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
                if parts.count >= 5 {
                    rows.append(ProcessRow(user: parts[1], pid: parts[0], name: parts[4], cpu: parts[2], mem: parts[3]))
                }
            }
            completion(rows)
        }
    }

    func killProcess(_ pid: String, completion: @escaping (Result<String, Error>) -> Void) {
        shell("kill -9 \(pid)", completion: completion)
    }

    // MARK: - Package management

    struct AppRow: Identifiable {
        let id = UUID()
        let packageName: String
        var label: String
        var system: Bool
    }

    func apps(system: Bool, completion: @escaping ([AppRow]) -> Void) {
        queue.async {
            let flag = system ? "-s" : "-3"
            let raw = self.shellSync("pm list packages \(flag)")
            var rows: [AppRow] = []
            for line in raw.split(separator: "\n") {
                let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.hasPrefix("package:") else { continue }
                let pkg = String(text.dropFirst("package:".count))
                if pkg.isEmpty { continue }
                rows.append(AppRow(packageName: pkg, label: pkg, system: system))
            }
            rows.sort { $0.packageName < $1.packageName }
            completion(rows)
        }
    }

    func appAction(_ action: AppAction, pkg: String, completion: @escaping (Result<String, Error>) -> Void) {
        let command: String
        switch action {
        case .forceStop:
            command = "am force-stop \(pkg)"
        case .clearData:
            command = "pm clear \(pkg)"
        case .uninstall:
            command = "pm uninstall --user 0 \(pkg)"
        case .enable:
            command = "pm enable \(pkg)"
        case .disable:
            command = "pm disable-user --user 0 \(pkg)"
        case .launch:
            command = "monkey -p \(pkg) -c android.intent.category.LAUNCHER 1"
        case .info:
            command = "dumpsys package \(pkg) | head -40"
        }
        shell(command, completion: completion)
    }

    enum AppAction: String, CaseIterable, Identifiable {
        case launch
        case forceStop
        case clearData
        case enable
        case disable
        case uninstall
        case info

        var id: String { rawValue }

        var title: String {
            switch self {
            case .launch: return "启动"
            case .forceStop: return "强制停止"
            case .clearData: return "清除数据"
            case .enable: return "启用"
            case .disable: return "禁用"
            case .uninstall: return "卸载"
            case .info: return "详情"
            }
        }
    }

    // MARK: - Install

    func installAPK(localURL: URL, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            do {
                let remote = "/data/local/tmp/aliadb_install.apk"
                let data = try Data(contentsOf: localURL)
                try self.client.upload(data: data, remotePath: remote)
                let out = try self.client.shell("pm install -r -g \(remote)", timeout: 180)
                _ = try? self.client.shell("rm -f \(remote)", timeout: 15)
                if out.contains("Success") {
                    completion(.success(out))
                } else {
                    completion(.failure(AdbError.io(out.isEmpty ? "install failed" : out)))
                }
            } catch {
                completion(.failure(error))
            }
        }
    }

    // MARK: - Files

    func list(_ path: String, completion: @escaping (Result<[RemoteFile], Error>) -> Void) {
        queue.async {
            do {
                var items = try self.client.listDirectory(path)
                items.sort { a, b in
                    if a.isDirectory != b.isDirectory { return a.isDirectory }
                    return a.name.lowercased() < b.name.lowercased()
                }
                completion(.success(items))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func upload(localURL: URL, remotePath: String, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            do {
                let data = try Data(contentsOf: localURL)
                try self.client.upload(data: data, remotePath: remotePath)
                completion(.success("uploaded to \(remotePath)"))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func download(remotePath: String, completion: @escaping (Result<URL, Error>) -> Void) {
        queue.async {
            do {
                let data = try self.client.download(remotePath: remotePath)
                let name = (remotePath as NSString).lastPathComponent
                let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                let url = dir.appendingPathComponent(name.isEmpty ? "download.bin" : name)
                try data.write(to: url)
                completion(.success(url))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func deleteRemote(_ path: String, completion: @escaping (Result<String, Error>) -> Void) {
        shell("rm -rf \(path)", completion: completion)
    }

    // MARK: - System tweaks

    func unlockInstallRestriction(completion: @escaping (Result<String, Error>) -> Void) {
        let cmd = "settings put global verifier_verify_adb_installs 0; settings put secure install_non_market_apps 1; settings put global package_verifier_enable 0; echo done"
        shell(cmd, completion: completion)
    }

    func powerAction(_ action: PowerAction, completion: @escaping (Result<String, Error>) -> Void) {
        shell(action.command, completion: completion)
    }

    enum PowerAction: String, CaseIterable, Identifiable {
        case reboot
        case rebootRecovery
        case rebootBootloader
        case shutdown
        case sleep

        var id: String { rawValue }

        var title: String {
            switch self {
            case .reboot: return "重启设备"
            case .rebootRecovery: return "重启到 Recovery"
            case .rebootBootloader: return "重启到 Bootloader"
            case .shutdown: return "关机"
            case .sleep: return "息屏"
            }
        }

        var command: String {
            switch self {
            case .reboot: return "reboot"
            case .rebootRecovery: return "reboot recovery"
            case .rebootBootloader: return "reboot bootloader"
            case .shutdown: return "reboot -p"
            case .sleep: return "input keyevent 223"
            }
        }
    }

    func setWallpaper(localURL: URL, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            do {
                let data = try Data(contentsOf: localURL)
                let remote = "/data/local/tmp/aliadb_wallpaper.png"
                try self.client.upload(data: data, remotePath: remote)
                let out = try self.client.shell("am start -a android.intent.action.ATTACH_DATA -d file://\(remote) -t image/png", timeout: 30)
                completion(.success(out.isEmpty ? "wallpaper intent sent" : out))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func pushBootAnimation(localURL: URL, completion: @escaping (Result<String, Error>) -> Void) {
        queue.async {
            do {
                let data = try Data(contentsOf: localURL)
                let remote = "/data/local/tmp/bootanimation.zip"
                try self.client.upload(data: data, remotePath: remote)
                let cmd = "mount -o rw,remount /system 2>/dev/null; cp \(remote) /system/media/bootanimation.zip && chmod 644 /system/media/bootanimation.zip && echo ok || echo need-root"
                let out = try self.client.shell(cmd, timeout: 60)
                completion(.success(out))
            } catch {
                completion(.failure(error))
            }
        }
    }

    func enableWirelessDebug(port: UInt16, completion: @escaping (Result<String, Error>) -> Void) {
        shell("setprop service.adb.tcp.port \(port); stop adbd; start adbd; getprop service.adb.tcp.port") { result in
            completion(result)
        }
    }
}
