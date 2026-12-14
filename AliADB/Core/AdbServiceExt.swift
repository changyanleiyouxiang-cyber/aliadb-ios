import Foundation

// MARK: - UI 适配层（把界面上的操作映射到车机命令）

extension AdbClient {

    // MARK: 安装

    /// 安装车机上已有的 APK 文件
    func installApkRemote(_ remotePath: String) throws -> String {
        setReadTimeout(300)
        defer { setReadTimeout(15) }
        return try shell("pm install -r -d \(shellEscape(remotePath)) 2>&1", timeoutSeconds: 300)
    }

    /// 重启安装：把车机上的 APK 拷进 /data/app，开机扫描注册
    func rebootInstallApkFromDevice(_ remotePath: String) throws -> String {
        let name = (remotePath as NSString).lastPathComponent.replacingOccurrences(of: ".apk", with: "")
        var log = try shell("su -c 'cp \(shellEscape(remotePath)) /data/app/\(name).apk; chmod 644 /data/app/\(name).apk; sync' 2>&1")
        if log.lowercased().contains("denied") || log.lowercased().contains("not found") {
            log += "\n未取得 root，重启安装需要临时 root 权限"
        } else {
            log += "\n已写入 /data/app，重启车机后生效（首次开机 dexopt 需 1~3 分钟）"
        }
        return log
    }

    // MARK: 系统应用注入

    /// 从车机上已有的 APK 注入为系统应用
    func injectSystemAppFromDevice(apkPath: String,
                                   packageName rawName: String,
                                   hasNativeLib: Bool,
                                   overwrite: Bool,
                                   backupFirst: Bool) throws -> String {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty {
            name = (apkPath as NSString).lastPathComponent.replacingOccurrences(of: ".apk", with: "")
        }
        guard !name.isEmpty else {
            throw AdbError.remote("请填写包名")
        }

        let dir = "/system/app/\(name)"
        var log = ""
        let exists = ((try? shell("su -c 'ls \(dir)/\(name).apk 2>/dev/null'")) ?? "").contains(".apk")

        if exists && !overwrite {
            return "系统目录 \(dir) 已存在同名应用，已跳过。若要覆盖请勾选「覆盖更新」。"
        }

        if backupFirst && exists {
            log += try shell("su -c 'cat \(dir)/\(name).apk' > /data/local/tmp/\(name).apk.bak 2>&1")
            log += "已备份原系统应用\n"
        }

        log += try shell("su -c 'mount -o remount,rw /system' 2>&1")
        log += try shell("su -c 'mkdir -p \(dir)' 2>&1")
        log += try shell("su -c 'cat \(shellEscape(apkPath)) > \(dir)/\(name).apk' 2>&1")
        log += try shell("su -c 'chmod 644 \(dir)/\(name).apk' 2>&1")

        if hasNativeLib {
            let libSrc = "/data/local/tmp/\(name)_libs"
            log += try shell("su -c 'mkdir -p \(libSrc); cd \(libSrc) && unzip -o \(shellEscape(apkPath)) 'lib/*' -d . >/dev/null 2>&1; mkdir -p \(dir)/lib; cp -rf \(libSrc)/lib/* \(dir)/lib/ 2>/dev/null' 2>&1")
            log += "已处理 native 库\n"
        }

        log += try shell("su -c 'echo \(name)|\(dir) >> /data/local/tmp/.ali_sysapp_list' 2>&1")
        log += try shell("su -c 'mount -o remount,ro /system' 2>&1")
        log += "\n注入完成，需重启车机生效"
        return log
    }

    /// 已注入清单（pkg|dir）
    func injectedSystemAppEntries() -> [(packageName: String, dir: String)] {
        injectedSystemApps().compactMap { line in
            let parts = line.split(separator: "|").map(String.init)
            guard parts.count >= 2 else { return nil }
            return (parts[0], parts[1])
        }
    }

    // MARK: 电源

    func rebootNow() throws -> String { try reboot("normal") }
    func rebootRecovery() throws -> String { try reboot("recovery") }
    func shutdownNow() throws -> String { try reboot("shutdown") }

    // MARK: 无线调试

    func setWirelessPort(port: String, persist: Bool) throws -> String {
        let value = Int(port.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 5555
        return try setWirelessAdb(permanent: persist, port: value)
    }

    // MARK: 解锁分析与补丁

    /// 智能分析：判断固件结构、是否有 root、odex 位置
    func analyzeUnlock() -> [String] {
        var lines: [String] = []
        let root = isRootAvailable() ? "已获取 root" : "无 root（解锁与写入系统需要 root）"
        lines.append("权限：\(root)")

        let build = (try? shell("getprop ro.build.version.release; getprop ro.build.display.id")) ?? ""
        let buildLines = build.components(separatedBy: "\n").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if buildLines.count >= 2 {
            lines.append("固件：Android \(buildLines[0]) / \(buildLines[1])")
        }

        let services = (try? shell("ls -l /system/framework/services.* 2>/dev/null")) ?? ""
        if services.isEmpty {
            lines.append("services：未找到 services.jar / services.odex")
        } else {
            for line in services.components(separatedBy: "\n") where !line.isEmpty {
                lines.append("services：\(line.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }

        let oat = (try? shell("ls /system/framework/oat/*/services.* 2>/dev/null")) ?? ""
        if !oat.isEmpty {
            lines.append("oat 目录：\(oat.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n").count) 个编译产物")
        }

        let state = (try? shell("su -c 'ls /data/local/tmp/.ali_unlock_state 2>/dev/null'")) ?? ""
        lines.append("补丁状态：\(state.contains("ali_unlock_state") ? "已解除（有标记文件）" : "未解除")")
        lines.append("提示：不同车机固件的 services 差异较大，建议对照本机固件使用对应补丁。")
        return lines
    }

    /// 使用车机上已有的补丁文件解除
    func applyUnlockPatchFile(_ patchPath: String) throws -> String {
        let path = "/system/framework/services.odex"
        let backup = "/data/local/tmp/services.odex.bak"
        let exists = ((try? shell("su -c 'ls \(shellEscape(patchPath)) 2>/dev/null'")) ?? "")
        guard exists.contains(patchPath) || exists.contains((patchPath as NSString).lastPathComponent) else {
            throw AdbError.remote("补丁文件不存在：\(patchPath)")
        }
        var log = ""
        log += try shell("su -c 'cp \(path) \(backup)' 2>&1")
        log += try shell("su -c 'mount -o remount,rw /system' 2>&1")
        log += try shell("su -c 'cat \(shellEscape(patchPath)) > \(path)' 2>&1")
        log += try shell("su -c 'chmod 644 \(path)' 2>&1")
        log += try shell("su -c 'echo ALI_PATCHED > /data/local/tmp/.ali_unlock_state' 2>&1")
        log += try shell("su -c 'mount -o remount,ro /system' 2>&1")
        log += "\n补丁已下发，重启车机后生效"
        return log
    }

    // MARK: 开机动画补充

    /// 直接把车机上已有的动画包设为开机动画
    func replaceBootAnimationFromDevice(_ remotePath: String) throws -> String {
        var log = ""
        log += try shell("su -c 'cp /system/media/bootanimation.zip /data/local/tmp/bootanimation.zip.bak 2>/dev/null' 2>&1")
        log += try shell("su -c 'mount -o remount,rw /system' 2>&1")
        log += try shell("su -c 'cat \(shellEscape(remotePath)) > /system/media/bootanimation.zip' 2>&1")
        log += try shell("su -c 'chmod 644 /system/media/bootanimation.zip; restorecon /system/media/bootanimation.zip 2>/dev/null' 2>&1")
        log += try shell("su -c 'mount -o remount,ro /system' 2>&1")
        log += "\n已把 \(remotePath) 设为开机动画，重启后生效"
        return log
    }
}
