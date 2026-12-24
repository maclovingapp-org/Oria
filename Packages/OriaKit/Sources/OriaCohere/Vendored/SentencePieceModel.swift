// Vendored from soniqo/speech-swift (a57702e6f523), Apache License 2.0 (LICENSE-speech-swift.txt).
// Changes for Oria: removed the AudioCommon/MLXCommon dependencies, Hugging Face loading and
// the toolkit protocol conformances; Oria downloads the weights and feeds 16 kHz audio itself.
// Lengths read from the file are checked, so a damaged download is an error instead of a crash.
import Foundation

/// Minimal SentencePiece `.model` (`sentencepiece_model.proto`) reader.
///
/// Extracts the vocabulary list — `(text, score, type)` for every piece —
/// without requiring a protobuf runtime dependency. Modules build their own
/// encode/decode logic on top: this struct only owns the wire-format parse
/// and the raw piece array.
///
/// `sentencepiece_model.proto` excerpt:
/// ```
/// message ModelProto {
///   repeated SentencePiece pieces = 1;  // field 1, length-delimited submsg
///   ...
/// }
/// message SentencePiece {
///   optional string piece = 1;  // field 1, length-delimited string
///   optional float  score = 2;  // field 2, fixed32 (wire type 5)
///   optional Type   type  = 3;  // field 3, varint (wire type 0)
/// }
/// ```
public struct SentencePieceModel: Sendable {

    /// Piece type constants from `sentencepiece_model.proto`. Values not in
    /// this enum are surfaced as `.unknown(rawValue)` so callers can apply
    /// their own special-token handling.
    public enum PieceType: Int32, Sendable {
        case normal      = 1
        case unknown     = 2
        case control     = 3
        case userDefined = 4
        case unused      = 5
        case byte        = 6
    }

    public struct Piece: Sendable, Equatable {
        public let text: String
        public let score: Float
        public let type: Int32

        public init(text: String, score: Float, type: Int32) {
            self.text = text
            self.score = score
            self.type = type
        }

        public var pieceType: PieceType? { PieceType(rawValue: type) }

        public var isControlOrUnknown: Bool {
            type == PieceType.control.rawValue ||
            type == PieceType.unknown.rawValue ||
            type == PieceType.unused.rawValue ||
            type == PieceType.byte.rawValue
        }
    }

    public let pieces: [Piece]

    public var count: Int { pieces.count }

    public subscript(_ id: Int) -> Piece? {
        guard id >= 0, id < pieces.count else { return nil }
        return pieces[id]
    }

    public init(contentsOf url: URL) throws {
        let data = try Data(contentsOf: url)
        try self.init(data: data)
    }

    public init(modelPath: String) throws {
        try self.init(contentsOf: URL(fileURLWithPath: modelPath))
    }

    public init(data input: Data) throws {
        // Offsets below count from zero, which a slice's indices don't.
        let data = input.startIndex == 0 ? input : Data(input)
        var parsed: [Piece] = []
        var offset = 0

        while offset < data.count {
            let (fieldNumber, wireType, afterTag) = try Self.readTag(data: data, offset: offset)
            offset = afterTag

            // Top-level field 1 = repeated SentencePiece, length-delimited (wire 2)
            guard fieldNumber == 1, wireType == 2 else {
                offset = try Self.skipField(data: data, offset: offset, wireType: wireType)
                continue
            }

            let (length, afterLen) = try Self.readVarint(data: data, offset: afterTag)
            offset = afterLen
            let end = try Self.end(of: length, from: offset, limit: data.count)

            var piece = ""
            var score: Float = 0
            var type: Int32 = PieceType.normal.rawValue

            var sub = offset
            while sub < end {
                let (subField, subWire, afterSubTag) = try Self.readTag(data: data, offset: sub)
                sub = afterSubTag
                switch (subField, subWire) {
                case (1, 2):  // piece string
                    let (strLen, afterStrLen) = try Self.readVarint(data: data, offset: sub)
                    let stringEnd = try Self.end(of: strLen, from: afterStrLen, limit: end)
                    if let s = String(data: data[afterStrLen..<stringEnd], encoding: .utf8) {
                        piece = s
                    }
                    sub = stringEnd
                case (2, 5):  // score (fixed32 / wire type 5)
                    _ = try Self.end(of: 4, from: sub, limit: end)
                    score = data[sub..<(sub + 4)].withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
                    sub += 4
                case (3, 0):  // type varint
                    let (typeValue, afterType) = try Self.readVarint(data: data, offset: sub)
                    sub = afterType
                    type = Int32(truncatingIfNeeded: typeValue)
                default:
                    sub = try Self.skipField(data: data, offset: sub, wireType: subWire)
                }
            }

            parsed.append(Piece(text: piece, score: score, type: type))
            offset = end
        }

        guard !parsed.isEmpty else {
            throw SentencePieceModelError.emptyModel
        }
        self.pieces = parsed
    }

    // MARK: - Protobuf wire helpers

    /// Where a field of `length` bytes ends, if it fits.
    private static func end(of length: Int, from offset: Int, limit: Int) throws -> Int {
        guard length >= 0, offset <= limit, length <= limit - offset else { throw SentencePieceModelError.truncated }
        return offset + length
    }

    private static func readVarint(data: Data, offset: Int) throws -> (value: Int, newOffset: Int) {
        var result = 0
        var shift = 0
        var off = offset
        while off < data.count {
            let byte = Int(data[off])
            off += 1
            if shift < Int.bitWidth { result |= (byte & 0x7F) << shift }
            if byte & 0x80 == 0 { return (result, off) }
            shift += 7
        }
        throw SentencePieceModelError.truncated
    }

    private static func readTag(data: Data, offset: Int) throws -> (fieldNumber: Int, wireType: Int, newOffset: Int) {
        let (tag, newOffset) = try readVarint(data: data, offset: offset)
        return (tag >> 3, tag & 0x07, newOffset)
    }

    private static func skipField(data: Data, offset: Int, wireType: Int) throws -> Int {
        switch wireType {
        case 0:
            let (_, newOffset) = try readVarint(data: data, offset: offset)
            return newOffset
        case 1:
            return try end(of: 8, from: offset, limit: data.count)
        case 2:
            let (length, newOffset) = try readVarint(data: data, offset: offset)
            return try end(of: length, from: newOffset, limit: data.count)
        case 5:
            return try end(of: 4, from: offset, limit: data.count)
        default:
            return data.count
        }
    }
}

public enum SentencePieceModelError: Error, CustomStringConvertible {
    case emptyModel
    case truncated
    case invalidFile(URL)

    public var description: String {
        switch self {
        case .emptyModel:
            return "SentencePiece model contained no pieces"
        case .truncated:
            return "SentencePiece model is damaged or incomplete"
        case .invalidFile(let url):
            return "Could not read SentencePiece model at \(url.path)"
        }
    }
}
