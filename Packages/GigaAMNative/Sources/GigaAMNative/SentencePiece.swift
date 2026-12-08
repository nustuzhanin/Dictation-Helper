import Foundation

enum GigaAMError: LocalizedError {
    case invalidModel(String)
    case download(String)
    case streamClosed

    var errorDescription: String? {
        switch self {
        case .invalidModel(let reason): "Invalid GigaAM v4 model: \(reason)"
        case .download(let reason): "GigaAM model download failed: \(reason)"
        case .streamClosed: "The GigaAM recording stream has already ended."
        }
    }
}

/// Inference only needs SentencePiece's ID-to-text operation, not its encoder.
/// Reads ModelProto directly so no C++ tokenizer or Python runtime is needed.
struct SentencePiece {
    struct Piece {
        let text: String
        let type: Int
    }

    let pieces: [Piece]

    init(data: Data) throws {
        var model = ProtoReader(bytes: Array(data))
        var pieces: [Piece] = []
        while let field = try model.next() {
            guard field.number == 1, let bytes = field.bytes else { continue }
            var entry = ProtoReader(bytes: bytes)
            var text: String?
            var type = 1
            while let value = try entry.next() {
                if value.number == 1, let bytes = value.bytes {
                    text = String(bytes: bytes, encoding: .utf8)
                } else if value.number == 3, let number = value.integer {
                    type = number
                }
            }
            guard let text, (1...6).contains(type) else {
                throw GigaAMError.invalidModel("invalid SentencePiece entry")
            }
            pieces.append(Piece(text: text, type: type))
        }
        guard !pieces.isEmpty else { throw GigaAMError.invalidModel("empty tokenizer") }
        self.pieces = pieces
    }

    func decode(_ tokens: [Int], final: Bool) throws -> String {
        var bytes: [UInt8] = []
        for token in tokens {
            guard pieces.indices.contains(token) else {
                throw GigaAMError.invalidModel("token ID outside vocabulary")
            }
            let piece = pieces[token]
            switch piece.type {
            case 3, 5: continue // CONTROL / UNUSED
            case 2: bytes += Array(" ⁇ ".utf8)
            case 6:
                guard piece.text.hasPrefix("<0x"), piece.text.hasSuffix(">"),
                      let byte = UInt8(piece.text.dropFirst(3).dropLast(), radix: 16) else {
                    throw GigaAMError.invalidModel("invalid byte token")
                }
                bytes.append(byte)
            default: bytes += Array(piece.text.replacingOccurrences(of: "▁", with: " ").utf8)
            }
        }
        var text = String(decoding: bytes, as: UTF8.self)
        if text.hasPrefix(" ") { text.removeFirst() }
        // A UTF-8 byte sequence can span packets. Never publish its unfinished suffix.
        if !final {
            while text.hasSuffix("\u{FFFD}") { text.removeLast() }
        }
        return text
    }
}

private struct ProtoReader {
    struct Field {
        let number: Int
        var integer: Int? = nil
        var bytes: [UInt8]? = nil
    }

    let bytes: [UInt8]
    var position = 0

    mutating func varint() throws -> Int {
        var value: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard position < bytes.count else { throw invalid() }
            let byte = bytes[position]
            position += 1
            if shift == 63 && byte > 1 { throw invalid() }
            value |= UInt64(byte & 127) << shift
            if byte & 128 == 0 {
                guard value <= UInt64(Int.max) else { throw invalid() }
                return Int(value)
            }
        }
        throw invalid()
    }

    mutating func next() throws -> Field? {
        guard position < bytes.count else { return nil }
        let key = try varint()
        guard key >> 3 > 0 else { throw invalid() }
        var field = Field(number: key >> 3)
        switch key & 7 {
        case 0: field.integer = try varint()
        case 1: try skip(8)
        case 2:
            let count = try varint()
            let start = position
            try skip(count)
            field.bytes = Array(bytes[start..<position])
        case 5: try skip(4)
        default: throw invalid()
        }
        return field
    }

    mutating func skip(_ count: Int) throws {
        guard count <= bytes.count - position else { throw invalid() }
        position += count
    }

    func invalid() -> GigaAMError { .invalidModel("malformed SentencePiece protobuf") }
}
