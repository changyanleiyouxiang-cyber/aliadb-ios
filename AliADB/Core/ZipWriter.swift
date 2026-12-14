import Foundation

/// 极简 ZIP 打包器（store 模式，不压缩）
/// 用于生成 Android bootanimation.zip，格式为车机可识别的 stored 包
enum ZipWriter {
    struct Entry {
        let name: String
        let data: Data
    }

    static func make(entries: [Entry]) -> Data {
        var output = Data()
        var central = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = CRC32.compute(entry.data)
            let size = UInt32(entry.data.count)
            let offset = UInt32(output.count)

            // local file header
            output.appendLE(0x04034b50)
            output.appendLE(UInt16(20))          // version needed
            output.appendLE(UInt16(0x0800))      // flag: UTF-8
            output.appendLE(UInt16(0))           // method: store
            output.appendLE(UInt16(0))           // time
            output.appendLE(UInt16(0))           // date
            output.appendLE(crc)
            output.appendLE(size)                // compressed
            output.appendLE(size)                // uncompressed
            output.appendLE(UInt16(nameData.count))
            output.appendLE(UInt16(0))           // extra length
            output.append(nameData)
            output.append(entry.data)

            // central directory record
            central.appendLE(0x02014b50)
            central.appendLE(UInt16(20))         // version made by
            central.appendLE(UInt16(20))         // version needed
            central.appendLE(UInt16(0x0800))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(UInt16(0))
            central.appendLE(crc)
            central.appendLE(size)
            central.appendLE(size)
            central.appendLE(UInt16(nameData.count))
            central.appendLE(UInt16(0))          // extra
            central.appendLE(UInt16(0))          // comment
            central.appendLE(UInt16(0))          // disk
            central.appendLE(UInt16(0))          // internal attr
            central.appendLE(UInt32(0))          // external attr
            central.appendLE(offset)
            central.append(nameData)
        }

        let centralOffset = UInt32(output.count)
        output.append(central)
        output.appendLE(0x06054b50)
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt32(central.count))
        output.appendLE(centralOffset)
        output.appendLE(UInt16(0))
        return output
    }
}
