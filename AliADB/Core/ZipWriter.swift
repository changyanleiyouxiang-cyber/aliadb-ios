import Foundation

/// Minimal ZIP writer (stored entries only). Used to build bootanimation.zip.
enum ZipWriter {

    struct Entry {
        let name: String
        let data: Data
    }

    static func make(_ entries: [Entry]) -> Data {
        var local = Data()
        var central = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = CRC32.compute(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(local.count)

            local.appendLE(UInt32(0x04034b50))
            local.appendLE(UInt16(20))
            local.appendLE(UInt16(0x0800))
            local.appendLE(UInt16(0))
            local.appendLE(UInt16(0))
            local.appendLE(UInt16(0))
            local.appendLE(crc)
            local.appendLE(size)
            local.appendLE(size)
            local.appendLE(UInt16(nameData.count))
            local.appendLE(UInt16(0))
            local.append(nameData)
            local.append(entry.data)

            central.appendLE(UInt32(0x02014b50))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(20))
            central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(crc)
            central.appendLE(size)
            central.appendLE(size)
            central.appendLE(UInt16(nameData.count))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt32(0))
            central.appendLE(offset)
            central.append(nameData)
        }

        var out = local
        out.append(central)
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(entries.count))
        out.appendLE(UInt16(entries.count))
        out.appendLE(UInt32(central.count))
        out.appendLE(UInt32(local.count))
        out.appendLE(UInt16(0))
        return out
    }

    /// Builds a bootanimation.zip from a list of images plus a desc.txt header.
    static func bootAnimation(images: [URL], width: Int = 1080, height: Int = 1920, fps: Int = 12) -> Data? {
        guard !images.isEmpty else { return nil }
        var entries: [Entry] = []
        let desc = "\(width) \(height) \(fps)\np 0 0 part0\n"
        entries.append(Entry(name: "desc.txt", data: Data(desc.utf8)))
        for (index, url) in images.enumerated() {
            guard let data = try? Data(contentsOf: url) else { continue }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            let name = String(format: "part0/%05d.%@", index, ext)
            entries.append(Entry(name: name, data: data))
        }
        if entries.count <= 1 { return nil }
        return make(entries)
    }
}
