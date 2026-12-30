import Foundation

/// Cuts a byte stream into lines, leaving out empty ones. Works on bytes, as a chunk can end
/// inside a character.
///
/// Splits only at line feeds. `URLSession`'s own `lines` also splits at characters that may be
/// part of the text inside an event, such as U+2028.
struct LineSplitter {
    private var pending = Data()

    mutating func add(_ byte: UInt8) -> String? {
        guard byte == UInt8(ascii: "\n") else {
            pending.append(byte)
            return nil
        }
        return finish()
    }

    mutating func add(_ chunk: Data) -> [String] {
        chunk.compactMap { add($0) }
    }

    /// The last line, if the stream did not end with a line break.
    mutating func finish() -> String? {
        defer { pending.removeAll(keepingCapacity: true) }
        if pending.last == UInt8(ascii: "\r") { pending.removeLast() }
        return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
    }
}
