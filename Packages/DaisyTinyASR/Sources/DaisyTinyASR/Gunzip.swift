// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
import Foundation
import zlib

/// TinyASR's files come gzipped and the library reads them unpacked.
public enum Gunzip {
    public enum Failure: Error, Equatable {
        case cannotOpen
        case damaged
        /// Unpacked past `limit`: not one of ours.
        case tooLarge
    }

    /// Unpacks `archive` to `destination`, replacing it only when the whole
    /// file came out. `limit`: the most bytes it may unpack to.
    public static func unpack(_ archive: URL, to destination: URL, limit: Int = 256 << 20) throws {
        guard let input = gzopen(archive.path, "rb") else { throw Failure.cannotOpen }
        defer { gzclose(input) }
        let incoming = destination.deletingLastPathComponent()
            .appendingPathComponent(".unpacking-" + UUID().uuidString)
        guard FileManager.default.createFile(atPath: incoming.path, contents: nil),
              let output = try? FileHandle(forWritingTo: incoming) else { throw Failure.cannotOpen }
        var finished = false
        defer {
            try? output.close()
            if !finished { try? FileManager.default.removeItem(at: incoming) }
        }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var total = 0
        while true {
            let read = gzread(input, &buffer, UInt32(buffer.count))
            if read < 0 { throw Failure.damaged }
            if read == 0 { break }
            total += Int(read)
            if total > limit { throw Failure.tooLarge }
            try output.write(contentsOf: Data(buffer[0..<Int(read)]))
        }
        // A stream cut short ends the reads without an error of their own;
        // gzerror is where it shows.
        var code: Int32 = 0
        _ = gzerror(input, &code)
        guard code == Z_OK || code == Z_STREAM_END, total > 0 else { throw Failure.damaged }
        try output.close()
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: incoming)
        } else {
            try FileManager.default.moveItem(at: incoming, to: destination)
        }
        finished = true
    }
}
