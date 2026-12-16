import Foundation
import zlib

enum GeoIPData {
    static let source = "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs"

    // The upstream country SRS contains one non-inverted destination IP set.
    // These constants describe the stable version 1 wire format used by that dataset.
    private static let header: [UInt8] = [0x53, 0x52, 0x53, 1]
    private static let ipRule: [UInt8] = [1, 0, 6, 1]
    private static let endOfRule: [UInt8] = [255, 0]
    private static let maxSize = 4 * 1024 * 1024

    private struct IPRange {
        let first: [UInt8]
        let last: [UInt8]
    }

    static func complement(of source: Data) throws -> Data {
        let ranges = try read(source)
        let reversed = try [4, 16].flatMap { width in
            try complement(of: ranges.filter { $0.first.count == width }, width: width)
        }
        return try write(reversed)
    }

    private static func read(_ data: Data) throws -> [IPRange] {
        guard data.starts(with: header) else { throw ProductError.invalidRuleSet }
        let input = Data(data.dropFirst(header.count))
        var decoded = [UInt8](repeating: 0, count: maxSize)
        var length = uLongf(maxSize)
        let status = input.withUnsafeBytes { input in
            uncompress(&decoded, &length, input.bindMemory(to: UInt8.self).baseAddress, uLong(input.count))
        }
        guard status == Z_OK, length >= 14, decoded.starts(with: ipRule) else {
            throw ProductError.invalidRuleSet
        }
        let count = decoded[4..<12].reduce(0 as UInt64) { ($0 << 8) | UInt64($1) }
        guard count > 0, count <= (length - 14) / 10 else { throw ProductError.invalidRuleSet }

        var offset = 12
        func address() throws -> [UInt8] {
            guard offset < length else { throw ProductError.invalidRuleSet }
            let width = Int(decoded[offset])
            offset += 1
            guard width == 4 || width == 16, offset + width <= length else {
                throw ProductError.invalidRuleSet
            }
            defer { offset += width }
            return Array(decoded[offset..<(offset + width)])
        }

        var ranges: [IPRange] = []
        for _ in 0..<count {
            let first = try address()
            let last = try address()
            guard first.count == last.count, !last.lexicographicallyPrecedes(first) else {
                throw ProductError.invalidRuleSet
            }
            ranges.append(IPRange(first: first, last: last))
        }
        guard Int(length) - offset == 2, decoded[offset..<Int(length)].elementsEqual(endOfRule) else {
            throw ProductError.invalidRuleSet
        }
        return ranges
    }

    private static func complement(of ranges: [IPRange], width: Int) throws -> [IPRange] {
        guard !ranges.isEmpty else { throw ProductError.invalidRuleSet }
        let sorted = ranges.sorted { $0.first.lexicographicallyPrecedes($1.first) }
        var cursor = [UInt8](repeating: 0, count: width)
        var result: [IPRange] = []
        for range in sorted {
            if cursor.lexicographicallyPrecedes(range.first), let before = predecessor(of: range.first) {
                result.append(IPRange(first: cursor, last: before))
            }
            if !range.last.lexicographicallyPrecedes(cursor) {
                guard let next = successor(of: range.last) else { return result }
                cursor = next
            }
        }
        result.append(IPRange(first: cursor, last: [UInt8](repeating: 255, count: width)))
        return result
    }

    private static func successor(of address: [UInt8]) -> [UInt8]? {
        guard let index = address.lastIndex(where: { $0 < 255 }) else { return nil }
        var next = Array(address.prefix(index + 1))
        next[index] += 1
        next.append(contentsOf: repeatElement(0, count: address.count - next.count))
        return next
    }

    private static func predecessor(of address: [UInt8]) -> [UInt8]? {
        guard let index = address.lastIndex(where: { $0 > 0 }) else { return nil }
        var previous = Array(address.prefix(index + 1))
        previous[index] -= 1
        previous.append(contentsOf: repeatElement(255, count: address.count - previous.count))
        return previous
    }

    private static func write(_ ranges: [IPRange]) throws -> Data {
        guard !ranges.isEmpty else { throw ProductError.invalidRuleSet }
        var payload = ipRule
        withUnsafeBytes(of: UInt64(ranges.count).bigEndian) { payload.append(contentsOf: $0) }
        for range in ranges {
            for address in [range.first, range.last] {
                payload.append(UInt8(address.count))
                payload.append(contentsOf: address)
            }
        }
        payload.append(contentsOf: endOfRule)

        var length = compressBound(uLong(payload.count))
        var compressed = [UInt8](repeating: 0, count: Int(length))
        guard compress2(&compressed, &length, payload, uLong(payload.count), Z_BEST_COMPRESSION) == Z_OK else {
            throw ProductError.invalidRuleSet
        }
        return Data(header + compressed.prefix(Int(length)))
    }
}
