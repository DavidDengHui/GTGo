import Foundation

enum ZipError: LocalizedError {
    case tooLarge
    case cannotCreate

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return "文件夹过大，无法打包分享。"
        case .cannotCreate:
            return "无法创建分享用的压缩包。"
        }
    }
}

enum ZipWriter {
    private struct CentralEntry {
        var name: Data
        var crc: UInt32
        var compressedSize: UInt64
        var uncompressedSize: UInt64
        var offset: UInt64
        var isDirectory: Bool
        var time: UInt16
        var date: UInt16
        var forceZIP64: Bool
    }

    private enum CRC32 {
        static let table: [UInt32] = (0..<256).map { index in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }

        static func update(_ crc: UInt32, _ data: Data) -> UInt32 {
            var value = crc ^ 0xFFFF_FFFF
            data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                for byte in buffer {
                    value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
                }
            }
            return value ^ 0xFFFF_FFFF
        }
    }

    static func zip(directory root: URL, to destination: URL, forceZIP64: Bool = false) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: destination)
        guard fileManager.createFile(atPath: destination.path, contents: nil) else {
            throw ZipError.cannotCreate
        }
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var offset: UInt64 = 0
        var central: [CentralEntry] = []
        let rootName = root.lastPathComponent

        let now = dosDateTime(Date())
        var rootEntry = CentralEntry(
            name: (rootName + "/").data(using: .utf8) ?? Data(),
            crc: 0,
            compressedSize: 0,
            uncompressedSize: 0,
            offset: 0,
            isDirectory: true,
            time: now.time,
            date: now.date,
            forceZIP64: false
        )
        let rootWritten = try writeLocal(entry: rootEntry, handle: handle)
        rootEntry.offset = offset
        offset += rootWritten
        central.append(rootEntry)

        guard let enumerator = fileManager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            throw ZipError.cannotCreate
        }

        while let item = enumerator.nextObject() as? URL {
            let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])
            if values?.isSymbolicLink == true { continue }
            let isDirectory = values?.isDirectory ?? false

            let suffix = item.path.hasPrefix(root.path) ? String(item.path.dropFirst(root.path.count)) : "/" + item.lastPathComponent
            var entryName = rootName + suffix
            if isDirectory { entryName += "/" }
            guard let nameData = entryName.data(using: .utf8) else { continue }
            let stamp = dosDateTime(values?.contentModificationDate ?? Date())

            if isDirectory {
                var entry = CentralEntry(
                    name: nameData,
                    crc: 0,
                    compressedSize: 0,
                    uncompressedSize: 0,
                    offset: offset,
                    isDirectory: true,
                    time: stamp.time,
                    date: stamp.date,
                    forceZIP64: false
                )
                let written = try writeLocal(entry: entry, handle: handle)
                entry.offset = offset
                offset += written
                central.append(entry)
            } else {
                let fileHandle = try FileHandle(forReadingFrom: item)
                defer { try? fileHandle.close() }
                let fileSize = try fileSize(of: item)
                let needs64 = forceZIP64 || fileSize >= UInt64(UInt32.max)

                var header = Data()
                header.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
                header.appendUInt16(needs64 ? 45 : 20)
                header.appendUInt16(0x0800)
                header.appendUInt16(0)
                header.appendUInt16(stamp.time)
                header.appendUInt16(stamp.date)
                header.appendUInt32(0) // CRC 写入后回填
                if needs64 {
                    header.appendUInt32(UInt32.max)
                    header.appendUInt32(UInt32.max)
                } else {
                    header.appendUInt32(UInt32(fileSize))
                    header.appendUInt32(UInt32(fileSize))
                }
                header.appendUInt16(UInt16(nameData.count))
                if needs64 {
                    header.appendUInt16(20) // ZIP64 extra: id(2)+size(2)+uncompressed(8)+compressed(8)
                } else {
                    header.appendUInt16(0)
                }
                header.append(nameData)
                if needs64 {
                    header.appendUInt16(0x0001)
                    header.appendUInt16(16)
                    header.appendUInt64(fileSize)
                    header.appendUInt64(fileSize)
                }

                let localOffset = offset
                try handle.write(contentsOf: header)

                var crc: UInt32 = 0
                var written: UInt64 = 0
                while let chunk = try fileHandle.read(upToCount: 1 << 20), !chunk.isEmpty {
                    crc = CRC32.update(crc, chunk)
                    try handle.write(contentsOf: chunk)
                    written += UInt64(chunk.count)
                }
                guard written == fileSize else { throw ZipError.cannotCreate }

                try handle.seek(toOffset: localOffset + 14)
                var crcData = Data()
                crcData.appendUInt32(crc)
                try handle.write(contentsOf: crcData)
                try handle.seek(toOffset: localOffset + UInt64(header.count) + written)

                let entry = CentralEntry(
                    name: nameData,
                    crc: crc,
                    compressedSize: written,
                    uncompressedSize: written,
                    offset: localOffset,
                    isDirectory: false,
                    time: stamp.time,
                    date: stamp.date,
                    forceZIP64: forceZIP64
                )
                central.append(entry)
                offset = localOffset + UInt64(header.count) + written
            }
        }

        let centralStart = offset
        for entry in central {
            offset += try writeCentral(entry: entry, handle: handle)
        }
        let centralSize = offset - centralStart

        let needsZIP64End = forceZIP64 || UInt64(central.count) > UInt64(UInt16.max) ||
            centralSize > UInt64(UInt32.max) || centralStart > UInt64(UInt32.max)
        if needsZIP64End {
            let zip64Offset = offset
            var record = Data()
            record.append(contentsOf: [0x50, 0x4B, 0x06, 0x06])
            record.appendUInt64(44) // size of remaining ZIP64 EOCD record
            record.appendUInt16(45)
            record.appendUInt16(45)
            record.appendUInt32(0)
            record.appendUInt32(0)
            record.appendUInt64(UInt64(central.count))
            record.appendUInt64(UInt64(central.count))
            record.appendUInt64(centralSize)
            record.appendUInt64(centralStart)
            try handle.write(contentsOf: record)
            offset += UInt64(record.count)

            var locator = Data()
            locator.append(contentsOf: [0x50, 0x4B, 0x06, 0x07])
            locator.appendUInt32(0)
            locator.appendUInt64(zip64Offset)
            locator.appendUInt32(1)
            try handle.write(contentsOf: locator)
            offset += UInt64(locator.count)
        }

        var end = Data()
        end.append(contentsOf: [0x50, 0x4B, 0x05, 0x06])
        end.appendUInt16(0)
        end.appendUInt16(0)
        let count16 = needsZIP64End ? UInt16.max : UInt16(central.count)
        end.appendUInt16(count16)
        end.appendUInt16(count16)
        end.appendUInt32(needsZIP64End ? UInt32.max : UInt32(centralSize))
        end.appendUInt32(needsZIP64End ? UInt32.max : UInt32(centralStart))
        end.appendUInt16(0)
        try handle.write(contentsOf: end)
    }

    private static func fileSize(of url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.uint64Value ?? 0
    }

    private static func writeLocal(entry: CentralEntry, handle: FileHandle) throws -> UInt64 {
        var data = Data()
        data.append(contentsOf: [0x50, 0x4B, 0x03, 0x04])
        data.appendUInt16(20)
        data.appendUInt16(0x0800)
        data.appendUInt16(0)
        data.appendUInt16(entry.time)
        data.appendUInt16(entry.date)
        data.appendUInt32(entry.crc)
        data.appendUInt32(0)
        data.appendUInt32(0)
        data.appendUInt16(UInt16(entry.name.count))
        data.appendUInt16(0)
        data.append(entry.name)
        try handle.write(contentsOf: data)
        return UInt64(data.count)
    }

    private static func writeCentral(entry: CentralEntry, handle: FileHandle) throws -> UInt64 {
        let needU = entry.forceZIP64 || entry.uncompressedSize >= UInt64(UInt32.max)
        let needC = entry.forceZIP64 || entry.compressedSize >= UInt64(UInt32.max)
        let needO = entry.forceZIP64 || entry.offset >= UInt64(UInt32.max)
        let needsZIP64 = needU || needC || needO
        var extra = Data()
        if needsZIP64 {
            if needU { extra.appendUInt64(entry.uncompressedSize) }
            if needC { extra.appendUInt64(entry.compressedSize) }
            if needO { extra.appendUInt64(entry.offset) }
        }
        var data = Data()
        data.append(contentsOf: [0x50, 0x4B, 0x01, 0x02])
        data.appendUInt16(needsZIP64 ? 45 : 20) // version made by
        data.appendUInt16(needsZIP64 ? 45 : 20) // version needed
        data.appendUInt16(0x0800)
        data.appendUInt16(0)
        data.appendUInt16(entry.time)
        data.appendUInt16(entry.date)
        data.appendUInt32(entry.crc)
        data.appendUInt32(needC ? UInt32.max : UInt32(entry.compressedSize))
        data.appendUInt32(needU ? UInt32.max : UInt32(entry.uncompressedSize))
        data.appendUInt16(UInt16(entry.name.count))
        let extraLen = needsZIP64 ? 4 + extra.count : 0
        data.appendUInt16(UInt16(extraLen))
        data.appendUInt16(0) // comment length
        data.appendUInt16(0) // disk number start
        data.appendUInt16(0) // internal attributes
        data.appendUInt32(entry.isDirectory ? 0x10 : 0)
        data.appendUInt32(needO ? UInt32.max : UInt32(entry.offset))
        data.append(entry.name)
        if needsZIP64 {
            data.appendUInt16(0x0001)
            data.appendUInt16(UInt16(extra.count))
            data.append(extra)
        }
        try handle.write(contentsOf: data)
        return UInt64(data.count)
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, components.year ?? 2000)
        let month = components.month ?? 1
        let day = components.day ?? 1
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let second = components.second ?? 0
        let time = UInt16(((hour & 0x1F) << 11) | ((minute & 0x3F) << 5) | ((second / 2) & 0x1F))
        let dayValue = UInt16((((year - 1980) & 0x7F) << 9) | ((month & 0x0F) << 5) | (day & 0x1F))
        return (time, dayValue)
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }

    mutating func appendUInt64(_ value: UInt64) {
        for index in 0..<8 {
            append(UInt8((value >> (UInt64(index) * 8)) & 0xFF))
        }
    }
}
