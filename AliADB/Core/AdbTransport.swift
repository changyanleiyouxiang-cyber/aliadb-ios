import Foundation
import Darwin

// MARK: - ADB 协议常量
enum AdbCommand {
    static let CNXN: UInt32 = 0x4e584e43   // CNXN
    static let AUTH: UInt32 = 0x48545541   // AUTH
    static let OPEN: UInt32 = 0x4e45504f   // OPEN
    static let OKAY: UInt32 = 0x59414b4f   // OKAY
    static let CLSE: UInt32 = 0x45534c43   // CLSE
    static let WRTE: UInt32 = 0x45545257   // WRTE
}

enum AdbAuthType {
    static let token: UInt32 = 1
    static let signature: UInt32 = 2
    static let publicKey: UInt32 = 3
}

enum AdbError: LocalizedError {
    case socketFailed(String)
    case timeout
    case closed
    case protocolError(String)
    case authRejected
    case remote(String)

    var errorDescription: String? {
        switch self {
        case .socketFailed(let s): return "网络错误：\(s)"
        case .timeout: return "连接超时，请检查车机 IP 与端口"
        case .closed: return "连接已断开"
        case .protocolError(let s): return "协议错误：\(s)"
        case .authRejected: return "设备拒绝了 ADB 授权，请在车机上允许调试"
        case .remote(let s): return "远端失败：\(s)"
        }
    }
}

// MARK: - ADB 报文
struct AdbMessage {
    var command: UInt32
    var arg0: UInt32
    var arg1: UInt32
    var payload: Data

    init(command: UInt32, arg0: UInt32, arg1: UInt32, payload: Data = Data()) {
        self.command = command
        self.arg0 = arg0
        self.arg1 = arg1
        self.payload = payload
    }

    static let headerSize = 24

    func encoded() -> Data {
        var out = Data(capacity: AdbMessage.headerSize + payload.count)
        out.appendLE(command)
        out.appendLE(arg0)
        out.appendLE(arg1)
        out.appendLE(UInt32(payload.count))
        out.appendLE(CRC32.compute(payload))
        out.appendLE(command ^ 0xFFFFFFFF)
        out.append(payload)
        return out
    }

    static func decodeHeader(_ head: Data) throws -> AdbMessage {
        guard head.count >= headerSize else { throw AdbError.protocolError("报文头长度不足") }
        let cmd = head.readLE(0)
        let a0 = head.readLE(4)
        let a1 = head.readLE(8)
        let len = Int(head.readLE(12))
        let magic = head.readLE(20)
        if cmd ^ 0xFFFFFFFF != magic {
            throw AdbError.protocolError("magic 不匹配")
        }
        if len < 0 || len > 1024 * 1024 {
            throw AdbError.protocolError("数据长度异常 \(len)")
        }
        return AdbMessage(command: cmd, arg0: a0, arg1: a1, payload: Data(count: len))
    }
}

extension Data {
    mutating func appendLE(_ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { self.append(contentsOf: $0) }
    }

    mutating func appendLE(_ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { self.append(contentsOf: $0) }
    }

    func readLE(_ offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        let idx = startIndex + offset
        var v: UInt32 = 0
        for i in 0..<4 {
            v |= UInt32(self[idx + i]) << (8 * UInt32(i))
        }
        return v
    }
}

// MARK: - CRC32
enum CRC32 {
    private static let table: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                if c & 1 != 0 { c = 0xEDB88320 ^ (c >> 1) } else { c = c >> 1 }
            }
            t[i] = c
        }
        return t
    }()

    static func compute(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - TCP Socket 封装（阻塞读写，支持超时）
final class AdbSocket {
    private var fd: Int32 = -1
    private let lock = NSLock()

    var isOpen: Bool {
        lock.lock(); defer { lock.unlock() }
        return fd >= 0
    }

    func connect(host: String, port: UInt16, timeoutSeconds: Int = 8) throws {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_STREAM
        hints.ai_protocol = 0
        var result: UnsafeMutablePointer<addrinfo>? = nil
        let rc = getaddrinfo(host, String(port), &hints, &result)
        guard rc == 0, let info = result else {
            throw AdbError.socketFailed("无法解析地址 \(host)")
        }
        defer { freeaddrinfo(result) }

        var lastError = "连接失败"
        var cursor: UnsafeMutablePointer<addrinfo>? = info
        while let addr = cursor {
            let s = socket(addr.pointee.ai_family, addr.pointee.ai_socktype, addr.pointee.ai_protocol)
            if s < 0 {
                cursor = addr.pointee.ai_next
                continue
            }
            var on: Int32 = 1
            setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

            let flags = fcntl(s, F_GETFL, 0)
            _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
            let cr = Darwin.connect(s, addr.pointee.ai_addr, addr.pointee.ai_addrlen)
            if cr == 0 {
                configure(s, timeout: timeoutSeconds)
                closeRaw(-1)
                lock.lock(); fd = s; lock.unlock()
                return
            }
            if errno != EINPROGRESS {
                lastError = String(cString: strerror(errno))
                Darwin.close(s)
                cursor = addr.pointee.ai_next
                continue
            }
            var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
            let sel = poll(&pfd, 1, Int32(timeoutSeconds * 1000))
            if sel > 0 {
                var soError: Int32 = 0
                var len = socklen_t(MemoryLayout<Int32>.size)
                getsockopt(s, SOL_SOCKET, SO_ERROR, &soError, &len)
                if soError == 0 {
                    configure(s, timeout: timeoutSeconds)
                    lock.lock(); fd = s; lock.unlock()
                    return
                }
                lastError = String(cString: strerror(soError))
            } else if sel == 0 {
                lastError = "连接超时"
            } else {
                lastError = String(cString: strerror(errno))
            }
            Darwin.close(s)
            cursor = addr.pointee.ai_next
        }
        throw AdbError.socketFailed(lastError)
    }

    private func configure(_ s: Int32, timeout: Int) {
        let flags = fcntl(s, F_GETFL, 0)
        _ = fcntl(s, F_SETFL, flags & ~O_NONBLOCK)
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private func closeRaw(_ fd: Int32) {
        if fd >= 0 { Darwin.close(fd) }
    }

    func setReadTimeout(_ seconds: Int) {
        lock.lock()
        let s = fd
        lock.unlock()
        guard s >= 0 else { return }
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    func write(_ data: Data) throws {
        lock.lock()
        let s = fd
        lock.unlock()
        guard s >= 0 else { throw AdbError.closed }
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(s, base.advanced(by: sent), raw.count - sent, 0)
                if n <= 0 {
                    if errno == EAGAIN || errno == EWOULDBLOCK { throw AdbError.timeout }
                    throw AdbError.closed
                }
                sent += n
            }
        }
    }

    func readExact(_ count: Int) throws -> Data {
        lock.lock()
        let s = fd
        lock.unlock()
        guard s >= 0 else { throw AdbError.closed }
        var out = Data(capacity: count)
        var buffer = [UInt8](repeating: 0, count: min(max(count, 1), 65536))
        while out.count < count {
            let want = min(buffer.count, count - out.count)
            let r = buffer.withUnsafeMutableBytes { ptr -> Int in
                guard let base = ptr.baseAddress else { return -1 }
                return Darwin.recv(s, base, want, 0)
            }
            if r == 0 { throw AdbError.closed }
            if r < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK { throw AdbError.timeout }
                if errno == EINTR { continue }
                throw AdbError.closed
            }
            out.append(contentsOf: buffer[0..<r])
        }
        return out
    }

    func close() {
        lock.lock()
        let s = fd
        fd = -1
        lock.unlock()
        if s >= 0 { shutdown(s, SHUT_RDWR); Darwin.close(s) }
    }

    /// 端口探测（局域网扫描用），返回耗时毫秒，失败返回 nil
    static func probe(host: String, port: UInt16, timeoutMs: Int32 = 700) -> Int? {
        let start = Date()
        let s = socket(AF_INET, SOCK_STREAM, 0)
        if s < 0 { return nil }
        defer { Darwin.close(s) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if inet_pton(AF_INET, host, &addr.sin_addr) != 1 { return nil }
        let flags = fcntl(s, F_GETFL, 0)
        _ = fcntl(s, F_SETFL, flags | O_NONBLOCK)
        let rc = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(s, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if rc != 0 && errno != EINPROGRESS { return nil }
        var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
        let sel = poll(&pfd, 1, timeoutMs)
        if sel <= 0 { return nil }
        var soError: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(s, SOL_SOCKET, SO_ERROR, &soError, &len)
        if soError != 0 { return nil }
        return Int(Date().timeIntervalSince(start) * 1000)
    }
}
