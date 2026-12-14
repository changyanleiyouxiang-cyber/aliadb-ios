import Foundation

// MARK: - 设备信息
struct DeviceInfo {
    var androidVersion: String = ""
    var brand: String = ""
    var model: String = ""
    var serial: String = ""
    var storageTotalGB: Double = 0
    var storageFreeGB: Double = 0
    var ramTotalMB: Double = 0
    var ramFreeMB: Double = 0

    var storagePercent: Double {
        guard storageTotalGB > 0 else { return 0 }
        return max(0, min(1, (storageTotalGB - storageFreeGB) / storageTotalGB))
    }

    var ramPercent: Double {
        guard ramTotalMB > 0 else { return 0 }
        return max(0, min(1, (ramTotalMB - ramFreeMB) / ramTotalMB))
    }

    var displayName: String {
        let m = model.isEmpty ? "未知设备" : model
        return m
    }
}

// MARK: - 应用
struct AppItem: Identifiable, Hashable {
    var id: String { package }
    var package: String
    var path: String = ""
    var isSystem: Bool = false
    var isFrozen: Bool = false
    var label: String = ""

    /// 显示名：优先内置中文名表，其次包名尾部
    var displayName: String {
        if !label.isEmpty { return label }
        if let known = AppNameTable.map[package] { return known }
        let parts = package.split(separator: ".")
        return parts.last.map(String.init) ?? package
    }
}

enum AppNameTable {
    static let map: [String: String] = [
        "cn.kuwo.player": "酷我音乐",
        "com.autonavi.amapauto": "高德地图车机版",
        "com.baidu.mapauto": "百度地图车机版",
        "com.tencent.qqmusic": "QQ音乐",
        "com.netease.cloudmusic": "网易云音乐",
        "com.ximalaya.ting.android.car": "喜马拉雅",
        "com.android.bluetooth": "蓝牙",
        "com.android.settings": "设置",
        "com.android.launcher3": "桌面",
        "com.android.systemui": "系统界面",
        "com.android.phone": "电话",
        "com.android.dialer": "拨号",
        "com.android.mms": "短信",
        "com.android.contacts": "联系人",
        "com.android.gallery3d": "图库",
        "com.android.camera2": "相机",
        "com.android.calculator2": "计算器",
        "com.android.deskclock": "时钟",
        "com.android.documentsui": "文件",
        "com.android.providers.media": "媒体存储",
        "cn.geely.gkui": "GKUI",
        "cn.geely.music": "GKUI 音乐",
        "com.ecarx.xui": "ECARX 桌面",
        "com.ecarx.music": "ECARX 音乐",
        "com.svox.pico": "语音合成",
        "com.android.webview": "WebView",
        "com.google.android.webview": "WebView (G)",
        "com.iflytek.inputmethod": "讯飞输入法",
        "com.sohu.inputmethod.sogou": "搜狗输入法",
        "com.qinggan": "轻感",
        "com.hopechart": "车机助手",
        "system_server": "安卓系统服务",
        "surfaceflinger": "画面合成",
        "zygote": "应用孵化",
        "zygote64": "应用孵化(64)",
        "mediaserver": "媒体服务",
        "netd": "网络守护",
        "logd": "日志服务",
        "adbd": "ADB 服务",
        "vold": "存储管理",
        "installd": "安装服务",
        "android.hardware.audio": "音频硬件服务",
        "wpa_supplicant": "无线连接",
        "kworker": "内核工作线程"
    ]

    static func translate(_ raw: String) -> String {
        let base = raw.split(separator: ":").first.map(String.init) ?? raw
        return map[raw] ?? map[base] ?? raw
    }
}

// MARK: - 进程
struct ProcessItem: Identifiable, Hashable {
    var id: String { "\(pid)-\(name)" }
    var pid: Int32
    var name: String
    var packageName: String
    var cpu: Double
    var memoryMB: Double

    var displayName: String { AppNameTable.translate(name) }
}

// MARK: - 远程文件
struct RemoteFile: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var isDirectory: Bool
    var size: Int64
    var modified: String
    var permission: String = ""

    var sizeText: String {
        if isDirectory { return "--" }
        let kb = Double(size) / 1024
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f GB", mb / 1024)
    }
}

// MARK: - 主题
struct AppTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let page: UInt32
    let card: UInt32
    let ink: UInt32
    let ink2: UInt32
    let line: UInt32
    let accent: UInt32
    let accentSoft: UInt32
    let isDark: Bool

    static let classic = AppTheme(id: "classic", name: "米白金", page: 0xF3F0E8, card: 0xFFFFFF,
                                 ink: 0x26221B, ink2: 0x5C5346, line: 0xE4DFD2,
                                 accent: 0x7C6E2A, accentSoft: 0xF2E9CE, isDark: false)
    static let ocean = AppTheme(id: "ocean", name: "深海蓝", page: 0xEEF3F8, card: 0xFFFFFF,
                                ink: 0x1B2430, ink2: 0x4A5A6B, line: 0xD8E1EA,
                                accent: 0x1E5F9E, accentSoft: 0xDCEBF9, isDark: false)
    static let forest = AppTheme(id: "forest", name: "松墨绿", page: 0xEFF3EE, card: 0xFFFFFF,
                                 ink: 0x1E2A22, ink2: 0x48604F, line: 0xD9E2D7,
                                 accent: 0x2E6B4F, accentSoft: 0xDDEEE2, isDark: false)
    static let night = AppTheme(id: "night", name: "暗夜黑", page: 0x14161A, card: 0x1E2229,
                                ink: 0xF2F3F5, ink2: 0xB6BCC6, line: 0x2C323B,
                                accent: 0xD8C06A, accentSoft: 0x33301F, isDark: true)

    static let all: [AppTheme] = [.classic, .ocean, .forest, .night]

    static func byId(_ id: String) -> AppTheme {
        all.first(where: { $0.id == id }) ?? .classic
    }
}
