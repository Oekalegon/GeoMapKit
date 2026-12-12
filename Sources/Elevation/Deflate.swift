import Foundation
#if canImport(Compression)
import Compression
#endif

/// Deflate, as GeoTIFF files hold it (a zlib stream) and as height grids store it (raw).
enum Deflate {
    enum Failure: Error { case failed }

    /// The `size` bytes of a zlib stream (a 2-byte header and an Adler-32 trailer round raw deflate data); the checksum
    /// isn't checked, as the size is.
    static func inflateZlib(_ zlib: Data, size: Int) throws -> [UInt8] {
        guard zlib.count >= 7 else { throw Failure.failed }
        let start = zlib.startIndex
        guard zlib[start] & 0x0f == 8, (Int(zlib[start]) << 8 | Int(zlib[start + 1])) % 31 == 0 else { throw Failure.failed }
        return try inflateRaw(zlib[(start + 2)..<(zlib.endIndex - 4)], size: size)
    }

    /// Exactly `size` bytes from raw deflate data.
    static func inflateRaw(_ deflate: Data, size: Int) throws -> [UInt8] {
        #if canImport(Compression)
        // One spare byte tells output larger than declared: the framework truncates silently.
        var output = [UInt8](repeating: 0, count: size + 1)
        let capacity = output.count
        let written: Int = deflate.withUnsafeBytes { source in
            guard let base = source.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return output.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(destination.baseAddress!, capacity, base, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw Failure.failed }
        output.removeLast()
        return output
        #else
        throw Failure.failed
        #endif
    }

    /// Raw deflate data of `bytes`.
    static func deflateRaw(_ bytes: [UInt8]) throws -> Data {
        #if canImport(Compression)
        // Deflate grows data that doesn't compress by a little; height grids always compress.
        var output = [UInt8](repeating: 0, count: bytes.count + bytes.count / 8 + 1024)
        let capacity = output.count
        let written = bytes.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                compression_encode_buffer(destination.baseAddress!, capacity, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { throw Failure.failed }
        return Data(output[0..<written])
        #else
        throw Failure.failed
        #endif
    }
}
