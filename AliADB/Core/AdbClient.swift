import Foundation

/// A logical ADB stream multiplexed over the single transport connection.
final class AdbStream {
    let localId: UInt32
    var remoteId: UInt32 = 0
    var buffer = Data()
    var opened = false
    var closed = false
    var failure: String?

    init(localId: UInt32) {
        self.localId = localId
    }
}

struct RemoteFile {
    let name: String
    let size: Int
    let mode: UInt32
    let mtime: UInt32

    var isDirectory: Bool { (mode & 0o170000) == 0o040000 }
    var isSymlink: Bool { (mode & 0o170000) == 0o120000 }
}

/// ADB transport: CNXN/AUTH handshake, stream multiplexing, shell and sync.
final class AdbClient {

    private let socket = AdbSocket()
    private let lock = NSCondition()
    private var streams: [UInt32: AdbStream] = [:]
    private var nextLocalId: UInt32 = 1
    private var readerActive = false
    private var readerStopped = false

    private(set) var banner: String = ""
    private(set) var connected = false
    private(set) var maxPayload: Int = 256 * 1024

    // MARK: - Connection

    func connect(host: String, port: UInt16, timeout: TimeInterval = 10) throws {
        try socket.connect(host: host, port: port, timeout: timeout)
        try handshake(timeout: timeout)
        connected = true
        startReader()
    }

    private func handshake(timeout: TimeInterval) throws {
        let features = "host::features=shell_v2,cmd,stat_v2,ls_v2\0"
        let cnxn = AdbMessage.encode(command: AdbCmd.CNXN,
                                     arg0: 0x01000001,
                                     arg1: UInt32(maxPayload),
                                     payload: Data(features.utf8))
        try socket.send(cnxn, timeout: timeout)

        var attempts = 0
        while attempts < 8 {
            attempts += 1
            let msg = try readMessage(timeout: timeout)
            switch msg.command {
            case AdbCmd.CNXN:
                banner = String(decoding: msg.payload, as: UTF8.self)
                if msg.arg1 > 0 && msg.arg1 < 8 * 1024 * 1024 {
                    maxPayload = Int(msg.arg1)
                }
                return
            case AdbCmd.AUTH:
                let kind = msg.arg0
                if kind == 1 {
                    let sig = try AdbKeys.shared.sign(token: msg.payload)
                    try sendMessage(command: AdbCmd.AUTH, arg0: 2, arg1: 0, payload: sig, timeout: timeout)
                } else {
                    var payload = try AdbKeys.shared.publicKeyBlob()
                    payload.append(contentsOf: Array(" ali@ios\0".utf8))
                    try sendMessage(command: AdbCmd.AUTH, arg0: 2, arg1: 0, payload: payload, timeout: timeout)
                }
            case AdbCmd.CLSE:
                throw AdbError.authFailed("device closed the connection during authentication")
            default:
                continue
            }
        }
        throw AdbError.authFailed("authentication loop exceeded limit; please confirm the debug prompt on the head unit")
    }

    func disconnect() {
        lock.lock()
        readerStopped = true
        for (_, s) in streams {
            s.closed = true
            s.failure = "disconnected"
        }
        streams.removeAll()
        lock.broadcast()
        lock.unlock()
        socket.close()
        connected = false
        readerActive = false
    }

    // MARK: - Reader loop

    private func startReader() {
        lock.lock()
        if readerActive {
            lock.unlock()
            return
        }
        readerActive = true
        readerStopped = false
        lock.unlock()

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            while true {
                self.lock.lock()
                let stopped = self.readerStopped
                self.lock.unlock()
                if stopped { break }
                do {
                    let msg = try self.readMessage(timeout: 3600)
                    self.dispatch(msg)
                } catch {
                    self.failAllStreams("\(error.localizedDescription)")
                    break
                }
            }
            self.lock.lock()
            self.readerActive = false
            self.lock.unlock()
        }
    }

    private func failAllStreams(_ reason: String) {
        lock.lock()
        for (_, s) in streams {
            s.closed = true
            s.failure = reason
        }
        connected = false
        lock.broadcast()
        lock.unlock()
    }

    private func dispatch(_ msg: AdbMessage) {
        lock.lock()
        let stream = streams[msg.arg1]
        switch msg.command {
        case AdbCmd.OKAY:
            if let s = stream {
                s.remoteId = msg.arg0
                s.opened = true
            }
            lock.broadcast()
            lock.unlock()
        case AdbCmd.WRTE:
            if let s = stream {
                s.buffer.append(msg.payload)
                let remote = msg.arg0
                let local = msg.arg1
                lock.broadcast()
                lock.unlock()
                try? sendMessage(command: AdbCmd.OKAY, arg0: local, arg1: remote, payload: Data(), timeout: 10)
            } else {
                lock.unlock()
            }
        case AdbCmd.CLSE:
            if let s = stream {
                s.closed = true
            }
            lock.broadcast()
            lock.unlock()
        default:
            lock.unlock()
        }
    }

    private func readMessage(timeout: TimeInterval) throws -> AdbMessage {
        let header = try socket.readExact(24, timeout: timeout)
        let length = Int(header.readLE32(at: 12))
        let payload = length > 0 ? try socket.readExact(length, timeout: timeout) : Data()
        return try AdbMessage.decode(header: header, payload: payload)
    }

    private func sendMessage(command: UInt32, arg0: UInt32, arg1: UInt32, payload: Data, timeout: TimeInterval) throws {
        let data = AdbMessage.encode(command: command, arg0: arg0, arg1: arg1, payload: payload)
        try socket.send(data, timeout: timeout)
    }

    // MARK: - Streams

    func openStream(_ service: String, timeout: TimeInterval = 15) throws -> AdbStream {
        lock.lock()
        let localId = nextLocalId
        nextLocalId += 1
        let stream = AdbStream(localId: localId)
        streams[localId] = stream
        lock.unlock()

        var payload = Data(service.utf8)
        payload.append(0)
        try sendMessage(command: AdbCmd.OPEN, arg0: localId, arg1: 0, payload: payload, timeout: timeout)

        lock.lock()
        let deadline = Date().addingTimeInterval(timeout)
        while !stream.opened && !stream.closed && Date() < deadline {
            _ = lock.wait(until: Date().addingTimeInterval(0.05))
        }
        let ok = stream.opened
        let failure = stream.failure
        lock.unlock()

        if ok { return stream }
        if let f = failure { throw AdbError.io(f) }
        throw AdbError.io("open stream timeout: \(service)")
    }

    func write(_ stream: AdbStream, data: Data, timeout: TimeInterval = 20) throws {
        var offset = 0
        let step = min(maxPayload, 64 * 1024)
        while offset < data.count {
            let end = min(offset + step, data.count)
            let chunk = data.subdata(in: offset..<end)
            lock.lock()
            let remote = stream.remoteId
            lock.unlock()
            try sendMessage(command: AdbCmd.WRTE, arg0: stream.localId, arg1: remote, payload: chunk, timeout: timeout)
            offset = end
            Thread.sleep(forTimeInterval: 0.005)
        }
    }

    func read(_ stream: AdbStream, count: Int, timeout: TimeInterval = 20) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while stream.buffer.count < count {
            if let f = stream.failure, stream.buffer.count < count {
                throw AdbError.io(f)
            }
            if stream.closed && stream.buffer.count < count {
                throw AdbError.io("stream closed")
            }
            if Date() > deadline {
                throw AdbError.timeout("stream read timeout")
            }
            _ = lock.wait(until: Date().addingTimeInterval(0.05))
        }
        let out = stream.buffer.prefix(count)
        stream.buffer.removeFirst(count)
        return Data(out)
    }

    func readRest(_ stream: AdbStream, timeout: TimeInterval = 30) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if stream.closed {
                let out = stream.buffer
                stream.buffer.removeAll()
                return out
            }
            if let f = stream.failure, stream.buffer.isEmpty {
                throw AdbError.io(f)
            }
            if Date() > deadline {
                let out = stream.buffer
                stream.buffer.removeAll()
                return out
            }
            _ = lock.wait(until: Date().addingTimeInterval(0.05))
        }
    }

    func closeStream(_ stream: AdbStream, timeout: TimeInterval = 5) {
        lock.lock()
        let remote = stream.remoteId
        streams.removeValue(forKey: stream.localId)
        lock.unlock()
        try? sendMessage(command: AdbCmd.CLSE, arg0: stream.localId, arg1: remote, payload: Data(), timeout: timeout)
    }

    // MARK: - Shell

    func shell(_ command: String, timeout: TimeInterval = 30) throws -> String {
        let stream = try openStream("shell:" + command)
        defer { closeStream(stream) }
        let data = try readRest(stream, timeout: timeout)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Sync protocol

    private struct SyncChannel {
        let stream: AdbStream
    }

    private func openSync() throws -> SyncChannel {
        SyncChannel(stream: try openStream("sync:"))
    }

    func listDirectory(_ path: String) throws -> [RemoteFile] {
        let ch = try openSync()
        defer { closeStream(ch.stream) }
        var request = Data()
        request.appendLE(SyncId.LIST)
        request.append(contentsOf: Array(path.utf8))
        request.append(0)
        try write(ch.stream, data: request)

        var files: [RemoteFile] = []
        while true {
            let head = try read(ch.stream, count: 4)
            let id = head.readLE32(at: 0)
            if id == SyncId.DONE { break }
            if id == SyncId.FAIL {
                let len = try read(ch.stream, count: 4).readLE32(at: 0)
                _ = len
                break
            }
            let meta = try read(ch.stream, count: 16)
            if id == SyncId.OKAY { break }
            guard id == SyncId.STAT || id == SyncId.LIST || id > 0 else { break }
            let mode = meta.readLE32(at: 0)
            let size = Int(meta.readLE32(at: 4))
            let mtime = meta.readLE32(at: 8)
            let nameLen = Int(meta.readLE32(at: 12))
            if nameLen <= 0 || nameLen > 4096 { break }
            let nameData = try read(ch.stream, count: nameLen)
            let name = String(decoding: nameData, as: UTF8.self)
            files.append(RemoteFile(name: name, size: size, mode: mode, mtime: mtime))
        }
        return files
    }

    func upload(localURL: URL, remotePath: String) throws {
        let data = try Data(contentsOf: localURL)
        try upload(data: data, remotePath: remotePath)
    }

    func upload(data: Data, remotePath: String) throws {
        let ch = try openSync()
        defer { closeStream(ch.stream) }
        var request = Data()
        request.appendLE(SyncId.SEND)
        request.append(contentsOf: Array((remotePath + ",33188").utf8))
        request.append(0)
        try write(ch.stream, data: request)

        var offset = 0
        let chunkSize = 64 * 1024
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            var header = Data()
            header.appendLE(SyncId.DATA)
            header.appendLE(UInt32(end - offset))
            var payload = header
            payload.append(data.subdata(in: offset..<end))
            try write(ch.stream, data: payload)
            offset = end
        }
        var done = Data()
        done.appendLE(SyncId.DONE)
        done.appendLE(UInt32(0))
        try write(ch.stream, data: done)

        let reply = try read(ch.stream, count: 8)
        let replyId = reply.readLE32(at: 0)
        if replyId != SyncId.OKAY {
            throw AdbError.io("upload failed (sync reply \(replyId))")
        }
    }

    func download(remotePath: String) throws -> Data {
        let ch = try openSync()
        defer { closeStream(ch.stream) }
        var request = Data()
        request.appendLE(SyncId.RECV)
        request.append(contentsOf: Array(remotePath.utf8))
        request.append(0)
        try write(ch.stream, data: request)

        var out = Data()
        while true {
            let head = try read(ch.stream, count: 8)
            let id = head.readLE32(at: 0)
            let len = Int(head.readLE32(at: 4))
            if id == SyncId.DATA {
                if len > 0 {
                    let chunk = try read(ch.stream, count: len)
                    out.append(chunk)
                }
            } else if id == SyncId.DONE {
                break
            } else if id == SyncId.FAIL {
                throw AdbError.io("remote file not found: \(remotePath)")
            } else {
                break
            }
        }
        return out
    }
}
