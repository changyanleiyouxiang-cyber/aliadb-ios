---
AIGC:
    Label: "1"
    ContentProducer: 001191440300708461136T1XGW3
    ProduceID: 4d02ddd59edb1489f89b4e1f630064c3_97b82244f7c411f181d1525400cd780f
    ReservedCode1: 4kuSXLuomGqd80kgiXOD2cWea1TjUpy9s1OKC71l1wL1AeRzGD/VLkb6tXRa2vVZIqcPkw86b9R4+5re0XpvyL37EUAQgOo85LbyiMm3qKH64kDsoyA9qMqARMSwjw7UwgxNYO4//88ReboBxJHRzEH/YiFbzFGxOYA+0vGZQ1MxY1Bl+5JQ3l5W/7U=
    ContentPropagator: 001191440300708461136T1XGW3
    PropagateID: 4d02ddd59edb1489f89b4e1f630064c3_97b82244f7c411f181d1525400cd780f
    ReservedCode2: 4kuSXLuomGqd80kgiXOD2cWea1TjUpy9s1OKC71l1wL1AeRzGD/VLkb6tXRa2vVZIqcPkw86b9R4+5re0XpvyL37EUAQgOo85LbyiMm3qKH64kDsoyA9qMqARMSwjw7UwgxNYO4//88ReboBxJHRzEH/YiFbzFGxOYA+0vGZQ1MxY1Bl+5JQ3l5W/7U=
---

# 阿离ADB（AliADB）· iOS 版

Android 端「nobiu 工具箱」的 iOS 复刻版：用 iPhone 通过无线 ADB（默认 5555 端口）连接车机，完成安装应用、管理系统应用、文件管理、进程管理、开机动画、壁纸、无线调试开关、命令行等操作。

- 显示名称：**阿离ADB**
- Bundle ID：`com.ali.adb`
- 最低系统：**iOS 16.0**
- 支持设备：iPhone（竖屏）
- 语言：Swift 5 + SwiftUI，纯原生，无第三方依赖

---

## 一、功能对照（Android 版 → iOS 版）

| 模块 | Android 版 | iOS 版 | 说明 |
|---|---|---|---|
| 无线连接 | IP:端口连接、历史记录、局域网扫描 5555、断线自动重连 | 全部实现 | 局域网扫描为并发探测本网段 5555 |
| 设备信息 | Android 版本/品牌/型号/序列号、存储与 RAM 占比 | 全部实现 | 走 getprop / df / /proc/meminfo |
| 任务管理器 | 进程 CPU/内存、结束进程、进程名翻译 | 全部实现 | 5 秒自动刷新 |
| 解除限制 | services.odex 补丁、一键解除、补丁文件解除、回滚、智能分析 | 全部实现 | 需 root |
| 系统应用 | 自动识别包名/minSdk/native 库、覆盖更新、备份、卸载回滚 | 全部实现 | 需 root |
| 安装 APK | 普通安装、重启安装 | 全部实现 | 普通安装不需要 root |
| FTP 客户端 | 浏览/上传/下载/新建/删除/重命名 | 全部实现 | 自研 FTP 客户端，PASV 模式 |
| 应用管理 | 用户/系统/冻结分类、搜索、启动、强停、冻结、卸载、导出 APK | 全部实现 | 冻结/解冻需 root 或 shell 权限 |
| 文件管理 | 浏览任意目录、上传下载、新建、重命名、删除、APK 就地安装 | 全部实现 | 从「文件」App 导入/导出 |
| 无线调试 | 临时/永久开关、写入 persist.adb.tcp.port | 全部实现 | 需 root |
| 开机动画 | 制作动画包、替换动画、MP4 动画、静态 logo | 制作 + 替换动画、恢复原版（MP4/静态 logo 未含） | 图片生成 bootanimation.zip 不压缩 store 模式 |
| 壁纸设置 | 裁剪预览、目标尺寸、WallpaperManager 优先、root 直写、备份还原 | 全部实现 | 四种常见车机分辨率 |
| 关机/重启 | 重启、Recovery、关机 | 全部实现 | 需 root |
| 命令行 | 自由下发 shell 命令、实时输出 | 全部实现 | 常用命令快捷标签 |

---

## 二、目录结构

```
AliADB/
├── project.yml                     # XcodeGen 工程描述（先生成 .xcodeproj）
├── build_ipa.sh                    # macOS 一键构建未签名 IPA
├── .github/workflows/build-ipa.yml # 无 Mac 时用 GitHub Actions 云端出 IPA
├── README.md
└── AliADB/
    ├── AliADBApp.swift             # App 入口
    ├── Core/
    │   ├── AdbTransport.swift      # ADB 报文封装（CNXN/AUTH/OPEN/WRTE/CLSE、CRC32、socket）
    │   ├── AdbCrypto.swift         # RSA-2048 密钥生成/Keychain 持久化/ADB 公钥格式
    │   ├── AdbClient.swift         # 握手认证、shell、sync 文件传输
    │   ├── AdbService.swift        # 业务层：设备信息/应用/文件/进程/系统应用/动画/壁纸/解锁
    │   ├── AdbServiceExt.swift     # UI 适配层（方法名对接视图）
    │   ├── AdbStore.swift          # 全局连接状态、主题、历史地址、局域网扫描
    │   ├── DeviceModels.swift      # 数据模型、应用名中文映射、主题
    │   ├── FtpClient.swift         # FTP 客户端（控制通道 + PASV 数据通道）
    │   └── ZipWriter.swift         # 生成 bootanimation.zip 的 ZIP 打包器
    ├── UI/
    │   ├── RootView.swift          # Tab 主框架、首页、功能入口、局域网扫描
    │   └── UIComponents.swift      # 卡片/按钮/状态胶囊/进度条/日志面板/文件选择器
    └── Features/
        ├── TaskManagerView.swift
        ├── UnlockView / SystemAppView / InstallApkView / WirelessView / PowerView / CommandView (ToolsViews.swift)
        ├── AppManagerView.swift
        ├── FileManagerView.swift
        ├── FtpView.swift
        ├── BootAnimationView.swift
        ├── WallpaperView.swift
        └── SettingsView.swift
```

---

## 三、如何得到可安装的 IPA

源码需要 iOS SDK 编译，**必须在 macOS 上编译**（Windows 无法生成可运行的 iOS 二进制）。两条路径任选：

### 路径 A：GitHub Actions 云端构建（没有 Mac 时用这个）

1. 注册 GitHub，新建一个**空的私有仓库**（如 `aliadb`）。
2. 把本目录全部文件推上去（网页上传即可，注意保留 `.github/workflows/build-ipa.yml`）。
3. 进入仓库 **Actions** → 左侧选 **Build unsigned IPA** → **Run workflow**。
4. 约 5–8 分钟跑完，进入该次运行的页面，在底部 **Artifacts** 下载 `AliADB-ipa`。
5. 解压得到 `AliADB.ipa`，用下面的签名工具安装。

### 路径 B：本机 macOS 构建

```bash
brew install xcodegen          # 只需一次
cd AliADB
chmod +x build_ipa.sh
./build_ipa.sh
# 产物：build/AliADB.ipa（未签名）
```

`build_ipa.sh` 做的事：`xcodegen generate` → `xcodebuild archive`（CODE_SIGNING_ALLOWED=NO）→ 从 .xcarchive 里取出 .app 打进 `Payload/` 并压缩成 ipa。

---

## 四、自己签名并安装

生成的 IPA 是**未签名**的，任选一种方式签名安装：

| 工具 | 是否需要电脑 | 说明 |
|---|---|---|
| **Sideloadly**（推荐） | 需要 Windows/Mac + 数据线 | 拖入 IPA → 填 Apple ID → Start。免费账号签名有效期 7 天 |
| **AltStore / SideStore** | 首次需要电脑 | 自签续期，7 天需续签一次 |
| **ESign / 轻松签 / GBox** | 不需要电脑 | 手机上导入 IPA 用企业证书签名，注意证书来源与隐私风险 |
| **TrollStore** | 不需要电脑 | 仅支持特定系统版本（14.0–16.6.1 部分版本），永久签名 |

### Sideloadly 步骤

1. 下载安装 Sideloadly 与 iTunes（Windows 需装 iTunes 以便识别设备）。
2. iPhone 用数据线连接电脑，信任此电脑。
3. Sideloadly 中选择设备，把 `AliADB.ipa` 拖进 IPA 框，Apple ID 填自己的。
4. 点 Start，输入 Apple ID 密码（用于生成描述文件，不会外传）。
5. 安装完成后：设置 → 通用 → VPN与设备管理 → 信任你的开发者证书。
6. 打开 App，首次连接车机会弹「允许 USB 调试吗」类授权，点允许。

> 首次安装若提示「不受信任的开发者」，先在设备管理里信任证书再打开。
> 免费开发者账号：7 天后需重新签名；付费开发者账号（99 美元/年）为 1 年。

---

## 五、连接车机

1. 车机开启无线调试（部分车机需先在工程模式打开 ADB over Wi-Fi，端口默认 5555）。
2. 手机与车机连同一个 Wi-Fi。
3. App 首页输入 `车机IP:5555`，或点「扫描」自动发现本网段 5555 设备。
4. 点「连接」。首次连接车机会弹出 RSA 指纹确认，勾选「一律允许」后点确定。
5. 连接成功后首页显示 Android 版本、型号、序列号、存储与内存占用。

---

## 六、权限与限制（务必阅读）

- **root 依赖**：系统应用注入、解除安装限制、开机动画替换、壁纸直写、无线调试持久化、关机重启等需要车机 `su`。没有 root 时这些模块会返回失败信息，不会损坏车机。
- **iOS 沙盒**：iOS 无法像 Android 那样随意读写本机路径，本机文件通过「文件」App（App 的「我的 iPhone / AliADB」目录）或相册导入；从车机下载的文件也保存在该目录，可直接在「文件」App 里查看或用分享面板发出。
- **后台限制**：iOS 会挂起后台 App，长时间闲置后连接会断开。「断线自动重连」在 App 回到前台时立即生效，无法像 Android 那样常驻后台保持连接。
- **本地网络权限**：首次连接会请求「本地网络」权限，必须允许，否则连不上车机。
- **风险操作前先备份**：替换开机动画、注入系统应用、打补丁都会自动备份原文件到 `/data/local/tmp`，仍建议自行确认车机固件版本可恢复，例如 `/system/media/bootanimation.zip`、`/system/framework/services.odex`。

---

## 七、与 Android 版的差异

1. 不支持 MP4 开机动画与静态开机 logo 替换（Android 版依赖 media 处理链），仅支持 bootanimation.zip 替换与图片序列自制动包。
2. 不支持 Android 版中的「提权 / mtk-su」等本地提权功能——iOS 无法在车机上本地提权，只能使用车机已有的 root。
3. 没有 Android 版的「笔记本 / 本地文件浏览」全盘访问能力，受 iOS 沙盒限制。
4. FTP 客户端为自研实现，支持 PASV 模式（大多数车机 FTP 服务默认 PASV）。
*（内容由AI生成，仅供参考）*
