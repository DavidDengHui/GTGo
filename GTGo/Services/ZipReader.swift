import Compression
import Darwin
import Foundation

/// 纯 Swift 的 ZIP 读取（中央目录解析 + 存储/Deflate 解压）。
/// 支持 ZIP64、流式解压到文件；拒绝加密条目与路径穿越。
enum ZipReader {
    struct Entry {
        let name: String
        let isDirectory: Bool
        let method: UInt16
        let flags: UInt16
        let crc32: UInt32
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64
        let unixMode: UInt16?
    }

    enum ZipError: LocalizedError {
        case invalidArchive
        case entryCorrupted(String)
        case encryptedEntry(String)
        case unsafeName(String)
        case decompressionFailed(String)

        var errorDescription: String? {
            switch self {
            case .invalidArchive: return "不是有效的 ZIP 文件"
            case .entryCorrupted(let name): return "条目损坏：\(name)"
            case .encryptedEntry(let name): return "不支持加密条目：\(name)"
            case .unsafeName(let name): return "条目路径不安全：\(name)"
            case .decompressionFailed(let name): return "解压失败：\(name)"
            }
        }
    }

    private static func read16(_ data: Data, _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return UInt16(data[base]) | (UInt16(data[base + 1]) << 8)
    }

    private static func read32(_ data: Data, _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return UInt32(data[base]) |
            (UInt32(data[base + 1]) << 8) |
            (UInt32(data[base + 2]) << 16) |
            (UInt32(data[base + 3]) << 24)
    }

    private static func read64(_ data: Data, _ offset: Int) -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else { return 0 }
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(data[data.startIndex + offset + index]) << (UInt64(index) * 8)
        }
        return value
    }

    private static func toInt(_ value: UInt64, limit: Int) throws -> Int {
        guard value <= UInt64(Int.max), Int(value) <= limit else { throw ZipError.invalidArchive }
        return Int(value)
    }

    static func entries(in data: Data) throws -> [Entry] {
        guard let eocd = findEOCD(data) else { throw ZipError.invalidArchive }
        var entryCount = UInt64(read16(data, eocd + 10))
        var cdSize = UInt64(read32(data, eocd + 12))
        var cdOffset = UInt64(read32(data, eocd + 16))

        // ZIP64 EOCD locator 紧邻 EOCD 前 20 字节。
        let locatorOffset = eocd - 20
        if locatorOffset >= 0, read32(data, locatorOffset) == 0x0706_4B50 {
            let zip64Offset = read64(data, locatorOffset + 8)
            let zip64Pos = try toInt(zip64Offset, limit: data.count)
            guard zip64Pos + 56 <= data.count, read32(data, zip64Pos) == 0x0606_4B50 else {
                throw ZipError.invalidArchive
            }
            entryCount = read64(data, zip64Pos + 32)
            cdSize = read64(data, zip64Pos + 40)
            cdOffset = read64(data, zip64Pos + 48)
        } else if entryCount == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF {
            throw ZipError.invalidArchive
        }

        let cdPos = try toInt(cdOffset, limit: data.count)
        let cdLength = try toInt(cdSize, limit: data.count - cdPos)
        var cursor = cdPos
        let cdEnd = cdPos + cdLength
        var result: [Entry] = []
        var index: UInt64 = 0
        while index < entryCount {
            guard cursor + 46 <= cdEnd, read32(data, cursor) == 0x0201_4B50 else {
                throw ZipError.invalidArchive
            }
            let versionMadeBy = read16(data, cursor + 4)
            let flags = read16(data, cursor + 8)
            let method = read16(data, cursor + 10)
            let crc = read32(data, cursor + 16)
            let compressed32 = read32(data, cursor + 20)
            let uncompressed32 = read32(data, cursor + 24)
            let nameLen = Int(read16(data, cursor + 28))
            let extraLen = Int(read16(data, cursor + 30))
            let commentLen = Int(read16(data, cursor + 32))
            let diskStart = read16(data, cursor + 34)
            let externalAttrs = read32(data, cursor + 38)
            let offset32 = read32(data, cursor + 42)
            guard cursor + 46 + nameLen + extraLen + commentLen <= data.count else {
                throw ZipError.invalidArchive
            }
            let nameStart = cursor + 46
            let nameData = data.subdata(in: (data.startIndex + nameStart)..<(data.startIndex + nameStart + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)

            var compressed = UInt64(compressed32)
            var uncompressed = UInt64(uncompressed32)
            var localOffset = UInt64(offset32)
            let extraStart = nameStart + nameLen
            let extraEnd = extraStart + extraLen
            if extraStart <= extraEnd, extraEnd <= data.count {
                var extraCursor = extraStart
                while extraCursor + 4 <= extraEnd {
                    let headerID = read16(data, extraCursor)
                    let fieldSize = Int(read16(data, extraCursor + 2))
                    let fieldStart = extraCursor + 4
                    let fieldEnd = fieldStart + fieldSize
                    guard fieldEnd <= extraEnd else { break }
                    if headerID == 0x0001 {
                        var p = fieldStart
                        if uncompressed32 == 0xFFFFFFFF, p + 8 <= fieldEnd {
                            uncompressed = read64(data, p); p += 8
                        }
                        if compressed32 == 0xFFFFFFFF, p + 8 <= fieldEnd {
                            compressed = read64(data, p); p += 8
                        }
                        if offset32 == 0xFFFFFFFF, p + 8 <= fieldEnd {
                            localOffset = read64(data, p); p += 8
                        }
                        if diskStart == 0xFFFF, p + 4 <= fieldEnd {
                            p += 4
                        }
                        break
                    }
                    extraCursor = fieldEnd
                }
            }
            let mode: UInt16? = (versionMadeBy >> 8) == 3 ? UInt16((externalAttrs >> 16) & 0xFFFF) : nil
            result.append(Entry(
                name: name,
                isDirectory: name.hasSuffix("/"),
                method: method,
                flags: flags,
                crc32: crc,
                compressedSize: compressed,
                uncompressedSize: uncompressed,
                localHeaderOffset: localOffset,
                unixMode: mode
            ))
            cursor += 46 + nameLen + extraLen + commentLen
            index += 1
        }
        return result
    }

    /// 解压全部条目到 destination（调用方负责沙箱访问与清理）。
    static func extract(data: Data, entries: [Entry], to destination: URL) throws {
        let fm = FileManager.default
        let base = destination.standardizedFileURL.path
        for entry in entries {
            let safeComponents = entry.name
                .split(separator: "/", omittingEmptySubsequences: true)
                .filter { $0 != ".." && $0 != "." }
                .map(String.init)
            guard !safeComponents.isEmpty else { throw ZipError.unsafeName(entry.name) }
            if entry.name.hasPrefix("/") || entry.name.hasPrefix("\\") || entry.name.contains("\\") {
                throw ZipError.unsafeName(entry.name)
            }
            if entry.flags & 0x1 != 0 { throw ZipError.encryptedEntry(entry.name) }
            var target = destination
            for component in safeComponents {
                target.appendPathComponent(component)
            }
            guard target.standardizedFileURL.path.hasPrefix(base + "/") else {
                throw ZipError.unsafeName(entry.name)
            }
            if entry.isDirectory {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try extractFile(data: data, entry: entry, to: target)
            if let mode = entry.unixMode {
                let perms = mode & 0o777
                if perms != 0 {
                    try? fm.setAttributes([.posixPermissions: NSNumber(value: perms)], ofItemAtPath: target.path)
                }
            }
        }
    }

    private static func extractFile(data: Data, entry: Entry, to target: URL) throws {
        let localOffset = try toInt(entry.localHeaderOffset, limit: data.count)
        guard localOffset + 30 <= data.count, read32(data, localOffset) == 0x0403_4B50 else {
            throw ZipError.entryCorrupted(entry.name)
        }
        let nameLen = Int(read16(data, localOffset + 26))
        let extraLen = Int(read16(data, localOffset + 28))
        let dataStart = localOffset + 30 + nameLen + extraLen
        let compressedSize = try toInt(entry.compressedSize, limit: data.count)
        guard dataStart >= 0, dataStart + compressedSize <= data.count else {
            throw ZipError.entryCorrupted(entry.name)
        }
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw ZipError.entryCorrupted(entry.name)
        }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }

        switch entry.method {
        case 0:
            var offset = dataStart
            var remaining = compressedSize
            var written: UInt64 = 0
            while remaining > 0 {
                let length = min(remaining, 1 << 20)
                let startIndex = data.index(data.startIndex, offsetBy: offset)
                let endIndex = data.index(startIndex, offsetBy: length)
                try output.write(contentsOf: data[startIndex..<endIndex])
                offset += length
                remaining -= length
                written += UInt64(length)
            }
            guard written == entry.uncompressedSize else {
                throw ZipError.entryCorrupted(entry.name)
            }
        case 8:
            try inflateStream(data: data, start: dataStart, compressedSize: compressedSize,
                              expectedSize: entry.uncompressedSize, output: output, name: entry.name)
        default:
            throw ZipError.entryCorrupted(entry.name)
        }
    }

    private static func inflateStream(data: Data, start: Int, compressedSize: Int,
                                      expectedSize: UInt64, output: FileHandle, name: String) throws {
        let inCapacity = 1 << 20
        let outCapacity = 1 << 20
        let inBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: inCapacity)
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: outCapacity)
        defer {
            inBuffer.deallocate()
            outBuffer.deallocate()
        }
        var stream = compression_stream(dst_ptr: outBuffer, dst_size: 0, src_ptr: inBuffer, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.decompressionFailed(name)
        }
        defer { compression_stream_destroy(&stream) }

        var remaining = compressedSize
        var readOffset = start
        var producedTotal: UInt64 = 0
        while true {
            if stream.src_size == 0 && remaining > 0 {
                let chunk = min(remaining, inCapacity)
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    memcpy(inBuffer, base.advanced(by: readOffset), chunk)
                }
                readOffset += chunk
                remaining -= chunk
                stream.src_ptr = UnsafePointer(inBuffer)
                stream.src_size = chunk
            }
            stream.dst_ptr = outBuffer
            stream.dst_size = outCapacity
            let flags = remaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            let status = compression_stream_process(&stream, flags)
            let produced = outCapacity - stream.dst_size
            if produced > 0 {
                try output.write(contentsOf: Data(bytes: outBuffer, count: produced))
                producedTotal += UInt64(produced)
                if producedTotal > expectedSize + 1 {
                    throw ZipError.decompressionFailed(name)
                }
            }
            if status == COMPRESSION_STATUS_END { break }
            if status == COMPRESSION_STATUS_ERROR { throw ZipError.decompressionFailed(name) }
            if status == COMPRESSION_STATUS_OK, produced == 0, remaining == 0, stream.src_size == 0 {
                throw ZipError.decompressionFailed(name)
            }
        }
        guard producedTotal == expectedSize else {
            throw ZipError.decompressionFailed(name)
        }
    }

    private static func findEOCD(_ data: Data) -> Int? {
        let signature: UInt32 = 0x0605_4B50
        let count = data.count
        guard count >= 22 else { return nil }
        let lowerBound = max(0, count - 22 - 0xFFFF)
        var index = count - 22
        while index >= lowerBound {
            if read32(data, index) == signature { return index }
            index -= 1
        }
        return nil
    }
}
