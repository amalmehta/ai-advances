import Foundation
import Compression

/// Extracts a .zip archive. iOS has no `unzip` tool to run, so the iPhone app reads Epoch's
/// benchmark archive itself: stored and deflated entries, which is all that archive uses.
enum Unzip {
    enum Failure: LocalizedError {
        case notAZip, unsupported(String), corrupt(String)

        var errorDescription: String? {
            switch self {
            case .notAZip: "Not a zip archive"
            case .unsupported(let what): "Unsupported zip feature: \(what)"
            case .corrupt(let entry): "Damaged zip entry: \(entry)"
            }
        }
    }

    static func extract(_ zip: URL, to dir: URL) throws {
        let b = [UInt8](try Data(contentsOf: zip, options: .mappedIfSafe))
        func u16(_ i: Int) throws -> Int {
            guard i >= 0, i + 2 <= b.count else { throw Failure.notAZip }
            return Int(b[i]) | Int(b[i + 1]) << 8
        }
        func u32(_ i: Int) throws -> Int {
            guard i >= 0, i + 4 <= b.count else { throw Failure.notAZip }
            return Int(b[i]) | Int(b[i + 1]) << 8 | Int(b[i + 2]) << 16 | Int(b[i + 3]) << 24
        }

        // The end-of-central-directory record sits in the last 64 KB (after an optional comment).
        guard b.count >= 22 else { throw Failure.notAZip }
        var eocd = b.count - 22
        while try eocd >= max(0, b.count - 22 - 65_535) && u32(eocd) != 0x0605_4b50 { eocd -= 1 }
        guard eocd >= 0, try u32(eocd) == 0x0605_4b50 else { throw Failure.notAZip }
        let count = try u16(eocd + 10)
        var p = try u32(eocd + 16)
        if count == 0xffff || p == 0xffff_ffff { throw Failure.unsupported("Zip64") }

        let root = dir.standardizedFileURL
        for _ in 0..<count {
            guard try u32(p) == 0x0201_4b50 else { throw Failure.notAZip }
            let flags = try u16(p + 8), method = try u16(p + 10)
            let packed = try u32(p + 20), size = try u32(p + 24)
            let nameLength = try u16(p + 28), extraLength = try u16(p + 30), commentLength = try u16(p + 32)
            let local = try u32(p + 42)
            guard p + 46 + nameLength <= b.count,
                  let name = String(bytes: b[(p + 46)..<(p + 46 + nameLength)], encoding: .utf8) else { throw Failure.notAZip }
            p += 46 + nameLength + extraLength + commentLength

            if flags & 1 != 0 { throw Failure.unsupported("encryption") }
            // Never write outside the destination folder.
            let target = root.appendingPathComponent(name).standardizedFileURL
            guard target.path.hasPrefix(root.path + "/"), !name.hasPrefix("/") else { throw Failure.corrupt(name) }
            if name.hasSuffix("/") {
                try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
                continue
            }

            guard try u32(local) == 0x0403_4b50 else { throw Failure.corrupt(name) }
            let start = local + 30 + (try u16(local + 26)) + (try u16(local + 28))
            guard start + packed <= b.count else { throw Failure.corrupt(name) }
            let body = b[start..<(start + packed)]
            let contents: Data
            switch method {
            case 0: contents = Data(body)
            case 8: contents = try inflate(body, size: size, name: name)
            default: throw Failure.unsupported("compression method \(method)")
            }
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: target)
        }
    }

    /// Raw DEFLATE (what zip uses) into a buffer of the known uncompressed size.
    private static func inflate(_ input: ArraySlice<UInt8>, size: Int, name: String) throws -> Data {
        guard size > 0 else { return Data() }
        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { dst in
            input.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, input.count,
                                          nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Failure.corrupt(name) }
        return out
    }
}
