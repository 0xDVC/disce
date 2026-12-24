import Foundation
import Compression

/// Reads the entries of a ZIP file held in memory. EPUBs are ZIP files that use only
/// "stored" and "deflate" entries, so that is all this supports (no ZIP64, no encryption).
struct ZipArchive: Sendable {
    struct Entry: Sendable {
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let size: Int
        let localOffset: Int
    }

    enum Failure: Error, Equatable {
        case notZip
        case corrupt(String)
        case unsupported(String)
    }

    /// Deflate can't pack bytes tighter than this many to one.
    private static let tightest = 1_032
    /// The most one deflated file may unpack to, so a small book can't fill the Mac's memory.
    private static let largest = 512 << 20

    private let bytes: [UInt8]
    let entries: [String: Entry]

    init(data: Data) throws {
        let bytes = [UInt8](data)
        self.bytes = bytes
        guard bytes.count >= 22 else { throw Failure.notZip }

        // The end-of-central-directory record sits in the last 64 KB + 22 bytes.
        var eocd: Int?
        var p = bytes.count - 22
        let floor = max(0, bytes.count - 22 - 65_535)
        while p >= floor {
            if bytes[p] == 0x50, bytes[p + 1] == 0x4B, bytes[p + 2] == 0x05, bytes[p + 3] == 0x06 { eocd = p; break }
            p -= 1
        }
        guard let eocd else { throw Failure.notZip }

        func u16(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }

        let count = u16(eocd + 10)
        var at = u32(eocd + 16)
        var entries: [String: Entry] = [:]
        for _ in 0..<count {
            guard at + 46 <= bytes.count, u32(at) == 0x0201_4B50 else { throw Failure.corrupt("central directory") }
            let nameLength = u16(at + 28), extraLength = u16(at + 30), commentLength = u16(at + 32)
            guard at + 46 + nameLength <= bytes.count else { throw Failure.corrupt("entry name") }
            let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(method: UInt16(u16(at + 10)), flags: UInt16(u16(at + 8)),
                                  compressedSize: u32(at + 20), size: u32(at + 24), localOffset: u32(at + 42))
            at += 46 + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    func contains(_ path: String) -> Bool { entries[path] != nil }

    func data(_ path: String) throws -> Data {
        guard let e = entries[path] else { throw Failure.corrupt("missing \(path)") }
        if e.flags & 1 == 1 { throw Failure.unsupported("encrypted entry") }
        let h = e.localOffset
        guard h + 30 <= bytes.count,
              bytes[h] == 0x50, bytes[h + 1] == 0x4B, bytes[h + 2] == 0x03, bytes[h + 3] == 0x04 else {
            throw Failure.corrupt("local header for \(path)")
        }
        let nameLength = Int(bytes[h + 26]) | Int(bytes[h + 27]) << 8
        let extraLength = Int(bytes[h + 28]) | Int(bytes[h + 29]) << 8
        let start = h + 30 + nameLength + extraLength
        guard start + e.compressedSize <= bytes.count else { throw Failure.corrupt("data for \(path)") }

        switch e.method {
        case 0:
            return Data(bytes[start..<(start + e.compressedSize)])
        case 8:
            if e.size == 0 { return Data() }
            // The size is only what the archive says: memory is set aside for it once its bytes could really hold it.
            guard e.size <= e.compressedSize * Self.tightest, e.size <= Self.largest else { throw Failure.corrupt("size of \(path)") }
            var out = [UInt8](repeating: 0, count: e.size)
            let written = bytes.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    // COMPRESSION_ZLIB is raw DEFLATE, which is what ZIP stores.
                    compression_decode_buffer(dst.baseAddress!, e.size, src.baseAddress! + start, e.compressedSize, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.size else { throw Failure.corrupt("inflate \(path)") }
            return Data(out)
        default:
            throw Failure.unsupported("compression method \(e.method)")
        }
    }
}
