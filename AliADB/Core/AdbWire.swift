import Foundation
import Network

enum AdbError: LocalizedError {
    case io(String)
    case timeout(String)
    case protocolError(String)
    case crypto(String)
    case authFailed(String)

    var errorDescription: String? {
        switch self {
        case .io(let m): return m
        case .timeout(let m): return m
        case .protocolError(let m): return m
        case .crypto(let m): return m
        case .authFailed(let m): return m
        }
    }
}

enum AdbCmd {
    static let SYNC: UInt32 = 0x434e5953
    static let CNXN: UInt32 = 0x4e584e43
    static let OPEN: UInt32 = 0x4e45504f
    static let OKAY: UInt32 = 0x59414b4f
    static let CLSE: UInt32 = 0x45534c43
    static let WRTE: UInt32 = 0x45545257
    static let AUTH: UInt32 = 0x48545541
    static let STLS: UInt32 = 0x534c5453
}

enum SyncId {
    static let STAT: UInt32 = 0x53544154
    static let LIST: UInt32 = 0x4c495354
    static let SEND: UInt32 = 0x53454e44
    static let RECV: UInt32 = 0x52454356
    static let DATA: UInt32 = 0x44415441
    static let DONE: UInt32 = 0x444f4e45
    static let OKAY: UInt32 = 0x4f4b4159
    static let FAIL: UInt32 = 0x4641494c
    static let QUIT: UInt32 = 0x51554954
}

extension Data {
    mutating func appendLE(_ v: UInt32) {
        var value = v.littleEndian
        Swift.withUnsafeBytes(of: &value) { self.append(contentsOf: $0) }
    }

    mutating func appendLE(_ v: UInt16) {
        var value = v.littleEndian
        Swift.withUnsafeBytes(of: &value) { self.append(contentsOf: $0) }
    }

    func readLE32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        let start = index(startIndex, offsetBy: offset)
        let end = index(start, offsetBy: 4)
        let slice = self[start..<end]
        var value: UInt32 = 0
        for (i, byte) in slice.enumerated() {
            value |= UInt32(byte) << (8 * UInt32(i))
        }
        return value
    }
}

struct AdbMessage {
    let command: UInt32
    let arg0: UInt32
    let arg1: UInt32
    let payload: Data

    static func encode(command: UInt32, arg0: UInt32, arg1: UInt32, payload: Data) -> Data {
        var out = Data(capacity: payload.count + 24)
        out.appendLE(command)
        out.appendLE(arg0)
        out.appendLE(arg1)
        out.appendLE(UInt32(payload.count))
        out.appendLE(CRC32.compute(payload))
        out.appendLE(command ^ 0xFFFFFFFF)
        out.append(payload)
        return out
    }

    static func decode(header: Data, payload: Data) throws -> AdbMessage {
        let command = header.readLE32(at: 0)
        let arg0 = header.readLE32(at: 4)
        let arg1 = header.readLE32(at: 8)
        let length = header.readLE32(at: 12)
        let magic = header.readLE32(at: 20)
        if command ^ 0xFFFFFFFF != magic {
            throw AdbError.protocolError("bad magic")
        }
        if length > 4 * 1024 * 1024 {
            throw AdbError.protocolError("payload too large")
        }
        return AdbMessage(command: command, arg0: arg0, arg1: arg1, payload: payload)
    }
}

/// Blocking TCP socket built on Network.framework.
final class AdbSocket {

    private var conn: NWConnection?
    private let queue = DispatchQueue(label: "com.ali.adb.socket")
    private let cond = NSCondition()
    private var buffer = Data()
    private var failure: String?
    private var remoteClosed = false

    var isOpen: Bool { conn != nil }

    func connect(host: String, port: UInt16, timeout: TimeInterval) throws {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw AdbError.io("invalid port")
        }
        let c = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
        conn = c

        final class Result { var error: String? }
        let result = Result()
        let sem = DispatchSemaphore(value: 0)
        c.stateUpdateHandler = { state in
            switch state {
            case .ready:
                sem.signal()
            case .failed(let err):
                result.error = "\(err)"
                sem.signal()
            case .cancelled:
                result.error = "cancelled"
                sem.signal()
            default:
                break
            }
        }
        c.start(queue: queue)
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            c.cancel()
            conn = nil
            throw AdbError.timeout("connect timeout")
        }
        if let err = result.error {
            c.cancel()
            conn = nil
            throw AdbError.io("connect failed: \(err)")
        }
        startReceiveLoop()
    }

    private func startReceiveLoop() {
        guard let c = conn else { return }
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            self.cond.lock()
            if let d = data, !d.isEmpty {
                self.buffer.append(d)
            }
            if let e = error {
                self.failure = "\(e)"
            }
            if isComplete {
                self.remoteClosed = true
            }
            self.cond.broadcast()
            self.cond.unlock()
            if error == nil && !isComplete {
                self.startReceiveLoop()
            }
        }
    }

    func send(_ data: Data, timeout: TimeInterval) throws {
        guard let c = conn else { throw AdbError.io("socket closed") }
        final class Result { var error: String? }
        let result = Result()
        let sem = DispatchSemaphore(value: 0)
        c.send(content: data, completion: .contentProcessed { error in
            if let e = error { result.error = "\(e)" }
            sem.signal()
        })
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            throw AdbError.timeout("send timeout")
        }
        if let err = result.error {
            throw AdbError.io("send failed: \(err)")
        }
    }

    func readExact(_ count: Int, timeout: TimeInterval) throws -> Data {
        cond.lock()
        defer { cond.unlock() }
        let deadline = Date().addingTimeInterval(timeout)
        while buffer.count < count {
            if let f = failure {
                throw AdbError.io("socket error: \(f)")
            }
            if remoteClosed && buffer.count < count {
                throw AdbError.io("connection closed by remote")
            }
            if Date() > deadline {
                throw AdbError.timeout("read timeout")
            }
            _ = cond.wait(until: Date().addingTimeInterval(0.05))
        }
        let out = buffer.prefix(count)
        buffer.removeFirst(count)
        return Data(out)
    }

    func close() {
        cond.lock()
        remoteClosed = true
        cond.broadcast()
        cond.unlock()
        conn?.cancel()
        conn = nil
    }
}

/// CRC32 as required by the ADB wire protocol.
enum CRC32 {
    private static let table: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                if c & 1 == 1 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c = c >> 1
                }
            }
            t[i] = c
        }
        return t
    }()

    static func compute(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}
