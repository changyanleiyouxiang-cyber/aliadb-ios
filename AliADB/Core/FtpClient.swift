import Foundation

/// FTP 目录项
struct FtpEntry: Identifiable {
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64
    var id: String { path }
}

enum FtpError: LocalizedError {
    case notConnected
    case badReply(String)
    case dataChannelFailed

    var errorDescription: String? {
        switch self {
        case .notConnected: return "FTP 未连接"
        case .badReply(let text): return "FTP 响应异常：\(text)"
        case .dataChannelFailed: return "FTP 数据连接失败"
        }
    }
}

/// 轻量 FTP 客户端，供“FTP 客户端”页使用
final class FtpClient {
    private var input: InputStream?
    private var output: OutputStream?
    private var host = ""
    private var port: UInt16 = 21
    private let timeout: TimeInterval = 12

    var currentDirectory = "/"
    var isConnected: Bool { input != nil && output != nil }

    // MARK: - 连接

    func connect(host: String, port: UInt16 = 21, user: String = "anonymous", password: String = "anonymous") throws {
        disconnect()
        self.host = host
        self.port = port

        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, host as CFString, UInt32(port), &readStream, &writeStream)
        guard let rf = readStream?.takeRetainedValue(), let wf = writeStream?.takeRetainedValue() else {
            throw FtpError.dataChannelFailed
        }
        let inStream = rf as InputStream
        let outStream = wf as OutputStream
        inStream.open()
        outStream.open()

        var waited = 0.0
        while outStream.streamStatus != .open && waited < timeout {
            Thread.sleep(forTimeInterval: 0.1)
            waited += 0.1
        }
        guard outStream.streamStatus == .open else { throw FtpError.dataChannelFailed }

        input = inStream
        output = outStream

        _ = try readReply(expecting: 220)
        _ = try command("USER \(user)", expecting: nil)
        _ = try command("PASS \(password)", expecting: nil)
        _ = try command("TYPE I", expecting: 200)
        currentDirectory = "/"
    }

    func disconnect() {
        input?.close()
        output?.close()
        input = nil
        output = nil
    }

    // MARK: - 控制通道

    private func sendLine(_ line: String) throws {
        guard let output = output else { throw FtpError.notConnected }
        let data = Array((line + "\r\n").utf8)
        var offset = 0
        while offset < data.count {
            let written = data[offset...].withUnsafeBufferPointer { buffer in
                output.write(buffer.baseAddress!, maxLength: buffer.count)
            }
            if written <= 0 { throw FtpError.notConnected }
            offset += written
        }
    }

    private func readLine() throws -> String {
        guard let input = input else { throw FtpError.notConnected }
        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 1)
        while true {
            let read = input.read(&buffer, maxLength: 1)
            if read <= 0 { break }
            if buffer[0] == 0x0A { break }
            if buffer[0] != 0x0D { bytes.append(buffer[0]) }
            if bytes.count > 8192 { break }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// 读取（可能多行的）响应，返回整段文本
    private func readReply(expecting: Int?) throws -> String {
        var lines: [String] = []
        var code = 0
        while true {
            let line = try readLine()
            if line.isEmpty { break }
            lines.append(line)
            if line.count >= 3, let c = Int(line.prefix(3)) {
                code = c
                // "ddd " 表示最后一行
                let idx = line.index(line.startIndex, offsetBy: 3)
                if line.count > 3, line[idx] == " " { break }
                if line.count == 3 { break }
            }
        }
        let text = lines.joined(separator: "\n")
        if let expect = expecting, code != expect {
            throw FtpError.badReply(text)
        }
        return text
    }

    @discardableResult
    private func command(_ line: String, expecting: Int?) throws -> String {
        try sendLine(line)
        return try readReply(expecting: expecting)
    }

    // MARK: - 数据通道

    private func openPassiveData() throws -> (InputStream, OutputStream) {
        let reply = try command("PASV", expecting: 227)
        // 227 Entering Passive Mode (h1,h2,h3,h4,p1,p2)
        guard let open = reply.firstIndex(of: "("), let close = reply.firstIndex(of: ")"), open < close else {
            throw FtpError.badReply(reply)
        }
        let inside = reply[reply.index(after: open)..<close]
        let parts = inside.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 6 else { throw FtpError.badReply(reply) }
        var dataHost = "\(parts[0]).\(parts[1]).\(parts[2]).\(parts[3])"
        // 部分服务端返回 0.0.0.0，使用控制连接地址
        if dataHost == "0.0.0.0" { dataHost = host }
        let dataPort = UInt16(parts[4] * 256 + parts[5])

        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(nil, dataHost as CFString, UInt32(dataPort), &readStream, &writeStream)
        guard let rf = readStream?.takeRetainedValue(), let wf = writeStream?.takeRetainedValue() else {
            throw FtpError.dataChannelFailed
        }
        let inStream = rf as InputStream
        let outStream = wf as OutputStream
        inStream.open()
        outStream.open()
        return (inStream, outStream)
    }

    private func readAll(_ stream: InputStream) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while stream.hasBytesAvailable || stream.streamStatus == .open {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    // MARK: - 业务操作

    func changeDirectory(_ path: String) throws {
        _ = try command("CWD \(path)", expecting: 250)
        currentDirectory = path.hasPrefix("/") ? path : join(currentDirectory, path)
    }

    func list(_ path: String) throws -> [FtpEntry] {
        let (dataIn, dataOut) = try openPassiveData()
        defer { dataIn.close(); dataOut.close() }
        _ = try command("LIST \(path)", expecting: nil)
        let raw = readAll(dataIn)
        _ = try readReply(expecting: nil)
        let text = String(decoding: raw, as: UTF8.self)
        return parseList(text, basePath: path)
    }

    private func parseList(_ text: String, basePath: String) -> [FtpEntry] {
        var result: [FtpEntry] = []
        let df = DateFormatter()
        df.dateFormat = "MMM d HH:mm"
        df.locale = Locale(identifier: "en_US_POSIX")

        for line in text.split(separator: "\n") {
            let raw = String(line).trimmingCharacters(in: .whitespaces)
            if raw.isEmpty { continue }
            // 常见 Unix 格式：drwxr-xr-x 2 root root 4096 Jan 1 12:00 name
            let tokens = raw.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard tokens.count >= 9 else { continue }
            let perm = tokens[0]
            if perm.count < 10 { continue }
            let isDir = perm.hasPrefix("d")
            let size = Int64(tokens[4]) ?? 0
            let name = tokens[8...].joined(separator: " ")
            if name == "." || name == ".." { continue }
            let full = basePath == "/" ? "/\(name)" : "\(basePath)/\(name)"
            result.append(FtpEntry(name: name, path: full, isDirectory: isDir, size: size))
        }
        result.sort { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return result
    }

    func download(_ path: String) throws -> Data {
        let (dataIn, dataOut) = try openPassiveData()
        defer { dataIn.close(); dataOut.close() }
        _ = try command("RETR \(path)", expecting: nil)
        let data = readAll(dataIn)
        _ = try readReply(expecting: nil)
        return data
    }

    func upload(_ data: Data, to path: String) throws {
        let (dataIn, dataOut) = try openPassiveData()
        defer { dataIn.close(); dataOut.close() }
        _ = try command("STOR \(path)", expecting: nil)
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBufferPointer { buffer in
                dataOut.write(buffer.baseAddress!, maxLength: buffer.count)
            }
            if written <= 0 { break }
            offset += written
        }
        dataOut.close()
        _ = try readReply(expecting: nil)
    }

    func makeDirectory(_ path: String) throws {
        _ = try command("MKD \(path)", expecting: nil)
    }

    func delete(_ path: String) throws {
        _ = try command("DELE \(path)", expecting: nil)
    }

    func removeDirectory(_ path: String) throws {
        _ = try command("RMD \(path)", expecting: nil)
    }

    func rename(_ from: String, to: String) throws {
        _ = try command("RNFR \(from)", expecting: nil)
        _ = try command("RNTO \(to)", expecting: nil)
    }

    private func join(_ base: String, _ name: String) -> String {
        if base.hasSuffix("/") { return base + name }
        return base + "/" + name
    }
}
