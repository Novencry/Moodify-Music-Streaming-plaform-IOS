// Moodify iOS — minimal ZIP reader/writer (stored + deflate read)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android backups use a standard ZIP; .arch modules are ZIP packages.
// Writer emits stored (uncompressed) entries — deterministic and simple.
// Reader supports stored + deflate (via Compression zlib wrapping).

import Foundation

public enum ZipError: Error, LocalizedError {
    case malformed(String)
    case unsupported(String)
    public var errorDescription: String? {
        switch self {
        case .malformed(let s): return "Malformed ZIP: \(s)"
        case .unsupported(let s): return "Unsupported ZIP feature: \(s)"
        }
    }
}

public enum ZipArchive {
    public struct Entry {
        public var name: String
        public var data: Data
        public init(name: String, data: Data) { self.name = name; self.data = data }
    }

    // MARK: Write (stored)

    public static func write(entries: [Entry]) -> Data {
        var out = Data()
        var central = Data()
        var offset: UInt32 = 0
        func u16(_ v: UInt16, into d: inout Data) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u32(_ v: UInt32, into d: inout Data) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }

        for e in entries {
            let nameBytes = [UInt8](e.name.utf8)
            let crc = crc32(e.data)
            let size = UInt32(e.data.count)
            // Local file header
            u32(0x04034b50, into: &out)
            u16(20, into: &out)          // version needed
            u16(0x800, into: &out)       // UTF-8 filename flag
            u16(0, into: &out)           // method = stored
            u16(0, into: &out)           // time
            u16(0, into: &out)           // date
            u32(crc, into: &out)
            u32(size, into: &out)        // compressed
            u32(size, into: &out)        // uncompressed
            u16(UInt16(nameBytes.count), into: &out)
            u16(0, into: &out)           // extra
            out.append(contentsOf: nameBytes)
            out.append(e.data)
            // Central directory entry
            u32(0x02014b50, into: &central)
            u16(20, into: &central)
            u16(20, into: &central)
            u16(0x800, into: &central)
            u16(0, into: &central)
            u16(0, into: &central)
            u16(0, into: &central)
            u32(crc, into: &central)
            u32(size, into: &central)
            u32(size, into: &central)
            u16(UInt16(nameBytes.count), into: &central)
            u16(0, into: &central)
            u16(0, into: &central)
            u16(0, into: &central) // disk
            u16(0, into: &central) // internal attrs
            u32(0, into: &central) // external attrs
            u32(offset, into: &central)
            central.append(contentsOf: nameBytes)
            // offset of next local header = bytes written so far
            offset = UInt32(out.count)
        }
        let centralStart = UInt32(out.count)
        out.append(central)
        // End of central directory
        u32(0x06054b50, into: &out)
        u16(0, into: &out)
        u16(0, into: &out)
        u16(UInt16(entries.count), into: &out)
        u16(UInt16(entries.count), into: &out)
        u32(UInt32(central.count), into: &out)
        u32(centralStart, into: &out)
        u16(0, into: &out)
        return out
    }

    // MARK: Read

    public static func read(data: Data) throws -> [Entry] {
        let bytes = [UInt8](data)
        func u16(at i: Int) -> UInt16 { UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 }
        func u32(at i: Int) -> UInt32 { UInt32(bytes[i]) | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2]) << 16 | UInt32(bytes[i + 3]) << 24 }

        // Find EOCD (scan from the end; comment length may vary)
        var eocd = -1
        var i = max(0, bytes.count - 22 - 65536)
        while i < bytes.count - 21 {
            if u32(at: i) == 0x06054b50 { eocd = i }
            i += 1
        }
        guard eocd >= 0 else { throw ZipError.malformed("no end-of-central-directory") }
        let total = Int(u16(at: eocd + 10))
        var pos = Int(u32(at: eocd + 16)) // central directory offset
        var entries: [Entry] = []

        for _ in 0..<total {
            guard pos + 46 <= bytes.count, u32(at: pos) == 0x02014b50 else {
                throw ZipError.malformed("central directory mismatch at \(pos)")
            }
            let method = Int(u16(at: pos + 10))
            let compSize = Int(u32(at: pos + 20))
            let nameLen = Int(u16(at: pos + 28))
            let extraLen = Int(u16(at: pos + 30))
            let commentLen = Int(u16(at: pos + 32))
            let localOffset = Int(u32(at: pos + 42))
            let nameBytes = Array(bytes[(pos + 46)..<(pos + 46 + nameLen)])
            let name = String(bytes: nameBytes, encoding: .utf8) ?? String(decoding: nameBytes, as: UTF8.self)

            // Parse local header for data start
            guard localOffset + 30 <= bytes.count, u32(at: localOffset) == 0x04034b50 else {
                throw ZipError.malformed("local header mismatch for \(name)")
            }
            let lNameLen = Int(u16(at: localOffset + 26))
            let lExtraLen = Int(u16(at: localOffset + 28))
            let dataStart = localOffset + 30 + lNameLen + lExtraLen
            guard dataStart + compSize <= bytes.count else { throw ZipError.malformed("truncated entry \(name)") }
            let comp = Data(bytes[dataStart..<(dataStart + compSize)])
            let raw: Data
            switch method {
            case 0:
                raw = comp
            case 8:
                raw = try inflateRawDeflate(comp)
            default:
                throw ZipError.unsupported("compression method \(method)")
            }
            entries.append(Entry(name: name, data: raw))
            pos += 46 + nameLen + extraLen + commentLen
        }
        return entries
    }

    static func inflateRawDeflate(_ raw: Data) throws -> Data {
        // Pure-Swift inflate (puff-style). ZIP method 8 is raw DEFLATE.
        var inflater = Inflater(bytes: [UInt8](raw))
        return try inflater.inflate()
    }

    final class Inflater {
        var bytes: [UInt8]
        var pos = 0
        var bitbuf: UInt32 = 0
        var bitlen = 0
        var out: [UInt8] = []

        init(bytes: [UInt8]) { self.bytes = bytes }

        func inflate() throws -> Data {
            while true {
                let final = try bits(1)
                let type = try bits(2)
                switch type {
                case 0:
                    // stored
                    bitbuf = 0; bitlen = 0
                    guard pos + 4 <= bytes.count else { throw ZipError.malformed("stored block truncated") }
                    let len = Int(bytes[pos]) | Int(bytes[pos + 1]) << 8
                    pos += 4
                    guard pos + len <= bytes.count else { throw ZipError.malformed("stored block overruns input") }
                    out.append(contentsOf: bytes[pos..<(pos + len)])
                    pos += len
                case 1:
                    let lit = try fixedLiteralCodes()
                    let dist = try fixedDistanceCodes()
                    try decodeBlock(lit: lit, dist: dist)
                case 2:
                    let (lit, dist) = try dynamicCodes()
                    try decodeBlock(lit: lit, dist: dist)
                default:
                    throw ZipError.malformed("invalid block type")
                }
                if final == 1 { break }
            }
            return Data(out)
        }

        func bits(_ need: Int) throws -> Int {
            var val = bitbuf
            while bitlen < need {
                guard pos < bytes.count else { throw ZipError.malformed("unexpected end of deflate stream") }
                val |= UInt32(bytes[pos]) << UInt(bitlen)
                pos += 1
                bitlen += 8
            }
            let result = Int(val & UInt32((1 << need) - 1))
            bitbuf = val >> UInt(need)
            bitlen -= need
            return result
        }

        struct Huffman {
            var counts: [Int] = Array(repeating: 0, count: 16)
            var symbols: [Int] = []

            init(lengths: [Int]) throws {
                for l in lengths { counts[l] += 1 }
                counts[0] = 0
                var offs = Array(repeating: 0, count: 16)
                for l in 1..<16 { offs[l] = offs[l - 1] + counts[l - 1] }
                symbols = Array(repeating: 0, count: max(1, lengths.count))
                for (sym, l) in lengths.enumerated() where l != 0 {
                    symbols[offs[l]] = sym
                    offs[l] += 1
                }
                // over-subscribed / incomplete check (puff-style, lenient for single-code)
                var left = 1
                for l in 1..<16 {
                    left <<= 1
                    left -= counts[l]
                    if left < 0 { throw ZipError.malformed("oversubscribed Huffman code") }
                }
            }

            func decode(_ inf: Inflater) throws -> Int {
                var code = 0, first = 0, index = 0
                for len in 1..<16 {
                    code |= try inf.bits(1)
                    let count = counts[len]
                    if code - first < count {
                        return symbols[index + (code - first)]
                    }
                    index += count
                    first = (first + count) << 1
                    code <<= 1
                }
                throw ZipError.malformed("invalid Huffman code")
            }
        }

        func fixedLiteralCodes() throws -> Huffman {
            var lengths = Array(repeating: 8, count: 288)
            lengths[144..<256] = Array(repeating: 9, count: 112)
            lengths[256..<280] = Array(repeating: 7, count: 24)
            return try Huffman(lengths: lengths)
        }
        func fixedDistanceCodes() throws -> Huffman {
            try Huffman(lengths: Array(repeating: 5, count: 30))
        }

        func dynamicCodes() throws -> (Huffman, Huffman) {
            let hlit = try bits(5) + 257
            let hdist = try bits(5) + 1
            let hclen = try bits(4) + 4
            let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
            var codeLengths = Array(repeating: 0, count: 19)
            for i in 0..<hclen { codeLengths[order[i]] = try bits(3) }
            let codeHuff = try Huffman(lengths: codeLengths)
            let total = hlit + hdist
            var lengths = Array(repeating: 0, count: total)
            var i = 0
            while i < total {
                let sym = try codeHuff.decode(self)
                if sym < 16 {
                    lengths[i] = sym; i += 1
                } else if sym == 16 {
                    guard i > 0 else { throw ZipError.malformed("repeat with no previous length") }
                    let prev = lengths[i - 1]
                    let rep = 3 + (try bits(2))
                    for _ in 0..<rep { guard i < total else { throw ZipError.malformed("code lengths overrun") }; lengths[i] = prev; i += 1 }
                } else if sym == 17 {
                    let rep = 3 + (try bits(3))
                    for _ in 0..<rep { guard i < total else { throw ZipError.malformed("code lengths overrun") }; lengths[i] = 0; i += 1 }
                } else {
                    let rep = 11 + (try bits(7))
                    for _ in 0..<rep { guard i < total else { throw ZipError.malformed("code lengths overrun") }; lengths[i] = 0; i += 1 }
                }
            }
            let lit = try Huffman(lengths: Array(lengths[0..<hlit]))
            let dist = try Huffman(lengths: Array(lengths[hlit..<total]))
            return (lit, dist)
        }

        func decodeBlock(lit: Huffman, dist: Huffman) throws {
            let lengthBase = [3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258]
            let lengthExtra = [0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0]
            let distBase = [1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577]
            let distExtra = [0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13]
            while true {
                let sym = try lit.decode(self)
                if sym < 256 {
                    out.append(UInt8(sym))
                } else if sym == 256 {
                    break
                } else {
                    let idx = sym - 257
                    guard idx >= 0, idx < lengthBase.count else { throw ZipError.malformed("invalid length symbol \(sym)") }
                    var length = lengthBase[idx]
                    if lengthExtra[idx] > 0 { length += try bits(lengthExtra[idx]) }
                    let dsym = try dist.decode(self)
                    guard dsym >= 0, dsym < distBase.count else { throw ZipError.malformed("invalid distance symbol \(dsym)") }
                    var distance = distBase[dsym]
                    if distExtra[dsym] > 0 { distance += try bits(distExtra[dsym]) }
                    guard distance <= out.count, distance > 0 else { throw ZipError.malformed("distance too far back") }
                    var from = out.count - distance
                    for _ in 0..<length {
                        let b = out[from]
                        out.append(b)
                        from += 1
                    }
                }
            }
        }
    }

    // MARK: CRC32 (IEEE)

    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        let table = crcTable
        for b in data {
            crc = table[Int((crc ^ UInt32(b)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let crcTable: [UInt32] = {
        (0..<256).map { n -> UInt32 in
            var c = UInt32(n)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
            }
            return c
        }
    }()
}
