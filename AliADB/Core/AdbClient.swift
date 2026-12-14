import Foundation

/// ADB 客户端：完成 CNXN/AUTH 握手，提供 shell / sync(push,pull) / 流式读写能力
final class AdbClient {
    private let socket = AdbSocket()
    private var nextLocalId: UInt32 = 1
    private var maxPayload: Int = 4096
    private var streamBuffer = Data()
    private let lock = NSRecursiveLock()

    private(set) var deviceBanner: String = ""
    private(set) var isConnected = false

    // MARK: 连接与握手

    func connect(host: String, port: UInt16, timeout: Int = 8) throws {
        lock.lock(); defer { lock.unlock() }
        try socket.connect(host: host, port: port, timeoutSeconds: timeout)
        try handshake()
        isConnected = true
    }

    private func handshake() throws {
        let banner = "host::\u{0}"
        let cnxn = AdbMessage(command: AdbCommand.CNXN,
                              arg0: 0x01000000,
                              arg1: UInt32(256 * 1024),
                              payload: Data(banner.utf8))
        try sendMessage(cnxn)

        var attempts = 0
        while attempts < 8 {
            let msg = try receiveMessage()
            switch msg.command {
            case AdbCommand.CNXN:
                maxPayload = max(1024, min(Int(msg.arg1), 256 * 1024))
                deviceBanner = String(decoding: msg.payload, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0}"))
                return
            case AdbCommand.AUTH:
                if msg.arg0 == AdbAuthType.token {
                    guard let signature = AdbCrypto.shared.sign(token: msg.payload) else {
                        throw AdbError.protocolError("RSA 签名失败")
                    }
                    try sendMessage(AdbMessage(command: AdbCommand.AUTH,
                                               arg0: AdbAuthType.signature,
                                               arg1: 0,
                                               payload: signature))
                } else if msg.arg0 == AdbAuthType.publicKey {
                    guard let payload = AdbCrypto.shared.publicKeyPayload() else {
                        throw AdbError.protocolError("公钥生成失败")
                    }
                    try sendMessage(AdbMessage(command: AdbCommand.AUTH,
                                               arg0: AdbAuthType.publicKey,
                                               arg1: 0,
                                               payload: payload))
                } else {
                    throw AdbError.authRejected
                }
            default:
                break
            }
            attempts += 1
        }
        throw AdbError.authRejected
    }

    func disconnect() {
        lock.lock(); defer { lock.unlock() }
        socket.close()
        isConnected = false
        streamBuffer.removeAll()
    }

    func setReadTimeout(_ seconds: Int) {
        socket.setReadTimeout(seconds)
    }

    // MARK: 基础报文

    private func sendMessage(_ msg: AdbMessage) throws {
        try socket.write(msg.encoded())
    }

    private func receiveMessage() throws -> AdbMessage {
        let head = try socket.readExact(AdbMessage.headerSize)
        let command = head.readLE(0)
        let arg0 = head.readLE(4)
        let arg1 = head.readLE(8)
        let length = Int(head.readLE(12))
        let magic = head.readLE(20)
        if command ^ 0xFFFFFFFF != magic { throw AdbError.protocolError("magic 校验失败") }
        if length < 0 || length > 4 * 1024 * 1024 { throw AdbError.protocolError("报文长度异常") }
        var payload = Data()
        if length > 0 { payload = try socket.readExact(length) }
        return AdbMessage(command: command, arg0: arg0, arg1: arg1, payload: payload)
    }

    // MARK: 流（service）

    struct Stream {
        let localId: UInt32
        let remoteId: UInt32
    }

    private func nextId() -> UInt32 {
        nextLocalId += 1
        if nextLocalId == 0 { nextLocalId = 2 }
        return nextLocalId
    }

    func openStream(_ service: String) throws -> Stream {
        var payload = Data(service.utf8)
        payload.append(0)
        let id = nextId()
        try sendMessage(AdbMessage(command: AdbCommand.OPEN, arg0: 0, arg1: id, payload: payload))
        while true {
            let msg = try receiveMessage()
            if msg.command == AdbCommand.OKAY && msg.arg1 == id {
                return Stream(localId: id, remoteId: msg.arg0)
            }
            if msg.command == AdbCommand.CLSE && msg.arg1 == id {
                throw AdbError.remote("设备拒绝打开服务：\(service)")
            }
            absorbUnexpected(msg)
        }
    }

    private func closeStream(_ stream: Stream) {
        try? sendMessage(AdbMessage(command: AdbCommand.CLSE, arg0: stream.localId, arg1: stream.remoteId))
    }

    private func absorbUnexpected(_ msg: AdbMessage) {
        if msg.command == AdbCommand.WRTE {
            streamBuffer.append(msg.payload)
        }
    }

    /// 写数据到流：自动按 maxPayload 分片，并等待设备确认窗口
    private func writeStream(_ stream: Stream, data: Data) throws {
        var offset = 0
        while offset < data.count {
            let end = min(offset + maxPayload, data.count)
            let chunk = data.subdata(in: offset..<end)
            try sendMessage(AdbMessage(command: AdbCommand.WRTE,
                                       arg0: stream.remoteId,
                                       arg1: stream.localId,
                                       payload: chunk))
            offset = end
            try waitForOkay(stream)
        }
    }

    private func waitForOkay(_ stream: Stream) throws {
        while true {
            let msg = try receiveMessage()
            if msg.command == AdbCommand.OKAY && msg.arg1 == stream.localId { return }
            if msg.command == AdbCommand.CLSE && msg.arg1 == stream.localId {
                throw AdbError.remote("设备关闭了数据通道")
            }
            if msg.command == AdbCommand.WRTE && msg.arg1 == stream.localId {
                streamBuffer.append(msg.payload)
                try sendMessage(AdbMessage(command: AdbCommand.OKAY,
                                          arg0: msg.arg0, arg1: stream.localId))
            }
        }
    }

    /// 从流中精确读取 count 字节（不足时抛 closed）
    private func readStream(_ stream: Stream, count: Int) throws -> Data {
        while streamBuffer.count < count {
            let msg = try receiveMessage()
            if msg.command == AdbCommand.WRTE && msg.arg1 == stream.localId {
                streamBuffer.append(msg.payload)
                try sendMessage(AdbMessage(command: AdbCommand.OKAY,
                                          arg0: msg.arg0, arg1: stream.localId))
            } else if msg.command == AdbCommand.CLSE && msg.arg1 == stream.localId {
                if streamBuffer.isEmpty { throw AdbError.closed }
                break
            }
        }
        let take = min(count, streamBuffer.count)
        let out = streamBuffer.prefix(take)
        streamBuffer.removeFirst(take)
        return Data(out)
    }

    // MARK: Shell

    /// 执行一条 shell 命令，返回合并输出（stdout + stderr）
    func shell(_ command: String, timeoutSeconds: Int = 120) throws -> String {
        lock.lock(); defer { lock.unlock() }
        socket.setReadTimeout(timeoutSeconds)
        defer { socket.setReadTimeout(15) }
        let stream = try openStream("shell:\(command)")
        streamBuffer.removeAll()
        var out = Data()
        var finished = false
        while !finished {
            do {
                let msg = try receiveMessage()
                if msg.command == AdbCommand.WRTE && msg.arg1 == stream.localId {
                    out.append(msg.payload)
                    try sendMessage(AdbMessage(command: AdbCommand.OKAY,
                                              arg0: msg.arg0, arg1: stream.localId))
                } else if msg.command == AdbCommand.CLSE && msg.arg1 == stream.localId {
                    finished = true
                }
            } catch AdbError.timeout {
                break
            } catch AdbError.closed {
                break
            }
        }
        closeStream(stream)
        return String(decoding: out, as: UTF8.self)
    }

    /// 执行 shell 并返回原始字节（如 screencap 截屏）
    func shellData(_ command: String, timeoutSeconds: Int = 120) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        socket.setReadTimeout(timeoutSeconds)
        defer { socket.setReadTimeout(15) }
        let stream = try openStream("shell:\(command)")
        streamBuffer.removeAll()
        var out = Data()
        var finished = false
        while !finished {
            do {
                let msg = try receiveMessage()
                if msg.command == AdbCommand.WRTE && msg.arg1 == stream.localId {
                    out.append(msg.payload)
                    try sendMessage(AdbMessage(command: AdbCommand.OKAY,
                                              arg0: msg.arg0, arg1: stream.localId))
                } else if msg.command == AdbCommand.CLSE && msg.arg1 == stream.localId {
                    finished = true
                }
            } catch AdbError.timeout {
                break
            } catch AdbError.closed {
                break
            }
        }
        closeStream(stream)
        return out
    }

    // MARK: Sync（文件传输）

    private struct SyncResult {
        let id: String
        let length: Int
    }

    private func readSyncHeader(_ stream: Stream) throws -> SyncResult {
        let head = try readStream(stream, count: 8)
        guard head.count == 8 else { throw AdbError.protocolError("sync 头不完整") }
        let id = String(decoding: head.prefix(4), as: UTF8.self)
        let len = Int(head.readLE(4))
        return SyncResult(id: id, length: len)
    }

    private func syncPackage(_ id: String, payload: Data) -> Data {
        var out = Data()
        out.append(Data(id.utf8))
        out.appendLE(UInt32(payload.count))
        out.append(payload)
        return out
    }

    func push(data: Data, remotePath: String, mode: Int = 420, progress: ((Double) -> Void)? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        socket.setReadTimeout(120)
        defer { socket.setReadTimeout(15) }
        let stream = try openStream("sync:")
        streamBuffer.removeAll()

        let spec = "\(remotePath),\(mode)"
        try writeStream(stream, data: syncPackage("SEND", payload: Data(spec.utf8)))

        var offset = 0
        let chunkSize = 64 * 1024
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            let piece = data.subdata(in: offset..<end)
            try writeStream(stream, data: syncPackage("DATA", payload: piece))
            offset = end
            progress?(Double(offset) / Double(max(1, data.count)))
        }
        var done = Data()
        done.appendLE(UInt32(Int(Date().timeIntervalSince1970)))
        try writeStream(stream, data: syncPackage("DONE", payload: done))

        let result = try readSyncHeader(stream)
        if result.id == "FAIL" {
            let message = try readStream(stream, count: result.length)
            closeStream(stream)
            throw AdbError.remote(String(decoding: message, as: UTF8.self))
        }
        closeStream(stream)
    }

    func pull(remotePath: String, progress: ((Double) -> Void)? = nil) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        socket.setReadTimeout(120)
        defer { socket.setReadTimeout(15) }
        let stream = try openStream("sync:")
        streamBuffer.removeAll()
        try writeStream(stream, data: syncPackage("RECV", payload: Data(remotePath.utf8)))

        var out = Data()
        var expected = 0
        while true {
            let head = try readSyncHeader(stream)
            switch head.id {
            case "DATA":
                expected += head.length
                let chunk = try readStream(stream, count: head.length)
                out.append(chunk)
                if expected > 0 { progress?(Double(out.count) / Double(expected)) }
            case "DONE":
                closeStream(stream)
                return out
            case "FAIL":
                let message = try readStream(stream, count: head.length)
                closeStream(stream)
                throw AdbError.remote(String(decoding: message, as: UTF8.self))
            default:
                closeStream(stream)
                throw AdbError.protocolError("未知 sync 响应 \(head.id)")
            }
        }
    }

    /// 车机上是否存在该路径
    func exists(_ remotePath: String) -> Bool {
        let out = (try? shell("ls -d \(shellEscape(remotePath)) 2>/dev/null")) ?? ""
        return !out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func shellEscape(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
