import Foundation

// MARK: - 设备操作（业务层）
extension AdbClient {

    // MARK: 设备信息

    func fetchDeviceInfo() throws -> DeviceInfo {
        var info = DeviceInfo()
        let props = try shell("getprop ro.build.version.release; getprop ro.product.brand; getprop ro.product.model; getprop ro.serialno")
        let lines = props.components(separatedBy: "\n")
        if lines.count >= 1 { info.androidVersion = lines[0].trimmingCharacters(in: .whitespacesAndNewlines) }
        if lines.count >= 2 { info.brand = lines[1].trimmingCharacters(in: .whitespacesAndNewlines) }
        if lines.count >= 3 { info.model = lines[2].trimmingCharacters(in: .whitespacesAndNewlines) }
        if lines.count >= 4 { info.serial = lines[3].trimmingCharacters(in: .whitespacesAndNewlines) }

        let df = try shell("df -k /data 2>/dev/null | tail -n 1")
        let dfParts = df.split(separator: " ", omittingEmptySubsequences: true)
        if dfParts.count >= 4,
           let total = Double(dfParts[dfParts.count - 3]),
           let free = Double(dfParts[dfParts.count - 2].hasSuffix("%") ? dfParts[dfParts.count - 2].dropLast() : dfParts[dfParts.count - 2]) {
            // 某些实现最后一列是百分比，这里用列数兜底判断
            if !dfParts[dfParts.count - 2].hasSuffix("%") {
                info.storageTotalGB = total / 1024 / 1024
                info.storageFreeGB = free / 1024 / 1024
            }
        }
        if info.storageTotalGB == 0 {
            let dfm = (try? shell("df -m /data 2>/dev/null | tail -n 1")) ?? ""
            let p = dfm.split(separator: " ", omittingEmptySubsequences: true)
            if p.count >= 5, let total = Double(p[1]), let free = Double(p[3]) {
                info.storageTotalGB = total / 1024
                info.storageFreeGB = free / 1024
            }
        }

        let mem = (try? shell("cat /proc/meminfo | head -n 3")) ?? ""
        var totalKB: Double = 0
        var availKB: Double = 0
        for line in mem.components(separatedBy: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 2, let value = Double(parts[1]) else { continue }
            if parts[0] == "MemTotal:" { totalKB = value }
            if parts[0] == "MemAvailable:" { availKB = value }
        }
        if availKB == 0 {
            for line in mem.components(separatedBy: "\n") {
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 2, let value = Double(parts[1]) else { continue }
                if parts[0] == "MemFree:" { availKB = value }
            }
        }
        info.ramTotalMB = totalKB / 1024
        info.ramFreeMB = availKB / 1024
        return info
    }

    func isRootAvailable() -> Bool {
        let out = (try? shell("ls /system/bin/su /system/xbin/su /sbin/su 2>/dev/null; id -u")) ?? ""
        if out.contains("/su") { return true }
        return out.contains("\n0") || out.hasPrefix("0")
    }

    // MARK: 应用

    func listApps() throws -> [AppItem] {
        let all = try shell("pm list packages -f")
        let sys = Set(parsePackageList(try shell("pm list packages -s")))
        let frozen = Set(parsePackageList(try shell("pm list packages -d")))

        var result: [AppItem] = []
        var seen = Set<String>()
        for line in all.components(separatedBy: "\n") {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.hasPrefix("package:") else { continue }
            let body = String(text.dropFirst("package:".count))
            var path = ""
            var pkg = ""
            if let eq = body.lastIndex(of: "=") {
                path = String(body[body.startIndex..<eq])
                pkg = String(body[body.index(after: eq)...])
            } else {
                pkg = body
            }
            guard !pkg.isEmpty, !seen.contains(pkg) else { continue }
            seen.insert(pkg)
            var item = AppItem(package: pkg, path: path)
            item.isSystem = sys.contains(pkg)
            item.isFrozen = frozen.contains(pkg)
            item.label = AppNameTable.translate(pkg)
            result.append(item)
        }
        return result.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
    }

    private func parsePackageList(_ output: String) -> [String] {
        output.components(separatedBy: "\n").compactMap { line in
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.hasPrefix("package:") else { return nil }
            return String(t.dropFirst("package:".count))
        }
    }

    func startApp(_ pkg: String) throws -> String {
        let monkey = (try? shell("monkey -p \(pkg) -c android.intent.category.LAUNCHER 1")) ?? ""
        if monkey.contains("No activities found") {
            return try shell("cmd package resolve-activity --brief \(pkg) | tail -n 1")
        }
        return monkey
    }

    func forceStop(_ pkg: String) throws -> String {
        try shell("am force-stop \(pkg)")
    }

    func freezeApp(_ pkg: String, freeze: Bool) throws -> String {
        try shell("pm \(freeze ? "disable-user --user 0" : "enable") \(pkg)")
    }

    func uninstallApp(_ pkg: String) throws -> String {
        let out = try shell("pm uninstall --user 0 \(pkg)")
        if out.contains("Success") { return out }
        return try shell("pm uninstall \(pkg)")
    }

    func exportApk(_ pkg: String) throws -> Data {
        let pathOut = try shell("pm path \(pkg)")
        guard let first = pathOut.components(separatedBy: "\n").first(where: { $0.hasPrefix("package:") }) else {
            throw AdbError.remote("未找到 \(pkg) 的安装包路径")
        }
        let remote = String(first.dropFirst("package:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        return try pull(remotePath: remote)
    }

    /// 装成系统应用：写入 /system/app/<包名>/ 并记录注入清单
    func injectSystemApp(apkData: Data, packageName: String, targetDir: String?) throws -> String {
        let dir = targetDir?.isEmpty == false ? targetDir! : "/system/app/\(packageName)"
        let tmp = "/data/local/tmp/\(packageName).apk"
        try push(data: apkData, remotePath: tmp)
        var log = "已推送 APK 到 \(tmp)\n"
        log += try shell("su -c 'mount -o remount,rw /system' 2>&1")
        log += try shell("su -c 'mkdir -p \(dir)' 2>&1")
        log += try shell("su -c 'cat \(tmp) > \(dir)/\(packageName).apk' 2>&1")
        log += try shell("su -c 'chmod 644 \(dir)/\(packageName).apk' 2>&1")
        log += try shell("su -c 'echo \(packageName)|\(dir) >> /data/local/tmp/.ali_sysapp_list' 2>&1")
        log += try shell("su -c 'mount -o remount,ro /system' 2>&1")
        log += "\n注入完成，需重启车机生效"
        return log
    }

    func injectedSystemApps() -> [String] {
        let out = (try? shell("su -c 'cat /data/local/tmp/.ali_sysapp_list' 2>/dev/null")) ?? ""
        return out.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    func removeInjectedApp(dir: String) throws -> String {
        try shell("su -c 'mount -o remount,rw /system; rm -rf \(dir); mount -o remount,ro /system; sed -i \"/\(dir)/d\" /data/local/tmp/.ali_sysapp_list' 2>&1")
    }

    // MARK: 安装 APK

    func installApk(data: Data, progress: ((Double) -> Void)? = nil) throws -> String {
        let remote = "/data/local/tmp/ali_install.apk"
        try push(data: data, remotePath: remote, progress: progress)
        setReadTimeout(300)
        defer { setReadTimeout(15) }
        var out = try shell("pm install -r -d \(remote) 2>&1", timeoutSeconds: 300)
        if !out.contains("Success") {
            out += try shell("pm install -r \(remote) 2>&1", timeoutSeconds: 300)
        }
        try? shell("rm -f \(remote)")
        return out
    }

    /// 重启安装：放进 /data/app 由开机扫描注册
    func rebootInstallApk(data: Data, packageName: String) throws -> String {
        let tmp = "/data/local/tmp/\(packageName)_reboot.apk"
        try push(data: data, remotePath: tmp)
        var log = try shell("su -c 'cp \(tmp) /data/app/\(packageName).apk; chmod 644 /data/app/\(packageName).apk; sync' 2>&1")
        if log.lowercased().contains("denied") || log.lowercased().contains("not found") {
            log += "\n未取得 root，重启安装需要临时 root 权限"
        } else {
            log += "\n已写入 /data/app，重启车机后生效（首次开机 dexopt 需 1~3 分钟）"
        }
        return log
    }

    // MARK: 进程

    func listProcesses() throws -> [ProcessItem] {
        var memory: [String: Double] = [:]
        var pidToName: [Int32: String] = [:]

        let ps = (try? shell("ps -A -o PID,RSS,NAME 2>/dev/null || ps -o PID,RSS,NAME 2>/dev/null")) ?? ""
        for line in ps.components(separatedBy: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 3, let pid = Int32(parts[0]) else { continue }
            let rss = Double(parts[1]) ?? 0
            let name = String(parts[2])
            pidToName[pid] = name
            memory[name] = rss / 1024
        }

        var items: [ProcessItem] = []
        let cpuInfo = (try? shell("dumpsys cpuinfo 2>/dev/null")) ?? ""
        if !cpuInfo.isEmpty {
            for line in cpuInfo.components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.contains("%"), t.contains("/") else { continue }
                let parts = t.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 2 else { continue }
                let cpuText = parts[0].replacingOccurrences(of: "%", with: "")
                guard let cpu = Double(cpuText) else { continue }
                let nameAndPid = parts[1]
                let segs = nameAndPid.split(separator: "/")
                guard segs.count == 2, let pid = Int32(segs[0]) else { continue }
                var name = String(segs[1])
                if name.hasSuffix(":") { name = String(name.dropLast()) }
                let pkg = name.split(separator: ":").first.map(String.init) ?? name
                items.append(ProcessItem(pid: pid, name: name, packageName: pkg, cpu: cpu, memoryMB: memory[name] ?? 0))
            }
        }

        if items.isEmpty {
            let top = (try? shell("top -b -n 1 2>/dev/null | head -n 40")) ?? ""
            for line in top.components(separatedBy: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                let parts = t.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 8, let pid = Int32(parts[0]) else { continue }
                var cpu: Double = 0
                for p in parts {
                    let s = String(p)
                    if s.hasSuffix("%"), let v = Double(s.dropLast()) { cpu = v; break }
                }
                guard let name = parts.last.map(String.init), name.contains(".") || name.contains("_") else { continue }
                let pkg = name.split(separator: ":").first.map(String.init) ?? name
                items.append(ProcessItem(pid: pid, name: name, packageName: pkg, cpu: cpu, memoryMB: memory[name] ?? 0))
            }
        }

        return items.sorted { $0.cpu > $1.cpu }
    }

    func killProcess(_ item: ProcessItem) throws -> String {
        let kill = (try? shell("su -c 'kill -9 \(item.pid)' 2>&1")) ?? ""
        if kill.lowercased().contains("denied") || kill.isEmpty {
            return try shell("am force-stop \(item.packageName) 2>&1")
        }
        return kill
    }

    // MARK: 文件

    func listDirectory(_ path: String) throws -> [RemoteFile] {
        let output = try shell("ls -l \(shellEscape(path)) 2>&1")
        if output.contains("No such file") || output.contains("Permission denied") {
            throw AdbError.remote(output.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var files: [RemoteFile] = []
        for line in output.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, !t.hasPrefix("total") else { continue }
            let parts = t.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 7 else { continue }
            let perm = parts[0]
            let isDir = perm.hasPrefix("d")
            guard perm.hasPrefix("d") || perm.hasPrefix("-") || perm.hasPrefix("l") else { continue }
            let size = Int64(parts[4]) ?? 0
            let date = "\(parts[5]) \(parts[6])"
            var name = parts.count > 7 ? parts[7...].joined(separator: " ") : ""
            if perm.hasPrefix("l"), let range = name.range(of: " -> ") {
                name = String(name[name.startIndex..<range.lowerBound])
            }
            if name == "." || name == ".." || name.isEmpty { continue }
            let full = path.hasSuffix("/") ? path + name : path + "/" + name
            files.append(RemoteFile(name: name, path: full, isDirectory: isDir, size: size,
                                    modified: date, permission: perm))
        }
        return files.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
            return $0.name.localizedCompare($1.name) == .orderedAscending
        }
    }

    func makeDirectory(_ path: String) throws -> String {
        try shell("mkdir -p \(shellEscape(path)) 2>&1")
    }

    func rename(_ from: String, to: String) throws -> String {
        try shell("mv \(shellEscape(from)) \(shellEscape(to)) 2>&1")
    }

    func removeFile(_ path: String, isDir: Bool) throws -> String {
        try shell("rm -rf \(shellEscape(path)) 2>&1")
    }

    func installApkFromDevice(_ remotePath: String) throws -> String {
        setReadTimeout(300)
        defer { setReadTimeout(15) }
        return try shell("pm install -r -d \(shellEscape(remotePath)) 2>&1", timeoutSeconds: 300)
    }

    // MARK: 电源与无线调试

    func reboot(_ mode: String) throws -> String {
        let cmd: String
        switch mode {
        case "shutdown": cmd = "reboot -p"
        case "recovery": cmd = "reboot recovery"
        default: cmd = "reboot"
        }
        let out = (try? shell(cmd)) ?? ""
        return out
    }

    func wirelessAdbPort() -> String {
        let p = (try? shell("getprop persist.adb.tcp.port; getprop service.adb.tcp.port")) ?? ""
        let lines = p.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let persist = lines.count > 0 ? lines[0] : ""
        let temp = lines.count > 1 ? lines[1] : ""
        if !persist.isEmpty && persist != "-1" { return "永久 \(persist)" }
        if !temp.isEmpty && temp != "-1" { return "临时 \(temp)" }
        return "未开启"
    }

    func setWirelessAdb(permanent: Bool, port: Int = 5555) throws -> String {
        if permanent {
            let out = try shell("su -c 'setprop persist.adb.tcp.port \(port)' 2>&1")
            if out.lowercased().contains("denied") || out.contains("not allowed") {
                throw AdbError.remote("需要 root 才能写入 persist.adb.tcp.port")
            }
            return out.isEmpty ? "已设置为永久无线调试（重启后仍生效）" : out
        } else {
            let out = try shell("setprop service.adb.tcp.port \(port); stop adbd; start adbd 2>&1")
            return out.isEmpty ? "已设置为临时无线调试（本次开机有效）" : out
        }
    }

    // MARK: 壁纸

    private static let wallpaperPath = "/data/system/users/0/wallpaper"
    private static let themeWallpaperDir = "/data/system/theme/wallpaper"
    private static let wallpaperBackupDir = "/data/local/tmp/.ali_wp_bak"

    func setWallpaper(jpegData: Data) throws -> String {
        let tmp = "/data/local/tmp/.ali_wallpaper.jpg"
        try push(data: jpegData, remotePath: tmp)
        var log = ""

        // 1) 优先走系统壁纸 helper（app_process 调用 WallpaperManager）
        let helperScript = "CLASSPATH=/data/local/tmp/ali_wallpaper_helper.jar app_process /data/local/tmp WallpaperHelper \(tmp)"
        let helperOut = (try? shell("su -c '\(helperScript)' 2>&1")) ?? ""
        if helperOut.contains("OK") {
            log += "已通过系统壁纸接口设置\n"
        }

        // 2) root 直写 + 主题目录四张图
        if log.isEmpty {
            log += try shell("su -c 'cat \(tmp) > \(Self.wallpaperPath)' 2>&1")
            log += try shell("su -c 'mkdir -p \(Self.themeWallpaperDir)' 2>&1")
            for name in ["default_wallpaper.jpg", "default_wallpaper_dark.jpg",
                         "default_wallpaper_screensaver.jpg", "default_wallpaper_screensaver_dark.jpg"] {
                log += try shell("su -c 'cat \(tmp) > \(Self.themeWallpaperDir)/\(name)' 2>&1")
            }
        }

        log += try shell("am broadcast -a android.intent.action.WALLPAPER_CHANGED 2>&1")
        if log.lowercased().contains("denied") {
            log += "\n写入失败：需要车机 root"
        } else {
            log += "\n壁纸已下发，桌面可能需重启后刷新"
        }
        return log
    }

    func backupWallpaper() throws -> String {
        var log = try shell("su -c 'mkdir -p \(Self.wallpaperBackupDir)' 2>&1")
        let exists = (try? shell("su -c 'ls \(Self.wallpaperBackupDir)/wallpaper' 2>/dev/null")) ?? ""
        if exists.contains("wallpaper") {
            return log + "已有原厂壁纸备份，未覆盖"
        }
        log += try shell("su -c 'cp \(Self.wallpaperPath) \(Self.wallpaperBackupDir)/wallpaper' 2>&1")
        log += try shell("su -c 'cp \(Self.themeWallpaperDir)/*.jpg \(Self.wallpaperBackupDir)/ 2>/dev/null' 2>&1")
        log += "已备份原壁纸"
        return log
    }

    func restoreWallpaper() throws -> String {
        var log = try shell("su -c 'cat \(Self.wallpaperBackupDir)/wallpaper > \(Self.wallpaperPath)' 2>&1")
        log += try shell("su -c 'cp \(Self.wallpaperBackupDir)/*.jpg \(Self.themeWallpaperDir)/ 2>/dev/null' 2>&1")
        log += try shell("am broadcast -a android.intent.action.WALLPAPER_CHANGED 2>&1")
        log += "已还原原厂壁纸"
        return log
    }

    // MARK: 开机动画

    func bootAnimationType() -> String {
        let out = (try? shell("ls /system/media/ 2>/dev/null")) ?? ""
        if out.contains("bootanimation.zip") { return "zip" }
        if out.contains("bootanimation.mp4") { return "mp4" }
        return "unknown"
    }

    /// 检索车机 /sdcard 下的动画包
    func findAnimationZips() throws -> [String] {
        let out = try shell("ls -1 /sdcard/*.zip /sdcard/Download/*.zip 2>/dev/null")
        return out.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// 校验是不是真正的动画包（含 desc.txt）
    func validateAnimationZip(_ path: String) -> Bool {
        let out = (try? shell("unzip -l \(shellEscape(path)) 2>/dev/null | grep desc.txt")) ?? ""
        if !out.isEmpty { return true }
        // 没有 unzip 时退回前缀扫描
        let head = (try? shell("head -c 200000 \(shellEscape(path)) | strings | grep -c desc.txt")) ?? "0"
        return Int(head.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 > 0
    }

    func replaceBootAnimation(localData: Data) throws -> String {
        let target = "/system/media/bootanimation.zip"
        let backup = "/data/local/tmp/ali_bootanim_orig.zip"
        var log = ""
        let hasBackup = ((try? shell("ls \(backup) 2>/dev/null")) ?? "").contains("bootanim")
        if !hasBackup {
            log += try shell("su -c 'cat \(target) > \(backup)' 2>&1")
            log += "已备份原动画包\n"
        }
        let tmp = "/data/local/tmp/ali_bootanimation_new.zip"
        try push(data: localData, remotePath: tmp)
        log += try shell("su -c 'mount -o remount,rw /system' 2>&1")
        log += try shell("su -c 'cat \(tmp) > \(target)' 2>&1")
        let verify = (try? shell("su -c 'md5sum \(tmp) \(target)' 2>/dev/null")) ?? ""
        let sums = verify.components(separatedBy: "\n").compactMap { $0.split(separator: " ").first.map(String.init) }
        if sums.count >= 2 && sums[0] == sums[1] {
            log += "\n校验通过，重启车机生效"
        } else if !sums.isEmpty {
            _ = try? shell("su -c 'cat \(backup) > \(target)' 2>&1")
            log += "\n校验失败，已自动回滚"
        }
        log += try shell("su -c 'mount -o remount,ro /system' 2>&1")
        return log
    }

    func restoreBootAnimation() throws -> String {
        var log = try shell("su -c 'cat /data/local/tmp/ali_bootanim_orig.zip > /system/media/bootanimation.zip' 2>&1")
        log += "已还原原动画包，重启生效"
        return log
    }

    // MARK: 安装白名单解锁（services.odex 补丁）

    func unlockStatus() -> String {
        let odex = (try? shell("ls /system/framework/services.odex 2>/dev/null")) ?? ""
        let oat = (try? shell("ls /system/framework/oat/*/services.odex 2>/dev/null")) ?? ""
        if odex.isEmpty && oat.isEmpty { return "未找到 services.odex（可能为 odex 剥离固件）" }
        let patched = (try? shell("su -c 'grep -c ALI_PATCHED /data/local/tmp/.ali_unlock_state 2>/dev/null'")) ?? ""
        if patched.contains("1") { return "已解除" }
        return "未解除"
    }

    /// 用补丁文件模式解除：下发完整替换文件并校验 CRC32
    func applyUnlockPatch(patchData: Data, expectedCRC: UInt32?) throws -> String {
        let path = "/system/framework/services.odex"
        let backup = "/data/local/tmp/services.odex.bak"
        var log = ""
        if expectedCRC != nil && CRC32.compute(patchData) != expectedCRC! {
            throw AdbError.remote("补丁文件 CRC 校验失败，未写入车机")
        }
        let tmp = "/data/local/tmp/services.odex.new"
        try push(data: patchData, remotePath: tmp)
        log += try shell("su -c 'cp \(path) \(backup)' 2>&1")
        log += try shell("su -c 'mount -o remount,rw /system' 2>&1")
        log += try shell("su -c 'cat \(tmp) > \(path)' 2>&1")
        log += try shell("su -c 'echo ALI_PATCHED > /data/local/tmp/.ali_unlock_state' 2>&1")
        log += "\n补丁已下发，重启车机后生效"
        return log
    }

    func rollbackUnlock() throws -> String {
        var log = try shell("su -c 'cat /data/local/tmp/services.odex.bak > /system/framework/services.odex' 2>&1")
        log += try shell("su -c 'rm -f /data/local/tmp/.ali_unlock_state' 2>&1")
        log += "已回滚到原版，重启生效"
        return log
    }
}
