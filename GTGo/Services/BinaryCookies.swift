import Foundation

/// One cookie parsed from Apple's `Cookies.binarycookies` format.
struct BinaryCookie: Sendable {
    let domain: String
    let name: String
    let value: String
    let path: String
    let expires: Date?
}

/// Minimal, bounds-checked parser for WKWebView / NSHTTPCookieStorage
/// `binarycookies` files. Only reads the fields needed to re-import cookies.
enum BinaryCookieParser {
    private static func be32(_ bytes: [UInt8], _ offset: Int) -> Int? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16)
            | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
    }

    private static func le32(_ bytes: [UInt8], _ offset: Int) -> Int? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            | (Int(bytes[offset + 2]) << 16) | (Int(bytes[offset + 3]) << 24)
    }

    private static func leDouble(_ bytes: [UInt8], _ offset: Int) -> Double? {
        guard offset >= 0, offset + 8 <= bytes.count else { return nil }
        var value: UInt64 = 0
        for i in 0..<8 { value |= UInt64(bytes[offset + i]) << UInt64(8 * i) }
        return Double(bitPattern: value)
    }

    private static func string(in record: [UInt8], at offset: Int) -> String? {
        guard offset >= 0, offset < record.count else { return nil }
        var end = offset
        while end < record.count && record[end] != 0 { end += 1 }
        guard end > offset else { return "" }
        return String(bytes: record[offset..<end], encoding: .utf8)
    }

    static func parse(data: Data) -> [BinaryCookie] {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return [] }
        guard bytes[0] == 0x63, bytes[1] == 0x6f, bytes[2] == 0x6f, bytes[3] == 0x6b else { return [] }
        guard let pageCount = be32(bytes, 4), pageCount > 0, pageCount < 1024 else { return [] }

        var pageSizes: [Int] = []
        var cursor = 8
        for _ in 0..<pageCount {
            guard let size = be32(bytes, cursor), size > 8 else { return [] }
            pageSizes.append(size)
            cursor += 4
        }

        var result: [BinaryCookie] = []
        for pageSize in pageSizes {
            guard cursor + pageSize <= bytes.count else { break }
            let page = Array(bytes[cursor..<(cursor + pageSize)])
            cursor += pageSize
            guard let count = le32(page, 4), count > 0, count < 4096, 8 + count * 4 <= page.count else { continue }

            for i in 0..<count {
                guard let recordOffset = le32(page, 8 + i * 4),
                      recordOffset >= 0, recordOffset + 56 <= page.count else { continue }
                let record = Array(page[recordOffset..<page.count])
                guard let urlOffset = le32(record, 16),
                      let nameOffset = le32(record, 20),
                      let pathOffset = le32(record, 24),
                      let valueOffset = le32(record, 28),
                      let domain = string(in: record, at: urlOffset),
                      let name = string(in: record, at: nameOffset),
                      let path = string(in: record, at: pathOffset),
                      let value = string(in: record, at: valueOffset),
                      !domain.isEmpty, !name.isEmpty else { continue }

                var expires: Date?
                if let raw = leDouble(record, 40), raw > 0 {
                    // binarycookies stores CFAbsoluteTime (seconds since 2001-01-01).
                    let date = raw > 1_000_000_000
                        ? Date(timeIntervalSince1970: raw)
                        : Date(timeIntervalSinceReferenceDate: raw)
                    if date.timeIntervalSinceNow > -86400 { expires = date }
                }
                result.append(BinaryCookie(domain: domain, name: name, value: value,
                                           path: path.isEmpty ? "/" : path, expires: expires))
            }
        }
        return result
    }
}
