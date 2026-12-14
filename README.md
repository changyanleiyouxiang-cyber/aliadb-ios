# 阿离ADB (AliADB)

车机无线 ADB 工具箱的 iOS 客户端，SwiftUI 实现，纯系统框架，无第三方依赖。

## 功能

| 模块 | 说明 |
| --- | --- |
| 连接 | Wi-Fi 直连车机 adbd（默认 5555），支持自定义 IP / 端口，连接日志与状态 |
| 设备信息 | 型号、品牌、系统版本、SDK、序列号、分辨率、ABI、运行时间、电池 |
| 任务管理 | 进程列表（PID / CPU / MEM / 用户），按名称搜索，结束进程 |
| 解除限制 | 关闭安装校验与包验证，一键放行第三方 APK，可恢复默认 |
| 系统应用 | 系统应用列表，启动 / 强制停止 / 清除数据 / 启用 / 禁用 / 详情 |
| 应用管理 | 第三方应用列表，同上操作，支持卸载 |
| 安装 APK | 本机选择 APK，上传到 /data/local/tmp 后 pm install -r -g |
| 文件管理 | 目录浏览、逐级进入、上传、下载、删除 |
| 无线调试 | 设置 service.adb.tcp.port 并重启 adbd，查看端口占用 |
| 开机动画 | 选择图片帧序列，自动生成 desc.txt 并打包 bootanimation.zip，推送 /system/media |
| 壁纸设置 | 选择图片，上传后通过 ATTACH_DATA 意图设置壁纸 |
| 关机重启 | 重启、Recovery、Bootloader、关机、息屏 |
| 命令行 | 任意 adb shell 命令，带历史 |
| 设置 | 四套主题、自动重连开关、ADB 密钥指纹与重置、运行日志 |

## 技术实现

- `AdbWire.swift`：ADB 消息帧编解码、CRC32、基于 Network.framework 的阻塞 TCP 封装
- `AdbKeys.swift`：RSA 2048 密钥生成与 Keychain 持久化、ADB 公钥 blob、PKCS#1 v1.5 签名
- `AdbClient.swift`：CNXN/AUTH 握手、stream 多路复用、shell、sync（LIST / SEND / RECV）
- `AdbService.swift`：设备信息、进程、包管理、文件传输、壁纸、开机动画等业务封装
- `ZipWriter.swift`：store 模式 ZIP 打包，用于生成 bootanimation.zip

要求 iOS 16.0 及以上。首次连接时车机会弹出调试授权，勾选允许后即写入信任。

## 构建

工程使用 xcodegen 生成，GitHub Actions 上自动构建未签名 IPA：

```bash
xcodegen generate --spec project.yml
xcodebuild -project AliADB.xcodeproj -scheme AliADB -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -archivePath build/AliADB.xcarchive CODE_SIGNING_ALLOWED=NO build
```

产物为未签名包，需自行使用 iOS 签名工具（如 AltStore、Sideloadly、爱思助手）签名后安装。
